import SwiftUI
import AppKit
private enum PanelPage: Equatable {
    case deck, detail(UUID), edit(UUID), accounts
}

struct Widget: View {
    @Environment(\.deckMetrics) private var metrics
    @ObservedObject var store: Store
    let resize: (CGSize) -> Void
    let minimize: () -> Void
    let showAppMenu: (CGPoint) -> Void
    @ViewState private var powerMenuAnchor: CGPoint = .zero
    @AppStorage(DeckLayout.compactKey) private var prefersCompact = false
    @AppStorage(DeckLayout.verticalKey) private var prefersVertical = false
    private var showingDeck: Bool { page == .deck && store.setupTool == nil }
    private var layout: DeckLayout {
        DeckLayout(vertical: prefersVertical && showingDeck, compact: prefersCompact && showingDeck, accountCount: store.visible.count)
    }
    private var size: CGSize { CGSize(width: layout.width, height: height) }
    @ViewState private var page: PanelPage = .deck
    @ViewState private var group = 0
    private var groupCount: Int { max(1, (store.visible.count + DeckLayout.pageSize - 1) / DeckLayout.pageSize) }
    private var height: CGFloat {
        if store.setupTool != nil { return 276 }
        switch page {
        case .deck: return layout.size.height
        case .detail: return 505
        case .edit: return 535
        case .accounts: return 428
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(.white.opacity(0.08)).frame(height: metrics(1))
            if let tool = store.setupTool {
                DependencySetup(store: store, tool: tool)
            } else if page == .accounts {
                AccountForm(store: store, original: nil, done: navigate, close: { page = .deck })
            } else {
                deckContents
            }
        }.frame(width: metrics(size.width), height: metrics(size.height), alignment: .top)
            .foregroundStyle(Color.ink).background(Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: metrics(11)))
            .overlay { RoundedRectangle(cornerRadius: metrics(11)).strokeBorder(.white.opacity(0.14), lineWidth: metrics(1)).allowsHitTesting(false) }
            .font(metrics.font(.body))
            .controlSize(metrics.controlSize)
            .preferredColorScheme(.dark)
            .onChange(of: size, initial: true) { _, value in resize(value) }
            .onChange(of: store.setupTool) { old, new in
                if old == .codexbar, new == nil, !store.needsCodexBar, page == .deck { page = .accounts }
            }
            .onChange(of: groupCount) { _, value in group = min(group, value - 1) }
            .onExitCommand {
                if store.setupTool != nil { store.dismissSetup() }
                page = .deck
            }
            .alert("Account storage", isPresented: Binding(get: { store.storageIssue != nil }, set: { if !$0 { store.storageIssue = nil } })) {
                Button("OK") { store.storageIssue = nil }
            } message: { Text(store.storageIssue ?? "") }
    }

    private var topBar: some View {
        Group {
            if layout.slim {
                VStack(spacing: metrics(2)) {
                    HStack(spacing: metrics(3)) { windowControls }
                    HStack(spacing: metrics(3)) { accountControls }
                }.padding(.vertical, metrics(3))
            } else {
                HStack(spacing: metrics(3)) {
                    windowControls
                    accountControls
                }
            }
        }.padding(.horizontal, metrics(layout.headerInset)).frame(height: metrics(layout.headerHeight))
    }

    @ViewBuilder private var windowControls: some View {
        let layout = self.layout
        let narrow = layout.compact || layout.vertical
        HStack(spacing: metrics(layout.slim ? 4 : 5)) {
            Canvas { context, _ in
                for x in [0, 4] {
                    for y in [0, 4, 8] {
                        let dot = CGRect(x: metrics(CGFloat(x)), y: metrics(CGFloat(y)), width: metrics(2), height: metrics(2))
                        context.fill(Path(ellipseIn: dot), with: .color(.quiet))
                    }
                }
            }.frame(width: metrics(7), height: metrics(10)).accessibilityHidden(true)
            Image(nsImage: TokenBurnMark.image).resizable().renderingMode(.original)
                .frame(width: metrics(narrow ? 16 : 22), height: metrics(narrow ? 16 : 22))
                .accessibilityHidden(true)
            if !narrow { Text("TOKEN BURN").font(.system(size: metrics(14), weight: .black)).tracking(metrics(-0.5)) }
            if !narrow { Divider().frame(height: metrics(12)).padding(.horizontal, metrics(2)) }
            if !layout.slim {
                Text(store.setupTool == nil ? "Deck" : "Setup").font(.system(size: metrics(narrow ? 11 : 13), weight: .semibold))
                    .foregroundStyle(Color.quiet)
                Spacer(minLength: 0)
            }
        }.frame(maxHeight: .infinity).overlay { WindowDragArea().frame(maxWidth: .infinity, maxHeight: .infinity) }
        GlyphButton(symbol: "minus", help: "Minimize Token Burn", action: minimize)
        GlyphButton(symbol: layout.compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                    help: layout.compact ? "Expand widget" : "Make widget compact") {
            prefersCompact = !layout.compact
            page = .deck
        }
        .disabled(store.setupTool != nil)
        if showingDeck {
            GlyphButton(symbol: layout.vertical ? "rectangle.split.2x1" : "rectangle.split.1x2",
                        help: layout.vertical ? "Switch to horizontal layout" : "Switch to vertical layout",
                        lit: layout.vertical) {
                prefersVertical.toggle()
            }
        }
    }

    @ViewBuilder private var accountControls: some View {
        GlyphButton(symbol: store.state.pinned ? "pin.fill" : "pin", help: store.state.pinned ? "Unpin window" : "Keep above other windows", lit: store.state.pinned) {
            store.setPinned(!store.state.pinned)
        }
        GlyphButton(symbol: "arrow.clockwise", help: store.needsCodexBar ? "Set up live tracking" : "Refresh all accounts") { store.userRefresh() }
            .disabled(!store.refreshing.isEmpty)
        GlyphButton(symbol: "gearshape", help: "Account settings", lit: page == .accounts) {
            if store.setupTool != nil { store.dismissSetup() }
            page = page == .accounts ? .deck : .accounts
        }
        GlyphButton(symbol: "power", help: "Restart or quit Token Burn") { showAppMenu(powerMenuAnchor) }
            .onGeometryChange(for: CGPoint.self) { proxy in
                let frame = proxy.frame(in: .global)
                return CGPoint(x: frame.minX, y: frame.maxY)
            } action: { powerMenuAnchor = $0 }
    }

    @ViewBuilder private var deckContents: some View {
        let layout = self.layout
        let stack = layout.vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: metrics(6)))
        let accounts = Array(store.visible.dropFirst(min(group, groupCount - 1) * DeckLayout.pageSize).prefix(DeckLayout.pageSize))
        stack {
            ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                let duplicates = store.visible.filter { $0.provider == account.provider }.count > 1
                RingTile(account: account, layout: layout, subtitle: subtitle(account, duplicates: duplicates), selected: page == .detail(account.id), drop: { dragged in
                    withAnimation(.easeOut(duration: 0.16)) { store.move(dragged, to: account.id) }
                }) {
                    page = page == .detail(account.id) ? .deck : .detail(account.id)
                }
                .overlay(alignment: layout.vertical ? .bottom : .trailing) {
                    if index + 1 < accounts.count {
                        if layout.vertical {
                            Rectangle().fill(.white.opacity(0.08)).frame(height: metrics(1))
                                .padding(.horizontal, metrics(6)).allowsHitTesting(false)
                        } else if accounts[index + 1].provider != account.provider {
                            Rectangle().fill(.white.opacity(0.22)).frame(width: metrics(1), height: metrics(layout.compact ? 38 : 62))
                                .offset(x: metrics(3.5)).allowsHitTesting(false)
                        }
                    }
                }
            }
            if store.visible.isEmpty {
                Button(layout.slim ? "Add account" : "Add an account") { page = .accounts }.buttonStyle(.bordered)
            }
        }.frame(maxWidth: .infinity)
            .padding(.vertical, metrics(layout.vertical ? (layout.compact ? 4 : 6) : 0))
            .frame(height: metrics(layout.tilesHeight), alignment: layout.vertical && !accounts.isEmpty ? .top : .center)
        if layout.footerHeight > 0 {
            HStack(spacing: metrics(5)) {
                if !layout.slim {
                    Circle().fill(store.refreshing.isEmpty ? Color.quiet : Color.signal).frame(width: metrics(5), height: metrics(5))
                    Text(store.refreshing.isEmpty ? "\(store.visible.count) \(store.visible.count == 1 ? "account" : "accounts")" : "Refreshing…")
                    Spacer()
                    Text("AUTO 5 MIN").tracking(metrics(0.6)).foregroundStyle(Color.quiet)
                }
                if groupCount > 1 {
                    Button { group -= 1 } label: { Image(systemName: "chevron.left") }.disabled(group == 0).help("Previous accounts")
                        .overlay {
                            if group > 0 {
                                AccountDragArea(help: "Previous accounts", click: { group -= 1 }, drop: { dropOnPageArrow($0, step: -1) })
                            }
                        }
                    Text("\(group + 1) / \(groupCount)").monospacedDigit()
                    Button { group += 1 } label: { Image(systemName: "chevron.right") }.disabled(group + 1 >= groupCount).help("Next accounts")
                        .overlay {
                            if group + 1 < groupCount {
                                AccountDragArea(help: "Next accounts", click: { group += 1 }, drop: { dropOnPageArrow($0, step: 1) })
                            }
                        }
                }
            }.font(.system(size: metrics(9), weight: .medium, design: .monospaced)).foregroundStyle(Color.quiet).buttonStyle(.plain)
                .padding(.horizontal, metrics(18)).frame(height: metrics(layout.footerHeight))
        }
        if page != .deck {
            Divider()
            switch page {
            case .detail(let id):
                if let account = store.state.accounts.first(where: { $0.id == id }) {
                    Detail(account: account, choose: { key in store.update(id) { $0.preferred = key } },
                           connectDesktop: { store.connectDesktop() }, connecting: store.connectingDesktop, message: store.desktopMessage,
                           signIn: { store.refreshProfile(account, signIn: true) }, profileBusy: store.refreshingProfiles.contains(id),
                           edit: { page = .edit(id) }, close: { page = .deck })
                }
            case .edit(let id):
                if let account = store.state.accounts.first(where: { $0.id == id }) {
                    AccountForm(store: store, original: account, done: navigate, close: { page = .detail(id) }).id(id)
                }
            case .deck, .accounts: EmptyView()
            }
        }
    }

    private func dropOnPageArrow(_ id: UUID, step: Int) -> Bool {
        let next = group + step
        guard (0..<groupCount).contains(next) else { return false }
        let index = step > 0 ? next * DeckLayout.pageSize : (next + 1) * DeckLayout.pageSize - 1
        let accounts = store.visible
        guard accounts.indices.contains(index), store.move(id, to: accounts[index].id) else { return false }
        group = next
        return true
    }

    private func navigate(_ id: UUID?) {
        if let id, let index = store.visible.firstIndex(where: { $0.id == id }) {
            group = index / DeckLayout.pageSize
            page = .detail(id)
        } else { page = .deck }
    }

    private func subtitle(_ account: Account, duplicates: Bool) -> String {
        if account.stale { return "Last reading" }
        if !account.manual && store.needsCodexBar { return "Setup needed" }
        guard let meter = account.meter else { return account.isDesktopClaude ? "Connect" : (account.issue == nil ? "Connecting…" : "Check login") }
        let qualifier = account.manual ? "Manual" : account.reading?.estimated == true ? "Est." : ""
        let text: String
        if !account.label.isEmpty { text = account.provider.name }
        else if duplicates, account.isDesktopClaude { text = "Desktop" }
        else if duplicates, let identity = account.accountLabel { text = String(identity.split(separator: "@").first ?? Substring(identity)) }
        else { text = meter.title == "5-hour" ? "5h" : meter.title }
        return qualifier.isEmpty ? text : "\(qualifier) \(text)"
    }
}

private struct Detail: View {
    @Environment(\.deckMetrics) private var metrics
    let account: Account
    let choose: (String) -> Void
    let connectDesktop: () -> Void
    let connecting: Bool
    let message: String?
    let signIn: () -> Void
    let profileBusy: Bool
    let edit: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: metrics(8)) {
            HStack(spacing: metrics(8)) {
                ProviderLogo(provider: account.provider, size: 23)
                VStack(alignment: .leading, spacing: metrics(3)) {
                    Text(account.name).font(.system(size: metrics(18), weight: .semibold, design: .default))
                    Text([account.label.isEmpty ? nil : account.provider.name, account.reading?.identity ?? account.claudeProfileEmail]
                        .compactMap { $0 }.joined(separator: " · ")).font(metrics.font(.caption1)).foregroundStyle(Color.quiet).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                GlyphButton(symbol: "pencil", help: "Edit account") { edit() }
                GlyphButton(symbol: "xmark", help: "Close details") { close() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: metrics(8)) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: metrics(3)) {
                            Text(account.tierName ?? "Tier unknown").font(.system(size: metrics(13), weight: .semibold))
                            Text(account.priceDetail).font(metrics.font(.caption1)).foregroundStyle(Color.quiet)
                        }
                        Spacer()
                        if account.customPrice == nil, let plan = account.listPlan {
                            Link("Pricing ↗", destination: plan.source).font(metrics.font(.caption1))
                        }
                    }.padding(.vertical, metrics(4))
                    if let issue = account.issue { Text(issue).font(metrics.font(.caption1)).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    if account.claudeProfileEmail != nil, account.reading == nil || account.issue != nil {
                        Button(profileBusy ? "Checking Claude login…" : "Sign in to Claude", action: signIn).disabled(profileBusy)
                    }
                    if account.isDesktopClaude && account.issue != nil {
                        Button(connecting ? "Connecting…" : "Connect Claude Desktop", action: connectDesktop).disabled(connecting)
                        if let message { Text(message).font(metrics.font(.caption1)).foregroundStyle(Color.quiet) }
                    }
                    if let bank = account.reading?.bankedResets?.available(at: Date()), bank.count > 0 {
                        VStack(alignment: .leading, spacing: metrics(4)) {
                            HStack(spacing: metrics(6)) {
                                Circle().fill(Color.signal).frame(width: metrics(7), height: metrics(7))
                                Text("\(bank.count) banked " + (bank.count == 1 ? "reset" : "resets"))
                                    .font(.system(size: metrics(12), weight: .semibold))
                            }
                            ForEach(Array(bank.lines.enumerated()), id: \.offset) { _, line in
                                Text(line).font(metrics.font(.caption1)).foregroundStyle(Color.quiet)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, metrics(4))
                    }
                    if let note = account.claudeResetNote {
                        Label(note, systemImage: "arrow.counterclockwise.circle").font(metrics.font(.caption1))
                            .foregroundStyle(Color.quiet)
                    }
                    ForEach(account.reading?.meters ?? []) { meter in
                        Button { choose(meter.id) } label: {
                            HStack(spacing: metrics(9)) {
                                Image(systemName: account.meter?.id == meter.id ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(account.provider.tint)
                                VStack(alignment: .leading, spacing: metrics(3)) {
                                    HStack(spacing: metrics(5)) {
                                        Text(meter.title).font(.system(size: metrics(12), weight: .semibold))
                                        if account.meter?.id == meter.id || account.innerMeter?.id == meter.id {
                                            Text(account.meter?.id == meter.id ? "Outer ring" : "Inner ring")
                                                .font(metrics.font(.caption2)).foregroundStyle(Color.quiet)
                                        }
                                    }
                                    if let reset = meter.reset {
                                        Text(reset <= Date() ? "Reset time passed · \(reset.formatted())" : "Resets \(reset.formatted())")
                                            .font(.system(size: metrics(10))).foregroundStyle(Color.quiet)
                                    }
                                }
                                Spacer()
                                Text("\(meter.remainingText) left").monospacedDigit().foregroundStyle(account.provider.tint)
                            }.padding(.horizontal, metrics(10)).padding(.vertical, metrics(6)).frame(maxWidth: .infinity, minHeight: metrics(35))
                                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: metrics(6)))
                        }.buttonStyle(.plain).help("Show \(meter.title.lowercased()) on the ring")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: metrics(8)) {
                if let reading = account.reading {
                    let source = account.manual ? "Manual entry" : reading.estimated ? "Local estimate" : reading.source.uppercased()
                    Text("\(source) · \(reading.updated.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: metrics(10))).foregroundStyle(Color.quiet)
                }
                Spacer()
                Link(destination: account.provider.dashboard) { Label("Usage page", systemImage: "arrow.up.right") }
                    .font(metrics.font(.caption1)).foregroundStyle(account.provider.tint)
            }
        }.padding(metrics(16)).frame(maxHeight: .infinity, alignment: .top)
    }
}
