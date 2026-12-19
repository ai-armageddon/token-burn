import AppKit

/// Shared by the Deck, the status item and the app's keyboard shortcuts.
@MainActor
final class AppCommands: NSObject {
    private var restarting = false

    func addItems(to menu: NSMenu) {
        menu.addItem(withTitle: "Restart Token Burn", action: #selector(restart), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Token Burn", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    @objc private func restart() {
        guard !restarting else { return }
        restarting = true
        Task {
            do {
                try await Self.launchReplacement()
                NSApp.terminate(nil)
            } catch {
                restarting = false
                let alert = NSAlert()
                alert.messageText = "Couldn’t restart Token Burn"
                alert.informativeText = error.localizedDescription
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }

    private static func launchReplacement() async throws {
        let bundle = Bundle.main
        if bundle.bundleURL.pathExtension == "app" {
            // A normal open would just bring the current Deck to the front.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.promptsUserIfNeeded = false
            let replacement = try await NSWorkspace.shared.openApplication(at: bundle.bundleURL, configuration: configuration)
            guard !replacement.isTerminated, replacement.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                throw CocoaError(.executableLoad)
            }
        } else {
            // `swift run` launches the executable without an app bundle.
            guard let executable = bundle.executableURL else { throw CocoaError(.fileNoSuchFile) }
            let process = Process()
            process.executableURL = executable
            try process.run()
        }
    }
}
