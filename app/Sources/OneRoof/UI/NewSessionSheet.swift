import SwiftUI
import UniformTypeIdentifiers
import OneRoofCore

/// New work (⌘N): what it is (intake), what should happen, duplicate check, agent and account with the router's
/// suggestion, model · repo · start folder, done when + opening message, Advanced (args, resume, role), and when.
/// The launch path: a roofd session in the start folder with the account's environment, the agent started through the login shell →
/// opening message once the agent is ready and idle.
struct NewSessionSheet: View {
    @Environment(\.theme) private var t
    /// LAB-1571: the Project picker lists In Progress projects only, until switched off (remembered).
    @AppStorage("newSession.projectsActiveOnly") private var projectsActiveOnly = true
    @ObservedObject var model: AppModel
    /// ONR-167 · the opt-in engines' runtime as last checked (nil until checked).
    @State private var engineRuntime: ReviewEngineRuntimeStatus?
    @ObservedObject var win: WindowState
    var close: () -> Void

    enum Kind: String, CaseIterable { case session, ticket, defect, workstream }
    enum When: String, CaseIterable { case now, next, tonight, every, onDemand }

    @State private var kind: Kind = .session
    /// LAB-1514: the window the new session joins (nil = this window). Case C: sessions piled into whichever window
    /// was in front, so a busy window collected unrelated work.
    @State private var targetWindowId: String?
    @State private var ticketType: WorkKind = .deliverable
    @State private var kindTouched = false
    @State private var text = ""
    @State private var wsId = ""
    @State private var teamKey = ""
    @State private var teamWorkspaceId = ""
    @State private var projectCode = ""
    @State private var milestonesText = ""
    @State private var textForIssue = ""
    /// The picked issues (LAB-518), shared with the issue picker panel (LAB-523): the first is the session's ticket.
    @StateObject private var selection = IssueSelection()
    @State private var mark: SeatMark = .claude1
    /// LAB-3134 + LAB-3139: Routing & Model-First selection track (`Auto (Best Fit)` | `Closed-Weight` | `Open-Weight` | `Terminal`).
    @State private var modelTrack: SessionModelTrack = .auto
    @State private var selectedOpenModel: String = OpenWeightFamily.all.first?.displayName ?? "GLM-5.3-Flash"
    @State private var selectedHarness: AgentKind = .opencode
    /// LAB-3139: Multi-model subagent delegation cap (0 = solo, 2 / 3 / 5 helper models) + billing guard (subscription seats by default).
    @State private var maxSubagents: Int = 3
    @State private var allowMeteredSubagents: Bool = false
    /// LAB-3139: Closed-loop adversarial review orchestrator (coder -> cross-family reviewer -> fix -> re-verify).
    @State private var adversarialReview: Bool = true
    @State private var reviewerOverride: AgentKind? = nil
    /// ONR-131: the open-weight model of the first reviewer when it was picked on OpenCode.
    @State private var reviewerModelOverride: String? = nil
    /// ONR-131: the open-weight model an OpenCode helper runs when the lead names none.
    @State private var helperOpenModel: String = OpenWeightModels.defaultSpec
    @State private var maxReviewRounds: Int = 3
    /// ONR-87 · Crew: companions added beyond the reviewer(s), and the subagent policy (Off · Managed).
    @State private var extraCompanions: [Companion] = []
    @State private var subagentMode: SubagentMode = .off
    @State private var subagentCap: Int = 3
    @State private var subagentAllowed: Set<AgentKind> = [.claude, .codex, .kimi]
    /// ONR-87 (owner 2026-12-16, design A): the crew as one of four presets; Customize… opens the detailed editor.
    @State private var crewPreset: CrewPreset = .reviewed
    @State private var crewCustom = false
    @State private var crewEditorOpen = false
    @State private var rolePickerOpen = false
    /// ONR-82: a missing key or sign-in is said where it is needed and fixed there.
    @State private var addKeyFor: HostedProvider? = nil
    @State private var pastedKey = ""
    @State private var keyError = ""
    @State private var signedOutSeats: Set<SeatMark> = []
    @State private var signInStarted: Set<SeatMark> = []
    @State private var signInTick = 0
    /// Review R1 #4: the provider of the route picked, so a model two providers share resolves to the right one.
    @State private var selectedRouteProvider: HostedProvider? = nil
    /// ONR-48 (owner 2026-12-14): reviews usually run with two different agents at the same time.
    @State private var twoReviewers: Bool = true
    @State private var modelName = ""
    @State private var hostedConnectionID = ""
    @State private var repo = Workspace.projectsRoot
    @State private var startInRepo = false
    @State private var doneWhen = ""
    @State private var opening = ""
    /// LAB-638: the last message the sheet generated. The message counts as edited when it differs from it (or a role
    /// or self-test set it): a flag set on every change raced the sheet's own updates and could stick, which froze a
    /// stale message while the team, project or issues changed.
    @State private var generatedOpening = ""
    @State private var openingSetByHand = false
    @State private var advanced = false
    @State private var args = ""
    /// LAB-1600: the permission mode picked here; nil = the agent's mode from Settings › Permissions.
    @State private var permMode: PermissionMode?
    @State private var resumeId = ""
    @State private var roleId = ""
    @State private var roles: [Role] = []
    @State private var conversations: [Conversation] = []
    @State private var when: When = .now
    @State private var nightly = false
    @State private var everyMinutes = 60
    @State private var suggestion: RouteSuggestion?
    @State private var suggestedMark: SeatMark?
    @State private var busy = false
    @State private var error: String?
    @State private var debounce: DispatchWorkItem?
    @FocusState private var textFocused: Bool
    /// Images pasted (⌘V) or dropped into the sheet (LAB-462): saved paths, with their thumbnails.
    @State private var images: [String] = []
    @State private var thumbs: [String: NSImage] = [:]
    @State private var dropTargeted = false
    @State private var pasteMonitor: Any?
    @StateObject private var sheetWindow = WindowRef()

    private let repos = [Workspace.projectsRoot] + Workspace.listRepos()
    /// One card per agent account (LAB-1999: Codex2, … follow their agent's first card), then Terminal.
    /// LAB-3134: Gemini is omitted unless enabled in Settings › Agents › Optional / legacy CLI agents (or explicitly active).
    private var marks: [SeatMark] {
        Self.cards(model.settings.agentAccounts(), includeGemini: model.settings.enableGeminiCLI || mark.mark == .gemini)
    }

    static func cards(_ accounts: [AgentAccount], includeGemini: Bool = false) -> [SeatMark] {
        var kinds: [AgentKind] = [.claude, .codex, .kimi, .agy, .opencode, .goose]
        if includeGemini { kinds.insert(.gemini, at: 3) }
        return kinds.flatMap { k in accounts.filter { $0.agent == k }.map(\.seat) } + [.shell]
    }
    @State private var wsText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            section {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("New session").ui(20, .semibold).foregroundStyle(t.text.color)
                    Text("in \(win.name)").ui(13).foregroundStyle(t.text3.color)
                    Spacer()
                }
                // A session first (owner 10-20, LAB-242): optionally in a team, project and issue picked from what
                // exists; a new issue or project is the last item of its menu, not a mode of the sheet.
                if linked {
                    HStack(spacing: 14) {
                        teamPicker
                        workstreamPicker
                        issuePicker
                        Spacer(minLength: 0)
                    }
                }
                if model.windows.count > 1 { windowPicker }
                VStack(alignment: .leading, spacing: 6) {
                    Text("What should happen").ui(12, .semibold).foregroundStyle(t.text.color)
                    TextField("", text: $text, prompt: Text(textForIssue.isEmpty ? "e.g. Help search returns results as you type" : textForIssue))
                        .textFieldStyle(.plain).ui(15).focused($textFocused)
                        .padding(.horizontal, 12).frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.surface.color))
                        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
                            .strokeBorder(textFocused ? t.accent.color : t.separatorStrong.color, lineWidth: textFocused ? 2 : 1))
                        .onChange(of: text) { _, v in textChanged(v) }
                }
                attachments
                if let d = duplicate { duplicateBanner(d) }
                if kind == .workstream && linked { projectFields }
            }
            Hairline()
            section {
                modelFirstHeader
                modelTrackPicker
                switch modelTrack {
                case .auto:
                    autoRoutingSelector
                case .closed:
                    closedWeightSelector
                    operatorsGroup   // ONR-131: Operators apart from the coding agents
                case .openWeight:
                    openWeightSelector
                case .terminal:
                    terminalBanner
                }
                if modelTrack != .terminal {
                    crewStrip   // ONR-87 design A: four presets, Customize… for the detail
                }
                if mark.mark == .gemini { geminiKeyBanner }
                HStack(alignment: .top, spacing: 10) {
                    if agent(mark).isHosted { labelled("Hosted connection · model") { hostedMenu } }
                    else if mark != .shell && modelTrack != .auto { labelled("Model") { modelMenu } }
                    labelled("Repo") { repoMenu }
                    if !agent(mark).isHosted { labelled("Start in") { startIn } }
                    if kind == .session && !linked {
                        labelled("Project") {
                            TextField("CODE-…", text: $wsText).textFieldStyle(.plain).ui(13, mono: true)
                                .padding(.horizontal, 10).frame(height: 30)
                                .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.card.color))
                        }
                    }
                }
            }
            Hairline()
            section {
                HStack(alignment: .top, spacing: 14) {
                    // LAB-639: say what Done when is for and what it does not do.
                    labelled(doneWhenNeeded ? "Done when · required" : "Done when · optional") {
                        box($doneWhen, minHeight: 64, placeholder: "What finished looks like, e.g. \"tests pass and the feed shows newest first\"")
                            .onChange(of: doneWhen) { _, _ in refreshOpening() }
                        Text(mark == .shell ? "Kept with the session and shown in its Plan panel."
                             : "Told to the agent in the opening message and shown in the Plan panel. It never ends the session or runs last call; you decide when it is done.")
                            .ui(11.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
                    }
                    if mark != .shell {
                        labelled("Opening message · sent when the agent is ready") {
                            box($opening, minHeight: 64)
                            Text(openingTouched ? "Edited by you: your words stay; the focus and issue list still follow your picks."
                                 : "Built from the team, project, issues, what should happen and done when; it updates as you change them.")
                                .ui(11.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                DisclosureGroup(isExpanded: $advanced) { advancedFields } label: {
                    Text("Advanced").ui(12, .semibold).foregroundStyle(t.text2.color)
                }
            }
            Hairline()
            // One row when it fits; otherwise When on top and the buttons below (LAB-472: "Create issue, launch"
            // made the fixed-size row wider than the sheet, which then overflowed off both edges).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { whenRow; Spacer(); actionButtons }
                VStack(alignment: .leading, spacing: 12) {
                    whenRow
                    HStack(spacing: 10) { Spacer(); actionButtons }
                }
            }
            .padding(.horizontal, 26).padding(.vertical, 16)
        }
        .frame(width: 820)
        .background(t.window.color)
        .background(WindowReader(ref: sheetWindow))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(dropTargeted ? t.accent.color : .clear, lineWidth: 2).allowsHitTesting(false))
        .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted, perform: drop)
        .onAppear(perform: appear)
        .task(id: "\(mark)|\(modelTrack)|\(signInTick)") { await refreshSignIn() }   // ONR-82
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in signInTick += 1 }
        .sheet(item: $addKeyFor) { p in addKeySheet(p) }   // ONR-82
        .onAppear(perform: installPaste)
        .onDisappear(perform: removePaste)
        .onDisappear { IssuePickerPanel.close() }
        .onChange(of: model.workstreams) { _, _ in defaultWorkstream(); refreshOpening() }
        // LAB-638: the opening follows the team, project and kind however they change (the last-used project and team
        // are picked in on open, and the team names arrive from Linear later).
        .onChange(of: wsId) { _, _ in refreshOpening() }
        .onChange(of: teamKey) { _, _ in refreshOpening() }
        .onChange(of: kind) { _, _ in refreshOpening() }
        .onReceive(model.$linearTeams.dropFirst()) { _ in DispatchQueue.main.async { refreshOpening() } }
        .onReceive(model.$issues) { all in selfTestPick(all) }
        .onReceive(selection.$issues.dropFirst()) { _ in DispatchQueue.main.async { selectionChanged() } }
        .onReceive(selection.$newKind.compactMap { $0 }) { k in DispatchQueue.main.async { selection.newKind = nil; newIssue(k) } }
    }

    /// Self-test (LAB-518): ONEROOF_SELFTEST_PICK=KEY,KEY,… ticks those issues once the project's issues load;
    /// ONEROOF_SELFTEST_ISSUES=1 opens the issue checklist.
    private static var selfTestPicked = false

    private func selfTestPick(_ all: [String: [LinearIssue]]) {
        let env = ProcessInfo.processInfo.environment
        // @Published sends the new value before `model.issues` holds it, so read the value sent.
        // Once: the issues are published more than once while they load, and a second pass would untick them.
        guard SelfTest.isActive, !Self.selfTestPicked, let w = currentWorkstream, let list = all[w.id], !list.isEmpty else { return }
        Self.selfTestPicked = true
        // LAB-528: the owner's own words typed before the picks (they must survive, and the list must follow the picks).
        if let o = env["ONEROOF_SELFTEST_OPENING"] { opening = o; openingSetByHand = true }
        for k in (env["ONEROOF_SELFTEST_PICK"] ?? "").split(separator: ",").map(String.init) {
            if let i = list.first(where: { $0.identifier == k }) { toggleIssue(i) }
        }
        if env["ONEROOF_SELFTEST_ISSUES"] == "1" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { openIssuePicker() } }
        if let out = env["ONEROOF_SELFTEST_OUT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { try? opening.write(toFile: out + ".opening.txt", atomically: true, encoding: .utf8) }
        }
    }

    // MARK: Bottom row

    @ViewBuilder private var whenRow: some View {
        HStack(spacing: 10) {
            Text("When").ui(12, .semibold).foregroundStyle(t.text.color).fixedSize()
            whenPicker
            // Messages wrap inside their own space, so the bottom row never widens the sheet (LAB-243).
            if let error { Text(error).ui(12).foregroundStyle(t.needsText.color).lineLimit(2).frame(maxWidth: 200, alignment: .leading) }
            else if let why = blockedReason { Text(why).ui(12).foregroundStyle(t.needsText.color).lineLimit(2).frame(maxWidth: 200, alignment: .leading) }
        }
    }

    @ViewBuilder private var actionButtons: some View {
        if busy { ProgressView().controlSize(.small) }
        RoofButton("Cancel") { close() }.fixedSize().keyboardShortcut(.cancelAction)
        RoofButton("Save as planned") { go(launch: false, forcePlanned: true) }.fixedSize().disabled(!valid)
        RoofButton(primaryLabel, .primary) { go(launch: when == .now || when == .every) }
            .fixedSize()
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!valid || busy)
    }

    // MARK: Sections

    private func section<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) { c() }.padding(.horizontal, 26).padding(.vertical, 18)
    }

    private func labelled<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).ui(12, .semibold).foregroundStyle(t.text.color)
            c()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func segment(_ label: String, on: Bool, inset: CGFloat = 14) -> some View {
        Text(label).ui(13, on ? .semibold : .medium).foregroundStyle(on ? t.text.color : t.text2.color)
            .lineLimit(1).fixedSize()
            .padding(.vertical, 6).padding(.horizontal, inset)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? t.surface.color : .clear)
                .shadow(color: on ? .black.opacity(0.1) : .clear, radius: 1, y: 1))
            .contentShape(Rectangle())
    }

    /// Linear is connected: Team and Project come from it (LAB-236/237).
    private var linked: Bool { model.hasAnyLinearKey }
    private var multiLinearWorkspaces: Bool { model.connectedLinearWorkspaces.count > 1 }
    private var needsTeam: Bool { kind != .session && useTicket == nil }

    /// Open projects, in the picked team (LAB-237), best match for the text first.
    private var openWorkstreams: [LinearWorkstream] {
        Intake.rankWorkstreams(text, model.workstreams.filter {
            let wsMatch = teamWorkspaceId.isEmpty || $0.workspaceId.isEmpty || $0.workspaceId == teamWorkspaceId
            return !["completed", "canceled"].contains($0.state) && (teamKey.isEmpty || ($0.inTeam(teamKey) && wsMatch))  // LAB-2364
                && (!projectsActiveOnly || ActiveFilter.project($0.state) || $0.id == wsId)
        })
    }

    /// One Text (a borderless Menu draws only the first view of an HStack label, so the ▾ went missing).
    private func pickerLabel(_ title: String, _ value: String, warn: Bool) -> some View {
        (Text(title + "  ").foregroundColor(t.text2.color) + Text(value).foregroundColor(warn ? t.needsText.color : t.text.color)
         + Text("  ▾").foregroundColor(t.text2.color))
            .ui(12.5, .medium).lineLimit(1).truncationMode(.middle)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(warn ? t.needsText.color : .clear, lineWidth: 1))
    }

    private var currentTeam: LinearTeamRef? {
        if !teamWorkspaceId.isEmpty, let exact = model.linearTeams.first(where: { $0.key == teamKey && $0.workspaceId == teamWorkspaceId }) {
            return exact
        }
        return model.linearTeams.first { $0.key == teamKey }
    }
    /// The team the opening message anchors the agent in (LAB-491): the project's team, else the picked one.
    private var openingTeam: String? { currentWorkstream.flatMap { $0.team.isEmpty ? nil : $0.team } ?? (teamKey.isEmpty ? nil : teamKey) }

    /// Team first (LAB-237): a ticket or project always has one; a plain session may have none.
    private var teamPicker: some View {
        SearchPicker(prompt: "Search teams",
                     rows: model.linearTeams.map { tm in
                         .init(id: tm.id.isEmpty ? tm.scopedKey : tm.id,
                               title: "\(tm.key) · \(tm.name)" + (multiLinearWorkspaces && !tm.workspaceName.isEmpty ? " (\(tm.workspaceName))" : "")) { pickTeam(tm.key, workspaceId: tm.workspaceId) }
                     },
                     top: kind == .session ? [.init(id: "∅team", title: "No team") { pickTeam("", workspaceId: "") }] : []) {
            pickerLabel("Team", currentTeam.map { "\($0.key) · \($0.name)" }
                        ?? (model.linearLoading ? "Loading teams…" : kind == .session ? "No team" : "Pick a team"),
                        warn: needsTeam && teamKey.isEmpty)
        }
        .frame(maxWidth: 170, alignment: .leading)
        .accessibilityLabel("Team")
    }

    private var workstreamPicker: some View {
        SearchPicker(prompt: "Search projects",
                     rows: openWorkstreams.map { w in
                         .init(id: w.id,
                               title: Self.short("\(w.wsId ?? "") · \(w.title)" + (multiLinearWorkspaces && !w.workspaceName.isEmpty ? " [\(w.workspaceName)]" : ""))) { pickWorkstream(w) }
                     },
                     top: linked ? [.init(id: "∅project", title: "No project") {
                         wsId = ""; selection.issues = []; if kind == .workstream { kind = .session }; refreshOpening() }] : [],
                     bottom: linked ? [.init(id: "+project", title: "New project…") {
                         wsId = ""; selection.issues = []; kind = .workstream; kindTouched = true; refreshOpening() }] : [],
                     activeOnly: $projectsActiveOnly,
                     openOnAppear: ProcessInfo.processInfo.environment["ONEROOF_SELFTEST_PROJECTS"] == "1") {
            pickerLabel("Project", kind == .workstream ? "New project" : currentWorkstream.map { "\($0.wsId ?? "") · \($0.title)" }
                        ?? (model.linearLoading ? "Loading projects…" : linked ? "No project" : "Pick a project"),
                        warn: !linked && currentWorkstream == nil)
        }
        .frame(maxWidth: 290, alignment: .leading)
        .accessibilityLabel("Project")
    }

    /// Menu items stay narrow (LAB-245): long titles end in "…".
    static func short(_ s: String, max: Int = 64) -> String {
        s.count <= max ? s : String(s.prefix(max - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The project's open issues, newest first.
    private var openIssues: [LinearIssue] {
        guard let w = currentWorkstream else { return [] }
        return (model.issues[w.id] ?? []).filter { !["completed", "canceled"].contains($0.stateType) }.reversed()
    }

    /// The issues the session will work on, in the order they were picked (LAB-518): the first is its ticket.
    private var pickedIssues: [LinearIssue] { selection.issues }
    private var useTicket: LinearIssue? { selection.issues.first }
    private var moreTickets: [LinearIssue] { Array(selection.issues.dropFirst()) }

    private var issueLabel: String {
        if pickedIssues.count > 1, let first = pickedIssues.first { return "\(pickedIssues.count) issues · \(first.identifier) +\(pickedIssues.count - 1)" }
        if let tk = useTicket { return "\(tk.identifier) · \(tk.shortTitle)" }
        if kind == .defect { return "New bug" }
        if kind == .ticket { return "New " + (ticketType.labelNames.first ?? "issue").lowercased() }
        return "No issue"
    }

    /// LAB-1514: which window the session joins; each window is shown with its session count, so two windows with the
    /// same name can be told apart.
    private var windowPicker: some View {
        let target = targetWindowId.flatMap { model.window($0) } ?? win
        return Menu {
            ForEach(model.windows, id: \.id) { w in
                Button("\(w.name) · \(model.items(in: w).count) sessions\(w.id == win.id ? " (this window)" : "")") { targetWindowId = w.id }
            }
        } label: { pickerLabel("Window", target.name, warn: false) }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Window for the new session")
        .accessibilityValue(target.name)
    }

    /// Issue: none, one or several existing ones (LAB-518: one session works on all of them), or a new one (LAB-242).
    /// A checklist in a popover, so several can be ticked without the menu closing after each.
    private var issuePicker: some View {
        Button { openIssuePicker() } label: { pickerLabel("Issue", issueLabel, warn: false) }
            .buttonStyle(.plain).frame(maxWidth: 300, alignment: .leading)
            .disabled(kind == .workstream)
            .accessibilityLabel("Issue")
            .accessibilityValue(issueLabel)
    }

    /// LAB-523: a resizable panel beside the sheet (table with resizable columns + a pane to read the issue in full).
    private func openIssuePicker() {
        let w = currentWorkstream, sel = selection
        IssuePickerPanel.show(parent: sheetWindow.window, theme: model.themes.centre, scale: win.textScale, content: IssuePickerView(
            model: model, workstreamId: w?.id ?? "",
            title: w.map { "Issues in \($0.wsId ?? $0.title)" } ?? "Pick a project first: its open issues show here",
            // The panel holds the shared object itself, never a copy of this view (whose StateObject it could not reach).
            selection: sel, toggle: { sel.toggle($0) },
            newIssue: { k in sel.newKind = k; IssuePickerPanel.close() }, clear: { sel.issues = [] },
            done: { IssuePickerPanel.close() }))
    }

    /// Tick or untick an issue; the first ticked stays the session's ticket (its name and opening lead with it). Only the
    /// shared selection changes here (the panel calls this too); the sheet reacts in `selectionChanged`.
    private func toggleIssue(_ i: LinearIssue) { selection.toggle(i) }

    private func clearIssues() { selection.issues = [] }

    /// The picked issues as the opening message names them.
    private var picked: [PickedIssue] {
        pickedIssues.map { PickedIssue(key: $0.identifier, title: $0.shortTitle, state: $0.state, url: $0.url.isEmpty ? nil : $0.url) }
    }

    /// The picks changed (here or in the panel): the sheet is a plain session on them, with a matching title hint and
    /// opening message.
    private func selectionChanged() {
        let all = selection.issues
        if !all.isEmpty { kind = .session; kindTouched = true }
        textForIssue = all.count > 1 ? "Optional: a title for these \(all.count) issues" : all.first?.shortTitle ?? ""
        refreshOpening()
    }

    private func newIssue(_ k: WorkKind) {
        selection.issues = []; kindTouched = true
        if k == .defect { kind = .defect } else { kind = .ticket; ticketType = k }
        if kind == .workstream { wsId = "" }
        refreshOpening()
    }

    private var currentWorkstream: LinearWorkstream? { model.workstreams.first { $0.id == wsId } }

    private func pickWorkstream(_ w: LinearWorkstream) {
        if wsId != w.id { selection.issues = []; IssuePickerPanel.close() }
        if kind == .workstream { kind = .session }
        wsId = w.id; model.loadIssues(w)
        if !w.team.isEmpty { teamKey = w.team; teamWorkspaceId = w.workspaceId }
        refreshOpening()
        if !SelfTest.isActive {
            Prefs.defaults.set(w.id, forKey: "newWork.lastWorkstream")
            Prefs.defaults.set(teamKey, forKey: "newWork.lastTeam")
        }
    }

    private func pickTeam(_ key: String, workspaceId: String = "") {
        teamKey = key
        teamWorkspaceId = workspaceId
        if let w = currentWorkstream, !key.isEmpty, w.team != key || (!workspaceId.isEmpty && !w.workspaceId.isEmpty && w.workspaceId != workspaceId) { wsId = "" }
        refreshOpening()
        if !SelfTest.isActive { Prefs.defaults.set(key, forKey: "newWork.lastTeam") }
    }

    /// The selected session's project, else the one used last (owner 10-18: an empty picker silently greyed out
    /// "Create ticket and launch"); the team follows it, else the team used last.
    private func defaultWorkstream() {
        if wsId.isEmpty {
            let open = model.workstreams.filter { !["completed", "canceled"].contains($0.state) }
            if let code = ProcessInfo.processInfo.environment["ONEROOF_SELFTEST_PROJECT"], let w = open.first(where: { $0.wsId == code }) {
                pickWorkstream(w); return
            }
            if let sel = model.selected?.session.workstream, let w = open.first(where: { $0.wsId == sel }) { wsId = w.id; model.loadIssues(w) }
            else if let last = Prefs.defaults.string(forKey: "newWork.lastWorkstream"), let w = open.first(where: { $0.id == last }) { wsId = w.id; model.loadIssues(w) }
        }
        if teamKey.isEmpty {
            if let w = currentWorkstream, !w.team.isEmpty { teamKey = w.team }
            else if let last = Prefs.defaults.string(forKey: "newWork.lastTeam") { teamKey = last }
        }
    }

    /// Project code (TEAM-TOPIC[-NN]) and milestones for a new Linear project (LAB-238).
    private var projectFields: some View {
        HStack(alignment: .top, spacing: 10) {
            labelled("Code") {
                TextField("", text: $projectCode, prompt: Text("\(teamKey.isEmpty ? "TEAM" : teamKey)-TOPIC"))
                    .textFieldStyle(.plain).ui(13, mono: true)
                    .padding(.horizontal, 10).frame(width: 200, height: 30)
                    .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.card.color))
            }
            labelled("Milestones · comma separated, in order") {
                TextField("", text: $milestonesText, prompt: Text("P0 Design, P1 Build, P2 Ship"))
                    .textFieldStyle(.plain).ui(13)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.card.color))
            }
        }
    }

    private var codeOK: Bool {
        let c = projectCode.trimmingCharacters(in: .whitespaces)
        return c.isEmpty || Workspace.projectCode(name: c + " · x") != nil
    }

    /// LAB-1931: the hosted conditions, in one place for the button and its reason; ~/Projects is a valid start.
    private var hostedBlock: String? {
        if let a = activeAccess, a.keyIsMissing { return a.message }   // ONR-82
        // Review R2 #4: Start checks the connection as the session will use it (its chosen model's prices), like launch.
        let base = model.settings.hostedConnections.first(where: { $0.id == hostedConnectionID })
        return HostedSheetRules.blockedReason(hasRuntime: model.settings.hostedRuntime != nil,
                                       connection: base.map { $0.choosing(model: modelName) ?? $0 },
                                       startSupported: when == .now || when == .onDemand || when == .next, repo: repo)
    }

    /// Why the primary button is greyed out, in words.
    private var blockedReason: String? {
        guard !valid else { return nil }
        if text.trimmingCharacters(in: .whitespaces).isEmpty && useTicket == nil { return nil }
        if agent(mark).isHosted, let why = hostedBlock { return why }
        if doneWhenNeeded && doneWhen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Say when it's done (Settings › General › Done when required)" }
        if model.linearLoading { return "Loading teams and projects from Linear…" }
        if linked && needsTeam && teamKey.isEmpty { return kind == .workstream ? "Pick a team (top right) for the project" : "Pick a team (top right) to file the ticket in" }
        if kind == .workstream && !codeOK { return "The code looks like TEAM-TOPIC or TEAM-TOPIC-01" }
        return "Pick a project (top right) to file the ticket in"
    }

    // MARK: Images (LAB-462)

    /// The attached images as removable chips, or a hint that ⌘V and drops attach them.
    @ViewBuilder private var attachments: some View {
        if images.isEmpty {
            Text("Paste (⌘V) or drop a screenshot to attach it").ui(11.5).foregroundStyle(t.text3.color)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(images, id: \.self) { imageChip($0) } }
                }
                Text(attachNote).ui(11.5).foregroundStyle(t.text3.color)
            }
        }
    }

    private var attachNote: String {
        var parts: [String] = []
        if mark != .shell { parts.append("The opening message names them for the agent") }
        if (kind == .ticket || kind == .defect) && useTicket == nil && linked { parts.append("the new issue gets them uploaded") }
        return parts.isEmpty ? "Saved in \(TerminalMouse.pastedImagesDir.path)" : parts.joined(separator: "; ") + "."
    }

    private func imageChip(_ path: String) -> some View {
        HStack(spacing: 6) {
            Group {
                if let img = thumbs[path] { Image(nsImage: img).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(t.text2.color) }
            }
            .frame(width: 36, height: 26).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text((path as NSString).lastPathComponent).ui(11.5, mono: true).foregroundStyle(t.text2.color)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 160, alignment: .leading)
            Button { images.removeAll { $0 == path }; thumbs[path] = nil } label: {
                Text("✕").ui(11, .semibold).foregroundStyle(t.text2.color).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove image \((path as NSString).lastPathComponent)")
        }
        .padding(.leading, 4).padding(.trailing, 6).padding(.vertical, 3)
        .background(Capsule().fill(t.card.color))
        .overlay(Capsule().strokeBorder(t.separator.color))
        .help(path)
    }

    private func attach(_ paths: [String]) {
        for p in paths where !images.contains(p) {
            images.append(p)
            if let img = NSImage(contentsOfFile: p) { thumbs[p] = img }
        }
    }

    /// ⌘V with an image on the clipboard attaches it (text pastes as usual). The sheet's text views take ⌘V first and
    /// paste only text, so this looks at the key before them, in this sheet's window only.
    private func installPaste() {
        guard pasteMonitor == nil else { return }
        let ref = sheetWindow
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  e.charactersIgnoringModifiers?.lowercased() == "v",
                  let w = ref.window, e.window === w,
                  let paths = ImageAttachments.pastedImages(from: .general) else { return e }
            attach(paths)
            return nil
        }
    }

    private func removePaste() {
        if let m = pasteMonitor { NSEvent.removeMonitor(m) }
        pasteMonitor = nil
    }

    /// Dropped image files keep their path; dropped image data (from a browser, say) is saved like a paste.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        var took = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                took = true
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, ImageAttachments.isImagePath(url.path) else { return }
                    DispatchQueue.main.async { attach([url.path]) }
                }
            } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                took = true
                p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let path = TerminalMouse.saveImage(data: data, in: TerminalMouse.pastedImagesDir) else { return }
                    DispatchQueue.main.async { attach([path]) }
                }
            }
        }
        return took
    }

    // MARK: Duplicate check (S09 §1.4)

    private var duplicate: LinearIssue? {
        guard kind == .ticket || kind == .defect, useTicket == nil, let w = currentWorkstream else { return nil }
        return Intake.similar(text, in: model.issues[w.id] ?? []).first
    }

    private func duplicateBanner(_ d: LinearIssue) -> some View {
        HStack(spacing: 10) {
            Text("Similar ticket").ui(12.5, .semibold).foregroundStyle(t.text.color)
            Text("\(d.identifier) · \(d.shortTitle) (\(d.state)\(currentWorkstream?.wsId.map { ", " + $0 } ?? ""))").ui(12.5).foregroundStyle(t.text2.color).lineLimit(1)
            Spacer()
            Button { selection.issues = [d] } label: {
                Text("Plan a session for \(d.identifier) instead").ui(12.5, .semibold).foregroundStyle(t.accentText.color)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.now.color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).strokeBorder(t.now.color.opacity(0.35)))
    }

    /// LAB-1826 · Gemini CLI no longer signs in with a personal Google account (Google, June 2026: "This client is no
    /// longer supported for Gemini Code Assist for individuals"); it needs a Gemini API key. Shown whenever Gemini is
    /// picked: the key lives in your shell or ~/.gemini, which One Roof does not read.
    private var geminiKeyBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Gemini needs an API key").ui(12.5, .semibold).foregroundStyle(t.needsText.color)
                Text("Google no longer lets Gemini CLI sign in with a personal Google account, so \u{201C}Sign in with Google\u{201D} fails and asks again. Set GEMINI_API_KEY (a key from aistudio.google.com/apikey) in your shell before starting, or use Antigravity for Google's models.")
                    .ui(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button { select(.antigravity) } label: {
                Text("Use Antigravity").ui(12.5, .semibold).foregroundStyle(t.accentText.color)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.needsText.color.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).strokeBorder(t.needsText.color.opacity(0.45)))
        .accessibilityElement(children: .combine)
    }

    // MARK: Model-First selector (LAB-3134)

    private var closedLabs: [AgentKind] {
        var labs: [AgentKind] = [.claude, .codex, .agy]
        if model.settings.enableGeminiCLI || mark.mark == .gemini { labs.append(.gemini) }
        return labs
    }

    private func seats(for lab: AgentKind) -> [SeatMark] {
        let all = marks.filter { $0.agent == lab }
        return all.isEmpty ? [SeatMark(agent: lab, number: 1)] : all
    }

    private func preferredSeat(for lab: AgentKind) -> SeatMark {
        let list = seats(for: lab)
        if list.contains(mark) { return mark }
        if let best = list.min(by: { (seat($0)?.worst ?? 0) < (seat($1)?.worst ?? 0) }), seat(best) != nil {
            return best
        }
        let defAcc = model.settings.defaults(for: lab).account
        if let defAcc, let match = list.first(where: { $0.accountID == defAcc }) { return match }
        return list.first ?? SeatMark(agent: lab, number: 1)
    }

    private var activeOpenFamily: OpenWeightFamily {
        OpenWeightFamily.all.first { $0.displayName == selectedOpenModel } ?? OpenWeightFamily.all[0]
    }

    private var modelFirstHeader: some View {
        HStack(spacing: 10) {
            Text("Model & billing").ui(12, .semibold).foregroundStyle(t.text.color)
            Button {
                close()
                BuildPlacesCenter.shared.setMode("evals", .build)
                BuildPlacesCenter.shared.evalsTab = "Models"
                win.place = .evals
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chart.bar.doc.horizontal").font(.system(size: 10.5))
                    Text("Compare models & cost in Evals ↗").ui(11.5, .semibold)
                }
                .foregroundStyle(t.accentText.color)
            }
            .buttonStyle(.plain)
            .help("Open Evals › Models to compare verified open-weight models, provider prices, and lessons learned")
            Spacer()
            if let s = suggestion, let m = suggestedMark, model.settings.isAgentEnabled(m.agent) {
                (Text("Suggested: ").foregroundColor(t.text2.color) + Text(name(m)).fontWeight(.semibold).foregroundColor(t.text.color)
                 + Text(", " + s.reason).foregroundColor(t.text2.color))
                    .ui(12).lineLimit(1)
                if mark != m {
                    Button { select(m); if let md = s.model { modelName = md } } label: {
                        Text("Use it").ui(12, .semibold).foregroundStyle(t.accentText.color)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var modelTrackPicker: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach([SessionModelTrack.auto, .closed, .openWeight], id: \.self) { track in
                    let on = modelTrack == track
                    Button { switchTrack(track) } label: {
                        segment(track.rawValue, on: on, inset: 11)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.card.color))

            Spacer()

            let termOn = modelTrack == .terminal
            Button { switchTrack(.terminal) } label: {
                HStack(spacing: 5) {
                    AgentBadge(SeatMark.shell, size: 16)
                    Text("Terminal").ui(12, termOn ? .semibold : .medium)
                }
                .foregroundStyle(termOn ? t.text.color : t.text2.color)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(termOn ? t.accent.color.opacity(0.10) : t.surface.color))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(termOn ? t.accent.color : t.separator.color, lineWidth: termOn ? 1.5 : 1))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Auto (Best Fit) + Multi-Model Delegation + Adversarial Review Loop (LAB-3139)

    private var activeAutoRoute: RouteSuggestion {
        if let s = suggestion, model.settings.isAgentEnabled(s.agent) { return s }
        return model.route(kind: kind == .defect ? "code" : "code", budget: "normal")
    }

    private var resolvedLeadAgent: AgentKind {
        modelTrack == .auto ? activeAutoRoute.agent : agent(mark)
    }

    private var activeDelegationRoster: [DelegationSlot] {
        let cap = modelTrack == .auto ? maxSubagents : 0
        return OrchestrationPlanner.buildDelegationRoster(
            lead: resolvedLeadAgent,
            maxSubagents: cap,
            allowMeteredAPI: allowMeteredSubagents,
            settings: model.settings,
            usage: model.seats
        )
    }

    private var activeReviewerSuggestion: (agent: AgentKind, model: String?) {
        if let ov = reviewerOverride, ov != resolvedLeadAgent, model.settings.isAgentEnabled(ov) {
            return (ov, ov == .opencode ? (reviewerModelOverride ?? OpenWeightModels.defaultSpec) : nil)   // ONR-131
        }
        let s = OrchestrationPlanner.pickAdversarialReviewer(
            coder: resolvedLeadAgent,
            policy: model.routingPolicy(),
            usage: model.seats,
            settings: model.settings
        )
        return (s.agent, s.model)
    }

    private var autoRoutingSelector: some View {
        let route = activeAutoRoute
        let leadSeat = SeatMark(agent: route.agent, account: route.account)
        let roster = activeDelegationRoster
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AgentBadge(leadSeat, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Lead planner:").ui(11.5, .medium).foregroundStyle(t.text2.color)
                        Text(name(leadSeat)).ui(13, .semibold).foregroundStyle(t.text.color)
                        if let m = route.model, !m.isEmpty {
                            Text(m).ui(11, .medium, mono: true).foregroundStyle(t.accentText.color)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(t.accent.color.opacity(0.12)))
                        }
                        Text("Subscription · $0 API")
                            .ui(10.5, .semibold)
                            .foregroundStyle(t.statusDone.color)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(t.statusDone.color.opacity(0.10)))
                    }
                    Text(route.reason).ui(11.5).foregroundStyle(t.text2.color).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { switchTrack(.closed) } label: {
                    Text("Pick manually…").ui(11.5, .semibold).foregroundStyle(t.accentText.color)
                }
                .buttonStyle(.plain)
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.surface.color))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(t.accent.color.opacity(0.55), lineWidth: 1.2))
            signInNotice(leadSeat)   // ONR-82: the auto-picked lead's seat, when signed out

            // ONR-87: delegation moved to the Subagents row, on every tab (subagentsStrip).
        }
    }

    private var companionRoles: [CompanionRole] { CompanionRoles.load() }

    /// The next agent for a companion: switched on, not the lead, not already checking this session (Codex, Antigravity,
    /// Kimi, Claude, Gemini order).
    private var nextCompanionAgent: AgentKind? {
        let used = Set(crewToSave.companions.map(\.agent)).union([resolvedLeadAgent])
        // ONR-131: an open-weight model on OpenCode when every subscription agent already checks.
        return [AgentKind.codex, .agy, .kimi, .claude, .gemini, .opencode].first { !used.contains($0) && model.settings.isAgentEnabled($0) }
    }

    enum CrewPreset: String, CaseIterable { case solo, reviewed, verified, team
        var title: String {
            switch self { case .solo: return "Solo"; case .reviewed: return "Reviewed"; case .verified: return "Reviewed + verified"; case .team: return "Team" }
        }
    }

    /// What a preset means, applied to the editor's settings (the editor stays the one source of what is saved).
    private func applyPreset(_ p: CrewPreset) {
        crewPreset = p
        extraCompanions = []
        subagentMode = .off
        adversarialReview = p != .solo
        if p == .team {
            // Review R11: Team never saves an empty helper list (that would refuse every helper).
            subagentMode = .managed; subagentCap = 3
            subagentAllowed = CrewPresetPlan.teamHelpers(allowed: subagentAllowed, enabled: helperAgents)
        }
    }

    /// Review R11 · a preset's companions for this lead, worked out live (the line shown and the crew saved agree).
    private func presetCompanions(_ p: CrewPreset) -> [Companion] {
        guard p != .solo else { return [] }
        let rev = activeReviewerSuggestion
        return CrewPresetPlan.companions(verified: p == .verified, lead: resolvedLeadAgent, reviewer: rev.agent,
                                         reviewerModel: rev.model, twoReviewers: twoReviewers, enabled: enabledCrewAgents)
    }

    /// The preset rows: each says, in agent names, what it will do for this lead.
    private func presetLine(_ p: CrewPreset) -> String {
        let line = CrewPresetPlan.line(presetCompanions(p), roles: companionRoles)
        guard p == .team else { return line }
        let helpers = CrewPresetPlan.teamHelpers(allowed: subagentAllowed, enabled: helperAgents)
        return line + (helpers.isEmpty ? " · no helper agent is switched on" : " · up to 3 helpers via One Roof")
    }

    /// The first edit on the Crew screen starts from what the preset would save (its verifier included).
    private func beginCustom() {
        guard !crewCustom else { return }
        extraCompanions = presetCompanions(crewPreset).filter { $0.role != CompanionRole.reviewer.id }
        crewCustom = true
    }

    /// Crew redesign (owner 2026-12-16 "too jammed"): one calm card here (presets + a one-line summary); every detail
    /// lives on its own Crew screen (Edit crew…).
    private var crewStrip: some View {
        let companions = crewToSave.companions
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "person.3.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(t.accentText.color)
                    Text("Crew").ui(12.5, .semibold).foregroundStyle(t.text.color)
                }
                HStack(spacing: 2) {
                    ForEach(CrewPreset.allCases, id: \.self) { p in
                        presetChip(p.title, on: !crewCustom && crewPreset == p) { crewCustom = false; applyPreset(p) }
                            .help(presetLine(p))
                            .accessibilityLabel("Crew \(p.title): \(presetLine(p))\(!crewCustom && crewPreset == p ? ", selected" : "")")
                    }
                    if crewCustom { presetChip("Custom", on: true) { crewEditorOpen = true } }
                }
                .padding(2)
                .background(Capsule().fill(t.surface.color))
                .overlay(Capsule().strokeBorder(t.separator.color.opacity(0.7), lineWidth: 1))
                Spacer(minLength: 6)
                Button { crewEditorOpen = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 10.5, weight: .semibold))
                        Text("Edit crew…").ui(11.5, .semibold)
                    }
                    .foregroundStyle(t.accentText.color)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit crew")
            }
            HStack(spacing: 6) {
                if companions.isEmpty {
                    Text("Nobody checks the work").ui(11.5).foregroundStyle(t.text3.color)
                } else {
                    ForEach(companions.prefix(3)) { c in companionChip(c) }
                    if companions.count > 3 { Text("+\(companions.count - 3)").ui(11, .semibold).foregroundStyle(t.text2.color) }
                    summaryDot
                    Text("asks you after \(maxReviewRounds) round\(maxReviewRounds == 1 ? "" : "s")").ui(11.5).foregroundStyle(t.text2.color)
                }
                summaryDot
                Text(subagentMode == .off ? "Subagents: the model's own" : "Subagents: up to \(subagentCap), you choose")
                    .ui(11.5).foregroundStyle(t.text2.color)
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            // ONR-167: the engine this session's review loop will run on, on its own row so it is never cut off
            // (review R1 #3). It follows the setting and the runtime check while the sheet is open (review R1 #1).
            if !companions.isEmpty {
                let engineLine = ReviewEngine.newSessionLabel(chosen: model.settings.orchestrationSDK, runtime: engineRuntime)
                Text(engineLine).ui(11.5).foregroundStyle(t.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(engineLine)
                    .help("Settings › Permissions › Orchestration engine. A session keeps the engine it starts on.")
            }
        }
        .onAppear { checkEngineRuntime() }
        .onChange(of: model.settings.orchestrationSDK) { _, _ in checkEngineRuntime() }
        // Review R2/R3: a newer runtime check (Settings, a launch) or another projects folder replaces what is shown.
        .onReceive(NotificationCenter.default.publisher(for: ReviewEngine.runtimeChanged)) { _ in engineRuntime = model.engineRuntimeNow }
        .onChange(of: model.engineExecutable) { _, _ in checkEngineRuntime() }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(t.card.color.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).strokeBorder(t.separator.color.opacity(0.6), lineWidth: 1))
        .sheet(isPresented: $crewEditorOpen) { crewEditor }
    }

    /// ONR-167 · the runtime check for the selected engine: the known result for the current executable, else a probe
    /// whose answer is kept only if it is still for that executable (review R1 #1).
    private func checkEngineRuntime() {
        engineRuntime = model.engineRuntimeNow
        guard model.settings.orchestrationSDK.needsRuntime, engineRuntime == nil else { return }
        // Review R3 #2: keep an answer only if it is for the executable in use when it arrives.
        model.refreshEngineRuntime { status in if status.path == model.engineExecutable { engineRuntime = status } }
    }

    private var summaryDot: some View { Text("·").ui(11.5).foregroundStyle(t.text3.color) }

    private func presetChip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).ui(11.5, on ? .semibold : .medium)
                .foregroundStyle((on ? t.text : t.text2).color)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(on ? t.accent.color.opacity(0.16) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func companionChip(_ c: Companion) -> some View {
        HStack(spacing: 4) {
            AgentBadge(SeatMark(agent: c.agent, number: 1), size: 14)
            Text("\(CompanionRoles.role(c.role, in: companionRoles).title) · \(c.displayName)").ui(11, .medium).foregroundStyle(t.text.color)
        }
        .padding(.leading, 3).padding(.trailing, 7).padding(.vertical, 2)
        .background(Capsule().fill(t.surface.color))
        .overlay(Capsule().strokeBorder(t.separator.color.opacity(0.7), lineWidth: 1))
    }

    // MARK: Crew screen (Edit crew…)

    /// The switched-on subscription coding agents (ONR-131: never an Operator such as Hermes, never a terminal).
    private var enabledCrewAgents: [AgentKind] {
        AgentKind.allCases.filter { $0.isCodingAgent && !$0.isHosted && model.settings.isAgentEnabled($0) }
    }

    /// ONR-131 · the agents a helper may run on: the subscription agents, then OpenCode (an open-weight model).
    private var helperAgents: [AgentKind] { enabledCrewAgents + [.opencode] }

    /// The agents busy checking each change (`except`: the companion being edited keeps its own agent as a choice).
    private func busyAgents(for role: CompanionRole, except: Companion? = nil) -> Set<AgentKind> {
        guard role.trigger == .eachChange else { return [] }
        return Set(crewToSave.eachChange(roles: companionRoles).filter { $0.id != except?.id }.map(\.agent))
    }

    /// Agents a companion in `role` may use: on, not the lead, and (for a per-change role) not already checking each change;
    /// ONR-131: OpenCode (an open-weight model) last.
    private func freeAgents(for role: CompanionRole, except: Companion? = nil) -> [AgentKind] {
        let busy = busyAgents(for: role, except: except).union([resolvedLeadAgent])
        return (enabledCrewAgents + [.opencode]).filter { !busy.contains($0) }
    }

    /// ONR-131 · the companion picker, grouped: Subscriptions, then Open-weight (each verified model on OpenCode).
    private func pickGroups(for role: CompanionRole, except: Companion? = nil) -> [CrewPickGroup] {
        CrewPicker.groups(enabled: enabledCrewAgents, excluded: busyAgents(for: role, except: except).union([resolvedLeadAgent]),
                          fencedCompanion: model.settings.noWaitingTrustAndFences)   // Claude review #4
    }

    private func addCompanion(_ role: CompanionRole) {
        beginCustom()
        if role.id == CompanionRole.reviewer.id, !adversarialReview { adversarialReview = true; twoReviewers = false; return }
        let order: [AgentKind] = [.codex, .agy, .kimi, .claude, .gemini, .opencode]
        let free = freeAgents(for: role)
        guard let a = order.first(where: { free.contains($0) }) ?? free.first else { return }
        adversarialReview = true
        extraCompanions.append(Companion(role: role.id, agent: a, model: a == .opencode ? OpenWeightModels.defaultSpec : nil))
    }

    private func removeCompanion(_ c: Companion) {
        beginCustom()
        switch c.id {
        case "reviewer-1":
            if twoReviewers, let second = crewToSave.companions.first(where: { $0.id == "reviewer-2" }) {
                twoReviewers = false; reviewerOverride = second.agent; reviewerModelOverride = second.model   // the second becomes the first
            } else if let i = extraCompanions.firstIndex(where: { $0.role == CompanionRole.reviewer.id }) {
                reviewerOverride = extraCompanions[i].agent; reviewerModelOverride = extraCompanions[i].model
                extraCompanions.remove(at: i)
            } else {
                adversarialReview = false; extraCompanions = []
            }
        case "reviewer-2": twoReviewers = false
        default: extraCompanions.removeAll { $0.id == c.id }
        }
    }

    /// ONR-131: a pick is an agent, and for OpenCode its open-weight model (nil: "Auto" for the first reviewer).
    private func setPick(_ p: CrewPick?, for c: Companion) {
        beginCustom()
        switch c.id {
        case "reviewer-1": reviewerOverride = p?.agent; reviewerModelOverride = p?.model
        case "reviewer-2":
            // The paired second reviewer is picked for you; choosing one makes it an ordinary added reviewer.
            twoReviewers = false
            if let p { extraCompanions.insert(Companion(role: CompanionRole.reviewer.id, agent: p.agent, model: p.model), at: 0) }
        default:
            if let p, let i = extraCompanions.firstIndex(where: { $0.id == c.id }) {
                extraCompanions[i].agent = p.agent; extraCompanions[i].model = p.model
            }
        }
    }

    private var crewEditor: some View {
        let companions = crewToSave.companions
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Crew").ui(17, .semibold).foregroundStyle(t.text.color)
                HStack(spacing: 5) {
                    Text("Who checks the work, and who shares it. Lead:").ui(12).foregroundStyle(t.text2.color)
                    AgentBadge(SeatMark(agent: resolvedLeadAgent, number: 1), size: 14)
                    Text(resolvedLeadAgent.displayName).ui(12, .semibold).foregroundStyle(t.text.color)
                }
            }

            crewSection("Companions", "Stay with the session and check its work. Never on the lead's own model.") {
                VStack(spacing: 6) {
                    if companions.isEmpty {
                        Text("Nobody checks this session's work.").ui(12).foregroundStyle(t.text3.color)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    }
                    ForEach(companions) { c in companionRow(c) }
                }
                HStack(spacing: 14) {
                    Button { addCompanion(.reviewer) } label: {
                        Label("Add reviewer", systemImage: "plus.circle.fill").ui(12, .semibold).foregroundStyle(t.accentText.color)
                    }
                    .buttonStyle(.plain)
                    .disabled(adversarialReview && nextCompanionAgent == nil)
                    .help(nextCompanionAgent.map { "Adds a reviewer on \($0.displayName)" } ?? "Every other agent already checks this session")
                    Button { rolePickerOpen = true } label: {
                        Label("Add another role…", systemImage: "square.grid.2x2").ui(12, .medium).foregroundStyle(t.text2.color)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $rolePickerOpen, arrowEdge: .bottom) { rolePicker }
                    Spacer()
                }
                .padding(.top, 2)
            }

            crewSection("Review rounds", "How many back-and-forths on one change before it comes to you.") {
                HStack(spacing: 10) {
                    Text("Ask me after").ui(12).foregroundStyle(t.text2.color)
                    Picker("", selection: Binding(get: { maxReviewRounds }, set: { maxReviewRounds = $0; beginCustom() })) {
                        ForEach([1, 2, 3, 5], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 170)
                    Text("rounds on one change").ui(12).foregroundStyle(t.text2.color)
                    Spacer()
                }
                .disabled(companions.isEmpty)
                .opacity(companions.isEmpty ? 0.45 : 1)
            }

            crewSection("Subagents", "Helpers the lead starts to share the work.") {
                HStack(spacing: 10) {
                    Picker("", selection: Binding(get: { subagentMode }, set: { subagentMode = $0; beginCustom() })) {
                        ForEach(SubagentMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    // "One Roof" (owner 2026-12-16; was Auto): One Roof picks the agent for each piece. Next; not pressable.
                    Text("One Roof · soon").ui(11.5, .medium).foregroundStyle(t.text3.color)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .overlay(Capsule().strokeBorder(t.separator.color.opacity(0.7), lineWidth: 1))
                        .help("One Roof: picks the agent for each piece of work (kind of work, seat room, cost, evals). Coming next.")
                    Spacer()
                }
                Text(subagentMode == .off
                     ? "Model: the lead uses its own helpers, with no limit. One Roof shows them on the Crew tab."
                     : "Manual: the lead may start only the agents you allow, up to the cap, through One Roof. \(resolvedLeadAgent == .claude ? "Claude's own subagents are switched off." : "The cap is in its opening message.")")
                    .ui(11.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
                if subagentMode == .managed {
                    Stepper(value: Binding(get: { subagentCap }, set: { subagentCap = $0; beginCustom() }), in: 1...5) {
                        Text("Up to \(subagentCap) helper\(subagentCap == 1 ? "" : "s") over the session").ui(12, .medium).foregroundStyle(t.text.color)
                    }
                    .fixedSize()
                    // ONR-131: any coding model as a helper, grouped: Subscriptions, then Open-weight (on OpenCode).
                    Text(CrewPicker.subscriptions).ui(11, .semibold).foregroundStyle(t.text3.color)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(enabledCrewAgents, id: \.self) { a in helperToggle(a, title: a.displayName) }
                    }
                    Text(CrewPicker.openWeight).ui(11, .semibold).foregroundStyle(t.text3.color)
                    HStack(spacing: 8) {
                        helperToggle(.opencode, title: "OpenCode").frame(width: 140)
                        Menu {
                            ForEach(OpenWeightModels.offered, id: \.routeKey) { m in
                                Button(OpenWeightModels.label(OpenWeightModels.spec(m))) { beginCustom(); helperOpenModel = OpenWeightModels.spec(m) }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(OpenWeightModels.label(helperOpenModel)).ui(11.5, .semibold).foregroundStyle(t.text.color)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(t.text3.color)
                            }
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                        .disabled(!subagentAllowed.contains(.opencode))
                        .accessibilityLabel("Open-weight helper model: \(OpenWeightModels.label(helperOpenModel))")
                        Spacer(minLength: 0)
                    }
                    if subagentAllowed.filter({ model.settings.isAgentEnabled($0) }).isEmpty {
                        Text("No helper allowed: pick at least one.").ui(11.5).foregroundStyle(t.needsText.color)
                    }
                }
            }

            HStack {
                Button("Reset to \(crewPreset.title)") { crewCustom = false; applyPreset(crewPreset) }
                    .buttonStyle(.plain).ui(12).foregroundStyle(t.text2.color)
                    .opacity(crewCustom ? 1 : 0)
                Spacer()
                Button("Done") { crewEditorOpen = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 580)
        .background(t.window.color)
    }

    /// One helper agent's on/off chip (the Subagents section of the Crew screen).
    private func helperToggle(_ a: AgentKind, title: String) -> some View {
        let on = subagentAllowed.contains(a)
        return Button {
            beginCustom()
            if on { subagentAllowed.remove(a) } else { subagentAllowed.insert(a) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 12))
                    .foregroundStyle((on ? t.accentText : t.text3).color)
                AgentBadge(SeatMark(agent: a, number: 1), size: 15)
                Text(title).ui(12, on ? .semibold : .medium).foregroundStyle((on ? t.text : t.text2).color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).fill(on ? t.accent.color.opacity(0.10) : t.surface.color))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) as a helper\(on ? ", allowed" : "")")
    }

    private func crewSection<Content: View>(_ title: String, _ caption: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).ui(13, .semibold).foregroundStyle(t.text.color)
                Text(caption).ui(11.5).foregroundStyle(t.text3.color)
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(t.card.color.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(t.separator.color.opacity(0.6), lineWidth: 1))
    }

    private func companionRow(_ c: Companion) -> some View {
        let role = CompanionRoles.role(c.role, in: companionRoles)
        let lonePrimary = c.id == "reviewer-1" && !twoReviewers
            && !extraCompanions.contains { $0.role == CompanionRole.reviewer.id } && !extraCompanions.isEmpty
        return HStack(spacing: 10) {
            AgentBadge(SeatMark(agent: c.agent, number: 1), size: 22)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(role.title).ui(12.5, .semibold).foregroundStyle(t.text.color)
                    if !role.trigger.isRunNow {
                        Text("\(role.trigger.label) · not run yet").ui(10.5, .medium).foregroundStyle(t.text3.color)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(t.surface.color))
                    }
                }
                if let about = role.about { Text(about).ui(11.5).foregroundStyle(t.text3.color).lineLimit(1) }
            }
            Spacer(minLength: 8)
            Menu {
                if c.id == "reviewer-1" {
                    Button("Auto · different family") { setPick(nil, for: c) }
                    Divider()
                }
                // ONR-131: any coding model, grouped: Subscriptions, then Open-weight (on OpenCode).
                ForEach(pickGroups(for: role, except: c), id: \.title) { g in
                    Section(g.title) {
                        ForEach(g.picks) { p in Button(p.title) { setPick(p, for: c) } }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(c.id == "reviewer-1" && reviewerOverride == nil ? "Auto · \(c.displayName)" : c.displayName)
                        .ui(11.5, .semibold).foregroundStyle(t.text.color)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(t.text3.color)
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("\(role.title) agent: \(c.displayName)")
            Button { removeCompanion(c) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(t.text3.color)
            }
            .buttonStyle(.plain)
            .disabled(lonePrimary)
            .help(lonePrimary ? "The reviewer stays while other roles check; remove them first, or pick Solo" : "Remove")
            .accessibilityLabel("Remove \(role.title) \(c.displayName)")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(t.surface.color))
    }

    /// Every companion role as a card: what it does and when it runs; a click adds it on a free agent.
    private var rolePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a companion").ui(13, .semibold).foregroundStyle(t.text.color)
            LazyVGrid(columns: [GridItem(.fixed(220), spacing: 8), GridItem(.fixed(220), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(companionRoles) { role in
                    let free = !freeAgents(for: role).isEmpty
                    Button { addCompanion(role); rolePickerOpen = false } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(role.title).ui(12.5, .semibold).foregroundStyle(t.text.color)
                                Spacer(minLength: 4)
                                Text(role.trigger.isRunNow ? "each change" : "\(role.trigger.label) · soon").ui(10, .medium)
                                    .foregroundStyle((role.trigger.isRunNow ? t.accentText : t.text3).color)
                            }
                            Text(role.about ?? "").ui(11).foregroundStyle(t.text2.color).lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(10).frame(width: 220, height: 84, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(t.card.color))
                        .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).strokeBorder(t.separator.color.opacity(0.6), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!free)
                    .opacity(free ? 1 : 0.45)
                    .help(free ? "Adds a \(role.title.lowercased()) on a model other than the lead's" : "Every switched-on agent already checks each change")
                }
            }
        }
        .padding(14)
    }

    /// ONR-87 · the Crew this sheet saves with the session.
    private var crewToSave: CrewSetup {
        var companions: [Companion] = []
        if adversarialReview {
            // Review R11: a preset is worked out live from the lead (as its line shows); custom = its reviewers + edits.
            companions = crewCustom ? presetCompanions(.reviewed) + extraCompanions : presetCompanions(crewPreset == .solo ? .reviewed : crewPreset)
            // Review R8: never a companion on the lead's own agent (the lead may have changed since it was picked).
            companions = companions.filter { $0.agent != resolvedLeadAgent }
        }
        // Review R7: only agents shown and switched on are saved; none means nobody. ONR-131: OpenCode (an open-weight
        // model) is one of them; Operators, terminals and Goose never are.
        let allowed = helperAgents.filter { subagentAllowed.contains($0) && CrewSetup.unavailable($0) == nil }
        let openWeight = allowed.contains(.opencode)
        let models: [String: String]? = openWeight ? [AgentKind.opencode.rawValue: helperOpenModel] : nil
        let setup: OpenCodeSetup? = openWeight
            ? OpenCodeSetup.from(connections: model.settings.hostedConnections, runtime: model.settings.hostedRuntime) : nil
        return CrewSetup(companions: companions, roundsPerChange: maxReviewRounds,
                         subagents: SubagentPolicy(mode: subagentMode, cap: subagentCap, allowed: allowed, models: models, openCode: setup))
    }

    private var closedWeightSelector: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: closedLabs.count), spacing: 10) {
                ForEach(closedLabs, id: \.self) { lab in
                    closedLabCard(lab)
                }
            }
            let labSeats = seats(for: agent(mark))
            signInNotice(mark)   // ONR-82
            if labSeats.count > 1 {
                HStack(spacing: 8) {
                    Text("Seat").ui(11.5, .semibold).foregroundStyle(t.text2.color)
                    ForEach(labSeats, id: \.self) { s in
                        let on = mark == s
                        Button { select(s) } label: {
                            HStack(spacing: 6) {
                                AgentBadge(s, size: 16)
                                Text(name(s)).ui(12, on ? .semibold : .medium).foregroundStyle(t.text.color)
                                if let u = seat(s), let pct = u.fiveHour ?? u.sevenDay {
                                    Text("\(Int(pct))%").ui(11, mono: true).foregroundStyle(t.text3.color)
                                }
                            }
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? t.accent.color.opacity(0.10) : t.surface.color))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Text("Subscription · $0 API")
                        .ui(11, .semibold)
                        .foregroundStyle(t.statusDone.color)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(t.statusDone.color.opacity(0.10)))
                }
            }
        }
    }

    private func closedLabCard(_ lab: AgentKind) -> some View {
        let on = agent(mark) == lab
        let activeSeat = on ? mark : preferredSeat(for: lab)
        let seatCount = seats(for: lab).count
        let subtitle: String = {
            switch lab {
            case .claude: return "Opus · Sonnet · Haiku"
            case .codex: return "GPT-5.x · OpenAI"
            case .agy: return "Gemini · Multi-model"
            case .gemini: return "Legacy CLI · API key"
            default: return lab.displayName
            }
        }()
        return Button { select(preferredSeat(for: lab)) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    AgentBadge(activeSeat, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(lab.displayName).ui(13, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                            if seatCount > 1 {
                                Text("\(seatCount) seats")
                                    .ui(10, .semibold)
                                    .foregroundStyle(t.text2.color)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(t.card.color))
                            }
                        }
                        Text(subtitle).ui(10.5).foregroundStyle(t.text3.color).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                SeatGauge(mark: activeSeat, used: seat(activeSeat)?.worst, note: note(activeSeat), style: .card)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? t.accent.color.opacity(0.08) : t.surface.color))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(lab.displayName)\(on ? ", selected" : "")")
    }

    private var openWeightSelector: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(OpenWeightFamily.all) { fam in
                    openWeightCard(fam)
                }
            }
            openWeightRouteBar
        }
    }

    private func openWeightCard(_ fam: OpenWeightFamily) -> some View {
        let on = selectedOpenModel == fam.displayName
        // ONR-19: green only when a route can really start now (a saved connection with today's prices), not just saved.
        let ready = fam.hasSubscriptionCLI != nil || fam.routes.contains { HostedRoutePicker.access($0, in: model.settings.hostedConnections) == .ready }
        return Button { pickOpenWeightFamily(fam) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(fam.displayName)
                        .ui(12.5, .semibold)
                        .foregroundStyle(t.text.color)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Circle()
                        .fill(ready ? t.statusDone.color : t.text3.color.opacity(0.35))
                        .frame(width: 6, height: 6)
                }
                Text(fam.lab).ui(10.5).foregroundStyle(t.text3.color).lineLimit(1)
                Text(fam.badgePrice)
                    .ui(10.5, .medium, mono: true)
                    .foregroundStyle(on ? t.accentText.color : t.text2.color)
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? t.accent.color.opacity(0.08) : t.surface.color))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(fam.displayName)\(on ? ", selected" : "")")
    }

    private var openWeightRouteBar: some View {
        let fam = activeOpenFamily
        let usingSub = !agent(mark).isHosted && fam.hasSubscriptionCLI == agent(mark)
        let activeConn = model.settings.hostedConnections.first { $0.id == hostedConnectionID }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Route").ui(11.5, .semibold).foregroundStyle(t.text2.color)
                if let sub = fam.hasSubscriptionCLI {
                    let on = usingSub
                    Button {
                        select(preferredSeat(for: sub))
                        modelTrack = .openWeight
                        selectedOpenModel = fam.displayName
                    } label: {
                        HStack(spacing: 5) {
                            AgentBadge(SeatMark(agent: sub, number: 1), size: 15)
                            Text("\(sub.displayName) sub · $0 API").ui(11.5, on ? .semibold : .medium)
                        }
                        .foregroundStyle(on ? t.text.color : t.text2.color)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? t.accent.color.opacity(0.10) : t.surface.color))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                }
                ForEach(fam.routes, id: \.routeKey) { route in
                    let hasKey = HostedRoutePicker.access(route, in: model.settings.hostedConnections) == .ready   // ONR-82: a real key file
                    let on = agent(mark).isHosted && (activeConn?.provider ?? selectedRouteProvider) == route.provider && modelName == route.id
                    Button { applyOpenRoute(route, harness: selectedHarness) } label: {
                        HStack(spacing: 5) {
                            Circle().fill(hasKey ? t.statusDone.color : t.text3.color.opacity(0.4)).frame(width: 6, height: 6)
                            Text("\(route.provider.displayName) · $\(OpenWeightFamily.fmt(route.inputPerMillion))/M").ui(11.5, on ? .semibold : .medium)
                        }
                        .foregroundStyle(on ? t.text.color : t.text2.color)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? t.accent.color.opacity(0.10) : t.surface.color))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 4)
                if agent(mark).isHosted {
                    Text("Harness").ui(11.5, .semibold).foregroundStyle(t.text2.color)
                    ForEach([AgentKind.opencode, .goose], id: \.self) { h in
                        let on = agent(mark) == h
                        Button {
                            selectedHarness = h
                            let savedConn = hostedConnectionID
                            let savedModel = modelName
                            select(SeatMark(agent: h, number: 1))
                            // Review R2 #3: keep the route as picked, an empty connection included (a shared model
                            // id must not drift to another provider's connection).
                            hostedConnectionID = savedConn
                            modelName = savedModel
                            modelTrack = .openWeight
                        } label: {
                            HStack(spacing: 4) {
                                AgentBadge(SeatMark(agent: h, number: 1), size: 15)
                                Text(h.displayName).ui(11.5, on ? .semibold : .medium)
                            }
                            .foregroundStyle(on ? t.text.color : t.text2.color)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? t.accent.color.opacity(0.10) : t.surface.color))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if usingSub { signInNotice(mark) }   // ONR-82 review R1 #6: e.g. Kimi K2.7 Code on the Kimi subscription
            if agent(mark).isHosted {
                HStack(spacing: 8) {
                    if let a = activeAccess, a.keyIsMissing, let route = activeRoute {
                        // ONR-82: the key is missing — say so and take it right here.
                        Text(a.message ?? "").ui(11.5).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { pastedKey = ""; keyError = ""; addKeyFor = route.provider } label: {
                            Text("Add \(route.provider.displayName) key…").ui(11.5, .semibold).foregroundStyle(t.accentText.color)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add the \(route.provider.displayName) API key")
                    } else if let c = activeConn, let why = hostedBlock {
                        // ONR-19: say on the route why Start is greyed (most often: prices not checked today).
                        Text("\(c.name): \(why)").ui(11.5).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button {
                            close()
                            NotificationCenter.default.post(name: .openAgentsSettings, object: nil)
                        } label: {
                            Text("Re-check in Settings…").ui(11.5, .semibold).foregroundStyle(t.accentText.color)
                        }
                        .buttonStyle(.plain)
                    } else if let c = activeConn {
                        Text("API · $\(Int(c.sessionBudgetUSD)) session / $\(Int(c.sharedBudgetUSD)) shared cap · Manual approvals")
                            .ui(11.5).foregroundStyle(t.text2.color)
                    } else {
                        Text("No key for this provider yet. Add it in Evals › Setup (One Roof uses it here too) or in Settings › Seats & accounts.")
                            .ui(11.5).foregroundStyle(t.needsText.color)
                        Spacer()
                        Button {
                            close()
                            NotificationCenter.default.post(name: .openAgentsSettings, object: nil)
                        } label: {
                            Text("Open Settings…").ui(11.5, .semibold).foregroundStyle(t.accentText.color)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.card.color.opacity(0.55)))
    }

    /// ONR-131 (owner 2026-12-17) · Operators act in the world (Hermes now, OpenClaw next); they are not coding agents, so
    /// they are listed under their own heading and never fill a companion or helper slot. Hermes starts with `roof hermes`.
    private var operatorsGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Operators").ui(12, .semibold).foregroundStyle(t.text.color)
            ForEach(AgentKind.operators, id: \.self) { op in
                HStack(spacing: 10) {
                    AgentBadge(SeatMark(agent: op, number: 1), size: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(op.displayName).ui(12.5, .semibold).foregroundStyle(t.text.color)
                        Text("Acts in the world; not a coding agent, so it never checks or shares a lead's work. Start it from a terminal: roof hermes.")
                            .ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(t.surface.color))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Operator \(op.displayName): acts in the world, not a coding agent. Start it with roof hermes.")
            }
        }
    }

    private var terminalBanner: some View {
        HStack(spacing: 10) {
            AgentBadge(SeatMark.shell, size: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text("Plain Terminal").ui(13, .semibold).foregroundStyle(t.text.color)
                Text("Interactive login shell with no AI agent — kept alive across restarts by roofd.").ui(12).foregroundStyle(t.text2.color)
            }
            Spacer()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(t.accent.color, lineWidth: 1.5))
    }

    private func switchTrack(_ track: SessionModelTrack) {
        modelTrack = track
        switch track {
        case .auto:
            let route = activeAutoRoute
            let s = SeatMark(agent: route.agent, account: route.account)
            mark = marks.contains(s) ? s : preferredSeat(for: route.agent)
            modelName = route.model ?? model.settings.defaults(for: route.agent).model
            refreshOpening()
        case .closed:
            if !closedLabs.contains(agent(mark)) {
                select(preferredSeat(for: .claude))
            }
        case .openWeight:
            pickOpenWeightFamily(activeOpenFamily)
        case .terminal:
            select(.shell)
        }
    }

    private func pickOpenWeightFamily(_ fam: OpenWeightFamily) {
        selectedOpenModel = fam.displayName
        modelTrack = .openWeight
        if let sub = fam.hasSubscriptionCLI {
            select(preferredSeat(for: sub))
            modelTrack = .openWeight
            return
        }
        // ONR-19: cheapest launchable route first, then cheapest with a saved connection, then cheapest verified.
        if let route = HostedRoutePicker.bestUsable(fam.routes, in: model.settings.hostedConnections) {
            applyOpenRoute(route, harness: selectedHarness)
        }
    }

    /// ONR-82 · the open-weight route the sheet is on: the chosen model on the chosen connection's provider, else the
    /// family's best route.
    private var activeRoute: HostedModel? {
        guard modelTrack == .openWeight || agent(mark).isHosted else { return nil }
        let fam = activeOpenFamily
        let conn = model.settings.hostedConnections.first { $0.id == hostedConnectionID }
        let provider = conn?.provider ?? selectedRouteProvider
        return fam.routes.first { $0.id == modelName && (provider == nil || provider == $0.provider) }
            ?? HostedRoutePicker.bestUsable(fam.routes, in: model.settings.hostedConnections)
    }

    private var activeAccess: HostedAccess? {
        guard agent(mark).isHosted, let r = activeRoute else { return nil }
        // Review R1 #3: the exact connection the session will use, when one is chosen.
        if let c = model.settings.hostedConnections.first(where: { $0.id == hostedConnectionID }), c.provider == r.provider {
            return HostedRoutePicker.access(r, connection: c)
        }
        return HostedRoutePicker.access(r, in: model.settings.hostedConnections)
    }

    /// ONR-82 · the pasted key: saved to One Roof's private folder (owner-only file), the provider's connection uses it,
    /// and the route is picked again so Start can go.
    private func saveKey(_ provider: HostedProvider) {
        do {
            let path = try HostedKeyStore.save(pastedKey, provider: provider)   // review R1 #1: One Roof's fixed key folder
            pastedKey = ""
            let r = HostedKeyStore.connections(model.settings.hostedConnections, provider: provider, keyFile: path, preferred: hostedConnectionID)
            model.settings.hostedConnections = r.all
            NSLog("One Roof: \(provider.displayName) key added in New Session (ONR-82)")
            addKeyFor = nil
            if let route = activeOpenFamily.routes.first(where: { $0.provider == provider }) { applyOpenRoute(route, harness: selectedHarness) }
        } catch {
            pastedKey = ""
            keyError = "\(error)"
        }
    }

    private func addKeySheet(_ provider: HostedProvider) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add your \(provider.displayName) API key").ui(15, .semibold).foregroundStyle(t.text.color)
            Text("One Roof keeps it in its own key folder (a file only you can read); hosted agents are blocked from reading it. It is never shown again or written to a log.")
                .ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            SecureField("Paste the key", text: $pastedKey)
                .textFieldStyle(.roundedBorder)
                .onSubmit { saveKey(provider) }
                .accessibilityLabel("\(provider.displayName) API key")
            if !keyError.isEmpty { Text(keyError).ui(11.5).foregroundStyle(t.needsText.color) }
            HStack {
                Spacer()
                Button("Cancel") { pastedKey = ""; addKeyFor = nil }.keyboardShortcut(.cancelAction)
                Button("Save key") { saveKey(provider) }.keyboardShortcut(.defaultAction)
                    .disabled(pastedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 420)
        .background(t.window.color)
    }

    /// ONR-82 · a subscription seat that is not signed in: said where the seat is picked, with Sign in right there.
    @ViewBuilder private func signInNotice(_ seat: SeatMark) -> some View {
        if signedOutSeats.contains(seat) {
            let account = AgentAccount(agent: agent(seat), number: seat.number)
            HStack(spacing: 8) {
                Text("\(name(seat)) is not signed in. \(AgentAccounts.signInHint(account.agent))")
                    .ui(11.5).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    model.runInTerminal(AgentAccounts.signInCommand(account), title: "Sign in · \(name(seat))")
                    signInStarted.insert(seat)   // review R1 #8: the notice stays until a re-check finds the sign-in
                } label: {
                    Text("Sign in…").ui(11.5, .semibold).foregroundStyle(t.accentText.color)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sign in to \(name(seat)) in a terminal")
                if signInStarted.contains(seat) {
                    Button { signInTick += 1 } label: {
                        Text("Check again").ui(11.5, .semibold).foregroundStyle(t.accentText.color)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Reads the sign-in files of the seats the sheet can show (off the main thread; the Claude file is ~250 KB).
    /// Review R1 #8: runs inside `.task(id:)`, so a newer check cancels an older one and a stale result is dropped.
    private func refreshSignIn() async {
        let lead = SeatMark(agent: activeAutoRoute.agent, account: activeAutoRoute.account)
        let seats = Set(([mark, lead] + seats(for: agent(mark))).filter { agent($0).isAgent && !agent($0).isHosted })
        let out = await Task.detached(priority: .utility) {
            Set(seats.filter { SignInCheck.state($0.agent, $0.number) == .signedOut })
        }.value
        guard !Task.isCancelled else { return }
        signedOutSeats = out
        signInStarted.formIntersection(out)
    }

    private func applyOpenRoute(_ route: HostedModel, harness: AgentKind) {
        let h = harness.isHosted ? harness : .opencode
        selectedHarness = h
        select(SeatMark(agent: h, number: 1))
        modelTrack = .openWeight
        selectedRouteProvider = route.provider
        // Review R1 #3: the connection that can really start this route (its key there), else the one to fix.
        if let conn = HostedRoutePicker.usableConnection(for: route, in: model.settings.hostedConnections) {
            hostedConnectionID = conn.id
        } else {
            hostedConnectionID = ""
        }
        modelName = route.id
        refreshOpening()
    }

    private func applyPreset(_ preset: NewSessionPreset) {
        modelTrack = preset.track
        switch preset.track {
        case .auto:
            switchTrack(.auto)
        case .closed:
            if let a = preset.agent { select(preferredSeat(for: a)) }
        case .openWeight:
            if let name = preset.openModelName { selectedOpenModel = name }
            if let h = preset.harness {
                if h.isHosted {
                    selectedHarness = h
                    if let p = preset.provider, let fam = OpenWeightFamily.all.first(where: { $0.displayName == selectedOpenModel }),
                       let route = fam.routes.first(where: { $0.provider == p }) {
                        applyOpenRoute(route, harness: h)
                    } else if let fam = OpenWeightFamily.all.first(where: { $0.displayName == selectedOpenModel }) {
                        pickOpenWeightFamily(fam)
                    }
                } else {
                    select(preferredSeat(for: h))
                    if let mid = preset.modelID { modelName = mid }
                    modelTrack = .openWeight
                }
            }
        case .terminal:
            select(.shell)
        }
    }

    // MARK: Agent cards (S09 §1.5)

    /// The card's name: Claude1 · Claude2 · Codex · Kimi …, and an added account's name (LAB-1999: "Codex2", or what
    /// the owner renamed it to).
    private func name(_ m: SeatMark) -> String {
        if m == .shell { return "Terminal" }
        if m.agent == .claude || !m.isFirst { return AgentAccounts.label(of: m.accountID, agent: m.agent) }
        return m.agent.displayName
    }

    private func agent(_ m: SeatMark) -> AgentKind { m.agent }

    private func seat(_ m: SeatMark) -> SeatUsage? {
        guard let n = DockSeats.usageName(m) else { return nil }
        return model.seats.first { $0.seat == n }
    }

    private func note(_ m: SeatMark) -> String {
        var parts: [String] = []
        if let s = seat(m) {
            if let f = s.fiveHour { parts.append("5h \(Int(f))%") } else if let w = s.sevenDay { parts.append("7d \(Int(w))%") }
            if let r = s.fiveHourResets { parts.append("resets " + r.formatted(date: .omitted, time: .shortened)) }
        } else if m == .shell {
            parts.append("plain shell, no agent")
        } else if m.mark == .gemini {
            parts.append("API key only")   // LAB-1826: needs a Gemini API key
        } else {
            parts.append([.kimi, .antigravity].contains(m.mark) ? "sessions only" : "no usage feed")
        }
        if suggestedMark == m { parts.append("suggested") }
        return parts.joined(separator: " · ")
    }

    private func agentCard(_ m: SeatMark) -> some View {
        let on = mark == m
        return Button { select(m) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    AgentBadge(m, size: 22)
                    Text(name(m)).ui(13, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                }
                if m == .shell || agent(m).isHosted { Text(agent(m).isHosted ? "Hosted API · Manual" : note(m)).ui(11).foregroundStyle(t.text3.color) }
                else { SeatGauge(mark: m, used: seat(m)?.worst, note: note(m), style: .card) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? t.accent.color.opacity(0.08) : t.surface.color))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name(m))\(on ? ", selected" : "")")
    }

    private func select(_ m: SeatMark) {
        mark = m
        let a = agent(m)
        if m == .shell {
            modelTrack = .terminal
        } else if a.isHosted || a == .kimi {
            modelTrack = .openWeight
            if a == .kimi { selectedOpenModel = "Kimi K2.7 Code" }
            if a.isHosted { selectedHarness = a }
        } else {
            modelTrack = .closed
        }
        let d = model.settings.defaults(for: a)
        modelName = d.model
        args = d.args
        permMode = nil
        if a.isHosted {
            hostedConnectionID = d.hostedConnectionID ?? model.settings.hostedConnections.first?.id ?? ""
            // ONR-79 review R2 #2: the first model the connection still offers, never one left out.
            modelName = model.settings.hostedConnections.first(where: { $0.id == hostedConnectionID })?.sessionModels.first ?? ""
            args = ""; permMode = .manual; startInRepo = true
        }
        refreshOpening()
    }

    // MARK: Model · repo · start in

    /// Any model name works (the CLI gets --model <name>); the menu offers the known ones.
    /// LAB-1930: each saved connection lists its provider's verified open-weight coding models (its own model first).
    private var hostedMenu: some View {
        FieldMenu(title: model.settings.hostedConnections.first(where: { $0.id == hostedConnectionID }).map { "\($0.name) · \(hostedModelLabel($0, modelName))" } ?? "Set up in Settings › Seats & accounts") {
            ForEach(model.settings.hostedConnections) { c in
                Section("\(c.name) · \(c.provider.displayName)") {
                    ForEach(c.sessionModels, id: \.self) { m in
                        Button { hostedConnectionID = c.id; modelName = m } label: {
                            Text(hostedModelLabel(c, m) + (c.provider.verifiedModel(m).map { "  ·  \($0.priceLabel)" } ?? ""))
                        }
                    }
                }
            }
        }
    }

    private func hostedModelLabel(_ c: HostedConnection, _ id: String) -> String {
        c.provider.verifiedModel(id)?.displayName ?? id
    }

    private var modelMenu: some View {
        HStack(spacing: 4) {
            TextField("CLI default", text: $modelName).textFieldStyle(.plain).ui(13)
            Menu {
                Button("CLI default") { modelName = "" }
                ForEach(agent(mark).suggestedModels, id: \.self) { m in Button(m) { modelName = m } }
            } label: { Text("▾").ui(11).foregroundStyle(t.text2.color) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.card.color))
    }

    private var repoMenu: some View {
        FieldMenu(title: Workspace.repoLabel(for: repo)) {
            ForEach(repos, id: \.self) { r in Button(Workspace.repoLabel(for: r)) { repo = r; if r == Workspace.projectsRoot { startInRepo = false } } }
        }
    }

    /// "~/Projects · one memory ✓", or the repo folder with the blog rule's warning.
    private var startIn: some View {
        FieldMenu(title: startInRepo ? "Repo folder ⚠" : "\(Workspace.projectsLabel) · one memory ✓", tint: startInRepo ? t.now : t.statusDone) {
            Button("\(Workspace.projectsLabel) · one memory") { startInRepo = false }
            Button("Repo folder (\(Workspace.repoLabel(for: repo)))") { startInRepo = true }.disabled(repo == Workspace.projectsRoot)
        }
        .help(startInRepo ? "Claude memory will split from \(Workspace.projectsLabel)" : "Starts in \(Workspace.projectsLabel) so every agent shares one memory")
    }

    private func box(_ binding: Binding<String>, minHeight: CGFloat, placeholder: String? = nil) -> some View {
        TextEditor(text: binding)
            .ui(13).scrollContentBackground(.hidden)
            .padding(8).frame(minHeight: minHeight, maxHeight: 110)
            .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.card.color))
            .foregroundStyle(t.text.color)
            .overlay(alignment: .topLeading) {
                if let placeholder, binding.wrappedValue.isEmpty {
                    Text(placeholder).ui(13).foregroundStyle(t.text3.color).padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                }
            }
    }

    // MARK: Advanced

    private var advancedFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                labelled("Agent arguments") {
                    TextField("e.g. --permission-mode plan", text: $args).textFieldStyle(.plain).ui(12.5, mono: true).disabled(agent(mark).isHosted)
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: Radius.field).fill(t.card.color))
                }
                labelled("Permissions") {
                    let a = agent(mark)
                    let current = permMode ?? model.settings.launchPermissionMode(for: a)   // ONR-112
                    FieldMenu(title: PermissionMode.hasExplicit(Session.parseArgs(args), agent: a) ? "From arguments" : current.label(for: a)) {
                        ForEach(PermissionMode.allCases) { m in
                            Button(m.label(for: a) + (m == model.settings.launchPermissionMode(for: a) ? " (default)" : "")) { permMode = m }
                        }
                    }
                    .help(current.meaning(for: a) + " The default is set in Settings › Permissions; arguments that set a mode win.")
                    .accessibilityLabel("Permission mode: \(current.label(for: a))")
                    .disabled(!a.isAgent || a.isHosted)
                }
                labelled("Role") {
                    FieldMenu(title: roles.first { $0.id == roleId }?.title ?? "None") {
                        Button("None") { roleId = "" }
                        ForEach(roles) { r in Button("\(r.title) · \(r.agent.displayName)") { applyRole(r) } }
                    }
                }
            }
            if agent(mark) == .claude {
                labelled("Resume a Claude conversation") {
                    FieldMenu(title: conversations.first { $0.id == resumeId }?.title ?? "New conversation") {
                        Button("New conversation") { resumeId = "" }
                        ForEach(conversations) { c in
                            Button("\(c.title) · \(c.modified.formatted(.relative(presentation: .named)))") { pickConversation(c) }
                        }
                    }
                }
                if let c = conversations.first(where: { $0.id == resumeId }), c.maybeOpen() {
                    Text("Active \(c.modified.formatted(.relative(presentation: .named))): close it in the other terminal first so two Claudes don't write to it.")
                        .ui(12).foregroundStyle(t.now.color)
                }
            }
            HStack(spacing: 6) {
                Toggle("Own git worktree", isOn: .constant(false)).disabled(true).ui(12.5)
                Text("not connected").ui(11.5).foregroundStyle(t.text3.color)
            }
        }
        .padding(.top, 8)
    }

    // MARK: When

    private var whenPicker: some View {
        HStack(spacing: 2) {
            whenButton(.now, "Now")
            whenButton(.next, "Next")
            Button { when = .tonight } label: { segment(nightly ? "Nightly 2 AM" : "Tonight 2 AM", on: when == .tonight, inset: 9) }
                .buttonStyle(.plain)
            if when == .tonight {
                Menu {
                    Button("Tonight 2:00 AM") { nightly = false }
                    Button("Nightly at 2:00 AM") { nightly = true }
                } label: { Text("▾").ui(11).foregroundStyle(t.text2.color) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            // A loop (LAB-254): start now, then send the message again every N minutes when the agent waits.
            Button { when = .every } label: { segment("Every " + Schedule.every(everyMinutes), on: when == .every, inset: 9) }
                .buttonStyle(.plain)
                .help("Start now, then send the message again every \(Schedule.every(everyMinutes)), when the agent is waiting (never while it works)")
            if when == .every {
                Menu {
                    ForEach(Schedule.everyChoices, id: \.self) { m in Button("Every " + Schedule.every(m)) { everyMinutes = m } }
                } label: { Text("▾").ui(11).foregroundStyle(t.text2.color) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            whenButton(.onDemand, "On demand")
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.control.color))
    }

    private func whenButton(_ w: When, _ label: String) -> some View {
        Button { when = w } label: { segment(label, on: when == w, inset: 9) }.buttonStyle(.plain)
    }

    private var primaryLabel: String {
        let ticket = (kind == .ticket || kind == .defect) && useTicket == nil
        switch when {
        case .now: return ticket ? "Create issue, launch ⌘↩" : kind == .workstream ? (linked ? "Create project, launch ⌘↩" : "Plan the project ⌘↩") : "Launch ⌘↩"
        case .next: return ticket ? "Create issue, next ⌘↩" : kind == .workstream && linked ? "Create project, next ⌘↩" : "Save as next ⌘↩"
        case .tonight: return nightly ? "Save for every night ⌘↩" : "Save for tonight ⌘↩"
        case .every: return "Launch, repeat every \(Schedule.every(everyMinutes)) ⌘↩"
        case .onDemand: return "Save on demand ⌘↩"
        }
    }

    /// Settings › General › Done when required (v2 only; off keeps 0.5's optional Done when).
    private var doneWhenNeeded: Bool { model.settings.ui2 && model.settings.doneWhenRequired }

    private var valid: Bool {
        if agent(mark).isHosted && hostedBlock != nil { return false }
        let has = !text.trimmingCharacters(in: .whitespaces).isEmpty || useTicket != nil
        if doneWhenNeeded && doneWhen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }   // NEW-30
        if (kind == .ticket || kind == .defect) && useTicket == nil { return has && (linked ? !teamKey.isEmpty : currentWorkstream != nil) }
        if kind == .workstream && linked { return has && !teamKey.isEmpty && codeOK }
        return has
    }

    // MARK: Behaviour

    /// Self-test only: the agent the next sheet opens with (`newsession <agent>`, LAB-1826).
    static var selfTestMark: SeatMark?

    private func appear() {
        DispatchQueue.main.async { textFocused = true }
        if SelfTest.isActive, let m = Self.selfTestMark { Self.selfTestMark = nil; DispatchQueue.main.async { select(m) } }
        roles = Role.load(agenticEngineering: model.settings.agenticEngineering.path)
        // LAB-1255: the project picker shows Linear's current list (fetched again when older than 10 s).
        model.loadWorkstreams(force: model.linearTeams.isEmpty, maxAge: 10)
        defaultWorkstream()
        let acc = model.settings.defaults(for: .claude).account
        let preferred = SeatMark(agent: .claude, account: acc)
        select(marks.contains(preferred) ? preferred : .claude1)
        if let preset = model.pendingSessionPreset {
            model.pendingSessionPreset = nil
            applyPreset(preset)
        } else if !SelfTest.isActive {
            switchTrack(.auto)
        }
        let env = ProcessInfo.processInfo.environment
        if let k = env["ONEROOF_SELFTEST_KIND"].flatMap(Kind.init(rawValue:)) { kind = k; kindTouched = true }
        if let k = env["ONEROOF_SELFTEST_TEAM"] { teamKey = k }
        if let w = env["ONEROOF_SELFTEST_WHEN"] {
            when = ["now": When.now, "next": .next, "tonight": .tonight, "every": .every, "ondemand": .onDemand][w] ?? .now
        }
        let dir = Workspace.projectsRoot
        DispatchQueue.global(qos: .userInitiated).async {
            let list = ConversationIndex.recent(in: ConversationIndex.folder(forLaunchDirectory: dir))
            DispatchQueue.main.async { conversations = list }
        }
    }

    /// Debounced 500 ms: ticket-type suggestion (intake), router suggestion (on-device model + seats), duplicate check.
    private func textChanged(_ v: String) {
        // A picked issue stays picked while you type (LAB-242: it is chosen on purpose in the Issue menu).
        // The kind stays what the owner picked (owner 10-20: "it starts as just a session and should remain just a
        // session"). The text only pre-picks the ticket type, for when the owner switches to Ticket.
        if !kindTouched {
            switch Intake.suggest(v) {
            case .session, .defect, .workstream: break
            case let k: ticketType = k
            }
        }
        refreshOpening()
        debounce?.cancel()
        let work = DispatchWorkItem {
            guard v.count > 6 else { return }
            if let w = currentWorkstream { model.loadIssues(w, maxAge: 120) }
            model.suggestAgent(for: v) { r, _ in
                suggestion = r
                let m = SeatMark(agent: r.agent, account: r.account)
                withAnimation(Motion.base) {
                    suggestedMark = m
                    if modelTrack == .auto, model.settings.isAgentEnabled(r.agent) {
                        mark = marks.contains(m) ? m : preferredSeat(for: r.agent)
                        if let md = r.model { modelName = md }
                    }
                }
            }
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Did the owner (or a role) write the opening message, rather than the sheet?
    private var openingTouched: Bool { openingSetByHand || opening != generatedOpening }

    /// LAB-638: what the opening message is built from — always what is picked now.
    private func openingFocus(issues: [PickedIssue]? = nil, w: LinearWorkstream? = nil) -> OpeningFocus {
        let ws = w ?? currentWorkstream
        let team = ws.flatMap { $0.team.isEmpty ? nil : $0.team } ?? openingTeam
        let creating = (kind == .ticket || kind == .defect) && useTicket == nil && issues == nil
        return OpeningFocus(team: team, teamName: model.linearTeams.first { $0.key == team }?.name,
                            project: ws?.wsId, projectTitle: ws?.title, issues: issues ?? picked,
                            newIssueTitle: creating ? text.trimmingCharacters(in: .whitespaces) : nil,
                            ask: creating ? "" : text, doneWhen: doneWhen)
    }

    /// The opening message (S09 §1.7): rebuilt from the picks until the owner edits it; an edited message keeps the
    /// owner's words and only its focus and issue blocks follow the picks (LAB-528).
    private func refreshOpening() {
        let f = openingFocus()
        if openingTouched { opening = Intake.syncOpening(opening, focus: f); return }
        let g = Intake.sessionOpening(f)
        generatedOpening = g
        opening = g
    }

    private func applyRole(_ r: Role) {
        roleId = r.id
        mark = SeatMark(agent: r.agent, account: model.settings.defaults(for: r.agent).account)
        if let m = r.model { modelName = m }
        if text.isEmpty { text = r.title }
        opening = r.opening(repo: Workspace.repoLabel(for: repo), workstream: currentWorkstream?.wsId)
        openingSetByHand = true
    }

    private func pickConversation(_ c: Conversation) {
        resumeId = c.id
        if text.isEmpty { text = c.title }
        if wsText.isEmpty, let ws = Workspace.workstream(in: c.title + " " + (c.lastPrompt ?? "")) { wsText = ws }
    }

    private func go(launch: Bool, forcePlanned: Bool = false) {
        let typed = text.trimmingCharacters(in: .whitespaces)
        let title = typed.isEmpty ? (useTicket?.shortTitle ?? "") : typed
        if kind == .workstream && useTicket == nil, linked, let team = currentTeam {
            busy = true
            let ms = milestonesText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            model.createProject(team: team, code: projectCode.trimmingCharacters(in: .whitespaces).uppercased(), title: title,
                                summary: doneWhen, milestones: ms) { r in
                busy = false
                switch r {
                case .success(let p):
                    model.planWorkstreamSession(title: title, details: doneWhen, project: p)
                    if launch && !forcePlanned, let s = model.selected { model.launch(s) }
                    close()
                case .failure(let e): error = "Linear: \(e)"
                }
            }
            return
        }
        if kind == .workstream && useTicket == nil {
            model.planWorkstreamSession(title: title, details: doneWhen)
            if launch, let s = model.selected { model.launch(s) }
            close()
            return
        }
        func makeSession(ticket: LinearIssue?, w: LinearWorkstream?) {
            let effectiveMark: SeatMark = {
                if modelTrack == .auto {
                    let r = activeAutoRoute
                    let routed = SeatMark(agent: r.agent, account: r.account)
                    return marks.contains(routed) ? routed : preferredSeat(for: r.agent)
                }
                return mark
            }()
            let a = agent(effectiveMark)
            // LAB-3139: build SessionOrchestration (Auto-Routing, Delegation Roster, Closed-Loop Adversarial Review).
            var orch: SessionOrchestration? = a.isAgent ? SessionOrchestration(
                autoRouted: modelTrack == .auto,
                routingReason: modelTrack == .auto ? activeAutoRoute.reason : nil,
                maxSubagents: subagentMode == .managed ? subagentCap : 0,   // ONR-87: Off adds no helper advice
                allowMeteredSubagents: allowMeteredSubagents,
                delegationRoster: activeDelegationRoster,
                adversarialReviewEnabled: adversarialReview,
                reviewerAgent: adversarialReview ? activeReviewerSuggestion.agent : nil,
                reviewerModel: adversarialReview ? activeReviewerSuggestion.model : nil,
                maxReviewRounds: maxReviewRounds,
                reviewPhase: adversarialReview ? .awaitingDeliverable : .inactive,
                initialCommit: adversarialReview ? AppModel.currentGitHead(repoPath: repo) : nil,
                dualReview: adversarialReview ? twoReviewers : nil
            ) : nil
            // ONR-87: the session's Crew (companions, rounds per change, subagent policy) is saved with it.
            if a.isAgent, var o = orch { o.crew = crewToSave; orch = o }
            // ONR-149: the review loop's engine is pinned now (Settings › Permissions › Orchestration engine).
            if a.isAgent, var o = orch { model.pinEngine(&o); orch = o }
            // LAB-248: a new issue's real key replaces the placeholder (the template is rebuilt unless edited).
            let several = ticket != nil && ticket?.id == useTicket?.id && !moreTickets.isEmpty
            if several {
                opening = openingTouched ? Intake.syncOpening(opening, focus: openingFocus(w: w))
                    : Intake.sessionOpening(openingFocus(w: w))
            } else if let tk = ticket {
                let one = [PickedIssue(key: tk.identifier, title: tk.shortTitle, state: tk.state, url: tk.url.isEmpty ? nil : tk.url)]
                if !openingTouched {
                    opening = Intake.sessionOpening(openingFocus(issues: one, w: w))
                } else if opening.contains(Intake.newIssueKey) {
                    opening = opening.replacingOccurrences(of: Intake.newIssueKey, with: tk.identifier)
                }
            }
            var finalOpening = opening
            if let orch {
                let block = OrchestrationPlanner.delegationPromptBlock(for: orch)
                if !block.isEmpty && !finalOpening.contains("Orchestration & Delegation") && !finalOpening.contains("Adversarial Review Loop") {
                    finalOpening = finalOpening.isEmpty ? block : finalOpening + "\n\n" + block
                }
            }
            let sessionName = several ? Intake.sessionName(keys: pickedIssues.map(\.identifier), title: typed)
                : ticket.map { Intake.sessionName(key: $0.identifier, title: title) } ?? title
            var s = Session(name: sessionName, agent: a,
                            account: a == .claude || effectiveMark.number > 1 ? effectiveMark.accountID : (AccountResolver.choices(for: a).first),
                            repoPath: repo,
                            workstream: w?.wsId ?? (wsText.trimmingCharacters(in: .whitespaces).isEmpty ? Workspace.workstream(in: title) : wsText.trimmingCharacters(in: .whitespaces).uppercased()),
                            objective: doneWhen, openingMessage: a.isAgent ? ImageAttachments.openingMessage(finalOpening, images: images) : "",
                            lifecycle: forcePlanned || when == .onDemand ? .planned : .next,
                            startInRepo: startInRepo,
                            agentArgs: a.isAgent ? (resumeId.isEmpty ? [] : ["--resume", resumeId]) + Session.parseArgs(args) : [],
                            model: modelName.trimmingCharacters(in: .whitespaces).isEmpty ? (modelTrack == .auto ? activeAutoRoute.model : nil) : modelName,
                            ticket: ticket?.identifier, ticketId: ticket?.id,
                            ticketTeam: ticket == nil ? w?.team : (w?.team ?? (teamKey.isEmpty ? nil : teamKey)))
            s.orchestration = orch
            if a.isHosted { s.hostedConnectionID = hostedConnectionID; s.model = modelName; s.startInRepo = true; s.agentArgs = []; s.permissionMode = .manual }
            else if a.isAgent {   // LAB-1600; LAB-1935: the owner's own flags for that mode come along
                // ONR-112: a mode picked here wins, with the owner's flags for it; else the launch default (R1 #1: a
                // "No waiting" promotion uses Auto's standard flags).
                if let m = permMode {
                    s.permissionMode = m
                    s.permissionFlags = model.settings.permissionFlags(for: a, mode: m)
                } else {
                    let launch = model.settings.launchPermission(for: a)
                    s.permissionMode = launch.mode
                    s.permissionFlags = launch.flags
                }
            }
            if several { s.moreTickets = moreTickets.map { SessionIssue(key: $0.identifier, id: $0.id, team: s.ticketTeam) } }
            if let r = roles.first(where: { $0.id == roleId }) { s.tags = [Sticker.resolve(r.kind).builtIn ? r.kind : "review"] }
            model.createPlanned(s, launchNow: launch && !forcePlanned, in: targetWindowId.flatMap { model.window($0) } ?? win)   // LAB-1514
            if when == .tonight && !forcePlanned, let i = model.item(s.id) { model.schedule(i, hour: 2, minute: 0, nightly: nightly) }
            if when == .every && !forcePlanned, let i = model.item(s.id) { model.repeatEvery(i, minutes: everyMinutes) }
            close()
        }
        if let tk = useTicket { makeSession(ticket: tk, w: currentWorkstream); return }
        if (kind == .ticket || kind == .defect), currentWorkstream != nil || (linked && !teamKey.isEmpty) {
            busy = true
            let w = currentWorkstream
            let type: WorkKind = kind == .defect ? .defect : ticketType
            model.createTicket(kind: type, title: title, details: doneWhen, in: w, team: teamKey,
                               workspaceId: teamWorkspaceId.isEmpty ? nil : teamWorkspaceId, milestone: nil, planSession: false,
                               images: images) { r in
                busy = false
                switch r {
                case .success(let issue): makeSession(ticket: issue, w: w)
                case .failure(let e): error = "Linear: \(e)"
                }
            }
            return
        }
        makeSession(ticket: nil, w: currentWorkstream)
    }
}

/// The sheet's own window, so its ⌘V monitor ignores keys meant for other windows (LAB-462).
final class WindowRef: ObservableObject {
    weak var window: NSWindow?
}

private struct WindowReader: NSViewRepresentable {
    let ref: WindowRef
    func makeNSView(context: Context) -> NSView { Reader(ref: ref) }
    func updateNSView(_ v: NSView, context: Context) {}

    final class Reader: NSView {
        let ref: WindowRef
        init(ref: WindowRef) { self.ref = ref; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not supported") }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); ref.window = window }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
