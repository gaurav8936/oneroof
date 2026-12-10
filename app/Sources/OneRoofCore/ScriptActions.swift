import Foundation

/// LAB-2928 · your own scripts as ⌘K actions (after Rex's `rex.action`, without Lua: no new dependency). Every
/// executable file in `~/.config/oneroof/actions/` is one action; a few comment lines at the top name it:
///
///     #!/bin/zsh
///     # title: Open a PR for this branch
///     # description: gh pr create --fill in the session's repo
///
/// Choosing it in ⌘K types the script's path into the selected session's run terminal (in its repo), never Return:
/// you read it and press Return, as with Run in Terminal (LAB-598). No title: the file name. A file that is not
/// executable is listed with the fix, never run.
public struct ScriptAction: Identifiable, Equatable, Sendable {
    public let path: String
    public let title: String
    public let description: String?
    /// Why it cannot run (not executable); nil = fine.
    public let problem: String?
    public var id: String { path }
}

public enum ScriptActions {
    /// ONEROOF_ACTIONS_DIR overrides (tests).
    public static var folder: String {
        if let d = ProcessInfo.processInfo.environment["ONEROOF_ACTIONS_DIR"], !d.isEmpty { return d }
        return NSHomeDirectory() + "/.config/oneroof/actions"
    }

    public static func load(folder: String = ScriptActions.folder) -> [ScriptAction] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        return names.compactMap { name in
            let path = (folder as NSString).appendingPathComponent(name)
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &dir), !dir.boolValue else { return nil }
            let head = header(path)
            let title = head["title"] ?? ((name as NSString).deletingPathExtension)
            let problem = fm.isExecutableFile(atPath: path) ? nil : "Not executable: run chmod +x \(path)"
            return ScriptAction(path: path, title: String(title.prefix(80)), description: head["description"].map { String($0.prefix(160)) },
                                problem: problem)
        }
    }

    /// `# key: value` lines among the first 20 (after an optional #!).
    static func header(_ path: String) -> [String: String] {
        guard let h = FileHandle(forReadingAtPath: path) else { return [:] }
        defer { try? h.close() }
        let text = String(decoding: h.readData(ofLength: 4096), as: UTF8.self)
        var out: [String: String] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).prefix(20) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("#"), !t.hasPrefix("#!") else { continue }
            let body = t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
            guard let colon = body.firstIndex(of: ":") else { continue }
            let key = body[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if ["title", "description"].contains(key), !value.isEmpty, out[key] == nil { out[key] = value }
        }
        return out
    }

    /// What is typed into the run terminal.
    public static func command(_ a: ScriptAction) -> String { RoofdRuntime.shellQuote(a.path) }
}
