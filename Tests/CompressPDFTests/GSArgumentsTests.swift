import XCTest
@testable import CompressPDFCore

final class GSArgumentsTests: XCTestCase {

    func testDefaultsMatchLinuxScriptExceptVersion() {
        let a = GSArguments.pdfwrite(options: .init(), input: "in.pdf", output: "out.pdf")
        XCTAssertEqual(a, [
            "-sDEVICE=pdfwrite", "-dCompatibilityLevel=2.0", "-dPDFSETTINGS=/ebook",
            "-dNOPAUSE", "-dBATCH", "-dSAFER", "-dAutoRotatePages=/None",
            "-sOutputFile=out.pdf", "in.pdf",
        ])
    }

    func testQualityAndCompatibility() {
        var o = CompressionOptions()
        o.quality = .standard
        o.compatibility = "1.7"
        let a = GSArguments.pdfwrite(options: o, input: "i", output: "o")
        XCTAssertTrue(a.contains("-dPDFSETTINGS=/default"))
        XCTAssertTrue(a.contains("-dCompatibilityLevel=1.7"))
    }

    func testPDF14RaisedForColourPreservingPresets() {
        var o = CompressionOptions()
        o.compatibility = "1.4"
        for q in [QualityPreset.printer, .prepress, .standard] {
            o.quality = q
            XCTAssertEqual(o.effectiveCompatibility, "1.5", q.rawValue)
            XCTAssertTrue(o.compatibilityRaised)
        }
        for q in [QualityPreset.screen, .ebook] {
            o.quality = q
            XCTAssertEqual(o.effectiveCompatibility, "1.4", q.rawValue)
        }
        o.quality = .printer
        o.compatibility = "1.7"
        XCTAssertEqual(o.effectiveCompatibility, "1.7")
        o.compatibility = "1.4"
        o.pdfaEnabled = true
        o.pdfaLevel = .a1b
        XCTAssertEqual(o.effectiveCompatibility, "1.4")
    }

    func testLinearizeUsesQpdfNotGhostscript() {
        var o = CompressionOptions()
        o.linearize = true
        XCTAssertFalse(GSArguments.pdfwrite(options: o, input: "i", output: "o").contains("-dFastWebView=true"))
        XCTAssertEqual(GSArguments.qpdfLinearize(input: "i", output: "o"), ["--linearize", "--newline-before-endstream", "--warning-exit-0", "i", "o"])
    }

    func testScreenImages() {
        var o = CompressionOptions()
        o.optimizeImagesForScreen = true
        let a = GSArguments.pdfwrite(options: o, input: "i", output: "o")
        for s in ["-dColorImageResolution=72", "-dGrayImageResolution=72",
                  "-dColorImageFilter=/DCTEncode", "-dMonoImageResolution=300"] {
            XCTAssertTrue(a.contains(s), s)
        }
    }

    func testPDFAForcesCompatibilityAndOrdersDefinitionBeforeInput() {
        var o = CompressionOptions()
        o.compatibility = "1.5"
        o.pdfaEnabled = true
        o.pdfaLevel = .a1b
        var a = GSArguments.pdfwrite(options: o, input: "in.pdf", output: "o", pdfaDefinition: "/t/PDFA_def.ps")
        XCTAssertTrue(a.contains("-dCompatibilityLevel=1.4"))
        XCTAssertTrue(a.contains("-dPDFA=1"))
        XCTAssertTrue(a.contains("-sColorConversionStrategy=RGB"))
        XCTAssertEqual(Array(a.suffix(3)), ["--permit-file-read=/t/PDFA_def.ps", "/t/PDFA_def.ps", "in.pdf"])

        o.pdfaLevel = .a3b
        a = GSArguments.pdfwrite(options: o, input: "in.pdf", output: "o", pdfaDefinition: "/t/d.ps")
        XCTAssertTrue(a.contains("-dCompatibilityLevel=1.7"))
        XCTAssertTrue(a.contains("-dPDFA=3"))
    }

    func testPDFAUsesOCRForFontsWithoutUnicode() {
        var o = CompressionOptions()
        o.pdfaEnabled = true
        o.ocrLanguages = ["fra", "eng"]
        let a = GSArguments.pdfwrite(options: o, input: "in.pdf", output: "o", pdfaDefinition: "/d.ps", tessdata: "/td")
        XCTAssertTrue(a.contains("-sUseOCR=AsNeeded"))
        XCTAssertTrue(a.contains("-sOCRLanguage=fra+eng"))
        XCTAssertTrue(a.contains("--permit-file-read=/td/"))
        XCTAssertEqual(a.last, "in.pdf")

        o.pdfaEnabled = false
        XCTAssertFalse(GSArguments.pdfwrite(options: o, input: "i", output: "o", tessdata: "/td").contains("-sUseOCR=AsNeeded"))
    }

    func testQpdfOverlay() {
        XCTAssertEqual(GSArguments.qpdfOverlay(input: "in.pdf", overlay: "t.pdf", output: "o.pdf"),
                       ["--warning-exit-0", "in.pdf", "--overlay", "t.pdf", "--", "o.pdf"])
    }

    func testExtractPages() {
        XCTAssertEqual(GSArguments.qpdfExtractPages(input: "i", pages: [1, 5], output: "o"),
                       ["--warning-exit-0", "--empty", "--pages", "i", "1,5", "--", "o"])
    }

    func testStratifiedSamplingIncludesHeavyPages() {
        // Every third page is a heavy photo page: evenly spaced sampling misses them.
        let weights: [Int64] = (0..<30).map { $0 % 3 == 1 ? 1_000_000 : 2_000 }
        let (a, b) = SizeModel.choosePages(weights: weights)
        let heavy = (a + b).filter { weights[$0 - 1] == 1_000_000 }
        XCTAssertGreaterThanOrEqual(heavy.count, 3)
        XCTAssertEqual(a.count, 6)
        XCTAssertEqual(Set(a).intersection(b), [])
        XCTAssertTrue((a + b).allSatisfy { (1...30).contains($0) })
    }

    func testExtrapolationSeparatesFixedCost() {
        // 50 KB of shared fonts + 10 KB per page.
        let e = SizeModel.extrapolate(totalPages: 100, pagesA: 6, compressedA: 110_000,
                                      pagesAB: 12, compressedAB: 170_000)
        XCTAssertEqual(e, 1_050_000)
    }

    func testPageWeightsFromQpdfJSON() {
        let json = """
        {"pages":[{"contents":["4 0 R"],"images":[{"object":"5 0 R"}]},{"contents":["6 0 R"],"images":[]}],
         "qpdf":[{},{"obj:4 0 R":{"stream":{"dict":{"/Length":100}}},
                    "obj:5 0 R":{"stream":{"dict":{"/Length":"7 0 R"}}},
                    "obj:7 0 R":{"value":5000},
                    "obj:6 0 R":{"stream":{"dict":{"/Length":30}}}}]}
        """
        XCTAssertEqual(SizeModel.pageWeights(qpdfJSON: Data(json.utf8)), [5100, 30])
    }

    func testTesseract() {
        let a = GSArguments.tesseractOCR(input: "i", output: "o", languages: ["fra", "eng"], tessdata: "/td")
        XCTAssertTrue(a.contains("-sDEVICE=pdfocr24"))
        XCTAssertTrue(a.contains("-sOCRLanguage=fra+eng"))
        XCTAssertTrue(a.contains("--permit-file-read=/td/"))
        XCTAssertEqual(a.last, "i")
    }

    func testPDFADefinitionRewrite() {
        let t = "/ICCProfile (srgb.icc) % Customise\n"
        XCTAssertEqual(GSArguments.pdfaDefinition(fromTemplate: t),
                       "/ICCProfile (%rom%iccprofiles/srgb.icc) % Customise\n")
    }

    func testPageParsing() {
        XCTAssertEqual(GSArguments.pageNumber(fromLine: "Page 12"), 12)
        XCTAssertNil(GSArguments.pageNumber(fromLine: "Processing pages 1 through 3."))
    }

    func testOptionsRoundTrip() throws {
        var o = CompressionOptions()
        o.ocrEnabled = true
        o.ocrEngine = .tesseract
        let d = try JSONEncoder().encode(o)
        XCTAssertEqual(try JSONDecoder().decode(CompressionOptions.self, from: d), o)
    }
}
