import Foundation

// LAB-2626 · V2 F6 · The first rung of Train's method ladder (§ 11.6, D40): a classic model trained on this Mac's CPU in
// seconds. It learns the matcher's three-way pair label (equivalent / material / unrelated) from the project's own
// dataset `matcher-pairs-acme-2015` (the recorded cross-encoder's answers on every candidate pair of the 12 dockets:
// distillation, as `train/datasets.yaml` says), using nine exact features of a provision pair and a softmax regression
// with plain gradient descent. No dependency, no GPU, no network, no money.
//
// It is honest about what it is: a small classic model, not the int8 cross-encoder. Its exam is agreement with the
// teacher's label on dockets it never saw (the held-out kinds, NERC), with the Wilson interval. The registry gets the
// weights file; the emulator plays it through a command slot (`predict.py`, standard-library Python 3, one JSON pair on
// stdin, one JSON score on stdout), the slot contract every plug-in uses.

public struct MatcherPair: Equatable, Sendable {
    public var docket: String
    public var old: String
    public var new: String
    /// The teacher's label: equivalent, material, unrelated.
    public var label: String
    public init(docket: String, old: String, new: String, label: String) { self.docket = docket; self.old = old; self.new = new; self.label = label }
}

public enum MatcherFeatures {
    public static let names = ["token_jaccard", "trigram_jaccard", "numbers_equal", "number_jaccard", "length_ratio",
                               "modal_change", "negation_change", "same_first_words", "bias"]
    public static let labels = ["equivalent", "material", "unrelated"]

    static func tokens(_ s: String) -> [String] {
        s.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "%") }.map(String.init).filter { !$0.isEmpty }
    }

    static func numbers(_ s: String) -> Set<String> {
        Set(tokens(s).filter { $0.contains(where: \.isNumber) }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) })
    }

    static func trigrams(_ s: String) -> Set<String> {
        let c = Array(s.lowercased().filter { !$0.isWhitespace })
        guard c.count >= 3 else { return [String(c)] }
        return Set((0...(c.count - 3)).map { String(c[$0..<($0 + 3)]) })
    }

    static func jaccard<T: Hashable>(_ a: Set<T>, _ b: Set<T>) -> Double {
        let u = a.union(b).count
        return u == 0 ? 1 : Double(a.intersection(b).count) / Double(u)
    }

    static let modals: Set<String> = ["shall", "must", "may", "should", "will", "required", "prohibited"]
    static let negations: Set<String> = ["not", "no", "never", "except", "unless", "without"]

    /// The nine features (the same code is written into `predict.py`; a test keeps them equal).
    public static func of(_ old: String, _ new: String) -> [Double] {
        let to = tokens(old), tn = tokens(new)
        let so = Set(to), sn = Set(tn)
        let no = numbers(old), nn = numbers(new)
        let lo = Double(old.count), ln = Double(new.count)
        func count(_ ws: [String], _ set: Set<String>) -> Double { Double(ws.filter { set.contains($0) }.count) }
        let modal = abs(count(to, modals) - count(tn, modals)) / max(1, count(to, modals) + count(tn, modals))
        let neg = abs(count(to, negations) - count(tn, negations)) / max(1, count(to, negations) + count(tn, negations))
        let first = Array(to.prefix(4)) == Array(tn.prefix(4)) ? 1.0 : 0.0
        return [jaccard(so, sn), jaccard(trigrams(old), trigrams(new)), no == nn ? 1 : 0, jaccard(no, nn),
                max(lo, ln) == 0 ? 1 : min(lo, ln) / max(lo, ln), modal, neg, first, 1]
    }
}

/// A trained softmax regression: weights[label][feature].
public struct ClassicMatcherModel: Codable, Equatable, Sendable {
    public var labels: [String]
    public var features: [String]
    public var weights: [[Double]]
    public var trainedOn: Int
    public var epochs: Int
    public var dataset: String

    public func probabilities(_ x: [Double]) -> [Double] {
        let z = weights.map { w in zip(w, x).reduce(0) { $0 + $1.0 * $1.1 } }
        let m = z.max() ?? 0
        let e = z.map { exp($0 - m) }
        let s = e.reduce(0, +)
        return e.map { $0 / s }
    }

    public func predict(old: String, new: String) -> (label: String, scores: [String: Double]) {
        let p = probabilities(MatcherFeatures.of(old, new))
        let i = p.indices.max { p[$0] < p[$1] } ?? 0
        return (labels[i], Dictionary(uniqueKeysWithValues: zip(labels, p.map { ($0 * 10000).rounded() / 10000 })))
    }

    /// Plain batch gradient descent with L2; deterministic (weights start at zero).
    public static func train(_ pairs: [MatcherPair], epochs: Int = 600, rate: Double = 0.8, l2: Double = 0.001, dataset: String) -> ClassicMatcherModel {
        let labels = MatcherFeatures.labels
        let xs = pairs.map { MatcherFeatures.of($0.old, $0.new) }
        let ys = pairs.map { labels.firstIndex(of: $0.label) ?? 2 }
        let d = MatcherFeatures.names.count, k = labels.count
        var w = Array(repeating: Array(repeating: 0.0, count: d), count: k)
        let n = Double(max(1, xs.count))
        var model = ClassicMatcherModel(labels: labels, features: MatcherFeatures.names, weights: w, trainedOn: pairs.count, epochs: epochs, dataset: dataset)
        guard !xs.isEmpty else { return model }
        for _ in 0..<epochs {
            var g = Array(repeating: Array(repeating: 0.0, count: d), count: k)
            for (x, y) in zip(xs, ys) {
                model.weights = w
                let p = model.probabilities(x)
                for c in 0..<k {
                    let err = p[c] - (c == y ? 1 : 0)
                    for j in 0..<d { g[c][j] += err * x[j] }
                }
            }
            for c in 0..<k { for j in 0..<d { w[c][j] -= rate * (g[c][j] / n + l2 * w[c][j]) } }
        }
        model.weights = w
        return model
    }

    /// The Python predictor the command slot runs: the same nine features and the same softmax, standard library only.
    public static let predictorScript = #"""
#!/usr/bin/env python3
# One Roof · Train · classic matcher predictor (written by the pipeline; standard library only).
# The emulator's command slot sends {"role": ..., "input": {"old": ..., "new": ...}} on stdin and reads one JSON answer.
import json, math, re, sys

def tokens(s):
    out, cur = [], []
    for ch in s.lower():
        if ch.isalnum() or ch in ".%":
            cur.append(ch)
        elif cur:
            out.append("".join(cur)); cur = []
    if cur:
        out.append("".join(cur))
    return out

def numbers(s):
    return {t.strip(".") for t in tokens(s) if any(c.isdigit() for c in t)}

def trigrams(s):
    c = "".join(ch for ch in s.lower() if not ch.isspace())
    return {c} if len(c) < 3 else {c[i:i + 3] for i in range(len(c) - 2)}

def jaccard(a, b):
    u = len(a | b)
    return 1.0 if u == 0 else len(a & b) / u

MODALS = {"shall", "must", "may", "should", "will", "required", "prohibited"}
NEG = {"not", "no", "never", "except", "unless", "without"}

def features(old, new):
    to, tn = tokens(old), tokens(new)
    no, nn = numbers(old), numbers(new)
    lo, ln = float(len(old)), float(len(new))
    cnt = lambda ws, st: float(sum(1 for w in ws if w in st))
    modal = abs(cnt(to, MODALS) - cnt(tn, MODALS)) / max(1.0, cnt(to, MODALS) + cnt(tn, MODALS))
    neg = abs(cnt(to, NEG) - cnt(tn, NEG)) / max(1.0, cnt(to, NEG) + cnt(tn, NEG))
    first = 1.0 if to[:4] == tn[:4] else 0.0
    return [jaccard(set(to), set(tn)), jaccard(trigrams(old), trigrams(new)), 1.0 if no == nn else 0.0, jaccard(no, nn),
            1.0 if max(lo, ln) == 0 else min(lo, ln) / max(lo, ln), modal, neg, first, 1.0]

def main():
    model = json.load(open(sys.argv[1]))
    req = json.loads(sys.stdin.readline() or "{}")
    inp = req.get("input", req)
    x = features(str(inp.get("old", "")), str(inp.get("new", "")))
    z = [sum(w * v for w, v in zip(row, x)) for row in model["weights"]]
    m = max(z)
    e = [math.exp(v - m) for v in z]
    s = sum(e)
    print(json.dumps({l: round(v / s, 4) for l, v in zip(model["labels"], e)}))

main()
"""#
}

/// The dataset behind the matcher: every candidate pair the aligner proposes on the project's dockets, labelled by the
/// recorded teacher (`data/recordings/matcher.jsonl`). Pairs with no recording are left out (never invented).
public enum MatcherDataset {
    public static func pairs(engine: EmulatorEngine, role: String = "matcher") -> [MatcherPair] {
        var out: [MatcherPair] = []
        for ref in engine.dockets() {
            guard let p = engine.docketPair(ref) else { continue }
            let old = Provisions.parse(p.old), new = Provisions.parse(p.new)
            _ = Aligner.align(old: old, new: new) { o, n in
                if let r = engine.recordings.find(role: role, key: Aligner.pairKey(old: o, new: n)), let s = PairScore(r.output) {
                    let label = s.unrelated >= max(s.equivalent, s.material) ? "unrelated" : s.change
                    out.append(MatcherPair(docket: ref, old: o.body, new: n.body, label: label))
                }
                return nil
            }
        }
        return out
    }

    /// No leakage: the split is by docket, never by pair. Dockets whose id starts with a held-out kind (NERC) are the
    /// exam; the rest train.
    public static func split(_ pairs: [MatcherPair], heldOut: [String]) -> (train: [MatcherPair], exam: [MatcherPair]) {
        let isHeld: (MatcherPair) -> Bool = { p in heldOut.contains { p.docket.uppercased().hasPrefix($0.uppercased()) } }
        return (pairs.filter { !isHeld($0) }, pairs.filter(isHeld))
    }
}
