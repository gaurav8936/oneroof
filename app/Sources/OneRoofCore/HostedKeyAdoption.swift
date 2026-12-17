import Foundation

/// ONR-58 · One key store. Evals › Setup already holds a key file per provider (`evals/providers.json`); New Session
/// read only Settings › Seats & accounts' hosted connections, so with keys saved in Evals it said "No API connection
/// saved". At launch, a provider with an Evals key and no saved connection gets one that points at the same key file.
/// Nothing is copied: the connection references the file, as a hand-made one does.
public enum HostedKeyAdoption {
    /// `providers.json` → provider → key file (absolute or ~/). Only the open-weight providers New Session routes to.
    public static func evalsKeyFiles(_ data: Data?) -> [HostedProvider: String] {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [HostedProvider: String] = [:]
        for p in HostedProvider.allCases {
            if let e = obj[p.rawValue] as? [String: Any], let kf = e["key_file"] as? String,
               kf.hasPrefix("/") || kf.hasPrefix("~/") { out[p] = kf }
        }
        return out
    }

    /// ONR-78 review R1 #1 · every key file Evals › Setup names (any provider, not only the hosted three), so a hosted
    /// session can keep all of the owner's credential folders off limits.
    public static func allKeyFiles(_ data: Data?) -> [String] {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return obj.keys.sorted().compactMap { k in
            guard let kf = (obj[k] as? [String: Any])?["key_file"] as? String, kf.hasPrefix("/") || kf.hasPrefix("~/") else { return nil }
            return kf
        }
    }

    /// Where Evals › Setup keeps `providers.json` (ONEROOF_EVALS_DIR overrides it, for tests).
    public static var evalsDirectory: String {
        ProcessInfo.processInfo.environment["ONEROOF_EVALS_DIR"] ?? NSHomeDirectory() + "/Library/Application Support/One Roof/evals"
    }

    /// ONR-78 review R2 #1 · every key file One Roof knows (these connections' and every Evals provider's), for both
    /// launch paths (New Session and hosted loops), so each credential folder stays off limits whichever path starts it.
    public static func knownKeyFiles(connections: [HostedConnection], evalsDirectory: String = HostedKeyAdoption.evalsDirectory) -> [String] {
        var out: [String] = []
        for k in connections.map(\.keyFile) + allKeyFiles(FileManager.default.contents(atPath: evalsDirectory + "/providers.json"))
        where !k.isEmpty && !out.contains(k) { out.append(k) }
        return out
    }

    /// `saved` plus one connection per provider that has an Evals key and no saved connection. Stable ids (one per
    /// provider) so a session started on one finds it again after a restart.
    public static func adopt(saved: [HostedConnection], evalsKeyFiles: [HostedProvider: String]) -> [HostedConnection] {
        var out = saved.map(refreshed)
        for p in HostedProvider.allCases {
            guard let kf = evalsKeyFiles[p], !saved.contains(where: { $0.provider == p }),
                  let m = p.verifiedModels.sorted(by: { $0.inputPerMillion < $1.inputPerMillion }).first else { continue }
            var c = HostedConnection(id: stableId(p), name: adoptedName(p), provider: p, model: m.id, keyFile: kf)
            c.inputPerMillion = m.inputPerMillion; c.outputPerMillion = m.outputPerMillion; c.priceSource = m.priceSource
            out.append(c)
        }
        return out
    }

    /// ONR-79 review R1 #1 · a connection One Roof adopted (its stable id) follows the verified catalogue: when the
    /// catalogue's prices change, so do its prices (its id, key, ceilings and ledger stay); when its own model is no
    /// longer offered, it moves to the provider's cheapest verified model. A connection the owner made is left alone.
    public static func refreshed(_ c: HostedConnection) -> HostedConnection {
        guard c.id == stableId(c.provider), c.ownerEdited != true else { return c }
        // Review R3: saved before `ownerEdited` existed — follow the catalogue only while it still looks exactly as One
        // Roof adopted it (its default name, no price date of its own, a catalogue model); anything else may be the
        // owner's edit and is kept.
        if c.ownerEdited == nil {
            let catalogueModel = c.provider.verifiedModel(c.model) != nil || HostedModel.notOffered[c.model] != nil
            guard c.name == adoptedName(c.provider), c.priceChecked.isEmpty, catalogueModel else { return c }
        }
        var out = c
        if c.provider.verifiedModel(c.model) == nil,
           let m = c.provider.verifiedModels.sorted(by: { $0.inputPerMillion < $1.inputPerMillion }).first { out.model = m.id }
        guard let m = c.provider.verifiedModel(out.model) else { return out }
        out.inputPerMillion = m.inputPerMillion; out.outputPerMillion = m.outputPerMillion; out.priceSource = m.priceSource
        return out
    }

    public static func adoptedName(_ p: HostedProvider) -> String { "\(p.displayName) · Evals key" }

    public static func stableId(_ p: HostedProvider) -> String {
        switch p {
        case .together: return "0E1D0A00-0058-4000-8000-000000000001"
        case .fireworks: return "0E1D0A00-0058-4000-8000-000000000002"
        case .openrouter: return "0E1D0A00-0058-4000-8000-000000000003"
        }
    }

    /// ONR-78 · a kit folder the hosted launcher can run from: it holds the Python package's `ae/hostedsession.py`.
    public static func hasLauncher(_ kit: String) -> Bool {
        FileManager.default.fileExists(atPath: kit + "/ae/hostedsession.py")
    }

    /// ONR-78 · a saved runtime whose kit has no launcher (ONR-58 saved the bundled deck before the deck carried `ae/`)
    /// moves to `kit` when that one has it; nil when nothing needs to change or nothing better is there.
    public static func repaired(_ r: HostedRuntimeConfiguration, kit: String?,
                                hasLauncher: (String) -> Bool = HostedKeyAdoption.hasLauncher) -> HostedRuntimeConfiguration? {
        guard !hasLauncher(r.kitDirectory), let kit, kit.hasPrefix("/"), kit != r.kitDirectory, hasLauncher(kit) else { return nil }
        var out = r; out.kitDirectory = kit
        return out
    }

    /// The runtime in its default place (Settings › Hosted's defaults), when it is installed there and none is saved.
    /// ONR-78 review R1 #2: only with a kit that holds the launcher; an older deck without it adopts nothing.
    public static func defaultRuntime(appSupport: String, kit: String, isExecutable: (String) -> Bool,
                                      hasLauncher: (String) -> Bool = HostedKeyAdoption.hasLauncher) -> HostedRuntimeConfiguration? {
        let base = appSupport + "/HostedRuntime"
        let python = base + "/python/bin/python3", opencode = base + "/bin/opencode", goose = base + "/bin/goose"
        guard isExecutable(python), isExecutable(opencode) || isExecutable(goose), kit.hasPrefix("/"), hasLauncher(kit) else { return nil }
        var native: [String: String] = [:]
        if isExecutable(opencode) { native["opencode"] = opencode }
        if isExecutable(goose) { native["goose"] = goose }
        return HostedRuntimeConfiguration(pythonExecutable: python, kitDirectory: kit, nativeExecutables: native,
                                          storageDirectory: base + "/private")
    }
}
