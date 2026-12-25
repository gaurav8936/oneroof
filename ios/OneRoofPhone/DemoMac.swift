import Foundation

// LAB-2745 · A built-in Mac for App Review and a first look: "Try the demo" on the pairing screen pairs with it.
// It answers the same paths the real Mac helper does, from memory, with no network. Three made-up sessions: one
// needs you (a question with buttons), one is working, one is a plain terminal.

enum DemoMac {
    static let host = "demo.oneroof.invalid"
    static let pairing = Pairing(hosts: [host], token: "demo", name: "Demo Mac")

    private static let lock = NSLock()
    private static var typed: [String: String] = [:]   // what the phone typed into each session
    private static var answered = Set<String>()

    fileprivate static let now = Date().timeIntervalSince1970

    fileprivate struct Fake {
        let id, name, agent, status, cwd, caption, group: String
        let question: String
        let minutesAgo: Double
    }

    fileprivate static let fakes: [Fake] = [
        Fake(id: "demo-checkout", name: "Fix the checkout tests", agent: "claude", status: "blocked",
             cwd: "~/code/shop-app", caption: "Wants to run the test suite", group: "needsYou",
             question: "Run npm test in ~/code/shop-app?", minutesAgo: 2),
        Fake(id: "demo-billing", name: "Refactor billing module", agent: "codex", status: "working",
             cwd: "~/code/shop-app", caption: "Editing invoice.ts · 7 files changed", group: "active",
             question: "", minutesAgo: 0.3),
        Fake(id: "demo-docs", name: "Docs site", agent: "", status: "idle",
             cwd: "~/code/docs", caption: "npm run dev · port 5173", group: "active",
             question: "", minutesAgo: 14),
    ]

    private static func row(_ f: Fake) -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        let done = answered.contains(f.id)
        var r: [String: Any] = [
            "id": f.id, "label": f.name, "title": f.name, "name": f.name,
            "status": done ? "working" : f.status, "question": done ? "" : f.question, "cwd": f.cwd,
            "active": now - f.minutesAgo * 60, "created": now - 3600, "attached": false, "exited": false,
            "fromPhone": false, "group": done ? "active" : f.group, "caption": done ? "Running the tests" : f.caption,
            "needsYou": !done && f.group == "needsYou", "live": true, "isShell": f.agent.isEmpty,
        ]
        if !f.agent.isEmpty { r["agent"] = f.agent }
        return r
    }

    // LAB-2828 · two made-up files: a PDF the agent sent to the phone, and a CSV it wrote.
    struct DemoFile {
        let id, name, ext, kind, sid, source, note: String
        let minutesAgo: Double
        let data: Data
        var version: String { "\(data.count)-1" }
        var row: [String: Any] {
            let session = DemoMac.fakes.first { $0.id == sid }?.name ?? ""
            var r: [String: Any] = ["id": id, "name": name, "path": "~/code/shop-app/out/\(name)", "ext": ext, "kind": kind,
                                    "mime": ext == "pdf" ? "application/pdf" : "text/csv", "size": data.count,
                                    "modified": DemoMac.now - minutesAgo * 60, "version": version, "source": source,
                                    "sid": sid, "note": note, "sessionName": session]
            if source == "shared" { r["sharedAt"] = DemoMac.now - minutesAgo * 60 }
            return r
        }
    }

    static let demoFiles: [DemoFile] = [
        DemoFile(id: "d0c0ffee00000000aaaa", name: "Checkout test report.pdf", ext: "pdf", kind: "pdf", sid: "demo-checkout",
                 source: "shared", note: "All 42 checkout tests pass after the fix", minutesAgo: 1,
                 data: pdf(["Checkout tests: report", "", "42 tests, 42 passed, 0 failed (3.1 s)",
                            "Fixed: tax was added before the discount.", "Changed: src/checkout/total.ts (+6, -2)",
                            "New: 2 tests for discounts with tax."])),
        DemoFile(id: "d0c0ffee00000000bbbb", name: "invoices-before-after.csv", ext: "csv", kind: "sheet", sid: "demo-billing",
                 source: "agent", note: "", minutesAgo: 9,
                 data: Data("invoice,before,after\nINV-1001,104.50,104.50\nINV-1002,88.10,87.95\nINV-1003,250.00,250.00\n".utf8)),
    ]

    /// A one-page PDF with these lines (Helvetica), built by hand so the demo needs no files.
    static func pdf(_ lines: [String]) -> Data {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)") }
        var content = ""
        for (i, l) in lines.enumerated() {
            content += "BT /F1 \(i == 0 ? 22 : 13) Tf 72 \(720 - i * 24) Td (\(esc(l))) Tj ET\n"
        }
        let objs = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
                    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
                    "<< /Length \(content.utf8.count) >>\nstream\n\(content)endstream",
                    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
        var out = "%PDF-1.4\n", offsets: [Int] = []
        for (i, o) in objs.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(i + 1) 0 obj\n\(o)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objs.count + 1)\n0000000000 65535 f \n"
        for o in offsets { out += String(format: "%010d 00000 n \n", o) }
        out += "trailer\n<< /Size \(objs.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%EOF\n"
        return Data(out.utf8)
    }

    /// The JSON the real helper would send for `method path`, or a 404-style error.
    static func respond(_ method: String, _ path: String, _ body: Data?) throws -> Data {
        let url = URLComponents(string: "http://\(host)\(path)")
        let parts = (url?.path ?? path).split(separator: "/").map(String.init)   // ["api", "sessions", id, …]
        let q = Dictionary((url?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let obj = try answer(method, parts, q, body)
        return try JSONSerialization.data(withJSONObject: obj)
    }

    private static func answer(_ method: String, _ p: [String], _ q: [String: String], _ body: Data?) throws -> Any {
        guard p.first == "api" else { throw BridgeError(message: "Not in the demo") }
        let rest = Array(p.dropFirst())
        switch (method, rest.count, rest.first) {
        case ("GET", 1, "hello"):
            return ["name": "Demo Mac", "bridge": "demo", "sessions": fakes.count, "hosts": [host]]
        case ("GET", 1, "sessions"):
            return ["sessions": fakes.map(row)]
        case ("GET", 1, "projects"):
            return ["projects": [["path": "~/code/shop-app", "name": "shop-app"], ["path": "~/code/docs", "name": "docs"]]]
        case ("GET", 1, "seats"):
            return ["seats": [] as [Any]]
        case ("GET", 1, "push"):
            return ["enabled": false, "reason": "The demo Mac doesn't send alerts. Pair your own Mac to get them."]
        case ("POST", 1, "devices"), ("POST", 1, "preview"):
            throw BridgeError(message: "Not available in the demo. Pair your own Mac to use this.")
        case ("GET", 1, "search"):
            let term = (q["q"] ?? "").lowercased()
            let hits = fakes.filter { term.isEmpty || $0.name.lowercased().contains(term) || $0.caption.lowercased().contains(term) }
            return ["results": hits.map { var r = row($0); r["hit"] = ["where": "name", "snippet": $0.name]; return r }]
        case ("GET", 1, "issues"):
            return ["issues": [] as [Any]]
        case ("POST", 1, "sessions"):
            throw BridgeError(message: "The demo Mac can't start sessions. Pair your own Mac to start one.")
        case ("GET", 2, "mac") where rest[1] == "actions":   // ONR-155: the Mac's app takes a Crew (helper 0.23.2)
            return ["reading": true, "version": "demo", "actions": ["session.new", "session.new.crew"], "crewArgs": true,
                    "roles": [["id": "reviewer", "title": "Reviewer", "about": "Finds what is wrong with each change before you see it.", "trigger": "eachChange"],
                              ["id": "verifier", "title": "Verifier", "about": "Runs the checks and confirms the change does what it says.", "trigger": "eachChange"],
                              ["id": "test-writer", "title": "Test writer", "about": "Adds the missing tests for each change.", "trigger": "eachChange"],
                              ["id": "plan-reviewer", "title": "Plan reviewer", "about": "Reads the plan before any code.", "trigger": "plan"]]]
        case ("POST", 2, "mac") where rest[1] == "session":
            throw BridgeError(message: "The demo Mac can't start sessions, with or without a crew. Pair your own Mac to start one.")
        case ("GET", 1, "files"):   // LAB-2828
            return ["files": demoFiles.map(\.row), "sessions": fakes.count]
        default:
            break
        }
        if rest.first == "files", rest.count >= 2, method == "GET" {   // LAB-2829: one file, its bytes, its picture
            guard let f = demoFiles.first(where: { $0.id == rest[1] }) else { throw BridgeError(message: "No such file") }
            switch rest.count == 2 ? "" : rest[2] {
            case "": return f.row
            case "content":
                let off = min(Int(q["offset"] ?? "0") ?? 0, f.data.count), n = max(1, Int(q["length"] ?? "1") ?? 1)
                let part = f.data.subdata(in: off..<min(f.data.count, off + n))
                return ["offset": off, "length": part.count, "size": f.data.count, "version": f.version,
                        "data": part.base64EncodedString(), "done": off + part.count >= f.data.count]
            case "thumb": return ["id": f.id, "png": NSNull()]
            default: throw BridgeError(message: "Not in the demo")
            }
        }
        if rest.count == 3, rest[0] == "sessions", rest[2] == "files", method == "GET" {
            return ["files": demoFiles.filter { $0.sid == rest[1] }.map(\.row), "session": rest[1]]
        }
        guard rest.first == "sessions", rest.count >= 3, let f = fakes.first(where: { $0.id == rest[1] }) else {
            throw BridgeError(message: "Not in the demo")
        }
        let id = f.id
        switch (method, rest[2]) {
        case ("GET", "screen"):
            return ["text": plainScreen(id), "session": row(f)]
        case ("POST", "input"):
            let j = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let text = j["text"] as? String ?? ""
            lock.lock()
            typed[id, default: ""] += text + ((j["submit"] as? Bool ?? false) ? "\n" : "")
            if f.group == "needsYou" { answered.insert(id) }
            lock.unlock()
            return ["ok": true]
        case ("POST", "interrupt"), ("POST", "close"):
            return ["ok": true]
        case ("GET", "question"):
            lock.lock(); let done = answered.contains(id); lock.unlock()
            guard !f.question.isEmpty, !done else { throw BridgeError(message: "No question") }
            return ["text": f.question, "choices": [
                ["label": "Yes", "text": "1", "safe": true],
                ["label": "Yes, and don't ask again", "text": "2", "safe": false],
                ["label": "No, tell Claude what to do", "key": "escape", "safe": true],
            ]]
        case ("GET", "changes") where rest.count == 3:
            return ["repo": "shop-app", "branch": "fix/checkout-tests", "files": [
                ["path": "src/checkout/total.ts", "status": "M", "added": 6, "removed": 2],
                ["path": "src/checkout/total.test.ts", "status": "M", "added": 14, "removed": 0],
            ]]
        case ("GET", "changes"):
            let path = q["path"] ?? "src/checkout/total.ts"
            return ["path": path, "diff": demoDiff(path)]
        case ("GET", "context"):
            return ["tickets": [] as [Any]]
        case ("GET", "ports"):
            let ports: [[String: Any]] = f.agent.isEmpty ? [["port": 5173, "command": "node"]] : []
            return ports
        case ("GET", "timeline") where rest.count == 3:
            return timeline(f)
        case ("GET", "timeline"):
            return ["id": rest.last ?? "", "kind": "tool", "title": "npm test", "at": now - 300,
                    "text": "PASS src/checkout/total.test.ts\n  ✓ adds tax after the discount (4 ms)\n  ✓ rounds to cents (1 ms)"]
        case ("GET", "conversation"):
            return conversation(f)
        case ("POST", "attach"):
            return ["path": "~/Library/Caches/OneRoof/pastes/demo.png", "bytes": body?.count ?? 0]
        default:
            throw BridgeError(message: "Not in the demo")
        }
    }

    private static func turns(_ f: Fake) -> [(String, String, [(String, String)])] {
        switch f.id {
        case "demo-checkout":
            return [("The checkout total is wrong when a discount code is used. Find out why and fix it.",
                     "The discount is applied after tax, so tax is charged on the full price. I'll move it before tax.",
                     [("Read src/checkout/total.ts", "read"), ("Edit src/checkout/total.ts", "edit")]),
                    ("Add a test for it.", "Added two tests: tax after the discount, and rounding to cents.",
                     [("Edit src/checkout/total.test.ts", "edit")]),
                    ("Run the tests.", "I need your permission to run npm test.", [("npm test", "tool")])]
        case "demo-billing":
            return [("Split billing into invoice and payment modules, no behaviour change.",
                     "Plan: move invoice code to invoice.ts, payment code to payment.ts, keep the old exports.",
                     [("Read src/billing/index.ts", "read"), ("Write src/billing/invoice.ts", "edit")])]
        default:
            return [("Start the docs dev server.", "Running on http://localhost:5173.", [("npm run dev", "tool")])]
        }
    }

    private static func timeline(_ f: Fake) -> [String: Any] {
        let t = turns(f)
        let ms: [[String: Any]] = t.enumerated().map { i, turn in
            let at = now - Double(t.count - i) * 600
            return ["id": "m\(i)", "kind": "prompt", "title": turn.0, "at": at, "seconds": 540,
                    "steps": turn.2.enumerated().map { j, s in
                        ["id": "m\(i)s\(j)", "kind": s.1, "title": s.0, "at": at + Double(j + 1) * 60, "ok": true] as [String: Any]
                    }]
        }
        return ["agent": f.agent.isEmpty ? "shell" : f.agent, "started": now - 3600, "elapsed": 3600,
                "turns": t.count, "steps": t.reduce(0) { $0 + $1.2.count }, "milestones": ms]
    }

    private static func conversation(_ f: Fake) -> [String: Any] {
        let t = turns(f)
        let ms: [[String: Any]] = t.enumerated().map { i, turn in
            let at = now - Double(t.count - i) * 600
            var items: [[String: Any]] = [["id": "m\(i)r", "kind": "reply", "title": "", "at": at + 30, "text": turn.1]]
            items += turn.2.enumerated().map { j, s in
                ["id": "m\(i)s\(j)", "kind": s.1, "title": s.0, "at": at + Double(j + 1) * 60, "ok": true] as [String: Any]
            }
            return ["id": "m\(i)", "kind": "prompt", "title": turn.0, "at": at, "text": turn.0, "items": items]
        }
        return ["agent": f.agent.isEmpty ? "shell" : f.agent, "milestones": ms, "total": t.count, "first": 0, "last": t.count - 1]
    }

    private static func demoDiff(_ path: String) -> String {
        path.hasSuffix("test.ts")
            ? "@@ -40,0 +41,14 @@\n+test('adds tax after the discount', () => {\n+  expect(total({ price: 100, code: 'SAVE10', tax: 0.08 })).toBe(97.2)\n+})\n"
            : "@@ -12,8 +12,12 @@ export function total(o: Order) {\n-  const taxed = o.price * (1 + o.tax)\n-  return applyDiscount(taxed, o.code)\n+  const discounted = applyDiscount(o.price, o.code)\n+  return round2(discounted * (1 + o.tax))\n }\n"
    }

    private static func plainScreen(_ id: String) -> String {
        lock.lock(); let t = typed[id] ?? ""; lock.unlock()
        return terminalText(id).replacingOccurrences(of: "\u{1b}\\[[0-9;]*m", with: "", options: .regularExpression) + t
    }

    /// What the live terminal shows for a demo session (ANSI colours, CRLF line ends).
    static func terminalText(_ id: String) -> String {
        let dim = "\u{1b}[2m", bold = "\u{1b}[1m", green = "\u{1b}[32m", cyan = "\u{1b}[36m", off = "\u{1b}[0m"
        let lines: [String]
        switch id {
        case "demo-checkout":
            lines = ["\(bold)> The checkout total is wrong when a discount code is used.\(off)", "",
                     "● The discount is applied after tax. Moving it before tax.", "",
                     "\(dim)  Edit src/checkout/total.ts\(off)",
                     "\(green)  + const discounted = applyDiscount(o.price, o.code)\(off)",
                     "\(green)  + return round2(discounted * (1 + o.tax))\(off)", "",
                     "\(bold)Run npm test in ~/code/shop-app?\(off)",
                     "\(cyan)❯ 1. Yes\(off)", "  2. Yes, and don't ask again", "  3. No, tell Claude what to do", ""]
        case "demo-billing":
            lines = ["\(bold)> Split billing into invoice and payment modules.\(off)", "",
                     "• Moving invoice code to src/billing/invoice.ts", "\(dim)  7 files changed, +212 −188\(off)",
                     "• Working… (1m 12s)", ""]
        default:
            lines = ["\(green)~/code/docs$\(off) npm run dev", "", "  VITE ready in 412 ms", "",
                     "  ➜  Local:   http://localhost:5173/", "", "\(green)~/code/docs$\(off) "]
        }
        return lines.joined(separator: "\r\n")
    }
}
