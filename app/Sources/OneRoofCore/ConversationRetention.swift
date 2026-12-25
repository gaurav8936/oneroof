import Foundation

/// LAB-1533 · how long agents keep their conversations on this Mac. Resume needs those files, and Claude Code deletes
/// its own after 30 days by default (`cleanupPeriodDays` in its settings.json, checked when Claude starts). One setting
/// in One Roof, applied to every Claude account. Codex (~/.codex/sessions) and Kimi (~/.kimi-code/sessions) have no
/// such limit to set: they keep their conversations until they are deleted.
///
/// ONR-101 · One Roof keeps everything by default: every Claude account home it launches gets `cleanupPeriodDays` =
/// `forever` (merged into settings.json, never lowering a larger value). A shorter limit is an explicit opt-in in
/// Settings, remembered under `choiceKey`; while one is chosen, launches leave the files as Settings wrote them.
public enum ConversationRetention {
    public static let claudeDefault = 30
    /// "Forever": Claude takes a number of days, so forever is a hundred years.
    public static let forever = 36_500
    public static let key = "cleanupPeriodDays"
    /// UserDefaults key for a limit the owner chose in Settings (absent = keep forever; 0 = Claude's own default).
    public static let choiceKey = "conversationRetention.chosenDays"
    static let claudeDefaultLabel = "Claude's default: 30 days"

    /// nil = not set: Claude's own default (30 days). The first choice is One Roof's default (ONR-101).
    public static let choices: [(days: Int?, label: String)] = [
        (forever, "Keep forever"), (365, "1 year"), (90, "90 days"), (nil, claudeDefaultLabel),
    ]

    public static func label(_ days: Int?) -> String {
        choices.first { $0.days == days }?.label ?? (days.map { "\($0) days" } ?? claudeDefaultLabel)
    }

    /// Days kept: nil (the default) counts as 30.
    public static func effective(_ days: Int?) -> Int { days ?? claudeDefault }

    /// Lowering the limit lets Claude delete older conversations the next time it starts (not undoable).
    public static func deletes(from old: Int?, to new: Int?) -> Bool { effective(new) < effective(old) }

    /// Every Claude settings file on this Mac (~/.claude and each ~/.claude-* account folder), symlinks resolved to the
    /// real file and de-duplicated: on the owner's Mac every account's settings.json links to ~/.claude/settings.json.
    public static func settingsFiles(home: String = NSHomeDirectory()) -> [String] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: home)) ?? []
        var seen = Set<String>(), out: [String] = []
        for n in names.sorted() where n == ".claude" || n.hasPrefix(".claude-") {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: home + "/" + n, isDirectory: &isDir), isDir.boolValue else { continue }
            let real = ((home + "/" + n + "/settings.json") as NSString).resolvingSymlinksInPath
            if seen.insert(real).inserted { out.append(real) }
        }
        return out
    }

    /// What Claude is set to now (the first settings file that says); nil = its default.
    public static func current(home: String = NSHomeDirectory()) -> Int? {
        for f in settingsFiles(home: home) {
            if let o = read(f), let d = o[key] as? Int { return d }
        }
        return nil
    }

    /// Set (or, with nil, remove) the limit in every Claude settings file, keeping every other key, written to the real
    /// file so links stay links. Returns the files written.
    @discardableResult
    public static func apply(_ days: Int?, home: String = NSHomeDirectory()) throws -> [String] {
        var written: [String] = []
        for f in settingsFiles(home: home) {
            var o = read(f) ?? [:]
            if let days { o[key] = days } else { o.removeValue(forKey: key) }
            let data = try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try data.write(to: URL(fileURLWithPath: f), options: .atomic)
            written.append(f)
        }
        return written
    }

    // MARK: Keep forever at launch (ONR-101)

    /// The limit the owner opted into in Settings: nil = none chosen (keep forever), `.some(nil)` = Claude's default.
    public static func chosen(_ defaults: UserDefaults = .standard) -> Int?? {
        guard let n = defaults.object(forKey: choiceKey) as? Int else { return nil }
        return .some(n > 0 ? n : nil)
    }

    /// Remember a Settings choice; forever clears the opt-in (back to the default).
    public static func remember(_ days: Int?, _ defaults: UserDefaults = .standard) {
        if days == forever { defaults.removeObject(forKey: choiceKey) } else { defaults.set(days ?? 0, forKey: choiceKey) }
    }

    /// The real settings.json of one Claude account home: `configDir` (CLAUDE_CONFIG_DIR) or, when unset, ~/.claude.
    public static func settingsFile(configDir: String?, home: String = NSHomeDirectory()) -> String {
        let dir: String
        if let configDir, !configDir.isEmpty { dir = (configDir as NSString).expandingTildeInPath } else { dir = home + "/.claude" }
        return ((dir + "/settings.json") as NSString).resolvingSymlinksInPath
    }

    /// Merge `cleanupPeriodDays = days` into one settings file: every other key kept, a larger value never lowered,
    /// and a file that is not a JSON object left alone (never clobbered). Returns true when the file was written.
    @discardableResult
    public static func ensure(atLeast days: Int = forever, settingsFile f: String) throws -> Bool {
        let fm = FileManager.default
        var o: [String: Any] = [:]
        if let d = fm.contents(atPath: f), !String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let parsed = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
            o = parsed
        }
        if let n = o[key] as? Int, n >= days { return false }
        o[key] = days
        let data = try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try fm.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: f), options: .atomic)
        return true
    }

    /// At launch: every Claude account home on this Mac plus `configDirs` (the account a session starts with; nil =
    /// ~/.claude) keeps its conversations forever, unless the owner opted into a limit in Settings. Errors are skipped
    /// (a launch never fails on this). Returns the files written.
    @discardableResult
    public static func keepForever(home: String = NSHomeDirectory(), configDirs: [String?] = [], defaults: UserDefaults = .standard) -> [String] {
        if chosen(defaults) != nil { return [] }
        var files = settingsFiles(home: home)
        for c in configDirs { let f = settingsFile(configDir: c, home: home); if !files.contains(f) { files.append(f) } }
        return files.filter { (try? ensure(settingsFile: $0)) == true }
    }

    static func read(_ path: String) -> [String: Any]? {
        guard let d = FileManager.default.contents(atPath: path), !d.isEmpty else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
}
