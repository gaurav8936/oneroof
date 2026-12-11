import Foundation
import OneRoofCore

/// LAB-2965 self-test variables for the Trace place:
///   ONEROOF_SELFTEST_TRACETAB=history|traces|cost|settings   the tab Trace opens on
///   ONEROOF_SELFTEST_TRACEFILTER=all|agents|app|tools|errors  the Traces list filter
///   ONEROOF_SELFTEST_TRACEPICK=app|agent|tool|redacted       select the first trace (and span) of that kind
///   ONEROOF_SELFTEST_TOOLSPAN=1    run one real command through the shared tool-call API (system "self-test"); its
///                                  arguments carry a fictitious token and email, so the redaction shows
///   ONEROOF_SELFTEST_EXPORT=<base> export to that address (a local stub) with ONEROOF_TRACE_EXPORT_PUBLIC and
///                                  ONEROOF_TRACE_EXPORT_SECRET once the traces are read
enum SelfTestTrace {
    static var env: [String: String] { ProcessInfo.processInfo.environment }
    static var tab: String? { env["ONEROOF_SELFTEST_TRACETAB"] }
    static var filter: TraceFilter? { env["ONEROOF_SELFTEST_TRACEFILTER"].flatMap(TraceFilter.init(rawValue:)) }
    static var pick: String? { env["ONEROOF_SELFTEST_TRACEPICK"] }

    static func apply(_ tel: AppTelemetry) {
        guard SelfTest.isActive else { return }
        if env["ONEROOF_SELFTEST_TOOLSPAN"] == "1" { runToolSpan() }
        if let base = env["ONEROOF_SELFTEST_EXPORT"] {
            var s = tel.settings
            s.export.enabled = true; s.export.baseURL = base; s.export.publicKey = env["ONEROOF_TRACE_EXPORT_PUBLIC"] ?? ""
            tel.update(s)
        }
        if tab != nil || env["ONEROOF_SELFTEST_EXPORT"] != nil {
            Tracer.shared.flush()
            tel.refresh()
            if env["ONEROOF_SELFTEST_EXPORT"] != nil { waitThenExport(tel, tries: 0) }
        }
    }

    private static func waitThenExport(_ tel: AppTelemetry, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            if tel.loading && tries < 40 { waitThenExport(tel, tries: tries + 1) } else { tel.export() }
        }
    }

    /// A real command (echo) recorded through `Tracer.shared.toolCall`, under a parent span, as another lane would.
    static func runToolSpan() {
        let parent = Tracer.shared.begin("self-test.tool-check", source: .studio, attributes: ["oneroof.selftest": true])
        let args = ["Authorization: Bearer EXAMPLEfictitiousTOKEN0123456789", "notify", "someone@example.com"]   // ae:allow-secret (fictitious)
        let t0 = Date()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/echo")
        p.arguments = args
        let out = Pipe(); p.standardOutput = out
        var result = "", failure: String?
        do { try p.run(); p.waitUntilExit(); result = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
        catch { failure = error.localizedDescription }
        Tracer.shared.toolCall(TracedToolCall(system: "self-test", tool: "echo", arguments: (["/bin/echo"] + args).joined(separator: " "),
                                              result: result, start: t0, error: failure, parent: parent.context, source: .studio))
        parent.end()
    }
}
