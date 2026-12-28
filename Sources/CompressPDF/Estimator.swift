import CompressPDFCore
import Foundation

/// Predicts the compressed size without compressing the whole file.
/// Documents of up to eight pages are compressed completely (near-exact).
/// Longer ones use SizeModel: qpdf reports how much data each page holds,
/// representative pages are extracted with qpdf and compressed with the
/// same Ghostscript settings, and the result is extrapolated.
///
/// OCR and linearization are left out: linearization changes the size by
/// well under 1%, and OCR text layers are small (Tesseract is the exception,
/// since it turns pages into images).
enum Estimator {
    struct Estimate: Equatable {
        let size: Int64
        let sampledPages: Int
        let totalPages: Int
        var isWholeFile: Bool { sampledPages >= totalPages }
    }

    /// The options that affect the estimate; when they change, estimates are redone.
    static func key(_ o: CompressionOptions) -> String {
        "\(o.quality.rawValue)|\(o.effectiveCompatibility)|\(o.optimizeImagesForScreen)|\(o.pdfaEnabled)|\(o.pdfaLevel.rawValue)"
    }

    static let wholeFileLimit = 8

    static func estimate(input: URL, inputSize: Int64, pageCount: Int,
                         options: CompressionOptions) async throws -> Estimate {
        guard let qpdf = Toolbox.qpdfURL, let gs = Toolbox.gsURL, inputSize > 0 else {
            throw GhostscriptError(message: "Estimate unavailable")
        }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("estimate-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var opts = options
        opts.ocrEnabled = false
        opts.linearize = false
        let pdfaDef = opts.pdfaEnabled ? try Pipeline.writePDFADefinition(in: work) : nil

        func compress(_ file: URL, _ name: String) async throws -> Int64 {
            let out = work.appendingPathComponent(name)
            try await GhostscriptRunner.run(
                tool: gs,
                GSArguments.pdfwrite(options: opts, input: file.path, output: out.path, pdfaDefinition: pdfaDef),
                background: true)
            return size(of: out)
        }
        func extract(_ pages: [Int], _ name: String) async throws -> URL {
            let out = work.appendingPathComponent(name)
            try await GhostscriptRunner.run(
                tool: qpdf, GSArguments.qpdfExtractPages(input: input.path, pages: pages, output: out.path),
                background: true)
            return out
        }

        if pageCount <= wholeFileLimit {
            let s = try await compress(input, "whole.pdf")
            guard s > 0 else { throw GhostscriptError(message: "Estimate unavailable") }
            return Estimate(size: s, sampledPages: pageCount, totalPages: pageCount)
        }

        let weights = try await pageWeights(input: input, qpdf: qpdf, work: work)
            ?? Array(repeating: 1, count: pageCount)
        let (a, b) = SizeModel.choosePages(weights: weights)
        let ab = (a + b).sorted()
        let cA = try await compress(try await extract(a, "a.pdf"), "a-out.pdf")
        let cAB = ab.count > a.count ? try await compress(try await extract(ab, "ab.pdf"), "ab-out.pdf") : cA
        guard cA > 0, cAB > 0 else { throw GhostscriptError(message: "Estimate unavailable") }
        let total = SizeModel.extrapolate(totalPages: weights.count, pagesA: a.count, compressedA: cA,
                                          pagesAB: ab.count, compressedAB: cAB)
        return Estimate(size: total, sampledPages: ab.count, totalPages: weights.count)
    }

    private static func pageWeights(input: URL, qpdf: URL, work: URL) async throws -> [Int64]? {
        let json = work.appendingPathComponent("structure.json")
        try await GhostscriptRunner.run(
            tool: qpdf,
            ["--warning-exit-0", "--json=2", "--json-key=pages", "--json-key=qpdf",
             input.path, json.path],
            background: true)
        guard let data = try? Data(contentsOf: json) else { return nil }
        return SizeModel.pageWeights(qpdfJSON: data)
    }

    private static func size(of url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64) ?? 0
    }
}
