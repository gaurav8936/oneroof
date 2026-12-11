import Foundation

/// LAB-2995 · agent sessions → spans. Reads the Claude Code, Codex and Kimi transcripts One Roof already reads for the
/// Agents record (AgentCollector's file list), read-only, and turns each session into one trace:
///
///   invoke_agent <agent>            the session (root): account, model, tokens, cost, tool calls
///     turn <n> · <the ask>          one per owner ask: tokens in/out, cache, model, cost
///       execute_tool <name>         one per tool call: arguments, result (redacted), result size, latency, error
///
/// Ids are derived from the session id, so reading the same transcript again gives the same trace. Nothing is
/// written back to the transcripts.
public enum TranscriptSpans {
    public struct Context: Sendable {
        public var agent: String
        public var account: String
        public var sessionId: String
        public var path: String
        public var cwd: String
        public var prices: ModelPrices
        public var redactor: Redactor
        public init(agent: String, account: String, sessionId: String, path: String, cwd: String = "", prices: ModelPrices, redactor: Redactor) {
            self.agent = agent; self.account = account; self.sessionId = sessionId; self.path = path; self.cwd = cwd
            self.prices = prices; self.redactor = redactor
        }
    }

    // MARK: Building blocks

    struct Turn {
        var index: Int
        var ask: String
        var start: Date
        var end: Date
        var tokens: [String: TokenCount] = [:]
        var tools: [Tool] = []
        var errorText: String?
    }
    struct Tool {
        var id: String
        var name: String
        var args: String
        var start: Date
        var end: Date?
        var result: String?
        var bytes: Int?
        var error: String?
    }

    static let maxArgs = 4_000

    static func clip(_ s: String) -> String { s.count > maxArgs ? String(s.prefix(maxArgs)) : s }

    static func json(_ any: Any?) -> String {
        guard let any else { return "" }
        if let s = any as? String { return clip(s) }
        guard JSONSerialization.isValidJSONObject(any), let d = try? JSONSerialization.data(withJSONObject: any, options: [.sortedKeys]) else { return "" }
        return clip(String(decoding: d, as: UTF8.self))
    }

    /// Text of a tool result (a string, or a list of {type: text, text}).
    static func resultText(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let parts = any as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String ?? (($0["type"] as? String) == "input_text" ? $0["text"] as? String : nil) }.joined(separator: "\n")
        }
        return json(any)
    }

    static let exitRe = try! NSRegularExpression(pattern: #"(?i)(?:exit(?:ed with)? code|process exited with code)[:\s]+(-?\d+)"#)
    /// A non-zero exit code in a shell tool's output.
    static func exitError(_ s: String) -> String? {
        let head = String(s.prefix(400)), ns = head as NSString
        guard let m = exitRe.firstMatch(in: head, range: NSRange(location: 0, length: ns.length)),
              let c = Int(ns.substring(with: m.range(at: 1))), c != 0 else { return nil }
        return "exit code \(c)"
    }

    static func firstLine(_ s: String) -> String {
        let l = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
        return l.count > 160 ? String(l.prefix(159)) + "…" : l
    }

    // MARK: Claude Code

    public static func claude(_ data: Data, _ c: Context) -> [TraceSpan] {
        var turns: [Turn] = [], open: [String: (Int, Int)] = [:], seen = Set<String>(), cwd = c.cwd
        for d in TranscriptReader.lines(data) {
            let type = d["type"] as? String
            guard type == "user" || type == "assistant", d["isSidechain"] as? Bool != true,
                  let t = TranscriptReader.date(d["timestamp"]), let msg = d["message"] as? [String: Any] else { continue }
            if cwd.isEmpty, let w = d["cwd"] as? String { cwd = w }
            if !turns.isEmpty { turns[turns.count - 1].end = max(turns[turns.count - 1].end, t) }
            if type == "user" {
                if let parts = msg["content"] as? [[String: Any]] {
                    for p in parts where p["type"] as? String == "tool_result" {
                        guard let id = p["tool_use_id"] as? String, let (ti, ki) = open[id] else { continue }
                        let text = resultText(p["content"])
                        turns[ti].tools[ki].end = t
                        turns[ti].tools[ki].result = clip(text)
                        turns[ti].tools[ki].bytes = text.utf8.count
                        if p["is_error"] as? Bool == true { turns[ti].tools[ki].error = firstLine(text) }
                        open[id] = nil
                    }
                }
                if let ask = TranscriptReader.ownerText(msg["content"]), d["isMeta"] as? Bool != true {
                    turns.append(Turn(index: turns.count + 1, ask: TranscriptReader.shorten(ask), start: t, end: t))
                }
                continue
            }
            guard !turns.isEmpty else { continue }
            let ti = turns.count - 1
            if msg["model"] as? String == "<synthetic>" {
                let text = ((msg["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined(separator: " ")
                if text.lowercased().contains("error") || text.lowercased().contains("limit") { turns[ti].errorText = firstLine(text) }
                continue
            }
            for p in (msg["content"] as? [[String: Any]]) ?? [] where p["type"] as? String == "tool_use" {
                let id = p["id"] as? String ?? UUID().uuidString
                turns[ti].tools.append(Tool(id: id, name: p["name"] as? String ?? "tool", args: json(p["input"]), start: t))
                open[id] = (ti, turns[ti].tools.count - 1)
            }
            let mid = msg["id"] as? String ?? UUID().uuidString
            if !seen.contains(mid), let u = msg["usage"] as? [String: Any], let model = msg["model"] as? String {
                seen.insert(mid)
                turns[ti].tokens[model, default: TokenCount()] = turns[ti].tokens[model, default: TokenCount()] + TokenCount(
                    input: u["input_tokens"] as? Int ?? 0, cacheRead: u["cache_read_input_tokens"] as? Int ?? 0,
                    cacheWrite: u["cache_creation_input_tokens"] as? Int ?? 0, output: u["output_tokens"] as? Int ?? 0)
            }
        }
        var ctx = c; ctx.cwd = cwd
        return build(turns, ctx, system: "anthropic")
    }

    // MARK: Codex

    public static func codex(_ data: Data, _ c: Context) -> [TraceSpan] {
        var turns: [Turn] = [], open: [String: (Int, Int)] = [:], model = "codex", cwd = c.cwd, sid = c.sessionId
        var lastTotal = TokenCount(), sawRecords = false
        for d in TranscriptReader.lines(data) {
            guard let t = TranscriptReader.date(d["timestamp"]) else { continue }
            let p = d["payload"] as? [String: Any] ?? [:]
            if !turns.isEmpty { turns[turns.count - 1].end = max(turns[turns.count - 1].end, t) }
            switch d["type"] as? String {
            case "session_meta":
                sid = p["id"] as? String ?? p["session_id"] as? String ?? sid
                if cwd.isEmpty { cwd = p["cwd"] as? String ?? "" }
            case "turn_context":
                if let m = p["model"] as? String ?? (p["model"] as? [String: Any])?["model"] as? String { model = m }
                if cwd.isEmpty { cwd = p["cwd"] as? String ?? "" }
            case "token_usage_record":
                guard !turns.isEmpty, let u = p["usage"] as? [String: Any] else { continue }
                sawRecords = true
                let m = p["model"] as? String ?? model
                let cached = u["cached_input_tokens"] as? Int ?? 0
                turns[turns.count - 1].tokens[m, default: TokenCount()] = turns[turns.count - 1].tokens[m, default: TokenCount()] + TokenCount(
                    input: max(0, (u["input_tokens"] as? Int ?? 0) - cached), cacheRead: cached, output: u["output_tokens"] as? Int ?? 0)
            case "event_msg":
                switch p["type"] as? String {
                case "user_message":
                    if let m = p["message"] as? String, !TranscriptReader.isHarness(m) {
                        turns.append(Turn(index: turns.count + 1, ask: TranscriptReader.shorten(m), start: t, end: t))
                    }
                case "token_count":
                    // Older files have only cumulative totals: a turn gets the growth since the last reading.
                    guard !sawRecords, !turns.isEmpty, let info = p["info"] as? [String: Any], let u = info["total_token_usage"] as? [String: Any] else { continue }
                    let cached = u["cached_input_tokens"] as? Int ?? 0
                    let now = TokenCount(input: max(0, (u["input_tokens"] as? Int ?? 0) - cached), cacheRead: cached, output: u["output_tokens"] as? Int ?? 0)
                    let delta = TokenCount(input: max(0, now.input - lastTotal.input), cacheRead: max(0, now.cacheRead - lastTotal.cacheRead),
                                           output: max(0, now.output - lastTotal.output))
                    lastTotal = now
                    turns[turns.count - 1].tokens[model, default: TokenCount()] = turns[turns.count - 1].tokens[model, default: TokenCount()] + delta
                case "error", "stream_error":
                    if !turns.isEmpty { turns[turns.count - 1].errorText = firstLine(p["message"] as? String ?? "error") }
                default: break
                }
            case "response_item":
                guard !turns.isEmpty else { continue }
                let ti = turns.count - 1, ty = p["type"] as? String ?? ""
                if ty == "function_call" || ty == "custom_tool_call" || ty == "local_shell_call" {
                    let id = p["call_id"] as? String ?? UUID().uuidString
                    let args = (p["arguments"] as? String) ?? (p["input"] as? String) ?? json(p["action"])
                    turns[ti].tools.append(Tool(id: id, name: p["name"] as? String ?? (ty == "local_shell_call" ? "shell" : "tool"), args: clip(args), start: t))
                    open[id] = (ti, turns[ti].tools.count - 1)
                } else if ty == "function_call_output" || ty == "custom_tool_call_output" || ty == "local_shell_call_output" {
                    guard let id = p["call_id"] as? String, let (a, b) = open[id] else { continue }
                    var text = resultText(p["output"])
                    // Some outputs are a JSON string {"output": …, "metadata": {"exit_code": …}}.
                    if let d = text.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let inner = o["output"] as? String {
                        if let code = (o["metadata"] as? [String: Any])?["exit_code"] as? Int, code != 0 { turns[a].tools[b].error = "exit code \(code)" }
                        text = inner
                    }
                    turns[a].tools[b].end = t
                    turns[a].tools[b].result = clip(text)
                    turns[a].tools[b].bytes = text.utf8.count
                    if turns[a].tools[b].error == nil { turns[a].tools[b].error = exitError(text) }
                    open[id] = nil
                }
            default: break
            }
        }
        var ctx = c; ctx.cwd = cwd; ctx.sessionId = sid
        return build(turns, ctx, system: "openai")
    }

    // MARK: Kimi

    public static func kimi(_ data: Data, _ c: Context) -> [TraceSpan] {
        var turns: [Turn] = [], open: [String: (Int, Int)] = [:]
        for d in TranscriptReader.lines(data) {
            guard let ms = d["time"] as? Double else { continue }
            let t = Date(timeIntervalSince1970: ms / 1000)
            if !turns.isEmpty { turns[turns.count - 1].end = max(turns[turns.count - 1].end, t) }
            switch d["type"] as? String {
            case "turn.prompt":
                let text = ((d["input"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                let clean = TranscriptReader.stripHooks(text)
                if !clean.isEmpty && !TranscriptReader.isHarness(clean) {
                    turns.append(Turn(index: turns.count + 1, ask: TranscriptReader.shorten(clean), start: t, end: t))
                }
            case "usage.record":
                guard !turns.isEmpty, let u = d["usage"] as? [String: Any] else { continue }
                let model = (d["model"] as? String).map { $0.split(separator: "/").last.map(String.init) ?? $0 } ?? "kimi"
                turns[turns.count - 1].tokens[model, default: TokenCount()] = turns[turns.count - 1].tokens[model, default: TokenCount()] + TokenCount(
                    input: u["inputOther"] as? Int ?? 0, cacheRead: u["inputCacheRead"] as? Int ?? 0,
                    cacheWrite: u["inputCacheCreation"] as? Int ?? 0, output: u["output"] as? Int ?? 0)
            case "context.append_loop_event":
                guard !turns.isEmpty else { continue }
                let e = d["event"] as? [String: Any] ?? [:], ti = turns.count - 1
                if e["type"] as? String == "tool.call" {
                    let id = e["toolCallId"] as? String ?? UUID().uuidString
                    turns[ti].tools.append(Tool(id: id, name: e["name"] as? String ?? "tool", args: clip(e["argsRaw"] as? String ?? json(e["args"])), start: t))
                    open[id] = (ti, turns[ti].tools.count - 1)
                } else if e["type"] as? String == "tool.result", let id = e["toolCallId"] as? String, let (a, b) = open[id] {
                    let r = e["result"] as? [String: Any] ?? [:]
                    let text = resultText(r["output"])
                    if let dur = r["durationMs"] as? Double { turns[a].tools[b].end = turns[a].tools[b].start.addingTimeInterval(dur / 1000) }
                    else { turns[a].tools[b].end = t }
                    turns[a].tools[b].result = clip(text)
                    turns[a].tools[b].bytes = text.utf8.count
                    if r["isError"] as? Bool == true || r["is_error"] as? Bool == true { turns[a].tools[b].error = firstLine(text) }
                    else { turns[a].tools[b].error = exitError(text) }
                    open[id] = nil
                }
            case "turn.ended":
                if let r = d["reason"] as? String, !turns.isEmpty, r != "completed", r != "cancelled", r != "interrupted" {
                    turns[turns.count - 1].errorText = "turn ended: \(r)"
                }
            default: break
            }
        }
        return build(turns, c, system: "moonshot")
    }

    // MARK: Turns → spans

    static func build(_ turns: [Turn], _ c: Context, system: String) -> [TraceSpan] {
        guard let first = turns.first, let last = turns.last else { return [] }
        let traceId = SpanIds.stable("\(c.agent):\(c.sessionId)", bytes: 16)
        let rootId = SpanIds.stable("\(c.agent):\(c.sessionId):root", bytes: 8)
        var spans: [TraceSpan] = []
        var sessionTokens: [String: TokenCount] = [:], sessionCost = 0.0, priced = true, toolCount = 0, errors = 0
        for turn in turns {
            let turnId = SpanIds.stable("\(c.agent):\(c.sessionId):turn:\(turn.index)", bytes: 8)
            let all = turn.tokens.values.reduce(TokenCount(), +)
            let model = turn.tokens.max { $0.value.output < $1.value.output }?.key ?? "no reply"
            var cost = 0.0, turnPriced = !turn.tokens.isEmpty
            for (m, t) in turn.tokens { if let x = c.prices.cost(model: m, t) { cost += x } else { turnPriced = false } }
            if !turnPriced { priced = false }
            sessionCost += cost
            for (m, t) in turn.tokens { sessionTokens[m, default: TokenCount()] = sessionTokens[m, default: TokenCount()] + t }
            var end = turn.end
            for tool in turn.tools {
                let tEnd = tool.end ?? tool.start
                end = max(end, tEnd)
                var call = TracedToolCall(system: c.agent, tool: tool.name, arguments: tool.args, result: tool.result, resultBytes: tool.bytes,
                                    start: tool.start, end: tEnd, error: tool.error, parent: SpanContext(traceId: traceId, spanId: turnId),
                                    source: .agent, callId: tool.id, attributes: [SpanKeys.agent: .string(c.agent), SpanKeys.account: .string(c.account)])
                if tool.end == nil { call.attributes["oneroof.tool.unfinished"] = true }
                var s = call.span(traceId: traceId, spanId: SpanIds.stable("\(c.agent):\(c.sessionId):tool:\(tool.id)", bytes: 8))
                c.redactor.apply(&s)
                spans.append(s)
                toolCount += 1
                if tool.error != nil { errors += 1 }
            }
            var a: [String: SpanValue] = [
                SpanKeys.operation: "chat", SpanKeys.system: .string(system), SpanKeys.requestModel: .string(model),
                SpanKeys.inputTokens: .int(all.input + all.cacheRead + all.cacheWrite), SpanKeys.outputTokens: .int(all.output),
                SpanKeys.cacheRead: .int(all.cacheRead), SpanKeys.cacheWrite: .int(all.cacheWrite),
                SpanKeys.agent: .string(c.agent), SpanKeys.account: .string(c.account), SpanKeys.input: .string(turn.ask),
                "oneroof.tool_calls": .int(turn.tools.count),
            ]
            if turnPriced { a[SpanKeys.costUSD] = .double(cost); a[SpanKeys.costEstimated] = true }
            var s = TraceSpan(traceId: traceId, spanId: turnId, parentSpanId: rootId, name: "turn \(turn.index) · \(String(turn.ask.prefix(60)))",
                         source: .agent, start: turn.start, end: end, status: turn.errorText.map { SpanStatus.error($0) } ?? .ok, attributes: a)
            c.redactor.apply(&s)
            spans.append(s)
            if turn.errorText != nil { errors += 1 }
        }
        let all = sessionTokens.values.reduce(TokenCount(), +)
        let model = sessionTokens.max { $0.value.output < $1.value.output }?.key ?? "no reply"
        var a: [String: SpanValue] = [
            SpanKeys.operation: "invoke_agent", SpanKeys.agentName: .string(c.agent), SpanKeys.system: .string(system),
            SpanKeys.requestModel: .string(model), SpanKeys.conversationId: .string(c.sessionId),
            SpanKeys.inputTokens: .int(all.input + all.cacheRead + all.cacheWrite), SpanKeys.outputTokens: .int(all.output),
            SpanKeys.cacheRead: .int(all.cacheRead), SpanKeys.cacheWrite: .int(all.cacheWrite),
            SpanKeys.agent: .string(c.agent), SpanKeys.account: .string(c.account), SpanKeys.cwd: .string(c.cwd),
            SpanKeys.transcript: .string(c.path), "oneroof.turns": .int(turns.count), "oneroof.tool_calls": .int(toolCount),
            "oneroof.errors": .int(errors), SpanKeys.input: .string(first.ask),
        ]
        if priced && !sessionTokens.isEmpty { a[SpanKeys.costUSD] = .double(sessionCost); a[SpanKeys.costEstimated] = true }
        else if sessionCost > 0 { a[SpanKeys.costUSD] = .double(sessionCost); a[SpanKeys.costEstimated] = true; a["oneroof.cost_partial"] = true }
        let end = max(last.end, spans.map(\.end).max() ?? last.end)
        var root = TraceSpan(traceId: traceId, spanId: rootId, name: "invoke_agent \(c.agent) · \(Workspace.repoLabel(for: c.cwd))",
                        source: .agent, start: first.start, end: end, status: errors > 0 ? SpanStatus(.ok, "\(errors) error(s) inside") : .ok, attributes: a)
        c.redactor.apply(&root)
        return [root] + spans
    }
}

/// Reads every transcript from the last `days` into spans, caching per file (re-read only when it changed).
public final class AgentTraceCollector: @unchecked Sendable {
    public struct Cache: Codable {
        public var files: [String: String] = [:]
        public var spans: [String: [TraceSpan]] = [:]
        public init() {}
    }
    public let home: String
    public let dir: String
    private let lock = NSLock()
    public init(home: String = NSHomeDirectory(), dir: String = SpanStore.defaultDir) { self.home = home; self.dir = dir }

    var cacheFile: String { dir + "/agent-traces.json" }

    func load() -> Cache {
        guard let d = FileManager.default.contents(atPath: cacheFile) else { return Cache() }
        return (try? SpanStore.decoder().decode(Cache.self, from: d)) ?? Cache()
    }
    func save(_ c: Cache) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if let d = try? SpanStore.encoder().encode(c) { try? d.write(to: URL(fileURLWithPath: cacheFile), options: .atomic) }
    }

    /// Spans for every agent session touched in the last `days`. `redactor` and `prices` apply to newly read files.
    public func collect(days: Int, redactor: Redactor, prices: ModelPrices, now: Date = Date()) -> [TraceSpan] {
        lock.lock(); defer { lock.unlock() }
        var cache = load()
        let fm = FileManager.default
        let collector = AgentCollector(home: home, cacheFile: "/dev/null")
        var live = Set<String>()
        var kimiDirs: [String: [String: String]] = [:]
        for (path, agent, account) in collector.files(days: days, now: now) {
            live.insert(path)
            let a = (try? fm.attributesOfItem(atPath: path)) ?? [:]
            let stamp = "\((a[.size] as? Int) ?? 0):\(Int(((a[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970))"
            if cache.files[path] == stamp { continue }
            guard let data = fm.contents(atPath: path) else { continue }
            let sid = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            var ctx = TranscriptSpans.Context(agent: agent, account: account, sessionId: sid, path: path, prices: prices, redactor: redactor)
            let spans: [TraceSpan]
            switch agent {
            case "claude": spans = TranscriptSpans.claude(data, ctx)
            case "kimi":
                let session = (((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
                ctx.sessionId = (session as NSString).lastPathComponent
                if kimiDirs[account] == nil { kimiDirs[account] = collector.kimiWorkDirs(account: account) }
                ctx.cwd = kimiDirs[account]?[(session as NSString).resolvingSymlinksInPath] ?? ""
                spans = TranscriptSpans.kimi(data, ctx)
            default: spans = TranscriptSpans.codex(data, ctx)
            }
            cache.files[path] = stamp
            cache.spans[path] = spans
        }
        for k in cache.spans.keys where !live.contains(k) { cache.spans[k] = nil; cache.files[k] = nil }
        save(cache)
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        return cache.spans.values.joined().filter { $0.end >= since }
    }
}
