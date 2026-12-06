// LAB-2807 · iPhone 1.1, Foundation only: the fallback order (RouteChooser), the relay's stream layer (chunks,
// requests, answers), pairing links and /api/hello with a relay, and the sealed alert the Notification Service
// Extension opens. No network: ios/Tests/seal_tests.swift does the round trip through a fake relay.
import CryptoKit
import Foundation

var failures = 0
func ok(_ cond: Bool, _ what: String) {
    if cond { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
}

// MARK: fallback order

var r = RouteChooser()
let t0 = Date(timeIntervalSince1970: 1_000_000)
ok(r.plan(hasRelay: false, now: t0) == .directOnly, "no relay: direct only")
ok(r.plan(hasRelay: true, now: t0) == .directThenRelay, "with a relay: direct first, then the relay")
r.relayWorked(now: t0)
ok(r.onRelay, "a relayed answer puts the client on the relay")
ok(r.plan(hasRelay: true, now: t0.addingTimeInterval(5)) == .relayOnly, "on the relay: no wait on dead addresses")
ok(r.plan(hasRelay: true, now: t0.addingTimeInterval(61)) == .relayAndProbeDirect, "a minute later: relay + a direct probe")
r.probing(now: t0.addingTimeInterval(61))
ok(r.plan(hasRelay: true, now: t0.addingTimeInterval(70)) == .relayOnly, "one probe a minute, not one per request")
r.directWorked()
ok(!r.onRelay && r.plan(hasRelay: true, now: t0.addingTimeInterval(71)) == .directThenRelay, "a direct answer moves it back")
r.relayWorked(now: t0)
r.relayFailed()
ok(r.plan(hasRelay: true, now: t0) == .directThenRelay, "the relay failing gives the addresses their turn")

// MARK: stream layer

for n in [0, 1, RelayWire.chunk - 1, RelayWire.chunk, RelayWire.chunk + 1, 3 * RelayWire.chunk + 5] {
    let m = Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    let parts = RelayWire.chunks(m)
    var re = RelayReassembler()
    var got: [Data?] = []
    for p in parts { got.append(try! re.feed(p)) }
    ok(parts.allSatisfy { $0.count <= RelayWire.chunk + 1 } && got.dropLast().allSatisfy { $0 == nil } && got.last! == m,
       "chunks of a \(n)-byte message rejoin (\(parts.count) frames, each ≤ 16 KB)")
}
let rq = RelayWire.request(id: 7, method: "POST", path: "/api/s", headers: ["Authorization": "Roof x"], body: Data([1, 2, 3]))
ok(rq.first == RelayWire.req && RelayWire.u32(rq.subdata(in: 1..<5)) == 7 && rq.suffix(4) == Data([0x0A, 1, 2, 3]), "REQ = kind ‖ id ‖ head ‖ \\n ‖ body")
let rs = Data([RelayWire.res]) + RelayWire.be32(7) + Data(#"{"s":401,"t":"application/json"}"#.utf8) + Data([0x0A]) + Data("{}".utf8)
let parsed = RelayWire.response(rs)
ok(parsed?.id == 7 && parsed?.status == 401 && parsed?.body == Data("{}".utf8), "RES parses id, status and body")
ok(RelayWire.response(Data([RelayWire.wsOK])) == nil, "a non-RES message is not an answer")
let lo = RelayWire.liveOpen(sid: "S", channel: "C")
let loj = (try? JSONSerialization.jsonObject(with: lo.dropFirst())) as? [String: Any]
ok(lo.first == RelayWire.wsOpen && loj?["p"] as? String == "/api/s/terminal" && (loj?["h"] as? [String: String])?["X-Roof-Channel"] == "C",
   "WSOPEN names the sealed live view with its session and channel headers")

// MARK: relay addresses

let mkd = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
let mid = RelayWire.macId(mkd)
ok(mid.count == 16 && mid == SHA256.hash(data: mkd).prefix(8).map { String(format: "%02x", $0) }.joined(), "mac id = first 16 hex of SHA-256(M)")
ok(RelayWire.phoneURL(relay: "relay.zibajoon.com", macKey: mkd)?.absoluteString == "wss://relay.zibajoon.com/v1/phone?mac=\(mid)", "host → wss URL")
ok(RelayWire.phoneURL(relay: "ws://127.0.0.1:9", macKey: mkd)?.absoluteString == "ws://127.0.0.1:9/v1/phone?mac=\(mid)", "ws:// URL kept (tests)")
ok(RelayWire.valid("evil.com/x?y") == nil && RelayWire.valid("javascript:alert(1)") == nil && RelayWire.valid("relay.zibajoon.com") != nil,
   "only host names or ws(s) URLs are accepted as a relay")

let mk = RoofSeal.b64u(mkd)
let link = Pairing(url: URL(string: "oneroof://pair?v=2&hosts=a:3972&name=Mac&mk=\(mk)&code=abc&relay=relay.zibajoon.com")!)
ok(link?.relay == "relay.zibajoon.com" && link?.relayURL != nil, "v2 link with relay=")
ok(Pairing(url: URL(string: "oneroof://pair?hosts=a:3972&token=t&name=Mac&relay=relay.zibajoon.com")!)?.relayURL == nil,
   "a token pairing never uses the relay")
let stored = try! JSONDecoder().decode(Pairing.self, from: try! JSONEncoder().encode(link!))
ok(stored.relay == "relay.zibajoon.com", "the relay is kept with the pairing")
func hello(_ json: String) -> Hello { try! JSONDecoder().decode(Hello.self, from: Data(json.utf8)) }
let moved = link!.updated(from: hello(#"{"name":"M","bridge":"0.9.0","hosts":["b:3972"],"relay":"relay2.example.com","relayUp":true}"#))
ok(moved.relay == "relay2.example.com" && moved.hosts == ["a:3972", "b:3972"], "/api/hello moves the relay and adds addresses")
ok(link!.updated(from: hello(#"{"name":"M","bridge":"0.9.0","relay":null,"relayUp":false}"#)).relay == nil, "a Mac with the relay off clears it")
ok(link!.updated(from: hello(#"{"name":"M","bridge":"0.8.0"}"#)).relay == "relay.zibajoon.com", "an older helper's hello leaves it alone")

// MARK: the sealed alert (Notification Service Extension)

let dk = Curve25519.KeyAgreement.PrivateKey()
let sealed = try! SealedAlert.seal(["v": 2, "title": "Build needs you", "body": "Allow rm -rf build?", "sid": "s1", "kind": "needsYou",
                                    "category": "QUESTION_RISKY", "mac": "MacBook", "choices": 2, "risky": true],
                                   to: dk.publicKey.rawRepresentation)
let a = SealedAlert.open(sealed, key: dk)
ok(a == SealedAlert(title: "Build needs you", body: "Allow rm -rf build?", sid: "s1", kind: "needsYou", category: "QUESTION_RISKY",
                    mac: "MacBook", choices: 2, risky: true), "the extension opens an alert sealed to this iPhone")
ok(SealedAlert.open(sealed, key: Curve25519.KeyAgreement.PrivateKey()) == nil, "another iPhone's key does not open it")
var bad = SealedAlert.unb64u(sealed)!
bad[bad.count - 1] ^= 1
ok(SealedAlert.open(SealedAlert.b64u(bad), key: dk) == nil && SealedAlert.open("x", key: dk) == nil, "a damaged alert does not open")
ok(SealedAlert.generic(kind: "finished") == "A session finished" && SealedAlert.generic(kind: nil) == "A session needs you",
   "failure → the generic text")
// Random ciphertext in base64url contains short strings like "rm" by chance (~1 run in 7); check the bytes instead.
let sealedBytes = SealedAlert.unb64u(sealed) ?? Data()
ok(!sealed.contains("rm -rf") && sealedBytes.range(of: Data("rm -rf build".utf8)) == nil && sealedBytes.range(of: Data("Build needs you".utf8)) == nil,
   "the sealed text is not readable")

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
