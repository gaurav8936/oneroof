import SwiftUI
import OneRoofCore

/// LAB-3134 + LAB-3139 · Top-level routing/model track in New Session.
enum SessionModelTrack: String, CaseIterable {
    case auto = "Auto (Best Fit)"
    case closed = "Closed-Weight"
    case openWeight = "Open-Weight"
    case terminal = "Terminal"
}

/// LAB-3134 · Two-way handoff from `Evals › Models` into `NewSessionSheet`.
struct NewSessionPreset: Equatable {
    var track: SessionModelTrack
    var agent: AgentKind?
    var openModelName: String?
    var provider: HostedProvider?
    var modelID: String?
    var harness: AgentKind?

    static func closed(_ agent: AgentKind) -> NewSessionPreset {
        NewSessionPreset(track: .closed, agent: agent)
    }

    static func openWeight(name: String, provider: HostedProvider?, modelID: String?, harness: AgentKind) -> NewSessionPreset {
        NewSessionPreset(track: .openWeight, agent: harness, openModelName: name, provider: provider, modelID: modelID, harness: harness)
    }
}

/// LAB-3134 · One logical open-weight model family grouped across its verified providers (and optional lab subscription).
struct OpenWeightFamily: Identifiable, Equatable {
    let id: String
    let displayName: String
    let lab: String
    let note: String
    let hasSubscriptionCLI: AgentKind?
    let routes: [HostedModel]

    var lowestInput: Double? { routes.map(\.inputPerMillion).min() }

    var badgePrice: String {
        if let sub = hasSubscriptionCLI {
            if let low = lowestInput { return "\(sub.displayName) sub · $\(Self.fmt(low))/M" }
            return "\(sub.displayName) subscription"
        }
        guard let best = routes.min(by: { $0.inputPerMillion < $1.inputPerMillion }) else { return "API" }
        return "$\(Self.fmt(best.inputPerMillion)) / $\(Self.fmt(best.outputPerMillion)) per M"
    }

    static func fmt(_ v: Double) -> String {
        v < 0.1 ? String(format: "%.3f", v) : String(format: "%.2f", v)
    }

    /// Grouped open-weight catalog derived directly from `HostedModel.verified`. ONR-79: every model in the verified
    /// list gets a card (known ones in this order, any new one after them); a model with no verified route has none.
    static let all: [OpenWeightFamily] = {
        let checked = "Passed One Roof's coding check on OpenCode and Goose (2026-12-16)."
        let meta: [(name: String, lab: String, note: String, sub: AgentKind?)] = [
            ("GLM-5.3-Flash", "Z.ai", "Fastest & cheapest verified open-weight coding model. " + checked, nil),
            ("DeepSeek V4.1 Flash", "DeepSeek", "Strong reasoning & code generation at a low input price. " + checked, nil),
            ("Qwen3-Coder-Next", "Alibaba · Qwen", "Code-specialized Qwen3 family. Use OpenRouter (Together rejected FP8 HTTP 400).", nil),
            ("gpt-oss-120b", "OpenAI OSS", "Open-weight 120B model verified across Together, Fireworks, and OpenRouter.", nil),
            ("MiniMax M3", "MiniMax", "Long-context open-weight model verified across all three hosted providers.", nil),
            ("Kimi K2.7 Code", "Moonshot AI", "Available via flat Kimi Code subscription ($0 API) or pay-as-you-go on OpenRouter.", .kimi),
            ("MiniMax M3.1 Flash", "MiniMax", "Low-cost MiniMax; the least steady in the check (one Goose retry). " + checked, nil),
            ("Nemotron Lightning 3.5", "NVIDIA", "30B (3B active) model, the cheapest per token. " + checked, nil),
            ("HY4 Flash", "Tencent", "Low-cost Tencent model. " + checked, nil),
            ("Inkling 2 Small", "Thinking Machines", "Listed as general-purpose, yet fixed the bug on both harnesses. " + checked, nil),
            ("GLM-5.3", "Z.ai", "The full GLM 5.3 (the cost/perf lab's default). " + checked, nil),
            ("Muse Spark Open", "Meta", "Capable but the slowest in the check (151 s on OpenCode). " + checked, nil),
            ("Kimi K3", "Moonshot AI", "Moonshot's flagship; the highest output price here. " + checked, nil),
        ]
        let byName = Dictionary(grouping: HostedModel.verified, by: \.displayName)
        let known = Set(meta.map(\.name))
        let extra = byName.keys.filter { !known.contains($0) }.sorted()
            .map { (name: $0, lab: byName[$0]?.first?.provider.displayName ?? "", note: "Verified open-weight coding model.", sub: AgentKind?.none) }
        return (meta + extra).compactMap { item in
            let routes = (byName[item.name] ?? []).sorted { $0.inputPerMillion < $1.inputPerMillion }
            guard !routes.isEmpty else { return nil }
            return OpenWeightFamily(id: item.name, displayName: item.name, lab: item.lab, note: item.note, hasSubscriptionCLI: item.sub, routes: routes)
        }
    }()
}

/// LAB-3134 · `Evals › Models` — side-by-side comparison of closed-weight subscriptions and verified open-weight models
/// across Together AI, Fireworks, and OpenRouter, with cost intelligence, empirical rejections, and 1-click session launch.
struct EvalsModelsView: View {
    /// The cheapest and dearest route (by input price) of each model with more than one, from `HostedModel.verified`.
    static var costSpread: String {
        let lines = OpenWeightFamily.all.compactMap { f -> String? in
            let r = f.routes.sorted { $0.inputPerMillion < $1.inputPerMillion }
            guard let lo = r.first, let hi = r.last, r.count > 1, lo.inputPerMillion > 0, hi.inputPerMillion > lo.inputPerMillion else { return nil }
            let x = hi.inputPerMillion / lo.inputPerMillion
            return "\(f.displayName): \(lo.provider.displayName) $\(OpenWeightFamily.fmt(lo.inputPerMillion)) / $\(OpenWeightFamily.fmt(lo.outputPerMillion)) per M, "
                + "~\(String(format: x < 10 ? "%.1f" : "%.0f", x))× cheaper on input than \(hi.provider.displayName) ($\(OpenWeightFamily.fmt(hi.inputPerMillion)))."
        }
        return lines.isEmpty ? "Each model is offered on one provider." : lines.prefix(3).joined(separator: " ")
    }

    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    @Environment(\.theme) private var t

    enum Filter: String, CaseIterable {
        case all = "All"
        case openWeight = "Open-Weight (API)"
        case closed = "Closed-Weight (Subscriptions)"
        case openrouter = "OpenRouter"
        case together = "Together AI"
        case fireworks = "Fireworks"
    }

    @State private var filter: Filter = .all
    @State private var query = ""
    @State private var selectedHarness: AgentKind = .opencode

    private var closedLabs: [(agent: AgentKind, lab: String, models: String, note: String)] {
        var list: [(AgentKind, String, String, String)] = [
            (.claude, "Anthropic", "Opus · Sonnet · Haiku", "Flat subscription seats (supports multiple accounts, e.g. Claude1 + Claude2) with live 5h/7d quota tracking."),
            (.codex, "OpenAI", "Codex / GPT-5.x", "Flat ChatGPT Plus/Pro subscription seat with sandboxed auto-approve mode and live quota tracking."),
            (.agy, "Google DeepMind", "Gemini 2.5 / 3 Pro · Multi-model", "Replaces legacy Gemini CLI for Google models; full agentic skills, subagents, and workspace tooling."),
        ]
        if model.settings.enableGeminiCLI {
            list.append((.gemini, "Google (Legacy CLI)", "Gemini API key", "Enabled via Settings › Agents › Optional / legacy CLI agents. Requires GEMINI_API_KEY in shell."))
        }
        return list
    }

    private var filteredHostedRows: [HostedModel] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return HostedModel.verified.filter { row in
            switch filter {
            case .all, .openWeight: break
            case .closed: return false
            case .openrouter: guard row.provider == .openrouter else { return false }
            case .together: guard row.provider == .together else { return false }
            case .fireworks: guard row.provider == .fireworks else { return false }
            }
            if q.isEmpty { return true }
            return row.displayName.lowercased().contains(q)
                || row.id.lowercased().contains(q)
                || row.provider.displayName.lowercased().contains(q)
        }
        .sorted { a, b in
            if a.inputPerMillion != b.inputPerMillion { return a.inputPerMillion < b.inputPerMillion }
            return a.displayName < b.displayName
        }
    }

    private var showClosedSection: Bool {
        guard filter == .all || filter == .closed else { return false }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        return closedLabs.contains { $0.agent.displayName.lowercased().contains(q) || $0.lab.lowercased().contains(q) || $0.models.lowercased().contains(q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                kpiStrip
                filterBar
                if showClosedSection { closedSection }
                if filter != .closed { openWeightSection }
                findingsSection
            }
            .padding(24)
            .frame(maxWidth: 1180, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(t.window.color)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Models & Cost Intelligence")
                    .ui(22, .semibold)
                    .foregroundStyle(t.text.color)
                Text("Compare closed-weight subscription labs against open-weight coding models verified on OpenCode & Goose across OpenRouter, Together AI, and Fireworks.")
                    .ui(13)
                    .foregroundStyle(t.text2.color)
            }
            Spacer()
            HStack(spacing: 6) {
                Text("Default OSS harness")
                    .ui(11.5, .medium)
                    .foregroundStyle(t.text3.color)
                ForEach([AgentKind.opencode, .goose], id: \.self) { h in
                    let on = selectedHarness == h
                    Button { selectedHarness = h } label: {
                        HStack(spacing: 5) {
                            AgentBadge(SeatMark(agent: h, number: 1), size: 16)
                            Text(h.displayName).ui(12, on ? .semibold : .medium)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .foregroundStyle(on ? t.text.color : t.text2.color)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? t.surface.color : t.card.color))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var kpiStrip: some View {
        HStack(spacing: 12) {
            kpiCard("CLOSED-WEIGHT LABS", "\(closedLabs.count)", "Flat subscription seats · $0 API", icon: "lock.shield")
            kpiCard("VERIFIED OPEN-WEIGHT", "\(OpenWeightFamily.all.count)", "Tested with OpenCode & Goose", icon: "cpu")
            kpiCard("PROVIDER ROUTES", "\(HostedModel.verified.count)", "OpenRouter · Together · Fireworks", icon: "arrow.triangle.branch")
            let cheapest = HostedModel.verified.min(by: { $0.inputPerMillion < $1.inputPerMillion })
            kpiCard("LOWEST VERIFIED COST", cheapest.map { "$\(OpenWeightFamily.fmt($0.inputPerMillion))/M" } ?? "—",
                    cheapest.map { "\($0.displayName) via \($0.provider.displayName)" } ?? "", icon: "dollarsign.circle")
        }
    }

    private func kpiCard(_ label: String, _ value: String, _ sub: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11)).foregroundStyle(t.text3.color)
                Text(label).ui(10.5, .semibold).foregroundStyle(t.text3.color)
            }
            Text(value).ui(20, .semibold).foregroundStyle(t.text.color)
            Text(sub).ui(11.5).foregroundStyle(t.text2.color).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(t.separator.color, lineWidth: 1))
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ForEach(Filter.allCases, id: \.self) { f in
                let on = filter == f
                Button { filter = f } label: {
                    Text(f.rawValue)
                        .ui(12, on ? .semibold : .medium)
                        .foregroundStyle(on ? t.text.color : t.text2.color)
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? t.surface.color : t.card.color))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(on ? t.accent.color : t.separator.color, lineWidth: on ? 1.5 : 1))
                }
                .buttonStyle(.plain)
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(t.text3.color)
                TextField("Filter models or providers…", text: $query)
                    .textFieldStyle(.plain)
                    .ui(12.5)
                    .frame(width: 210)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(t.surface.color))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(t.separator.color, lineWidth: 1))
        }
    }

    private var closedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CLOSED-WEIGHT LABS · SUBSCRIPTION SEATS")
                    .ui(11, .semibold)
                    .foregroundStyle(t.text3.color)
                Spacer()
                Text("Billed via vendor subscription · $0 API spend in One Roof")
                    .ui(11.5)
                    .foregroundStyle(t.text3.color)
            }
            VStack(spacing: 8) {
                ForEach(closedLabs, id: \.agent) { row in
                    let accounts = model.settings.agentAccounts().filter { $0.agent == row.agent }
                    HStack(spacing: 14) {
                        AgentBadge(SeatMark(agent: row.agent, number: 1), size: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(row.agent.displayName).ui(14, .semibold).foregroundStyle(t.text.color)
                                Text(row.lab).ui(12).foregroundStyle(t.text3.color)
                                pill("Subscription · $0 API", accent: true)
                                if accounts.count > 1 {
                                    pill("\(accounts.count) seats", accent: false)
                                }
                            }
                            Text("\(row.models) — \(row.note)")
                                .ui(12).foregroundStyle(t.text2.color).lineLimit(2)
                        }
                        Spacer(minLength: 12)
                        Button {
                            launchPreset(.closed(row.agent))
                        } label: {
                            Text("Start session →")
                                .ui(12, .semibold)
                                .foregroundStyle(t.accentText.color)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(t.accent.color.opacity(0.10)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.surface.color))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(t.separator.color, lineWidth: 1))
                }
            }
        }
    }

    private var openWeightSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("VERIFIED OPEN-WEIGHT CODING MODELS · PROVIDER MATRIX")
                    .ui(11, .semibold)
                    .foregroundStyle(t.text3.color)
                Spacer()
                Text("Every row passed reply + real tool call + memory check on OpenCode & Goose · sorted by input $/M")
                    .ui(11.5)
                    .foregroundStyle(t.text3.color)
            }

            VStack(spacing: 0) {
                // Header row
                HStack(spacing: 10) {
                    Text("Model").frame(width: 170, alignment: .leading)
                    Text("Provider").frame(width: 110, alignment: .leading)
                    Text("Model ID").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Input / Output").frame(width: 145, alignment: .trailing)
                    Text("Status").frame(width: 115, alignment: .leading)
                    Text("").frame(width: 125)
                }
                .ui(11, .semibold)
                .foregroundStyle(t.text3.color)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(t.card.color)

                Divider()

                // Kimi Subscription row when showing All or Open-Weight
                if filter == .all || filter == .openWeight {
                    kimiSubscriptionRow
                    Divider()
                }

                ForEach(Array(filteredHostedRows.enumerated()), id: \.offset) { idx, row in
                    let hasConn = model.settings.hostedConnections.contains { $0.provider == row.provider }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.displayName).ui(13, .semibold).foregroundStyle(t.text.color)
                            Text("Verified \(row.verified)").ui(10.5).foregroundStyle(t.text3.color)
                        }
                        .frame(width: 170, alignment: .leading)

                        Text(row.provider.displayName)
                            .ui(12.5, .medium)
                            .foregroundStyle(t.text.color)
                            .frame(width: 110, alignment: .leading)

                        Text(row.id)
                            .ui(11.5, mono: true)
                            .foregroundStyle(t.text2.color)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text(row.priceLabel)
                            .ui(12, .medium, mono: true)
                            .foregroundStyle(t.text.color)
                            .frame(width: 145, alignment: .trailing)

                        HStack(spacing: 5) {
                            Circle()
                                .fill(hasConn ? t.statusDone.color : t.text3.color.opacity(0.45))
                                .frame(width: 7, height: 7)
                            Text(hasConn ? "Key saved" : "Needs key")
                                .ui(11.5, .medium)
                                .foregroundStyle(hasConn ? t.statusDone.color : t.text3.color)
                        }
                        .frame(width: 115, alignment: .leading)

                        Button {
                            launchPreset(.openWeight(name: row.displayName, provider: row.provider, modelID: row.id, harness: selectedHarness))
                        } label: {
                            Text("Use in session →")
                                .ui(11.5, .semibold)
                                .foregroundStyle(t.accentText.color)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(t.accent.color.opacity(0.10)))
                        }
                        .buttonStyle(.plain)
                        .frame(width: 125, alignment: .trailing)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(idx.isMultiple(of: 2) ? t.surface.color : t.surface.color.opacity(0.65))
                    if idx < filteredHostedRows.count - 1 { Divider() }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(t.separator.color, lineWidth: 1))
        }
    }

    private var kimiSubscriptionRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Kimi K2.7 Code").ui(13, .semibold).foregroundStyle(t.text.color)
                Text("Native Kimi CLI").ui(10.5).foregroundStyle(t.text3.color)
            }
            .frame(width: 170, alignment: .leading)

            Text("Moonshot Sub")
                .ui(12.5, .medium)
                .foregroundStyle(t.text.color)
                .frame(width: 110, alignment: .leading)

            Text("kimi-code/kimi-for-coding")
                .ui(11.5, mono: true)
                .foregroundStyle(t.text2.color)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("Flat sub · $0 API")
                .ui(12, .semibold)
                .foregroundStyle(t.statusDone.color)
                .frame(width: 145, alignment: .trailing)

            HStack(spacing: 5) {
                Circle().fill(t.statusDone.color).frame(width: 7, height: 7)
                Text("CLI seat").ui(11.5, .medium).foregroundStyle(t.statusDone.color)
            }
            .frame(width: 115, alignment: .leading)

            Button {
                launchPreset(.openWeight(name: "Kimi K2.7 Code", provider: nil, modelID: "kimi-code/kimi-for-coding", harness: .kimi))
            } label: {
                Text("Use in session →")
                    .ui(11.5, .semibold)
                    .foregroundStyle(t.accentText.color)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(t.accent.color.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .frame(width: 125, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(t.surface.color)
    }

    private var findingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("EMPIRICAL FINDINGS & PROVIDER GOTCHAS (LAB-1930 · VERIFIED 2026-10-31)")
                .ui(11, .semibold)
                .foregroundStyle(t.text3.color)

            HStack(alignment: .top, spacing: 12) {
                findingCard(
                    title: "Why OpenCode & Goose sit in front of API providers",
                    body: "Together AI, Fireworks, and OpenRouter serve stateless LLM APIs only. OpenCode (fast coding TUI) and Goose (MCP + 4-button Inbox approvals) supply the local file-edit, shell, and approval loop inside One Roof's per-session ($1) and shared ($10) USD caps.",
                    icon: "wrench.and.screwdriver"
                )
                findingCard(
                    title: "Cost spreads across providers",
                    body: Self.costSpread,   // ONR-79 review R1 #3: from the verified list, never stale numbers
                    icon: "chart.line.downtrend.xyaxis"
                )
                findingCard(
                    title: "Tested & excluded (provider HTTP 400)",
                    body: "Together AI rejected both Qwen/Qwen3-Coder-Next-FP8 and moonshotai/Kimi-K2.7-Code as not served on demand (HTTP 400 on both OpenCode and Goose). Use OpenRouter for Qwen3-Coder-Next, and Kimi Subscription or OpenRouter for Kimi K2.7 Code.",
                    icon: "exclamationmark.triangle"
                )
            }
        }
    }

    private func findingCard(title: String, body: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12)).foregroundStyle(t.accentText.color)
                Text(title).ui(12.5, .semibold).foregroundStyle(t.text.color)
            }
            Text(body).ui(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(t.separator.color, lineWidth: 1))
    }

    private func pill(_ text: String, accent: Bool) -> some View {
        Text(text)
            .ui(10.5, .semibold)
            .foregroundStyle(accent ? t.accentText.color : t.text2.color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(accent ? t.accent.color.opacity(0.12) : t.card.color))
    }

    private func launchPreset(_ preset: NewSessionPreset) {
        model.pendingSessionPreset = preset
        NotificationCenter.default.post(name: .openNewSessionSheet, object: nil)
    }
}

extension Notification.Name {
    static let openNewSessionSheet = Notification.Name("OneRoof.openNewSessionSheet")
    static let openAgentsSettings = Notification.Name("OneRoof.openAgentsSettings")
}
