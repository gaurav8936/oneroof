import Foundation

/// LAB-2998 · what is taken out of a payload before it is stored (and so before it can ever be exported): API keys,
/// tokens, passwords in URLs, private keys, emails, and the owner's own patterns. Each match becomes `[redacted:<rule>]`,
/// so a reader sees that something was there and what kind. Payloads are also cut to `maxPayload` characters.
public struct RedactionRules: Codable, Equatable, Sendable {
    public var keys = true          // API keys and tokens (OpenAI, GitHub, Slack and AWS keys, JWTs, Bearer …, key=…)
    public var emails = true
    public var urlPasswords = true  // https://user:pass@host
    public var privateKeys = true   // -----BEGIN … PRIVATE KEY-----
    /// The owner's own regular expressions (Trace › Settings), each replaced with `[redacted:custom]`.
    public var custom: [String] = []
    public var maxPayload = 2_000
    public init() {}
}

public struct Redactor: Sendable {
    public let rules: RedactionRules
    private let compiled: [(String, NSRegularExpression)]

    public init(_ rules: RedactionRules = RedactionRules()) {
        self.rules = rules
        var list: [(String, String)] = []
        if rules.privateKeys { list.append(("private-key", #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)"#)) }
        if rules.keys {
            list += [
                ("key", #"\bsk-(?:ant-|proj-|or-)?[A-Za-z0-9_\-]{16,}"#),             // Anthropic, OpenAI, OpenRouter
                ("key", #"\b(?:pk|sk)-lf-[A-Za-z0-9\-]{8,}"#),                         // Langfuse
                ("key", #"\bgh[pousr]_[A-Za-z0-9]{20,}"#),                             // GitHub
                ("key", #"\bgithub_pat_[A-Za-z0-9_]{20,}"#),
                ("key", #"\bxox[abposr]-[A-Za-z0-9\-]{10,}"#),                         // Slack
                ("key", #"\bAKIA[0-9A-Z]{16}\b"#),                                     // AWS access key id
                ("key", #"\bAIza[0-9A-Za-z_\-]{30,}"#),                                // Google
                ("key", #"\bhf_[A-Za-z0-9]{20,}"#),                                    // Hugging Face
                ("key", #"\blin_(?:api|oauth)_[A-Za-z0-9]{20,}"#),                     // Linear
                ("token", #"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#),   // JWT
                ("token", #"(?i)\bbearer\s+[A-Za-z0-9._\-+/=]{16,}"#),
                ("secret", #"(?i)\b(?:api[_-]?key|secret|token|password|passwd|auth)\b(["']?\s*[:=]\s*["']?)[^\s"',;]{6,}"#),
            ]
        }
        if rules.urlPasswords { list.append(("url-password", #"(?<=://)[^/\s:@]+:[^/\s@]+(?=@)"#)) }
        if rules.emails { list.append(("email", #"\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b"#)) }
        for c in rules.custom where !c.trimmingCharacters(in: .whitespaces).isEmpty { list.append(("custom", c)) }
        compiled = list.compactMap { name, p in (try? NSRegularExpression(pattern: p)).map { (name, $0) } }
    }

    /// The redacted text and how many things were taken out.
    public func redact(_ text: String) -> (text: String, count: Int) {
        var s = text, n = 0
        for (name, re) in compiled {
            let ns = s as NSString
            let matches = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            n += matches.count
            let out = NSMutableString(string: s)
            for m in matches.reversed() {
                // `key = value` rules keep the name and the separator, and hide only the value.
                if name == "secret", m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound {
                    let keep = ns.substring(with: NSRange(location: m.range.location, length: m.range(at: 1).location + m.range(at: 1).length - m.range.location))
                    out.replaceCharacters(in: m.range, with: keep + "[redacted:secret]")
                } else {
                    out.replaceCharacters(in: m.range, with: "[redacted:\(name)]")
                }
            }
            s = out as String
        }
        if s.count > rules.maxPayload { s = String(s.prefix(rules.maxPayload)) + "… [cut at \(rules.maxPayload) characters]" }
        return (s, n)
    }

    /// Redact the payload attributes of a span in place, and count what was taken out.
    public func apply(_ span: inout TraceSpan) {
        var total = span.attributes[SpanKeys.redactions]?.int ?? 0
        for key in [SpanKeys.input, SpanKeys.output] {
            guard case .string(let v)? = span.attributes[key] else { continue }
            let r = redact(v)
            span.attributes[key] = .string(r.text)
            total += r.count
        }
        if let m = span.status.message { let r = redact(m); span.status.message = r.text; total += r.count }
        if total > 0 { span.attributes[SpanKeys.redactions] = .int(total) }
    }

    /// A rule that does not compile (shown next to the field in Trace › Settings).
    public static func invalid(_ patterns: [String]) -> [String] {
        patterns.filter { !$0.isEmpty && (try? NSRegularExpression(pattern: $0)) == nil }
    }
}
