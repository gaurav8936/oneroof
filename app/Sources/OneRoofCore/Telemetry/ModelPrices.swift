import Foundation

/// LAB-2995 · list prices in USD per million tokens, to estimate what a turn cost. Every cost One Roof shows from them
/// is marked an estimate: subscription seats are not billed per token, and prices change. The built-in table holds the
/// Anthropic first-party list prices (checked 2026-12-10 against the Claude API reference, prices dated 2026-09-25);
/// models with no price (Codex, Kimi until the owner adds them) show "no price" and count as $0 in totals, said so.
/// The owner's own prices go in `<telemetry>/prices.json`: `{"gpt-5.3-codex": {"input": 1.25, "output": 10, "cacheRead": 0.125}}`.
public struct ModelPrice: Codable, Equatable, Sendable {
    public var input: Double
    public var output: Double
    public var cacheWrite: Double?
    public var cacheRead: Double?
    public init(input: Double, output: Double, cacheWrite: Double? = nil, cacheRead: Double? = nil) {
        self.input = input; self.output = output; self.cacheWrite = cacheWrite; self.cacheRead = cacheRead
    }
    /// Cost of one usage. Cache writes default to 1.25 × input (5-minute writes), cache reads to 0.1 × input.
    public func cost(_ t: TokenCount) -> Double {
        let fresh: Double = Double(t.input) * input
        let out: Double = Double(t.output) * output
        let write: Double = Double(t.cacheWrite) * (cacheWrite ?? input * 1.25)
        let read: Double = Double(t.cacheRead) * (cacheRead ?? input * 0.1)
        return (fresh + out + write + read) / 1_000_000
    }
}

public struct ModelPrices: Sendable {
    public static let checked = "2026-12-10"
    /// Matched by prefix of the model id (longest prefix wins), so dated ids ("claude-sonnet-4-5-20250929") match.
    public static let builtIn: [String: ModelPrice] = [
        "claude-fable-5": ModelPrice(input: 10, output: 50, cacheRead: 0.25),
        "claude-mythos-5": ModelPrice(input: 10, output: 50, cacheRead: 0.25),
        "claude-opus-5-5": ModelPrice(input: 4, output: 20, cacheRead: 0.20),
        "claude-opus-5": ModelPrice(input: 5, output: 25),
        "claude-opus-4-8": ModelPrice(input: 5, output: 25),
        "claude-opus-4-7": ModelPrice(input: 5, output: 25),
        "claude-opus-4-6": ModelPrice(input: 5, output: 25),
        "claude-opus-4-5": ModelPrice(input: 5, output: 25),
        "claude-sonnet-5-5": ModelPrice(input: 2, output: 10, cacheRead: 0.20),
        "claude-sonnet-5": ModelPrice(input: 2, output: 10),
        "claude-sonnet-4": ModelPrice(input: 3, output: 15),
        "claude-haiku-4-5": ModelPrice(input: 1, output: 5),
    ]

    public var table: [String: ModelPrice]
    public init(table: [String: ModelPrice] = ModelPrices.builtIn) { self.table = table }

    /// The built-in table with the owner's `prices.json` on top.
    public static func load(dir: String) -> ModelPrices {
        var t = builtIn
        if let d = FileManager.default.contents(atPath: dir + "/prices.json"),
           let own = try? JSONDecoder().decode([String: ModelPrice].self, from: d) { t.merge(own) { _, b in b } }
        return ModelPrices(table: t)
    }

    public func price(_ model: String) -> ModelPrice? {
        let m = model.lowercased()
        if let p = table[m] { return p }
        return table.filter { m.hasPrefix($0.key.lowercased()) }.max { $0.key.count < $1.key.count }?.value
    }

    public func cost(model: String, _ t: TokenCount) -> Double? { price(model)?.cost(t) }
}
