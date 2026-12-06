import Foundation

// LAB-ONEROOF-STUDIO · One Roof as the studio. A *system* (Acme Lab is the first) is an agent system built on the
// blueprint: it has a runtime with Intake, Factory, Agents, Evals and Ship endpoints. One Roof connects to it, drives
// it from its places, and shows which of the blueprint's 85 capabilities it has, from evidence: an endpoint that
// answers, a field in a real response, or a feature of One Roof itself. Nothing is marked live without that evidence.
// Strategy: labs/oneroof/docs/strategy/20261203_01_one-roof-studio-build-plan.md

/// Any JSON value, read without a schema (systems differ; a missing field is nil, never a crash).
public indirect enum JSONValue: Equatable, Sendable, Codable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    /// Trials T3g (LAB-2716): read through the Foundation types JSONSerialization makes (NSString, NSNumber, NSArray,
    /// NSDictionary) instead of bridging each array and dictionary to Swift first: about a third faster on a stored
    /// run's evidence (Acme's 32: 66 → 45 ms), the same values. Swift values bridge to the same types, as before.
    public init(any: Any?) {
        guard let any else { self = .null; return }
        if let s = any as? NSString {
            self = .string(s as String)
        } else if let n = any as? NSNumber {
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        } else if let a = any as? NSArray {
            var out: [JSONValue] = []
            out.reserveCapacity(a.count)
            for x in a { out.append(JSONValue(any: x)) }
            self = .array(out)
        } else if let d = any as? NSDictionary {
            var out: [String: JSONValue] = Dictionary(minimumCapacity: d.count)
            var typed = true
            d.enumerateKeysAndObjects { k, v, stop in
                guard let key = k as? NSString else { typed = false; stop.pointee = true; return }
                out[key as String] = JSONValue(any: v)
            }
            self = typed ? .object(out) : .null
        } else {
            self = .null   // NSNull, and anything that is not JSON
        }
    }

    public init(data: Data) throws { self = JSONValue(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }

    public subscript(_ key: String) -> JSONValue? { if case .object(let o) = self { return o[key] }; return nil }
    public subscript(_ i: Int) -> JSONValue? { if case .array(let a) = self, a.indices.contains(i) { return a[i] }; return nil }

    /// "input_safety.checks" → the value at that path; nil when any step is missing.
    public func at(_ path: String) -> JSONValue? {
        path.split(separator: ".").reduce(Optional(self)) { v, k in v?[String(k)] }
    }

    public var string: String? {
        switch self { case .string(let s): return s; case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n); case .bool(let b): return b ? "true" : "false"; default: return nil }
    }
    public var double: Double? { if case .number(let n) = self { return n }; if case .string(let s) = self { return Double(s) }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var array: [JSONValue] { if case .array(let a) = self { return a }; return [] }
    public var object: [String: JSONValue] { if case .object(let o) = self { return o }; return [:] }
    public var isNull: Bool { self == .null }

    /// Compact JSON text (keys sorted), for evidence search and display.
    public var text: String {
        (try? JSONSerialization.data(withJSONObject: any, options: [.sortedKeys, .fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public var pretty: String {
        (try? JSONSerialization.data(withJSONObject: any, options: [.sortedKeys, .prettyPrinted, .fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// A system One Roof can connect to: its runtime's address and, for a hosted one, the access token it sends.
public struct StudioSystem: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var baseURL: String
    /// Sent as `Authorization: Bearer …` when set (a hosted runtime behind sign-in).
    public var token: String?
    /// Where it runs, in words: "this Mac", "hosted (staging)", "customer VM".
    public var placement: String
    /// LAB-2497 · a target is the emulator (One Roof's own, always present) or a connected system.
    public enum Kind: String, Codable, Sendable { case emulator, connected }
    public var kind: Kind

    public init(id: String, name: String, baseURL: String, token: String? = nil, placement: String, kind: Kind = .connected) {
        self.id = id; self.name = name; self.baseURL = baseURL; self.token = token; self.placement = placement; self.kind = kind
    }

    enum CodingKeys: String, CodingKey { case id, name, baseURL, token, placement, kind }

    /// Systems saved before 2.0.16 have no kind: they are connected systems.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        baseURL = try c.decode(String.self, forKey: .baseURL)
        token = try c.decodeIfPresent(String.self, forKey: .token)
        placement = try c.decodeIfPresent(String.self, forKey: .placement) ?? "this Mac"
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .connected
    }

    /// The emulator serving the open project on this Mac's loopback port.
    public static func emulator(port: Int, project: String = "Acme 2015") -> StudioSystem {
        StudioSystem(id: "emulator", name: "Emulator · \(project)", baseURL: "http://127.0.0.1:\(port)", placement: "this Mac (emulator)", kind: .emulator)
    }

    public var isEmulator: Bool { kind == .emulator }

    /// The first system: Acme Lab's engine on this Mac (`docker compose up` in the lab's repo serves it on 8113).
    public static let acmeLocal = StudioSystem(id: "acme-local", name: "Acme Lab", baseURL: "http://localhost:8113", placement: "this Mac")
}

/// Systems are kept in One Roof's data folder; the built-in Acme Lab is always there.
public enum StudioSystems {
    public static var file: String { Workspace.appSupport + "/studio-systems.json" }

    public static func load(from path: String = file) -> [StudioSystem] {
        let own = (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONDecoder().decode([StudioSystem].self, from: $0) } ?? []
        return own.contains { $0.id == StudioSystem.acmeLocal.id } ? own : [StudioSystem.acmeLocal] + own
    }

    public static func save(_ systems: [StudioSystem], to path: String = file) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(systems) { try? d.write(to: URL(fileURLWithPath: path), options: .atomic) }
    }
}

/// One call to a system, as measured: kept for the performance record of the studio.
public struct StudioCall: Codable, Equatable, Sendable {
    public var method: String
    public var path: String
    public var status: Int
    public var ms: Double
    public var bytes: Int
    public var at: Date
}

public struct StudioError: Error, LocalizedError, Equatable, Sendable {
    public var status: Int
    public var message: String
    public init(status: Int, message: String) { self.status = status; self.message = message }
    public var errorDescription: String? { status == 0 ? message : "\(status): \(message)" }
}

/// The client. Synchronous (call it off the main thread); every call is timed into `calls`.
public final class SystemClient: @unchecked Sendable {
    public let system: StudioSystem
    public let timeout: TimeInterval
    private let lock = NSLock()
    private var _calls: [StudioCall] = []
    /// For tests: answers instead of the network.
    public var transport: ((URLRequest) -> (Int, Data))?

    public init(_ system: StudioSystem, timeout: TimeInterval = 20) { self.system = system; self.timeout = timeout }

    public var calls: [StudioCall] { lock.lock(); defer { lock.unlock() }; return _calls }

    public func get(_ path: String) throws -> JSONValue { try send("GET", path, body: nil) }
    public func post(_ path: String, _ body: JSONValue = .object([:])) throws -> JSONValue { try send("POST", path, body: body) }
    public func put(_ path: String, _ body: JSONValue) throws -> JSONValue { try send("PUT", path, body: body) }

    /// Raw bytes (a bundle download).
    public func data(_ path: String) throws -> Data {
        let (status, data) = try perform(request("GET", path, body: nil), method: "GET", path: path)
        guard (200..<300).contains(status) else { throw StudioError(status: status, message: String(decoding: data.prefix(300), as: UTF8.self)) }
        return data
    }

    func request(_ method: String, _ path: String, body: JSONValue?) -> URLRequest {
        var base = system.baseURL; while base.hasSuffix("/") { base.removeLast() }
        var r = URLRequest(url: URL(string: base + (path.hasPrefix("/") ? path : "/" + path))!, timeoutInterval: timeout)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let t = system.token, !t.isEmpty { r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        if let body { r.httpBody = try? JSONSerialization.data(withJSONObject: body.any); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return r
    }

    func send(_ method: String, _ path: String, body: JSONValue?) throws -> JSONValue {
        let (status, data) = try perform(request(method, path, body: body), method: method, path: path)
        guard (200..<300).contains(status) else {
            let detail = (try? JSONValue(data: data))?["detail"]?.string ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw StudioError(status: status, message: status == 302 || status == 401 || status == 403 ? "the system wants a sign-in (set its token)" : detail)
        }
        return data.isEmpty ? .null : try JSONValue(data: data)
    }

    func perform(_ r: URLRequest, method: String, path: String) throws -> (Int, Data) {
        let start = Date()
        var status = 0, out = Data(), failure: Error?
        if let transport { (status, out) = transport(r) } else {
            let done = DispatchSemaphore(value: 0)
            let s = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
            s.dataTask(with: r) { d, resp, e in
                status = (resp as? HTTPURLResponse)?.statusCode ?? 0; out = d ?? Data(); failure = e; done.signal()
            }.resume()
            done.wait()
            s.finishTasksAndInvalidate()
        }
        let call = StudioCall(method: method, path: path, status: status, ms: Date().timeIntervalSince(start) * 1000, bytes: out.count, at: start)
        lock.lock(); _calls.append(call); if _calls.count > 500 { _calls.removeFirst(_calls.count - 500) }; lock.unlock()
        if let failure, status == 0 { throw StudioError(status: 0, message: "cannot reach \(system.baseURL): \(failure.localizedDescription)") }
        return (status, out)
    }

    /// A hosted runtime answers a missing sign-in with a redirect; show that as itself, never follow it to a login page.
    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
}

/// What One Roof knows about a connected system right now: the read endpoints that answered, with their bodies, and
/// the newest intake answer and case it has seen. Capabilities are judged against this.
public struct SystemSnapshot: Equatable, Sendable {
    public static let readPaths = ["/health", "/intake/use-cases", "/intake/intents", "/control", "/audit?limit=20",
                                   "/cases?limit=50", "/factory/recipes", "/record", "/record/work?limit=200",
                                   "/evals", "/package", "/deploys"]

    public var at: Date
    /// Path (without query) → body, for every read that answered 2xx.
    public var bodies: [String: JSONValue]
    /// Path → the error, for every read that did not.
    public var failures: [String: String]
    /// The newest intake answer (from Try a request, or nil).
    public var lastIntake: JSONValue?
    /// A full case, the newest that ran past intake (its steps, citations, review).
    public var sampleCase: JSONValue?

    public init(at: Date = Date(), bodies: [String: JSONValue] = [:], failures: [String: String] = [:], lastIntake: JSONValue? = nil, sampleCase: JSONValue? = nil) {
        self.at = at; self.bodies = bodies; self.failures = failures; self.lastIntake = lastIntake; self.sampleCase = sampleCase
    }

    public var reachable: Bool { bodies["/health"] != nil }

    static func key(_ path: String) -> String { String(path.split(separator: "?").first ?? Substring(path)) }

    public func body(_ path: String) -> JSONValue? { bodies[Self.key(path)] }

    /// Read every endpoint, then one full case (the newest with steps) for the evidence the summaries leave out.
    public static func take(_ c: SystemClient, lastIntake: JSONValue? = nil) -> SystemSnapshot {
        var s = SystemSnapshot(lastIntake: lastIntake)
        for p in readPaths {
            do { s.bodies[key(p)] = try c.get(p) } catch { s.failures[key(p)] = error.localizedDescription }
        }
        if let id = s.bodies["/cases"]?["cases"]?.array.first(where: { ($0["steps"]?.double ?? 0) > 0 })?["id"]?.string {
            s.sampleCase = try? c.get("/cases/\(id)")
        }
        return s
    }
}

/// How a capability's presence is proved.
public enum CapabilityEvidence: Equatable, Sendable {
    /// One Roof provides it itself (the feature named).
    case studio(String)
    /// The system's endpoint answers.
    case endpoint(String)
    /// A field at this path is present in the system's answer at `path`.
    case field(String, String)
    /// The system's answer at `path` mentions one of these words (case-insensitive).
    case mentions(String, [String])
    /// A field at this path is present in the newest intake answer (needs one Try a request).
    case intake(String)
    /// The newest full case mentions one of these words.
    case caseMentions([String])
    /// The system does not have it yet; the ticket that adds it.
    case missing(String)
}

public struct Capability: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable { case live, studio, unproven, missing }

    public var stage: Place
    public var name: String
    public var layer: String
    public var runsIn: String
    public var what: String
    public var acme: String
    /// Every way it can be proved; the first that holds decides. A studio feature and a system probe can both apply.
    public var evidence: [CapabilityEvidence]
    /// Where in One Roof you use it.
    public var whereInOneRoof: String

    public var id: String { stage.rawValue + ":" + name }

    /// Live (proved on the system), studio (One Roof provides it), unproven (no evidence yet, for example no intake
    /// tried) or missing (the system lacks it; a ticket adds it).
    public func status(in s: SystemSnapshot) -> (Status, String) {
        var missing: String?
        for e in evidence {
            switch e {
            case .endpoint(let p):
                if s.body(p) != nil { return (.live, "GET \(p) answers") }
            case .field(let p, let f):
                if let v = s.body(p)?.at(f), !v.isNull { return (.live, "\(p) has \(f)") }
            case .mentions(let p, let words):
                let t = s.body(p)?.text.lowercased() ?? ""
                if let w = words.first(where: { t.contains($0.lowercased()) }) { return (.live, "\(p) mentions \(w)") }
            case .intake(let f):
                if let v = s.lastIntake?.at(f), !v.isNull { return (.live, "the last intake answer has \(f)") }
            case .caseMentions(let words):
                let t = s.sampleCase?.text.lowercased() ?? ""
                if let w = words.first(where: { t.contains($0.lowercased()) }) { return (.live, "case \(s.sampleCase?["id"]?.string ?? "") shows \(w)") }
            case .studio(let f):
                return (.studio, "One Roof: \(f)")
            case .missing(let ticket):
                missing = ticket
            }
        }
        if let missing { return (.missing, "not in this system yet · \(missing)") }
        if evidence.contains(where: { if case .intake = $0 { return true }; return false }) && s.lastIntake == nil {
            return (.unproven, "try a request in Intake to prove it")
        }
        return (.unproven, "no evidence on this system")
    }
}

/// Counts per status for a stage (the place's header line).
public struct CoverageCount: Equatable, Sendable {
    public var live = 0, studio = 0, unproven = 0, missing = 0
    public var total: Int { live + studio + unproven + missing }
    public var provided: Int { live + studio }
    public static func of(_ caps: [Capability], in s: SystemSnapshot) -> CoverageCount {
        var c = CoverageCount()
        for cap in caps {
            switch cap.status(in: s).0 { case .live: c.live += 1; case .studio: c.studio += 1; case .unproven: c.unproven += 1; case .missing: c.missing += 1 }
        }
        return c
    }
}
