import AppKit
import SwiftUI

struct CompressPDFApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Compress PDF", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 860, minHeight: 600)
                .onAppear {
                    delegate.model = model
                    model.add(delegate.pendingURLs)
                    delegate.pendingURLs = []
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add PDFs…") { model.chooseFiles() }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .help) {
                Divider()
                Button("Third-Party Licenses") {
                    if let url = Toolbox.licensesURL { NSWorkspace.shared.open(url) }
                }
                Button("Compress PDF Source Code") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/benthead/compressPDF")!)
                }
                Button("Ghostscript Source Code") {
                    // Each release carries the exact Ghostscript source it was built from.
                    NSWorkspace.shared.open(URL(string: "https://github.com/benthead/compressPDF/releases")!)
                }
            }
        }
    }
}

/// Receives PDFs dropped on the Dock icon or opened with "Open With".
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    var pendingURLs: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        if let model {
            Task { @MainActor in model.add(urls) }
        } else {
            pendingURLs += urls
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched via `swift run` (no bundle): become a regular app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
