import XCTest
@testable import OneRoofCore

/// ONR-141 (owner 2026-12-17): an OpenCode session starts at once: its plugin package comes from a read-only cache
/// built once per version, cloned into each run's own home.
final class HostedDepsCacheTests: XCTestCase {
    let fm = FileManager.default
    var root = ""
    override func setUp() { root = NSTemporaryDirectory() + "onr141-\(UUID().uuidString)"; try? fm.createDirectory(atPath: root, withIntermediateDirectories: true) }
    override func tearDown() { _ = HostedDepsCache.runProcess("/bin/chmod", ["-R", "u+w", root], "/", [:]); try? fm.removeItem(atPath: root) }

    private func fakeCache(_ version: String) -> String {
        let c = HostedDepsCache.cacheDirectory(storage: root, version: version)
        try? fm.createDirectory(atPath: c + "/node_modules/@opencode-ai/plugin", withIntermediateDirectories: true)
        fm.createFile(atPath: c + "/node_modules/@opencode-ai/plugin/package.json", contents: Data("{}".utf8))
        try? HostedDepsCache.packageJSON(version: version).write(to: URL(fileURLWithPath: c + "/package.json"))
        return c
    }
    private func runHome(_ version: String) -> String {
        let h = root + "/run/home"
        try? fm.createDirectory(atPath: h + "/.config/opencode/plugins", withIntermediateDirectories: true)
        try? Data("{\"dependencies\":{\"@opencode-ai/plugin\":\"\(version)\"}}".utf8).write(to: URL(fileURLWithPath: h + "/.config/opencode/package.json"))
        return h
    }

    func test_ONR141_apply_clonesWhenThePackageMatches() {
        let c = fakeCache("1.19.5"), h = runHome("1.19.5")
        XCTAssertTrue(HostedDepsCache.apply(cache: c, home: h))
        XCTAssertTrue(fm.fileExists(atPath: h + "/.config/opencode/node_modules/@opencode-ai/plugin/package.json"))
        XCTAssertTrue(fm.isWritableFile(atPath: h + "/.config/opencode/node_modules/@opencode-ai/plugin/package.json"), "the run's copy is its own")
        XCTAssertFalse(HostedDepsCache.apply(cache: c, home: h), "never over an existing node_modules")
    }

    func test_ONR141_apply_freshRunHomeWithoutPackageJSON_getsOpenCodesFiles() {
        let c = fakeCache("1.19.5"); let h = root + "/fresh/home"
        try? fm.createDirectory(atPath: h + "/.config/opencode/plugins", withIntermediateDirectories: true)
        XCTAssertTrue(HostedDepsCache.apply(cache: c, home: h))
        XCTAssertTrue(HostedDepsCache.samePackage(fm.contents(atPath: h + "/.config/opencode/package.json"), HostedDepsCache.packageJSON(version: "1.19.5")))
        XCTAssertFalse(HostedDepsCache.apply(cache: c, home: root + "/noplugins"), "no local plugins: OpenCode installs nothing, nothing to clone")
    }

    func test_ONR141_apply_leavesARunAloneWhenThePackageDiffersOrNoCache() {
        let h = runHome("1.20.0")
        XCTAssertFalse(HostedDepsCache.apply(cache: fakeCache("1.19.5"), home: h))
        XCTAssertFalse(HostedDepsCache.apply(cache: root + "/none", home: runHome("1.19.5")))
        XCTAssertFalse(fm.fileExists(atPath: h + "/.config/opencode/node_modules"))
    }

    func test_ONR141_aCloneThatFailsHalfwayLeavesNothingBehind() {
        let c = fakeCache("1.19.5"), h = runHome("1.19.5")
        let failing: (String, String) -> Bool = { _, to in
            try? FileManager.default.createDirectory(atPath: to + "/partial", withIntermediateDirectories: true)
            return false
        }
        XCTAssertFalse(HostedDepsCache.apply(cache: c, home: h, clone: failing))
        let left = (try? fm.contentsOfDirectory(atPath: h + "/.config/opencode")) ?? []
        XCTAssertFalse(left.contains("node_modules"), "OpenCode installs it itself, as before")
        XCTAssertFalse(left.contains { $0.hasPrefix(".onr141-") }, "no staging folder left: \(left)")
    }

    // Review R2 (Codex): node_modules cloned fine, then a manifest copy fails: nothing is published, files that were
    // there stay as they were, and a retry succeeds.
    func test_ONR141_aFailedManifestCopyPublishesNothing_andARetrySucceeds() throws {
        let c = fakeCache("1.19.5"); let h = root + "/fresh/home"; let cfg = h + "/.config/opencode"
        try fm.createDirectory(atPath: cfg + "/plugins", withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: URL(fileURLWithPath: cfg + "/plugins/p.js"))
        let failManifest: (String, String) -> Bool = { from, to in
            from.hasSuffix("package.json") && !from.contains("node_modules") ? false : HostedDepsCache.cloneTree(from, to)
        }
        XCTAssertFalse(HostedDepsCache.apply(cache: c, home: h, clone: failManifest))
        let left = try fm.contentsOfDirectory(atPath: cfg).sorted()
        XCTAssertEqual(left, ["plugins"], "no node_modules, no manifest, no staging folder: \(left)")
        XCTAssertEqual(fm.contents(atPath: cfg + "/plugins/p.js"), Data("mine".utf8), "existing files untouched")
        XCTAssertTrue(HostedDepsCache.apply(cache: c, home: h), "a retry succeeds")
        XCTAssertTrue(fm.fileExists(atPath: cfg + "/node_modules/@opencode-ai/plugin/package.json"))
        XCTAssertTrue(fm.fileExists(atPath: cfg + "/package.json"))
    }

    func test_ONR141_samePackage_ignoresFormatting() {
        XCTAssertTrue(HostedDepsCache.samePackage(HostedDepsCache.packageJSON(version: "1.19.5"),
                                                  Data("{\"dependencies\":{\"@opencode-ai/plugin\":\"1.19.5\"}}".utf8)))
        XCTAssertFalse(HostedDepsCache.samePackage(HostedDepsCache.packageJSON(version: "1.19.5"), HostedDepsCache.packageJSON(version: "1.19.6")))
        XCTAssertFalse(HostedDepsCache.samePackage(nil, Data()))
    }

    func test_ONR141_seed_buildsAReadOnlyCacheThroughOpenCodeItself() {
        // A stand-in "opencode" that installs the package the way the real one does (node_modules next to package.json).
        let stub = root + "/opencode"
        try? "#!/bin/sh\nd=\"$XDG_CONFIG_HOME/opencode\"; [ -d \"$d/plugins\" ] || exit 3; mkdir -p \"$d/node_modules/@opencode-ai/plugin\" && echo '{}' > \"$d/node_modules/@opencode-ai/plugin/package.json\" && echo '{\"dependencies\":{\"@opencode-ai/plugin\":\"1.19.5\"}}' > \"$d/package.json\"\n"
            .write(toFile: stub, atomically: true, encoding: .utf8)
        _ = HostedDepsCache.runProcess("/bin/chmod", ["+x", stub], "/", [:])
        XCTAssertTrue(HostedDepsCache.seedIfNeeded(storage: root, version: "1.19.5", opencode: stub))
        let c = HostedDepsCache.cacheDirectory(storage: root, version: "1.19.5")
        XCTAssertTrue(HostedDepsCache.isReady(c))
        XCTAssertFalse(fm.isWritableFile(atPath: c + "/node_modules/@opencode-ai/plugin/package.json"), "the cache is read-only")
        XCTAssertFalse((try? fm.contentsOfDirectory(atPath: (c as NSString).deletingLastPathComponent))?.contains { $0.contains(".seed-") || $0.contains(".staging-") } ?? true, "no seed left behind")
        XCTAssertTrue(HostedDepsCache.seedIfNeeded(storage: root, version: "1.19.5", opencode: "/nonexistent"), "ready: nothing to do")
    }
}

/// ONR-141 against the real OpenCode (opt-in: ONR141_REAL=<path to opencode>). Builds the cache, clones it into a fresh
/// run home, and checks OpenCode starts from that home in a few seconds.
final class HostedDepsCacheRealTests: XCTestCase {
    func test_ONR141_real_cacheMakesOpenCodeStartFast() throws {
        guard let oc = ProcessInfo.processInfo.environment["ONR141_REAL"] else { throw XCTSkip("set ONR141_REAL to the opencode binary") }
        let root = NSTemporaryDirectory() + "onr141r-\(UUID().uuidString)"
        defer { _ = HostedDepsCache.runProcess("/bin/chmod", ["-R", "u+w", root], "/", [:]); try? FileManager.default.removeItem(atPath: root) }
        let v = try XCTUnwrap(HostedDepsCache.version(of: oc))
        XCTAssertTrue(HostedDepsCache.seedIfNeeded(storage: root, version: v, opencode: oc))
        let home = root + "/run/home"
        // A fresh run home as One Roof prepares it: local plugins, no package.json, no node_modules.
        try FileManager.default.createDirectory(atPath: home + "/.config/opencode/plugins", withIntermediateDirectories: true)
        try Data("export const P = async () => ({})\n".utf8).write(to: URL(fileURLWithPath: home + "/.config/opencode/plugins/p.js"))
        // Review R2 (Codex): measured from before the copy through OpenCode's start, against the 1 s goal.
        let t0 = Date()
        XCTAssertTrue(HostedDepsCache.apply(cache: HostedDepsCache.cacheDirectory(storage: root, version: v), home: home))
        let env = ["HOME": home, "XDG_CONFIG_HOME": home + "/.config", "XDG_DATA_HOME": home + "/.local/share",
                   "XDG_CACHE_HOME": home + "/.cache", "XDG_STATE_HOME": home + "/.local/state", "PATH": "/opt/homebrew/bin:/usr/bin:/bin"]
        try FileManager.default.createDirectory(atPath: root + "/work", withIntermediateDirectories: true)
        XCTAssertEqual(HostedDepsCache.runProcess(oc, ["debug", "config"], root + "/work", env), 0)
        let secs = Date().timeIntervalSince(t0)
        print("ONR-141 real: copy + opencode \(v) start from the cloned home in \(String(format: "%.2f", secs)) s")
        XCTAssertLessThan(secs, 2, "the goal is about 1 s; 2 s leaves room for a busy machine")
    }
}
