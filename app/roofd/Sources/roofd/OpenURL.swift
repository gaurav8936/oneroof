import Darwin
import Foundation

/// LAB-2926 · `roof-open <url>` (= `roofd open <url>`): the program `BROWSER` names inside a One Roof session, so a
/// sign-in (`gh auth login --web`), a dev server that opens its page, or Python's `webbrowser` lands in that session's
/// Viewer instead of a separate browser window. The holder queues the address (like `roofd issue`); One Roof shows it
/// within a second. If One Roof is not running (nobody claims it in 4 s), or outside a session, or for anything but
/// http(s), it opens in the default browser, so nothing ever waits on it.
enum OpenURL {
    /// `<roofd folder>/bin/roof-open`, a link to this roofd binary (made by each holder before it starts its program).
    static var linkPath: String { Paths.dir + "/bin/roof-open" }

    static func ensureLink() -> String? {
        let exe = (Bundle.main.executablePath ?? CommandLine.arguments[0])
        let fm = FileManager.default
        try? fm.createDirectory(atPath: Paths.dir + "/bin", withIntermediateDirectories: true)
        if (try? fm.destinationOfSymbolicLink(atPath: linkPath)) == exe { return linkPath }
        try? fm.removeItem(atPath: linkPath)
        return (try? fm.createSymbolicLink(atPath: linkPath, withDestinationPath: exe)) != nil ? linkPath : nil
    }

    static func run(_ args: [String]) -> Never {
        guard let url = args.first(where: { !$0.hasPrefix("-") }), !url.isEmpty else {
            FileHandle.standardError.write(Data("usage: roof-open <url>\n".utf8))
            exit(2)
        }
        let env = ProcessInfo.processInfo.environment
        let web = url.lowercased().hasPrefix("http://") || url.lowercased().hasPrefix("https://")
        guard web, let id = env["ONEROOF_SESSION"], let control = env["ONEROOF_ROOFD"], Paths.validId(id) else {
            systemOpen(url)
        }
        let holder = (control as NSString).deletingLastPathComponent + "/\(id).sock"
        guard let r = try? Sock.holderRequest(holder, ["op": "open", "url": url], timeout: 2), let seq = r["seq"] as? Int else {
            systemOpen(url)
        }
        for _ in 0..<20 {
            usleep(200_000)
            if let a = try? Sock.holderRequest(holder, ["op": "openStatus", "seq": seq], timeout: 1), a["done"] as? Bool == true { exit(0) }
        }
        _ = try? Sock.holderRequest(holder, ["op": "openCancel", "seq": seq], timeout: 1)
        systemOpen(url)
    }

    static func systemOpen(_ url: String) -> Never {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [url]
        do { try p.run(); p.waitUntilExit(); exit(p.terminationStatus) } catch { exit(1) }
    }
}
