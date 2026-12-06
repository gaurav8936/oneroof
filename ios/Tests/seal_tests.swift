// LAB-2776 / 2777 / 2778 · the phone's keys mode on the Mac: the byte format, then a full phone ↔ helper round trip
// with the app's own BridgeClient against a throwaway helper (temp HOME, 127.0.0.1:$ROOF_TEST_PORT, default 3978):
// pair v2 from a real `roof-phone pair` link, sealed calls, a sealed live view, a refused session made again, the
// devices list, the audit log, revoke. Needs ROOF_BRIDGE_DIR and ROOF_SEAL (ios/Tests/run.sh sets both).
import CryptoKit
import Foundation

var failures = 0
func ok(_ cond: Bool, _ what: String) {
    if cond { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
}

// MARK: format

let okm = RoofSeal.hkdf(Data(repeating: 0x0b, count: 22), salt: Data((0...12).map { UInt8($0) }),
                        info: Data((0xf0...0xf9).map { UInt8($0) }), count: 42)
ok(okm.map { String(format: "%02x", $0) }.joined() == "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865",
   "HKDF-SHA256 matches RFC 5869 case 1 (and the helper's Python hkdf)")
ok(RoofSeal.unb64u(RoofSeal.b64u(Data([0xff, 0xfe, 0x00]))) == Data([0xff, 0xfe, 0x00]) && !RoofSeal.b64u(Data("ab".utf8)).contains("="),
   "base64url without padding round-trips")
ok(RoofSeal.nonce(1).withUnsafeBytes { Data($0) } == Data(count: 11) + Data([1]), "nonce = 4 zero bytes ‖ big-endian counter")
let k32 = Data(repeating: 7, count: 32)
let ct = try! RoofSeal.seal(Data("hi".utf8), key: k32, nonce: RoofSeal.nonce(3), aad: Data("a".utf8))
ok(RoofSeal.open(ct, key: k32, nonce: RoofSeal.nonce(3), aad: Data("a".utf8)) == Data("hi".utf8), "seal/open round trip")
ok(RoofSeal.open(ct, key: k32, nonce: RoofSeal.nonce(4), aad: Data("a".utf8)) == nil, "another counter does not open")
let keys = SessionKeys(sid: "s", c2s: k32, s2c: Data(repeating: 9, count: 32), expires: Date())
let ch = keys.channel()
let a = try! ch.out.seal(1, Data("x".utf8))
let peer = SealChannel(key: RoofSeal.hkdf(k32 + Data(repeating: 9, count: 32), salt: RoofSeal.unb64u(ch.id)!,
                                          info: Data("oneroof/2 ws".utf8), count: 64).prefix(32), aad: Data("oneroof/2 ws s".utf8))
ok((try? peer.open(a))?.1 == Data("x".utf8), "channel keys derive the same on both sides")
ok((try? peer.open(a)) == nil, "a replayed live-view frame fails")

let v1 = Pairing(url: URL(string: "oneroof://pair?hosts=a:3972,b:3972&token=t0k&name=Mac")!)
ok(v1?.token == "t0k" && v1?.usesKeys == false, "v1 token link still pairs")
let mk = RoofSeal.b64u(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
let v2 = Pairing(url: URL(string: "oneroof://pair?v=2&hosts=a:3972&name=Mac&mk=\(mk)&code=abc")!)
ok(v2?.usesKeys == true && v2?.code == "abc" && v2?.token == "", "v2 link: Mac key + one-time code")
ok(Pairing(url: URL(string: "oneroof://pair?v=2&hosts=a:3972&name=Mac&mk=short&code=abc")!) == nil, "v2 link with a bad key is refused")
let stored = String(data: try! JSONEncoder().encode(v2!), encoding: .utf8)!
ok(!stored.contains("abc") && stored.contains(mk), "the one-time code is never stored")
ok((try? JSONDecoder().decode(Pairing.self, from: Data(#"{"hosts":["a"],"token":"t","name":"M"}"#.utf8)))?.usesKeys == false,
   "a pairing saved by an older build still decodes")

// MARK: round trip with the real helper

let env = ProcessInfo.processInfo.environment
guard let bridgeDir = env["ROOF_BRIDGE_DIR"], let sealBin = env["ROOF_SEAL"] else {
    print("skip round trip: ROOF_BRIDGE_DIR / ROOF_SEAL not set")
    exit(failures == 0 ? 0 : 1)
}
let port = Int(env["ROOF_TEST_PORT"] ?? "3978")!
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("roof-seal-test-\(UUID().uuidString.prefix(8))")
let home = tmp.appendingPathComponent("home")
try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
var henv = env
henv["HOME"] = home.path
henv["ROOF_HELPER_DIR"] = tmp.appendingPathComponent("helper").path
henv["ROOF_SEAL"] = sealBin
henv["ROOF_TMUX"] = "0"; henv["ROOF_TABS"] = "0"; henv["ROOF_BACKEND"] = "standalone"; henv["ROOF_BRIDGE_PORT"] = "\(port)"

func run(_ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = args
    p.environment = henv
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    try! p.run()
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: out, as: UTF8.self)
}

let helper = Process()
helper.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
helper.arguments = ["\(bridgeDir)/roof_bridge.py", "--port", "\(port)", "--host", "127.0.0.1"]
helper.environment = henv
helper.standardError = FileHandle.nullDevice
helper.standardOutput = FileHandle.nullDevice
try! helper.run()
func finish() -> Never {   // exit() skips defers: stop the helper and its shell sessions first
    helper.terminate()
    helper.waitUntilExit()
    try? FileManager.default.removeItem(at: tmp)
    print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
}

var up = false
for _ in 0..<40 {
    if let (d, _) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!),
       String(decoding: d, as: UTF8.self).contains("\"keys\"") { up = true; break }
    try? await Task.sleep(nanoseconds: 250_000_000)
}
ok(up, "helper 0.8.0 up on :\(port) with keys")

let link = run(["\(bridgeDir)/roof-phone", "pair", "--port", "\(port)", "--no-qr", "--no-wait"])
    .split(separator: "\n").first { $0.hasPrefix("oneroof://") }.map(String.init) ?? ""
// the QR's addresses are the Mac's LAN names; this test talks to the loopback helper
guard var pairing = Pairing(url: URL(string: link) ?? URL(string: "x:")!) else {
    print("FAIL no v2 link from roof-phone pair")
    failures += 1
    finish()
}
pairing.hosts = ["127.0.0.1:\(port)"]
DeviceKey.override = Curve25519.KeyAgreement.PrivateKey()
let paired = try? await BridgeClient.register(pairing)
ok(paired?.device == RoofSeal.deviceId(DeviceKey.override!.publicKey.rawRepresentation) && paired?.code == nil,
   "pair v2 through BridgeClient.register")
let again = try? await BridgeClient.register(pairing)
ok(again == nil, "the same code a second time is refused")

let client = BridgeClient(pairing: paired!)
let hello = try? await client.hello()
ok(hello?.bridge == "0.8.0" && hello?.you == paired?.device && hello?.offersKeys == true, "sealed /api/hello: the Mac knows this iPhone")

let made = try? await client.start(seat: nil, agent: "shell", cwd: home.path, prompt: "", label: "seal test")
ok(made != nil, "sealed create")
if let sid = made?.id {
    try? await Task.sleep(nanoseconds: 800_000_000)
    try? await client.send(sid, text: "echo sealed-$((6*7))", submit: true)
    try? await Task.sleep(nanoseconds: 800_000_000)
    let screen = try? await client.screen(sid, lines: 30)
    ok(screen?.text.contains("sealed-42") == true, "sealed input reached the session, sealed screen read it back")

    // the live view: URLSessionWebSocketTask with the sealed channel, as LiveTerminal.swift does it
    if let tl = (try? await client.terminalLinks(sid, cols: 80, rows: 24))?.first, let out = tl.out, let inn = tl.inn, let open = tl.open {
        let task = URLSession.shared.webSocketTask(with: tl.request)
        task.resume()
        try? await task.send(.data(try out.seal(1, open)))
        try? await task.send(.data(try out.seal(1, try JSONSerialization.data(withJSONObject: ["type": "input", "data": Data("echo live-ok\r".utf8).base64EncodedString()]))))
        var bytes = Data(), kinds = Set<UInt8>(), plain = false
        let end = Date().addingTimeInterval(3)
        while Date() < end, !String(decoding: bytes, as: UTF8.self).contains("live-ok\r\n") {
            guard case .data(let m)? = try? await task.receive() else { break }
            if String(decoding: m, as: UTF8.self).contains("live-ok") { plain = true }
            guard let (k, p) = try? inn.open(m) else { break }
            kinds.insert(k)
            if k == 2 { bytes += p }
        }
        ok(kinds.contains(1) && kinds.contains(2) && String(decoding: bytes, as: UTF8.self).contains("live-ok"), "sealed live view: control + terminal frames, typing works")
        ok(!plain, "no plaintext on the live-view wire")
        task.cancel(with: .normalClosure, reason: nil)
    } else { ok(false, "sealed live view links") }
}

// a session the Mac no longer knows (helper restarted, expired): made again without the caller noticing
await client.link.set(SessionKeys(sid: "gone", c2s: k32, s2c: k32, expires: Date().addingTimeInterval(600)))
do { _ = try await client.hello(); ok(true, "a refused session is made again once") }
catch { ok(false, "a refused session is made again once: \(error.localizedDescription)") }

let devices = (try? await client.pairedDevices()) ?? []
ok(devices.count == 1 && devices[0].isThisPhone, "devices: this iPhone, marked current")
let log = (try? await client.audit(limit: 20)) ?? []
let acts = Set(log.map(\.action))
ok(acts.isSuperset(of: ["pair", "create", "input", "attach"]) && log.allSatisfy { $0.summary.count <= 80 }, "audit log: pair, create, input, attach (\(log.count) lines)")

let wasSelf = (try? await client.revoke(paired!.device!)) ?? false
ok(wasSelf, "revoke this iPhone")
do {
    _ = try await client.hello()
    ok(false, "after revoke the Mac refuses")
} catch {
    ok(error.localizedDescription.contains("removed"), "after revoke the Mac refuses: \(error.localizedDescription.prefix(60))…")
}

finish()
