import Foundation
@testable import OneRoofCore

/// LAB-2602 · V2 F1 · Graphs for the canvas tests: the three Acme 2015 recipes and a seeded synthetic graph of the
/// size the perf budget names (§ 16: 200 blocks, 300 wires; research § 3.2: 12 frames).
enum CanvasFixtures {
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            var z = state
            z = (z ^ (z >> 33)) &* 0xff51afd7ed558ccd
            return z ^ (z >> 33)
        }
    }

    static func acme(_ name: String) throws -> Graph {
        try RecipeCodec().graph(from: Data(contentsOf: GraphRoundTripTests.recipesDir.appendingPathComponent(name)))
    }
    static var acmeNames: [String] { GraphRoundTripTests.recipeFiles.map(\.lastPathComponent) }
    static func docket() throws -> Graph { try acme("docket-change-to-action.yaml") }

    /// `blocks` blocks in a chain, extra forward wires up to `wires` (10 of them send-backs), `frames` frames over runs of
    /// consecutive blocks. Port names are typed by F0's synonyms so wiring checks run for real.
    static func synthetic(blocks n: Int = 200, wires m: Int = 300, frames f: Int = 12, seed: UInt64 = 2015) -> Graph {
        var rng = Seeded(seed)
        let kinds = BlockKind.allCases
        var bs: [Block] = []
        for i in 0..<n {
            let k = kinds[i % kinds.count]
            bs.append(Block(id: String(format: "b%03d", i), kind: k, typeRef: TypeRef(.role, "r\(i)", inputs: ["changes"], outputs: ["changes"]),
                            label: "block \(i)", sub: "synthetic", tag: i % 7 == 0 ? .mock : nil))
        }
        var ws: [GraphWire] = []
        var seen = Set<String>()
        func add(_ a: Int, _ b: Int, back: Bool) {
            let id = "\(bs[a].id)>\(bs[b].id)"
            guard seen.insert(id).inserted else { return }
            ws.append(GraphWire(id: id, from: PortRef(bs[a].id, "changes"), to: PortRef(bs[b].id, "changes"),
                                when: ws.count % 5 == 0 ? .outputIn("changes", ["material"]) : nil, isSendBack: back))
        }
        for i in 0..<(n - 1) { add(i, i + 1, back: false) }
        var backs = 0
        while ws.count < m {
            if backs < 10 {
                let b = Int.random(in: 0..<(n - 10), using: &rng)
                add(b + Int.random(in: 2...8, using: &rng), b, back: true); backs += 1
            } else {
                let a = Int.random(in: 0..<(n - 7), using: &rng)
                add(a, a + Int.random(in: 2...6, using: &rng), back: false)
            }
        }
        let per = n / f
        let fs = (0..<f).map { i in
            GraphFrame(id: "frame-\(i)", kind: i % 3 == 0 ? .budget : i % 3 == 1 ? .pattern : .lane,
                       members: (i * per..<min(n, (i + 1) * per)).map { bs[$0].id })
        }
        return Graph(blocks: bs, wires: ws, frames: fs)
    }

    /// Where tests write their outputs (gitignored `app/build/test-artifacts/`).
    static var artifacts: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/canvas")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}
