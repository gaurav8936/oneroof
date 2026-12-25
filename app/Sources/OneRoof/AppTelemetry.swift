import AppKit
import Foundation
import Security
import OneRoofCore

/// LAB-2965 · observability in the running app: records the app's own spans and metrics (launch, place opens, seat
/// quota, running sessions), reads the agents' transcripts into traces (in the background, on demand and every 10
/// minutes while a page that shows them is open), checks the alert lines once a minute, prunes old spans, and exports
/// to Langfuse when the owner turned that on. Everything stays on this Mac otherwise.
final class AppTelemetry: ObservableObject, @unchecked Sendable {
    static let shared = AppTelemetry()

    /// The app's own spans and roofd's (the local store), newest last.
    @Published private(set) var local: [TraceSpan] = []
    /// Spans from agent transcripts.
    @Published private(set) var agents: [TraceSpan] = []
    @Published private(set) var loading = false
    @Published private(set) var refreshed: Date?
    @Published private(set) var exportStatus: String?
    @Published private(set) var exporting = false
    @Published private(set) var settings: TelemetrySettings
    /// Seat → quota readings (for burn per hour), refreshed with the spans.
    @Published private(set) var seatPoints: [String: [MetricPoint]] = [:]

    var all: [TraceSpan] { local + agents }

    private weak var model: AppModel?
    private var timer: Timer?
    private var started = false
    private var watchers = 0
    private var lastAgentRead = Date.distantPast
    private let collector = AgentTraceCollector()
    private let exporter = OTLPExporter()
    private var fired: Set<String> = Set(Prefs.defaults.stringArray(forKey: "trace.alerts.fired") ?? [])

    private init() { settings = Tracer.shared.currentSettings }

    var tracer: Tracer { Tracer.shared }
    var days: Int { Int(ProcessInfo.processInfo.environment["ONEROOF_TRACE_DAYS"] ?? "") ?? settings.transcriptDays }

    func start(model: AppModel) {
        guard !started else { return }
        started = true
        self.model = model
        let now = Date()
        var attrs: [String: SpanValue] = ["oneroof.version": .string(AppVersion.current?.number ?? "dev"), "oneroof.selftest": .bool(SelfTest.isActive)]
        attrs["oneroof.windows"] = .int(model.windows.count)
        tracer.event("app.launch", start: Self.processStart() ?? now, end: now, attributes: attrs)
        // ONR-101: nothing is pruned unless the owner turned a limit on in Trace › Settings.
        if let days = settings.pruneDays { DispatchQueue.global(qos: .utility).async { Tracer.shared.store.prune(days: days) } }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in AppTelemetry.shared.minute() }
        timer?.tolerance = 10
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.minute() }
        SelfTestTrace.apply(self)
    }

    /// When this process started (sysctl), so `app.launch` covers the time before the delegate ran.
    nonisolated static func processStart() -> Date? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let tv = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000)
    }

    func quit() {
        tracer.event("app.quit", start: Date())
        tracer.flush()
    }

    // MARK: Instrumentation points

    /// A place opened: the time from the click to the next turn of the main loop (the page has been built by then).
    func placeOpened(_ p: Place, window: String) {
        let t0 = Date()
        DispatchQueue.main.async {
            Tracer.shared.event("place.open \(p.rawValue)", start: t0, end: Date(),
                                attributes: [SpanKeys.place: .string(p.rawValue), "oneroof.window": .string(window)])
        }
    }

    /// A session was asked to launch (roofd records the session itself, start to exit).
    func sessionLaunched(_ item: BoardItem) {
        tracer.event("session.launch \(item.session.name)", start: Date(),
                     attributes: [SpanKeys.session: .string(item.id), SpanKeys.agent: .string(item.session.agent.rawValue), SpanKeys.cwd: .string(item.session.repoPath)])
    }

    // MARK: Pages that show traces

    /// A page that shows traces appeared: refresh now, and keep agent traces fresh while it is open.
    func watch(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        if on { refresh(agents: Date().timeIntervalSince(lastAgentRead) > 600 || agents.isEmpty) }
    }

    /// Read the local store, and the transcripts when `agents`, off the main thread.
    func refresh(agents readAgents: Bool = true) {
        guard !loading else { return }
        loading = true
        let s = settings, days = self.days, collector = self.collector
        DispatchQueue.global(qos: .utility).async {
            let since = Date().addingTimeInterval(-Double(max(days, 1)) * 86_400)
            let local = Tracer.shared.store.spans(since: since)
            let points = Dictionary(grouping: Tracer.shared.store.metrics(since: Date().addingTimeInterval(-6 * 3600), name: "seat.quota_percent"),
                                    by: { $0.attributes["seat"] ?? "?" })
            let agents: [TraceSpan]? = readAgents
                ? collector.collect(days: days, redactor: Redactor(s.redaction), prices: ModelPrices.load(dir: Tracer.shared.store.dir)) : nil
            DispatchQueue.main.async {
                self.local = local
                if let agents { self.agents = agents; self.lastAgentRead = Date() }
                self.seatPoints = points
                self.loading = false
                self.refreshed = Date()
            }
        }
    }

    // MARK: Every minute

    private func minute() {
        guard let model else { return }
        let (usage, marks) = MainActor.assumeIsolated { (V2Seats.usage(model), V2Seats.marks(model)) }
        var seats: [String: Double] = [:]
        for m in marks { if let p = usage[m]?.worst { seats[m.mono] = p; tracer.metric("seat.quota_percent", p, attributes: ["seat": m.mono]) } }
        tracer.metric("sessions.running", Double(model.lastSnapshotSessions.count))
        if watchers > 0 { refresh(agents: Date().timeIntervalSince(lastAgentRead) > 600) }
        checkAlerts(seats: seats)
        if settings.export.enabled { export(quiet: true) }
    }

    private func checkAlerts(seats: [String: Double]) {
        // Agent spans only count when they have been read (no transcript read just for alerts).
        let spans = tracer.store.spans(since: Date().addingTimeInterval(-86_400)) + agents.filter { $0.end > Date().addingTimeInterval(-86_400) }
        for a in TraceAlerts.check(spans, seats: seats, t: settings.alerts) where !fired.contains(a.id) {
            fired.insert(a.id)
            Notifier.shared.postAlert(id: a.id, title: a.title, body: a.body)
            tracer.event("alert \(a.title)", start: Date(), attributes: ["oneroof.alert": .string(a.id), SpanKeys.output: .string(a.body)])
        }
        if fired.count > 500 { fired = Set(fired.suffix(200)) }
        Prefs.defaults.set(Array(fired), forKey: "trace.alerts.fired")
    }

    // MARK: Settings, clear all, export

    func update(_ s: TelemetrySettings) {
        let addressChanged = s.export.baseURL != settings.export.baseURL || s.export.publicKey != settings.export.publicKey
        settings = s
        tracer.update(s)
        if addressChanged { exporter.reset() }
    }

    func clearAll() {
        tracer.store.clearAll()
        exporter.reset()
        local = []; agents = []; seatPoints = [:]
        lastAgentRead = .distantPast
        tracer.event("telemetry.cleared", start: Date())
    }

    func export(quiet: Bool = false) {
        guard !exporting else { return }
        let s = settings.export, secret = Self.secretKey(publicKey: s.publicKey) ?? ""
        if let p = OTLPTrace.problem(s, hasSecret: !secret.isEmpty) { if !quiet { exportStatus = p }; return }
        exporting = true
        let spans = tracer.store.spans(since: Date().addingTimeInterval(-Double(settings.retentionDays) * 86_400)) + agents
        let version = AppVersion.current?.short ?? "dev"
        exporter.export(spans, settings: s, secretKey: secret, version: version) { r in
            DispatchQueue.main.async {
                self.exporting = false
                let when = Date().formatted(date: .omitted, time: .shortened)
                self.exportStatus = r.ok ? "Sent \(r.sent) span\(r.sent == 1 ? "" : "s") at \(when) · HTTP \(r.status ?? 200)"
                    : "Export failed at \(when): \(r.error ?? "unknown")\(r.sent > 0 ? " (\(r.sent) sent before)" : "")"
                Tracer.shared.event("telemetry.export", start: Date(), error: r.ok ? nil : r.error,
                                    attributes: ["oneroof.export.sent": .int(r.sent), "http.response.status_code": .int(r.status ?? 0)])
            }
        }
    }

    // MARK: The secret key (Keychain; never in a file)

    static let keychainService = "io.github.gaurav8936.oneroof.trace-export"
    private static var memorySecret: String?

    nonisolated static var noKeychain: Bool { ProcessInfo.processInfo.environment[HFKeychainPolicy.envKey] == "1" }

    static func secretKey(publicKey: String) -> String? {
        if let s = ProcessInfo.processInfo.environment["ONEROOF_TRACE_EXPORT_SECRET"], !s.isEmpty { return s }   // test runs only
        if noKeychain { return memorySecret }
        var q = query(publicKey)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    static func saveSecret(_ secret: String, publicKey: String) -> Bool {
        if noKeychain { memorySecret = secret; return true }
        SecItemDelete(query(publicKey) as CFDictionary)
        guard !secret.isEmpty else { return true }
        var q = query(publicKey)
        q[kSecValueData as String] = Data(secret.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService, kSecAttrAccount as String: account]
    }
}
