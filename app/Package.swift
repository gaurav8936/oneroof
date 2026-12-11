// swift-tools-version:6.0
// One Roof — native Mac command center for the agent fleet.
// Build: scripts/build-ghosttykit.sh once, then scripts/bundle.sh → build/One Roof.app
import PackageDescription
import Foundation

// CI has no libghostty build (Vendor/ is gitignored, 135 MB): there only OneRoofCore and its tests build.
let hasGhostty = FileManager.default.fileExists(atPath: Context.packageDirectory + "/Vendor/GhosttyKit.xcframework")
// roofd (LAB-ROOFD) needs RoofVT, built by roofd/build-roofvt.sh from the same Ghostty source.
let hasRoofVT = FileManager.default.fileExists(atPath: Context.packageDirectory + "/Vendor/RoofVT.xcframework")

let package = Package(
    name: "OneRoof",
    platforms: [.macOS(.v14)],
    products: (hasGhostty ? [.executable(name: "OneRoof", targets: ["OneRoof"])] : [])
        + (hasRoofVT ? [.executable(name: "roofd", targets: ["roofd"])] : [])
        + [.executable(name: "oneroof-trials", targets: ["oneroof-trials"]),
           .executable(name: "oneroof-scenarios", targets: ["oneroof-scenarios"]),
           .executable(name: "oneroof-new-system", targets: ["oneroof-new-system"]),
           .executable(name: "oneroof-harness", targets: ["oneroof-harness"]),
           .executable(name: "oneroof-flashback", targets: ["oneroof-flashback"])],
    targets: (hasGhostty ? appTargets : []) + (hasRoofVT ? roofdTargets : []) + [
        // Pure Swift: sessions, roofd client, account probe, store, grouping, schedules, themes. Unit-tested.
        .target(
            name: "OneRoofCore",
            // Scenarios H3 (LAB-2556): the JSON schemas are read from disk (bundled by scripts/bundle.sh as
            // Contents/Resources/schemas, else the checkout), not compiled in.
            exclude: ["Resources"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),

        // LAB-ONEROOF-STUDIO Scenarios H2, renamed in Trials T0c (D88): the headless Trials runner (`roof trials`),
        // OneRoofCore only, so it builds and runs in CI without libghostty.
        .executableTarget(
            name: "oneroof-trials",
            dependencies: ["OneRoofCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The old name, a thin forwarder to the same TrialsCLI until Trials M3 (D88).
        .executableTarget(
            name: "oneroof-scenarios",
            dependencies: ["OneRoofCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .testTarget(
            name: "OneRoofCoreTests",
            dependencies: ["OneRoofCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // LAB-2604 · V2 F2: `oneroof-check <project> [--json]`, the canvas checks (R0, C1–C17) headless for CI and the
        // Harness. Its own executable (`oneroof-trials` and `bin/roof` are the Trials runner's); OneRoofCore only, so it builds in CI.
        .executableTarget(
            name: "oneroof-check",
            dependencies: ["OneRoofCore"],
            path: "Sources/oneroof-check",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // LAB-2526 · V2 F8: `oneroof-new-system` (`roof new-system`), New system headless: six answers → the first graph,
        // and with --out the system folder Create project writes. OneRoofCore only.
        .executableTarget(
            name: "oneroof-new-system",
            dependencies: ["OneRoofCore"],
            path: "Sources/oneroof-new-system",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // LAB-2639 · V2 F9 batch 3: `oneroof-harness <project> …`, the Harness hooks headless (open, edit, check, rehearse,
        // request, exam, package, end-to-end; templates; Warp blueprint import), JSON at every step. OneRoofCore only.
        .executableTarget(
            name: "oneroof-harness",
            dependencies: ["OneRoofCore"],
            path: "Sources/oneroof-harness",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // LAB-2955 · `oneroof-flashback`: the Flashback nightly digest, headless (the flashback-nightly loop runs it). OneRoofCore only.
        .executableTarget(
            name: "oneroof-flashback",
            dependencies: ["OneRoofCore"],
            path: "Sources/oneroof-flashback",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // LAB-ONEROOF-STUDIO V2 F1: the block-and-wire workbench (SwiftUI, no Ghostty), so its views build and are
        // snapshot-tested in CI too. The app links it.
        .target(
            name: "OneRoofWorkbench",
            dependencies: ["OneRoofCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "OneRoofWorkbenchTests",
            dependencies: ["OneRoofWorkbench", "OneRoofCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

var appTargets: [Target] {
    [
        // libghostty, built from Ghostty v1.3.1 by scripts/build-ghosttykit.sh (MIT).
        .binaryTarget(name: "GhosttyKit", path: "Vendor/GhosttyKit.xcframework"),

        // The app: window, three panels, libghostty terminal surfaces.
        .executableTarget(
            name: "OneRoof",
            dependencies: ["OneRoofCore", "OneRoofWorkbench", "GhosttyKit"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("IOSurface"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedLibrary("c++"),
            ]
        ),
    ]
}

var roofdTargets: [Target] {
    [
        // Ghostty's VT core as a headless terminal per session (Zig shim, MIT).
        .binaryTarget(name: "RoofVT", path: "Vendor/RoofVT.xcframework"),
        // fork/setsid/TIOCSCTTY/execve: the part Swift must not do itself.
        .target(name: "CRoofSpawn", path: "roofd/Sources/CRoofSpawn"),
        // The session manager: daemon, per-session holders, attach client.
        .executableTarget(
            name: "roofd",
            dependencies: ["RoofVT", "CRoofSpawn", "OneRoofCore"],
            path: "roofd/Sources/roofd",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("c++")]
        ),
        // Framing, idempotent create, redraw-before-output ordering, against a real daemon in a temp folder.
        .testTarget(
            name: "RoofdTests",
            dependencies: ["roofd"],
            path: "roofd/Tests/RoofdTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
}
