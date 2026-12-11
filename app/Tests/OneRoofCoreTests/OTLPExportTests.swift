import XCTest
import Network
@testable import OneRoofCore

/// LAB-2993 · the export, proven against a local stub receiver (a test fixture): it accepts only
/// `POST /api/public/otel/v1/traces` with the expected Basic auth, checks the OTLP/JSON shape, and answers 200
/// (else 401/404/400). No real Langfuse and no real keys are used anywhere.
final class OTLPStubReceiver: @unchecked Sendable {
    struct Received { var path: String; var auth: String?; var body: Data; var status: Int; var problems: [String] }
    let listener: NWListener
    let expectedAuth: String
    private let lock = NSLock()
    private(set) var received: [Received] = []
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init(publicKey: String, secretKey: String) throws {
        expectedAuth = "Basic " + Data("\(publicKey):\(secretKey)".utf8).base64EncodedString()
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
    }

    func start() {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            c.start(queue: .global())
            self?.read(c, Data())
        }
        listener.start(queue: .global())
        _ = ready.wait(timeout: .now() + 5)
    }
    func stop() { listener.cancel() }

    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, _ in
            guard let self else { return }
            var b = buf; if let data { b.append(data) }
            if let req = Self.parse(b) { self.answer(c, req); return }
            if done { c.cancel(); return }
            self.read(c, b)
        }
    }

    /// (method, path, headers, body) once the whole body is in.
    static func parse(_ b: Data) -> (String, String, [String: String], Data)? {
        guard let sep = b.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: b[..<sep.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = head[0].split(separator: " ")
        var h: [String: String] = [:]
        for l in head.dropFirst() { if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
        let body = b[sep.upperBound...]
        guard body.count >= Int(h["content-length"] ?? "0") ?? 0 else { return nil }
        return (String(first.first ?? ""), String(first.dropFirst().first ?? ""), h, Data(body))
    }

    /// The checks a Langfuse OTLP endpoint would make, in short.
    static func shapeProblems(_ body: Data) -> [String] {
        guard let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let rs = j["resourceSpans"] as? [[String: Any]], !rs.isEmpty
        else { return ["no resourceSpans"] }
        var p: [String] = []
        for r in rs {
            let attrs = ((r["resource"] as? [String: Any])?["attributes"] as? [[String: Any]]) ?? []
            if !attrs.contains(where: { $0["key"] as? String == "service.name" }) { p.append("resource without service.name") }
            for ss in (r["scopeSpans"] as? [[String: Any]]) ?? [] {
                for s in (ss["spans"] as? [[String: Any]]) ?? [] {
                    if (s["traceId"] as? String)?.count != 32 { p.append("traceId not 32 hex") }
                    if (s["spanId"] as? String)?.count != 16 { p.append("spanId not 16 hex") }
                    if let parent = s["parentSpanId"] as? String, parent.count != 16 { p.append("parentSpanId not 16 hex") }
                    if UInt64(s["startTimeUnixNano"] as? String ?? "") == nil { p.append("startTimeUnixNano not a string of nanos") }
                    if UInt64(s["endTimeUnixNano"] as? String ?? "") == nil { p.append("endTimeUnixNano not a string of nanos") }
                    if s["name"] as? String == nil { p.append("no name") }
                    for a in (s["attributes"] as? [[String: Any]]) ?? [] where (a["value"] as? [String: Any])?.count != 1 { p.append("attribute without one value") }
                }
            }
        }
        return p
    }

    private func answer(_ c: NWConnection, _ req: (String, String, [String: String], Data)) {
        let (method, path, h, body) = req
        var status = 200, problems: [String] = []
        if method != "POST" || path != "/api/public/otel/v1/traces" { status = 404 }
        else if h["authorization"] != expectedAuth { status = 401 }
        else if h["content-type"] != "application/json" { status = 415 }
        else { problems = Self.shapeProblems(body); if !problems.isEmpty { status = 400 } }
        lock.lock(); received.append(Received(path: path, auth: h["authorization"], body: body, status: status, problems: problems)); lock.unlock()
        let text = status == 200 ? "{}" : "{\"error\":\"\(status)\"}"
        let resp = "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)"
        c.send(content: Data(resp.utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    var all: [Received] { lock.lock(); defer { lock.unlock() }; return received }
}

final class OTLPExportTests: XCTestCase {
    let pk = "pk-lf-test-fixture", sk = "sk-lf-test-fixture"

    func spans() -> [TraceSpan] {
        let t = SpanIds.trace(), root = SpanIds.span(), now = Date()
        return [
            TraceSpan(traceId: t, spanId: root, name: "invoke_agent claude", source: .agent, start: now.addingTimeInterval(-5), end: now,
                 attributes: [SpanKeys.operation: "invoke_agent", SpanKeys.inputTokens: 1200, SpanKeys.costUSD: 0.012, SpanKeys.input: "the ask"]),
            TracedToolCall(system: "claude", tool: "Bash", arguments: "ls", result: "a b", start: now.addingTimeInterval(-3), end: now.addingTimeInterval(-2),
                     error: "exit code 1", parent: SpanContext(traceId: t, spanId: root), source: .agent).span(),
            TraceSpan(traceId: SpanIds.trace(), spanId: SpanIds.span(), name: "place.open trace", source: .app, start: now, end: now),
        ]
    }

    func test_payloadShape() throws {
        let body = OTLPTrace.payload(spans(), version: "2.2.0", payloads: false)
        XCTAssertEqual(OTLPStubReceiver.shapeProblems(body), [])
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let rs = try XCTUnwrap(j["resourceSpans"] as? [[String: Any]])
        XCTAssertEqual(rs.count, 2, "one resource per source: app and agent")
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertFalse(text.contains("the ask"), "payloads stay home unless the owner turns them on")
        XCTAssertTrue(text.contains("\"intValue\":\"1200\""), "64-bit ints are strings in OTLP/JSON")
        XCTAssertTrue(text.contains("\"code\":2"), "error status")
        XCTAssertTrue(String(decoding: OTLPTrace.payload(spans(), version: "2.2.0", payloads: true), as: UTF8.self).contains("input.value"))
    }

    func test_settingsProblems() {
        var s = ExportSettings()
        XCTAssertNotNil(OTLPTrace.problem(s, hasSecret: true))
        s.baseURL = "localhost:3000"; XCTAssertEqual(OTLPTrace.problem(s, hasSecret: true), "The address must start with http:// or https://.")
        s.baseURL = "http://localhost:3000/"; s.publicKey = pk
        XCTAssertEqual(s.tracesURL?.absoluteString, "http://localhost:3000/api/public/otel/v1/traces")
        XCTAssertNotNil(OTLPTrace.problem(s, hasSecret: false))
        XCTAssertNil(OTLPTrace.problem(s, hasSecret: true))
        XCTAssertFalse(ExportSettings().enabled, "off by default")
    }

    func test_exportToStub_authPathShape_andOnlyOnce() throws {
        let stub = try OTLPStubReceiver(publicKey: pk, secretKey: sk)
        stub.start(); defer { stub.stop() }
        let dir = NSTemporaryDirectory() + "otlp-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        var s = ExportSettings(); s.enabled = true; s.baseURL = "http://127.0.0.1:\(stub.port)"; s.publicKey = pk
        let ex = OTLPExporter(dir: dir)
        let list = spans()

        let e1 = expectation(description: "export")
        nonisolated(unsafe) var r1: OTLPExporter.Result?
        ex.export(list, settings: s, secretKey: sk, version: "2.2.0") { r1 = $0; e1.fulfill() }
        wait(for: [e1], timeout: 20)
        XCTAssertEqual(r1?.ok, true, r1?.error ?? "")
        XCTAssertEqual(r1?.sent, 3)
        XCTAssertEqual(stub.all.count, 1)
        XCTAssertEqual(stub.all[0].status, 200, stub.all[0].problems.joined(separator: ", "))
        XCTAssertEqual(stub.all[0].path, "/api/public/otel/v1/traces")

        let e2 = expectation(description: "again")
        ex.export(list, settings: s, secretKey: sk, version: "2.2.0") { _ in e2.fulfill() }
        wait(for: [e2], timeout: 20)
        XCTAssertEqual(stub.all.count, 1, "already sent: nothing goes twice")
        XCTAssertEqual(OTLPExporter(dir: dir).unsent(list).count, 0, "remembered across launches")

        let e3 = expectation(description: "bad key")
        nonisolated(unsafe) var r3: OTLPExporter.Result?
        OTLPExporter(dir: dir + "-b").export(list, settings: s, secretKey: "wrong", version: "2.2.0") { r3 = $0; e3.fulfill() }
        wait(for: [e3], timeout: 20)
        XCTAssertEqual(r3?.status, 401)
        XCTAssertFalse(r3?.ok ?? true)
    }
}
