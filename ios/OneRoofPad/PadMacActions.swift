import SwiftUI

// ONR-98 (iPad 1.4.1, helper 0.23.0, One Roof for Mac 2.2.6) · the actions only the Mac's app can take, asked from the
// iPad: Go on / Stop reviews (G-02), rename, stickers and attach issue (G-15), a session started with an adversarial
// review and helpers (G-09), and a Work plan and Start (G-18). The helper hands each to the app through its request
// folder and returns the app's own answer; with the app closed or older, the iPad says so and nothing happens.

struct MacAppStatus: Codable, Equatable {
    let reading: Bool
    let version: String?
    let actions: [String]
    let note: String?
    /// ONR-154 (helper 0.23.2): session.new passes the Crew on, and the Mac's companion roles.
    var crewArgs: Bool? = nil
    var roles: [CrewRole]? = nil
    func can(_ a: String) -> Bool { reading && actions.contains(a) }
}

extension BridgeClient {
    func macActions() async throws -> MacAppStatus { try await request("GET", "/api/mac/actions") }
    func review(_ id: String, _ action: String) async throws -> MacAnswer {
        try await request("POST", "/api/sessions/\(MacActions.path(id))/review", body: ["action": action])
    }
    func rename(_ id: String, _ name: String) async throws -> MacAnswer {
        try await request("POST", "/api/sessions/\(MacActions.path(id))/rename", body: ["name": name])
    }
    func sticker(_ id: String, _ sticker: String) async throws -> MacAnswer {
        try await request("POST", "/api/sessions/\(MacActions.path(id))/sticker", body: ["sticker": sticker])
    }
    func attachIssue(_ id: String, _ key: String) async throws -> MacAnswer {
        try await request("POST", "/api/sessions/\(MacActions.path(id))/issue", body: ["issue": key])
    }
    func macSession(_ body: [String: Any]) async throws -> MacAnswer { try await request("POST", "/api/mac/session", body: body) }
    func workPlan(_ body: [String: Any]) async throws -> MacAnswer { try await request("POST", "/api/work/plan", body: body) }
    func workStart(_ body: [String: Any]) async throws -> MacAnswer { try await request("POST", "/api/work/start", body: body) }
    /// R4: read only (helper 0.23.1+); an older helper answers 404 and nothing is sent as a Start.
    func workStatus(_ op: String) async throws -> MacAnswer { try await request("GET", "/api/mac/requests/\(MacActions.path(op))") }
}

enum MacActions {
    static let helper = "0.23.1"
    /// R4: one Mac's identity in pending records (its key when paired with keys, else its name).
    static func id(_ p: Pairing) -> String { WorkSheetBinding.macId(macKey: p.macKey, token: p.token, name: p.name) }
    /// Row ids may hold ":" (tmux:…, herdr:…): percent-encode everything but unreserved characters.
    static func path(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? id
    }
    static func explain(_ error: Error) -> String {
        DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: helper)
    }
    /// The stickers the iPad offers (the Mac's pickable built-ins; Next and Do not use have their own buttons there).
    static let stickers = [("wip", "WIP"), ("parked", "Parked"), ("important", "Important"), ("blocked", "Blocked"),
                           ("review", "Review"), ("idea", "Idea"), ("bug", "Bug"), ("research", "Research"),
                           ("low", "Low"), ("shipped", "Shipped")]
    /// Review phases where the loop is still running (Stop reviews applies).
    static func running(_ phase: String) -> Bool { !["inactive", "passed", "needsDecision", "stopped"].contains(phase) }
}

// MARK: - G-02 · the hold bar

/// Above an open session whose review loop runs: its phase, and Go on / Stop reviews (done by the Mac's app).
struct PadReviewHoldBar: View {
    @Environment(AppModel.self) private var model
    let session: RemoteSession
    @State private var status: MacAppStatus?
    @State private var busy = false
    @State private var note: String?

    var body: some View {
        if let loop = session.reviewLoop, MacActions.running(loop.phase) {
            let holding = loop.phase == "reviewing"
            HStack(spacing: 10) {
                Image(systemName: holding ? "pause.circle.fill" : "shield.lefthalf.filled").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(holding ? "On hold: waiting for the adversarial review · round \(loop.round) of \(loop.maxRounds)"
                                 : "Adversarial review on · \(loop.phase) · round \(loop.round) of \(loop.maxRounds)")
                        .font(.footnote.weight(.semibold)).lineLimit(1)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    else if let s = status, !s.reading { Text(s.note ?? "Open One Roof on the Mac.").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 6)
                if status?.can("review.goOn") == true, holding {
                    Button("Go on with the verdicts in hand") { act("goOn") }.disabled(busy)
                        .accessibilityHint("Stop waiting for reviewers still at work; findings already in still go to the agent")
                }
                if status?.can("review.stop") == true {
                    Button("Stop reviews", role: .destructive) { act("stop") }.disabled(busy)
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.orange.opacity(0.10))
            .task(id: session.id) { await load() }
            .accessibilityElement(children: .contain)
        }
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        status = try? await c.macActions()
    }

    private func act(_ a: String) {
        guard let c = model.client(for: session) else { return }
        busy = true
        Task {
            do { note = try await c.review(session.id, a).text } catch { note = MacActions.explain(error) }
            busy = false
            await model.refresh()
        }
    }
}

// MARK: - G-15 · rename, stickers, attach issue

/// The open session's ⋯ menu: what the Mac's session row menu does, done by the Mac's app.
struct PadSessionActionsMenu: View {
    @Environment(AppModel.self) private var model
    let session: RemoteSession
    @State private var status: MacAppStatus?
    @State private var renaming = false
    @State private var attaching = false
    @State private var text = ""
    @State private var note: String?

    private var has: Set<String> { Set((session.tags ?? []).map { $0.id.lowercased() }) }

    var body: some View {
        Menu {
            if let s = status, !s.reading {
                Text(s.note ?? "Open One Roof on the Mac to change this session.")
            }
            if status?.can("session.rename") == true {
                Button("Rename…", systemImage: "pencil") { text = session.name ?? session.label; renaming = true }
            }
            if status?.can("session.sticker") == true {
                Menu("Stickers") {
                    ForEach(MacActions.stickers, id: \.0) { id, label in
                        Button { run { try await $0.sticker(session.id, id) } } label: {
                            if has.contains(id) { Label(label, systemImage: "checkmark") } else { Text(label) }
                        }
                    }
                }
            }
            if status?.can("session.issue") == true {
                Button("Attach issue…", systemImage: "link") { text = ""; attaching = true }
            }
            if status == nil { Text("Asking the Mac…") }
        } label: {
            Image(systemName: "ellipsis.circle").imageScale(.large).padding(.horizontal, 4)
        }
        .accessibilityLabel("Session actions")
        .task(id: session.id) { await load() }
        .alert("Rename session", isPresented: $renaming) {
            TextField("Name", text: $text)
            Button("Rename") { let n = text; run { try await $0.rename(session.id, n) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Attach a Linear issue", isPresented: $attaching) {
            TextField("e.g. ONR-98", text: $text).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("Attach") { let k = text; run { try await $0.attachIssue(session.id, k) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The session takes it as its ticket; an idle agent is told about it.") }
        .alert("One Roof on the Mac", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
            Button("OK") { note = nil }
        } message: { Text(note ?? "") }
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        status = try? await c.macActions()
    }

    private func run(_ f: @escaping (BridgeClient) async throws -> MacAnswer) {
        guard let c = model.client(for: session) else { return }
        Task {
            do {
                let a = try await f(c)
                if !a.ok || a.queued == true { note = a.text }
            } catch { note = MacActions.explain(error) }
            await model.refresh()
        }
    }
}

// MARK: - G-09 · the review strip in New Session

struct MacReviewChoice: Equatable {
    var on = false
    var reviewer = "auto"
    var rounds = 3
    var two = false
    var helpers = 0
    /// Started by the Mac's app (so its review orchestrator exists) instead of by the helper.
    var viaMac: Bool { on || helpers > 0 }
}

struct MacReviewSection: View {
    @Binding var choice: MacReviewChoice
    let status: MacAppStatus?
    /// The lead agent picked above: never offered as its own reviewer (review R1/R2).
    var lead: String = ""

    var body: some View {
        if let s = status, s.can("session.new") {
            Section {
                Toggle("Adversarial review", isOn: $choice.on)
                if choice.on {
                    Picker("Reviewer", selection: $choice.reviewer) {
                        ForEach(MacReviewers.choices(lead: lead), id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .onAppear { choice.reviewer = MacReviewers.valid(choice.reviewer, lead: lead) }
                    .onChange(of: lead) { choice.reviewer = MacReviewers.valid(choice.reviewer, lead: lead) }   // R3: never a stale tag
                    Stepper("Up to \(choice.rounds) round\(choice.rounds == 1 ? "" : "s") per change", value: $choice.rounds, in: 1...5)
                    Toggle("Two reviewers", isOn: $choice.two)
                }
                Picker("Helpers", selection: $choice.helpers) {
                    Text("Solo").tag(0); Text("Up to 2").tag(2); Text("Up to 3").tag(3); Text("Up to 5").tag(5)
                }
            } header: { Text("Review and helpers") } footer: {
                Text(choice.viaMac ? "One Roof on the Mac starts this session (seat: the agent's default account), so the review loop runs as it does there. Screenshots and an issue: attach them after it starts."
                                   : "Off: the session starts here as before.")
            }
        } else if let s = status, !s.reading {
            Section("Review and helpers") { Text(s.note ?? "Open One Roof on the Mac to start a session with a review.").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    static func body(_ c: MacReviewChoice, agent: String, folder: String, name: String, prompt: String) -> [String: Any] {
        ["agent": agent, "folder": folder, "name": name, "prompt": prompt, "review": c.on, "reviewer": MacReviewers.valid(c.reviewer, lead: agent),
         "rounds": c.rounds, "two": c.two, "subagents": c.helpers]
    }
}

// MARK: - G-18 · + New › Work…

/// Agentless work: say the work, see the Mac's plan (each step's agent, seat, model and why: a dry run), then Start.
struct PadWorkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = WorkDraft()
    @State private var preview: WorkPreview?
    @State private var steps: [MacPlanStep]?
    @State private var message: String?
    @State private var busy = false
    @State private var confirm = false
    @State private var state = WorkStartState.idle
    @State private var status: MacAppStatus?

    /// R4 (Codex #7): the Mac this sheet works with: the one a pending Start went to, else the first paired Mac.
    @State private var macId: String?
    private var macClient: BridgeClient? {
        guard let macId else { return nil }
        return model.clients.first { MacActions.id($0.pairing) == macId }
    }
    private var macName: String { macClient?.pairing.name ?? "the Mac it was sent to" }

    /// Review R1/R2: the preview on screen is for exactly these fields; an edit drops it (a new Plan is needed).
    private var stale: Bool { preview.map { !$0.matches(draft) } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                if let s = status, !s.can("work.plan") {
                    Section { Text(s.reading ? "This Mac's One Roof can't plan work yet: update it." : (s.note ?? "Open One Roof on the Mac.")).foregroundStyle(.secondary) }
                }
                Section("The work") {
                    TextField("What should get done?", text: $draft.objective, axis: .vertical).lineLimit(2...6)
                    TextField("Done when (optional)", text: $draft.doneWhen, axis: .vertical).lineLimit(1...4)
                    TextField("Folder", text: $draft.repo).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Budget (optional, e.g. 2h or $5)", text: $draft.budget).textInputAutocapitalization(.never)
                }
                .disabled(state == .pending || state == .started)
                if let message { Section { Text(message).font(.footnote) } }
                if stale { Section { Text("You changed the work after planning: Plan again before Start.").font(.footnote).foregroundStyle(.orange) } }
                if let steps, !stale {
                    Section {
                        ForEach(steps) { s in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(s.title).font(.callout.weight(.semibold))
                                    Spacer()
                                    Text(s.kind).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                }
                                Text([s.seat ?? "no seat", s.mode].compactMap { $0 }.joined(separator: " · ")).font(.caption)
                                    .foregroundStyle(s.seat == nil ? .red : .secondary)
                                if let r = s.reason, !r.isEmpty { Text(r).font(.caption2).foregroundStyle(.secondary).lineLimit(3) }
                                if !s.after.isEmpty { Text("after " + s.after.joined(separator: ", ")).font(.caption2).foregroundStyle(.tertiary) }
                            }
                        }
                    } header: { Text("Plan · \(steps.count) steps") } footer: {
                        Text("A dry run: nothing has started and no quota is spent. Start makes it agentless work on the Mac; each step starts in your permission mode for its agent.")
                    }
                }
                if state == .pending {
                    Section {
                        Button("Check again") { checkAgain() }.disabled(busy || macClient == nil)
                        Button("Forget this Start", role: .destructive) { forget() }.disabled(busy)
                    } footer: {
                        Text(macClient == nil ? "Sent to \(macName), which isn't connected now. The Start stays here until you can check it there."
                                              : "Sent to \(macName). Check again only asks what happened; it never starts the work twice.")
                    }
                }
            }
            .navigationTitle("New work")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(state == .started ? "Done" : "Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(busy && state == .idle ? "Planning…" : "Plan") { plan() }
                        .disabled(!WorkStartState.canPlan(state, busy: busy) || !draft.plannable || status?.can("work.plan") != true)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { confirm = true }.bold()
                        .disabled(!WorkStartState.canStart(state, preview: preview, current: draft, busy: busy) || status?.can("work.start") != true)
                }
            }
            .confirmationDialog("Start \(preview?.steps.count ?? 0) steps on the Mac?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Start") { start() }
            } message: { Text("Each step starts as a session and uses its seat's quota.") }
            .task {
                // R3: a Start sent earlier and not answered comes back as pending (same op), never as a fresh plan.
                // R4/R5: a pending Start belongs to the Mac it was sent to; another Mac never gets its draft or checks.
                if preview == nil { rebind() }
            }
            .task(id: macId) { status = try? await macClient?.macActions() }   // R5: status follows the bound Mac
        }
    }

    private func plan() {
        guard let c = macClient else { return }
        let asked = draft
        busy = true
        preview = nil; steps = nil; state = .idle   // R3: a refused or unknown Start can be planned again
        Task {
            do {
                let a = try await c.workPlan(asked.body)
                steps = a.steps; message = a.text
                preview = WorkPreview(draft: asked, answer: a, mac: MacActions.id(c.pairing))   // the fields and the Mac, as asked
            } catch { message = MacActions.explain(error); steps = nil }
            busy = false
        }
    }

    /// Start: pending (and remembered) BEFORE it is sent, so a lost answer is reconciled with the same op, never resent
    /// as new work (R3). Only an answer moves it on; a failure to hear back stays pending.
    private func start() {
        guard let p = preview, let c = model.clients.first(where: { MacActions.id($0.pairing) == p.mac }) else { return }
        state = .pending
        PendingStart(p).save()
        let body: [String: Any] = p.startBody
        send { try await c.workStart(body) }
    }

    /// Check again: only the operation id, to the read-only status route of the Mac it was sent to (R4).
    private func checkAgain() {
        guard let p = preview, let c = model.clients.first(where: { MacActions.id($0.pairing) == p.mac }) else { return }
        let op = p.op
        send(checking: true) { try await c.workStatus(op) }
    }

    /// The owner gives up on a Start they can no longer check (its Mac is gone); the Mac may still run it.
    private func forget() {
        if let p = preview { PendingStart.clear(mac: p.mac, op: p.op) }
        preview = nil; steps = nil; state = .idle
        rebind()   // R5 (Antigravity #1): the next pending Start, or the first paired Mac; status reloads with macId
        if state == .idle { message = "Forgotten here. If that Mac got the Start, it still runs it: check its Work window." }
    }

    /// Binds the sheet to the oldest pending Start's Mac, else to the first paired Mac.
    private func rebind() {
        let (mac, pending) = WorkSheetBinding.pick(PendingStart.all(), fallback: model.client.map { MacActions.id($0.pairing) })
        macId = mac
        if let p = pending {
            draft = p.draft; preview = WorkPreview(pending: p); steps = p.steps; state = .pending
            message = p.mac == PendingStart.unknownMac
                ? "A Start from an earlier version of this app is waiting, and which Mac it went to wasn't recorded. Check each Mac's Work window, then Forget it here."
                : "A Start sent earlier is waiting for the Mac's answer."
        }
    }

    private func send(checking: Bool = false, _ call: @escaping () async throws -> MacAnswer) {
        let sent = preview
        busy = true
        Task {
            do {
                let a = try await call()
                message = a.text
                state = WorkStartState.after(a)
                if state != .pending, let p = sent { PendingStart.clear(mac: p.mac, op: p.op) }
                if state == .refused || state == .unknown { preview = nil }   // a new preview is needed
                if let s = a.steps { steps = s }
            } catch {
                let m = error.localizedDescription
                message = checking && (m.contains("404") || m.lowercased().contains("not found"))
                    ? "This Mac's helper is too old to check a Start (update it with bridge/install.sh). Nothing was sent again."
                    : MacActions.explain(error) + " The Start may have reached the Mac: Check again before anything else."
            }
            busy = false
            await model.refresh()
        }
    }
}
