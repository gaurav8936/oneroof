import SwiftUI

// LAB-ONEROOF-IPAD · One Roof for iPad (v1). A new app that grows to the whole Mac app, one version at a time
// (docs/strategy/20261207_01_one-roof-for-ipad.md). The work still runs only on the Mac: like the iPhone app, the iPad
// talks to the Mac's helper (bridge/roof_bridge.py) directly, over Tailscale or through the relay, and shares the
// iPhone's model, connection, terminal, files and look code (../OneRoofPhone). What is the iPad's own: the shell, a
// sidebar shaped like the Mac's rail with all 16 places, and pages laid out for the big screen.

/// LAB-2877 · the iPad's root inside the one universal app (App.swift shows it when the device is an iPad): pairing,
/// then the iPad shell with its refresh loops.
struct PadAppRoot: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.pairing == nil {
            NavigationStack { PairView() }
        } else {
            PadRoot()
                .task { AppDelegate.model = model; await Push.shared.start() }
                .task {
                    while !Task.isCancelled {
                        await model.refresh()
                        try? await Task.sleep(for: .seconds(model.openSessions > 0 ? 5 : 3))
                    }
                }
                .task {
                    while !Task.isCancelled {
                        await model.refreshFiles()
                        try? await Task.sleep(for: .seconds(60))
                    }
                }
        }
    }
}

/// The iPad window. Sessions and Inbox are three columns, like the Mac's Sessions place (rail · list · the open
/// session); every other place is the rail and its page.
struct PadRoot: View {
    @Environment(AppModel.self) private var model
    /// LAB-2870: each iPad window keeps its own place (SceneStorage), starting from the last one used (or -padPlace).
    @SceneStorage("padPlace") private var stored = UserDefaults.standard.string(forKey: "padPlace") ?? PadPlace.sessions.rawValue
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var session: String?        // the open session (Sessions)
    @State private var asking: String?         // the picked waiting session or loop item (Inbox)
    // ONR-97 · one hub per window
    @State private var admin = false
    @State private var useCases: [PadUseCase] = []
    @AppStorage("padProject") private var projectCode = ""   // the picked project's code (Projects), kept
    @State private var inboxLoops = InboxLoops()
    @State private var loopsModel = LoopsModel()       // LAB-2871
    @AppStorage("padLoop") private var loopName = ""
    @State private var palette = false

    private var current: PadPlace { PadPlace(rawValue: stored) ?? .sessions }
    private var place: Binding<PadPlace?> {
        Binding(get: { current }, set: { if let p = $0 { stored = p.rawValue } })
    }

    var body: some View {
        Group {
            switch current {
            case .sessions:
                NavigationSplitView(columnVisibility: $columns) {
                    rail
                } content: {
                    PadSessionsList(selected: $session)
                        .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 460)
                } detail: {
                    PadSessionDetail(id: $session)
                }
            case .needsYou:
                NavigationSplitView(columnVisibility: $columns) {
                    rail
                } content: {
                    PadInboxList(selected: $asking, loops: inboxLoops)
                        .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 460)
                } detail: {
                    PadInboxDetail(id: asking, loops: inboxLoops)
                }
            case .loops:   // LAB-2871
                NavigationSplitView(columnVisibility: $columns) {
                    rail
                } content: {
                    PadLoopsList(selected: Binding(get: { loopName.isEmpty ? nil : loopName }, set: { loopName = $0 ?? "" }), loops: loopsModel)
                        .navigationSplitViewColumnWidth(min: 320, ideal: 400, max: 480)
                } detail: {
                    NavigationStack { PadLoopDetail(name: loopName.isEmpty ? nil : loopName, loops: loopsModel) }
                }
            case .work:   // LAB-2867
                NavigationSplitView(columnVisibility: $columns) {
                    rail
                } content: {
                    PadWorkList(admin: $admin, selected: project, cases: $useCases)
                        .navigationSplitViewColumnWidth(min: 320, ideal: 400, max: 480)
                } detail: {
                    NavigationStack {
                        if admin { PadProjectDetail(code: projectCode.isEmpty ? nil : projectCode).id(projectCode) }
                        else { PadPipeline(cases: $useCases) }
                    }
                }
            default:
                NavigationSplitView(columnVisibility: $columns) {
                    rail
                } detail: {
                    PadPage(place: current)
                }
            }
        }
        // ONR-94 · refresh the badge even when Inbox is closed.
        .task(id: model.pairing?.name) {
            while !Task.isCancelled {
                await inboxLoops.refreshDesk(model)
                try? await Task.sleep(for: .seconds(45))
            }
        }
        // An alert or the Live Activity asked for a session or a file: go to the place that shows it.
        .onChange(of: model.openSessionId) { openRequested() }
        .onAppear {
            // Tests and the simulator: `-OneRoofOpen <session id>` opens that session at launch (like -OneRoofPair);
            // `-padPlace <place>` starts on a place (it is the stored place's key).
            // A -padPlace launch argument wins over the window's remembered place (pad-sim.sh PLACE=…).
            if let p = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["padPlace"] as? String,
               PadPlace(rawValue: p) != nil { stored = p }
            if let id = UserDefaults.standard.string(forKey: "OneRoofOpen") { model.openSessionId = id }
            if UserDefaults.standard.bool(forKey: "OneRoofPalette") { palette = true }   // -OneRoofPalette YES: ⌘K at launch
            openRequested()
        }
        .onChange(of: model.openFile) { if model.openFile != nil { stored = PadPlace.files.rawValue } }
        .onChange(of: stored) { UserDefaults.standard.set(stored, forKey: "padPlace") }   // a new window starts here
        .environment(\.padOpen, PadOpen { stored = $0.rawValue })
        .background(PadKeys(place: place))
        .background(Button("") { palette = true }.keyboardShortcut("k", modifiers: .command).opacity(0))   // LAB-2870
        .sheet(isPresented: $palette) {
            PadPalette { pick in
                palette = false
                switch pick {
                case .place(let p): stored = p.rawValue
                case .session(let id): model.openSessionId = id
                case .project(let code): admin = true; stored = PadPlace.work.rawValue; projectCode = code
                }
            }
        }
    }

    private var project: Binding<String?> {
        Binding(get: { projectCode.isEmpty ? nil : projectCode }, set: { projectCode = $0 ?? "" })
    }

    private var rail: some View {
        PadRail(selection: place, desk: inboxLoops).navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { palette = true } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel("Go to (⌘K)")
                }
            }
    }

    private func openRequested() {
        guard let id = model.openSessionId else { return }
        model.openSessionId = nil
        stored = PadPlace.sessions.rawValue
        session = id
    }
}

/// The Mac's rail as an iPad sidebar: WORK · BUILD · RUN · SANDBOX with their micro-labels, then Files and Macs.
/// A place that a later iPad version brings shows its version on the right.
struct PadRail: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: PadPlace?
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }

    let desk: InboxLoops // ONR-94
    private var waiting: Int { waitingSessions(model, desk).count + desk.plans.count + desk.items.count + desk.alerts.count }

    var body: some View {
        List(selection: $selection) {
            ForEach(PadPlace.Group.allCases, id: \.self) { g in
                Section {
                    ForEach(g.places) { p in
                        row(p).tag(p)
                    }
                } header: {
                    if !g.rawValue.isEmpty {
                        Text(g.rawValue).font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(look.text2)
                            .accessibilityHint(g.purpose)
                    }
                }
            }
            Section("Seat usage") { DeskUsage(seats: desk.seats) }
        }
        .listStyle(.sidebar)
        .refreshable { await desk.refreshDesk(model) }
        .navigationTitle("One Roof")
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                RoofMark(height: 16)
                Text(model.multiMac ? "\(model.pairings.count) Macs" : model.pairing?.name ?? "")
                    .font(.caption).foregroundStyle(look.text2).lineLimit(1)
                Spacer()
                Text("iPad v\(PadPlace.builtVersion)").font(.caption2.monospaced()).foregroundStyle(look.text3)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(.bar)   // the list scrolls under it (landscape: the rail is taller than the screen)
        }
    }

    @ViewBuilder private func row(_ p: PadPlace) -> some View {
        HStack {
            Label(p.title, systemImage: p.symbol(count: p == .needsYou ? waiting : 0))
                .foregroundStyle(p.isLive ? look.text : look.text2)
            Spacer()
            if p == .needsYou && waiting > 0 {
                Text("\(waiting)").font(.caption.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(desk.urgent ? Color.red : look.accent))
            } else if !p.isLive {
                Text("v\(p.version)").font(.caption2.monospaced().weight(.semibold)).foregroundStyle(look.text3)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(look.border, lineWidth: 1))
            }
        }
    }
}

/// Opens a place in this window (Home's stories use it).
struct PadOpen { let open: (PadPlace) -> Void; init(_ open: @escaping (PadPlace) -> Void) { self.open = open } }
private struct PadOpenKey: EnvironmentKey { static let defaultValue = PadOpen { _ in } }
extension EnvironmentValues {
    var padOpen: PadOpen {
        get { self[PadOpenKey.self] }
        set { self[PadOpenKey.self] = newValue }
    }
}

/// One place's page.
struct PadPage: View {
    let place: PadPlace
    var body: some View {
        switch place {
        case .files: FilesTab()
        case .macs: PadSettings()
        case .home: PadHome()   // LAB-2866
        case .trace: PadTrace()       // LAB-2872
        case .machine: PadMachine()   // LAB-2872 + LAB-2863
        case .ship: PadShip()         // LAB-2873
        case .intake: PadIntake()     // LAB-2874 (v4 · Build)
        case .factory: PadFactory()
        case .agents: PadAgents()
        case .evals: PadEvals()
        case .train: PadTrain()
        case .emulator: PadEmulator()   // LAB-2875 (v5 · Sandbox and Learn)
        case .trials: PadTrials()
        case .learn: PadLearn()
        case .tools: PadTools()             // ONR-IPHONE (v8 · Mac 2.2.0 places)
        case .experiments: PadExperiments()
        default: PadComing(place: place)
        }
    }
}

/// The iPhone's Settings form (Macs, keys, devices, look, alerts, files) inside the iPad shell, without its Done button.
// PadSettings (this iPad · One Roof on the Mac) is in PadParity.swift (LAB-2876).

/// A hardware keyboard: ⌃⌘1–9 and the Mac's letters open the places, as on the Mac (KeymapV2.places).
struct PadKeys: View {
    @Binding var place: PadPlace?
    var body: some View {
        ZStack {
            ForEach(PadPlace.allCases.filter { $0.controlKey != nil }) { p in
                Button("") { place = p }
                    .keyboardShortcut(KeyEquivalent(p.controlKey!), modifiers: [.control, .command])
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 0, height: 0).opacity(0)
    }
}
