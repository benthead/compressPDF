import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Vision

/// Recognizes text with Apple's Vision framework and writes it as an
/// invisible text layer: a separate, text-only PDF whose pages match the
/// original's boxes and rotation. qpdf then overlays it onto the original,
/// so the original page content, links and form fields are untouched.
///
/// The layer uses non-embedded standard fonts (Helvetica/WinAnsi with a
/// ToUnicode map; an Adobe CJK font for Chinese, Japanese and Korean).
/// Ghostscript substitutes and embeds them and keeps the text extractable in
/// PDF/A output, which fonts embedded by CoreGraphics do not survive.
enum VisionOCR {

    struct Result {
        let pagesRecognized: Int
        /// True when a CJK CID font was used (gs must not re-OCR its text).
        let usedCJKFont: Bool
    }

    /// Adobe character collections for non-Latin scripts.
    enum CJK {
        case japanese, chinese, korean

        init?(visionLanguage: String) {
            switch visionLanguage.prefix(2) {
            case "ja": self = .japanese
            case "zh": self = .chinese
            case "ko": self = .korean
            default: return nil
            }
        }

        var baseFont: String {
            switch self {
            case .japanese: return "HeiseiKakuGo-W5"
            case .chinese: return "STSong-Light"
            case .korean: return "HYGoThic-Medium"
            }
        }
        var ordering: String {
            switch self { case .japanese: return "Japan1"; case .chinese: return "GB1"; case .korean: return "Korea1" }
        }
        var supplement: Int {
            switch self { case .japanese: return 4; case .chinese: return 4; case .korean: return 1 }
        }
        var cmap: String {
            switch self { case .japanese: return "UniJIS-UTF16-H"; case .chinese: return "UniGB-UTF16-H"; case .korean: return "UniKS-UTF16-H" }
        }
    }

    static func makeTextLayer(
        input: URL,
        output: URL,
        languages: [String],
        onlyPagesWithoutText: Bool,
        resolution: CGFloat = 300,
        onPage: @escaping (Int, Int) -> Void
    ) throws -> Result {
        guard let doc = CGPDFDocument(input as CFURL) else {
            throw GhostscriptError(message: "Could not open the PDF for OCR.")
        }
        if doc.isEncrypted && !doc.unlockWithPassword("") {
            throw GhostscriptError(message: "The PDF is password-protected.")
        }
        let count = doc.numberOfPages
        guard count > 0 else { throw GhostscriptError(message: "The PDF has no pages.") }
        let textProbe = onlyPagesWithoutText ? PDFDocument(url: input) : nil
        let cjk = languages.lazy.compactMap(CJK.init(visionLanguage:)).first

        let writer = OverlayWriter(cjk: cjk)
        var recognized = 0
        for index in 1...count {
            try Task.checkCancellation()
            onPage(index, count)
            guard let page = doc.page(at: index) else {
                writer.addPage(boxes: .letter, rotation: 0, content: "")
                continue
            }
            try autoreleasepool {
                let crop = page.getBoxRect(.cropBox)
                let rotation = ((page.rotationAngle % 360) + 360) % 360
                let size = rotation % 180 != 0 ? CGSize(width: crop.height, height: crop.width) : crop.size
                // Maps default user space to upright display space (origin bottom-left).
                let toDisplay = page.getDrawingTransform(
                    .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)

                var content = ""
                let existing = textProbe?.page(at: index - 1)?.string?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !onlyPagesWithoutText || existing.count < 8 {
                    let lines = try recognize(
                        page: page, transform: toDisplay, size: size,
                        scale: resolution / 72, languages: languages)
                    if !lines.isEmpty {
                        recognized += 1
                        content = writer.content(for: lines, displayToPage: toDisplay.inverted())
                    }
                }
                writer.addPage(boxes: PageBoxes(page), rotation: rotation, content: content)
            }
        }
        try writer.write(to: output)
        return Result(pagesRecognized: recognized, usedCJKFont: writer.usedCJK)
    }

    struct Line { let text: String; let box: CGRect }  // box in display points

    private static func recognize(
        page: CGPDFPage, transform: CGAffineTransform, size: CGSize,
        scale: CGFloat, languages: [String]
    ) throws -> [Line] {
        // Cap the bitmap at ~40 MP to bound memory on huge pages.
        let maxPixels: CGFloat = 40_000_000
        var s = scale
        if size.width * size.height * s * s > maxPixels {
            s = (maxPixels / (size.width * size.height)).squareRoot()
        }
        let w = Int(size.width * s), h = Int(size.height * s)
        guard w > 0, h > 0,
              let bmp = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return [] }
        bmp.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        bmp.fill(CGRect(x: 0, y: 0, width: w, height: h))
        bmp.interpolationQuality = .high
        bmp.scaleBy(x: s, y: s)
        bmp.concatenate(transform)
        bmp.drawPDFPage(page)
        guard let image = bmp.makeImage() else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if !languages.isEmpty { request.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])

        return (request.results ?? []).compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string,
                  !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            // Vision's normalized boxes use a bottom-left origin, like PDF.
            let b = obs.boundingBox
            return Line(text: text, box: CGRect(
                x: b.minX * size.width, y: b.minY * size.height,
                width: b.width * size.width, height: b.height * size.height))
        }
    }
}

/// Page geometry copied onto each overlay page, so qpdf's overlay
/// placement is the identity transform.
struct PageBoxes {
    var media, crop, trim: CGRect

    static let letter: PageBoxes = {
        let r = CGRect(x: 0, y: 0, width: 612, height: 792)
        return PageBoxes(media: r, crop: r, trim: r)
    }()

    init(media: CGRect, crop: CGRect, trim: CGRect) {
        self.media = media; self.crop = crop; self.trim = trim
    }

    init(_ page: CGPDFPage) {
        self.init(media: page.getBoxRect(.mediaBox),
                  crop: page.getBoxRect(.cropBox),
                  trim: page.getBoxRect(.trimBox))
    }
}

/// Minimal PDF writer for the invisible text layer.
final class OverlayWriter {
    private let cjk: VisionOCR.CJK?
    private(set) var usedCJK = false
    private var pages: [(boxes: PageBoxes, rotation: Int32, content: String)] = []
    private lazy var helveticaWidths: [UInt8: CGFloat] = Self.measureHelvetica()

    init(cjk: VisionOCR.CJK?) { self.cjk = cjk }

    func addPage(boxes: PageBoxes, rotation: Int32, content: String) {
        pages.append((boxes, rotation, content))
    }

    /// Content stream drawing each line as invisible text (3 Tr), scaled
    /// horizontally (Tz) to span the recognized box.
    func content(for lines: [VisionOCR.Line], displayToPage m: CGAffineTransform) -> String {
        var s = "q \(n(m.a)) \(n(m.b)) \(n(m.c)) \(n(m.d)) \(n(m.tx)) \(n(m.ty)) cm\n"
        for line in lines {
            let size = max(line.box.height, 1)
            let baseline = line.box.minY + line.box.height * 0.2
            let font: String, hex: String, units: CGFloat

            if cjk != nil, line.text.data(using: .windowsCP1252) == nil {
                font = "F2"; usedCJK = true
                let utf16 = Array(line.text.utf16)
                hex = utf16.map { String(format: "%04X", $0) }.joined()
                units = CGFloat(utf16.count) * 1000
            } else {
                // Characters outside WinAnsi (for non-CJK languages) become "?".
                let bytes = line.text.data(using: .windowsCP1252, allowLossyConversion: true) ?? Data()
                font = "F1"
                hex = bytes.map { String(format: "%02X", $0) }.joined()
                units = bytes.reduce(0) { $0 + (helveticaWidths[$1] ?? 556) }
            }
            guard !hex.isEmpty, units > 0 else { continue }
            let natural = units / 1000 * size
            let tz = min(max(line.box.width / natural * 100, 1), 10_000)
            s += "BT 3 Tr /\(font) \(n(size)) Tf \(n(tz)) Tz \(n(line.box.minX)) \(n(baseline)) Td <\(hex)> Tj ET\n"
        }
        return s + "Q\n"
    }

    func write(to url: URL) throws {
        var objects: [Data] = []
        func add(_ s: String) -> Int { objects.append(Data(s.utf8)); return objects.count }
        func addStream(_ body: String) -> Int {
            let d = Data(body.utf8)
            var o = Data("<</Length \(d.count)>>stream\n".utf8)
            o.append(d)
            o.append(Data("\nendstream".utf8))
            objects.append(o)
            return objects.count
        }

        // Helvetica/WinAnsi with an explicit ToUnicode map: without one,
        // Ghostscript's UseOCR=AsNeeded would try to OCR the invisible glyphs.
        var map: [String] = []
        for code in 32...255 {
            if let s = String(data: Data([UInt8(code)]), encoding: .windowsCP1252),
               let u = s.utf16.first {
                map.append(String(format: "<%02X><%04X>", code, u))
            }
        }
        var cmap = "/CIDInit/ProcSet findresource begin 12 dict begin begincmap\n"
            + "/CIDSystemInfo<</Registry(Adobe)/Ordering(UCS)/Supplement 0>>def\n"
            + "/CMapName/Adobe-Identity-UCS def/CMapType 2 def\n"
            + "1 begincodespacerange <00><FF> endcodespacerange\n"
        for start in stride(from: 0, to: map.count, by: 100) {
            let part = map[start..<min(start + 100, map.count)]
            cmap += "\(part.count) beginbfchar\n" + part.joined(separator: "\n") + "\nendbfchar\n"
        }
        cmap += "endcmap CMapName currentdict/CMap defineresource pop end end"
        let toUnicode = addStream(cmap)
        let f1 = add("<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding/ToUnicode \(toUnicode) 0 R>>")

        var fonts = "/F1 \(f1) 0 R"
        if let cjk {
            // Unicode-based CMap: readers derive Unicode from it, so no ToUnicode
            // (PDFKit misreads an identity ToUnicode on these fonts).
            let desc = add("<</Type/FontDescriptor/FontName/\(cjk.baseFont)/Flags 4/FontBBox[0 -120 1000 880]"
                           + "/ItalicAngle 0/Ascent 880/Descent -120/CapHeight 700/StemV 80>>")
            let cid = add("<</Type/Font/Subtype/CIDFontType0/BaseFont/\(cjk.baseFont)"
                          + "/CIDSystemInfo<</Registry(Adobe)/Ordering(\(cjk.ordering))/Supplement \(cjk.supplement)>>"
                          + "/FontDescriptor \(desc) 0 R/DW 1000>>")
            let f2 = add("<</Type/Font/Subtype/Type0/BaseFont/\(cjk.baseFont)-\(cjk.cmap)"
                         + "/Encoding/\(cjk.cmap)/DescendantFonts[\(cid) 0 R]>>")
            fonts += "/F2 \(f2) 0 R"
        }

        let pagesID = add("")  // filled in once the kids are known
        var kids: [Int] = []
        for p in pages {
            let c = addStream(p.content)
            kids.append(add("<</Type/Page/Parent \(pagesID) 0 R"
                + "/MediaBox\(box(p.boxes.media))/CropBox\(box(p.boxes.crop))/TrimBox\(box(p.boxes.trim))"
                + "/Rotate \(p.rotation)/Resources<</Font<<\(fonts)>>>>/Contents \(c) 0 R>>"))
        }
        let kidRefs = kids.map { "\($0) 0 R" }.joined(separator: " ")
        objects[pagesID - 1] = Data("<</Type/Pages/Count \(kids.count)/Kids[\(kidRefs)]>>".utf8)
        let catalog = add("<</Type/Catalog/Pages \(pagesID) 0 R>>")

        var out = Data("%PDF-1.4\n".utf8)
        out.append(contentsOf: [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A])  // binary marker comment
        var offsets: [Int] = []
        for (i, o) in objects.enumerated() {
            offsets.append(out.count)
            out.append(Data("\(i + 1) 0 obj\n".utf8))
            out.append(o)
            out.append(Data("\nendobj\n".utf8))
        }
        let xref = out.count
        out.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for o in offsets { out.append(Data(String(format: "%010d 00000 n \n", o).utf8)) }
        out.append(Data("trailer\n<</Size \(objects.count + 1)/Root \(catalog) 0 R>>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        try out.write(to: url)
    }

    private func box(_ r: CGRect) -> String { "[\(n(r.minX)) \(n(r.minY)) \(n(r.maxX)) \(n(r.maxY))]" }

    private func n(_ v: CGFloat) -> String {
        let s = String(format: "%.3f", v)
        return s == "-0.000" ? "0" : s
    }

    /// Helvetica advance widths (per 1000 em) for WinAnsi codes.
    private static func measureHelvetica() -> [UInt8: CGFloat] {
        let font = CTFontCreateWithName("Helvetica" as CFString, 1000, nil)
        var widths: [UInt8: CGFloat] = [:]
        for code in 32...255 {
            guard let s = String(data: Data([UInt8(code)]), encoding: .windowsCP1252) else { continue }
            var chars = Array(s.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            guard CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count) else { continue }
            var adv = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyphs, &adv, 1)
            widths[UInt8(code)] = adv.width
        }
        return widths
    }
}
