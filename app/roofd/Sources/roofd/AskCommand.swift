import Foundation
import OneRoofCore

/// ONR-16 / ONR-20 · `roofd ask`: put a typed card in the owner's Inbox from inside a One Roof session and wait for the
/// answer. Allow once or Deny, never "always"; no answer by the timeout means no.
///
///   roofd ask --title <text> [--kind Shell|Files|Send|Spend|Account] [--why <text>]
///             [--script <path> | --detail <text> | --detail-file <path>] [--source <name>] [--timeout <sec>] [--json]
///
/// With --script (a Shell card): after Allow, One Roof runs the script once as the owner, in the session's folder, if
/// it is unchanged; its output is printed here and its exit code is this command's.
/// Exit codes: 0 allowed (or the script's own code) · 2 usage · 3 denied · 4 no answer · 5 refused (Shell cards off,
/// bad script, not in a session).
enum AskCommand {
    static func run(_ args: [String]) -> Never {
        let env = ProcessInfo.processInfo.environment
        guard let id = env["ONEROOF_SESSION"], let control = env["ONEROOF_ROOFD"], Paths.validId(id) else {
            refuse("roofd ask: run this inside a One Roof session", code: 5)
        }
        var req: [String: Any] = ["op": "ask", "kind": "Unknown"]
        var timeout = 1800.0, json = false
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "--json" { json = true; i += 1; continue }
            guard i + 1 < args.count else { refuse("roofd ask: missing value for \(a)", code: 2) }
            let v = args[i + 1]
            switch a {
            case "--title": req["title"] = v
            case "--kind": req["kind"] = CardKind(loose: v).rawValue
            case "--why": req["why"] = v
            case "--detail": req["detail"] = v
            case "--detail-file":
                guard let t = try? String(contentsOfFile: v, encoding: .utf8) else { refuse("roofd ask: cannot read \(v)", code: 2) }
                req["detail"] = t
            case "--script":
                let p = v.hasPrefix("/") ? v : FileManager.default.currentDirectoryPath + "/" + v
                req["script"] = (p as NSString).standardizingPath
                req["kind"] = CardKind.shell.rawValue
                if let d = FileManager.default.contents(atPath: req["script"] as! String) { req["sha256"] = AskPolicy.sha256(d) }
            case "--source": req["source"] = v
            case "--timeout": timeout = Double(v) ?? timeout
            default: refuse("roofd ask: unknown option \(a)", code: 2)
            }
            i += 2
        }
        guard (req["title"] as? String)?.isEmpty == false else {
            refuse("usage: roofd ask --title <text> [--kind K] [--why <text>] [--script <path> | --detail <text>] [--timeout sec] [--json]", code: 2)
        }
        let holder = (control as NSString).deletingLastPathComponent + "/\(id).sock"
        let seq: Int
        do {
            let r = try Sock.holderRequest(holder, req, timeout: 3)
            guard let n = r["seq"] as? Int else { refuse("roofd ask: this session's roofd does not take cards (relaunch it after updating One Roof)", code: 5) }
            seq = n
        } catch {
            refuse("roofd ask: \(error)", code: 5)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            usleep(300_000)
            guard let r = try? Sock.holderRequest(holder, ["op": "askStatus", "seq": seq], timeout: 2), r["done"] as? Bool == true else { continue }
            finish(r, json: json)
        }
        _ = try? Sock.holderRequest(holder, ["op": "askCancel", "seq": seq], timeout: 2)
        finish(["done": true, "answer": "timeout"], json: json)
    }

    static func finish(_ r: [String: Any], json: Bool) -> Never {
        let answer = r["answer"] as? String ?? "gone"
        if json, let d = try? JSONSerialization.data(withJSONObject: r, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(d); print("")
        }
        switch answer {
        case "allow_once":
            if let why = r["refused"] as? String { if !json { print("Allowed, but not run: \(why)") }; exit(5) }
            if r["ran"] as? Bool == true {
                if !json { print(r["output"] as? String ?? "", terminator: "") }
                exit(Int32(r["code"] as? Int ?? 0))
            }
            if !json { print("Allowed once.") }
            exit(0)
        case "deny":
            if !json { print("Denied by the owner. Do not try another way; carry on without it or ask why.") }
            exit(3)
        case "timeout", "cancelled", "gone":
            if !json { print("No answer: treated as Deny.") }
            exit(4)
        default:
            exit(4)
        }
    }

    static func refuse(_ msg: String, code: Int32) -> Never {
        FileHandle.standardError.write(Data((msg + "\n").utf8))
        exit(code)
    }
}
