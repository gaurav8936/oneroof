import Foundation

// LAB-2495 · E1 · Version alignment, run for real in the emulator: the provision parser, the BM25 shortlist, the
// guard's value deltas, the five change frames and the fallback that adjudicates, and the aligner that turns pair
// scores into changes. A port of the labs' own code (conformance fixtures in references/<ref>/conformance/ hold it to
// their outputs); only the pair scores come from the matcher's recordings.

/// The one normaliser every lab hashes with: ligatures dropped, quotes and dashes unified, whitespace collapsed, lower-cased.
public enum Span {
    public static func normalise(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "\u{FB01}", with: "fi").replacingOccurrences(of: "\u{FB02}", with: "fl")
        t = t.replacingOccurrences(of: "[\u{2018}\u{2019}]", with: "'", options: .regularExpression)
        t = t.replacingOccurrences(of: "[\u{201C}\u{201D}]", with: "\"", options: .regularExpression)
        t = t.replacingOccurrences(of: "[\u{2013}\u{2014}]", with: "-", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func hash(_ text: String) -> String { sha256Hex(Data(normalise(text).utf8)) }
}

/// One provision of a version: address, heading, body (heading included), span hash and order.
public struct LabProvision: Equatable, Sendable {
    public var address: String
    public var heading: String
    public var body: String
    public var hash: String
    public var order: Int
}

public enum Provisions {
    static let section = try! NSRegularExpression(pattern: #"^\s*(§[0-9][0-9\.]*)\.?\s*(.*)$"#, options: [.anchorsMatchLines])
    static let clause = try! NSRegularExpression(pattern: #"^\s*(?:(?:section|article|clause)\s+)?(\d{1,3}(?:\.\d{1,3}){0,3})[.)]?\s+([^\n]{0,160})$"#,
                                                  options: [.anchorsMatchLines, .caseInsensitive])

    static func mk(_ address: String, _ heading: String, _ body: String, _ order: Int) -> LabProvision {
        let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return LabProvision(address: address, heading: heading.trimmingCharacters(in: .whitespacesAndNewlines), body: b, hash: Span.hash(b), order: order)
    }

    /// `§` sections first; numbered clauses next; paragraphs when nothing else is found.
    public static func parse(_ raw: String) -> [LabProvision] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let ns = text as NSString
        let ms = section.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if !ms.isEmpty {
            // Sections keyed by address: a repeated address replaces the earlier one in place (a dict, as the lab's).
            var order: [String] = [], by: [String: (String, String)] = [:]
            for (i, m) in ms.enumerated() {
                var addr = ns.substring(with: m.range(at: 1))
                while addr.hasSuffix(".") { addr.removeLast() }
                let heading = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                let start = m.range.location + m.range.length
                let end = i + 1 < ms.count ? ms[i + 1].range.location : ns.length
                let body = (heading + "\n" + ns.substring(with: NSRange(location: start, length: max(0, end - start)))).trimmingCharacters(in: .whitespacesAndNewlines)
                if by[addr] == nil { order.append(addr) }
                by[addr] = (heading, body)
            }
            return order.enumerated().map { mk($1, by[$1]!.0, by[$1]!.1, $0) }
        }
        let cm = clause.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if cm.count >= 2 {
            var out: [LabProvision] = [], seen = Set<String>()
            for (i, m) in cm.enumerated() {
                let end = i + 1 < cm.count ? cm[i + 1].range.location : ns.length
                let addr = ns.substring(with: m.range(at: 1))
                if seen.contains(addr) { continue }
                seen.insert(addr)
                let head = ns.substring(with: m.range(at: 2))
                let after = m.range.location + m.range.length
                let body = head + "\n" + ns.substring(with: NSRange(location: after, length: max(0, end - after)))
                out.append(mk(addr, head, body, out.count))
            }
            return out
        }
        let paras = text.components(separatedBy: try! NSRegularExpression(pattern: #"\n\s*\n"#), in: text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return paras.enumerated().map { i, p in mk("¶\(i + 1)", String((p.components(separatedBy: "\n").first ?? "").prefix(80)), p, i) }
    }
}

extension String {
    func components(separatedBy re: NSRegularExpression, in _: String) -> [String] {
        let ns = self as NSString
        var out: [String] = [], last = 0
        for m in re.matches(in: self, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            last = m.range.location + m.range.length
        }
        out.append(ns.substring(from: last))
        return out
    }
}

/// BM25 Okapi as the labs run it (k1 1.5, b 0.75, ε 0.25: a negative idf becomes ε × the mean idf).
public struct BM25Okapi: Sendable {
    let docFreqs: [[String: Int]]
    let docLen: [Int]
    let idf: [String: Double]
    let avgdl: Double
    let k1 = 1.5, b = 0.75, epsilon = 0.25

    public init(_ corpus: [[String]]) {
        var nd: [String: Int] = [:], freqs: [[String: Int]] = [], lens: [Int] = []
        for doc in corpus {
            lens.append(doc.count)
            var f: [String: Int] = [:]
            for w in doc { f[w, default: 0] += 1 }
            freqs.append(f)
            for w in f.keys { nd[w, default: 0] += 1 }
        }
        docFreqs = freqs; docLen = lens
        avgdl = corpus.isEmpty ? 0 : Double(lens.reduce(0, +)) / Double(corpus.count)
        let n = Double(corpus.count)
        var idfs: [String: Double] = [:], sum = 0.0
        var negative: [String] = []
        for (w, f) in nd {
            let v = log(n - Double(f) + 0.5) - log(Double(f) + 0.5)
            idfs[w] = v; sum += v
            if v < 0 { negative.append(w) }
        }
        let avg = nd.isEmpty ? 0 : sum / Double(nd.count)
        for w in negative { idfs[w] = epsilon * avg }
        idf = idfs
    }

    public func scores(_ query: [String]) -> [Double] {
        var s = [Double](repeating: 0, count: docFreqs.count)
        for q in query {
            let i = idf[q] ?? 0
            for (d, f) in docFreqs.enumerated() {
                let tf = Double(f[q] ?? 0)
                s[d] += i * (tf * (k1 + 1) / (tf + k1 * (1 - b + b * Double(docLen[d]) / max(avgdl, 1e-9))))
            }
        }
        return s
    }
}

public enum Shortlist {
    static let tok = try! NSRegularExpression(pattern: "[a-z0-9]+")
    static let stop: Set<String> = Set("the of and to a in or for by be shall any such this that with on as is are an at from".split(separator: " ").map(String.init))

    public static func tokens(_ text: String) -> [String] {
        let t = text.lowercased()
        let ns = t as NSString
        return tok.matches(in: t, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }.filter { !stop.contains($0) }
    }

    /// {old index: [new indexes]}: same address first, then BM25 top-k over the new provisions.
    public static func candidates(old: [LabProvision], new: [LabProvision], k: Int = 4) -> [Int: [Int]] {
        guard !new.isEmpty else { return Dictionary(uniqueKeysWithValues: old.indices.map { ($0, []) }) }
        let bm = BM25Okapi(new.map { let t = tokens($0.heading + " " + $0.body); return t.isEmpty ? ["_"] : t })
        var byAddr: [String: Int] = [:]
        for (j, n) in new.enumerated() { byAddr[n.address] = j }   // the last provision with an address wins, as a dict does
        var out: [Int: [Int]] = [:]
        for (i, o) in old.enumerated() {
            var picks: [Int] = []
            if let j = byAddr[o.address] { picks.append(j) }
            let q = tokens(o.heading + " " + o.body)
            let s = bm.scores(q.isEmpty ? ["_"] : q)
            // A stable sort by descending score (ties keep index order), as Python's sorted.
            let ranked = s.indices.sorted { s[$0] != s[$1] ? s[$0] > s[$1] : $0 < $1 }
            let limit = k + (byAddr[o.address] != nil ? 1 : 0)
            for j in ranked {
                if picks.count >= limit { break }
                if !picks.contains(j) { picks.append(j) }
            }
            out[i] = picks
        }
        return out
    }
}

/// The guard: durations (ISO), percentages, money, cadence and the counts of duty, permission and negation words.
public enum ValueGuard {
    static let numWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30,
        "forty": 40, "forty-five": 45, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100, "a": 1, "an": 1,
        "twenty-four": 24, "thirty-six": 36, "forty-eight": 48, "one hundred twenty": 120, "one hundred eighty": 180,
    ]
    static let unit: [String: String] = ["day": "D", "days": "D", "week": "W", "weeks": "W", "month": "M", "months": "M", "year": "Y", "years": "Y"]
    static let dur = try! NSRegularExpression(pattern: #"(?:(?<word>[a-z]+(?:[- ][a-z]+)?)\s*)?(?:\(\s*(?<paren>\d+)\s*\)|(?<num>\d+))?\s*[- ]?(?<unit>days?|weeks?|months?|years?)\b"#, options: [.caseInsensitive])
    static let pct = try! NSRegularExpression(pattern: #"(?:(\d+(?:\.\d+)?)\s*(?:%|percent\b|per\s+cent\b))|(?:\b([a-z]+(?:[- ][a-z]+)?)\s+(?:percent|per\s+cent)\b)"#, options: [.caseInsensitive])
    static let parenPct = try! NSRegularExpression(pattern: #"\((\d+(?:\.\d+)?)\s*%\)"#)
    static let money = try! NSRegularExpression(pattern: #"(?:[$€£]|\b(?:usd|eur|gbp)\s?)\s?(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)"#, options: [.caseInsensitive])
    static let cadence = try! NSRegularExpression(pattern: #"\b(daily|weekly|fortnightly|monthly|bi-?monthly|quarterly|semi-?annually|annually|yearly|biennially)\b"#, options: [.caseInsensitive])
    static let duty = try! NSRegularExpression(pattern: #"\b(shall|must|will be required to|is required to|are required to)\b"#, options: [.caseInsensitive])
    static let permit = try! NSRegularExpression(pattern: #"\b(may|can|is permitted to|are permitted to|is encouraged to|are encouraged to)\b"#, options: [.caseInsensitive])
    static let neg = try! NSRegularExpression(pattern: #"\b(not|no|never|neither|nor|without)\b"#, options: [.caseInsensitive])
    static let hours = try! NSRegularExpression(pattern: #"(?:\(\s*(\d+)\s*\)|\b(\d+))\s*[- ]?(?:business\s+)?hours?\b"#, options: [.caseInsensitive])
    static let cadenceCanon = ["yearly": "annually", "bimonthly": "bi-monthly", "semiannually": "semi-annually"]

    static func group(_ m: NSTextCheckingResult, _ name: String, _ ns: NSString) -> String? {
        let r = m.range(withName: name)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }
    static func group(_ m: NSTextCheckingResult, _ i: Int, _ ns: NSString) -> String? {
        let r = m.range(at: i)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }

    static func wordNumber(_ w: String) -> Int? {
        numWords[w] ?? numWords[w.split(separator: " ").last.map(String.init) ?? ""] ?? numWords[w.split(separator: "-").last.map(String.init) ?? ""]
    }

    /// Every duration as ISO 8601 (P12M, P90D), in order, once each.
    public static func durations(_ text: String) -> [String] {
        let ns = text as NSString
        var out: [String] = []
        for m in dur.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var n: Int?
            if let p = group(m, "paren", ns) { n = Int(p) }
            else if let p = group(m, "num", ns) { n = Int(p) }
            else if let w = group(m, "word", ns) { n = wordNumber(w.lowercased()) }
            guard let n, n != 0, let u = group(m, "unit", ns).flatMap({ unit[$0.lowercased()] }) else { continue }
            let iso = "P\(n)\(u)"
            if !out.contains(iso) { out.append(iso) }
        }
        return out
    }

    /// A decimal in Python's normalised form: "5.0" → "5", "12480.00" → "12480", "0.50" → "0.5".
    static func decimal(_ s: String) -> String? {
        guard let d = Decimal(string: s) else { return nil }
        var v = d, r = Decimal()
        NSDecimalRound(&r, &v, 12, .plain)
        var str = NSDecimalNumber(decimal: r).stringValue
        if str.contains(".") { while str.hasSuffix("0") { str.removeLast() }; if str.hasSuffix(".") { str.removeLast() } }
        return str
    }

    static func pcts(_ text: String) -> [String] {
        let ns = text as NSString, all = NSRange(location: 0, length: ns.length)
        let paren = Set(parenPct.matches(in: text, range: all).compactMap { group($0, 1, ns) })
        var out: [String] = []
        for m in pct.matches(in: text, range: all) {
            var v: String
            if let g = group(m, 1, ns) { v = g }
            else {
                let w = (group(m, 2, ns) ?? "").lowercased()
                guard let n = wordNumber(w), !["a", "an"].contains(w) else { continue }
                v = String(n)
                if paren.contains(v) { continue }
            }
            if let d = decimal(v) { out.append(d) }
        }
        return out
    }

    static func moneys(_ text: String) -> [String] {
        let ns = text as NSString
        return money.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { group($0, 1, ns).flatMap { decimal($0.replacingOccurrences(of: ",", with: "")) } }
    }

    static func count(_ re: NSRegularExpression, _ text: String) -> Int { re.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) }

    public struct Features {
        var multi: [String: [String: Int]] = [:]   // duration, percent, money, cadence
        var counts: [String: Int] = [:]           // duty, permission, negation
    }

    public static func features(_ t: String) -> Features {
        let ns = t as NSString, all = NSRange(location: 0, length: ns.length)
        func counter(_ xs: [String]) -> [String: Int] { var c: [String: Int] = [:]; for x in xs { c[x, default: 0] += 1 }; return c }
        let hrs = hours.matches(in: t, range: all).map { "PT\(group($0, 1, ns) ?? group($0, 2, ns) ?? "")H" }
        let cad = cadence.matches(in: t, range: all).compactMap { group($0, 1, ns) }.map { c -> String in
            let k = c.lowercased().replacingOccurrences(of: "-", with: "")
            return cadenceCanon[k] ?? c.lowercased()
        }
        var f = Features()
        f.multi = ["duration": counter(durations(t) + hrs), "percent": counter(pcts(t)), "money": counter(moneys(t)), "cadence": counter(cad)]
        f.counts = ["duty": count(duty, t), "permission": count(permit, t), "negation": count(neg, t)]
        return f
    }

    static let order = ["duration", "percent", "money", "cadence", "duty", "permission", "negation"]

    /// Every value or duty difference, e.g. [{kind: duration, before: [P45D], after: [P75D]}]; empty = no signal.
    public static func deltas(_ before: String, _ after: String) -> [JSONValue] {
        let fb = features(before), fa = features(after)
        var out: [JSONValue] = []
        for kind in order {
            if let b = fb.counts[kind], let a = fa.counts[kind] {
                if b != a { out.append(.object(["kind": .string(kind), "before": .number(Double(b)), "after": .number(Double(a))])) }
                continue
            }
            let b = Set(fb.multi[kind]?.keys.map { $0 } ?? []), a = Set(fa.multi[kind]?.keys.map { $0 } ?? [])
            if b != a { out.append(.object(["kind": .string(kind), "before": .array(b.sorted().map { .string($0) }), "after": .array(a.sorted().map { .string($0) })])) }
        }
        return out
    }

    public static func describe(_ ds: [JSONValue]) -> String {
        ds.map { d in
            func side(_ v: JSONValue?) -> String {
                if let a = v?.arrayValue { let s = a.map { $0.string ?? $0.text }.joined(separator: ", "); return s.isEmpty ? "—" : s }
                return v?.double.map { String(Int($0)) } ?? "—"
            }
            return "\(d["kind"]?.string ?? "") \(side(d["before"])) → \(side(d["after"]))"
        }.joined(separator: "; ")
    }
}

/// The five change frames (period extended, date deferred, definition narrowed, cadence changed, penalty threshold),
/// matched against one aligned pair, highest confidence first.
public enum ChangeFrames {
    public struct Match { public var id: String; public var confidence: Double; public var features: [String]; public var story: String }

    static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    static let period = re(#"\b(comment(?:s)? period|notice period|review period|scoping meeting|consultation)\b"#)
    static let daysRe = re(#"\b(\d{1,3})\s*(?:calendar\s+)?days?\b"#)
    static let deadline = re(#"\b(effective date|compliance deadline|study window|interconnection[- ]review|interconnection[- ]study)\b"#)
    static let numUnit = re(#"\b(\d{1,4})\s*(?:calendar\s+)?(days?|hours?|weeks?|months?)\b"#)
    static let definition = re(#"\b(means|shall\s+mean|definitions?)\b"#)
    static let restriction = re(#"\b(provided that|except|excluding|not\s+including|shall not|shall exclude|at least|no less than)\b"#)
    static let cadenceTokens = re(#"\b(quarterly|monthly|annually|annual|semiannual|semiannually|weekly|daily|biennial|biennially)\b"#)
    static let penalty = re(#"\b(penalt(?:y|ies)|threshold|material\s+breach|deviation)\b"#)
    static let percent = re(#"\b(\d+(?:\.\d+)?)\s*(?:%|percent)(?=\W|$)"#)

    static func has(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
    static func all(_ r: NSRegularExpression, _ s: String, _ g: Int = 1) -> [String] {
        let ns = s as NSString
        return r.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: g)) }
    }

    static func toDays(_ n: Int, _ unit: String) -> Int {
        var u = unit.lowercased(); while u.hasSuffix("s") { u.removeLast() }
        return ["day": n, "hour": n / 24, "week": n * 7, "month": n * 30][u] ?? n
    }

    /// shape: renumber · schedule_change · rewrite (from the addresses and the guard's deltas).
    public static func shape(oldAddr: String, newAddr: String, deltas: [JSONValue]) -> String {
        if !oldAddr.isEmpty, !newAddr.isEmpty, oldAddr != newAddr { return "renumber" }
        if deltas.contains(where: { ["duration", "cadence", "percent"].contains($0["kind"]?.string ?? "") }) { return "schedule_change" }
        return "rewrite"
    }

    public static func matchAll(shape: String, before: String, after: String) -> [Match] {
        var out: [Match] = []
        let merged = before + " " + after
        if ["schedule_change", "rewrite", "insertion"].contains(shape), has(period, merged) {
            let b = all(daysRe, before).compactMap(Int.init), a = all(daysRe, after).compactMap(Int.init)
            var c = 0.55, f = ["period_keyword"]
            if let mb = b.max(), let ma = a.max(), ma > mb { c = 0.85; f.append("days: \(mb)→\(ma)") }
            out.append(Match(id: "period_extended", confidence: c, features: f, story: "A comment / review / scoping period has been extended."))
        }
        if ["schedule_change", "rewrite", "insertion"].contains(shape), has(deadline, merged) {
            let ns1 = before as NSString, ns2 = after as NSString
            let nb = numUnit.matches(in: before, range: NSRange(location: 0, length: ns1.length)).map { toDays(Int(ns1.substring(with: $0.range(at: 1))) ?? 0, ns1.substring(with: $0.range(at: 2))) }
            let na = numUnit.matches(in: after, range: NSRange(location: 0, length: ns2.length)).map { toDays(Int(ns2.substring(with: $0.range(at: 1))) ?? 0, ns2.substring(with: $0.range(at: 2))) }
            var c = 0.55, f = ["deadline_keyword"]
            if let bm = nb.max(), let am = na.max() {
                if am > bm { c = 0.85; f.append("days_equiv: \(bm)→\(am)") } else if am < bm { c = 0.40; f.append("days_equiv: \(bm)→\(am) (pulled in)") }
            }
            out.append(Match(id: "date_deferred", confidence: c, features: f, story: "A compliance deadline, effective date, or study window has moved."))
        }
        if ["rewrite", "renumber", "insertion"].contains(shape), has(definition, after) {
            var c = 0.55, f = ["definition_keyword"]
            let ra = all(restriction, after).count, rb = all(restriction, before).count
            if ra > rb { c = 0.85; f.append("restrictions: \(rb)→\(ra)") }
            else if Double(after.count) > Double(before.count) * 1.15 { c = 0.72; f.append("length: \(before.count)→\(after.count)") }
            out.append(Match(id: "definition_narrowed", confidence: c, features: f, story: "A defined term has been narrowed to exclude previously covered entities."))
        }
        if ["schedule_change", "rewrite"].contains(shape) {
            let b = Set(all(cadenceTokens, before).map { $0.lowercased() }), a = Set(all(cadenceTokens, after).map { $0.lowercased() })
            if !(b.isEmpty && a.isEmpty), b != a {
                out.append(Match(id: "cadence_changed", confidence: !b.isEmpty && !a.isEmpty ? 0.85 : 0.65, features: ["cadence: \(b.sorted()) → \(a.sorted())"],
                                 story: "Reporting/settlement cadence changed."))
            }
        }
        if ["rewrite", "renumber", "schedule_change"].contains(shape), has(penalty, merged) {
            let pb = Set(all(percent, before).compactMap(Double.init)).sorted(), pa = Set(all(percent, after).compactMap(Double.init)).sorted()
            if !(pb.isEmpty && pa.isEmpty), pb != pa {
                let tightened = !pb.isEmpty && !pa.isEmpty && pa.min()! < pb.min()!
                out.append(Match(id: "penalty_threshold", confidence: tightened ? 0.90 : 0.85, features: ["percents: \(pb) → \(pa)"] + (tightened ? ["threshold tightened"] : []),
                                 story: "A penalty or compliance threshold has moved."))
            }
        }
        // Highest first; equal confidences keep registry order (a stable sort).
        return out.enumerated().sorted { $0.element.confidence != $1.element.confidence ? $0.element.confidence > $1.element.confidence : $0.offset < $1.offset }.map(\.element)
    }

    /// The fallback's decision when the matcher is unsure or the guard disagrees with it.
    public static func adjudicate(oldAddr: String, newAddr: String, before: String, after: String, modelLabel: String,
                                  modelConfidence: Double, deltas: [JSONValue], floor: Double) -> (label: String, confidence: Double, decidedBy: String, frames: [JSONValue], needsReview: Bool) {
        let ms = matchAll(shape: shape(oldAddr: oldAddr, newAddr: newAddr, deltas: deltas), before: before, after: after)
        let frames: [JSONValue] = ms.prefix(3).map { .object(["frame_id": .string($0.id), "confidence": .number(($0.confidence * 1000).rounded() / 1000),
                                                              "features": .array($0.features.map { .string($0) }), "causal_story": .string($0.story)]) }
        func r4(_ x: Double) -> Double { (x * 10000).rounded() / 10000 }
        if let top = ms.first, top.confidence >= 0.8 || (top.confidence >= 0.5 && !deltas.isEmpty) {
            return ("material", r4(max(top.confidence, modelLabel == "material" ? modelConfidence : 0)), "fallback:frame", frames, top.confidence < floor)
        }
        if !deltas.isEmpty { return ("material", 0.8, "fallback:guard", frames, true) }
        return (modelLabel, r4(modelConfidence), "fallback:model_kept", frames, modelConfidence < floor)
    }
}

/// A pair's scores: equivalent, material, unrelated.
public struct PairScore: Equatable, Sendable {
    public var equivalent: Double, material: Double, unrelated: Double
    public var align: Double { 1 - unrelated }
    public var change: String { material > equivalent ? "material" : "equivalent" }
    public var confidence: Double { let s = equivalent + material; return s > 0 ? max(equivalent, material) / s : 0 }
    public init?(_ v: JSONValue) {
        guard let e = v["equivalent"]?.double, let m = v["material"]?.double, let u = v["unrelated"]?.double else { return nil }
        equivalent = e; material = m; unrelated = u
    }
}

public enum Aligner {
    public static let alignFloor = 0.5, confidenceFloor = 0.80

    /// The matcher's recording key for a pair: sha256 of the two span hashes joined by "|".
    public static func pairKey(old: LabProvision, new: LabProvision) -> String { "sha256:" + sha256Hex(Data("\(old.hash)|\(new.hash)".utf8)) }

    public struct Result {
        public var changes: [JSONValue]
        public var stats: JSONValue
        public var candidates: [Int: [Int]]
        public var missing: [(String, String)]
        public var scored: Int
    }

    /// Align two versions. `score` answers one pair (nil = no answer for that pair: the pair is not used, and listed in `missing`).
    public static func align(old: [LabProvision], new: [LabProvision], k: Int = 4, score: (LabProvision, LabProvision) -> PairScore?) -> Result {
        var changes: [(JSONValue, Int, Int)] = []
        var usedOld = Set<Int>(), usedNew = Set<Int>()
        func order(_ ps: [LabProvision], _ a: String) -> Int { ps.first { $0.address == a }?.order ?? 10_000 }
        func hashChange(_ label: String, _ o: LabProvision, _ n: LabProvision) -> JSONValue {
            change(label: label, o: o, n: n, decidedBy: "hash")
        }
        var newByAddr: [String: Int] = [:]
        for (j, n) in new.enumerated() { newByAddr[n.address] = j }
        var newByHash: [String: [Int]] = [:]
        for (j, n) in new.enumerated() { newByHash[n.hash, default: []].append(j) }
        for (i, o) in old.enumerated() {
            if let j = newByAddr[o.address], !usedNew.contains(j), new[j].hash == o.hash {
                changes.append((hashChange("unchanged", o, new[j]), order(old, o.address), order(new, new[j].address)))
                usedOld.insert(i); usedNew.insert(j)
            }
        }
        for (i, o) in old.enumerated() where !usedOld.contains(i) {
            if let j = (newByHash[o.hash] ?? []).first(where: { !usedNew.contains($0) }) {
                changes.append((hashChange("moved", o, new[j]), order(old, o.address), order(new, new[j].address)))
                usedOld.insert(i); usedNew.insert(j)
            }
        }
        let restOld = old.indices.filter { !usedOld.contains($0) }, restNew = new.indices.filter { !usedNew.contains($0) }
        let cand = Shortlist.candidates(old: restOld.map { old[$0] }, new: restNew.map { new[$0] }, k: k)
        var pairs: [(Int, Int)] = []
        for a in cand.keys.sorted() { for bIdx in cand[a]! { pairs.append((restOld[a], restNew[bIdx])) } }
        var byPair: [(Int, Int, PairScore)] = [], missing: [(String, String)] = []
        for (i, j) in pairs {
            if let s = score(old[i], new[j]) { byPair.append((i, j, s)) } else { missing.append((old[i].address, new[j].address)) }
        }
        var bestAlignOld: [Int: Double] = [:]
        for (i, _, s) in byPair { bestAlignOld[i] = max(bestAlignOld[i] ?? 0, s.align) }
        // Highest alignment first; ties prefer the same address (False sorts before True); then insertion order.
        let ordered = byPair.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.2.align != y.2.align { return x.2.align > y.2.align }
            let dx = old[x.0].address != new[x.1].address, dy = old[y.0].address != new[y.1].address
            if dx != dy { return !dx }
            return a.offset < b.offset
        }.map(\.element)
        var nFallback = 0
        for (i, j, s) in ordered {
            if usedOld.contains(i) || usedNew.contains(j) || s.align < alignFloor { continue }
            usedOld.insert(i); usedNew.insert(j)
            let o = old[i], n = new[j]
            let moved = o.address != n.address
            let g = ValueGuard.deltas(o.body, n.body)
            var label = s.change == "material" ? "material" : (moved ? "moved" : "reworded")
            var decided = "cross_encoder", frames: [JSONValue] = [], needs = false, conf = (s.confidence * 10000).rounded() / 10000
            if s.confidence < confidenceFloor || (s.change == "equivalent" && !g.isEmpty) {
                nFallback += 1
                let fb = ChangeFrames.adjudicate(oldAddr: o.address, newAddr: n.address, before: o.body, after: n.body, modelLabel: s.change,
                                                 modelConfidence: s.confidence, deltas: g, floor: confidenceFloor)
                decided = fb.decidedBy; frames = fb.frames; needs = fb.needsReview; conf = fb.confidence
                label = fb.label == "material" ? "material" : (moved ? "moved" : "reworded")
            }
            var c = change(label: label, o: o, n: n, decidedBy: decided).object
            c["confidence"] = .number(conf); c["align_score"] = .number((s.align * 10000).rounded() / 10000)
            c["scores"] = .object(["equivalent": .number((s.equivalent * 10000).rounded() / 10000), "material": .number((s.material * 10000).rounded() / 10000),
                                   "unrelated": .number((s.unrelated * 10000).rounded() / 10000)])
            c["guard"] = .array(g); c["guard_summary"] = .string(ValueGuard.describe(g)); c["model_label"] = .string(s.change)
            c["frames"] = .array(frames); c["needs_review"] = .bool(needs)
            changes.append((.object(c), order(old, o.address), order(new, n.address)))
        }
        for i in old.indices where !usedOld.contains(i) {
            let o = old[i]
            var c = change(label: "deleted", o: o, n: nil, decidedBy: "alignment").object
            c["confidence"] = .number(((1 - (bestAlignOld[i] ?? 0)) * 10000).rounded() / 10000)
            changes.append((.object(c), order(old, o.address), 10_000))
        }
        for j in new.indices where !usedNew.contains(j) {
            changes.append((change(label: "inserted", o: nil, n: new[j], decidedBy: "alignment"), 10_000, order(new, new[j].address)))
        }
        // A stable sort by (old order, new order).
        let sorted = changes.enumerated().sorted { a, b in
            (a.element.1, a.element.2, a.offset) < (b.element.1, b.element.2, b.offset)
        }.map(\.element.0)
        var counts: [String: Int] = [:]
        for c in sorted { counts[c["label"]?.string ?? "", default: 0] += 1 }
        let stats: JSONValue = .object(["old_provisions": .number(Double(old.count)), "new_provisions": .number(Double(new.count)),
                                        "pairs_scored": .number(Double(byPair.count)), "pairs_without_recording": .number(Double(missing.count)),
                                        "fallback": .number(Double(nFallback)), "counts": .object(counts.mapValues { .number(Double($0)) }),
                                        "align_floor": .number(alignFloor), "confidence_floor": .number(confidenceFloor)])
        return Result(changes: sorted, stats: stats, candidates: cand, missing: missing, scored: byPair.count)
    }

    static func change(label: String, o: LabProvision?, n: LabProvision?, decidedBy: String) -> JSONValue {
        .object(["label": .string(label), "old_address": .string(o?.address ?? ""), "new_address": .string(n?.address ?? ""),
                 "old_text": .string(o?.body ?? ""), "new_text": .string(n?.body ?? ""), "old_hash": .string(o?.hash ?? ""), "new_hash": .string(n?.hash ?? ""),
                 "moved": .bool(o != nil && n != nil && o!.address != n!.address), "confidence": 1.0, "align_score": 1.0,
                 "decided_by": .string(decidedBy), "guard": .array([]), "frames": .array([]), "needs_review": false])
    }
}
