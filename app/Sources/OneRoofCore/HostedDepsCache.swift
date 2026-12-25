import Foundation

/// ONR-141 (owner 2026-12-17: "ensure that the session starts OpenCode right away"). Every hosted run gets its own fresh,
/// private home, and on its first start OpenCode installs its plugin package (@opencode-ai/plugin, pinned to its own
/// version, about 62 MB) into that home: measured 55.8 s cold against 0.7 s with the package already there.
///
/// One Roof builds that package ONCE per OpenCode version, in a seed home no agent ever runs in (OpenCode itself does
/// the install, so the tree is exactly the one it would build), keeps it read-only, and clones it (APFS copy-on-write,
/// instant) into each new run's home. A run can never write into the cache, so one run cannot change what the next one
/// loads. Anything unexpected (no cache yet, a different package.json) leaves the run as it is: OpenCode installs as before.
public enum HostedDepsCache {
    /// The package OpenCode installs into `~/.config/opencode` for `version`.
    public static func packageJSON(version: String) -> Data {
        Data("{\n  \"dependencies\": {\n    \"@opencode-ai/plugin\": \"\(version)\"\n  }\n}".utf8)
    }

    /// `<storage>/opencode-deps/<version>`: `package.json`, `package-lock.json` and `node_modules` (read-only).
    public static func cacheDirectory(storage: String, version: String) -> String {
        (storage as NSString).appendingPathComponent("opencode-deps/\(sanitized(version))")
    }

    public static func isReady(_ cache: String, fm: FileManager = .default) -> Bool {
        fm.fileExists(atPath: cache + "/node_modules/@opencode-ai/plugin/package.json") && fm.fileExists(atPath: cache + "/package.json")
    }

    /// Same dependencies? Compared as JSON, so formatting never matters.
    public static func samePackage(_ a: Data?, _ b: Data?) -> Bool {
        guard let a, let b, let x = try? JSONSerialization.jsonObject(with: a) as? [String: Any],
              let y = try? JSONSerialization.jsonObject(with: b) as? [String: Any] else { return false }
        return NSDictionary(dictionary: x["dependencies"] as? [String: Any] ?? [:])
            .isEqual(to: y["dependencies"] as? [String: Any] ?? [:])
    }

    /// Clone the cached package into a run's home that has local plugins (One Roof's) and no packages yet. OpenCode
    /// writes package.json itself when it installs, so a fresh run home has none; one it already has must match.
    /// Returns true when it was cloned.
    @discardableResult
    public static func apply(cache: String, home: String, fm: FileManager = .default,
                             clone: (String, String) -> Bool = HostedDepsCache.cloneTree) -> Bool {
        let config = (home as NSString).appendingPathComponent(".config/opencode")
        let existing = fm.contents(atPath: config + "/package.json")
        guard isReady(cache, fm: fm), fm.fileExists(atPath: config + "/plugins"),
              existing == nil || samePackage(existing, fm.contents(atPath: cache + "/package.json")),
              !fm.fileExists(atPath: config + "/node_modules") else { return false }
        // Review (Codex, 2026-12-17, rounds 1–2): nothing is published until every file is staged, checked and made
        // writable; then the manifests move in, node_modules last (OpenCode takes node_modules as "installed"). Any
        // failure removes only what this call added, so a later run can try again.
        let stage = config + "/.onr141-" + UUID().uuidString
        func cleanUp(_ placed: [String]) {
            _ = makeWritable(stage, fm: fm); try? fm.removeItem(atPath: stage)
            for f in placed { try? fm.removeItem(atPath: config + "/" + f) }
        }
        do { try fm.createDirectory(atPath: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        catch { return false }
        var manifests: [String] = []
        if existing == nil { manifests.append("package.json") }
        if fm.fileExists(atPath: cache + "/package-lock.json"), !fm.fileExists(atPath: config + "/package-lock.json") {
            manifests.append("package-lock.json")
        }
        guard clone(cache + "/node_modules", stage + "/node_modules"),
              fm.fileExists(atPath: stage + "/node_modules/@opencode-ai/plugin/package.json") else { cleanUp([]); return false }
        for f in manifests {
            guard clone(cache + "/" + f, stage + "/" + f), fm.fileExists(atPath: stage + "/" + f) else { cleanUp([]); return false }
        }
        // The run's own copy is its own (writable); the cache stays read-only.
        guard makeWritable(stage, fm: fm) else { cleanUp([]); return false }
        var placed: [String] = []
        for f in manifests {
            do { try fm.moveItem(atPath: stage + "/" + f, toPath: config + "/" + f); placed.append(f) }
            catch { cleanUp(placed); return false }
        }
        do { try fm.moveItem(atPath: stage + "/node_modules", toPath: config + "/node_modules") }
        catch { cleanUp(placed); return false }
        try? fm.removeItem(atPath: stage)
        return true
    }

    /// Build the cache once (blocking, minutes at most; call off the main thread). `run` starts OpenCode in the seed
    /// home so it installs the package itself. Returns true when the cache is ready.
    @discardableResult
    public static func seedIfNeeded(storage: String, version: String, opencode: String, fm: FileManager = .default,
                                    run: (String, [String], String, [String: String]) -> Int32 = { HostedDepsCache.runProcess($0, $1, $2, $3) }) -> Bool {
        let cache = cacheDirectory(storage: storage, version: version)
        if isReady(cache, fm: fm) { return true }
        guard fm.isExecutableFile(atPath: opencode) else { return false }
        let seed = cache + ".seed-" + UUID().uuidString
        let config = seed + "/home/.config/opencode"
        do {
            try fm.createDirectory(atPath: config, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(atPath: seed + "/work", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // A local plugin is what makes OpenCode install its plugin package (One Roof's run homes carry two).
            try fm.createDirectory(atPath: config + "/plugins", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data("export const Seed = async () => ({})\n".utf8).write(to: URL(fileURLWithPath: config + "/plugins/seed.js"))
        } catch { try? fm.removeItem(atPath: seed); return false }
        let home = seed + "/home"
        let env = ["HOME": home, "XDG_CONFIG_HOME": home + "/.config", "XDG_DATA_HOME": home + "/.local/share",
                   "XDG_CACHE_HOME": home + "/.cache", "XDG_STATE_HOME": home + "/.local/state",
                   "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]
        let status = run(opencode, ["debug", "config"], seed + "/work", env)
        defer { try? fm.removeItem(atPath: seed) }
        guard status == 0, fm.fileExists(atPath: config + "/node_modules/@opencode-ai/plugin/package.json") else { return false }
        let staging = cache + ".staging-" + UUID().uuidString
        do {
            try fm.createDirectory(atPath: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.moveItem(atPath: config + "/node_modules", toPath: staging + "/node_modules")
            try fm.copyItem(atPath: config + "/package.json", toPath: staging + "/package.json")
            if fm.fileExists(atPath: config + "/package-lock.json") { try fm.copyItem(atPath: config + "/package-lock.json", toPath: staging + "/package-lock.json") }
            makeReadOnly(staging, fm: fm)
            try? fm.createDirectory(atPath: (cache as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try fm.moveItem(atPath: staging, toPath: cache)   // atomic: a half-built cache is never seen
        } catch { makeWritable(staging, fm: fm); try? fm.removeItem(atPath: staging); return isReady(cache, fm: fm) }
        return isReady(cache, fm: fm)
    }

    /// The version `opencode --version` prints (e.g. "1.19.5"), or nil.
    public static func version(of opencode: String) -> String? {
        let p = Process(); let out = Pipe()
        p.executableURL = URL(fileURLWithPath: opencode); p.arguments = ["--version"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 && s.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil ? s : nil
    }

    // MARK: helpers

    static func sanitized(_ v: String) -> String { v.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression) }

    /// APFS clone (`cp -cR`): instant and takes no extra space until a file changes.
    public static func cloneTree(_ from: String, _ to: String) -> Bool {
        runProcess("/bin/cp", ["-cR", from, to], (to as NSString).deletingLastPathComponent, [:]) == 0
    }

    public static func runProcess(_ exe: String, _ args: [String], _ cwd: String, _ env: [String: String],
                                  timeout: TimeInterval = 300) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        if !env.isEmpty { p.environment = env }
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        // Review R2 (Codex): completion-driven, not 200 ms polling (each of several short steps lost up to 200 ms).
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return -1 }
        if done.wait(timeout: .now() + timeout) == .timedOut { p.terminate(); return -1 }
        return p.terminationStatus
    }

    static func makeReadOnly(_ path: String, fm: FileManager) { _ = runProcess("/bin/chmod", ["-R", "a-w", path], "/", [:]) }
    @discardableResult
    static func makeWritable(_ path: String, fm: FileManager) -> Bool { runProcess("/bin/chmod", ["-R", "u+w", path], "/", [:]) == 0 }
}
