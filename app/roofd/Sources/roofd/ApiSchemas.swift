import Foundation

/// LAB-2925 · roofd describes itself (after Rex's `rex api list|describe|call`): every control method and every
/// `roof session` command has a JSON Schema for its parameters and an example, so an agent learns the API from the
/// running binary instead of from docs in its context. `RoofdTests.ApiSchemaTests` fails when a method has none.
enum ApiSchemas {
    struct Entry {
        let name: String
        let kind: String            // "method" (roofd.sock JSON) or "command" (`roof session …`)
        let summary: String
        let params: [String: Any]   // JSON Schema (object)
        let example: String
        /// Changes something (a session, a setting): an agent inside a session may call it only on its own tree.
        let writes: Bool
    }

    private static func object(_ props: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        var o: [String: Any] = ["type": "object", "properties": props, "additionalProperties": false]
        if !required.isEmpty { o["required"] = required }
        return o
    }
    private static let id: [String: Any] = ["type": "string", "pattern": "^[A-Za-z0-9_-]{1,40}$", "description": "session id"]
    private static let target: [String: Any] = ["type": "string", "description": "session id, label, or \"self\""]

    static let all: [Entry] = [
        // MARK: roofd.sock methods (Daemon.handle)
        Entry(name: "hello", kind: "method", summary: "Daemon version, protocol, pid, session count, memory.",
              params: object([:]), example: #"{"method":"hello"}"#, writes: false),
        Entry(name: "list", kind: "method", summary: "Every session's info (as `info`).",
              params: object([:]), example: #"{"method":"list"}"#, writes: false),
        Entry(name: "info", kind: "method", summary: "One session: status, agent, program report, folder, parent, size, memory.",
              params: object(["id": id], required: ["id"]), example: #"{"method":"info","params":{"id":"web"}}"#, writes: false),
        Entry(name: "read", kind: "method", summary: "The session's screen as text (the bottom `lines`; 0 = all).",
              params: object(["id": id, "lines": ["type": "integer", "minimum": 0]], required: ["id"]),
              example: #"{"method":"read","params":{"id":"web","lines":40}}"#, writes: false),
        Entry(name: "input", kind: "method", summary: "Type into the session (`submit` adds Enter).",
              params: object(["id": id, "text": ["type": "string"], "bytes_b64": ["type": "string"], "submit": ["type": "boolean"]],
                             required: ["id"]),
              example: #"{"method":"input","params":{"id":"web","text":"q","submit":true}}"#, writes: true),
        Entry(name: "signal", kind: "method", summary: "Send a signal to the session's foreground process group (default SIGINT).",
              params: object(["id": id, "signal": ["type": "integer"]], required: ["id"]),
              example: #"{"method":"signal","params":{"id":"web","signal":2}}"#, writes: true),
        Entry(name: "close", kind: "method", summary: "End the session (SIGHUP, then SIGKILL after `grace_ms`).",
              params: object(["id": id, "grace_ms": ["type": "integer", "minimum": 0]], required: ["id"]),
              example: #"{"method":"close","params":{"id":"web"}}"#, writes: true),
        Entry(name: "seen", kind: "method", summary: "The owner looked: a finished turn is no longer news.",
              params: object(["id": id], required: ["id"]), example: #"{"method":"seen","params":{"id":"web"}}"#, writes: true),
        Entry(name: "create", kind: "method", summary: "Start a session (idempotent: an existing id returns its info).",
              params: object(["id": id, "label": ["type": "string"], "cwd": ["type": "string"],
                              "argv": ["type": "array", "items": ["type": "string"], "minItems": 1],
                              "env": ["type": "object", "additionalProperties": ["type": "string"]],
                              "cols": ["type": "integer"], "rows": ["type": "integer"],
                              "kind": ["type": "string", "description": "agent kind (claude, codex, …)"],
                              "opening": ["type": "string", "description": "message the holder types once the agent is ready"]],
                             required: ["id"]),
              example: #"{"method":"create","params":{"id":"web","cwd":"/tmp","argv":["npm","run","dev"]}}"#, writes: true),
        Entry(name: "issueDone", kind: "method", summary: "The app's answer to a `roofd issue` request (app only).",
              params: object(["id": id, "seq": ["type": "integer"], "error": ["type": "string"]], required: ["id", "seq"]),
              example: #"{"method":"issueDone","params":{"id":"web","seq":1}}"#, writes: true),
        Entry(name: "openDone", kind: "method", summary: "The app showed a `roof-open` address in the session's Viewer (app only).",
              params: object(["id": id, "seq": ["type": "integer"]], required: ["id", "seq"]),
              example: #"{"method":"openDone","params":{"id":"web","seq":2}}"#, writes: true),
        Entry(name: "askDone", kind: "method", summary: "The owner's answer to a card from `roofd ask` (Allow once or Deny; app and phone only).",
              params: object(["id": id, "seq": ["type": "integer"], "answer": ["type": "string", "enum": ["allow_once", "deny"]],
                              "by": ["type": "string", "description": "where it was answered: mac, iphone, ipad"]],
                             required: ["id", "seq", "answer"]),
              example: #"{"method":"askDone","params":{"id":"web","seq":3,"answer":"allow_once","by":"mac"}}"#, writes: true),
        Entry(name: "scheduler", kind: "method", summary: "Read or set Settings › Allow scheduled runs (app only).",
              params: object(["enabled": ["type": "boolean"], "store": ["type": "string"], "projects": ["type": "string"],
                              "shared": ["type": "string"]]),
              example: #"{"method":"scheduler"}"#, writes: true),
        Entry(name: "upgrade", kind: "method", summary: "Exit so a newer roofd takes over; sessions keep running (app only).",
              params: object([:]), example: #"{"method":"upgrade"}"#, writes: true),

        // MARK: roof session commands (SessionCtl)
        Entry(name: "session.ls", kind: "command", summary: "Every session: id, label, agent, status, folder, parent.",
              params: object([:]), example: "roof session ls --json", writes: false),
        Entry(name: "session.info", kind: "command", summary: "One session, everything roofd knows.",
              params: object(["s": target], required: ["s"]), example: "roof session info web", writes: false),
        Entry(name: "session.capture", kind: "command", summary: "Its screen (the bottom N lines; default all).",
              params: object(["s": target, "lines": ["type": "integer", "minimum": 0]], required: ["s"]),
              example: "roof session capture web --lines 40 --json", writes: false),
        Entry(name: "session.send", kind: "command", summary: "Type into it; only your own session or one you started (exit 5 otherwise).",
              params: object(["s": target, "text": ["type": "string"], "submit": ["type": "boolean"]], required: ["s", "text"]),
              example: "roof session send web q --submit", writes: true),
        Entry(name: "session.run", kind: "command", summary: "Start a session as a child of this one; prints its id.",
              params: object(["label": ["type": "string"], "cwd": ["type": "string"], "id": id,
                              "argv": ["type": "array", "items": ["type": "string"], "minItems": 1]], required: ["argv"]),
              example: "roof session run --label web -- npm run dev", writes: true),
        Entry(name: "session.kill", kind: "command", summary: "End it; only your own session or one you started (exit 5 otherwise).",
              params: object(["s": target], required: ["s"]), example: "roof session kill web", writes: true),
        Entry(name: "session.wait", kind: "command", summary: "Wait for text, a listening port, idle, or exit (exit 124 on timeout).",
              params: object(["s": target, "for": ["type": "string", "enum": ["text", "port", "idle", "exit"]],
                              "pattern": ["type": "string", "description": "with for=text: a regular expression"],
                              "timeout": ["type": "number", "default": 300]], required: ["s", "for"]),
              example: "roof session wait web --for-port --timeout 120", writes: false),
    ]

    static func entry(_ name: String) -> Entry? { all.first { $0.name == name } }

    static func json(_ e: Entry) -> [String: Any] {
        ["name": e.name, "kind": e.kind, "summary": e.summary, "params": e.params, "example": e.example, "writes": e.writes]
    }
}
