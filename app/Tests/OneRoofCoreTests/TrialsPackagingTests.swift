import XCTest
@testable import OneRoofCore

/// LAB-2668 · `oneroof-trials` (and `oneroof-scenarios`, its old name) ship in the app bundle, the release gate fails a
/// bundle without them, `roof trials` finds the installed one before falling back to SwiftPM, and the Woodpecker
/// `trials` step runs the Acme trials headless. (The step's first green run and its JUnit view need a push: the owner's.)
final class TrialsPackagingTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func text(_ rel: String) throws -> String { try String(contentsOf: Self.repo.appendingPathComponent(rel), encoding: .utf8) }

    func testTheBundleBuildsAndShipsBothNames() throws {
        let bundle = try text("app/scripts/bundle.sh")
        XCTAssertTrue(bundle.contains("for tool in oneroof-trials oneroof-scenarios"))   // 2.2.0 adds oneroof-flashback to the same loop
        XCTAssertTrue(bundle.contains(#"swift build -c "$CONF" --product "$tool""#))
        XCTAssertTrue(bundle.contains(#"cp "$(dirname "$BIN")/$tool" "$APP/Contents/MacOS/$tool""#))
        // package-app refuses a bundle without them (its need list), and the gate checks the built app too.
        let pkg = try text("tools/package-app.sh")
        XCTAssertTrue(pkg.contains("MacOS/roofd MacOS/oneroof-trials MacOS/oneroof-scenarios"))
        // Signing is unchanged: every Mach-O in Contents is signed, the new two included.
        XCTAssertTrue(try text("tools/sign-and-notarize.sh").contains(#"find "$APP/Contents" -type f -perm -u+x ! -path "*/MacOS/OneRoof""#))
        // The product names match Package.swift.
        let manifest = try text("app/Package.swift")
        XCTAssertTrue(manifest.contains(#".executable(name: "oneroof-trials", targets: ["oneroof-trials"])"#))
        XCTAssertTrue(manifest.contains(#".executable(name: "oneroof-scenarios", targets: ["oneroof-scenarios"])"#))
    }

    func testRoofTrialsUsesTheInstalledRunnerBeforeSwiftPM() throws {
        let roof = try text("bin/roof")
        let installed = try XCTUnwrap(roof.range(of: #""/Applications/One Roof.app/Contents/MacOS/oneroof-trials""#))
        let swiftRun = try XCTUnwrap(roof.range(of: #"exec swift run --package-path "$ROOF_HOME/app" oneroof-trials"#))
        XCTAssertLessThan(installed.lowerBound, swiftRun.lowerBound)
    }

    func testTheWoodpeckerTrialsStepRunsAcmeHeadless() throws {
        let ci = try text(".woodpecker/test-mac.yaml")
        XCTAssertTrue(ci.contains("  - name: trials\n"))
        XCTAssertTrue(ci.contains("swift run oneroof-trials run --project ../references/acme-2015 --mode mock --junit ../trials-junit.xml"))
    }

    /// The gate itself: a bundle with both runners passes the check, one without fails it.
    func testReleaseCheckFailsABundleWithoutTheRunner() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("trials-pkg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let app = tmp.appendingPathComponent("One Roof.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        // Any small Mach-O stands in for the executables (the check reads the file type, not what it does).
        for name in ["OneRoof", "oneroof-trials", "oneroof-scenarios"] {
            try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent(name).path)
        }
        func gate() throws -> (Int32, String) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [Self.repo.appendingPathComponent("tools/release-check.sh").path, "--app", tmp.appendingPathComponent("One Roof.app").path]
            let out = Pipe(); p.standardOutput = out; p.standardError = out
            try p.run(); p.waitUntilExit()
            return (p.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        let (_, ok) = try gate()
        XCTAssertTrue(ok.contains("ok   oneroof-trials in the bundle"), ok)
        XCTAssertTrue(ok.contains("ok   oneroof-scenarios in the bundle"), ok)
        try FileManager.default.removeItem(at: app.appendingPathComponent("oneroof-trials"))
        let (code, missing) = try gate()
        XCTAssertNotEqual(code, 0)
        XCTAssertTrue(missing.contains("FAIL oneroof-trials missing from Contents/MacOS"), missing)
    }
}
