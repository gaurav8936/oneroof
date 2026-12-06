// LAB-2776 · roof-seal: the helper's crypto, done by Apple's CryptoKit so the Mac and the iPhone use the same code.
// Python 3.9's standard library has no X25519 or ChaCha20-Poly1305; roof_bridge.py runs this as a co-process and
// speaks one JSON object per line over stdin/stdout. HKDF-SHA256 stays in Python (hmac + hashlib, RFC 5869).
//
//   swiftc -O -o roof-seal roof-seal.swift      (install.sh does this; Command Line Tools ship swiftc)
//   roof-seal serve                             one request per line in, one answer per line out
//
// Requests (every byte string is standard base64):
//   {"op":"keygen"}                                    → {"priv":…, "pub":…}       a new X25519 key pair
//   {"op":"pub","priv":…}                              → {"pub":…}
//   {"op":"dh","priv":…,"pub":…}                       → {"shared":…}               raw X25519 output (32 bytes)
//   {"op":"seal","key":…,"nonce":…,"aad":…,"pt":…}     → {"ct":…}                   ChaCha20-Poly1305, ct ‖ 16-byte tag
//   {"op":"open","key":…,"nonce":…,"aad":…,"ct":…}     → {"pt":…} | {"error":"auth"}
//   {"op":"ping"}                                      → {"ok":true,"v":1}
// Any failure answers {"error":"…"}; the process never exits on a bad line. Keys never go to argv or a log.
import CryptoKit
import Foundation

func bytes(_ j: [String: Any], _ k: String) throws -> Data {
    guard let s = j[k] as? String, let d = Data(base64Encoded: s) else { throw SealError.field(k) }
    return d
}

enum SealError: Error { case field(String), op }

func answer(_ j: [String: Any]) throws -> [String: Any] {
    switch j["op"] as? String {
    case "ping":
        return ["ok": true, "v": 1]
    case "keygen":
        let k = Curve25519.KeyAgreement.PrivateKey()
        return ["priv": k.rawRepresentation.base64EncodedString(), "pub": k.publicKey.rawRepresentation.base64EncodedString()]
    case "pub":
        let k = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try bytes(j, "priv"))
        return ["pub": k.publicKey.rawRepresentation.base64EncodedString()]
    case "dh":
        let k = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try bytes(j, "priv"))
        let p = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: try bytes(j, "pub"))
        let s = try k.sharedSecretFromKeyAgreement(with: p)
        return ["shared": s.withUnsafeBytes { Data($0) }.base64EncodedString()]
    case "seal":
        let box = try ChaChaPoly.seal(try bytes(j, "pt"), using: SymmetricKey(data: try bytes(j, "key")),
                                      nonce: try ChaChaPoly.Nonce(data: try bytes(j, "nonce")), authenticating: try bytes(j, "aad"))
        return ["ct": (box.ciphertext + box.tag).base64EncodedString()]
    case "open":
        let ct = try bytes(j, "ct")
        guard ct.count >= 16 else { return ["error": "auth"] }
        do {
            let box = try ChaChaPoly.SealedBox(nonce: try ChaChaPoly.Nonce(data: try bytes(j, "nonce")),
                                               ciphertext: ct.prefix(ct.count - 16), tag: ct.suffix(16))
            let pt = try ChaChaPoly.open(box, using: SymmetricKey(data: try bytes(j, "key")), authenticating: try bytes(j, "aad"))
            return ["pt": pt.base64EncodedString()]
        } catch is CryptoKitError {
            return ["error": "auth"]
        }
    default:
        throw SealError.op
    }
}

func serve() {
    setvbuf(stdout, nil, _IOLBF, 0)
    while let line = readLine(strippingNewline: true) {
        var out: [String: Any]
        do {
            guard let j = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { throw SealError.op }
            out = try answer(j)
        } catch SealError.field(let k) {
            out = ["error": "bad field \(k)"]
        } catch {
            out = ["error": "bad request"]
        }
        let data = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{\"error\":\"encode\"}".utf8)
        FileHandle.standardOutput.write(data + Data([0x0A]))
    }
}

if CommandLine.arguments.dropFirst().first == "serve" {
    serve()
} else {
    FileHandle.standardError.write(Data("usage: roof-seal serve   (JSON lines on stdin/stdout; see the header of roof-seal.swift)\n".utf8))
    exit(2)
}
