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
        return (false, args)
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
