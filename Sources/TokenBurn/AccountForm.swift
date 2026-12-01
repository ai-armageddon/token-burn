import SwiftUI
import AppKit

struct AccountForm: View {
    @Environment(\.deckMetrics) private var metrics
    @ObservedObject var store: Store
    let original: Account?
    let done: (UUID?) -> Void
    let close: () -> Void
    @ViewState private var live = true
    @ViewState private var loginEmail = ""
    @ViewState private var loginProvider: Provider?
    @ViewState private var provider: Provider
    @ViewState private var label: String
    @ViewState private var tier: String
    @ViewState private var price: String
    @ViewState private var percent: String
    @ViewState private var period: String
    @ViewState private var hasReset: Bool
    @ViewState private var reset: Date
    @ViewState private var connectionMessage: String?
    @ViewState private var pendingRemoval: Account?

    init(store: Store, original: Account?, done: @escaping (UUID?) -> Void, close: @escaping () -> Void) {
        self.store = store
        self.original = original
        self.done = done
        self.close = close
        _provider = State(initialValue: original?.provider ?? .claude)
        _label = State(initialValue: original?.label ?? "")
        _tier = State(initialValue: original?.customTier ?? "")
        _price = State(initialValue: original?.customPrice ?? "")
        _percent = State(initialValue: original?.meter.map { $0.remaining.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never)) } ?? "")
        _period = State(initialValue: original?.meter?.title ?? "Weekly")
        _reset = State(initialValue: original?.meter?.reset ?? Date().addingTimeInterval(86400))
        _hasReset = State(initialValue: original?.meter?.reset != nil)
    }

    private var manual: Bool { original?.manual ?? !live }
    private var validPercent: Double? {
        guard let n = Double(percent.trimmingCharacters(in: .whitespaces)), n.isFinite, (0...100).contains(n) else { return nil }
        return n
    }
    var body: some View {
        VStack(alignment: .leading, spacing: metrics(9)) {
            HStack(spacing: metrics(8)) {
                Text(original == nil ? "Account settings" : "Edit account").font(.system(size: metrics(18), weight: .semibold, design: .default))
                Spacer()
                GlyphButton(symbol: "xmark", help: original == nil ? "Close account settings" : "Cancel") { close() }
            }
            if original == nil {
                Picker("Account source", selection: $live) {
                    Text("Accounts").tag(true)
                    Text("Manual entry").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
            }
            if original == nil && live {
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics(4)) {
                        accountSection("On the Deck", accounts: store.visible.filter { loginProvider == nil || $0.provider == loginProvider })
                        accountSection("Available to add", accounts: store.state.accounts.filter { $0.hidden && (loginProvider == nil || $0.provider == loginProvider) })
                    }
                }
                HStack(spacing: metrics(8)) {
                    Picker("Account provider", selection: $loginProvider) {
                        Text("Choose provider").tag(nil as Provider?)
                        ForEach(Provider.allCases) { Text($0.name).tag(Optional($0)) }
                    }.pickerStyle(.menu).labelsHidden().fixedSize()
                    if loginProvider == .claude {
                        TextField("Claude account email", text: $loginEmail).textFieldStyle(.roundedBorder)
                        Button("Add login") {
                            done(store.addClaudeProfile(loginEmail.trimmingCharacters(in: .whitespacesAndNewlines)))
                        }.disabled(!loginEmail.contains("@") || loginEmail.contains(" "))
                    } else if loginProvider != nil {
                        Text("Connect in CodexBar, then refresh accounts.")
                            .font(metrics.font(.callout)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                    if loginProvider != .claude { Spacer(minLength: 0) }
                }
                if let connectionMessage { Text(connectionMessage).font(metrics.font(.caption1)).foregroundStyle(.orange) }
                HStack(spacing: metrics(8)) {
                    Button(store.needsCodexBar ? "Set up CodexBar" : "Open CodexBar") {
                        if store.needsCodexBar { store.requestSetup(.codexbar); return }
                        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.steipete.codexbar")
                            ?? (FileManager.default.fileExists(atPath: "/Applications/CodexBar.app") ? URL(fileURLWithPath: "/Applications/CodexBar.app") : nil) {
                            NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, error in
                                if error != nil { DispatchQueue.main.async { connectionMessage = "Open CodexBar from Applications to manage logins." } }
                            }
                        } else { NSWorkspace.shared.open(URL(string: "https://codexbar.app")!) }
                    }
                    Spacer()
                    Button("Refresh accounts") { store.userRefresh() }.disabled(!store.refreshing.isEmpty)
                }
            } else {
                ScrollView {
                    Grid(alignment: .leading, horizontalSpacing: metrics(12), verticalSpacing: metrics(9)) {
                        GridRow {
                            Text("Provider")
                            if original == nil {
                                Picker("Provider", selection: $provider) {
                                    ForEach(Provider.allCases) { Text($0.name).tag($0) }
                                }.labelsHidden()
                            } else { Text(provider.name).foregroundStyle(provider.tint) }
                        }
                        GridRow {
                            Text("Label")
                            TextField("e.g. Personal, Studio", text: $label)
                        }
                        GridRow {
                            Text("Plan tier")
                            TextField(original?.reading?.plan ?? "e.g. Go Plus", text: $tier)
                        }
                        GridRow {
                            Text("Your price")
                            TextField("e.g. $20/mo or €180/year", text: $price)
                        }
                        if manual {
                            GridRow {
                                Text("Window")
                                Picker("Window", selection: $period) {
                                    ForEach(["Session", "Daily", "Weekly", "Monthly"], id: \.self) { Text($0) }
                                }.labelsHidden()
                            }
                            GridRow {
                                Text("Remaining")
                                HStack(spacing: metrics(8)) { TextField("0–100", text: $percent).frame(width: metrics(65)); Text("%") }
                            }
                            GridRow {
                                Text("Reset")
                                HStack(spacing: metrics(8)) {
                                    Toggle("Set reset", isOn: $hasReset).toggleStyle(.checkbox).labelsHidden()
                                    if hasReset { DatePicker("Reset date", selection: $reset).labelsHidden() }
                                }
                            }
                        }
                    }.font(metrics.font(.callout)).textFieldStyle(.roundedBorder).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: metrics(8)) {
                    if let original {
                        Button("Remove from Deck") { pendingRemoval = original }.buttonStyle(.link)
                    }
                    Spacer()
                    Button("Cancel") { close() }
                    Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(manual && validPercent == nil)
                }
            }
        }.tint(Color.signal).padding(metrics(16)).frame(maxHeight: .infinity, alignment: .top)
            .alert("Remove account from Deck?", isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ), presenting: pendingRemoval) { account in
                Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
                Button("Remove", role: .destructive) {
                    store.update(account.id) { $0.hidden = true }
                    if original != nil { done(nil) }
                }
            } message: { account in
                let identity = account.accountLabel.map { " (\($0))" } ?? ""
                Text("This hides \(account.name)\(identity) from the Deck. You can add it back in Account settings.")
            }
    }

    @ViewBuilder private func accountSection(_ title: String, accounts: [Account]) -> some View {
        if !accounts.isEmpty {
            Text(title).font(metrics.font(.callout)).fontWeight(.semibold).foregroundStyle(Color.quiet).padding(.top, metrics(4))
            ForEach(accounts) { account in
                HStack(spacing: metrics(8)) {
                    ProviderLogo(provider: account.provider, size: 14)
                    Text(account.name).font(metrics.font(.callout)).fontWeight(.semibold).lineLimit(1)
                    Text(account.accountLabel ?? (account.manual ? "Manual" : "Default account"))
                        .font(metrics.font(.callout)).foregroundStyle(Color.quiet).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if !account.hidden && loginProvider == nil {
                        GlyphButton(symbol: "chevron.up", help: "Move \(account.name) earlier") {
                            store.move(account.id, by: -1)
                        }.disabled(store.visible.first?.id == account.id)
                        GlyphButton(symbol: "chevron.down", help: "Move \(account.name) later") {
                            store.move(account.id, by: 1)
                        }.disabled(store.visible.last?.id == account.id)
                    }
                    if !account.hidden {
                        Button("View") { done(account.id) }.buttonStyle(.link).font(metrics.font(.callout))
                    }
                    Button(account.hidden ? "Add" : "Remove") {
                        if account.hidden { store.showAccount(account.id) }
                        else { pendingRemoval = account }
                    }.buttonStyle(.bordered).controlSize(metrics.scale < 0.85 ? .mini : metrics.scale > 1.3 ? .regular : .small)
                        .help(account.hidden ? "Add to Deck" : "Remove from Deck")
                }.padding(.vertical, metrics(2))
            }
        }
    }

    private func save() {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let tierInput = tier.trimmingCharacters(in: .whitespacesAndNewlines)
        let priceInput = price.trimmingCharacters(in: .whitespacesAndNewlines)
        let customTier = tierInput.isEmpty ? nil : tierInput
        let customPrice = priceInput.isEmpty ? nil : priceInput
        var reading: Reading?
        if manual {
            guard let number = validPercent else { return }
            reading = Reading(meters: [Meter(id: "manual", title: period, percent: 100 - number, reset: hasReset ? reset : nil)],
                              updated: Date(), source: "manual", estimated: false)
        }
        if let original {
            store.update(original.id) {
                $0.label = name
                $0.customTier = customTier
                $0.customPrice = customPrice
                if let reading { $0.reading = reading }
            }
            done(original.id)
        } else {
            let account = Account(provider: provider, label: name, manual: true, reading: reading, customTier: customTier, customPrice: customPrice)
            store.add(account)
            done(account.id)
        }
    }
}
