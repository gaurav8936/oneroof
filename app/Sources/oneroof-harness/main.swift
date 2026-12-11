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
//     oneroof-harness <project> train-router <run folder>...           Train › Router headless: router.json + router-exam.json (LAB-3044)
//     oneroof-harness <project> tools-test [--record]                 every project tool's contract and fixtures (Tools › Tests)
//     oneroof-harness <project> coverage                              the project's coverage of the 85 capabilities
//     oneroof-harness <project> templates-export [--out DIR]          templates/ (built-ins and the project's own)
//     oneroof-harness <dir> templates-read                            what a templates/ folder holds (and refuses)
//     oneroof-harness <project> import-blueprint <file|--example> [--save]  a factory blueprint as a draft recipe with ghosts
//     oneroof-harness <project> fire-due [--state DIR] [--now ISO]    fire the due schedules on the project's emulator (the launchd job)
//     oneroof-harness <project> launchd-job [--out DIR] [--interval S] [--executable PATH]  WRITE the launchd agent (never installs it)
//     … request | exam | e2e … --target URL [--token T]               against a connected runtime instead of the in-process emulator
//
// The emulator is in process and every model answers from its recordings: no paid call is made. Exit 0 = every step
// ok, 1 = a step refused, 2 = usage.

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: oneroof-harness <project> (open|check <workbench> | edit <recipe> <json> [--save] | rehearse <recipe> <sample> | request <sample> | exam <set> | package | e2e <sample> [--exam <set>] | coverage | templates-export [--out DIR] | templates-read | import-blueprint <file|--example> [--save] | fire-due [--state DIR] [--now ISO] | launchd-job [--out DIR] [--interval S] [--executable PATH]) [--events]\n".utf8))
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
case "train-router":
    // Lab 3 · Train › Router headless (LAB-3008, LAB-3044): train router v0 from experiment run folders, examine each
    // step against the baselines, write <project>/train/registry/router.json + router-exam.json. No model calls.
    let runs = args.compactMap { ExperimentRun.load(URL(fileURLWithPath: $0).standardizedFileURL.path) }
    guard !runs.isEmpty, runs.count == args.count else {
        emit(.object(["step": "train-router", "ok": false, "reason": .string("give one or more experiment run folders (each with experiment.json and runs.jsonl); read \(runs.count) of \(args.count)")]))
        exit(1)
    }
    do {
        let (r, exams, folder) = try RouterStore.trainAndSave(runs: runs, projectRoot: project, dataDir: EvalEngine.dataDir)
        let steps: [JSONValue] = r.steps.map { s in
            let d = r.decide(step: s.step)
            return .object(["step": .string(s.step), "task_type": .string(s.taskType), "incumbent": .string(s.incumbent),
                            "chosen": .string(d.model), "why": .string(d.why), "fallback": .bool(d.fallback),
                            "admitted": .array(s.candidates.filter { $0.state.admitted }.map { .string($0.model) })])
        }
        let ex: [JSONValue] = exams.map { e in
            .object(["step": .string(e.step), "folds": .number(Double(e.folds.count)),
                     "rows": .array(e.rows.map { .object(["policy": .string($0.policy), "quality": .number($0.quality), "cost": .number($0.cost),
                                                          "regret": .number($0.regret), "invalid_rate": .number($0.invalidRate)]) })])
        }
        emit(.object(["step": "train-router", "ok": true, "router": .string(RouterStore.routerPath(folder)),
                      "exam": .string(RouterStore.examPath(folder)), "runs": .number(Double(runs.count)),
                      "scored_cells": .number(Double(runs.reduce(0) { $0 + $1.scoredCount })), "steps": .array(steps), "exams": .array(ex)]))
        exit(0)
    } catch {
        emit(.object(["step": "train-router", "ok": false, "reason": .string("\(error)")]))
        exit(1)
    }
case "tools-test":
    // Lab 3 · the Tools place's Tests tab headless (LAB-2963): every project tool's contract and fixtures; with --record
    // each passing real answer of a safe tool is kept as a recording for the emulator. Exit 1 if any tool fails.
    let record = args.contains("--record")
    let catalog = ToolCatalog.load(project: project)
    let reports = ToolConformance.runAll(project: project, catalog: catalog, runner: ToolRunner(project: project), record: record)
    for r in reports {
        emit(.object(["step": "tools-test", "tool": .string(r.tool), "ok": .bool(r.pass), "line": .string(r.line),
                      "contract_problems": .array(r.contractProblems.map { .string($0) }),
                      "fixtures": .array(r.results.map { .object(["name": .string($0.fixture), "pass": .bool($0.pass), "source": .string($0.source.rawValue),
                                                                  "problems": .array($0.problems.map { .string($0) })]) })]))
    }
    exit(!reports.isEmpty && reports.allSatisfy(\.pass) ? 0 : 1)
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
case "fire-due":
    // LAB-2788 · what the launchd job runs: the due schedules, fired on the project's emulator state.
    let now = option("--now").flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
    do {
        let o = try TriggerJob.fireDue(project: project, stateDir: option("--state"), now: now)
        emit(.object(["step": "fire-due", "ok": true, "skipped": o.skipped.map(JSONValue.string) ?? .null, "state": .string(o.stateDir),
                      "fired": .array(o.fires.map { .object(["trigger": .string($0.trigger), "outcome": .string($0.outcome), "detail": .string($0.detail)]) })]))
        exit(0)
    } catch { emit(.object(["step": "fire-due", "ok": false, "reason": .string((error as? LocalizedError)?.errorDescription ?? "\(error)")])); exit(1) }
case "launchd-job":
    let exe = option("--executable") ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
    let interval = option("--interval").flatMap(Int.init) ?? LaunchdTriggerJob.defaultInterval
    do {
        let job = try LaunchdTriggerJob.forProject(project, executable: exe, interval: interval)
        let dir = option("--out") ?? job.defaultFolder
        let files = try job.write(to: dir)
        emit(.object(["step": "launchd-job", "ok": true, "label": .string(job.label), "files": .array(files.map { .string($0) }),
                      "installed": false, "install": .string("bash " + (dir as NSString).appendingPathComponent("install.sh"))]))
        exit(0)
    } catch { emit(.object(["step": "launchd-job", "ok": false, "reason": .string((error as? LocalizedError)?.errorDescription ?? "\(error)")])); exit(1) }
default: break
}

let wb: HeadlessWorkbench
do { wb = try HeadlessWorkbench(project: project, store: RunStore(base: NSTemporaryDirectory() + "oneroof-harness-runs", key: "harness")) } catch {
    emit(.object(["step": "open", "ok": false, "reason": .string("no system project at \(project): \(error)")])); exit(1)
}
// LAB-2797 · hook 10: request and exam against a connected runtime (--target URL, token from --token or ONEROOF_TARGET_TOKEN).
if let url = option("--target") {
    let token = option("--token") ?? ProcessInfo.processInfo.environment["ONEROOF_TARGET_TOKEN"]
    wb.target = SystemClient(StudioSystem(id: "harness-target", name: "connected", baseURL: url, token: token, placement: "connected"))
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
