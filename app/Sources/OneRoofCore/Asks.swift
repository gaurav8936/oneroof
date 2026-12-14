import CryptoKit
import Foundation

/// ONR-16 / ONR-20 · typed cards. A program inside a session (the Hermes host, or `roof ask` from any agent) asks the
/// owner a question that is not on its screen: Allow once or Deny, never "always". roofd queues it per session, the
/// session shows Needs you, the Inbox (Mac, iPhone, iPad) shows the card, and the answer goes back through roofd,
/// never as keystrokes. A Shell card with a script is run by roofd itself after Allow, if the script is unchanged.
public enum CardKind: String, Codable, CaseIterable, Sendable {
    case files = "Files", shell = "Shell", send = "Send", spend = "Spend", account = "Account", unknown = "Unknown"

    public init(loose s: String?) {
        let t = (s ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        self = CardKind.allCases.first { $0.rawValue.lowercased() == t } ?? .unknown
    }

    /// The decision kind the Inbox already knows how to draw.
    public var decisionKind: DecisionKind {
        switch self {
        case .shell: return .runCommand
        case .files: return .editFile
        case .send, .spend, .account, .unknown: return .other
        }
    }

    public var risk: Risk {
        switch self {
        case .files, .send: return .plan
        case .shell, .spend, .account, .unknown: return .high
        }
    }
}

public struct AskRequest: Sendable, Equatable {
    public let seq: Int
    public let kind: CardKind
    public let title: String
    public let why: String
    public let detail: String
    public let source: String
    public let script: String?
    public let sha256: String?
    public let askedAt: Double

    public init(seq: Int, kind: CardKind, title: String, why: String, detail: String = "", source: String = "",
                script: String? = nil, sha256: String? = nil, askedAt: Double = Date().timeIntervalSince1970) {
        self.seq = seq; self.kind = kind; self.title = title; self.why = why; self.detail = detail; self.source = source
        self.script = script; self.sha256 = sha256; self.askedAt = askedAt
    }

    public init?(json j: [String: Any]) {
        guard let seq = j["seq"] as? Int, let title = j["title"] as? String, !title.isEmpty else { return nil }
        self.init(seq: seq, kind: CardKind(loose: j["kind"] as? String), title: title, why: j["why"] as? String ?? "",
                  detail: j["detail"] as? String ?? "", source: j["source"] as? String ?? "",
                  script: (j["script"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                  sha256: (j["sha256"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                  askedAt: j["asked"] as? Double ?? Date().timeIntervalSince1970)
    }

    public var json: [String: Any] {
        var j: [String: Any] = ["seq": seq, "kind": kind.rawValue, "title": title, "why": why, "detail": detail,
                                "source": source, "asked": askedAt]
        if let script { j["script"] = script }
        if let sha256 { j["sha256"] = sha256 }
        return j
    }

    /// The Inbox pattern: one decision per card, never matched by an "always allow" rule.
    public var pattern: String { "\(AskPolicy.patternPrefix)\(seq):\(kind.rawValue):\(title)" }
}

public enum AskPolicy {
    public static let patternPrefix = "card:"
    public static let maxTitle = 300, maxWhy = 2_000, maxDetail = 20_000, maxScriptBytes = 65_536, maxQueue = 20
    /// Owner 13 Dec: a switch, off by default for coding sessions. On = the session was started with this set to "1".
    public static let shellCardsEnv = "ONEROOF_SHELL_CARDS"

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Plain-text secrets that must never ride in a card or a script the owner approves on a phone.
    public static func looksLikeSecret(_ text: String) -> Bool {
        let needles = ["sk-ant-", "sk-or-", "sk-proj-", "ghp_", "github_pat_", "xox" + "b-", "xox" + "p-", "AKIA", "-----BEGIN"]
        return needles.contains { text.contains($0) }
    }

    /// A Shell card's script: an absolute path to a small regular file inside the workspace (rule zero), with no
    /// secret written into it. Returns the reason it is refused, or nil.
    public static func scriptProblem(path: String, home: String = NSHomeDirectory()) -> String? {
        guard path.hasPrefix("/") else { return "the script path must be absolute" }
        let p = (path as NSString).standardizingPath
        let roots = [home + "/Projects/", NSTemporaryDirectory(), "/private/tmp/", "/tmp/"]
        guard roots.contains(where: { p.hasPrefix(($0 as NSString).standardizingPath + "/") || p.hasPrefix($0) }) else {
            return "the script must be inside ~/Projects (or a temporary folder)"
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue else { return "no such script: \(p)" }
        guard let d = FileManager.default.contents(atPath: p) else { return "cannot read \(p)" }
        if d.count > maxScriptBytes { return "the script is over 64 KB" }
        if looksLikeSecret(String(decoding: d, as: UTF8.self)) { return "the script has a secret written in it; read it from a file instead" }
        return nil
    }

    /// Validates an `ask` request as roofd receives it. Returns a normalised AskRequest (seq filled in by roofd) or the
    /// reason it is refused.
    public static func validate(_ j: [String: Any], seq: Int, shellCardsOn: Bool, home: String = NSHomeDirectory()) -> Result<AskRequest, AskRefusal> {
        let title = (j["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .failure(.init("a card needs a title")) }
        let kind = CardKind(loose: j["kind"] as? String)
        var detail = String((j["detail"] as? String ?? "").prefix(maxDetail))
        let why = String((j["why"] as? String ?? "").prefix(maxWhy))
        var script: String?, sum: String?
        if let s = j["script"] as? String, !s.isEmpty {
            guard kind == .shell else { return .failure(.init("only a Shell card can carry a script")) }
            guard shellCardsOn else {
                return .failure(.init("Shell cards are off for this session (One Roof › Settings › Shell cards). Ask the owner to run it instead."))
            }
            if let e = scriptProblem(path: s, home: home) { return .failure(.init(e)) }
            let p = (s as NSString).standardizingPath
            let data = FileManager.default.contents(atPath: p) ?? Data()
            let now = sha256(data)
            if let claimed = j["sha256"] as? String, !claimed.isEmpty, claimed != now {
                return .failure(.init("the script changed after it was hashed"))
            }
            script = p; sum = now
            if detail.isEmpty { detail = String(String(decoding: data, as: UTF8.self).prefix(maxDetail)) }
        }
        if looksLikeSecret(title) || looksLikeSecret(why) || looksLikeSecret(detail) {
            return .failure(.init("the card has a secret written in it"))
        }
        return .success(AskRequest(seq: seq, kind: kind, title: String(title.prefix(maxTitle)), why: why, detail: detail,
                                   source: String((j["source"] as? String ?? "").prefix(40)), script: script, sha256: sum))
    }
}

public struct AskRefusal: Error, Equatable, Sendable {
    public let reason: String
    public init(_ r: String) { reason = r }
}

extension Decision {
    /// ONR-16 / ONR-20: a typed card from roofd's ask queue.
    public var isCard: Bool { pattern.hasPrefix(AskPolicy.patternPrefix) }
    /// The card's roofd sequence number.
    public var cardSeq: Int? {
        guard isCard else { return nil }
        return Int(pattern.dropFirst(AskPolicy.patternPrefix.count).split(separator: ":").first ?? "")
    }

    public static func card(_ a: AskRequest, sessionId: String, agent: AgentKind, repo: String, now: Date) -> Decision {
        let who = a.source.isEmpty ? "The agent" : a.source
        let touches: String
        switch a.kind {
        case .shell: touches = a.script.map { "Runs \(($0 as NSString).lastPathComponent) as you, once, in this session's folder. The output goes back to the agent." }
                ?? "A command on your Mac."
        case .files: touches = "Files on your Mac."
        case .send: touches = "Sends something to someone outside One Roof."
        case .spend: touches = "Spends money."
        case .account: touches = "Changes an account."
        case .unknown: touches = "An action One Roof can't classify, so it asks."
        }
        return Decision(sessionId: sessionId, agent: agent, kind: a.kind.decisionKind,
                        command: a.kind == .shell ? (a.script ?? a.detail.split(separator: "\n").first.map(String.init)) : nil,
                        why: a.why.isEmpty ? "\(who) didn't say why." : a.why, whySource: .heuristic, whyMissing: a.why.isEmpty,
                        touches: touches, risk: a.kind.risk, ifNo: "\(who) is told no and carries on without it.",
                        pattern: a.pattern, repo: Workspace.repoLabel(for: repo), askedAt: Date(timeIntervalSince1970: a.askedAt),
                        screen: a.detail.isEmpty ? nil : Array(a.detail.split(separator: "\n", omittingEmptySubsequences: false).prefix(40).map(String.init)))
    }
}
