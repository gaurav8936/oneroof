import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// LAB-3132 · Use Cases Hub: combines templateable business-process Use Cases (primary) with the existing Linear
// Projects & Admin view (secondary) under the renamed left-rail "Use Cases" entry sitting directly above BUILD.

enum UseCasesHubTab: String, CaseIterable {
    case useCases = "Use Cases"
    case projects = "Projects & Admin"
}

/// Lightweight metadata summary read off-main-thread from a use case folder (`system.yaml` + folder counts).
struct UseCaseSummary: Equatable, Sendable {
    var purpose: String
    var customer: String?
    var archetypes: [String]
    var recipes: Int
    var agents: Int
    var evalSets: Int

    static func load(path: String) -> UseCaseSummary {
        guard !path.isEmpty else {
            return UseCaseSummary(purpose: "No folder attached.", customer: nil, archetypes: [], recipes: 0, agents: 0, evalSets: 0)
        }
        let sys = SystemProjectChecks.read(path, "system.yaml")
        let purpose = sys?["purpose"]?.string
            ?? sys?["description"]?.string
            ?? "Templateable business process automated with One Roof."
        let customer = sys?["customer"]?.string
        let archetypes = sys?["archetypes"]?.strings ?? []
        let fm = FileManager.default
        func count(_ sub: String, ext: String) -> Int {
            let dir = (path as NSString).appendingPathComponent(sub)
            return ((try? fm.contentsOfDirectory(atPath: dir)) ?? [])
                .filter { $0.hasSuffix(ext) && !$0.hasSuffix(".layout.json") }
                .count
        }
        return UseCaseSummary(
            purpose: purpose,
            customer: customer,
            archetypes: archetypes,
            recipes: count("recipes", ext: ".yaml"),
            agents: count("agents", ext: ".yaml"),
            evalSets: count("evals/sets", ext: ".yaml")
        )
    }
}

struct UseCasesHubView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    @ObservedObject var projects = ProjectCenter.shared
    @Environment(\.theme) private var t

    @State private var tab: UseCasesHubTab = SelfTest.workSelect != nil ? .projects : .useCases
    @State private var selectedPath: String = ""
    @State private var query = ""
    @State private var summaries: [String: UseCaseSummary] = [:]

    /// Deduplicate symlink-aliased paths (e.g. /tmp/... vs /private/tmp/...) while preferring the active entry.
    private var uniqueProjects: [ProjectRef] {
        var seen: [String: Int] = [:]
        var out: [ProjectRef] = []
        let activeCanon = URL(fileURLWithPath: projects.currentPath).resolvingSymlinksInPath().standardizedFileURL.path
        for p in projects.projects {
            let canon = URL(fileURLWithPath: p.path).resolvingSymlinksInPath().standardizedFileURL.path
            if let idx = seen[canon] {
                if p.path == projects.currentPath || canon == activeCanon { out[idx] = p }
            } else {
                seen[canon] = out.count
                out.append(p)
            }
        }
        return out
    }

    private var filtered: [ProjectRef] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return uniqueProjects }
        return uniqueProjects.filter { p in
            p.name.lowercased().contains(q)
                || (summaries[p.path]?.purpose.lowercased().contains(q) ?? false)
                || (summaries[p.path]?.archetypes.contains { $0.lowercased().contains(q) } ?? false)
        }
    }

    private var customUseCases: [ProjectRef] { filtered.filter { !$0.readOnly } }
    private var templateUseCases: [ProjectRef] { filtered.filter { $0.readOnly } }

    private var selected: ProjectRef? {
        projects.projects.first { $0.path == selectedPath } ?? projects.projects.first { $0.path == projects.currentPath } ?? projects.projects.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch tab {
            case .useCases:
                useCasesBody
            case .projects:
                WorkView(model: model)
            }
        }
        .background(t.window.color)
        .onAppear {
            if selectedPath.isEmpty { selectedPath = projects.currentPath }
            if SelfTest.workSelect != nil { tab = .projects }
        }
        .task(id: projects.projects.map(\.path).joined(separator: "|")) {
            let paths = projects.projects.map(\.path)
            let loaded: [String: UseCaseSummary] = await Task.detached(priority: .userInitiated) {
                var out: [String: UseCaseSummary] = [:]
                for p in paths where !p.isEmpty { out[p] = UseCaseSummary.load(path: p) }
                return out
            }.value
            summaries = loaded
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Use Cases")
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Use Cases")
                .ui(17, .semibold)
                .foregroundStyle(t.text.color)
            HStack(spacing: 2) {
                ForEach(UseCasesHubTab.allCases, id: \.self) { tb in
                    let on = tab == tb
                    Button { tab = tb } label: {
                        Text(tb.rawValue)
                            .ui(12.5, on ? .semibold : .medium)
                            .foregroundStyle((on ? t.text : t.text2).color)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(on ? t.surface.color : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("usecases.tab.\(tb == .useCases ? "usecases" : "projects")")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(2)
            .background(t.control.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer()

            if tab == .useCases {
                Button {
                    projects.chooseFolder()
                    selectedPath = projects.currentPath
                } label: {
                    Label("Open folder…", systemImage: "folder")
                        .ui(12, .medium)
                        .foregroundStyle(t.text.color)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(t.control.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(t.separator.color, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    NewSystemWindow.show(theme: model.themes.centre)
                } label: {
                    Label("New Use Case", systemImage: "plus")
                        .ui(12, .semibold)
                        .foregroundStyle(t.onAccent.color)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(t.accent.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("usecases.new")
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 50)
        .background(t.window.color)
    }

    private var useCasesBody: some View {
        HStack(spacing: 0) {
            leftList.frame(width: 360)
            Divider()
            if let uc = selected {
                detailPane(uc)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var leftList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(t.text3.color)
                TextField("Filter use cases or templates", text: $query)
                    .textFieldStyle(.plain)
                    .ui(12.5)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(t.text3.color)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(t.surface.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(t.separator.color, lineWidth: 1))
            .padding(.horizontal, 14)
            .padding(.top, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sectionHeader("YOUR USE CASES", count: customUseCases.count)
                    if customUseCases.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No custom use cases yet.")
                                .ui(12.5, .semibold).foregroundStyle(t.text.color)
                            Text("Create a new templateable business process from scratch, or duplicate a reference template below to start customizing.")
                                .ui(11.5).foregroundStyle(t.text2.color)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Button("New Use Case") { NewSystemWindow.show(theme: model.themes.centre) }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                Button("Duplicate Active") {
                                    projects.copyCurrentToNewProject()
                                    selectedPath = projects.currentPath
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                            }
                            .padding(.top, 2)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(t.separator.color, lineWidth: 1))
                    } else {
                        ForEach(customUseCases) { uc in useCaseRow(uc) }
                    }

                    sectionHeader("TEMPLATES & REFERENCE", count: templateUseCases.count)
                    ForEach(templateUseCases) { uc in useCaseRow(uc) }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
        }
        .background(t.sidebar.color)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
            Spacer()
            Text("\(count)").ui(10.5, .semibold, mono: true).foregroundStyle(t.text3.color)
        }
        .padding(.top, 4)
    }

    private func useCaseRow(_ uc: ProjectRef) -> some View {
        let isSelected = selected?.path == uc.path
        let isActive = projects.currentPath == uc.path
        let sum = summaries[uc.path]
        return Button {
            selectedPath = uc.path
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(uc.name).ui(13.5, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                    Spacer(minLength: 4)
                    if isActive {
                        Text("ACTIVE")
                            .ui(9.5, .bold)
                            .foregroundStyle(t.diffAddText.color)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(t.diffAddFill.color, in: Capsule())
                    }
                    if uc.readOnly {
                        Text(uc.example == true ? "TEMPLATE" : "REFERENCE")
                            .ui(9.5, .bold)
                            .foregroundStyle(t.text2.color)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(t.control.color, in: Capsule())
                    }
                }
                if let sum {
                    Text(sum.purpose)
                        .ui(11.5)
                        .foregroundStyle(t.text2.color)
                        .lineLimit(2)
                    HStack(spacing: 10) {
                        Text("\(sum.recipes) recipes")
                        Text("·")
                        Text("\(sum.agents) agents")
                        Text("·")
                        Text("\(sum.evalSets) evals")
                    }
                    .ui(10.5, mono: true)
                    .foregroundStyle(t.text3.color)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((isSelected ? t.accent.color.opacity(0.10) : t.surface.color), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke((isSelected ? t.accent : t.separator).color, lineWidth: isSelected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }

    private func detailPane(_ uc: ProjectRef) -> some View {
        let isActive = projects.currentPath == uc.path
        let sum = summaries[uc.path]
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(uc.name).ui(22, .bold).foregroundStyle(t.text.color)
                            if isActive {
                                Text("ACTIVE USE CASE")
                                    .ui(10, .bold)
                                    .foregroundStyle(t.diffAddText.color)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(t.diffAddFill.color, in: Capsule())
                            } else if uc.readOnly {
                                Text(uc.example == true ? "TEMPLATE · READ-ONLY" : "REFERENCE · READ-ONLY")
                                    .ui(10, .bold)
                                    .foregroundStyle(t.text2.color)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(t.control.color, in: Capsule())
                            }
                        }
                        if let sum {
                            Text(sum.purpose)
                                .ui(13.5)
                                .foregroundStyle(t.text2.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !uc.path.isEmpty {
                            Text(uc.path)
                                .ui(11, mono: true)
                                .foregroundStyle(t.text3.color)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        if !isActive {
                            Button("Set Active") { projects.open(uc.path) }
                                .buttonStyle(.borderedProminent)
                        }
                        Button(uc.readOnly ? "Duplicate as Use Case…" : "Duplicate…") {
                            if !isActive { projects.open(uc.path) }
                            projects.copyCurrentToNewProject()
                            selectedPath = projects.currentPath
                        }
                        .buttonStyle(.bordered)
                        if !uc.path.isEmpty {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: uc.path)])
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.bordered)
                            .help("Reveal use case folder in Finder")
                        }
                    }
                }

                if let sum {
                    HStack(spacing: 12) {
                        statCard("Recipes", "\(sum.recipes)", icon: "rectangle.3.group")
                        statCard("Agents", "\(sum.agents)", icon: "person.2")
                        statCard("Eval sets", "\(sum.evalSets)", icon: "chart.bar.xaxis")
                        statCard("Mode", uc.readOnly ? "Template" : "Editable", icon: uc.readOnly ? "doc.on.doc" : "pencil")
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("BUILD & RUN PIPELINE")
                        .ui(11, .bold).tracking(0.6).foregroundStyle(t.text3.color)
                    Text("Jump directly into any stage of this use case. Selecting a stage activates this use case and opens its Build canvas.")
                        .ui(12).foregroundStyle(t.text2.color)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 10)], spacing: 10) {
                        stageCard("Intake", "Contract board & safety gate", icon: "list.bullet.clipboard", uc: uc) {
                            PlaceBuildCenter.shared.intakeMode = .build
                            model.show(.intake, in: win)
                        }
                        stageCard("Tools", "Connected tools & capabilities", icon: "wrench.and.screwdriver", uc: uc) {
                            model.show(.tools, in: win)
                        }
                        stageCard("Factory", "Recipes & workflow designer", icon: "rectangle.3.group", uc: uc) {
                            FactoryBuildCenter.shared.mode = .build
                            model.show(.factory, in: win)
                        }
                        stageCard("Agents", "Agent builder, models & team", icon: "person.2", uc: uc) {
                            PlaceBuildCenter.shared.agentsMode = .build
                            model.show(.agents, in: win)
                        }
                        stageCard("Evals", "Golden sets, bars & watch", icon: "chart.bar.xaxis", uc: uc) {
                            BuildPlacesCenter.shared.binding("evals").wrappedValue = .build
                            model.show(.evals, in: win)
                        }
                        stageCard("Train", "Training pipeline & labelling", icon: "brain", uc: uc) {
                            BuildPlacesCenter.shared.binding("train").wrappedValue = .build
                            model.show(.train, in: win)
                        }
                        stageCard("Ship", "Package composer & promotion", icon: "shippingbox", uc: uc) {
                            BuildPlacesCenter.shared.binding("ship").wrappedValue = .build
                            model.show(.ship, in: win)
                        }
                        stageCard("Emulator", "Live system map & triggers", icon: "play.display", uc: uc) {
                            BuildPlacesCenter.shared.binding("emulator").wrappedValue = .build
                            model.show(.emulator, in: win)
                        }
                        stageCard("QA", "End-to-end trials & rig", icon: "flask", uc: uc) {
                            model.show(.trials, in: win)
                        }
                    }
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Workspace Projects & Roadmap")
                            .ui(13, .semibold).foregroundStyle(t.text.color)
                        Text("Need Linear projects, milestones, or tickets? Switch to the Projects & Admin tab above.")
                            .ui(12).foregroundStyle(t.text2.color)
                    }
                    Spacer()
                    Button("Open Projects & Admin") { tab = .projects }
                        .buttonStyle(.bordered)
                }
                .padding(14)
                .background(t.surface.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(t.separator.color, lineWidth: 1))
            }
            .padding(24)
            .frame(maxWidth: 960, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(t.canvas.color)
    }

    private func statCard(_ title: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11)).foregroundStyle(t.text3.color)
                Text(title.uppercased()).ui(10, .bold).tracking(0.5).foregroundStyle(t.text3.color)
            }
            Text(value).ui(18, .semibold).foregroundStyle(t.text.color)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(t.separator.color, lineWidth: 1))
    }

    private func stageCard(_ title: String, _ sub: String, icon: String, uc: ProjectRef, action: @escaping () -> Void) -> some View {
        Button {
            if projects.currentPath != uc.path { projects.open(uc.path) }
            action()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(t.accent.color)
                    .frame(width: 24, height: 24)
                    .background(t.accent.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).ui(13, .semibold).foregroundStyle(t.text.color)
                    Text(sub).ui(11.5).foregroundStyle(t.text2.color).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(t.text3.color)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(t.surface.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(t.separator.color, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("No use case selected").ui(16, .semibold).foregroundStyle(t.text.color)
            Text("Create a new templateable business process or open an existing use case folder.")
                .ui(13).foregroundStyle(t.text2.color)
            Button("New Use Case") { NewSystemWindow.show(theme: model.themes.centre) }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.canvas.color)
    }
}
