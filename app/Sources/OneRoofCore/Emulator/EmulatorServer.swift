import Foundation
import Network

// LAB-2495 · E1 · The emulator on a loopback port: minimal HTTP/1.1 (one request per connection, JSON in and out),
// listening on 127.0.0.1 only. The studio reaches it through SystemClient like any runtime, so a page never knows
// which target answered. `EmulatorHub` keeps one emulator per open project and starts it on the first call.

public final class EmulatorServer: @unchecked Sendable {
    public let engine: EmulatorEngine
    public private(set) var port: Int?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "emulator.server", attributes: .concurrent)

    public init(engine: EmulatorEngine) { self.engine = engine }

    deinit { stop() }

    /// Start listening (port 0: any free port). Blocks until the listener is ready or failed (up to 5 s).
    @discardableResult
    public func start(port wanted: Int = 0) throws -> Int {
        if let p = port { return p }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(wanted)) ?? .any)
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        var failure: Error?
        l.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed(let e): failure = e; ready.signal()
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.start(queue: queue)
        if ready.wait(timeout: .now() + 5) == .timedOut { l.cancel(); throw SlotError("the emulator did not start listening in 5 s") }
        if let failure { l.cancel(); throw failure }
        guard let p = l.port?.rawValue else { l.cancel(); throw SlotError("the emulator has no port") }
        listener = l
        port = Int(p)
        engine.port = Int(p)
        return Int(p)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        port = nil
        engine.port = nil
    }

    // MARK: HTTP

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        var buffer = Data()
        func read() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, err in
                guard let self else { c.cancel(); return }
                if let data { buffer.append(data) }
                if let req = Self.parse(buffer) {
                    let resp = self.engine.handle(method: req.method, path: req.path, body: req.body)
                    self.reply(c, resp)
                } else if done || err != nil || buffer.count > 64 << 20 {
                    self.reply(c, .error(400, "bad request"))
                } else {
                    read()
                }
            }
        }
        read()
    }

    private func reply(_ c: NWConnection, _ r: EmulatorEngine.Response) {
        let reason = [200: "OK", 400: "Bad Request", 404: "Not Found", 409: "Conflict", 422: "Unprocessable Entity", 500: "Internal Server Error"][r.status] ?? "Status"
        var head = "HTTP/1.1 \(r.status) \(reason)\r\nContent-Type: \(r.contentType)\r\nContent-Length: \(r.body.count)\r\nConnection: close\r\n"
        head += "X-One-Roof-Emulator: \(engine.project.id)\r\n\r\n"
        c.send(content: Data(head.utf8) + r.body, completion: .contentProcessed { _ in c.cancel() })
    }

    struct Request { var method: String; var path: String; var body: JSONValue? }

    /// A complete request in `d` (headers plus Content-Length bytes of body), or nil while more is needed.
    static func parse(_ d: Data) -> Request? {
        guard let sep = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: d[..<sep.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { return Request(method: "BAD", path: "/", body: nil) }
        var length = 0
        for l in lines.dropFirst() {
            let kv = l.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" { length = Int(kv[1].trimmingCharacters(in: .whitespaces)) ?? 0 }
        }
        let bodyStart = sep.upperBound
        guard d.count - bodyStart >= length else { return nil }
        let bodyData = d[bodyStart..<(bodyStart + length)]
        let body = length > 0 ? (try? JSONValue(data: Data(bodyData))) : nil
        return Request(method: String(first[0]).uppercased(), path: String(first[1]), body: body)
    }

    /// A free loopback port (bind to 0, read it back, release it).
    public static func freePort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && getsockname(fd, $0, &len) == 0 }
        }
        return ok ? Int(UInt16(bigEndian: addr.sin_port)) : nil
    }
}

/// One emulator per open project, started on the first call and stopped when the project closes.
public final class EmulatorHub: @unchecked Sendable {
    public static let shared = EmulatorHub()
    private var running: [String: EmulatorServer] = [:]
    private let lock = NSLock()

    public init() {}

    /// The running emulator for `project` (started now if it is not), with its port.
    public func start(_ project: SystemProject, stateDir: String? = nil) throws -> EmulatorServer {
        lock.lock(); defer { lock.unlock() }
        if let s = running[project.root], s.port != nil { return s }
        let engine = EmulatorEngine(project: project, stateDir: stateDir ?? EmulatorEngine.defaultStateDir(for: project))
        let s = EmulatorServer(engine: engine)
        try s.start()
        running[project.root] = s
        return s
    }

    public func server(for root: String) -> EmulatorServer? {
        lock.lock(); defer { lock.unlock() }
        return running[root]
    }

    public func stop(_ root: String) {
        lock.lock(); let s = running.removeValue(forKey: root); lock.unlock()
        s?.stop()
    }

    public func stopAll() {
        lock.lock(); let all = running.values; running = [:]; lock.unlock()
        all.forEach { $0.stop() }
    }
}
