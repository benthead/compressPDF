import Foundation

/// Pure functions that turn options into Ghostscript argument vectors.
public enum GSArguments {

    /// The final pdfwrite pass: compression, PDF/A and linearization.
    /// - Parameters:
    ///   - pdfaDefinition: path to a prepared PDFA_def.ps (required when PDF/A is on).
    ///   - tessdata: Tesseract data directory. With PDF/A, Ghostscript converts
    ///     some embedded TrueType fonts in a way that loses their Unicode
    ///     mapping; -sUseOCR=AsNeeded rebuilds it from the glyph shapes.
    public static func pdfwrite(
        options: CompressionOptions,
        input: String,
        output: String,
        pdfaDefinition: String? = nil,
        tessdata: String? = nil
    ) -> [String] {
        var a = [
            "-sDEVICE=pdfwrite",
            "-dCompatibilityLevel=\(options.effectiveCompatibility)",
            "-dPDFSETTINGS=/\(options.quality.rawValue)",
            "-dNOPAUSE", "-dBATCH", "-dSAFER",
            // pdfwrite otherwise re-orients pages by their text direction.
            "-dAutoRotatePages=/None",
        ]

        if options.optimizeImagesForScreen {
            for kind in ["Color", "Gray"] {
                a += [
                    "-dDownsample\(kind)Images=true",
                    "-d\(kind)ImageDownsampleType=/Bicubic",
                    "-d\(kind)ImageResolution=72",
                    "-d\(kind)ImageDownsampleThreshold=1.0",
                    "-dAutoFilter\(kind)Images=false",
                    "-d\(kind)ImageFilter=/DCTEncode",
                ]
            }
            // Bilevel (scanned text) images stay legible at 300 dpi.
            a += [
                "-dDownsampleMonoImages=true",
                "-dMonoImageDownsampleType=/Subsample",
                "-dMonoImageResolution=300",
            ]
        }

        if options.pdfaEnabled {
            a += [
                "-dPDFA=\(options.pdfaLevel.rawValue)",
                "-dPDFACompatibilityPolicy=1",
                "-sColorConversionStrategy=RGB",
            ]
            if let tessdata {
                a += [
                    "-sUseOCR=AsNeeded",
                    "-sOCRLanguage=\(ocrLanguageString(options.ocrLanguages))",
                    "--permit-file-read=\(directory(tessdata))",
                ]
            }
        }

        a.append("-sOutputFile=\(output)")

        if options.pdfaEnabled, let def = pdfaDefinition {
            a += ["--permit-file-read=\(def)", def]
        }
        a.append(input)
        return a
    }

    /// Linearization ("Fast Web View") with qpdf. Ghostscript's own
    /// -dFastWebView writes hint tables that qpdf and macOS reject.
    /// --newline-before-endstream keeps PDF/A files compliant (ISO 19005 6.1.7).
    public static func qpdfLinearize(input: String, output: String) -> [String] {
        ["--linearize", "--newline-before-endstream", "--warning-exit-0", input, output]
    }

    /// Stamps a text-only PDF (same page count and geometry) onto the input.
    public static func qpdfOverlay(input: String, overlay: String, output: String) -> [String] {
        ["--warning-exit-0", input, "--overlay", overlay, "--", output]
    }

    /// Copies the given 1-based pages into a new file (for size estimates).
    public static func qpdfExtractPages(input: String, pages: [Int], output: String) -> [String] {
        ["--warning-exit-0", "--empty", "--pages", input,
         pages.map(String.init).joined(separator: ","), "--", output]
    }

    /// OCR pass with Ghostscript's Tesseract-backed pdfocr24 device.
    /// Every page is rendered to an image with an invisible text layer.
    public static func tesseractOCR(
        input: String,
        output: String,
        languages: [String],
        tessdata: String,
        resolution: Int = 300
    ) -> [String] {
        let langs = languages.isEmpty ? ["eng"] : languages
        return [
            "-sDEVICE=pdfocr24",
            "-r\(resolution)",
            "-sOCRLanguage=\(ocrLanguageString(langs))",
            "-dNOPAUSE", "-dBATCH", "-dSAFER",
            "--permit-file-read=\(directory(tessdata))",
            "-sOutputFile=\(output)",
            input,
        ]
    }

    static func ocrLanguageString(_ langs: [String]) -> String {
        (langs.isEmpty ? ["eng"] : langs).joined(separator: "+")
    }

    static func directory(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }

    /// Ghostscript's stock PDFA_def.ps, with the ICC profile pointed at the
    /// sRGB profile compiled into the gs binary's ROM file system.
    public static func pdfaDefinition(fromTemplate template: String) -> String {
        template.replacingOccurrences(
            of: "/ICCProfile (srgb.icc)",
            with: "/ICCProfile (%rom%iccprofiles/srgb.icc)"
        )
    }

    /// Parses a "Page N" progress line from Ghostscript's stdout.
    public static func pageNumber(fromLine line: Substring) -> Int? {
        guard line.hasPrefix("Page ") else { return nil }
        return Int(line.dropFirst(5).trimmingCharacters(in: .whitespaces))
    }
}
