import Foundation

/// ONR-121 · `roof`, the command agents in a One Roof session use (`roof session delegate|run|wait|capture|ls|kill …`,
/// `roof ask …`). It is a link to this roofd binary in `<roofd folder>/bin/`, made by each holder before it starts its
/// program, and that folder is put first on the session's PATH (next to `roof-open`).
enum RoofCommand {
    static var binDir: String { Paths.dir + "/bin" }
    static var linkPath: String { binDir + "/roof" }

    /// What `roof <args>` runs: `ask` for `roof ask …`, else `ctl` with a leading "session" dropped
    /// (`roof session ls` = `roofd ctl ls`; `roof api …` and `roof events …` = `roofd ctl api|events …`).
    static func route(_ args: [String]) -> (ask: Bool, args: [String]) {
        if args.first == "ask" { return (true, Array(args.dropFirst())) }
        if args.first == "session" { return (false, Array(args.dropFirst())) }
        if args.first == "hermes" { return (false, hermes(Array(args.dropFirst()))) }
        return (false, args)
    }

    /// ONR-HERMES-POC · `roof hermes [--profile NAME] [--cwd DIR]` = `roofd ctl run --label Hermes --kind hermes --cwd DIR
    /// -- python3 <app>/Resources/acp_host/host.py --profile NAME` (what bin/roof did; lost when ONR-121 put this binary
    /// first on every session's PATH, owner 2026-12-22). A folder outside ~/Projects becomes ~/Projects (rule zero).
    static func hermes(_ rest: [String], home: String = NSHomeDirectory(), cwd: String = FileManager.default.currentDirectoryPath,
                       host: String = hostScript, python: String = python3) -> [String] {
        var profile = "default", dir = cwd, i = 0
        while i < rest.count {
            switch rest[i] {
            case "--profile" where i + 1 < rest.count: profile = rest[i + 1]; i += 2
            case "--cwd" where i + 1 < rest.count: dir = rest[i + 1]; i += 2
            default: return ["hermes-usage"]   // SessionCtl answers an unknown command with the usage text
            }
        }
        let projects = home + "/Projects"
        if dir != projects && !dir.hasPrefix(projects + "/") { dir = projects }
        return ["run", "--label", "Hermes", "--kind", "hermes", "--cwd", dir, "--", python, host, "--profile", profile]
    }

    /// The ACP host shipped in the app (`Contents/Resources/acp_host/host.py`, next to `Contents/MacOS/roofd`).
    static var hostScript: String {
        let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let contents = ((exe as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        return contents + "/Resources/acp_host/host.py"
    }

    /// Homebrew's python3 when present (the host needs 3.10+), else the system one.
    static var python3: String {
        FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") ? "/opt/homebrew/bin/python3" : "/usr/bin/python3"
    }

    /// A link at `path` to this roofd binary (kept when it already points here). Nil when it cannot be made.
    static func ensureLink(_ path: String) -> String? {
        let exe = (Bundle.main.executablePath ?? CommandLine.arguments[0])
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if (try? fm.destinationOfSymbolicLink(atPath: path)) == exe { return path }
        try? fm.removeItem(atPath: path)
        return (try? fm.createSymbolicLink(atPath: path, withDestinationPath: exe)) != nil ? path : nil
    }

    /// `PATH` with the roofd bin folder first (once).
    static func path(_ current: String?) -> String {
        let base = current ?? "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
        let rest = base.split(separator: ":").map(String.init).filter { $0 != binDir }
        return ([binDir] + rest).joined(separator: ":")
    }
}
