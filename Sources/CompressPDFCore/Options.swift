import Foundation

/// Ghostscript -dPDFSETTINGS presets.
public enum QualityPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case screen, ebook, printer, prepress
    case standard = "default"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screen: return "Screen (72 dpi, smallest)"
        case .ebook: return "eBook (150 dpi)"
        case .printer: return "Printer (300 dpi)"
        case .prepress: return "Prepress (300 dpi, colour-preserving)"
        case .standard: return "Default (light compression)"
        }
    }
}

public enum PDFALevel: Int, CaseIterable, Codable, Identifiable, Sendable {
    case a1b = 1, a2b = 2, a3b = 3
    public var id: Int { rawValue }
    public var title: String { "PDF/A-\(rawValue)b" }
    /// PDF/A-1 is based on PDF 1.4; PDF/A-2 and -3 on PDF 1.7.
    public var requiredCompatibility: String { self == .a1b ? "1.4" : "1.7" }
}

public enum OCREngine: String, CaseIterable, Codable, Identifiable, Sendable {
    case vision, tesseract
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .vision: return "Apple Vision (keeps vector pages)"
        case .tesseract: return "Tesseract (rasterizes pages)"
        }
    }
}

/// A language the user can pick for OCR, with the code each engine expects.
public struct OCRLanguage: Hashable, Identifiable, Sendable {
    public let name: String
    public let tesseract: String   // traineddata name, e.g. "eng"
    public let vision: String      // BCP-47, e.g. "en-US"
    public var id: String { tesseract }

    public static let all: [OCRLanguage] = [
        .init(name: "English", tesseract: "eng", vision: "en-US"),
        .init(name: "French", tesseract: "fra", vision: "fr-FR"),
        .init(name: "German", tesseract: "deu", vision: "de-DE"),
        .init(name: "Spanish", tesseract: "spa", vision: "es-ES"),
        .init(name: "Italian", tesseract: "ita", vision: "it-IT"),
        .init(name: "Portuguese", tesseract: "por", vision: "pt-BR"),
        .init(name: "Dutch", tesseract: "nld", vision: "nl-NL"),
        .init(name: "Chinese (Simplified)", tesseract: "chi_sim", vision: "zh-Hans"),
        .init(name: "Japanese", tesseract: "jpn", vision: "ja-JP"),
        .init(name: "Korean", tesseract: "kor", vision: "ko-KR"),
    ]

    public static func byTesseractCode(_ code: String) -> OCRLanguage? {
        all.first { $0.tesseract == code }
    }
}

public struct CompressionOptions: Codable, Equatable, Sendable {
    public var quality: QualityPreset = .ebook
    public var compatibility: String = CompressionOptions.latestCompatibility
    public var pdfaEnabled = false
    public var pdfaLevel: PDFALevel = .a2b
    public var linearize = false
    public var optimizeImagesForScreen = false
    public var ocrEnabled = false
    public var ocrEngine: OCREngine = .vision
    /// Tesseract codes ("eng", "fra"…), in priority order.
    public var ocrLanguages: [String] = ["eng"]
    public var ocrOnlyPagesWithoutText = true

    public init() {}

    public static let compatibilityLevels = ["1.4", "1.5", "1.6", "1.7", "2.0"]
    /// The newest version Ghostscript writes; the default.
    public static let latestCompatibility = "2.0"

    /// The compatibility level actually passed to Ghostscript.
    public var effectiveCompatibility: String {
        if pdfaEnabled { return pdfaLevel.requiredCompatibility }
        return compatibilityRaised ? "1.5" : compatibility
    }

    /// PDF 1.4 cannot hold ICC v4 colour profiles (e.g. Display P3 in
    /// iPhone photos and Mac screenshots). With presets that keep colours
    /// unchanged, Ghostscript then re-renders such images at 720 dpi as
    /// thousands of strips, making files ~100x larger. PDF 1.5 avoids it.
    /// (Screen and eBook convert colours to sRGB, and PDF/A converts to
    /// RGB, so they are not affected.)
    public var compatibilityRaised: Bool {
        !pdfaEnabled && compatibility == "1.4" && [.printer, .prepress, .standard].contains(quality)
    }
}
