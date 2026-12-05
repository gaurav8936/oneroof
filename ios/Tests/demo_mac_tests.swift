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
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
