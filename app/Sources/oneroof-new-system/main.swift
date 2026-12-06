import Foundation
import OneRoofCore

// LAB-2526 · V2 F8 · `oneroof-new-system` (wrapped by `bin/roof` as `roof new-system`): New system headless. Six answers
// (a JSON file with name, customer, comes_in, decide, signs_off, written, never, knows) draw the first graph and, with
// --out, Create project writes the system folder, exactly as the app's New system page does (`NewSystem.create`).
//
//     roof new-system --answers answers.json [--plan] [--out DIR] [--reference DIR]
//     roof new-system --example --out /tmp/rule-desk
//
// Exit 0 = done, 1 = Create project failed, 2 = usage.

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: oneroof-new-system (--answers FILE | --example) [--plan] [--out DIR] [--reference DIR]\n".utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
var answersFile: String?, out: String?, reference: String?, example = false, showPlan = false
while let a = args.first {
    args.removeFirst()
    func value() -> String { guard let v = args.first else { usage() }; args.removeFirst(); return v }
    switch a {
    case "--answers": answersFile = value()
    case "--out": out = value()
    case "--reference": reference = value()
    case "--example": example = true
    case "--plan": showPlan = true
    default: usage()
    }
}

let answers: SixAnswers
if example {
    answers = .example
} else if let f = answersFile, let d = FileManager.default.contents(atPath: f), let v = try? JSONDecoder().decode(SixAnswers.self, from: d) {
    answers = v
} else { usage() }

func findReference() -> String? {
    if let r = reference { return r }
    var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    for _ in 0..<6 {
        let c = dir.appendingPathComponent("references/\(SystemProjectChecks.referenceId)").path
        if FileManager.default.fileExists(atPath: c) { return c }
        dir.deleteLastPathComponent()
    }
    return nil
}

let plan = NewSystemPlan(answers)
if showPlan || out == nil {
    print("New system · \(answers.name) · \(plan.archetypeLine)\(plan.archetypeGuessed ? " (guessed)" : "")")
    for b in plan.blocks {
        print("  \(b.ghost ? "+" : "●") \(b.id) [\(b.kind.rawValue)] \(b.label) · \(b.sub)\(b.agentType.map { " · type \($0)" } ?? "")")
        print("      why: \(b.why)")
    }
    for w in plan.wires { print("  \(w.from) → \(w.to)\(w.ghost ? " (ghost)" : "")") }
    for c in plan.cards { print("  [\(c.missing ? "missing" : "card")] \(c.title): \(c.text)") }
}
guard let dst = out else { exit(0) }
guard let ref = findReference() else {
    FileHandle.standardError.write(Data("oneroof-new-system: no reference found (pass --reference)\n".utf8)); exit(2)
}
do {
    let made = try NewSystem.create(answers, reference: ref, to: dst)
    print("created \(made.path)")
    print("  recipes: \(made.recipes.joined(separator: ", "))")
    print("  agents:  \(made.agents.joined(separator: ", "))")
    print("  team:    \(made.team.joined(separator: ", "))")
    print("  models:  \(made.models.joined(separator: ", "))")
    print("  drafts:  \(made.drafts.count) (ghost)\(made.drafts.map { "\n    " + $0 }.joined())")
} catch {
    FileHandle.standardError.write(Data("oneroof-new-system: \((error as? LocalizedError)?.errorDescription ?? "\(error)")\n".utf8))
    exit(1)
}
