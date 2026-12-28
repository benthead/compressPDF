import Foundation
import CompressPDFCore

/// Locates the bundled Ghostscript and its resources.
enum Toolbox {
    /// Contents/Helpers/gs inside the app; for development (`swift run`) set
    /// COMPRESSPDF_GS or build vendor/gs next to the package.
    static var gsURL: URL? {
        helper("gs", dev: "gs/bin/gs", env: "COMPRESSPDF_GS")
    }

    static var qpdfURL: URL? {
        helper("qpdf", dev: "qpdf/bin/qpdf", env: "COMPRESSPDF_QPDF")
    }

    private static func helper(_ name: String, dev: String, env: String) -> URL? {
        let fm = FileManager.default
        var candidates = [Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name)")]
        if let e = ProcessInfo.processInfo.environment[env] {
            candidates.insert(URL(fileURLWithPath: e), at: 0)
        }
        candidates.append(devVendor.appendingPathComponent(dev))
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    static var pdfaTemplateURL: URL? {
        let fm = FileManager.default
        return [
            Bundle.main.resourceURL?.appendingPathComponent("PDFA_def.ps"),
            devVendor.appendingPathComponent("gs/lib/PDFA_def.ps"),
        ].compactMap { $0 }.first { fm.fileExists(atPath: $0.path) }
    }

    static var tessdataURL: URL? {
        let fm = FileManager.default
        return [
            Bundle.main.resourceURL?.appendingPathComponent("tessdata"),
            devVendor.appendingPathComponent("tessdata"),
        ].compactMap { $0 }.first { fm.fileExists(atPath: $0.path) }
    }

    static var licensesURL: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Licenses")
    }

    /// Tesseract languages whose .traineddata is bundled.
    static var tesseractLanguages: [String] {
        guard let dir = tessdataURL,
              let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path)
        else { return [] }
        return files.filter { $0.hasSuffix(".traineddata") }
            .map { String($0.dropLast(".traineddata".count)) }
            .sorted()
    }

    private static var devVendor: URL {
        // .build/<config>/CompressPDF -> package root/vendor
        Bundle.main.executableURL!
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("vendor")
    }
}

struct GhostscriptError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Runs the bundled gs, reporting "Page N" progress and supporting cancellation.
enum GhostscriptRunner {

    static func run(
        _ arguments: [String],
        environment extra: [String: String] = [:],
        onPage: @escaping @Sendable (Int) -> Void
    ) async throws {
        guard let gs = Toolbox.gsURL else {
            throw GhostscriptError(message: "The bundled Ghostscript executable is missing.")
        }
        try await run(tool: gs, arguments, environment: extra, onPage: onPage)
    }

    static func run(
        tool: URL,
        _ arguments: [String],
        environment extra: [String: String] = [:],
        background: Bool = false,
        onPage: @escaping @Sendable (Int) -> Void = { _ in }
    ) async throws {
        let name = tool.lastPathComponent

        let process = Process()
        process.executableURL = tool
        if background { process.qualityOfService = .utility }
        process.arguments = arguments
        // Minimal, predictable environment: nothing from the user's shell.
        var env = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"] { env["TMPDIR"] = tmp }
        env.merge(extra) { _, new in new }
        process.environment = env

        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let stderrBuffer = LockedData()
        err.fileHandleForReading.readabilityHandler = { h in
            stderrBuffer.append(h.availableData)
        }
        let lineBuffer = LockedData()
        out.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            for line in lineBuffer.appendAndTakeLines(data) {
                if let n = GSArguments.pageNumber(fromLine: line[...]) { onPage(n) }
            }
            stderrBuffer.appendOutputTail(data)
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in c.resume() }
                do { try process.run() } catch {
                    process.terminationHandler = nil
                    c.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }

        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil

        if Task.isCancelled { throw CancellationError() }
        guard process.terminationStatus == 0 else {
            let text = stderrBuffer.text.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GhostscriptError(message: text.isEmpty
                ? "\(name) failed (exit \(process.terminationStatus))."
                : String(text.suffix(2000)))
        }
    }
}

/// Thread-safe byte buffer used by the pipe handlers.
final class LockedData: @unchecked Sendable {
    private var data = Data()
    private var tail = Data()
    private let lock = NSLock()

    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }

    /// Keeps the last few KB of stdout too: gs prints some errors there.
    func appendOutputTail(_ d: Data) {
        lock.lock(); tail.append(d); if tail.count > 4096 { tail = tail.suffix(4096) }; lock.unlock()
    }

    func appendAndTakeLines(_ d: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        data.append(d)
        var lines: [String] = []
        while let nl = data.firstIndex(of: 0x0A) {
            lines.append(String(decoding: data[data.startIndex..<nl], as: UTF8.self))
            data = Data(data[(nl + 1)...])
        }
        return lines
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        let errText = String(decoding: data, as: UTF8.self)
        let outText = String(decoding: tail, as: UTF8.self)
            .split(separator: "\n").filter { !$0.hasPrefix("Page ") && !$0.hasPrefix("Processing pages") }
            .joined(separator: "\n")
        return [outText, errText].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
