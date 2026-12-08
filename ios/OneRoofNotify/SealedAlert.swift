import CryptoKit
import Foundation
import Security

// LAB-2807 · iPhone 1.1: alerts through the relay carry their real text sealed to this iPhone's device key. Apple and
// the relay see only "One Roof · A session needs you"; this file (compiled into the app and the Notification Service
// Extension) opens it. Box format (helper: roofkeys.seal_box; bridge/README.md § 0.9.0):
//   sealed = b64u(E ‖ ChaChaPoly(k, nonce 0, aad "oneroof/2 push", JSON)), k = HKDF-SHA256(X25519(D, E), E ‖ D, "oneroof/2 push", 32)
// Foundation + CryptoKit + Security only, so ios/Tests/run.sh checks it on the Mac against the helper's Python.

struct SealedAlert: Equatable {
    var title: String
    var body: String
    var sid: String
    var kind: String          // needsYou · finished
    var category: String      // QUESTION · QUESTION_RISKY · "" (finished)
    var mac: String
    var choices: Int?
    var risky: Bool
    var file: String? = nil   // LAB-2830: a file sent with roof-share; a tap opens it

    static let label = Data("oneroof/2 push".utf8)

    /// The alert, or nil when it was not sealed to this key (or is damaged).
    static func open(_ sealed: String, key: Curve25519.KeyAgreement.PrivateKey) -> SealedAlert? {
        guard let raw = unb64u(sealed), raw.count >= 32 + 16 else { return nil }
        let e = raw.prefix(32), ct = raw.dropFirst(32)
        guard let epub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: e),
              let shared = try? key.sharedSecretFromKeyAgreement(with: epub) else { return nil }
        let k = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(e) + key.publicKey.rawRepresentation,
                                               sharedInfo: label, outputByteCount: 32)
        guard let box = try? ChaChaPoly.SealedBox(nonce: try! ChaChaPoly.Nonce(data: Data(count: 12)),
                                                  ciphertext: ct.dropLast(16), tag: ct.suffix(16)),
              let pt = try? ChaChaPoly.open(box, using: k, authenticating: label),
              let j = (try? JSONSerialization.jsonObject(with: pt)) as? [String: Any],
              let title = j["title"] as? String, let sid = j["sid"] as? String else { return nil }
        return SealedAlert(title: title, body: j["body"] as? String ?? "", sid: sid, kind: j["kind"] as? String ?? "needsYou",
                           category: j["category"] as? String ?? "", mac: j["mac"] as? String ?? "",
                           choices: j["choices"] as? Int, risky: j["risky"] as? Bool ?? false, file: j["file"] as? String)
    }

    /// The other direction (the helper does this in Python; the tests check both ends agree).
    static func seal(_ obj: [String: Any], to pub: Data) throws -> String {
        let e = Curve25519.KeyAgreement.PrivateKey()
        let shared = try e.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub))
        let k = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: e.publicKey.rawRepresentation + pub,
                                               sharedInfo: label, outputByteCount: 32)
        let box = try ChaChaPoly.seal(try JSONSerialization.data(withJSONObject: obj), using: k,
                                      nonce: try ChaChaPoly.Nonce(data: Data(count: 12)), authenticating: label)
        return b64u(e.publicKey.rawRepresentation + box.ciphertext + box.tag)
    }

    /// What the extension shows when it can't open the alert (no key yet, a key from before a reinstall).
    static func generic(kind: String?) -> String {
        kind == "finished" ? "A session finished" : kind == "file" ? "A file is ready" : "A session needs you"
    }

    static func b64u(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func unb64u(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        t += String(repeating: "=", count: (4 - t.count % 4) % 4)
        return Data(base64Encoded: t)
    }
}

/// The device key in the Keychain group the app and its Notification Service Extension share
/// (`<team>.io.github.gaurav8936.oneroof.shared`; the team prefix comes from the AppIdentifierPrefix Info.plist key).
enum SharedDeviceKey {
    static let service = "io.github.gaurav8936.oneroof.ios"
    static let account = "device-key"
    static let appGroup = "group.io.github.gaurav8936.oneroof"

    static var accessGroup: String? {
        guard let p = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String, p.hasSuffix(".") else { return nil }
        return p + "io.github.gaurav8936.oneroof.shared"
    }

    private static func query(_ group: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    /// The key from the shared group (the extension), or from any group this process can read (the app).
    static func load(group: String? = accessGroup) -> Curve25519.KeyAgreement.PrivateKey? {
        var q = query(group)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: d)
    }

    /// Stores the key in the shared group (falls back to the app's own group when the entitlement is missing, e.g. an
    /// unsigned build). AfterFirstUnlockThisDeviceOnly: readable by the extension on a locked phone, never in backups.
    @discardableResult
    static func store(_ k: Curve25519.KeyAgreement.PrivateKey) -> Bool {
        for group in [accessGroup, nil] {
            var add = query(group)
            add[kSecValueData as String] = k.rawRepresentation
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let st = SecItemAdd(add as CFDictionary, nil)
            if st == errSecSuccess { return true }
            if st == errSecDuplicateItem { return true }
            if group == nil { return false }
        }
        return false
    }

    /// A key made by 1.0.x keys-mode builds lives in the app's own group: copy it into the shared group once, so the
    /// extension can read it, then remove the old copy.
    static func migrateIfNeeded() {
        guard let group = accessGroup, load(group: group) == nil, let k = load(group: nil) else { return }
        var add = query(group)
        add[kSecValueData as String] = k.rawRepresentation
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess,
              let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              let app = Bundle.main.bundleIdentifier else { return }
        SecItemDelete(query(prefix + app) as CFDictionary)   // the old copy, in the app's own (application-identifier) group
    }

    /// The extension counts alerts it could not open; Settings › Alerts shows the number (App Group defaults).
    static func noteFailure() {
        let d = UserDefaults(suiteName: appGroup)
        d?.set((d?.integer(forKey: "sealedAlertFailures") ?? 0) + 1, forKey: "sealedAlertFailures")
    }
    static var failures: Int { UserDefaults(suiteName: appGroup)?.integer(forKey: "sealedAlertFailures") ?? 0 }
}
