import AppKit
import CompressPDFCore
import PDFKit
import SwiftUI

struct Job: Identifiable, Equatable {
    enum Status: Equatable {
        case pending
        case running(stage: String, fraction: Double)
        case done(output: URL, size: Int64, warning: String?)
        case failed(String)
        case cancelled
    }

    let id = UUID()
    var input: URL
    var inputSize: Int64
    var pageCount: Int
    var status: Status = .pending

    var isFinished: Bool {
        switch status {
        case .done, .failed, .cancelled: return true
        default: return false
        }
    }
}

enum EstimateState: Equatable {
    case computing
    case ready(Estimator.Estimate)
    case unavailable
}

enum OutputMode: String, CaseIterable, Identifiable {
    case besideOriginal, folder
    var id: String { rawValue }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var jobs: [Job] = []
    @Published var selection: Job.ID?
    @Published var isRunning = false

    @Published var options: CompressionOptions {
        didSet {
            save()
            if Estimator.key(options) != estimateKey { scheduleEstimates() }
        }
    }
    /// Size estimates for pending files, for the current options.
    @Published var estimates: [Job.ID: EstimateState] = [:]
    private var estimateKey = ""
    private var estimator: Task<Void, Never>?
    @Published var outputMode: OutputMode {
        didSet { UserDefaults.standard.set(outputMode.rawValue, forKey: "outputMode") }
    }
    @Published var outputFolder: URL? {
        didSet { UserDefaults.standard.set(outputFolder?.path, forKey: "outputFolder") }
    }
    @Published var suffix: String {
        didSet { UserDefaults.standard.set(suffix, forKey: "suffix") }
    }

    let bundledTesseractLanguages = Toolbox.tesseractLanguages
    private var worker: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "options"),
           var o = try? JSONDecoder().decode(CompressionOptions.self, from: data) {
            // Settings saved before 2.0 became the default: move the old
            // 1.4 default to the latest version once.
            if d.integer(forKey: "settingsVersion") < 2, o.compatibility == "1.4" {
                o.compatibility = CompressionOptions.latestCompatibility
            }
            options = o
        } else {
            options = CompressionOptions()
        }
        outputMode = OutputMode(rawValue: d.string(forKey: "outputMode") ?? "") ?? .besideOriginal
        outputFolder = d.string(forKey: "outputFolder").map { URL(fileURLWithPath: $0) }
        suffix = d.string(forKey: "suffix") ?? "-compressed"
        d.set(2, forKey: "settingsVersion")
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(options) {
            UserDefaults.standard.set(data, forKey: "options")
        }
    }

    var selectedJob: Job? { jobs.first { $0.id == selection } }

    // MARK: Files

    func add(_ urls: [URL]) {
        var newIDs: [Job.ID] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let items = (FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?
                    .compactMap { $0 as? URL } ?? [])
                    .filter { $0.pathExtension.lowercased() == "pdf" }
                    .sorted { $0.path < $1.path }
                add(items)
                continue
            }
            guard url.pathExtension.lowercased() == "pdf",
                  !jobs.contains(where: { $0.input == url && !$0.isFinished }) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let pages = PDFDocument(url: url)?.pageCount ?? 0
            let job = Job(input: url, inputSize: size, pageCount: pages)
            jobs.append(job)
            newIDs.append(job.id)
        }
        if selection == nil { selection = newIDs.first }
        if !newIDs.isEmpty { scheduleEstimates(resetting: false) }
    }

    func remove(_ id: Job.ID) {
        guard let job = jobs.first(where: { $0.id == id }), !isActive(job) else { return }
        jobs.removeAll { $0.id == id }
        estimates[id] = nil
        if selection == id { selection = jobs.first?.id }
    }

    func clearFinished() {
        jobs.removeAll { $0.isFinished }
        if selectedJob == nil { selection = jobs.first?.id }
    }

    private func isActive(_ job: Job) -> Bool {
        if case .running = job.status { return true }
        return false
    }

    /// Anything not yet successfully compressed (failed/cancelled are retried).
    var canStart: Bool {
        jobs.contains { if case .done = $0.status { return false }; return true }
    }

    // MARK: Processing

    func start() {
        guard !isRunning else { return }
        // Re-queue failed/cancelled jobs so "Compress" retries them.
        for i in jobs.indices {
            switch jobs[i].status {
            case .failed, .cancelled: jobs[i].status = .pending
            default: break
            }
        }
        isRunning = true
        estimator?.cancel()
        let opts = options
        worker = Task { [weak self] in
            while let self, !Task.isCancelled,
                  let idx = self.jobs.firstIndex(where: { $0.status == .pending }) {
                let job = self.jobs[idx]
                let destination = self.destination(for: job.input)
                do {
                    let (size, warning) = try await Pipeline.process(
                        job: job, options: opts, destination: destination
                    ) { [weak self] stage, fraction in
                        Task { @MainActor in self?.update(job.id, .running(stage: stage, fraction: fraction)) }
                    }
                    self.update(job.id, .done(output: destination, size: size, warning: warning))
                } catch is CancellationError {
                    self.update(job.id, .cancelled)
                } catch {
                    self.update(job.id, .failed(error.localizedDescription))
                }
            }
            self?.isRunning = false
            self?.scheduleEstimates(resetting: false)
        }
    }

    // MARK: Estimates

    /// Estimates pending files one at a time in the background. Changing a
    /// size-relevant option restarts them (after a short pause, so quickly
    /// clicking through options doesn't start many runs).
    func scheduleEstimates(resetting: Bool = true) {
        estimator?.cancel()
        let key = Estimator.key(options)
        if resetting || key != estimateKey { estimates = [:] }
        estimateKey = key
        guard !isRunning else { return }
        let opts = options
        estimator = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            while !Task.isCancelled, let self,
                  let job = self.jobs.first(where: { $0.status == .pending && self.estimates[$0.id] == nil }) {
                self.estimates[job.id] = .computing
                do {
                    let e = try await Estimator.estimate(
                        input: job.input, inputSize: job.inputSize, pageCount: job.pageCount, options: opts)
                    if !Task.isCancelled { self.estimates[job.id] = .ready(e) }
                } catch {
                    // A cancelled run is redone by the next schedule.
                    self.estimates[job.id] = Task.isCancelled ? nil : .unavailable
                }
            }
        }
    }

    /// Sum of the estimates of all pending files, when every one is known.
    var totalEstimate: (before: Int64, after: Int64)? {
        let pending = jobs.filter { $0.status == .pending }
        guard !pending.isEmpty else { return nil }
        var before: Int64 = 0, after: Int64 = 0
        for job in pending {
            guard case .ready(let e) = estimates[job.id] else { return nil }
            before += job.inputSize
            after += e.size
        }
        return (before, after)
    }

    func cancel() {
        worker?.cancel()
        for i in jobs.indices where jobs[i].status == .pending {
            jobs[i].status = .cancelled
        }
    }

    private func update(_ id: Job.ID, _ status: Job.Status) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        // Late progress callbacks must not overwrite a final state.
        if case .running = status, jobs[i].isFinished { return }
        jobs[i].status = status
    }

    func destination(for input: URL) -> URL {
        let dir = (outputMode == .folder ? outputFolder : nil) ?? input.deletingLastPathComponent()
        let base = input.deletingPathExtension().lastPathComponent + suffix
        var url = dir.appendingPathComponent(base).appendingPathExtension("pdf")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) || url == input
                || jobs.contains(where: { if case .done(let o, _, _) = $0.status { return o == url }; return false }) {
            url = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension("pdf")
            n += 1
        }
        return url
    }

    // MARK: Result actions

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func open(_ url: URL) { NSWorkspace.shared.open(url) }

    /// Moves the original to the Trash and puts the result in its place.
    func replaceOriginal(_ id: Job.ID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }),
              case .done(let output, let size, let warning) = jobs[i].status else { return }
        let original = jobs[i].input
        do {
            try FileManager.default.trashItem(at: original, resultingItemURL: nil)
            try FileManager.default.moveItem(at: output, to: original)
            jobs[i].status = .done(output: original, size: size, warning: warning)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            outputFolder = url
            outputMode = .folder
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        if panel.runModal() == .OK { add(panel.urls) }
    }
}

/// OCR (optional), one Ghostscript pdfwrite pass, then qpdf linearization (optional).
enum Pipeline {
    static func writePDFADefinition(in work: URL) throws -> String {
        guard let template = Toolbox.pdfaTemplateURL,
              let text = try? String(contentsOf: template, encoding: .isoLatin1) else {
            throw GhostscriptError(message: "PDFA_def.ps is missing from the app.")
        }
        let def = work.appendingPathComponent("PDFA_def.ps")
        try GSArguments.pdfaDefinition(fromTemplate: text)
            .write(to: def, atomically: true, encoding: .isoLatin1)
        return def.path
    }

    private static func textLength(_ url: URL) -> Int {
        PDFDocument(url: url)?.string?.filter { !$0.isWhitespace }.count ?? 0
    }

    static func process(
        job: Job,
        options: CompressionOptions,
        destination: URL,
        progress: @escaping @Sendable (String, Double) -> Void
    ) async throws -> (size: Int64, warning: String?) {
        let fm = FileManager.default
        // Same volume as the destination when possible, so the final move is atomic.
        let work = (try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                appropriateFor: destination, create: true))
            ?? fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let keepWork = ProcessInfo.processInfo.environment["COMPRESSPDF_KEEP_WORK"] != nil
        defer {
            if keepWork { FileHandle.standardError.write(Data("work dir: \(work.path)\n".utf8)) }
            else { try? fm.removeItem(at: work) }
        }

        var source = job.input
        let pages = max(job.pageCount, 1)
        let ocr = options.ocrEnabled
        // Progress is split between OCR (first half) and compression (second).
        let compressBase = ocr ? 0.5 : 0.0
        let compressSpan = ocr ? 0.5 : 1.0

        var cjkTextLayer = false
        if ocr {
            let ocrOut = work.appendingPathComponent("ocr.pdf")
            switch options.ocrEngine {
            case .vision:
                guard let qpdf = Toolbox.qpdfURL else {
                    throw GhostscriptError(message: "The bundled qpdf executable is missing.")
                }
                let langs = options.ocrLanguages.compactMap { OCRLanguage.byTesseractCode($0)?.vision }
                let input = source
                let layer = work.appendingPathComponent("text-layer.pdf")
                let result = try await Task.detached(priority: .userInitiated) {
                    try VisionOCR.makeTextLayer(
                        input: input, output: layer, languages: langs,
                        onlyPagesWithoutText: options.ocrOnlyPagesWithoutText
                    ) { page, total in
                        progress("Recognizing text, page \(page) of \(total)",
                                 0.5 * Double(page - 1) / Double(max(total, 1)))
                    }
                }.value
                if result.pagesRecognized > 0 {
                    progress("Adding text layer…", 0.5)
                    try await GhostscriptRunner.run(
                        tool: qpdf, GSArguments.qpdfOverlay(input: input.path, overlay: layer.path, output: ocrOut.path))
                    cjkTextLayer = result.usedCJKFont
                } else {
                    try fm.copyItem(at: input, to: ocrOut)
                }
            case .tesseract:
                guard let tessdata = Toolbox.tessdataURL else {
                    throw GhostscriptError(message: "Tesseract language data is missing from the app.")
                }
                let available = Set(Toolbox.tesseractLanguages)
                let langs = options.ocrLanguages.filter(available.contains)
                let args = GSArguments.tesseractOCR(
                    input: source.path, output: ocrOut.path,
                    languages: langs.isEmpty ? ["eng"] : langs, tessdata: tessdata.path)
                progress("Recognizing text (Tesseract)…", 0)
                try await GhostscriptRunner.run(
                    args, environment: ["TESSDATA_PREFIX": tessdata.path]
                ) { page in
                    progress("Recognizing text, page \(page) of \(pages)",
                             0.5 * Double(page - 1) / Double(pages))
                }
            }
            source = ocrOut
        }

        try Task.checkCancellation()

        let pdfaDef = options.pdfaEnabled ? try writePDFADefinition(in: work) : nil

        let tmpOut = work.appendingPathComponent("out.pdf")
        // UseOCR=AsNeeded repairs fonts that lose their Unicode mapping in
        // PDF/A, but it would destroy a CJK text layer (no ToUnicode there).
        let tessdata = options.pdfaEnabled && !cjkTextLayer ? Toolbox.tessdataURL : nil
        var pdfwriteOptions = options
        let bundled = Set(Toolbox.tesseractLanguages)
        pdfwriteOptions.ocrLanguages = options.ocrLanguages.filter(bundled.contains)
        let args = GSArguments.pdfwrite(
            options: pdfwriteOptions, input: source.path, output: tmpOut.path,
            pdfaDefinition: pdfaDef, tessdata: tessdata?.path)
        progress("Compressing…", compressBase)
        try await GhostscriptRunner.run(
            args, environment: tessdata.map { ["TESSDATA_PREFIX": $0.path] } ?? [:]
        ) { page in
            progress("Compressing page \(page) of \(pages)",
                     compressBase + compressSpan * Double(page - 1) / Double(pages))
        }

        var final = tmpOut
        if options.linearize {
            guard let qpdf = Toolbox.qpdfURL else {
                throw GhostscriptError(message: "The bundled qpdf executable is missing.")
            }
            progress("Linearizing…", 0.99)
            let lin = work.appendingPathComponent("linearized.pdf")
            try await GhostscriptRunner.run(
                tool: qpdf, GSArguments.qpdfLinearize(input: tmpOut.path, output: lin.path))
            final = lin
        }

        guard let attrs = try? fm.attributesOfItem(atPath: final.path),
              let size = attrs[.size] as? Int64, size > 0 else {
            throw GhostscriptError(message: "Ghostscript produced no output.")
        }

        // Ghostscript's PDF/A mode can drop the Unicode mapping of some
        // TrueType fonts (common in PDFs made by macOS), so text that was
        // selectable no longer is. Detect it and tell the user.
        var warning: String?
        if options.pdfaEnabled {
            let before = textLength(source), after = textLength(final)
            if before >= 40, Double(after) < Double(before) * 0.5 {
                warning = "Some text may no longer be selectable after PDF/A conversion "
                    + "(Ghostscript could not recover the Unicode mapping of some fonts). "
                    + "Try “Embed selectable text” with “Only pages without text” turned off."
            }
        }

        try fm.moveItem(at: final, to: destination)
        return (size, warning)
    }
}
