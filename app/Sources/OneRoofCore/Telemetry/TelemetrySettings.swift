import Foundation

/// LAB-2965 · the owner's observability settings (Trace › Settings), in `telemetry/settings.json` in One Roof's data
/// folder. The Langfuse secret key is never in this file: the app keeps it in the Keychain.
public struct TelemetrySettings: Codable, Equatable, Sendable {
    /// ONR-101: spans and metrics are kept forever unless the owner turns a limit on (an explicit opt-in).
    public var keepForever = true
    /// Days of spans kept when `keepForever` is off (LAB-2998), and the window Langfuse export sends.
    public var retentionDays = 14
    /// The old default (LAB-2998). A stored 14 from before ONR-101 cannot be told apart from "never touched", so it
    /// moves to forever; any other stored number was picked with the stepper and stays as an opt-in limit.
    public static let legacyDefaultDays = 14
    /// Days to prune to: nil = keep everything.
    public var pruneDays: Int? { keepForever ? nil : retentionDays }
    /// Share of ordinary app spans kept (1 = all). Errors, agent and tool spans are always kept.
    public var sampleRate = 1.0
    public var redaction = RedactionRules()
    public var alerts = AlertThresholds()
    public var export = ExportSettings()
    /// Days of agent transcripts turned into traces.
    public var transcriptDays = 7
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TelemetrySettings()
        let stored = try? c.decode(Int.self, forKey: .retentionDays)
        retentionDays = stored ?? d.retentionDays
        if let k = try? c.decode(Bool.self, forKey: .keepForever) {
            keepForever = k
        } else {
            // Saved before ONR-101: only a number the owner changed on purpose is kept as a limit.
            keepForever = stored == nil || stored == Self.legacyDefaultDays
        }
        sampleRate = (try? c.decode(Double.self, forKey: .sampleRate)) ?? d.sampleRate
        redaction = (try? c.decode(RedactionRules.self, forKey: .redaction)) ?? d.redaction
        alerts = (try? c.decode(AlertThresholds.self, forKey: .alerts)) ?? d.alerts
        export = (try? c.decode(ExportSettings.self, forKey: .export)) ?? d.export
        transcriptDays = (try? c.decode(Int.self, forKey: .transcriptDays)) ?? d.transcriptDays
    }

    public static func load(dir: String) -> TelemetrySettings {
        guard let d = FileManager.default.contents(atPath: dir + "/settings.json") else { return TelemetrySettings() }
        return (try? JSONDecoder().decode(TelemetrySettings.self, from: d)) ?? TelemetrySettings()
    }

    public func save(dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(self) { try? d.write(to: URL(fileURLWithPath: dir + "/settings.json"), options: .atomic) }
    }
}

/// LAB-2997 · when One Roof posts an alert (the app's notification path). 0 = off.
public struct AlertThresholds: Codable, Equatable, Sendable {
    public var dailyCostUSD = 50.0
    public var errorsPerHour = 20
    public var slowToolSeconds = 120.0
    public var quotaPercent = 90.0
    public var enabled = true
    public init() {}
}

/// LAB-2993 · optional export to a self-hosted Langfuse over OTLP/HTTP. Off by default.
public struct ExportSettings: Codable, Equatable, Sendable {
    public var enabled = false
    /// e.g. http://localhost:3000 — spans go to `<base>/api/public/otel/v1/traces`.
    public var baseURL = ""
    public var publicKey = ""
    /// Also send payloads (redacted). Off: only names, times, tokens and cost leave the Mac.
    public var sendPayloads = false
    public init() {}

    public var tracesURL: URL? {
        var b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        guard !b.isEmpty, let u = URL(string: b + "/api/public/otel/v1/traces"), let s = u.scheme, ["http", "https"].contains(s) else { return nil }
        return u
    }
}
