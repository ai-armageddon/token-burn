import Foundation
import Testing
@testable import TokenBurn

struct GeminiAppUsageTests {
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))

    private func date(_ seconds: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(seconds))
    }

    private func snapshot(age: TimeInterval = 90, enabled: Bool = true, duplicate: Bool = false,
                          primary: Any = 0.0, secondary: Any = 0.50586,
                          minutes: Int = 300, reset: String? = nil, placeholder: Bool = false) throws -> Data {
        let usage: [String: Any] = [
            "updatedAt": date(-age),
            "primary": primary is NSNull ? NSNull() : [
                "usedPercent": primary, "windowMinutes": minutes, "isSyntheticPlaceholder": placeholder,
                "resetsAt": reset ?? date(3_600)
            ] as [String: Any],
            "secondary": ["usedPercent": secondary, "windowMinutes": 10080, "resetsAt": date(86_400)],
            "tertiary": NSNull()
        ]
        let entry: [String: Any] = ["provider": "gemini", "usage": usage]
        let other: [String: Any] = ["provider": "codex", "usage": ["updatedAt": date(0), "primary": ["usedPercent": 71]] as [String: Any]]
        var entries = [other]
        if enabled { entries.append(entry) }
        if duplicate { entries.append(entry) }
        return try JSONSerialization.data(withJSONObject: ["entries": entries])
    }

    @Test(arguments: [
        "Cannot read Chrome's profile. In System Settings → Privacy & Security → Files & Folders, turn on Chrome.",
        "Chrome cookie access needs Keychain permission — use Refresh beside Cookie source.",
        "Safari cookies need Full Disk Access for CodexBar."
    ])
    func deniedBrowserAccessUsesRealGeminiWindows(message: String) throws {
        let json = #"[{"provider":"gemini","source":"web","error":{"kind":"provider","message":"\#(message)"}}]"#
        let failed = try UsageFeed.parse(Data(json.utf8), provider: .gemini)
        let data = try snapshot()
        let recovered = GeminiAppUsage.recover(failed) { GeminiAppUsage.decode(data, now: now) }
        let reading = try #require(recovered.first?.reading)
        #expect(recovered.first?.issue == nil)
        #expect(recovered.first?.key == nil)
        #expect(reading.source == "CodexBar app")
        #expect(!reading.estimated)
        #expect(reading.identity == nil)
        #expect(reading.plan == nil)
        #expect(reading.updated == now.addingTimeInterval(-90))
        #expect(reading.meters.map(\.id) == ["primary", "secondary"])
        #expect(reading.meters.map(\.title) == ["5-hour", "Weekly"])
        #expect(reading.meters.map(\.remainingText) == ["100%", "99%"])
        #expect(reading.meters.last?.percent == 0.50586)
        #expect(reading.meters.first?.reset == now.addingTimeInterval(3_600))
        #expect(reading.meters.last?.reset == now.addingTimeInterval(86_400))
    }

    @Test func successfulCLIAndUnrelatedErrorsNeverReadTheExport() throws {
        let reading = try #require(GeminiAppUsage.decode(try snapshot(), now: now))
        let denied = "Chrome cookie access needs Keychain permission"
        let keyed = Observation(key: "another account", issue: denied, failureSource: "web")
        let cases: [[Observation]] = [
            [Observation(reading: reading)],
            [Observation(issue: denied, failureSource: "api")],
            [Observation(issue: denied)],
            [Observation(issue: "Sign in again at gemini.google.com/usage.", failureSource: "web")],
            [Observation(issue: "Gemini app usage is rate limited.", failureSource: "web")],
            [Observation(issue: "Gemini app usage response changed.", failureSource: "web")],
            [keyed], [keyed, Observation(issue: denied, failureSource: "web")]
        ]
        for rows in cases {
            let result = GeminiAppUsage.recover(rows) {
                Issue.record("Unexpected access to the default Google account")
                return nil
            }
            #expect(result.map(\.reading) == rows.map(\.reading))
            #expect(result.map(\.issue) == rows.map(\.issue))
        }
    }

    @Test func staleDisabledOrMalformedSnapshotsCannotClearTheIssue() throws {
        let invalid = try [
            snapshot(age: Reading.maximumAge + 1), snapshot(age: -10), snapshot(enabled: false),
            snapshot(duplicate: true), snapshot(minutes: 1440), snapshot(placeholder: true),
            snapshot(reset: date(-1)), snapshot(reset: "invalid"), snapshot(primary: true),
            snapshot(primary: -1), snapshot(secondary: 101), snapshot(primary: "25"), Data("{}".utf8)
        ]
        let failure = Observation(issue: "Chrome cookie access needs Keychain permission", failureSource: "web")
        for data in invalid {
            let rows = GeminiAppUsage.recover([failure]) { GeminiAppUsage.decode(data, now: now) }
            #expect(rows.first?.reading == nil)
            #expect(rows.first?.issue == failure.issue)
        }
    }

    @Test func optionalWindowAndSavedAccountPreferencesSurviveRecovery() throws {
        let reading = try #require(GeminiAppUsage.decode(try snapshot(primary: NSNull()), now: now))
        #expect(reading.meters.map(\.id) == ["secondary"])
        var state = SavedState()
        let index = try #require(state.accounts.firstIndex { $0.provider == .gemini })
        let id = state.accounts[index].id
        state.accounts[index].preferred = "secondary"
        state.accounts[index].customTier = "Pro"
        state.accounts[index].customPrice = "$20"
        state.accounts[index].issue = "Old permission error"
        let manual = Account(provider: .gemini, label: "Manual", manual: true)
        state.accounts.append(manual)
        state.merge([Observation(reading: reading)], for: .gemini)
        let restored = try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(state))
        let account = restored.accounts[index]
        #expect(account.id == id)
        #expect(account.issue == nil)
        #expect(account.preferred == "secondary")
        #expect(account.tier == "Pro")
        #expect(account.priceText == "$20")
        #expect(account.meter?.remainingText == "99%")
        #expect(restored.accounts.last?.id == manual.id)
        #expect(restored.accounts.last?.reading == nil)
    }

    @Test func snapshotFileIsBoundedAndMustBeARegularFileOwnedByTheUser() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = GeminiAppUsage(file: root.appendingPathComponent("usage.json"))
        #expect(reader.reading(now: now) == nil)
        try snapshot().write(to: reader.file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: reader.file.path)
        #expect(reader.reading(now: now)?.meters.count == 2)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: reader.file)
        #expect(GeminiAppUsage(file: link).reading(now: now) == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: reader.file.path)
        #expect(reader.reading(now: now) == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: reader.file.path)
        try Data(repeating: 32, count: 2 * 1024 * 1024 + 1).write(to: reader.file)
        #expect(reader.reading(now: now) == nil)
    }

    @Test @MainActor func followsAtomicReplacementsAndIgnoresUnusableReadings() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = GeminiAppUsage(file: root.appendingPathComponent("usage.json"))
        var observed: [Date] = []
        let changes = try #require(reader.observe { observed.append($0.updated) })
        defer { changes.cancel() }
        let first = now.addingTimeInterval(-60)
        let second = first.addingTimeInterval(30)
        for timestamp in [first, second] {
            try Data("{}".utf8).write(to: reader.file, options: .atomic)
            let temp = root.appendingPathComponent("incoming")
            try snapshot(age: now.timeIntervalSince(timestamp)).write(to: temp)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
            _ = try FileManager.default.replaceItemAt(reader.file, withItemAt: temp, options: .usingNewMetadataOnly)
            for _ in 0..<100 where observed.last != timestamp {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            #expect(observed.last == timestamp)
        }
        #expect(Set(observed) == [first, second])
    }
}
