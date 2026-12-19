import AppKit
import Combine

struct SavedState: Codable {
    var accounts = Provider.allCases.map { Account(provider: $0) }
    var pinned = true
    var accountOrder: [UUID]?

    var visibleAccounts: [Account] {
        let grouped = Provider.allCases.flatMap { provider in accounts.filter { $0.provider == provider && !$0.hidden } }
        guard let accountOrder else { return grouped }
        let byID = Dictionary(uniqueKeysWithValues: grouped.map { ($0.id, $0) })
        let known = Set(accountOrder)
        return accountOrder.compactMap { byID[$0] } + grouped.filter { !known.contains($0.id) }
    }

    mutating func move(_ id: UUID, by step: Int) {
        let ids = visibleAccounts.map(\.id)
        guard let position = ids.firstIndex(of: id), ids.indices.contains(position + step) else { return }
        move(id, to: ids[position + step])
    }

    @discardableResult
    mutating func move(_ id: UUID, to target: UUID) -> Bool {
        var visible = visibleAccounts.map(\.id)
        guard id != target, let from = visible.firstIndex(of: id),
              let to = visible.firstIndex(of: target) else { return false }
        visible.remove(at: from)
        visible.insert(id, at: to)

        var order = accountOrder ?? Provider.allCases.flatMap { provider in accounts.filter { $0.provider == provider }.map(\.id) }
        let known = Set(order)
        order.append(contentsOf: visible.filter { !known.contains($0) })
        let visibleIDs = Set(visible)
        // Replace visible slots in sequence so hidden accounts retain their saved positions.
        var reordered = visible.makeIterator()
        accountOrder = order.map { visibleIDs.contains($0) ? (reordered.next() ?? $0) : $0 }
        return true
    }

    var explicitExtraAccounts: Bool? = true

    mutating func migrateAccountVisibility() {
        guard explicitExtraAccounts != true else { return }
        var primaryProviders = Set<Provider>()
        for i in accounts.indices where !accounts[i].manual {
            if !primaryProviders.insert(accounts[i].provider).inserted {
                accounts[i].hidden = true
            }
        }
        explicitExtraAccounts = true
    }

    mutating func merge(_ observations: [Observation], for provider: Provider) {
        let existing = accounts.indices.filter { accounts[$0].provider == provider && !accounts[$0].manual && accounts[$0].claudeProfileEmail == nil }
        if observations.count == 1, let observation = observations.first, observation.key == nil, observation.reading == nil {
            for index in existing { accounts[index].issue = observation.issue }
            return
        }
        var seen = Set<UUID>()
        for observation in observations {
            if observation.key == nil, observation.reading == nil {
                for index in existing where !accounts[index].isDesktopClaude {
                    accounts[index].issue = observation.issue
                    seen.insert(accounts[index].id)
                }
                continue
            }
            let match = existing.first { accounts[$0].key == observation.key }
            let empty = existing.first { accounts[$0].key == nil && accounts[$0].reading == nil && !seen.contains(accounts[$0].id) }
            let index: Int
            if let found = match ?? empty { index = found }
            else {
                index = accounts.endIndex
                accounts.append(Account(provider: provider, hidden: true))
            }
            accounts[index].key = observation.key
            if let reading = observation.reading { accounts[index].reading = reading }
            accounts[index].issue = observation.issue
            seen.insert(accounts[index].id)
        }
        for index in existing where !seen.contains(accounts[index].id) {
            accounts[index].issue = "This account was absent from the latest refresh. Check its login in CodexBar."
        }
    }
}

@MainActor
final class Store: ObservableObject {
    @Published private(set) var state: SavedState
    @Published private(set) var refreshing = Set<Provider>()
    @Published var storageIssue: String?
    @Published private(set) var needsCodexBar = false
    @Published private(set) var setupTool: LiveTool?
    @Published private(set) var installingTool: LiveTool?
    @Published private(set) var setupMessage: String?
    let toolPaths: ToolPaths
    private let defaults: UserDefaults
    private var pendingSignIn: UUID?
    private let file: URL
    private var canSave = true
    private var timer: Timer?
    private var expiryTimer: Timer?
    private var geminiUpdates: DispatchSourceFileSystemObject?
    @Published private(set) var refreshingProfiles = Set<UUID>()
    @Published var connectingDesktop = false
    @Published var desktopMessage: String?
    var visible: [Account] {
        state.visibleAccounts
    }

    init(toolPaths: ToolPaths = .system, defaults: UserDefaults = .standard, stateDirectory: URL? = nil) {
        self.toolPaths = toolPaths
        self.defaults = defaults
        let directory = stateDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Token Burn", isDirectory: true)
        file = directory.appendingPathComponent("accounts.json")
        state = SavedState()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            if FileManager.default.fileExists(atPath: file.path) {
                state = try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: file))
                state.migrateAccountVisibility()
                if !state.accounts.contains(where: { $0.provider == .gemini && !$0.manual }) {
                    state.accounts.append(Account(provider: .gemini, hidden: true))
                    save()
                }
            }
        } catch {
            canSave = false
            storageIssue = "Could not load saved accounts. Check \(file.path) before restarting."
        }
    }

    func start() {
        if toolPaths.missing(forClaudeLogin: false) != nil && !defaults.bool(forKey: "DeferredCodexBarSetup") {
            requestSetup(.codexbar)
        }
        scheduleExpiry()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func requestSetup(_ tool: LiveTool) {
        setupMessage = nil
        setupTool = tool
    }

    func dismissSetup() {
        if setupTool == .codexbar { defaults.set(true, forKey: "DeferredCodexBarSetup") }
        pendingSignIn = nil
        setupTool = nil
        setupMessage = nil
    }

    func installDependency(_ tool: LiveTool) {
        guard installingTool == nil, setupTool == tool else { return }
        if checkSetup() { return }
        installingTool = tool
        setupMessage = nil
        let paths = toolPaths
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try paths.install(tool) }.value
                installingTool = nil
                if !checkSetup() { refresh() }
            } catch {
                installingTool = nil
                if setupTool == tool { setupMessage = error.localizedDescription }
            }
        }
    }

    @discardableResult
    func checkSetup(showMissingMessage: Bool = false) -> Bool {
        guard let tool = setupTool, installingTool == nil else { return false }
        guard toolPaths.executable(tool.rawValue) != nil else {
            if showMissingMessage { setupMessage = "Still looking for \(tool.name). Finish installation, then check again." }
            return false
        }
        setupTool = nil
        setupMessage = nil
        if tool == .codexbar { defaults.removeObject(forKey: "DeferredCodexBarSetup") }
        if let id = pendingSignIn, let account = state.accounts.first(where: { $0.id == id }) {
            pendingSignIn = nil
            refreshProfile(account, signIn: true)
        }
        refresh()
        return true
    }

    func userRefresh() {
        if setupTool != nil { checkSetup(showMissingMessage: true) }
        else if toolPaths.executable("codexbar") == nil { requestSetup(.codexbar) }
        else { refresh() }
    }

    func connectDesktop() {
        guard toolPaths.executable("codexbar") != nil else { requestSetup(.codexbar); return }
        guard !connectingDesktop else { return }
        connectingDesktop = true
        desktopMessage = nil
        Task {
            let message = await Task.detached(priority: .userInitiated) { DesktopClaude.connect() }.value
            connectingDesktop = false
            desktopMessage = message
            refresh()
        }
    }

    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        let dates = state.accounts.flatMap { $0.reading?.bankedResets?.dates ?? [] }
        guard let first = dates.filter({ $0 > Date() }).min() else { return }
        expiryTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, first.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.objectWillChange.send()
                self?.scheduleExpiry()
            }
        }
    }

    func showAccount(_ id: UUID) {
        guard let account = state.accounts.first(where: { $0.id == id }) else { return }
        update(id) { $0.hidden = false }
        if account.claudeProfileEmail != nil { refreshProfile(account, signIn: false) }
        if account.isDesktopClaude {
            if refreshing.contains(.claude) { retryDesktop = true } else { refresh(.claude) }
        }
    }

    func addClaudeProfile(_ email: String) -> UUID {
        if let account = state.accounts.first(where: {
            $0.provider == .claude && ($0.claudeProfileEmail ?? $0.reading?.identity)?.caseInsensitiveCompare(email) == .orderedSame
        }) {
            showAccount(account.id)
            return account.id
        }
        let account = Account(provider: .claude, claudeProfileEmail: email)
        add(account)
        refreshProfile(account, signIn: true)
        return account.id
    }

    func refreshProfile(_ account: Account, signIn: Bool) {
        if let missing = toolPaths.missing(forClaudeLogin: true) {
            if signIn {
                pendingSignIn = account.id
                requestSetup(missing)
            } else if account.issue != "Install \(missing.name) to refresh this login." {
                update(account.id) { $0.issue = "Install \(missing.name) to refresh this login." }
            }
            return
        }
        guard refreshingProfiles.insert(account.id).inserted else { return }
        Task {
            do {
                let reading = try await Task.detached(priority: .utility) { try ClaudeProfile.fetch(account, signIn: signIn) }.value
                update(account.id) { $0.reading = reading; $0.issue = nil }
                scheduleExpiry()
            } catch {
                update(account.id) { $0.issue = error.localizedDescription }
            }
            refreshingProfiles.remove(account.id)
        }
    }

    private var retryDesktop = false

    func refresh() {
        needsCodexBar = toolPaths.missing(forClaudeLogin: false) != nil
        guard !needsCodexBar else { return }
        defaults.removeObject(forKey: "DeferredCodexBarSetup")
        for provider in Provider.allCases { refresh(provider) }
        for account in visible where account.claudeProfileEmail != nil { refreshProfile(account, signIn: false) }
    }

    private func refresh(_ provider: Provider) {
        guard toolPaths.executable("codexbar") != nil, refreshing.insert(provider).inserted else { return }
        let desktopKeys = Set(state.accounts.filter { $0.isDesktopClaude && !$0.hidden }.compactMap(\.key))
        Task {
            let result = await Task.detached(priority: .utility) { UsageFeed.fetch(provider, desktopKeys: desktopKeys) }.value
            state.merge(result, for: provider)
            if provider == .gemini { followGeminiAppIfNeeded(result) }
            scheduleExpiry()
            refreshing.remove(provider)
            save()
            if provider == .claude && retryDesktop {
                retryDesktop = false
                refresh(.claude)
            }
        }
    }

    private func followGeminiAppIfNeeded(_ rows: [Observation]) {
        guard rows.first?.reading?.source == GeminiAppUsage.source || GeminiAppUsage.browserAccessBlocked(rows) else {
            geminiUpdates?.cancel()
            geminiUpdates = nil
            return
        }
        guard geminiUpdates == nil else { return }
        geminiUpdates = GeminiAppUsage.current?.observe { [weak self] reading in
            guard let self, self.geminiUpdates != nil, !self.refreshing.contains(.gemini),
                  let account = self.state.accounts.first(where: { $0.provider == .gemini && !$0.manual && $0.key == nil }),
                  reading.updated > (account.reading?.updated ?? .distantPast) else { return }
            self.update(account.id) { $0.reading = reading; $0.issue = nil }
        }
    }

    func move(_ id: UUID, by step: Int) {
        state.move(id, by: step)
        save()
    }

    func move(_ id: UUID, to target: UUID) -> Bool {
        guard state.move(id, to: target) else { return false }
        save()
        return true
    }

    func setPinned(_ value: Bool) { state.pinned = value; save() }

    func update(_ id: UUID, _ change: (inout Account) -> Void) {
        guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { return }
        change(&state.accounts[index])
        save()
    }

    func add(_ account: Account) {
        state.accounts.append(account)
        save()
    }

    private func save() {
        guard canSave else { return }
        do {
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
            storageIssue = nil
        } catch { storageIssue = "Could not save your changes to \(file.path)." }
    }
}
