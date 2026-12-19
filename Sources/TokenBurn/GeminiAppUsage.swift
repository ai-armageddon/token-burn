import Foundation

/// The signed menu bar app can read a browser session that a CLI launched by Token Burn cannot.
/// With shareUsageWithCLI enabled it publishes a private, credential-free usage file.
struct GeminiAppUsage {
    static let source = "CodexBar app"
    let file: URL

    static var current: Self? {
        let environment = ProcessInfo.processInfo.environment
        // A custom CLI configuration can point at a different Google account.
        guard environment["CODEXBAR_CONFIG", default: ""].isEmpty,
              environment["XDG_CONFIG_HOME", default: ""].isEmpty,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        return Self(file: support.appendingPathComponent("CodexBar/CLIUsageCache/usage.json"))
    }

    static func browserAccessBlocked(_ rows: [Observation]) -> Bool {
        guard rows.count == 1, let row = rows.first, row.key == nil, row.reading == nil,
              row.failureSource == "web" || row.failureSource == "Gemini app",
              let message = row.issue?.lowercased() else { return false }
        return ["keychain permission", "files & folders", "full disk access", "safe storage"]
            .contains(where: message.contains)
    }

    static func recover(_ rows: [Observation], read: () -> Reading?) -> [Observation] {
        guard browserAccessBlocked(rows), let reading = read() else { return rows }
        return [Observation(reading: reading)]
    }

    // CodexBar atomically replaces the file. Observe its directory so the next refresh is
    // delivered even when Token Burn's five-minute timer fires just before CodexBar's.
    func observe(_ receive: @escaping @MainActor (Reading) -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(file.deletingLastPathComponent().path, O_EVTONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        let changes = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write,
                                                               queue: .global(qos: .utility))
        let reload = {
            guard let reading = self.reading() else { return }
            Task { @MainActor in receive(reading) }
        }
        changes.setRegistrationHandler(handler: reload)
        changes.setEventHandler(handler: reload)
        changes.setCancelHandler { close(fd) }
        changes.resume()
        return changes
    }

    func reading(now: Date = Date()) -> Reading? {
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        let limit = 2 * 1024 * 1024
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_mode & 0o7777 == 0o600,
              info.st_size > 0, info.st_size <= limit,
              let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return Self.decode(data, now: now)
    }

    static func decode(_ data: Data, now: Date) -> Reading? {
        typealias Fields = [String: Any]
        guard let snapshot = try? JSONSerialization.jsonObject(with: data) as? Fields,
              let entries = snapshot["entries"] as? [Fields] else { return nil }
        let matches = entries.filter { $0["provider"] as? String == "gemini" }
        // The file is rewritten for every provider. Only Gemini's own fetch time is useful.
        guard matches.count == 1, let usage = matches.first?["usage"] as? Fields,
              let updated = UsageFeed.date(usage["updatedAt"]),
              (0...Reading.maximumAge).contains(now.timeIntervalSince(updated)) else { return nil }

        var meters: [Meter] = []
        for (id, title, minutes) in [("primary", "5-hour", 300), ("secondary", "Weekly", 10080)] {
            guard let raw = usage[id], !(raw is NSNull) else { continue }
            guard let window = raw as? Fields, window["windowMinutes"] as? Int == minutes,
                  window["isSyntheticPlaceholder"] as? Bool != true,
                  let percent = window["usedPercent"] as? NSNumber,
                  CFGetTypeID(percent) != CFBooleanGetTypeID(),
                  (0...100).contains(percent.doubleValue) else { return nil }
            let reset = UsageFeed.date(window["resetsAt"])
            if let value = window["resetsAt"], !(value is NSNull), reset == nil { return nil }
            if let reset, reset <= now { return nil }
            meters.append(Meter(id: id, title: title, percent: percent.doubleValue, reset: reset))
        }
        guard !meters.isEmpty else { return nil }
        return Reading(meters: meters, updated: updated, source: source, estimated: false)
    }
}
