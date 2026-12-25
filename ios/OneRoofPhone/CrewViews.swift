import SwiftUI

// ONR-155 · New Session's Crew on the iPhone (and the iPad, which shares the sheet): the Mac's four presets, each with
// the line of agents it means for this lead, "Edit crew…" for companions one by one, and Subagents (the model's own, or
// Manual: up to N helpers from the agents picked). Needs One Roof 2.2.6-dev.15 + helper 0.23.2 on the Mac; with an older
// Mac the sheet keeps the review strip it had (MacReviewSection).

extension MacAppStatus {
    /// The Mac takes a Crew with session.new (app action + helper that passes the args on).
    var crewReady: Bool { can("session.new") && can("session.new.crew") && crewArgs == true }
    var crewRoles: [CrewRole] {
        let r = roles ?? []
        return r.contains { $0.id == "reviewer" } ? r : [.reviewer] + r
    }
}

struct CrewSection: View {
    @Binding var choice: CrewChoice
    let status: MacAppStatus
    let lead: String
    /// The coding agents with a seat on the Mac (switched on there).
    let on: [String]

    private var roles: [CrewRole] { status.crewRoles }

    var body: some View {
        Section {
            ForEach(CrewPreset.allCases.filter { $0 != .custom || choice.preset == .custom }) { p in
                Button {
                    choice.pick(p)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title).foregroundStyle(.primary)
                            Text(previewLine(p)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        if choice.preset == p { Image(systemName: "checkmark").foregroundStyle(.tint).bold() }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("crew-\(p.rawValue)")
                .accessibilityLabel("Crew \(p.title): \(previewLine(p))\(choice.preset == p ? ", selected" : "")")
            }
            NavigationLink {
                CrewEditor(choice: $choice, roles: roles, lead: lead, on: on)
            } label: {
                Label("Edit crew…", systemImage: "slider.horizontal.3")
            }
            .accessibilityIdentifier("crew-edit")
            if choice.preset != .solo && choice.preset != .custom {
                // Review R3 (Codex #1): only agents that are on; a pick that goes away returns to Auto everywhere.
                Picker("Reviewer", selection: $choice.reviewer) {
                    ForEach(CrewChoice.reviewerChoices(lead: lead, on: on), id: \.0) { Text($0.1).tag($0.0) }
                }
                .onAppear { choice.reconcile(lead: lead, on: on) }
                Toggle("Two reviewers", isOn: $choice.two)
            }
            if choice.preset != .solo {
                Stepper("Ask me after \(choice.rounds) round\(choice.rounds == 1 ? "" : "s") on one change", value: $choice.rounds, in: 1...5)
            }
        } header: {
            Text("Crew")
                // Review (Codex loop 6 #1): on the section, so a lead change is reconciled under every preset (the
                // reviewer picker is hidden on Solo and Custom).
                .onChange(of: lead) { choice.reconcile(lead: lead, on: on) }
                .onChange(of: on) { choice.reconcile(lead: lead, on: on) }
                .onAppear { choice.reconcile(lead: lead, on: on) }
        } footer: {
            if let p = choice.problem(lead: lead, roles: roles, on: on) {
                Text(p).foregroundStyle(.orange)
            } else {
                Text(choice.viaMac ? "One Roof on the Mac starts this session, so its companions and helpers run as they do there."
                                   : "Solo: the session starts as before.")
            }
        }
        SubagentsSection(choice: $choice, lead: lead, on: on)
    }

    private func previewLine(_ p: CrewPreset) -> String {
        var c = choice
        if p != c.preset { c.pick(p) }
        return c.line(lead: lead, on: on, roles: roles)
    }
}

struct SubagentsSection: View {
    @Binding var choice: CrewChoice
    let lead: String
    let on: [String]

    var body: some View {
        Section {
            Picker("Subagents", selection: $choice.manual) {
                Text("Model").tag(false)
                Text("Manual").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("crew-subagents")
            if choice.manual {
                Picker("Up to", selection: $choice.cap) {
                    ForEach([1, 2, 3, 5], id: \.self) { Text("\($0) helper\($0 == 1 ? "" : "s")").tag($0) }
                }
                ForEach(on, id: \.self) { a in
                    Toggle(CrewAgents.name(a) + (a == lead ? " (another \(CrewAgents.name(a)))" : ""),
                           isOn: Binding(get: { choice.helpers?.contains(a) ?? true },
                                         set: { v in
                                             var h = choice.helpers ?? Set(on)
                                             if v { h.insert(a) } else { h.remove(a) }
                                             choice.helpers = h == Set(on) ? nil : h   // every agent on = no list
                                         }))
                }
            }
        } header: {
            Text("Subagents")
        } footer: {
            Text(choice.manual
                 ? (choice.helpers == nil ? "The lead may start up to \(choice.cap) helpers through One Roof, on any agent that is on."
                    : "The lead may start up to \(choice.cap) helpers through One Roof, only on the agents switched on above.")
                 : "The agent keeps its own built-in subagents; One Roof shows them.")
        }
    }
}

/// "Edit crew…": every companion with its role and agent, add or remove one, as the Mac's Crew screen.
struct CrewEditor: View {
    @Binding var choice: CrewChoice
    let roles: [CrewRole]
    let lead: String
    let on: [String]

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("Lead")
                    Spacer()
                    Text(CrewAgents.name(lead)).foregroundStyle(.secondary)
                }
            } footer: { Text("The lead is the agent picked on New Session; companions never use its agent.") }
            Section {
                if choice.preset != .custom {
                    Text(choice.line(lead: lead, on: on, roles: roles)).font(.callout).foregroundStyle(.secondary)
                    Button("Change companions one by one") { choice.beginCustom(lead: lead, on: on) }
                        .accessibilityIdentifier("crew-begin-custom")
                } else {
                    if choice.companions.isEmpty { Text("Nobody checks the work").foregroundStyle(.secondary) }
                    ForEach($choice.companions) { $c in
                        VStack(alignment: .leading, spacing: 4) {
                            Picker(roleTitle(c.role), selection: $c.agent) {
                                ForEach(on.filter { $0 != lead }, id: \.self) { Text(CrewAgents.name($0)).tag($0) }
                            }
                            Text(roleWhen(c.role)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { choice.companions.remove(atOffsets: $0) }
                    Menu {
                        ForEach(roles) { r in
                            Button {
                                if let a = choice.nextAgent(role: r, lead: lead, on: on, roles: roles) {
                                    choice.companions.append(CrewPick(role: r.id, agent: a))
                                }
                            } label: { Text(r.title + (r.eachChange ? "" : " (\(r.when))")) }
                            .disabled(choice.nextAgent(role: r, lead: lead, on: on, roles: roles) == nil)
                        }
                    } label: { Label("Add a companion", systemImage: "plus.circle") }
                    .disabled(choice.companions.count >= 6)
                    .accessibilityIdentifier("crew-add")
                }
            } header: { Text("Companions") } footer: {
                if let p = choice.problem(lead: lead, roles: roles, on: on) { Text(p).foregroundStyle(.orange) }
                else { Text("Companions that run \"on the plan\" or \"at the end\" are saved; the Mac runs them when those checks land.") }
            }
            if choice.preset != .solo {
                Section {
                    Stepper("Ask me after \(choice.rounds) round\(choice.rounds == 1 ? "" : "s")", value: $choice.rounds, in: 1...5)
                } footer: { Text("Back-and-forths on one change before it comes to you.") }
            }
            SubagentsSection(choice: $choice, lead: lead, on: on)
            if choice.preset == .custom {
                Section {
                    Button("Back to a preset") { choice.companions = []; choice.pick(.reviewed) }
                }
            }
        }
        .navigationTitle("Crew")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func roleTitle(_ id: String) -> String { roles.first { $0.id == id }?.title ?? id.capitalized }
    private func roleWhen(_ id: String) -> String {
        guard let r = roles.first(where: { $0.id == id }) else { return "" }
        return [r.when.prefix(1).uppercased() + r.when.dropFirst(), r.about].compactMap { $0 }.joined(separator: " · ")
    }
}
