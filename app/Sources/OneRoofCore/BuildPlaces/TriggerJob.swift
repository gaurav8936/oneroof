import Foundation

// LAB-2788 · V2 F9 batch 2 follow-up · Triggers fire while One Roof is closed. A schedule used to fire only while the
// app ran (the Triggers tab's "Run what is due"). Now:
//
// - `TriggerLedger` keeps when each trigger last fired, beside the project's emulator state
//   (`<app support>/emulator-state/<project id>/triggers-fired.json`), so the app and the job never fire one schedule
//   twice; every fire is appended to `triggers-log.jsonl` there.
// - `TriggerJob.fireDue` fires the due schedules on the project's emulator (the same state folder the app's emulator
//   uses), exactly as "Run what is due" does. It skips while One Roof runs (the app fires them then) and refuses a
//   read-only reference.
// - `LaunchdTriggerJob` WRITES a per-user launchd agent (plist, install.sh, uninstall.sh) that runs
//   `oneroof-harness <project> fire-due` every minute. One Roof never installs it and never calls launchctl: the owner
//   runs install.sh.

public enum TriggerLedger {
    public static func file(stateDir: String) -> String { (stateDir as NSString).appendingPathComponent("triggers-fired.json") }
    public static func logFile(stateDir: String) -> String { (stateDir as NSString).appendingPathComponent("triggers-log.jsonl") }

    static func stamp(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    /// When each trigger last fired (empty when nothing has).
    public static func load(stateDir: String) -> [String: Date] {
        guard let d = FileManager.default.contents(atPath: file(stateDir: stateDir)), let v = try? JSONValue(data: d) else { return [:] }
        var out: [String: Date] = [:]
        for (k, x) in v["last_fired"]?.object ?? [:] { if let s = x.string, let t = ISO8601DateFormatter().date(from: s) { out[k] = t } }
        return out
    }

    /// Writes the ledger (merged with what is on disk: the newest time per trigger wins) and appends the fires to the log.
    public static func record(_ fires: [TriggerFire], at now: Date, stateDir: String, by who: String) throws {
        guard !fires.isEmpty else { return }
        try FileManager.default.createDirectory(atPath: stateDir, withIntermediateDirectories: true)
        var last = load(stateDir: stateDir)
        for f in fires { last[f.trigger] = max(last[f.trigger] ?? .distantPast, now) }
        let v: JSONValue = .object(["last_fired": .object(last.mapValues { .string(stamp($0)) })])
        try Data((v.pretty + "\n").utf8).write(to: URL(fileURLWithPath: file(stateDir: stateDir)), options: .atomic)
        let lines = fires.map { f in
            JSONValue.object(["trigger": .string(f.trigger), "at": .string(f.at), "starts": .string(f.starts), "outcome": .string(f.outcome),
                              "case_id": f.caseId.map(JSONValue.string) ?? .null, "detail": .string(f.detail), "by": .string(who)]).text
        }
        let url = URL(fileURLWithPath: logFile(stateDir: stateDir))
        var data = FileManager.default.contents(atPath: url.path) ?? Data()
        data.append(Data((lines.joined(separator: "\n") + "\n").utf8))
        try data.write(to: url, options: .atomic)
    }
}

public enum TriggerJob {
    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    /// What one run of the job did.
    public struct Outcome: Equatable, Sendable {
        public var fires: [TriggerFire]
        /// Why nothing was fired (nil when it looked and fired what was due, even nothing).
        public var skipped: String?
        public var stateDir: String
    }

    /// Is the One Roof app running (it then fires its own schedules)?
    public static func appIsRunning() -> Bool {
        Foundations.run("/usr/bin/pgrep", ["-x", "OneRoof"], timeout: 5).0 == 0
    }

    /// Fires every schedule due on the project's emulator, as the Triggers tab's "Run what is due" does, and records
    /// the fires in the ledger. `appRunning` defaults to the real check; tests pass false.
    public static func fireDue(project: String, stateDir: String? = nil, now: Date = Date(), appRunning: Bool? = nil, readOnly: Bool? = nil) throws -> Outcome {
        let ro = readOnly ?? (SystemProjectChecks.read(project, "system.yaml")?["read_only"]?.bool ?? false)
        let sp = try SystemProject.load(project, readOnly: ro)
        let dir = stateDir ?? EmulatorEngine.defaultStateDir(for: sp)
        if ro {
            throw Refusal(message: "\(project) is a read-only reference: copy it to a project of your own to schedule its triggers")
        }
        if appRunning ?? appIsRunning() { return Outcome(fires: [], skipped: "One Roof is running: it fires its own schedules", stateDir: dir) }
        let design = TriggerDesign.load(project: project, readOnly: false)
        let last = TriggerLedger.load(stateDir: dir)
        let due = design.due(TriggerInputs(now: now, lastFired: last)).filter { $0.trigger.kind == .schedule }
        guard !due.isEmpty else { return Outcome(fires: [], skipped: nil, stateDir: dir) }
        let engine = EmulatorEngine(project: sp, stateDir: dir)
        let fires = due.map { TriggerRunner.fire($0.trigger, engine: engine, project: sp, at: now) }
        try TriggerLedger.record(fires, at: now, stateDir: dir, by: "launchd")
        return Outcome(fires: fires, skipped: nil, stateDir: dir)
    }
}

/// A per-user launchd agent that runs the trigger job for one project. Written, never installed.
public struct LaunchdTriggerJob: Equatable, Sendable {
    public var label: String
    public var executable: String
    public var project: String
    /// Seconds between runs (cron's own granularity is a minute).
    public var interval: Int
    public var logDir: String

    public static let defaultInterval = 60

    public static func label(for project: String) -> String {
        let name = (project as NSString).lastPathComponent.lowercased()
        let slug = name.split { !($0.isLetter || $0.isNumber) }.joined(separator: "-")
        return "ai.oneroof.triggers.\(slug.isEmpty ? "project" : slug)"
    }

    /// The job for a project: refused for a read-only reference or a project with no schedule to fire.
    public static func forProject(_ project: String, executable: String, interval: Int = defaultInterval, logDir: String? = nil, readOnly: Bool? = nil) throws -> LaunchdTriggerJob {
        let sys = SystemProjectChecks.read(project, "system.yaml")
        guard sys != nil else { throw TriggerJob.Refusal(message: "no system project at \(project)") }
        if readOnly ?? (sys?["read_only"]?.bool == true) { throw TriggerJob.Refusal(message: "\(project) is a read-only reference: copy it to schedule its triggers") }
        let design = TriggerDesign.load(project: project, readOnly: false)
        guard design.triggers.contains(where: { $0.kind == .schedule && !$0.implied }) else {
            throw TriggerJob.Refusal(message: "\(project) has no schedule trigger: add one in Emulator › Build › Triggers first")
        }
        guard (1...86_400).contains(interval) else { throw TriggerJob.Refusal(message: "the interval runs 1 to 86,400 seconds") }
        let l = label(for: project)
        return LaunchdTriggerJob(label: l, executable: executable, project: project, interval: interval,
                                 logDir: logDir ?? (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/OneRoof/\(l)"))
    }

    public var arguments: [String] { [executable, project, "fire-due"] }

    /// The agent's property list (XML, keys sorted by the serializer).
    public var plist: String {
        let d: [String: Any] = [
            "Label": label,
            "ProgramArguments": arguments,
            "StartInterval": interval,
            "RunAtLoad": false,
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "Nice": 10,
            "StandardOutPath": (logDir as NSString).appendingPathComponent("out.log"),
            "StandardErrorPath": (logDir as NSString).appendingPathComponent("err.log"),
        ]
        let data = (try? PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    public var installScript: String {
        """
        #!/bin/bash
        # One Roof trigger job for \(project)
        # Written by One Roof (LAB-2788). Not installed until you run this script.
        # It runs `oneroof-harness <project> fire-due` every \(interval) s while you are logged in; while One Roof is open
        # the app fires its own schedules and the job skips.
        set -euo pipefail
        here="$(cd "$(dirname "$0")" && pwd)"
        label=\(Self.quote(label))
        dest="$HOME/Library/LaunchAgents/$label.plist"
        test -x \(Self.quote(executable)) || { echo "not executable: \(executable)" >&2; exit 1; }
        plutil -lint "$here/$label.plist"
        mkdir -p "$HOME/Library/LaunchAgents" \(Self.quote(logDir))
        cp "$here/$label.plist" "$dest"
        launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
        launchctl bootstrap "gui/$(id -u)" "$dest"
        echo "installed $label: runs every \(interval) s; logs in \(logDir)"

        """
    }

    public var uninstallScript: String {
        """
        #!/bin/bash
        # Removes the One Roof trigger job for \(project) (LAB-2788).
        set -euo pipefail
        label=\(Self.quote(label))
        launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
        rm -f "$HOME/Library/LaunchAgents/$label.plist"
        echo "removed $label"

        """
    }

    /// Writes `<label>.plist`, `install.sh` and `uninstall.sh` into `dir` (scripts executable). Nothing is installed.
    @discardableResult
    public func write(to dir: String) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let files = [("\(label).plist", plist, false), ("install.sh", installScript, true), ("uninstall.sh", uninstallScript, true)]
        var out: [String] = []
        for (name, text, exec) in files {
            let p = (dir as NSString).appendingPathComponent(name)
            try Data(text.utf8).write(to: URL(fileURLWithPath: p), options: .atomic)
            if exec { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p) }
            out.append(p)
        }
        return out
    }

    /// Where the app writes it by default: `<app support>/launchd/<label>/`.
    public var defaultFolder: String { Workspace.appSupport + "/launchd/" + label }
}
