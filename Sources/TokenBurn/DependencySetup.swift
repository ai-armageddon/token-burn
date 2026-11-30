import SwiftUI
import Combine

struct DependencySetup: View {
    @Environment(\.deckMetrics) private var metrics
    @ObservedObject var store: Store
    let tool: LiveTool
    private let checks = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        let installing = store.installingTool == tool
        let homebrew = store.toolPaths.executable("brew") != nil
        VStack(alignment: .leading, spacing: metrics(12)) {
            Text(tool == .codexbar ? "Set up live tracking" : "Set up Claude sign-in")
                .font(.system(size: metrics(19), weight: .semibold))
            Text(tool == .codexbar
                 ? "Token Burn uses CodexBar to read your subscription allowances. You can also enter readings manually."
                 : "Claude Code opens the browser sign-in and keeps this Claude account in its own profile.")
                .font(metrics.font(.callout)).foregroundStyle(Color.quiet)
            if let message = store.setupMessage {
                Text(message).font(metrics.font(.caption1)).foregroundStyle(.orange).textSelection(.enabled)
            } else if homebrew && !installing {
                Text("Installs with Homebrew when you choose Install.").font(metrics.font(.caption1)).foregroundStyle(Color.quiet)
            } else if !homebrew {
                Text(tool == .codexbar ? "Download CodexBar and move it to Applications. This panel detects it automatically."
                     : "Follow the official Claude Code installation instructions. Sign-in resumes when the CLI is available.")
                    .font(metrics.font(.caption1)).foregroundStyle(Color.quiet)
            }
            HStack(spacing: metrics(8)) {
                if installing {
                    ProgressView().controlSize(.small)
                    Text("Installing \(tool.name)…").font(metrics.font(.callout))
                } else if homebrew {
                    Button("Install \(tool.name)") { store.installDependency(tool) }
                        .buttonStyle(.borderedProminent).tint(Color.signal)
                        .help("Run brew install --cask \(tool.cask)")
                } else {
                    Link(tool == .codexbar ? "Download CodexBar" : "Get Claude Code", destination: tool.instructions)
                        .buttonStyle(.borderedProminent).tint(Color.signal)
                }
                Spacer()
                Button("Later") { store.dismissSetup() }
            }
            HStack(spacing: metrics(14)) {
                Button("Check again") { store.checkSetup(showMissingMessage: true) }
                    .buttonStyle(.link).disabled(installing)
                if homebrew { Link("Official installation page ↗", destination: tool.instructions) }
            }.font(metrics.font(.caption1))
            Spacer(minLength: 0)
        }.padding(metrics(16)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onReceive(checks) { _ in store.checkSetup() }
    }
}
