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

    /// `saved` plus one connection per provider that has an Evals key and no saved connection. Stable ids (one per
    /// provider) so a session started on one finds it again after a restart.
    public static func adopt(saved: [HostedConnection], evalsKeyFiles: [HostedProvider: String]) -> [HostedConnection] {
        var out = saved
        for p in HostedProvider.allCases {
            guard let kf = evalsKeyFiles[p], !saved.contains(where: { $0.provider == p }),
                  let m = p.verifiedModels.sorted(by: { $0.inputPerMillion < $1.inputPerMillion }).first else { continue }
            var c = HostedConnection(id: stableId(p), name: "\(p.displayName) · Evals key", provider: p, model: m.id, keyFile: kf)
            c.inputPerMillion = m.inputPerMillion; c.outputPerMillion = m.outputPerMillion; c.priceSource = m.priceSource
            out.append(c)
        }
        return out
    }

    public static func stableId(_ p: HostedProvider) -> String {
        switch p {
        case .together: return "0E1D0A00-0058-4000-8000-000000000001"
        case .fireworks: return "0E1D0A00-0058-4000-8000-000000000002"
        case .openrouter: return "0E1D0A00-0058-4000-8000-000000000003"
        }
    }

    /// The runtime in its default place (Settings › Hosted's defaults), when it is installed there and none is saved.
    public static func defaultRuntime(appSupport: String, kit: String, isExecutable: (String) -> Bool) -> HostedRuntimeConfiguration? {
        let base = appSupport + "/HostedRuntime"
        let python = base + "/python/bin/python3", opencode = base + "/bin/opencode", goose = base + "/bin/goose"
        guard isExecutable(python), isExecutable(opencode) || isExecutable(goose), kit.hasPrefix("/") else { return nil }
        var native: [String: String] = [:]
        if isExecutable(opencode) { native["opencode"] = opencode }
        if isExecutable(goose) { native["goose"] = goose }
        return HostedRuntimeConfiguration(pythonExecutable: python, kitDirectory: kit, nativeExecutables: native,
                                          storageDirectory: base + "/private")
    }
}
