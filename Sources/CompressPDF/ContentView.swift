import CompressPDFCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HSplitView {
            OptionsView()
                .frame(minWidth: 320, idealWidth: 340, maxWidth: 380)

            VStack(spacing: 0) {
                VSplitView {
                    FileListView()
                        .frame(minHeight: 150, idealHeight: 210)
                    PreviewPane()
                        .frame(minHeight: 240)
                }
                Divider()
                CompressBar()
            }
            .frame(minWidth: 460)
        }
        .onAppear {
            // Don't let the suffix field grab focus (and scroll the options) at launch.
            DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
    }
}

// MARK: - Compress button

struct CompressBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            Text(summary)
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(Tip.estimate)
            if model.isRunning {
                Button(role: .cancel) { model.cancel() } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .controlSize(.large)
                .keyboardShortcut(.escape, modifiers: [])
                .help(Tip.stop)
            } else {
                Button { model.start() } label: {
                    Label("Compress All PDFs", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canStart)
                .help(Tip.compress)
            }
        }
        .padding(12)
    }

    private var summary: String {
        let pending = model.jobs.filter { $0.status == .pending }.count
        if model.isRunning {
            let done = model.jobs.filter { if case .done = $0.status { return true }; return false }.count
            return "Compressing… \(done) of \(model.jobs.count) done"
        }
        if model.jobs.isEmpty { return "Add PDFs to get started." }
        if pending == 0 { return model.canStart ? "Ready to retry." : "All files are compressed." }
        let files = "\(pending) file\(pending == 1 ? "" : "s") to compress"
        if let t = model.totalEstimate {
            return "\(files) · estimated \(Fmt.bytes(t.before)) → ≈ \(Fmt.bytes(t.after)) (\(Fmt.change(t.before, t.after)))"
        }
        return files + " · estimating size…"
    }
}

// MARK: - File list

struct FileListView: View {
    @EnvironmentObject var model: AppModel
    @State private var targeted = false

    var body: some View {
        Group {
            if model.jobs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.doc").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text("Drop PDFs or folders here").font(.headline)
                    Button("Choose Files…") { model.chooseFiles() }
                        .help(Tip.add)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
                        .foregroundStyle(targeted ? Color.accentColor : .secondary.opacity(0.4))
                        .padding(14))
            } else {
                List(selection: $model.selection) {
                    ForEach(model.jobs) { job in
                        JobRow(job: job, estimate: model.estimates[job.id]) { model.remove(job.id) }
                            .tag(job.id)
                            .contextMenu {
                                if case .done(let out, _, _) = job.status {
                                    Button("Show in Finder") { model.reveal(out) }
                                }
                                Button("Remove from List") { model.remove(job.id) }
                            }
                    }
                    .onDelete { idx in idx.map { model.jobs[$0].id }.forEach(model.remove) }

                    HStack {
                        Button { model.chooseFiles() } label: {
                            Label("Add PDFs…", systemImage: "plus.circle.fill")
                        }
                        .help(Tip.add)
                        Spacer()
                        if model.jobs.contains(where: \.isFinished) {
                            Button("Clear Finished") { model.clearFinished() }
                                .help(Tip.clearFinished)
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.isRunning)
                    .padding(.vertical, 4)
                }
                .overlay(targeted ? RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 3) : nil)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.add([url]) } }
                }
            }
            return true
        }
    }
}

struct JobRow: View {
    let job: Job
    let estimate: EstimateState?
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            icon.frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.input.lastPathComponent).lineLimit(1).truncationMode(.middle)
                detail.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(isRunning)
            .help(Tip.removeFile)
        }
        .padding(.vertical, 2)
    }

    private var isRunning: Bool {
        if case .running = job.status { return true }
        return false
    }

    @ViewBuilder private var icon: some View {
        switch job.status {
        case .pending: Image(systemName: "doc").foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.small)
        case .done(_, let size, let warning):
            let ok = size < job.inputSize && warning == nil
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .cancelled: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var detail: some View {
        switch job.status {
        case .pending:
            HStack(spacing: 0) {
                Text("\(Fmt.bytes(job.inputSize)) · \(job.pageCount) page\(job.pageCount == 1 ? "" : "s")")
                EstimateText(job: job, estimate: estimate)
            }
        case .running(let stage, let fraction):
            VStack(alignment: .leading, spacing: 2) {
                ProgressView(value: fraction).progressViewStyle(.linear)
                Text(stage)
            }
        case .done(_, let size, _):
            Text("\(Fmt.bytes(job.inputSize)) → \(Fmt.bytes(size)) (\(Fmt.change(job.inputSize, size)))")
        case .failed(let msg): Text(msg).lineLimit(2).foregroundStyle(.red)
        case .cancelled: Text("Cancelled")
        }
    }
}

/// " · est. ≈ 1.2 MB (40% smaller)" for a pending file.
struct EstimateText: View {
    let job: Job
    let estimate: EstimateState?

    var body: some View {
        switch estimate {
        case .ready(let e):
            Text(" · est. ≈ \(Fmt.bytes(e.size)) (\(Fmt.change(job.inputSize, e.size)))")
                .foregroundStyle(Double(e.size) < Double(job.inputSize) * 0.98 ? Color.green : .orange)
                .help(e.isWholeFile
                      ? "Estimated by compressing the whole file with the current settings."
                      : "Estimated from \(e.sampledPages) of \(e.totalPages) pages compressed with the current settings.")
        case .computing:
            Text(" · estimating…")
        case .unavailable:
            Text(" · no estimate").help("This file could not be estimated; it may still compress fine.")
        case nil:
            EmptyView()
        }
    }
}

// MARK: - Options

struct OptionsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("Compression") {
                Picker("Quality", selection: $model.options.quality) {
                    ForEach(QualityPreset.allCases) { Text($0.title).tag($0) }
                }
                .help(Tip.quality)
                Picker("Compatibility", selection: $model.options.compatibility) {
                    ForEach(CompressionOptions.compatibilityLevels, id: \.self) { Text("PDF \($0)").tag($0) }
                }
                .disabled(model.options.pdfaEnabled)
                .help(model.options.pdfaEnabled ? Tip.compatibilityPDFA : Tip.compatibility)
                if model.options.compatibilityRaised {
                    Text("PDF 1.5 will be used with this Quality setting.")
                        .font(.caption).foregroundStyle(.secondary)
                        .help(Tip.compatibilityRaised)
                }
                Toggle("Optimize Images for Screen", isOn: $model.options.optimizeImagesForScreen)
                    .help(Tip.screenImages)
            }

            Section("Export") {
                HStack {
                    Toggle("Create PDF/A", isOn: $model.options.pdfaEnabled)
                        .help(Tip.pdfa)
                    Spacer()
                    Picker("", selection: $model.options.pdfaLevel) {
                        ForEach(PDFALevel.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(!model.options.pdfaEnabled)
                    .help(Tip.pdfaLevel)
                }
                Toggle("Create Linearized PDF (Fast Web View)", isOn: $model.options.linearize)
                    .help(Tip.linearize)
            }

            Section("Selectable Text (OCR)") {
                Toggle("Embed selectable text", isOn: $model.options.ocrEnabled)
                    .help(Tip.ocr)
                if model.options.ocrEnabled {
                    Picker("Engine", selection: $model.options.ocrEngine) {
                        ForEach(OCREngine.allCases) { Text($0.title).tag($0) }
                    }
                    .help(Tip.engine)
                    Picker("Language", selection: primaryLanguage) {
                        ForEach(languages) { Text($0.name).tag($0.tesseract) }
                    }
                    .help(model.options.ocrEngine == .tesseract ? Tip.languageTesseract : Tip.language)
                    if model.options.ocrEngine == .vision {
                        Toggle("Only pages without text", isOn: $model.options.ocrOnlyPagesWithoutText)
                            .help(Tip.onlyPagesWithoutText)
                    } else {
                        Label("Tesseract turns every page into an image with a text layer. Vector text and graphics become pixels.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                            .help(Tip.engine)
                    }
                }
            }

            Section("Output") {
                Picker("Save to", selection: $model.outputMode) {
                    Text("Same folder as original").tag(OutputMode.besideOriginal)
                    Text(model.outputFolder?.lastPathComponent ?? "Choose folder…").tag(OutputMode.folder)
                }
                .help(Tip.saveTo)
                .onChange(of: model.outputMode) { mode in
                    if mode == .folder, model.outputFolder == nil { model.chooseOutputFolder() }
                    if mode == .folder, model.outputFolder == nil { model.outputMode = .besideOriginal }
                }
                if model.outputMode == .folder {
                    Button("Change Folder…") { model.chooseOutputFolder() }
                        .help(model.outputFolder.map { "\(Tip.changeFolder)\n\nCurrent: \($0.path)" } ?? Tip.changeFolder)
                }
                TextField("File name suffix", text: $model.suffix)
                    .help(Tip.suffix)
            }
        }
        .formStyle(.grouped)
        .disabled(model.isRunning)
    }

    private var languages: [OCRLanguage] {
        guard model.options.ocrEngine == .tesseract else { return OCRLanguage.all }
        let bundled = Set(model.bundledTesseractLanguages)
        return OCRLanguage.all.filter { bundled.contains($0.tesseract) }
    }

    private var primaryLanguage: Binding<String> {
        Binding {
            let current = model.options.ocrLanguages.first ?? "eng"
            return languages.contains { $0.tesseract == current } ? current : (languages.first?.tesseract ?? "eng")
        } set: {
            model.options.ocrLanguages = [$0] + ($0 == "eng" ? [] : ["eng"])
        }
    }
}

// MARK: - Preview

struct PreviewPane: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmReplace = false

    var body: some View {
        if let job = model.selectedJob {
            VStack(spacing: 0) {
                header(job)
                Divider()
                switch job.status {
                case .done(let out, _, _):
                    PDFKitView(url: out)
                default:
                    PDFKitView(url: job.input)
                        .overlay(alignment: .top) {
                            Text("Original").font(.caption.bold())
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.thinMaterial, in: Capsule()).padding(8)
                        }
                }
            }
        } else {
            Text("Select a file to preview it")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func header(_ job: Job) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(job.input.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if case .done(_, let size, _) = job.status {
                    Text("\(Fmt.bytes(job.inputSize)) → \(Fmt.bytes(size)) · \(Fmt.change(job.inputSize, size))")
                        .foregroundStyle(size < job.inputSize ? Color.green : .orange)
                        .fixedSize()
                } else if job.status == .pending, case .ready(let e) = model.estimates[job.id] {
                    Text("\(Fmt.bytes(job.inputSize)) → ≈ \(Fmt.bytes(e.size)) · \(Fmt.change(job.inputSize, e.size)) (estimate)")
                        .foregroundStyle(.secondary).fixedSize()
                        .help(Tip.estimate)
                } else {
                    Text(Fmt.bytes(job.inputSize)).foregroundStyle(.secondary).fixedSize()
                }
            }
            switch job.status {
            case .done(let out, let size, let warning):
                if let warning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                if size >= job.inputSize {
                    Text("The result is not smaller than the original; keeping the original may be better.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Text(out.path).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 8)
                    Button("Open") { model.open(out) }
                        .help(Tip.open)
                    Button("Show in Finder") { model.reveal(out) }
                        .help(Tip.reveal)
                    if out != job.input {
                        Button("Replace Original…") { confirmReplace = true }
                        .help(Tip.replace)
                            .confirmationDialog("Replace \(job.input.lastPathComponent)?", isPresented: $confirmReplace) {
                                Button("Move Original to Trash and Replace", role: .destructive) {
                                    model.replaceOriginal(job.id)
                                }
                            } message: {
                                Text("The original is moved to the Trash and the compressed file takes its name.")
                            }
                    }
                }
                .controlSize(.small)
            case .failed(let msg):
                ScrollView { Text(msg).font(.caption.monospaced()).textSelection(.enabled) }
                    .frame(maxHeight: 80)
            default:
                EmptyView()
            }
        }
        .padding(12)
    }
}

struct PDFKitView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = .underPageBackgroundColor
        return v
    }

    func updateNSView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
    }
}

enum Fmt {
    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
    static func change(_ before: Int64, _ after: Int64) -> String {
        guard before > 0 else { return "" }
        let pct = Double(before - after) / Double(before) * 100
        if abs(pct) < 2 { return "about the same" }
        return pct >= 0 ? String(format: "%.0f%% smaller", pct) : String(format: "%.0f%% larger", -pct)
    }
}
