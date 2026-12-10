import Foundation

/// LAB-2922 · the Program Status Protocol (OSC 7501 rev 0.4, an open spec published with Rex): a program tells the
/// terminal what it is doing (idle, working, blocked on a permission or a question, done, error) instead of the
/// terminal guessing from the screen. Codex, Antigravity and Kimi emit it (R0 spike, docs/architecture/
/// 20261209_01_r0-osc-status-and-reboot-spikes.md).
///
/// Ghostty's OSC parser drops every OSC number it does not know before RoofVT sees it (osc.zig: `7` then `5` →
/// invalid), so roofd's holder runs `ProgramStatusScanner` over the PTY bytes itself, keeps a `ProgramStatusRecords`
/// per session and hands the effective record to `StatusEngine.program(_:at:)`, the strongest signal there is.
/// Pure and clock-free, so the rules are unit-tested.

public struct ProgramStatusRecord: Sendable, Equatable {
    public enum State: String, Sendable { case idle, working, done, blocked, error }
    public enum Kind: String, Sendable { case permission, question, auth }

    public var state: State
    public var id: String?
    public var kind: Kind?
    public var progress: Int?
    public var app: String?
    public var title: String?
    public var message: String?

    public init(state: State, id: String? = nil, kind: Kind? = nil, progress: Int? = nil, app: String? = nil,
                title: String? = nil, message: String? = nil) {
        self.state = state; self.id = id; self.kind = kind; self.progress = progress; self.app = app
        self.title = title; self.message = message
    }

    /// Working and blocked records end when the program exits or the next shell prompt starts (spec § States).
    public var transient: Bool { state == .working || state == .blocked }

    /// What roofd's `info` carries for the app (and `roof session info`).
    public var json: [String: Any] {
        var j: [String: Any] = ["state": state.rawValue]
        if let id { j["id"] = id }
        if let kind { j["kind"] = kind.rawValue }
        if let progress { j["progress"] = progress }
        if let app { j["app"] = app }
        if let title { j["title"] = title }
        if let message { j["msg"] = message }
        return j
    }

    public init?(json j: [String: Any]) {
        guard let s = (j["state"] as? String).flatMap(State.init(rawValue:)) else { return nil }
        self.init(state: s, id: j["id"] as? String, kind: (j["kind"] as? String).flatMap(Kind.init(rawValue:)),
                  progress: j["progress"] as? Int, app: j["app"] as? String, title: j["title"] as? String,
                  message: j["msg"] as? String)
    }
}

/// One parsed OSC 7501 body.
public enum ProgramStatusReport: Sendable, Equatable {
    case query                                   // `OSC 7501 ; ? ST`: answer with `ProgramStatus.queryReply`
    case report(ProgramStatusRecord)
    case clear(id: String?)                      // `state=clear`: the record and everything beneath it (nil = all)
}

public enum ProgramStatus {
    /// The feature-detection answer (spec § Feature detection), sent to the program's input.
    public static let queryReply: [UInt8] =
        Array("\u{1B}]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\u{1B}\\".utf8)

    // Limits (spec § Limits): a report that breaks one is discarded whole.
    public static let maxSequence = 4096
    static let maxKey = 16
    static let maxMsgEncoded = 2732, maxMsgDecoded = 2048
    static let maxTitleEncoded = 256, maxTitleDecoded = 192
    static let maxApp = 32
    static let maxIdTotal = 128, maxIdSegment = 32, maxIdDepth = 8

    private static let valueChars = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.,+/=-")
    private static let appChars = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.+-")

    /// Parse the body after `7501;` (without the terminator). nil = ignore the whole report.
    public static func parse(_ body: String) -> ProgramStatusReport? {
        let b = body.trimmingCharacters(in: .whitespaces)
        if b == "?" { return .query }
        var pairs: [String: String] = [:]
        for raw in b.split(separator: ":", omittingEmptySubsequences: false) {
            guard let eq = raw.firstIndex(of: "=") else { continue }            // malformed pair: skipped
            let key = raw[..<eq].trimmingCharacters(in: .whitespaces)
            let value = raw[raw.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            guard key.count <= maxKey else { return nil }                       // a limit: discard whole
            guard key.allSatisfy({ $0 >= "a" && $0 <= "z" }), value.allSatisfy({ valueChars.contains($0) }) else { continue }
            pairs[key] = value                                                  // last value wins
        }
        guard let stateRaw = pairs["state"] else { return nil }
        var id: String?
        if let raw = pairs["id"] {
            guard validID(raw) else { return nil }                              // never fall back to the root record
            id = raw
        }
        if stateRaw == "clear" { return .clear(id: id) }
        guard let state = ProgramStatusRecord.State(rawValue: stateRaw) else { return nil }

        var app: String?
        if let a = pairs["app"] {
            guard a.count <= maxApp else { return nil }
            if !a.isEmpty, a.allSatisfy({ appChars.contains($0) }) { app = a }
        }
        var title: String?, message: String?
        if let t = pairs["title"] {
            guard t.utf8.count <= maxTitleEncoded, let d = decode(t), d.utf8.count <= maxTitleDecoded else { return nil }
            title = d
        }
        if let m = pairs["msg"] {
            guard m.utf8.count <= maxMsgEncoded, let d = decode(m), d.utf8.count <= maxMsgDecoded else { return nil }
            message = d
        }
        let kind = state == .blocked ? pairs["kind"].flatMap(ProgramStatusRecord.Kind.init(rawValue:)) : nil
        var progress: Int?
        if state == .working || state == .blocked, let p = pairs["progress"].flatMap(Int.init), (0...100).contains(p) {
            progress = p
        }
        return .report(ProgramStatusRecord(state: state, id: id, kind: kind, progress: progress, app: app,
                                           title: title, message: message))
    }

    static func validID(_ s: String) -> Bool {
        guard !s.isEmpty, s.utf8.count <= maxIdTotal else { return false }
        let segs = s.split(separator: "/", omittingEmptySubsequences: false)
        guard segs.count <= maxIdDepth else { return false }
        return segs.allSatisfy { seg in
            !seg.isEmpty && seg.count <= maxIdSegment && seg.allSatisfy { appChars.contains($0) }
        }
    }

    /// Standard base64 of UTF-8, padding optional; nil if it does not decode or holds a control character.
    static func decode(_ s: String) -> String? {
        var t = s
        while t.count % 4 != 0 { t += "=" }
        guard let data = Data(base64Encoded: t), let text = String(data: data, encoding: .utf8) else { return nil }
        let control = text.unicodeScalars.contains { v in
            v.value <= 0x1F || v.value == 0x7F || (0x80...0x9F).contains(v.value)
        }
        return control ? nil : text
    }
}

/// The records one terminal holds (spec § Records and ids): one per id, each replaced whole by its next report.
public struct ProgramStatusRecords: Sendable, Equatable {
    public static let capacity = 256
    private var records: [String: ProgramStatusRecord] = [:]    // "" = the root record
    private var touched: [String: Int] = [:]
    private var clock = 0

    public init() {}

    public var isEmpty: Bool { records.isEmpty }
    public var count: Int { records.count }
    public var root: ProgramStatusRecord? { records[""] }

    public mutating func apply(_ report: ProgramStatusReport) {
        switch report {
        case .query: return
        case .clear(let id):
            guard let id else { records.removeAll(); touched.removeAll(); return }
            for key in records.keys where key == id || key.hasPrefix(id + "/") {
                records[key] = nil; touched[key] = nil
            }
        case .report(let r):
            let key = r.id ?? ""
            if records[key] == nil, records.count >= Self.capacity,
               let oldest = touched.min(by: { $0.value < $1.value })?.key {
                records[oldest] = nil; touched[oldest] = nil
            }
            clock += 1
            records[key] = r
            touched[key] = clock
        }
    }

    /// The program exited, or a new shell prompt started (OSC 133 A): working and blocked records end.
    public mutating func dropTransient() {
        for (k, r) in records where r.transient { records[k] = nil; touched[k] = nil }
    }

    /// RIS (full reset) removes every record.
    public mutating func removeAll() { records.removeAll(); touched.removeAll() }

    /// The owner looked or typed: a finished record is no longer news.
    public mutating func dropFinished() {
        for (k, r) in records where r.state == .done || r.state == .error { records[k] = nil; touched[k] = nil }
    }

    /// One record for the session row: a blocked record anywhere wins (a worker waiting on the owner), then the root
    /// record, then any working record.
    public var effective: ProgramStatusRecord? {
        let all = records.sorted { ($0.value.id ?? "") < ($1.value.id ?? "") }.map(\.value)
        if let b = all.first(where: { $0.state == .blocked }) { return b }
        if let r = records[""] { return r }
        return all.first { $0.state == .working } ?? all.first
    }
}

/// Finds OSC 7501 bodies, shell-prompt starts (OSC 133 A) and full resets (RIS) in a PTY byte stream. Keeps its
/// state across reads, so a sequence split between two reads is still found. Bounded: a body past
/// `ProgramStatus.maxSequence` is dropped. Runs on every output byte, so it only looks for ESC and tracks a prefix.
public struct ProgramStatusScanner: Sendable {
    public enum Event: Sendable, Equatable {
        case status(String)     // the body after `7501;`
        case promptStart        // OSC 133 ; A
        case reset              // ESC c
    }

    private enum Mode: Sendable { case ground, esc, oscNumber, body, bodyEsc }
    private var mode: Mode = .ground
    private var number: [UInt8] = []
    private var body: [UInt8] = []
    private var overflow = false

    public init() {}

    public mutating func feed<C: Collection>(_ bytes: C) -> [Event] where C.Element == UInt8 {
        var events: [Event] = []
        for b in bytes {
            switch mode {
            case .ground:
                if b == 0x1B { mode = .esc }
            case .esc:
                if b == 0x5D { mode = .oscNumber; number.removeAll(keepingCapacity: true) }
                else if b == 0x63 { events.append(.reset); mode = .ground }
                else { mode = b == 0x1B ? .esc : .ground }
            case .oscNumber:
                if b >= 0x30 && b <= 0x39 && number.count < 6 {
                    number.append(b)
                } else if b == 0x3B, number == Self.n7501 || number == Self.n133 {
                    mode = .body; body.removeAll(keepingCapacity: true); overflow = false
                } else {
                    mode = b == 0x1B ? .esc : .ground   // another OSC: not ours, leave it to Ghostty
                }
            case .body, .bodyEsc:
                if b == 0x07 || (mode == .bodyEsc && b == 0x5C) {
                    if !overflow { finish(&events) }
                    mode = .ground
                } else if mode == .bodyEsc {
                    mode = b == 0x1B ? .esc : .ground   // ESC that was not ST: the sequence was cut off
                    if b == 0x5D { mode = .oscNumber; number.removeAll(keepingCapacity: true) }
                } else if b == 0x1B {
                    mode = .bodyEsc
                } else if b == 0x18 || b == 0x1A {
                    mode = .ground                     // CAN / SUB cancel the sequence
                } else if body.count < ProgramStatus.maxSequence {
                    body.append(b)
                } else {
                    overflow = true
                }
            }
        }
        return events
    }

    private static let n7501: [UInt8] = Array("7501".utf8)
    private static let n133: [UInt8] = Array("133".utf8)

    private mutating func finish(_ events: inout [Event]) {
        if number == Self.n7501 {
            events.append(.status(String(decoding: body, as: UTF8.self)))
        } else if number == Self.n133, body.first == 0x41 {    // 'A': a new prompt starts
            events.append(.promptStart)
        }
    }
}
