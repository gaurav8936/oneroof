import Foundation

// LAB-2803 · polish · Collected labels feed a training job. The labelling queue (LAB-2767) writes one line per answer to
// `train/labelling/<id>-labels.jsonl` (case id, answer, the person's label, who, when; never the case text). Train's
// pipeline now reads that file as a dataset source (`PipelineDataset.Kind.labels`, named by the file), and the classic
// rung trains on what it says:
//
//   - only the newest answer per case that is wired to Train counts (`LabellingQueue.labelledForTrain`);
//   - a label is read as a matcher class by its first words: `material`, `equivalent` (also `not material`,
//     `immaterial`), `unrelated`; anything after a ":" is the person's reason. A label that names no class is read but
//     not joined;
//   - the case is found in the engine and its docket from its attachment (`docket_pair`) or its text, as a case run
//     finds it; the label then replaces the teacher's label on that docket's pairs the teacher called material (the
//     change the case turned on). A docket the teacher found nothing material in has no pair to place it on: read,
//     not joined;
//   - a held-out docket keeps the teacher's label (the exam stays the teacher's, no leakage from labels into the
//     exam). What happened to each label is counted and shown on the run line.

public struct LabelUse: Equatable, Sendable {
    /// Labels wired to Train that were read from the file.
    public var read: Int = 0
    /// Labels placed on a training docket's pairs.
    public var joined: Int = 0
    /// Pairs whose label the person's replaced (a different class than the teacher's).
    public var relabelled: Int = 0
    /// Labels on a held-out docket (the exam keeps the teacher's label).
    public var heldOut: Int = 0
    /// Labels read but not placed, with why ("case c-9: no matcher class in “looks fine”").
    public var notJoined: [String] = []

    public var line: String {
        "\(read) label\(read == 1 ? "" : "s") read · \(joined) joined (\(relabelled) pair\(relabelled == 1 ? "" : "s") relabelled)"
            + (heldOut > 0 ? " · \(heldOut) on held-out dockets" : "") + (notJoined.isEmpty ? "" : " · \(notJoined.count) not joined")
    }
}

public enum LabelsSource {
    /// The dataset block for a queue's collected labels: nil until a label wired to Train exists.
    public static func dataset(project: String, queue q: LabellingQueue) -> PipelineDataset? {
        let n = q.labelledForTrain(q.labels(project: project)).count
        guard n > 0 else { return nil }
        let d = FileManager.default.contents(atPath: (project as NSString).appendingPathComponent(q.labelsFile)) ?? Data()
        return PipelineDataset(id: "labels", kind: .labels, name: q.labelsFile, dataClass: q.dataClass, items: n,
                               version: ProjectManifest.sha256(d), note: "collected in the \(q.id) queue")
    }

    /// The labels file's answers wired to Train, newest per case (the queue whose labels file it is, else the default answers).
    public static func trainLabels(project: String, file: String) -> [LabellingQueue.Label] {
        let id = ((file as NSString).lastPathComponent as NSString).deletingPathExtension.replacingOccurrences(of: "-labels", with: "")
        let q = LabellingQueue.load(project: project, id: id)
        return q.labelledForTrain(SystemProjectChecks.readLines(project, file).compactMap { LabellingQueue.Label($0) })
    }

    /// A label's matcher class, or nil when it names none.
    public static func matcherClass(_ label: String) -> String? {
        let head = label.split(separator: ":", maxSplits: 1).first.map(String.init)?.lowercased().trimmingCharacters(in: .whitespaces) ?? ""
        if head.hasPrefix("not material") || head.hasPrefix("immaterial") { return "equivalent" }
        for c in ["material", "equivalent", "unrelated"] where head == c || head.hasPrefix(c + " ") { return c }
        return nil
    }

    /// The training pairs with the people's labels placed on them (see the file's header), and what happened to each.
    public static func apply(_ labels: [LabellingQueue.Label], to pairs: [MatcherPair], engine: EmulatorEngine, heldOut: [String]) -> ([MatcherPair], LabelUse) {
        var out = pairs, use = LabelUse()
        let dockets = engine.dockets()
        for l in labels {
            use.read += 1
            guard let cls = l.label.flatMap(matcherClass) else { use.notJoined.append("case \(l.caseId): no matcher class in “\(l.label ?? "")”"); continue }
            guard let c = engine.cases.first(where: { $0["id"]?.string == l.caseId }) else { use.notJoined.append("case \(l.caseId): not in this emulator"); continue }
            guard let ref = DocketFlow.findRef(c, dockets: dockets, metas: { engine.docketPair($0)?.meta }) else {
                use.notJoined.append("case \(l.caseId): no docket"); continue
            }
            if heldOut.contains(where: { ref.uppercased().hasPrefix($0.uppercased()) }) { use.heldOut += 1; continue }
            let idx = out.indices.filter { out[$0].docket == ref && out[$0].label == "material" }
            guard !idx.isEmpty else { use.notJoined.append("case \(l.caseId): the teacher found no material change in \(ref)"); continue }
            use.joined += 1
            for i in idx where out[i].label != cls { out[i].label = cls; use.relabelled += 1 }
        }
        return (out, use)
    }
}
