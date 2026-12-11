import Foundation
import OneRoofCore

// LAB-2955 · `oneroof-flashback`: the Flashback nightly run, headless (the `flashback-nightly` loop's check runs it).
//   oneroof-flashback digest [--no-linear] [--cap <usd>]   archive sessions, gather the last 24 h, write digest/<date>.json
//   oneroof-flashback ingest [--days N]                    only archive sessions
//   oneroof-flashback register-loop [--tool <path>] [--run-now]   register the nightly loop (and run it now)
//   oneroof-flashback golden                               run the golden days (exit 1 on any failure)
//   oneroof-flashback show [<date>]                        print a digest's lines
// Everything stays on this Mac (~/Library/Application Support/One Roof/flashback).

var args = Array(CommandLine.arguments.dropFirst())
let cmd = args.isEmpty ? "digest" : args.removeFirst()
func flag(_ n: String) -> Bool { args.contains(n) }
func value(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }

// The projects folder: ONEROOF_PROJECTS, else ~/Projects (as the app's default).

switch cmd {
case "digest":
    var o = FlashbackNightly.Options()
    o.useLinear = !flag("--no-linear")
    if let c = value("--cap").flatMap(Double.init) { o.capUSD = c }
    do {
        let r = try FlashbackNightly.run(o)
        let c = r.digest.counts
        print("flashback: \(r.digest.date) · \(c.sessions) sessions · \(c.commits) commits · \(c.shipped) shipped · \(c.loopRuns) loop runs (\(c.loopFailures) failed) · \(c.drift) drift · \(c.learned) learned")
        print("flashback: archive read \(r.ingest.read) transcripts (\(r.ingest.skipped) unchanged), \(r.ingest.archived) sessions updated")
        for n in r.digest.notes { print("flashback: note: \(n)") }
        print("flashback: model pass off · cap $\(String(format: "%.2f", r.digest.model.capUSD)) · spent $\(String(format: "%.2f", r.digest.model.spentUSD)) · \(String(format: "%.1f", r.digest.seconds ?? 0)) s")
        print("flashback: wrote \(r.path)")
    } catch {
        FileHandle.standardError.write(Data("flashback: \(error)\n".utf8)); exit(1)
    }
case "ingest":
    do {
        let a = try FlashbackArchive()
        let r = a.ingest(days: Int(value("--days") ?? "") ?? 7)
        print("flashback: read \(r.read), unchanged \(r.skipped), archived \(r.archived); \(a.count) sessions in the archive")
    } catch { FileHandle.standardError.write(Data("flashback: \(error)\n".utf8)); exit(1) }
case "register-loop":
    // Register the flashback-nightly loop (05:00) with this tool as its check (the app does this itself at launch).
    let me = URL(fileURLWithPath: value("--tool") ?? CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath().path
    do {
        let store = LoopStore(root: LoopStore.defaultRoot, builtIns: [], fileLoops: [])
        print("flashback: loop \(FlashbackLoop.id): " + (try FlashbackLoop.ensure(store: store, tool: me, repoPath: LoopBuiltIns.defaultRepoPath())))
        if flag("--run-now") {
            _ = try store.update(FlashbackLoop.id) { $0 = LoopController.runNow($0) }
            print("flashback: run requested: roofd starts it within 30 s")
        }
    } catch { FileHandle.standardError.write(Data("flashback: \(error)\n".utf8)); exit(1) }
case "golden":
    var failed = 0
    for d in FlashbackGoldenDays.all {
        let (_, rep) = FlashbackGoldenDays.run(d)
        print(rep.summary)
        if !rep.passed { failed += 1 }
    }
    exit(failed == 0 ? 0 : 1)
case "show":
    guard let d = (args.first.flatMap { Flashback.read(date: $0) }) ?? Flashback.latest() else { print("flashback: no digest yet"); exit(1) }
    print("Flashback \(d.date)")
    for s in Flashback.Section.allCases {
        let items = d.items(s)
        guard !items.isEmpty else { continue }
        print("\n\(s.title.uppercased())")
        for i in items { print("  · \(i.text)" + (i.sources.isEmpty ? "" : "  [" + i.sources.prefix(3).map(\.label).joined(separator: ", ") + (i.sources.count > 3 ? ", +\(i.sources.count - 3)" : "") + "]")) }
    }
default:
    print("usage: oneroof-flashback digest [--no-linear] [--cap <usd>] | ingest [--days N] | register-loop [--tool <path>] [--run-now] | golden | show [<date>]")
    exit(2)
}
