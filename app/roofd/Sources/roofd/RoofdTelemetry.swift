import Foundation
import OneRoofCore

/// LAB-2994 · roofd's spans: each session from start to exit, and each loop run. Written to the same local store as
/// the app's (`<One Roof data>/telemetry`, file writer "roofd"); a test daemon (ROOFD_DIR set) writes under its own
/// folder instead, so test runs never mix into the owner's traces.
enum RoofdTelemetry {
    static let tracer: Tracer = {
        let custom = ProcessInfo.processInfo.environment["ROOFD_DIR"].map { !$0.isEmpty } ?? false
        let dir = ProcessInfo.processInfo.environment["ONEROOF_TELEMETRY_DIR"] ?? (custom ? Paths.dir + "/telemetry" : SpanStore.defaultDir)
        return Tracer(store: SpanStore(dir: dir, writer: "roofd"), source: .roofd)
    }()

    /// A session's holder saw its program end. Recorded and written at once (the holder exits soon after).
    static func sessionEnded(id: String, label: String, agent: String?, cwd: String, started: Date, ended: Date,
                             code: Int32?, signal: Int32?, reason: String = "exited") {
        var a: [String: SpanValue] = [SpanKeys.session: .string(id), "oneroof.session.label": .string(label), SpanKeys.cwd: .string(cwd),
                                      "oneroof.exit.reason": .string(reason)]
        if let agent { a[SpanKeys.agent] = .string(agent) }
        if let code { a["process.exit.code"] = .int(Int(code)) }
        if let signal { a["oneroof.exit.signal"] = .int(Int(signal)) }
        let err: String? = reason == "memory" ? "stopped by the memory guard" : signal.map { "signal \($0)" }
        tracer.event("session \(label.isEmpty ? id : label)", start: started, end: ended, error: err, attributes: a)
        tracer.flush()
    }

    static func loopRun(loop: String, runId: String?, started: Date, ended: Date, result: String, reason: String?) {
        var a: [String: SpanValue] = ["oneroof.loop": .string(loop), "oneroof.loop.result": .string(result)]
        if let runId { a["oneroof.loop.run"] = .string(runId) }
        tracer.event("loop.run \(loop)", start: started, end: ended, error: result == "failed" ? (reason ?? "failed") : nil, attributes: a)
        tracer.flush()
    }
}
