import Foundation

// 2.2.0 · LAB-2985 · import an MCP server's tools into the catalog, with their schemas.
//
// Where servers come from (read in place, never copied or changed): Claude Code's `~/.claude.json` (`mcpServers`, and
// each project's), Codex's `~/.codex/config.toml` (`[mcp_servers.<name>]`), a project's `.mcp.json`, and MCP connections
// in Settings › Connectors. Discovery is read-only and on demand: start the server (stdio) or POST to it (HTTP),
// `initialize`, `notifications/initialized`, `tools/list`, stop. The tools and their input schemas are kept in One Roof's
// data folder (`tools-mcp/<server>.json`) so the catalog shows them without starting anything again.
// A tool's side effects come from its annotations: `readOnlyHint: true` → read; otherwise write (the careful answer),
// so trying it always asks for a confirm.

public struct MCPServer: Equatable, Sendable, Identifiable {
    public var id: String
    public var command: [String]
    public var env: [String: String]
    public var url: String?
    /// Where the entry was read ("~/.claude.json", "~/.codex/config.toml", "Settings › Connectors" …).
    public var source: String
    public var transport: String { url != nil ? "HTTP" : "stdio" }
}

public struct MCPServers: Equatable, Sendable {
    public var servers: [MCPServer]

    public func server(_ id: String) -> MCPServer? { servers.first { $0.id == id } }

    /// Every server this Mac's agents know about, plus Settings › Connectors' MCP connections. First name wins.
    public static func discover(home: String = NSHomeDirectory(), project: String? = nil, registry: ConnectionRegistry? = nil) -> MCPServers {
        var out: [MCPServer] = []
        func add(_ s: MCPServer) { if !out.contains(where: { $0.id == s.id }) { out.append(s) } }
        for c in (registry ?? ConnectionRegistry.load()).connections where c.service == .mcp { if let s = server(from: c) { add(s) } }
        if let p = project, let d = FileManager.default.contents(atPath: (p as NSString).appendingPathComponent(".mcp.json")), let v = try? JSONValue(data: d) {
            for s in fromJSON(v["mcpServers"], source: "\((p as NSString).lastPathComponent)/.mcp.json") { add(s) }
        }
        if let d = FileManager.default.contents(atPath: home + "/.claude.json"), let v = try? JSONValue(data: d) {
            for s in fromJSON(v["mcpServers"], source: "~/.claude.json") { add(s) }
            for (_, pv) in v["projects"]?.object ?? [:] { for s in fromJSON(pv["mcpServers"], source: "~/.claude.json (project)") { add(s) } }
        }
        if let t = try? String(contentsOfFile: home + "/.codex/config.toml", encoding: .utf8) {
            for s in fromCodexTOML(t) { add(s) }
        }
        return MCPServers(servers: out)
    }

    public static func server(from c: Connection) -> MCPServer? {
        if !c.command.isEmpty { return MCPServer(id: c.id, command: c.command, env: [:], url: nil, source: "Settings › Connectors") }
        if let e = c.endpoint, !e.isEmpty { return MCPServer(id: c.id, command: [], env: [:], url: e, source: "Settings › Connectors") }
        return nil
    }

    static func fromJSON(_ v: JSONValue?, source: String) -> [MCPServer] {
        (v?.object ?? [:]).sorted { $0.key < $1.key }.compactMap { name, s in
            let url = s["url"]?.string
            let cmd = s["command"]?.string.map { [$0] + (s["args"]?.array.compactMap(\.string) ?? []) } ?? []
            if url == nil && cmd.isEmpty { return nil }
            return MCPServer(id: name, command: cmd, env: s["env"]?.object.compactMapValues(\.string) ?? [:], url: url, source: source)
        }
    }

    /// The `[mcp_servers.<name>]` tables of a Codex config: `command`, `args`, `url` (a small reader for exactly these keys).
    static func fromCodexTOML(_ text: String) -> [MCPServer] {
        var out: [MCPServer] = []
        var name: String?, cmd: String?, args: [String] = [], url: String?
        func flush() {
            if let n = name, cmd != nil || url != nil { out.append(MCPServer(id: n, command: cmd.map { [$0] + args } ?? [], env: [:], url: url, source: "~/.codex/config.toml")) }
            name = nil; cmd = nil; args = []; url = nil
        }
        func unquote(_ s: Substring) -> String { s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                flush()
                if line.hasPrefix("[mcp_servers."), !line.contains(".env]") {
                    let n = line.dropFirst("[mcp_servers.".count).dropLast()
                    if !n.contains(".") || n.hasPrefix("\"") { name = n.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
                }
                continue
            }
            guard name != nil, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces), val = line[line.index(after: eq)...]
            switch key {
            case "command": cmd = unquote(val)
            case "url": url = unquote(val)
            case "args":
                let inner = val.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                args = inner.split(separator: ",").map(unquote).filter { !$0.isEmpty }
            default: break
            }
        }
        flush()
        return out
    }
}

public struct MCPToolList: Equatable, Sendable {
    public var serverName: String
    public var serverVersion: String
    public var tools: [JSONValue]
}

/// A tiny MCP client: JSON-RPC 2.0 over stdio (newline-delimited) or HTTP (Streamable HTTP, JSON or one SSE event).
public enum MCPClient {
    public static let protocolVersion = "2025-06-18"

    public static func listTools(_ s: MCPServer, timeout: Double = 20) -> Result<MCPToolList, SlotError> {
        session(s, timeout: timeout) { rpc in
            let initialized = try rpc("initialize", .object(["protocolVersion": .string(protocolVersion), "capabilities": .object([:]),
                                                             "clientInfo": .object(["name": "One Roof", "version": "2.2.0"])]))
            try rpc("notifications/initialized", nil)
            let list = try rpc("tools/list", .object([:]))
            return MCPToolList(serverName: initialized.at("serverInfo.name")?.string ?? s.id, serverVersion: initialized.at("serverInfo.version")?.string ?? "",
                               tools: list["tools"]?.array ?? [])
        }
    }

    public static func call(_ s: MCPServer, tool: String, arguments: JSONValue, timeout: Double = 30) -> Result<JSONValue, SlotError> {
        session(s, timeout: timeout) { rpc in
            _ = try rpc("initialize", .object(["protocolVersion": .string(protocolVersion), "capabilities": .object([:]),
                                               "clientInfo": .object(["name": "One Roof", "version": "2.2.0"])]))
            try rpc("notifications/initialized", nil)
            let r = try rpc("tools/call", .object(["name": .string(tool), "arguments": arguments]))
            if r["isError"]?.bool == true { throw SlotError("the tool said: " + (r["content"]?.array.compactMap { $0["text"]?.string }.joined(separator: " ") ?? "an error")) }
            if let sc = r["structuredContent"], case .object = sc { return sc }
            // Text content that is JSON becomes the output; otherwise {"text": …}.
            let text = r["content"]?.array.compactMap { $0["text"]?.string }.joined(separator: "\n") ?? ""
            if let j = try? JSONValue(data: Data(text.utf8)), case .object = j { return j }
            return .object(["text": .string(text)])
        }
    }

    typealias RPC = (String, JSONValue?) throws -> JSONValue

    static func session<T>(_ s: MCPServer, timeout: Double, _ body: (RPC) throws -> T) -> Result<T, SlotError> {
        if let url = s.url { return httpSession(url, timeout: timeout, body) }
        guard !s.command.isEmpty else { return .failure(SlotError("\(s.id) has no command")) }
        let io: StdioRPC
        do { io = try StdioRPC(s.command, env: s.env) } catch { return .failure(error as? SlotError ?? SlotError("\(error)")) }
        defer { io.stop() }
        var next = 1
        do {
            return .success(try body { method, params in
                if method.hasPrefix("notifications/") { try io.send(.object(["jsonrpc": "2.0", "method": .string(method)])); return .null }
                let id = next; next += 1
                var msg: [String: JSONValue] = ["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method)]
                if let params { msg["params"] = params }
                try io.send(.object(msg))
                let deadline = Date().addingTimeInterval(timeout)
                while true {
                    let line = try io.readLine(until: deadline)
                    guard let v = try? JSONValue(data: Data(line.utf8)), v["id"]?.double == Double(id) else { continue }   // logs, notifications
                    if let e = v["error"] { throw SlotError("\(method): \(e["message"]?.string ?? e.text)") }
                    return v["result"] ?? .null
                }
            })
        } catch { return .failure(error as? SlotError ?? SlotError("\(error)")) }
    }

    static func httpSession<T>(_ url: String, timeout: Double, _ body: (RPC) throws -> T) -> Result<T, SlotError> {
        guard let u = URL(string: url) else { return .failure(SlotError("not an address: \(url)")) }
        var sessionId: String?
        var next = 1
        do {
            return .success(try body { method, params in
                var msg: [String: JSONValue] = ["jsonrpc": "2.0", "method": .string(method)]
                let isNote = method.hasPrefix("notifications/")
                if !isNote { msg["id"] = .number(Double(next)); next += 1 }
                if let params { msg["params"] = params }
                var req = URLRequest(url: u, timeoutInterval: timeout)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
                req.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
                if let sid = sessionId { req.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id") }
                req.httpBody = Data(JSONValue.object(msg).text.utf8)
                let (status, data, headers) = try ConnectorActions.send(req)
                if status == 401 || status == 403 { throw SlotError("needs sign-in (OAuth): not connected. One Roof does not sign in to MCP servers yet") }
                guard (200..<300).contains(status) else { throw SlotError("\(method): the server answered \(status)") }
                if let sid = headers["Mcp-Session-Id"] ?? headers["mcp-session-id"] { sessionId = sid }
                if isNote { return .null }
                let text = String(decoding: data, as: UTF8.self)
                let json = text.hasPrefix("{") ? text : text.split(separator: "\n").filter { $0.hasPrefix("data:") }.map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }.last ?? ""
                guard let v = try? JSONValue(data: Data(json.utf8)) else { throw SlotError("\(method): no JSON-RPC answer") }
                if let e = v["error"] { throw SlotError("\(method): \(e["message"]?.string ?? e.text)") }
                return v["result"] ?? .null
            })
        } catch { return .failure(error as? SlotError ?? SlotError("\(error)")) }
    }

    /// The imported tools as contracts (kind mcp).
    public static func contracts(server: String, tools: [JSONValue]) -> [ToolContract] {
        tools.compactMap { t in
            guard let name = t["name"]?.string else { return nil }
            let readOnly = t.at("annotations.readOnlyHint")?.bool == true
            let open = t.at("annotations.openWorldHint")?.bool ?? true
            return ToolContract(id: "mcp.\(server).\(name)", name: t["title"]?.string ?? t.at("annotations.title")?.string ?? name, version: "1.0.0",
                                summary: t["description"]?.string ?? "(no description)", kind: .mcp,
                                run: .object(["server": .string(server), "tool": .string(name)]),
                                input: t["inputSchema"] ?? .object(["type": "object"]),
                                output: t["outputSchema"] ?? .object(["type": "object"]),
                                sideEffects: readOnly ? .read : .write, dataClasses: ["public", "internal"], callers: ["*"],
                                approval: readOnly ? "none" : "confirm", costClass: "free", latencyClass: "fast", tier: open ? .l3 : .l2,
                                origin: .mcp(server: server), raw: t)
        }
    }
}

/// What import keeps: `tools-mcp/<server>.json` in One Roof's data folder.
public enum MCPImportStore {
    public static var dir: String {
        if let e = ProcessInfo.processInfo.environment["ONEROOF_TOOLS_MCP_DIR"], !e.isEmpty { return e }
        return Workspace.appSupport + "/tools-mcp"
    }

    public struct Imported: Equatable, Sendable {
        public var server: String
        public var serverName: String
        public var imported: String
        public var source: String
        public var tools: [ToolContract]
    }

    /// Discover (read-only) and keep the result. Returns the import or why it failed.
    public static func importTools(_ s: MCPServer, dir: String = MCPImportStore.dir) -> Result<Imported, SlotError> {
        switch MCPClient.listTools(s) {
        case .failure(let e): return .failure(e)
        case .success(let r):
            let v: JSONValue = .object(["server": .string(s.id), "server_name": .string(r.serverName), "server_version": .string(r.serverVersion),
                                        "source": .string(s.source), "transport": .string(s.transport),
                                        "imported": .string(ISO8601DateFormatter().string(from: Date())), "tools": .array(r.tools)])
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? Data((v.pretty + "\n").utf8).write(to: URL(fileURLWithPath: (dir as NSString).appendingPathComponent(safe(s.id) + ".json")), options: .atomic)
            return .success(Imported(server: s.id, serverName: r.serverName, imported: v["imported"]?.string ?? "", source: s.source,
                                     tools: MCPClient.contracts(server: s.id, tools: r.tools)))
        }
    }

    public static func load(dir: String = MCPImportStore.dir) -> [Imported] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        return names.compactMap { n in
            guard let d = FileManager.default.contents(atPath: (dir as NSString).appendingPathComponent(n)), let v = try? JSONValue(data: d),
                  let server = v["server"]?.string else { return nil }
            return Imported(server: server, serverName: v["server_name"]?.string ?? server, imported: v["imported"]?.string ?? "",
                            source: v["source"]?.string ?? "", tools: MCPClient.contracts(server: server, tools: v["tools"]?.array ?? []))
        }
    }

    static func safe(_ s: String) -> String { String(s.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" }) }
}

/// A child process spoken to in newline-delimited JSON-RPC.
final class StdioRPC: @unchecked Sendable {
    let process = Process()
    let input: FileHandle
    private let cond = NSCondition()
    private var buffer = Data()
    private var closed = false
    private var errTail = Data()
    private let outHandle: FileHandle, errHandle: FileHandle

    init(_ argv: [String], env: [String: String]) throws {
        let first = argv[0]
        let exe = ToolProcess.which(first) ?? first
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = Array(argv.dropFirst())
        var e = ProcessInfo.processInfo.environment
        e["PATH"] = ToolProcess.searchPath + ":" + (e["PATH"] ?? "")
        for (k, v) in env { e[k] = v }
        process.environment = e
        let i = Pipe(), o = Pipe(), er = Pipe()
        process.standardInput = i; process.standardOutput = o; process.standardError = er
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        input = i.fileHandleForWriting; outHandle = o.fileHandleForReading; errHandle = er.fileHandleForReading
        outHandle.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            guard let self else { return }
            self.cond.lock(); if d.isEmpty { self.closed = true } else { self.buffer.append(d) }; self.cond.broadcast(); self.cond.unlock()
        }
        errHandle.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            guard let self, !d.isEmpty else { return }
            self.cond.lock(); self.errTail.append(d); if self.errTail.count > 2000 { self.errTail = self.errTail.suffix(2000) }; self.cond.unlock()
        }
        do { try process.run() } catch { throw SlotError("could not start \(exe): \(error.localizedDescription)") }
    }

    deinit { outHandle.readabilityHandler = nil; errHandle.readabilityHandler = nil }

    func send(_ v: JSONValue) throws {
        do { try input.write(contentsOf: Data((v.text + "\n").utf8)) } catch { throw SlotError("the server is not running: \(tail())") }
    }

    func readLine(until deadline: Date) throws -> String {
        cond.lock(); defer { cond.unlock() }
        while true {
            if let i = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<i], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...i)
                if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                return line
            }
            if closed { throw SlotError("the server exited" + (errTail.isEmpty ? "" : ": " + String(String(decoding: errTail, as: UTF8.self).suffix(300)))) }
            if !cond.wait(until: deadline) { throw SlotError("the server did not answer in time") }
        }
    }

    private func tail() -> String { cond.lock(); defer { cond.unlock() }; return String(decoding: errTail, as: UTF8.self) }

    func stop() {
        outHandle.readabilityHandler = nil; errHandle.readabilityHandler = nil
        try? input.close()
        if process.isRunning { process.terminate() }
    }
}
