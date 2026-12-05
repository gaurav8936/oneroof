import Foundation
import OneRoofCore

// LAB-2639 · LAB-2640 · V2 F9 batch 3 · `oneroof-harness`: the Harness hooks headless. Every command prints one JSON
// document per step (with `step` and `ok`) on stdout; with --events the event stream follows, one JSON line per event.
//
//     oneroof-harness <project> open <workbench>                      (recipe:<id> | triggers | watch | team | path | models | exam-runs | pipeline | composer | system-map)
//     oneroof-harness <project> check <workbench>
//     oneroof-harness <project> edit <recipe> '<json edit>' [--save]   ({"op": "set-wire-says", "wire": "a>b", "says": "…"} …)
//     oneroof-harness <project> rehearse <recipe> <sample>
//     oneroof-harness <project> request <sample>
//     oneroof-harness <project> exam <set>
//     oneroof-harness <project> package
//     oneroof-harness <project> e2e <sample> [--exam <set>]           request → rehearse → exam → package
//     oneroof-harness <project> coverage                              the project's coverage of the 85 capabilities
//     oneroof-harness <project> templates-export [--out DIR]          templates/ (built-ins and the project's own)
//     oneroof-harness <dir> templates-read                            what a templates/ folder holds (and refuses)
//     oneroof-harness <project> import-blueprint <file|--example> [--save]  a factory blueprint as a draft recipe with ghosts
//
// The emulator is in process and every model answers from its recordings: no paid call is made. Exit 0 = every step
// ok, 1 = a step refused, 2 = usage.

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: oneroof-harness <project> (open|check <workbench> | edit <recipe> <json> [--save] | rehearse <recipe> <sample> | request <sample> | exam <set> | package | e2e <sample> [--exam <set>] | coverage | templates-export [--out DIR] | templates-read | import-blueprint <file|--example> [--save]) [--events]\n".utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { usage() }
let project = URL(fileURLWithPath: args.removeFirst()).standardizedFileURL.path
let command = args.removeFirst()
let events = args.contains("--events"); args.removeAll { $0 == "--events" }
let save = args.contains("--save"); args.removeAll { $0 == "--save" }
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
}

func emit(_ v: JSONValue) { print(v.pretty) }
func emitAll(_ rs: [HarnessResult], _ wb: HeadlessWorkbench?) -> Never {
    for r in rs { emit(r.json) }
    if events, let wb { for e in wb.history() { print(e.json.text) } }
    exit(rs.allSatisfy(\.ok) ? 0 : 1)
}

extension HeadlessWorkbench { func history() -> [WorkbenchEvent] { events.history } }

// Commands that need no emulator.
switch command {
case "coverage":
    let c = CapabilityOverlay.coverage(project: project)
    emit(.object(["step": "coverage", "ok": true, "exercised": .number(Double(c.count)), "of": .number(Double(c.total)), "line": .string(c.line),
                  "by_stage": .object(Dictionary(uniqueKeysWithValues: Blueprint.stages.map { ($0.rawValue, .number(Double(c.byStage($0).lit))) })),
                  "dark": .array(c.dark.map { .string($0.id) })]))
    exit(0)
case "templates-export":
    let out = option("--out") ?? project
    do {
        let files = try Templates.export(to: out, project: FileManager.default.fileExists(atPath: project + "/system.yaml") ? project : nil)
        emit(.object(["step": "templates-export", "ok": true, "files": .array(files.map { .string($0) })])); exit(0)
    } catch { emit(.object(["step": "templates-export", "ok": false, "reason": .string("\(error)")])); exit(1) }
case "templates-read":
    let lib = Templates.read(project)
    emit(.object(["step": "templates-read", "ok": .bool(lib.refused.isEmpty), "recipe_types": .array(lib.recipes.map { .string($0.id) }),
                  "agent_types": .array(lib.agents.map { .string($0.id) }), "refused": .array(lib.refused.map { .string($0) })]))
    exit(lib.refused.isEmpty ? 0 : 1)
case "import-blueprint":
    guard let src = args.first else { usage() }
    let text = src == "--example" ? FactoryBlueprintImport.example : ((try? String(contentsOfFile: src, encoding: .utf8)) ?? "")
    do {
        let imp = try FactoryBlueprintImport.read(text)
        var o: [String: JSONValue] = ["step": "import-blueprint", "ok": true, "recipe": .string(imp.recipeId),
                                      "blocks": .array(imp.graph.blocks.map { .string($0.id) }), "ghosts": .array(imp.graph.ghosts.map { .string($0.id) }),
                                      "to_fix": .array(imp.unknowns.map { .object(["kind": .string($0.kind.rawValue), "target": .string($0.target), "said": .string($0.said)]) }),
                                      "ignored": .array(imp.ignored.map { .string($0) })]
        if save { o["saved"] = .string(try imp.save(project: project)) }
        emit(.object(o)); exit(0)
    } catch { emit(.object(["step": "import-blueprint", "ok": false, "reason": .string((error as? LocalizedError)?.errorDescription ?? "\(error)")])); exit(1) }
default: break
}

let wb: HeadlessWorkbench
do { wb = try HeadlessWorkbench(project: project, store: RunStore(base: NSTemporaryDirectory() + "oneroof-harness-runs", key: "harness")) } catch {
    emit(.object(["step": "open", "ok": false, "reason": .string("no system project at \(project): \(error)")])); exit(1)
}
switch command {
case "open": guard let w = args.first else { usage() }; emitAll([wb.open(HarnessWorkbench(w))], wb)
case "check": guard let w = args.first else { usage() }; emitAll([wb.check(HarnessWorkbench(w))], wb)
case "edit":
    guard args.count >= 2, let v = try? JSONValue(data: Data(args[1].utf8)), let e = WorkbenchEdit(json: v) else { usage() }
    let w = HarnessWorkbench(args[0])
    var rs = [wb.edit(w, e)]
    if save && rs[0].ok { rs.append(wb.save(w)) }
    rs.append(wb.check(w))
    emitAll(rs, wb)
case "rehearse": guard args.count >= 2 else { usage() }; emitAll([wb.rehearse(HarnessWorkbench(args[0]), sample: args[1])], wb)
case "request": guard let s = args.first else { usage() }; emitAll([wb.request(sample: s)], wb)
case "exam": guard let s = args.first else { usage() }; emitAll([wb.exam(set: s)], wb)
case "package": emitAll([wb.package()], wb)
case "e2e":
    let set = option("--exam")
    guard let s = args.first else { usage() }
    emitAll(wb.endToEnd(sample: s, exam: set), wb)
default: usage()
}
