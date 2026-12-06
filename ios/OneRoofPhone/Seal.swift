import CryptoKit
import Foundation

// LAB-2776 · the phone's side of the helper's keys mode (bridge/roofkeys.py; the byte format is in bridge/README.md
// § "0.8.0 · Keys, revoke, audit"). Foundation + CryptoKit only, so ios/Tests/run.sh compiles it on the Mac and runs
// it against the real helper. The Mac does the same CryptoKit calls through bridge/seal/roof-seal.swift.

enum RoofSeal {
    static let proto = "oneroof/2"
    static let zeroNonce = try! ChaChaPoly.Nonce(data: Data(count: 12))

    static func b64u(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func unb64u(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        t += String(repeating: "=", count: (4 - t.count % 4) % 4)
        return Data(base64Encoded: t)
    }

    /// RFC 5869 HKDF-SHA256 (the helper's Python hkdf gives the same bytes).
    static func hkdf(_ ikm: Data, salt: Data, info: Data, count: Int) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm), salt: salt, info: info, outputByteCount: count)
            .withUnsafeBytes { Data($0) }
    }

    static func sha256(_ parts: Data...) -> Data {
        var h = SHA256()
        for p in parts { h.update(data: p) }
        return Data(h.finalize())
    }

    /// 4 zero bytes, then the counter as a big-endian uint64.
    static func nonce(_ n: UInt64) -> ChaChaPoly.Nonce {
        var d = Data(count: 4)
        withUnsafeBytes(of: n.bigEndian) { d.append(contentsOf: $0) }
        return try! ChaChaPoly.Nonce(data: d)
    }

    /// ChaCha20-Poly1305: ciphertext ‖ 16-byte tag.
    static func seal(_ pt: Data, key: Data, nonce: ChaChaPoly.Nonce, aad: Data) throws -> Data {
        let box = try ChaChaPoly.seal(pt, using: SymmetricKey(data: key), nonce: nonce, authenticating: aad)
        return box.ciphertext + box.tag
    }

    /// The plaintext, or nil when the tag does not verify.
    static func open(_ ct: Data, key: Data, nonce: ChaChaPoly.Nonce, aad: Data) -> Data? {
        guard ct.count >= 16, let box = try? ChaChaPoly.SealedBox(nonce: nonce, ciphertext: ct.prefix(ct.count - 16), tag: ct.suffix(16))
        else { return nil }
        return try? ChaChaPoly.open(box, using: SymmetricKey(data: key), authenticating: aad)
    }

    static func dh(_ priv: Curve25519.KeyAgreement.PrivateKey, _ pub: Data) throws -> Data {
        try priv.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub)).withUnsafeBytes { Data($0) }
    }

    /// The device id the Mac gives a key: the first 12 hex digits of SHA-256 of the public key.
    static func deviceId(_ pub: Data) -> String { sha256(pub).prefix(6).map { String(format: "%02x", $0) }.joined() }

    /// POST /api/pair: {v:2, e, box}, box = seal({code, device, name}) with HKDF(DH(e, M), e ‖ M, "oneroof/2 pair").
    /// Only the Mac whose key was in the QR can read the code.
    static func pairBody(device: Curve25519.KeyAgreement.PrivateKey, name: String, macKey: Data, code: String) throws -> [String: Any] {
        let e = Curve25519.KeyAgreement.PrivateKey()
        let ep = e.publicKey.rawRepresentation
        let k = hkdf(try dh(e, macKey), salt: ep + macKey, info: Data("\(proto) pair".utf8), count: 32)
        let pt = try JSONSerialization.data(withJSONObject: ["code": code, "device": b64u(device.publicKey.rawRepresentation), "name": name])
        let box = try seal(pt, key: k, nonce: zeroNonce, aad: Data("\(proto) pair".utf8))
        return ["v": 2, "e": b64u(ep), "box": b64u(box)]
    }
}

/// One handshake's keys: requests out with c2s, answers in with s2c (an hour; the Mac says when it refuses one).
struct SessionKeys {
    let sid: String
    let c2s: Data
    let s2c: Data
    let expires: Date

    /// POST /api/s body: seq (8 bytes) ‖ seal(c2s, nonce(seq), "oneroof/2 req <sid>", header JSON ‖ \n ‖ body).
    func sealRequest(seq: UInt64, method: String, path: String, body: Data?, contentType: String) throws -> Data {
        let head = try JSONSerialization.data(withJSONObject: ["m": method, "p": path, "t": contentType])
        var out = Data()
        withUnsafeBytes(of: seq.bigEndian) { out.append(contentsOf: $0) }
        return out + (try RoofSeal.seal(head + Data([0x0A]) + (body ?? Data()), key: c2s, nonce: RoofSeal.nonce(seq),
                                        aad: Data("\(RoofSeal.proto) req \(sid)".utf8)))
    }

    /// The Mac's answer to request `seq`: (inner status, inner body). Bound to that request: another's does not open.
    func openResponse(seq: UInt64, _ data: Data) throws -> (Int, Data) {
        guard let pt = RoofSeal.open(data, key: s2c, nonce: RoofSeal.nonce(seq), aad: Data("\(RoofSeal.proto) res \(sid)".utf8)),
              let nl = pt.firstIndex(of: 0x0A),
              let head = try? JSONSerialization.jsonObject(with: pt[pt.startIndex..<nl]) as? [String: Any],
              let status = head["s"] as? Int
        else { throw BridgeError(message: "The Mac's answer did not verify") }
        return (status, Data(pt[(nl + 1)...]))
    }

    /// A WebSocket's own keys: channel id = 16 random bytes; HKDF(c2s ‖ s2c, channel, "oneroof/2 ws") → out ‖ in.
    func channel() -> (id: String, out: SealChannel, inn: SealChannel) {
        let ch = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }   // 16 random bytes
        let okm = RoofSeal.hkdf(c2s + s2c, salt: ch, info: Data("\(RoofSeal.proto) ws".utf8), count: 64)
        let aad = Data("\(RoofSeal.proto) ws \(sid)".utf8)
        return (RoofSeal.b64u(ch), SealChannel(key: okm.prefix(32), aad: aad), SealChannel(key: okm.suffix(32), aad: aad))
    }
}

/// One direction of a sealed WebSocket: a counter from 0 that never travels (the stream keeps order, so a replayed,
/// dropped or reordered message fails its tag). Plaintext = kind (1 JSON control, 2 terminal bytes) ‖ payload.
final class SealChannel {
    private let key: Data
    private let aad: Data
    private var n: UInt64 = 0

    init(key: Data, aad: Data) { self.key = Data(key); self.aad = aad }

    func seal(_ kind: UInt8, _ payload: Data) throws -> Data {
        defer { n += 1 }
        return try RoofSeal.seal(Data([kind]) + payload, key: key, nonce: RoofSeal.nonce(n), aad: aad)
    }

    func open(_ ct: Data) throws -> (UInt8, Data) {
        guard let pt = RoofSeal.open(ct, key: key, nonce: RoofSeal.nonce(n), aad: aad), let kind = pt.first else {
            throw BridgeError(message: "A live-view frame did not verify")
        }
        n += 1
        return (kind, Data(pt.dropFirst()))
    }
}

/// The handshake (Noise-KK-like; bridge/roofkeys.py Keys.handshake has the Mac's half):
///   h0 = SHA256("oneroof/2 hs" ‖ D ‖ M ‖ E_p); proof = seal(HKDF(DH(E_p,M) ‖ DH(D,M), h0, "proof"), 0, h0, {"ts"})
///   h1 = SHA256(h0 ‖ E_m ‖ sid); c2s ‖ s2c ‖ confirm = HKDF(es ‖ ss ‖ DH(E_p,E_m) ‖ DH(D,E_m), h1, "oneroof/2 session")
struct Handshake {
    let body: [String: Any]
    private let eph: Curve25519.KeyAgreement.PrivateKey
    private let device: Curve25519.KeyAgreement.PrivateKey
    private let h0: Data
    private let esss: Data

    init(device: Curve25519.KeyAgreement.PrivateKey, deviceId: String, macKey: Data, now: Date = Date()) throws {
        self.device = device
        eph = Curve25519.KeyAgreement.PrivateKey()
        let ep = eph.publicKey.rawRepresentation
        h0 = RoofSeal.sha256(Data("\(RoofSeal.proto) hs".utf8), device.publicKey.rawRepresentation, macKey, ep)
        esss = try RoofSeal.dh(eph, macKey) + RoofSeal.dh(device, macKey)
        let ts = try JSONSerialization.data(withJSONObject: ["ts": Int(now.timeIntervalSince1970)])
        let proof = try RoofSeal.seal(ts, key: RoofSeal.hkdf(esss, salt: h0, info: Data("proof".utf8), count: 32),
                                      nonce: RoofSeal.zeroNonce, aad: h0)
        body = ["v": 2, "device": deviceId, "e": RoofSeal.b64u(ep), "proof": RoofSeal.b64u(proof)]
    }

    /// The Mac's reply {sid, e, ttl, confirm} → the session keys; throws unless the Mac proved it holds its key.
    func finish(_ reply: [String: Any], now: Date = Date()) throws -> SessionKeys {
        guard let sid = reply["sid"] as? String, let e = (reply["e"] as? String).flatMap(RoofSeal.unb64u), e.count == 32,
              let confirm = (reply["confirm"] as? String).flatMap(RoofSeal.unb64u) else {
            throw BridgeError(message: "The Mac's handshake answer is malformed")
        }
        let h1 = RoofSeal.sha256(h0, e, Data(sid.utf8))
        let okm = RoofSeal.hkdf(esss + (try RoofSeal.dh(eph, e)) + (try RoofSeal.dh(device, e)), salt: h1,
                                info: Data("\(RoofSeal.proto) session".utf8), count: 96)
        guard RoofSeal.open(confirm, key: okm.suffix(32), nonce: RoofSeal.zeroNonce, aad: h1) == Data("ok".utf8) else {
            throw BridgeError(message: "This isn't the Mac you paired with (its key did not match)")
        }
        let ttl = (reply["ttl"] as? Double) ?? 3600
        return SessionKeys(sid: sid, c2s: Data(okm.prefix(32)), s2c: okm.subdata(in: 32..<64), expires: now.addingTimeInterval(ttl))
    }
}
