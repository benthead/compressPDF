import CompressPDFCore
import CoreGraphics
import Foundation

/// `CompressPDF in.pdf out.pdf [options]` runs headless; no arguments opens the GUI.
@main
enum Entry {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        // Finder/LaunchServices may pass -psn_… or -NSDocumentRevisions… flags.
        if args.count >= 2, !args[0].hasPrefix("-"), args[0].lowercased().hasSuffix(".pdf") {
            exit(CLI.run(args))
        }
        if args.first == "--help" || args.first == "-h" {
            print(CLI.usage); exit(0)
        }
        CompressPDFApp.main()
    }
}

enum CLI {
    static let usage = """
    usage: CompressPDF input.pdf output.pdf [options]
      --quality screen|ebook|printer|prepress|default   (default: ebook)
      --compat 1.4|1.5|1.6|1.7|2.0                      (default: 2.0)
      --screen-images        downsample images to 72 dpi
      --linearize            Fast Web View
      --pdfa 1|2|3           PDF/A-1b, -2b or -3b
      --ocr vision|tesseract embed selectable text
      --lang eng[,fra…]      OCR languages (Tesseract codes)
      --ocr-all-pages        OCR pages that already have text (Vision)
      --estimate             only print the estimated size (no output written)
    """

    static func run(_ args: [String]) -> Int32 {
        var o = CompressionOptions()
        var estimateOnly = false
        var i = 2
        func value() -> String? { i += 1; return i < args.count ? args[i] : nil }
        while i < args.count {
            switch args[i] {
            case "--quality": guard let q = value().flatMap(QualityPreset.init) else { return fail() }; o.quality = q
            case "--compat": guard let c = value() else { return fail() }; o.compatibility = c
            case "--screen-images": o.optimizeImagesForScreen = true
            case "--linearize": o.linearize = true
            case "--pdfa":
                guard let l = value().flatMap(Int.init).flatMap(PDFALevel.init) else { return fail() }
                o.pdfaEnabled = true; o.pdfaLevel = l
            case "--ocr":
                guard let e = value().flatMap(OCREngine.init) else { return fail() }
                o.ocrEnabled = true; o.ocrEngine = e
            case "--lang": guard let l = value() else { return fail() }; o.ocrLanguages = l.split(separator: ",").map(String.init)
            case "--ocr-all-pages": o.ocrOnlyPagesWithoutText = false
            case "--estimate": estimateOnly = true
            default: return fail("unknown option \(args[i])")
            }
            i += 1
        }

        let input = URL(fileURLWithPath: args[0]).standardizedFileURL
        let output = URL(fileURLWithPath: args[1]).standardizedFileURL
        let size = (try? input.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let job = Job(input: input, inputSize: size, pageCount: pageCount(input))
        if estimateOnly {
            let done = DispatchSemaphore(value: 0)
            var status: Int32 = 0
            Task.detached {
                do {
                    let e = try await Estimator.estimate(
                        input: input, inputSize: size, pageCount: job.pageCount, options: o)
                    print("\(input.lastPathComponent): \(Fmt.bytes(size)) → ≈ \(Fmt.bytes(e.size)) "
                          + "(\(Fmt.change(size, e.size)); sampled \(e.sampledPages)/\(e.totalPages) pages) [\(e.size)]")
                } catch {
                    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8)); status = 1
                }
                done.signal()
            }
            done.wait()
            return status
        }
        if FileManager.default.fileExists(atPath: output.path) {
            try? FileManager.default.removeItem(at: output)
        }

        let done = DispatchSemaphore(value: 0)
        var status: Int32 = 0
        Task.detached {
            do {
                let (out, warning) = try await Pipeline.process(job: job, options: o, destination: output) { stage, _ in
                    FileHandle.standardError.write(Data("\r\u{1B}[K\(stage)".utf8))
                }
                FileHandle.standardError.write(Data("\r\u{1B}[K".utf8))
                if let warning { FileHandle.standardError.write(Data("warning: \(warning)\n".utf8)) }
                print("\(input.lastPathComponent): \(Fmt.bytes(size)) → \(Fmt.bytes(out)) (\(Fmt.change(size, out)))")
            } catch {
                FileHandle.standardError.write(Data("\nerror: \(error.localizedDescription)\n".utf8))
                status = 1
            }
            done.signal()
        }
        done.wait()
        return status
    }

    private static func pageCount(_ url: URL) -> Int {
        CGPDFDocument(url as CFURL)?.numberOfPages ?? 0
    }

    private static func fail(_ msg: String = "bad option value") -> Int32 {
        FileHandle.standardError.write(Data("\(msg)\n\n\(usage)\n".utf8))
        return 2
    }
}
