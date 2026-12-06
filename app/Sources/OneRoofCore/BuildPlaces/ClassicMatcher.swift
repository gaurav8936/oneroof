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
//
// LAB-2804 · Matcher v2 retrained (notes 20261205_22): feature set v3 (what the teacher's 320-token window sees, and the
// guard's value and duty words), soft targets (the teacher's probabilities), balanced class weights, a temperature fitted
// on dockets left out of the fit, an optional features-only pack of the lab's recorded pairs, and the conformance
// fixtures and the samples' dockets kept out of training. The predictor serves a whole run from one process.

public struct MatcherPair: Equatable, Sendable {
    public var docket: String
    public var old: String
    public var new: String
    /// The teacher's label: equivalent, material, unrelated. A person's label (LAB-2803) replaces it and drops `target`.
    public var label: String { didSet { if label != oldValue { target = nil } } }
    /// LAB-2804: the teacher's three probabilities (equivalent, material, unrelated) when it recorded them. Training
    /// distils these soft targets; nil trains on the label alone.
    public var target: [Double]?
    public init(docket: String, old: String, new: String, label: String, target: [Double]? = nil) {
        self.docket = docket; self.old = old; self.new = new; self.label = label; self.target = target
    }
}

/// LAB-2804: one training row as numbers: its group (the docket, or a pack's instrument), its features and its target.
/// Rows come from the project's pairs or from a features-only pack (`MatcherPack`).
public struct MatcherRow: Equatable, Sendable {
    public var group: String
    public var x: [Double]
    public var target: [Double]
    public init(group: String, x: [Double], target: [Double]) { self.group = group; self.x = x; self.target = target }

    public init(_ p: MatcherPair) {
        let i = MatcherFeatures.labels.firstIndex(of: p.label) ?? 2
        self.init(group: p.docket, x: MatcherFeatures.of(p.old, p.new), target: p.target ?? MatcherFeatures.labels.indices.map { $0 == i ? 1 : 0 })
    }

    public var label: Int { target.indices.max { target[$0] < target[$1] } ?? 2 }
}

/// LAB-2804 · Feature set v3. The teacher (the int8 cross-encoder) reads at most 320 word pieces of a pair, cut
/// longest-first, so on long provisions it judges only their openings. v3 measures what the teacher sees (a window of
/// the same shape) beside the whole texts, and the value and duty words the guard keys on. Every feature is in [0, 1].
/// The same code is written into `predict.py`; a test keeps Swift and Python equal.
public enum MatcherFeatures {
    public static let set = "v3"
    public static let names = ["token_jaccard", "trigram_jaccard", "length_ratio", "same_first_words",
                               "win_token_jaccard", "win_lcs_ratio", "win_old_in_new", "win_new_in_old",
                               "win_numbers_equal", "win_number_jaccard", "win_duty_delta", "win_permission_delta", "win_negation_delta",
                               "win_cadence_change", "numbers_equal", "duty_delta", "truncated", "truncated_x_win_lcs", "bias"]
    public static let labels = ["equivalent", "material", "unrelated"]
    /// The teacher's budget (320 word pieces less 3 special tokens) in basic tokens (≈ 1.1 word pieces each, measured
    /// on Acme's provisions and the lab's pairs).
    public static let windowBudget = 290

    static func isAlnum(_ u: Unicode.Scalar) -> Bool {
        if u.properties.numericType != nil { return true }
        switch u.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }

    /// Words as before: runs of letters, digits, "." and "%".
    static func words(_ s: String) -> [String] {
        var out: [String] = [], cur = String.UnicodeScalarView()
        for u in s.lowercased().unicodeScalars {
            if isAlnum(u) || u == "." || u == "%" { cur.append(u) } else if !cur.isEmpty { out.append(String(cur)); cur = .init() }
        }
        if !cur.isEmpty { out.append(String(cur)) }
        return out
    }

    /// The cross-encoder tokenizer's first cut: runs of letters and digits, and each punctuation mark on its own.
    static func basic(_ s: String) -> [String] {
        var out: [String] = [], cur = String.UnicodeScalarView()
        for u in s.lowercased().unicodeScalars {
            if isAlnum(u) { cur.append(u); continue }
            if !cur.isEmpty { out.append(String(cur)); cur = .init() }
            if !u.properties.isWhitespace { out.append(String(u)) }
        }
        if !cur.isEmpty { out.append(String(cur)) }
        return out
    }

    static func trigrams(_ s: String) -> Set<String> {
        let c = Array(s.lowercased().unicodeScalars.filter { !$0.properties.isWhitespace })
        guard c.count >= 3 else { var v = String.UnicodeScalarView(); v.append(contentsOf: c); return [String(v)] }
        return Set((0...(c.count - 3)).map { var v = String.UnicodeScalarView(); v.append(contentsOf: c[$0..<($0 + 3)]); return String(v) })
    }

    static func jaccard<T: Hashable>(_ a: Set<T>, _ b: Set<T>) -> Double {
        let u = a.union(b).count
        return u == 0 ? 1 : Double(a.intersection(b).count) / Double(u)
    }

    static func contained<T: Hashable>(_ a: Set<T>, in b: Set<T>) -> Double { a.isEmpty ? 1 : Double(a.intersection(b).count) / Double(a.count) }

    /// What the teacher reads of each side: both whole when they fit, else cut longest-first.
    static func window(_ a: [String], _ b: [String]) -> ([String], [String]) {
        let la = a.count, lb = b.count, budget = windowBudget
        if la + lb <= budget { return (a, b) }
        let half = budget / 2
        if min(la, lb) <= half { return la < lb ? (a, Array(b.prefix(budget - la))) : (Array(a.prefix(budget - lb)), b) }
        return (Array(a.prefix(half)), Array(b.prefix(budget - half)))
    }

    /// Length of the longest common subsequence of two token lists.
    static func lcs(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var ids: [String: Int] = [:]
        let x = a.map { t -> Int in if let i = ids[t] { return i }; ids[t] = ids.count; return ids.count - 1 }
        let y = b.map { ids[$0] ?? -1 }
        var prev = [Int](repeating: 0, count: y.count + 1), cur = prev
        for xi in x {
            cur[0] = 0
            for j in 0..<y.count { cur[j + 1] = xi == y[j] ? prev[j] + 1 : max(prev[j + 1], cur[j]) }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }

    static let duty: Set<String> = ["shall", "must", "required"]
    static let permit: Set<String> = ["may", "can", "permitted", "encouraged"]
    static let negation: Set<String> = ["not", "no", "never", "neither", "nor", "without", "except", "unless"]
    static let cadence: Set<String> = ["daily", "weekly", "monthly", "quarterly", "annually", "annual", "yearly", "biennially", "semiannually"]

    static func hasDigit(_ t: String) -> Bool { t.unicodeScalars.contains { ("0"..."9").contains($0) || ($0.properties.numericType == .decimal) } }
    static func count(_ ws: [String], _ set: Set<String>) -> Double { Double(ws.filter { set.contains($0) }.count) }
    static func rel(_ a: Double, _ b: Double) -> Double { abs(a - b) / max(1, a + b) }

    /// The nineteen v3 features.
    public static func of(_ old: String, _ new: String) -> [Double] {
        let wo = words(old), wn = words(new)
        let bo = basic(old), bn = basic(new)
        let (vo, vn) = window(bo, bn)
        let so = Set(vo), sn = Set(vn)
        let no = Set(vo.filter(hasDigit)), nn = Set(vn.filter(hasDigit))
        func strip(_ t: String) -> String { t.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        let fo = Set(wo.filter(hasDigit).map(strip)), fn = Set(wn.filter(hasDigit).map(strip))
        let lo = Double(old.unicodeScalars.count), ln = Double(new.unicodeScalars.count)
        let l = Double(lcs(vo, vn))
        let lr = vo.isEmpty && vn.isEmpty ? 1 : 2 * l / Double(vo.count + vn.count)
        let trunc: Double = vo.count < bo.count || vn.count < bn.count ? 1 : 0
        return [jaccard(Set(wo), Set(wn)), jaccard(trigrams(old), trigrams(new)),
                max(lo, ln) == 0 ? 1 : min(lo, ln) / max(lo, ln), Array(wo.prefix(4)) == Array(wn.prefix(4)) ? 1 : 0,
                jaccard(so, sn), lr, contained(so, in: sn), contained(sn, in: so),
                no == nn ? 1 : 0, jaccard(no, nn),
                rel(count(vo, duty), count(vn, duty)), rel(count(vo, permit), count(vn, permit)), rel(count(vo, negation), count(vn, negation)),
                Set(vo.filter { cadence.contains($0) }) == Set(vn.filter { cadence.contains($0) }) ? 0 : 1,
                fo == fn ? 1 : 0, rel(count(wo, duty), count(wn, duty)), trunc, trunc * lr, 1]
    }
}

/// LAB-2804: how the classic rung trains. Defaults are the recorded choices (notes 20261205_22).
public struct MatcherTrainOptions: Equatable, Sendable {
    public var epochs = 600
    public var rate = 0.8
    public var l2 = 0.001
    /// Balanced class weights (n / (3 × class total)): the project's pairs are mostly unrelated.
    public var classWeights = true
    /// Fit a temperature on dockets kept out of the fit (by docket, never by pair).
    public var calibrate = true
    public init() {}
}

/// A trained softmax regression: weights[label][feature].
public struct ClassicMatcherModel: Codable, Equatable, Sendable {
    public var labels: [String]
    public var features: [String]
    public var weights: [[Double]]
    public var trainedOn: Int
    public var epochs: Int
    public var dataset: String
    /// LAB-2804: the feature set (nil = the first, nine-feature set) and the calibration temperature (nil = 1).
    public var featureSet: String?
    public var temperature: Double?
    /// LAB-2804: rows per class the fit saw (after any exclusions), and where they came from.
    public var classCounts: [String: Int]?
    public var sources: [String: Int]?

    public init(labels: [String], features: [String], weights: [[Double]], trainedOn: Int, epochs: Int, dataset: String,
                featureSet: String? = MatcherFeatures.set, temperature: Double? = nil) {
        self.labels = labels; self.features = features; self.weights = weights; self.trainedOn = trainedOn; self.epochs = epochs
        self.dataset = dataset; self.featureSet = featureSet; self.temperature = temperature
    }

    public func probabilities(_ x: [Double]) -> [Double] {
        let t = temperature ?? 1
        let z = weights.map { w in zip(w, x).reduce(0) { $0 + $1.0 * $1.1 } / t }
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

    /// Trains on the project's pairs (soft targets where the teacher recorded them).
    public static func train(_ pairs: [MatcherPair], extra: [MatcherRow] = [], options: MatcherTrainOptions = MatcherTrainOptions(), dataset: String) -> ClassicMatcherModel {
        var m = train(rows: pairs.map(MatcherRow.init) + extra, options: options, dataset: dataset)
        var sources = ["project_pairs": pairs.count]
        if !extra.isEmpty { sources["pack_rows"] = extra.count }
        m.sources = sources
        return m
    }

    /// Full-batch gradient descent on the weighted cross-entropy with L2; deterministic (weights start at zero). With
    /// `calibrate`, a first fit leaves out about a fifth of the groups (chosen by their sha256) and the temperature that
    /// gives those the lowest log loss is kept; the final fit uses every row.
    public static func train(rows: [MatcherRow], options: MatcherTrainOptions = MatcherTrainOptions(), dataset: String) -> ClassicMatcherModel {
        // The fit is deterministic, so the same rows and options give the same model: kept in memory by their hash, so
        // a second pipeline run on the same data (a re-run, every test on an Acme copy) does not train again.
        let key = TrainCache.key(rows, options)
        if var hit = TrainCache.get(key) { hit.dataset = dataset; return hit }
        let m = trainUncached(rows: rows, options: options, dataset: dataset)
        TrainCache.put(key, m)
        return m
    }

    static func trainUncached(rows: [MatcherRow], options: MatcherTrainOptions, dataset: String) -> ClassicMatcherModel {
        let labels = MatcherFeatures.labels
        var model = ClassicMatcherModel(labels: labels, features: MatcherFeatures.names,
                                        weights: fit(rows, options), trainedOn: rows.count, epochs: options.epochs, dataset: dataset)
        var counts: [String: Int] = [:]
        for r in rows { counts[labels[r.label], default: 0] += 1 }
        model.classCounts = counts
        if options.calibrate {
            let groups = Array(Set(rows.map(\.group))).sorted { sha256Hex(Data($0.utf8)) < sha256Hex(Data($1.utf8)) }
            if groups.count >= 3 {
                let val = Set(groups.enumerated().filter { $0.offset % 5 == 0 }.map(\.element))
                let w = fit(rows.filter { !val.contains($0.group) }, options)
                let held = rows.filter { val.contains($0.group) }
                if !held.isEmpty {
                    var probe = model; probe.weights = w
                    var best = (loss: Double.infinity, t: 1.0)
                    for step in 0...30 {
                        let t = 0.5 + Double(step) * 0.05
                        probe.temperature = t
                        let loss = held.reduce(0.0) { $0 - log(probe.probabilities($1.x)[$1.label] + 1e-12) } / Double(held.count)
                        if loss < best.loss - 1e-12 { best = (loss, t) }
                    }
                    model.temperature = (best.t * 100).rounded() / 100
                }
            }
        }
        return model
    }

    static func fit(_ rows: [MatcherRow], _ o: MatcherTrainOptions) -> [[Double]] {
        let k = MatcherFeatures.labels.count, d = MatcherFeatures.names.count
        var w = [Double](repeating: 0, count: k * d)
        guard !rows.isEmpty else { return Array(repeating: Array(repeating: 0, count: d), count: k) }
        let n = rows.count
        var x = [Double](), t = [Double](), sw = [Double](repeating: 1, count: n)
        x.reserveCapacity(n * d); t.reserveCapacity(n * k)
        for r in rows { x += r.x.count == d ? r.x : Array(repeating: 0, count: d); t += r.target.count == k ? r.target : Array(repeating: 1.0 / Double(k), count: k) }
        if o.classWeights {
            var tot = [Double](repeating: 0, count: k)
            for i in 0..<n { for c in 0..<k { tot[c] += t[i * k + c] } }
            let all = tot.reduce(0, +)
            let cw = tot.map { $0 > 0 ? all / (Double(k) * $0) : 0 }
            for i in 0..<n { sw[i] = (0..<k).reduce(0) { $0 + t[i * k + $1] * cw[$1] } }
        }
        let swSum = max(1e-12, sw.reduce(0, +))
        var g = [Double](repeating: 0, count: k * d), z = [Double](repeating: 0, count: k)
        // Raw pointers throughout: a debug build (the test suite) would otherwise spend minutes on bounds checks.
        x.withUnsafeBufferPointer { xb in t.withUnsafeBufferPointer { tb in sw.withUnsafeBufferPointer { sb in
        w.withUnsafeMutableBufferPointer { wb in g.withUnsafeMutableBufferPointer { gb in z.withUnsafeMutableBufferPointer { zb in
            let X = xb.baseAddress!, T = tb.baseAddress!, S = sb.baseAddress!, W = wb.baseAddress!, G = gb.baseAddress!, Z = zb.baseAddress!
            let kd = k * d
            for _ in 0..<o.epochs {
                G.update(repeating: 0, count: kd)
                var i = 0
                while i < n {
                    let xi = X + i * d
                    var m = -Double.infinity
                    var c = 0
                    while c < k {
                        var s = 0.0, j = 0
                        let wc = W + c * d
                        while j < d { s += wc[j] * xi[j]; j += 1 }
                        Z[c] = s; if s > m { m = s }
                        c += 1
                    }
                    var sum = 0.0
                    c = 0
                    while c < k { Z[c] = exp(Z[c] - m); sum += Z[c]; c += 1 }
                    c = 0
                    while c < k {
                        let err = (Z[c] / sum - T[i * k + c]) * S[i]
                        if err != 0 {
                            let gc = G + c * d
                            var j = 0
                            while j < d { gc[j] += err * xi[j]; j += 1 }
                        }
                        c += 1
                    }
                    i += 1
                }
                var j = 0
                while j < kd { W[j] -= o.rate * (G[j] / swSum + o.l2 * W[j]); j += 1 }
            }
        } } }
        } } }
        return (0..<k).map { Array(w[($0 * d)..<(($0 + 1) * d)]) }
    }

    /// The Python predictor the command slot runs: the same nineteen features, the same softmax and temperature,
    /// standard library only. It answers one JSON line per request line until stdin closes, so one process can serve a
    /// whole run (`persistent: true` on the slot) or a single request.
    public static let predictorScript = #"""
#!/usr/bin/env python3
# One Roof · Train · classic matcher predictor, feature set v3 (written by the pipeline; standard library only).
# The emulator's command slot sends {"role": ..., "input": {"old": ..., "new": ...}} lines on stdin and reads one JSON
# answer line for each. With a persistent slot the process stays up for the whole run.
import json, math, sys

def isalnum(ch):
    return ch.isalnum()

def words(s):
    out, cur = [], []
    for ch in s.lower():
        if isalnum(ch) or ch in ".%":
            cur.append(ch)
        elif cur:
            out.append("".join(cur)); cur = []
    if cur:
        out.append("".join(cur))
    return out

def basic(s):
    out, cur = [], []
    for ch in s.lower():
        if isalnum(ch):
            cur.append(ch); continue
        if cur:
            out.append("".join(cur)); cur = []
        if not ch.isspace():
            out.append(ch)
    if cur:
        out.append("".join(cur))
    return out

def trigrams(s):
    c = "".join(ch for ch in s.lower() if not ch.isspace())
    return {c} if len(c) < 3 else {c[i:i + 3] for i in range(len(c) - 2)}

def jaccard(a, b):
    u = len(a | b)
    return 1.0 if u == 0 else len(a & b) / u

def contained(a, b):
    return 1.0 if not a else len(a & b) / len(a)

BUDGET = 290

def window(a, b):
    la, lb = len(a), len(b)
    if la + lb <= BUDGET:
        return a, b
    half = BUDGET // 2
    if min(la, lb) <= half:
        return (a, b[:BUDGET - la]) if la < lb else (a[:BUDGET - lb], b)
    return a[:half], b[:BUDGET - half]

def lcs(a, b):
    if not a or not b:
        return 0
    prev = [0] * (len(b) + 1)
    for x in a:
        cur = [0]
        for j, y in enumerate(b):
            cur.append(prev[j] + 1 if x == y else (prev[j + 1] if prev[j + 1] > cur[j] else cur[j]))
        prev = cur
    return prev[-1]

DUTY = {"shall", "must", "required"}
PERMIT = {"may", "can", "permitted", "encouraged"}
NEG = {"not", "no", "never", "neither", "nor", "without", "except", "unless"}
CADENCE = {"daily", "weekly", "monthly", "quarterly", "annually", "annual", "yearly", "biennially", "semiannually"}
NAMES = ["token_jaccard", "trigram_jaccard", "length_ratio", "same_first_words",
         "win_token_jaccard", "win_lcs_ratio", "win_old_in_new", "win_new_in_old",
         "win_numbers_equal", "win_number_jaccard", "win_duty_delta", "win_permission_delta", "win_negation_delta",
         "win_cadence_change", "numbers_equal", "duty_delta", "truncated", "truncated_x_win_lcs", "bias"]

def hasdigit(t):
    return any(c.isdecimal() for c in t)

def count(ws, st):
    return float(sum(1 for w in ws if w in st))

def rel(a, b):
    return abs(a - b) / max(1.0, a + b)

def features(old, new):
    wo, wn = words(old), words(new)
    bo, bn = basic(old), basic(new)
    vo, vn = window(bo, bn)
    so, sn = set(vo), set(vn)
    no, nn = {t for t in vo if hasdigit(t)}, {t for t in vn if hasdigit(t)}
    fo, fn = {t.strip(".") for t in wo if hasdigit(t)}, {t.strip(".") for t in wn if hasdigit(t)}
    lo, ln = float(len(old)), float(len(new))
    l = lcs(vo, vn)
    lr = 1.0 if not vo and not vn else 2.0 * l / (len(vo) + len(vn))
    trunc = 1.0 if (len(vo) < len(bo) or len(vn) < len(bn)) else 0.0
    return [jaccard(set(wo), set(wn)), jaccard(trigrams(old), trigrams(new)),
            1.0 if max(lo, ln) == 0 else min(lo, ln) / max(lo, ln), 1.0 if wo[:4] == wn[:4] else 0.0,
            jaccard(so, sn), lr, contained(so, sn), contained(sn, so),
            1.0 if no == nn else 0.0, jaccard(no, nn),
            rel(count(vo, DUTY), count(vn, DUTY)), rel(count(vo, PERMIT), count(vn, PERMIT)), rel(count(vo, NEG), count(vn, NEG)),
            0.0 if {t for t in vo if t in CADENCE} == {t for t in vn if t in CADENCE} else 1.0,
            1.0 if fo == fn else 0.0, rel(count(wo, DUTY), count(wn, DUTY)), trunc, trunc * lr, 1.0]

def answer(model, req):
    inp = req.get("input", req)
    x = features(str(inp.get("old", "")), str(inp.get("new", "")))
    t = float(model.get("temperature") or 1.0)
    z = [sum(w * v for w, v in zip(row, x)) / t for row in model["weights"]]
    m = max(z)
    e = [math.exp(v - m) for v in z]
    s = sum(e)
    return {l: round(v / s, 4) for l, v in zip(model["labels"], e)}

def main():
    model = json.load(open(sys.argv[1]))
    if model.get("features") != NAMES:
        sys.stderr.write("weights were trained on another feature set: retrain the classic rung\n")
        sys.exit(2)
    while True:
        line = sys.stdin.readline()
        if not line:
            break
        if not line.strip():
            continue
        try:
            out = answer(model, json.loads(line))
        except Exception as exc:
            out = {"error": str(exc)}
        sys.stdout.write(json.dumps(out) + "\n")
        sys.stdout.flush()

if __name__ == "__main__":
    main()
"""#
}

/// LAB-2804: trained models by the sha256 of their rows (group, features, target) and options; at most 8 kept.
enum TrainCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var models: [(String, ClassicMatcherModel)] = []

    static func key(_ rows: [MatcherRow], _ o: MatcherTrainOptions) -> String {
        var d = Data("\(o.epochs)|\(o.rate)|\(o.l2)|\(o.classWeights)|\(o.calibrate)|\(MatcherFeatures.set)|".utf8)
        for r in rows {
            d.append(contentsOf: Array(r.group.utf8)); d.append(0)
            for v in r.x + r.target { var b = v.bitPattern; withUnsafeBytes(of: &b) { d.append(contentsOf: $0) } }
        }
        return sha256Hex(d)
    }

    static func get(_ k: String) -> ClassicMatcherModel? { lock.lock(); defer { lock.unlock() }; return models.first { $0.0 == k }?.1 }

    static func put(_ k: String, _ m: ClassicMatcherModel) {
        lock.lock(); defer { lock.unlock() }
        models.removeAll { $0.0 == k }
        models.append((k, m))
        if models.count > 8 { models.removeFirst(models.count - 8) }
    }
}

/// The dataset behind the matcher: every candidate pair the aligner proposes on the project's dockets, labelled by the
/// recorded teacher (`data/recordings/matcher.jsonl`), with its three probabilities as the soft target. Pairs with no
/// recording are left out (never invented).
public enum MatcherDataset {
    public static func pairs(engine: EmulatorEngine, role: String = "matcher") -> [MatcherPair] {
        var out: [MatcherPair] = []
        for ref in engine.dockets() {
            guard let p = engine.docketPair(ref) else { continue }
            let old = Provisions.parse(p.old), new = Provisions.parse(p.new)
            _ = Aligner.align(old: old, new: new) { o, n in
                if let r = engine.recordings.find(role: role, key: Aligner.pairKey(old: o, new: n)), let s = PairScore(r.output) {
                    let label = s.unrelated >= max(s.equivalent, s.material) ? "unrelated" : s.change
                    let sum = s.equivalent + s.material + s.unrelated
                    let target = sum > 0 ? [s.equivalent / sum, s.material / sum, s.unrelated / sum] : nil
                    out.append(MatcherPair(docket: ref, old: o.body, new: n.body, label: label, target: target))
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

    /// LAB-2804: what training must never see, besides the held-out exam. The role's conformance fixtures are the
    /// plug-in exam (T7), so their pairs are kept out by span hash; the dockets the project's sample requests carry are
    /// what the trials run (r01 is GO166), so every pair on them is kept out too.
    public struct Exclusions: Equatable, Sendable {
        public var fixturePairs: Set<String>
        public var sampleDockets: Set<String>
        public init(fixturePairs: Set<String> = [], sampleDockets: Set<String> = []) { self.fixturePairs = fixturePairs; self.sampleDockets = sampleDockets }

        public static func key(_ old: String, _ new: String) -> String { Span.hash(old) + "|" + Span.hash(new) }

        public static func load(engine: EmulatorEngine, role: String) -> Exclusions {
            var fx = Set<String>()
            for c in RoleFixtures.load(engine.project, role: role)?.cases ?? [] {
                if let o = c.input["old"]?.string, let n = c.input["new"]?.string { fx.insert(key(o, n)) }
            }
            var dockets = Set<String>()
            for r in engine.project.requests {
                for a in r["attachments"]?.array ?? [] where a["kind"]?.string == "docket_pair" { if let ref = a["ref"]?.string { dockets.insert(ref) } }
            }
            return Exclusions(fixturePairs: fx, sampleDockets: dockets)
        }

        /// The training pairs without the excluded ones, and how many of each kind went.
        public func apply(_ train: [MatcherPair]) -> (kept: [MatcherPair], fixtures: Int, samples: Int) {
            var kept: [MatcherPair] = [], f = 0, s = 0
            for p in train {
                if sampleDockets.contains(p.docket) { s += 1; continue }
                if !fixturePairs.isEmpty, fixturePairs.contains(Self.key(p.old, p.new)) { f += 1; continue }
                kept.append(p)
            }
            return (kept, f, s)
        }
    }
}

/// LAB-2804 · A features-only training pack: rows of v3 features with the teacher's three probabilities, built outside
/// the project from the lab's recorded cross-encoder answers (`tools/matcher_lab_pack.py`). It carries numbers, never the
/// texts, so third-party wording does not travel with it. A pack is training data only: its rows never reach the exam,
/// and rows whose group starts with a held-out kind are dropped when it loads.
public struct MatcherPack: Equatable, Sendable {
    public var name: String
    public var featureSet: String
    public var rows: [MatcherRow]
    public var source: String
    public var dataClass: String

    /// `train/packs/<name>.json` in the project: `{pack, feature_set, features, labels, class, source, groups: [..],
    /// rows: [[group index, x…, p(equivalent), p(material), p(unrelated)]]}`.
    public static func load(path: String) -> MatcherPack? {
        guard let d = FileManager.default.contents(atPath: path), let v = try? JSONValue(data: d) else { return nil }
        let names = v["features"]?.array.compactMap(\.string) ?? []
        guard names == MatcherFeatures.names, v["labels"]?.array.compactMap(\.string) == MatcherFeatures.labels else { return nil }
        let groups = v["groups"]?.array.compactMap(\.string) ?? []
        let d0 = names.count, k = MatcherFeatures.labels.count
        let rows: [MatcherRow] = (v["rows"]?.array ?? []).compactMap { r in
            let a = r.array.compactMap(\.double)
            guard a.count == 1 + d0 + k, let gi = Int(exactly: a[0]), groups.indices.contains(gi) else { return nil }
            return MatcherRow(group: groups[gi], x: Array(a[1...d0]), target: Array(a[(1 + d0)...]))
        }
        return MatcherPack(name: v["pack"]?.string ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
                           featureSet: v["feature_set"]?.string ?? "", rows: rows, source: v["source"]?["summary"]?.string ?? "", dataClass: v["class"]?.string ?? "public")
    }

    /// The packs a project holds (`train/packs/*.json`), sorted by file name.
    public static func files(project: String) -> [String] {
        let dir = (project as NSString).appendingPathComponent("train/packs")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }.sorted().map { "train/packs/" + $0 }
    }

    public func training(heldOut: [String]) -> [MatcherRow] {
        rows.filter { r in !heldOut.contains { r.group.uppercased().hasPrefix($0.uppercased()) } }
    }
}
