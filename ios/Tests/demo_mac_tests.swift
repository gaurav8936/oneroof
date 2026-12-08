// LAB-2745 · every demo-Mac answer decodes into the app's own models (the same decode the app does).
import Foundation
var failures = 0
func check<T: Decodable>(_ t: T.Type, _ method: String, _ path: String, body: [String: Any]? = nil, _ ok: (T) -> Bool = { _ in true }) {
    do {
        let data = try DemoMac.respond(method, path, body.map { try! JSONSerialization.data(withJSONObject: $0) })
        let v = try JSONDecoder().decode(T.self, from: data)
        if ok(v) { print("ok   \(method) \(path)") } else { failures += 1; print("FAIL \(method) \(path): unexpected value") }
    } catch { failures += 1; print("FAIL \(method) \(path): \(error)") }
}
struct SessionList: Codable { let sessions: [RemoteSession] }
struct ProjectList: Codable { let projects: [Project] }
struct SeatList: Codable { let seats: [Seat] }
struct OK: Codable { let ok: Bool? }
struct Search: Decodable { let results: [RemoteSession] }
struct Issues: Codable { let issues: [Ticket] }
struct Conv: Codable {   // ConversationMap.swift's Conversation (SwiftUI file), same fields
    struct Item: Codable { let id: String; let kind: String; let title: String; let at: Double?; let ok: Bool?; var text: String? }
    struct Turn: Codable { let id: String; let kind: String; let title: String; let at: Double?; let text: String?; var items: [Item] }
    let agent: String?; var milestones: [Turn]; let total: Int; let first: Int?; let last: Int?
}

check(Hello.self, "GET", "/api/hello") { $0.name == "Demo Mac" }
check(SessionList.self, "GET", "/api/sessions") { $0.sessions.count == 3 && $0.sessions[0].wantsYou }
check(SessionList.self, "GET", "/api/sessions?older=1")
check(ProjectList.self, "GET", "/api/projects")
check(SeatList.self, "GET", "/api/seats")
check(PushState.self, "GET", "/api/push") { !$0.enabled }
check(Search.self, "GET", "/api/search?q=billing") { $0.results.count == 1 }
check(Issues.self, "GET", "/api/issues?q=x")
for id in ["demo-checkout", "demo-billing", "demo-docs"] {
    check(Screen.self, "GET", "/api/sessions/\(id)/screen?lines=400") { !$0.text.isEmpty }
    check(Changes.self, "GET", "/api/sessions/\(id)/changes") { !$0.files.isEmpty }
    check(FileDiff.self, "GET", "/api/sessions/\(id)/changes/file?path=src/checkout/total.ts") { $0.diff.contains("@@") }
    check(SessionContext.self, "GET", "/api/sessions/\(id)/context")
    check([Port].self, "GET", "/api/sessions/\(id)/ports")
    check(Timeline.self, "GET", "/api/sessions/\(id)/timeline") { !$0.milestones.isEmpty }
    check(Timeline.self, "GET", "/api/sessions/\(id)/timeline?since=m0")
    check(StepDetail.self, "GET", "/api/sessions/\(id)/timeline/steps/m0s0")
    check(Conv.self, "GET", "/api/sessions/\(id)/conversation?m=m0&around=2&compact=1") { $0.total > 0 }
    check(OK.self, "POST", "/api/sessions/\(id)/interrupt", body: [:])
}
check(Question.self, "GET", "/api/sessions/demo-checkout/question") { $0.choices.count == 3 }
check(OK.self, "POST", "/api/sessions/demo-checkout/input", body: ["text": "1", "submit": false])
check(SessionList.self, "GET", "/api/sessions") { !$0.sessions[0].wantsYou }   // answered: no longer needs you
if (try? DemoMac.respond("GET", "/api/sessions/demo-checkout/question", nil)) != nil { failures += 1; print("FAIL question still open after answer") }
if (try? DemoMac.respond("POST", "/api/sessions", nil)) != nil { failures += 1; print("FAIL demo started a session") }

// LAB-2778 · Face ID: unsafe answers, and any yes to a risky question (helper flag or the phone's own check)
let yes = Question.Choice(label: "Yes", text: "1", key: nil, safe: true)
let always = Question.Choice(label: "Yes, and don't ask again", text: "2", key: nil, safe: false)
let no = Question.Choice(label: "No, tell Claude what to do", text: nil, key: "escape", safe: true)
let plain = Question(text: "Run npm test in ~/code/shop-app?", choices: [yes, always, no])
let risky = Question(text: "Run rm -rf build/ dist/?", choices: [yes, always, no])
var flagged = Question(text: "Do you want to proceed?", choices: [yes, no]); flagged.risky = true
func ok(_ c: Bool, _ what: String) { if c { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") } }
ok(!plain.needsFaceID(yes), "plain yes: no Face ID")
ok(plain.needsFaceID(always), "always allow: Face ID")
ok(risky.needsFaceID(yes), "yes to rm -rf: Face ID (phone's own check)")
ok(!risky.needsFaceID(no), "no to rm -rf: no Face ID")
ok(flagged.needsFaceID(yes), "yes when the Mac flags risky: Face ID")
// LAB-2828 / 2829 · Files: the list decodes, a PDF comes over in chunks into the cache byte for byte, the filters and days
struct FileListT: Codable { let files: [RoofFile] }
check(FileListT.self, "GET", "/api/files") { $0.files.count == 2 && $0.files[0].shared }
check(FileListT.self, "GET", "/api/sessions/demo-billing/files") { $0.files.map(\.name) == ["invoices-before-after.csv"] }
check(RoofFile.self, "GET", "/api/files/d0c0ffee00000000aaaa") { $0.kindLabel == "PDF" && $0.symbol == "doc.richtext" }
check(FileThumb.self, "GET", "/api/files/d0c0ffee00000000aaaa/thumb") { $0.png == nil }
do {
    let demo = BridgeClient(pairing: DemoMac.pairing)
    let list = try await demo.files()
    let pdf = list.first { $0.kind == "pdf" }!
    FileCache.removeVersions(of: pdf)
    final class Seen: @unchecked Sendable { var v: [Double] = [] }
    let seen = Seen()
    let url = try await FileCache.download(pdf, client: demo) { seen.v.append($0) }.url
    let data = try Data(contentsOf: url)
    ok(data == DemoMac.demoFiles[0].data, "PDF downloaded byte for byte (\(data.count) bytes)")
    ok(data.starts(with: Data("%PDF-1.4".utf8)) && String(decoding: data.suffix(6), as: UTF8.self).contains("%EOF"), "the demo PDF is a PDF")
    ok(seen.v.last == 1, "progress reaches 1")
    ok(FileCache.local(pdf) == url, "cached: opens again without the Mac")
    ok(url.lastPathComponent == "Checkout test report.pdf" && url.path.contains("/Demo Mac/"), "cached under the Mac and its name")
    FileCache.removeVersions(of: pdf)
    ok(FileCache.local(pdf) == nil, "removed from this iPhone")
    // review: a dropped connection keeps what came over; the next try resumes and the result is still byte for byte
    let whole = DemoMac.demoFiles[0].data
    try FileManager.default.createDirectory(at: FileCache.partial(pdf).deletingLastPathComponent(), withIntermediateDirectories: true)
    try whole.prefix(300).write(to: FileCache.partial(pdf))
    final class Offsets: @unchecked Sendable { var first: Double? }
    let o = Offsets()
    let resumed = try await FileCache.download(pdf, client: demo) { p in if o.first == nil { o.first = p } }
    ok(try Data(contentsOf: resumed.url) == whole, "resumed download is byte for byte")
    ok((o.first ?? 0) > 0.3, "resume starts after what came over (first progress \(o.first ?? 0))")
    ok(!FileManager.default.fileExists(atPath: FileCache.partial(pdf).path), "the partial file is gone once complete")
    FileCache.removeVersions(of: pdf)
} catch { failures += 1; print("FAIL files download: \(error)") }
ok(FileCache.safe("../x/y.pdf") == ".._x_y.pdf" && FileCache.safe("..") == "file", "cache names can't leave the folder")
let sample = DemoMac.demoFiles.map { f -> RoofFile in
    let d = try! JSONSerialization.data(withJSONObject: f.row)
    return try! JSONDecoder().decode(RoofFile.self, from: d)
}
ok(FileFilter.pdf.matches(sample[0]) && !FileFilter.pdf.matches(sample[1]) && FileFilter.sheets.matches(sample[1]), "filters")
ok(FileFilter.allCases.allSatisfy { $0 == .all || $0.matches(sample[0]) == ($0 == .pdf) }, "a PDF is only in PDFs (and All)")
let nowD = Date()
ok(FileDay.of(nowD, now: nowD) == .today && FileDay.of(nowD.addingTimeInterval(-86400), now: nowD) == .yesterday
   && FileDay.of(nowD.addingTimeInterval(-3 * 86400), now: nowD) == .week && FileDay.of(nowD.addingTimeInterval(-30 * 86400), now: nowD) == .earlier, "day groups")
ok(FileDay.group(sample, now: nowD).first?.0 == .today, "grouped: today first")
func fake(_ id: String, _ path: String, shared: Bool = false, kind: String = "image") -> RoofFile {
    RoofFile(id: id, name: (path as NSString).lastPathComponent, path: path, ext: "png", kind: kind, mime: nil, size: 1,
             modified: 1, version: "1-1", source: shared ? "shared" : "folder", sid: "s1", note: nil)
}
let run = (1...5).map { fake("r\($0)", "~/app/shots/s\($0).png") }
let mixed = [fake("a", "~/app/out/report.pdf", kind: "pdf")] + run + [fake("s", "~/app/shots/sent.png", shared: true)]
let b = FileEntry.bundle(mixed)
ok(b.count == 3, "five screenshots in one folder fold into one row (the shared one stays apart)")
if case .folder(let dir, let fs) = b[1] { ok(dir == "~/app/shots" && fs.count == 5, "the folded row holds all five") } else { ok(false, "folded row") }
ok(FileEntry.bundle(Array(run.prefix(3))).count == 3, "three files stay separate")
ok(FileEntry.summary(run) == "5 images" && FileEntry.summary([mixed[0]] + run) == "5 images and 1 PDF", "folder summary")

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
