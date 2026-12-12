import SwiftUI
import OneRoofCore

// 2.2.0 · LAB-2982 · the Tools place (BUILD, between Intake and Factory): the catalog (built in, this project's
// contracts, imported MCP servers, connector actions), an inspector with the contract and "Used by", Try a call, the
// tool tests, MCP import and conversation designs. Colours from the theme tokens only.

public struct ToolsPlaceView: View {
    @ObservedObject var model: ToolsPlaceModel
    let theme: ThemeName
    let trailing: AnyView?

    public init(model: ToolsPlaceModel, theme: ThemeName = .daylight, trailing: AnyView? = nil) {
        self.model = model; self.theme = theme; self.trailing = trailing
    }

    public var body: some View {
        let t = theme.tokens
        VStack(alignment: .leading, spacing: 0) {
            header(t)
            Rectangle().fill(t.separator.color).frame(height: 1)
            Group {
                switch model.tab {
                case .catalog: ToolsCatalogTab(model: model)
                case .tests: ToolsTestsTab(model: model)
                case .mcp: ToolsMCPTab(model: model)
                case .conversations: ToolsConversationsTab(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    private func header(_ t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Tools").wbFont(22, .semibold).foregroundStyle(t.text.color)
                Text("What can the system's recipes and agents call, and does each tool keep its contract?").wbFont(13).foregroundStyle(t.text2.color)
                Spacer(minLength: 8)
                if let trailing { trailing }
            }
            HStack(spacing: 6) {
                ForEach(ToolsPlaceModel.Tab.allCases) { tab in
                    Button { model.tab = tab } label: {
                        Text(tab.rawValue).wbFont(12.5, model.tab == tab ? .semibold : .regular).foregroundStyle(t.text.color)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background((model.tab == tab ? t.selection : t.window).color, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
                    .accessibilityIdentifier("tools.tab.\(tab.rawValue)")
                }
                Spacer()
                Text(counts).wbFont(12, mono: true).foregroundStyle(t.text2.color)
                SmallButton(title: "Reload") { model.reload() }
            }
        }
        .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 12)
    }

    private var counts: String {
        let g = Dictionary(grouping: model.catalog.tools, by: { $0.origin.group }).mapValues(\.count)
        return ["This project", "Built in", "MCP servers", "Connectors"].map { "\($0.lowercased()) \(g[$0] ?? 0)" }.joined(separator: " · ")
    }
}

// MARK: - Catalog

struct ToolsCatalogTab: View {
    @ObservedObject var model: ToolsPlaceModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Search tools", text: $model.search).textFieldStyle(.roundedBorder).font(.system(size: 12.5))
                    .accessibilityIdentifier("tools.search")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.filtered, id: \.0) { group, tools in
                            Text(group.uppercased()).wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 10).padding(.bottom, 2)
                            ForEach(tools) { tool in row(tool) }
                        }
                    }
                }
            }
            .padding(14)
            .resizableColumn(.toolsList, edge: .trailing)   // LAB-3098
            Rectangle().fill(t.separator.color).frame(width: 1)
            ScrollView {
                if let tool = model.tool { ToolInspector(model: model, tool: tool).padding(20) }
                else { Text("Pick a tool.").wbFont(13).foregroundStyle(t.text2.color).padding(20) }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func row(_ tool: ToolContract) -> some View {
        let on = model.selected == tool.id
        return Button { model.select(tool.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.name).wbFont(12.5, on ? .semibold : .regular).foregroundStyle(t.text.color).lineLimit(1)
                    Text(tool.id).wbFont(11, mono: true).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if let n = model.uses[tool.id]?.count, n > 0 { Text("used \(n)").wbFont(10.5).foregroundStyle(t.text2.color) }
                TrialsPill(text: tool.kind.title, kind: tool.sideEffects == .write ? .amber : .neutral)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((on ? t.selection : t.window).color, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tool.name), \(tool.kind.title), \(tool.sideEffects.rawValue)")
        .accessibilityIdentifier("tools.row.\(tool.id)")
    }
}

struct ToolInspector: View {
    @ObservedObject var model: ToolsPlaceModel
    let tool: ToolContract
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(tool.name).wbFont(20, .semibold).foregroundStyle(t.text.color)
                    Text("v\(tool.version)").wbFont(12, mono: true).foregroundStyle(t.text2.color)
                    Spacer()
                    TrialsPill(text: tool.tier.rawValue, kind: .neutral)
                }
                Text(tool.id).wbFont(12, mono: true).foregroundStyle(t.text2.color).textSelection(.enabled)
                Text(tool.summary).wbFont(13).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            }
            InspectorBox(title: "Contract") {
                BuildInspectorRow(key: "Kind", value: "\(tool.kind.title): \(tool.kind.meaning)")
                BuildInspectorRow(key: "Runs", value: runs, mono: true)
                BuildInspectorRow(key: "Side effects", value: tool.sideEffects == .none ? "none" : tool.sideEffects.rawValue)
                BuildInspectorRow(key: "Data classes", value: tool.dataClasses.joined(separator: " · "))
                BuildInspectorRow(key: "Who may call", value: tool.callers.joined(separator: ", ") + " · approval \(tool.approval)")
                BuildInspectorRow(key: "Cost · latency", value: "\(tool.costClass)\(tool.usdPerCall.map { String(format: " ($%.4f a call)", $0) } ?? "") · \(tool.latencyClass)\(tool.p50ms.map { " (p50 \(Int($0)) ms)" } ?? "")")
                BuildInspectorRow(key: "Source", value: tool.origin.label, mono: true)
                if !tool.aliases.isEmpty { BuildInspectorRow(key: "Also answers to", value: tool.aliases.joined(separator: ", "), mono: true) }
                schemaRow("In", tool.input)
                schemaRow("Out", tool.output)
            }
            InspectorBox(title: "Used by") {
                let u = model.uses[tool.id] ?? []
                if u.isEmpty { Text("No recipe block or agent in this project calls it yet.").wbFont(12.5).foregroundStyle(t.text2.color) }
                ForEach(u, id: \.self) { x in
                    Text(x.line).wbFont(12.5).foregroundStyle((x.byId ? t.text : t.mockInk).color)
                }
            }
            if let r = model.report(tool.id) {
                InspectorBox(title: "Tests") {
                    Text(r.line).wbFont(12.5, .semibold).foregroundStyle((r.pass ? t.diffAddText : t.diffDelText).color)
                    ForEach(r.results) { x in Text("\(x.pass ? "✓" : "✕") \(x.fixture) · \(x.source.rawValue)").wbFont(12).foregroundStyle(t.text2.color) }
                }
            }
            TryACallBox(model: model, tool: tool)
        }
        .frame(maxWidth: 820, alignment: .leading)
    }

    private var runs: String {
        switch tool.kind {
        case .code: return tool.command.isEmpty ? (tool.run["builtin"]?.string.map { "built in: \($0)" } ?? "—") : tool.command.joined(separator: " ")
        case .http: return "\(tool.run["method"]?.string ?? "GET") \(tool.run["url"]?.string ?? "")"
        case .mcp: return "\(tool.mcpServer ?? "?") › \(tool.mcpTool ?? "?")"
        case .connectorAction: return "\(tool.connection ?? "?") › \(tool.action ?? "?")  (Settings › Connectors)"
        case .human: return "asks the person: \(tool.ui ?? "?")"
        case .model: return "model role \(tool.run["model_role"]?.string ?? "?")"
        }
    }

    private func schemaRow(_ k: String, _ s: JSONValue) -> some View {
        let props = s["properties"]?.object ?? [:]
        let req = Set(s["required"]?.array.compactMap(\.string) ?? [])
        let line = props.keys.sorted().map { "\($0)\(req.contains($0) ? "" : "?"): \(props[$0]?["type"]?.string ?? props[$0]?["enum"].map { _ in "one of" } ?? "any")" }.joined(separator: ", ")
        return BuildInspectorRow(key: k, value: line.isEmpty ? (s["type"]?.string ?? "any") : line, mono: true)
    }
}

// MARK: - Try a call

struct TryACallBox: View {
    @ObservedObject var model: ToolsPlaceModel
    let tool: ToolContract
    @Environment(\.wbTheme) private var t
    @State private var text = ""
    @State private var values: [String: String] = [:]

    var body: some View {
        let safety = ToolSafety.of(tool)
        InspectorBox(title: "Try a call") {
            Text(safety.line).wbFont(12.5).foregroundStyle((safety.runsOnClick ? t.text2 : t.mockInk).color)
            Text("INPUT").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            TextEditor(text: $model.inputText)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 70, maxHeight: 160)
                .scrollContentBackground(.hidden)
                .background(t.surface.color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color, lineWidth: 1))
                .accessibilityLabel("Input JSON")
                .accessibilityIdentifier("tools.try.input")
            if let e = model.inputError { Text(e).wbFont(12).foregroundStyle(t.needsText.color) }
            if tool.kind == .human { HumanWidget(model: model, tool: tool) }
            else {
                HStack(spacing: 8) {
                    Picker("", selection: $model.mode) {
                        Text("For real").tag(ToolRunner.Mode.real)
                        Text("On the emulator (recordings)").tag(ToolRunner.Mode.emulator)
                    }
                    .pickerStyle(.segmented).frame(width: 300).labelsHidden()
                    SmallButton(title: model.running ? "Running…" : "Run", primary: true) { model.run() }
                        .disabled(model.running)
                        .accessibilityIdentifier("tools.try.run")
                }
            }
            if let why = model.pendingConfirm {
                VStack(alignment: .leading, spacing: 8) {
                    Text("This call needs your confirm: \(why).").wbFont(12.5, .semibold).foregroundStyle(t.mockInk.color)
                    HStack(spacing: 8) {
                        SmallButton(title: "Confirm and run", primary: true) { model.run(confirmed: true) }
                        SmallButton(title: "Cancel") { model.pendingConfirm = nil }
                    }
                }
                .padding(10).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 9))
            }
            if let r = model.result { ToolResultView(result: r) }
        }
    }
}

struct HumanWidget: View {
    @ObservedObject var model: ToolsPlaceModel
    let tool: ToolContract
    @Environment(\.wbTheme) private var t
    @State private var text = ""
    @State private var values: [String: String] = [:]

    var body: some View {
        let input = (model.inputText.data(using: .utf8).flatMap { try? JSONValue(data: $0) }) ?? .object([:])
        VStack(alignment: .leading, spacing: 8) {
            Text("CHAT PANE · what the person sees").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            VStack(alignment: .leading, spacing: 8) {
                switch tool.ui ?? "" {
                case "ask":
                    bubble(input["question"]?.string ?? "(no question)")
                    HStack {
                        TextField(input["placeholder"]?.string ?? "Your answer", text: $text).textFieldStyle(.roundedBorder)
                        SmallButton(title: "Send", primary: true) { model.answer(HumanTools.answer(ui: "ask", text: text)) }
                    }
                case "confirm":
                    bubble(input["action"]?.string ?? "(no action)")
                    if let d = input["details"]?.string { Text(d).wbFont(12).foregroundStyle(t.text2.color) }
                    HStack(spacing: 8) {
                        SmallButton(title: "Yes, do it", primary: true) { model.answer(HumanTools.answer(ui: "confirm", confirmed: true)) }
                        SmallButton(title: "No") { model.answer(HumanTools.answer(ui: "confirm", confirmed: false)) }
                    }
                case "choose":
                    bubble(input["question"]?.string ?? "(no question)")
                    WrapRow(input["options"]?.array.compactMap(\.string) ?? []) { o in
                        SmallButton(title: o) { model.answer(HumanTools.answer(ui: "choose", choice: o)) }
                    }
                case "form":
                    bubble(input["title"]?.string ?? "(no title)")
                    ForEach(input["fields"]?.array ?? [], id: \.text) { f in
                        let name = f["name"]?.string ?? ""
                        HStack {
                            Text(f["label"]?.string ?? name).wbFont(12.5).foregroundStyle(t.text.color).frame(width: 140, alignment: .leading)
                            TextField(f["type"]?.string ?? "text", text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })).textFieldStyle(.roundedBorder)
                        }
                    }
                    SmallButton(title: "Submit", primary: true) { model.answer(HumanTools.answer(ui: "form", values: values)) }
                default:
                    bubble(input["title"]?.string ?? "(no title)")
                    Text(input["body"]?.string ?? "").wbFont(12.5).foregroundStyle(t.text.color)
                    SmallButton(title: "Looks right", primary: true) { model.answer(HumanTools.answer(ui: "preview", confirmed: true)) }
                }
            }
            .padding(12)
            .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        }
    }

    private func bubble(_ s: String) -> some View {
        Text(s).wbFont(13).foregroundStyle(t.text.color)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(t.control.color, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ToolResultView: View {
    let result: ToolCallResult
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TrialsPill(text: result.ok ? "answered" : "no answer", kind: result.ok ? (result.outputViolations.isEmpty ? .pass : .amber) : .fail)
                TrialsPill(text: result.source.rawValue, kind: result.source == .recording ? .amber : .neutral)
                Text(String(format: "%.0f ms", result.ms)).wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
                Spacer()
            }
            if let e = result.error { Text(e).wbFont(12.5).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true) }
            if !result.outputViolations.isEmpty {
                Text("The answer breaks the contract: " + result.outputViolations.map(\.description).joined(separator: "; ")).wbFont(12).foregroundStyle(t.needsText.color)
            } else if result.ok {
                Text("The answer keeps the contract.").wbFont(12).foregroundStyle(t.diffAddText.color)
            }
            if let o = result.output {
                ScrollView { Text(o.pretty).wbFont(11.5, mono: true).foregroundStyle(t.text.color).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 220)
                    .padding(8).background(t.surface.color, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityIdentifier("tools.try.output")
            }
            if let f = result.recordedTo { Text("Recorded for the emulator: \((f as NSString).abbreviatingWithTildeInPath)").wbFont(11.5).foregroundStyle(t.text2.color) }
        }
    }
}

// MARK: - Tests

struct ToolsTestsTab: View {
    @ObservedObject var model: ToolsPlaceModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("Every project tool: its contract, its fixtures (tools/fixtures/<id>.jsonl) run for real when safe, else answered from its recordings. A fixture with neither fails.")
                        .wbFont(12.5).foregroundStyle(t.text2.color)
                    Spacer()
                    SmallButton(title: model.testsRunning ? "Running…" : "Run all", primary: true) { model.runTests() }
                    SmallButton(title: "Run and record") { model.runTests(record: true) }
                }
                if model.reports.isEmpty && !model.testsRunning {
                    Text("Not run yet.").wbFont(12.5).foregroundStyle(t.text2.color)
                }
                ForEach(model.reports, id: \.tool) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(r.tool).wbFont(13.5, .semibold, mono: true).foregroundStyle(t.text.color)
                            Spacer()
                            TrialsPill(text: r.line, kind: r.pass ? .pass : .fail)
                        }
                        ForEach(r.contractProblems, id: \.self) { Text("contract: \($0)").wbFont(12).foregroundStyle(t.needsText.color) }
                        ForEach(r.results) { x in
                            Text("\(x.pass ? "✓" : "✕") \(x.fixture) · \(x.source.rawValue) · \(Int(x.ms)) ms" + (x.problems.isEmpty ? "" : " · " + x.problems.joined(separator: "; ")))
                                .wbFont(12).foregroundStyle((x.pass ? t.text2 : t.needsText).color)
                        }
                    }
                    .padding(12).background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
                }
            }
            .padding(20).frame(maxWidth: 900, alignment: .leading)
        }
    }
}

// MARK: - MCP servers

struct ToolsMCPTab: View {
    @ObservedObject var model: ToolsPlaceModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("The MCP servers this Mac's agents know (Claude Code, Codex, the project's .mcp.json) and Settings › Connectors' MCP connections. Import is read-only: initialize and tools/list, then the server stops. Every imported tool is tried only with a confirm.")
                    .wbFont(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                if model.servers.isEmpty { Text("No MCP server is configured on this Mac.").wbFont(12.5).foregroundStyle(t.text2.color) }
                ForEach(model.servers) { s in
                    let imp = model.importedTools(s.id)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(s.id).wbFont(13.5, .semibold, mono: true).foregroundStyle(t.text.color)
                            TrialsPill(text: s.transport, kind: .neutral)
                            Text(s.source).wbFont(11.5).foregroundStyle(t.text2.color)
                            Spacer()
                            if let imp { TrialsPill(text: "\(imp.tools.count) tools", kind: .pass) }
                            SmallButton(title: model.importing == s.id ? "Importing…" : (imp == nil ? "Import tools" : "Import again")) { model.importTools(s) }
                                .accessibilityIdentifier("tools.mcp.import.\(s.id)")
                        }
                        Text(s.url ?? s.command.joined(separator: " ")).wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.middle)
                        if let n = model.importNote[s.id] { Text(n).wbFont(12).foregroundStyle(t.text2.color) }
                        if let imp { Text(imp.tools.map(\.name).joined(separator: " · ")).wbFont(12).foregroundStyle(t.text.color) }
                    }
                    .padding(12).background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
                }
            }
            .padding(20).frame(maxWidth: 900, alignment: .leading)
        }
    }
}

// MARK: - Conversations

struct ToolsConversationsTab: View {
    @ObservedObject var model: ToolsPlaceModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("A conversation design (conversations/<id>.yaml) is a task done by talking: human tools ask, confirm and choose; a tool acts. Replay runs it on the emulator with recorded user turns: the act answers from its recording, nothing is written.")
                    .wbFont(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                if model.conversations.isEmpty { Text("This project has no conversation designs.").wbFont(12.5).foregroundStyle(t.text2.color) }
                ForEach(model.conversations, id: \.id) { c in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(c.name).wbFont(14, .semibold).foregroundStyle(t.text.color)
                            Text("\(c.steps.count) steps").wbFont(11.5).foregroundStyle(t.text2.color)
                            Spacer()
                            SmallButton(title: "Replay", primary: true) { model.replay(c) }
                            SmallButton(title: "Replay: the person says no") { model.replay(c, set: "declines") }
                        }
                        ForEach([c.id, c.id + "#declines"], id: \.self) { k in
                            if let run = model.replays[k] { transcript(run, title: k.hasSuffix("#declines") ? "The person says no" : "The person says yes") }
                        }
                    }
                    .padding(12).background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
                }
            }
            .padding(20).frame(maxWidth: 900, alignment: .leading)
        }
    }

    private func transcript(_ run: ConversationRun, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased()).wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                TrialsPill(text: run.error == nil ? (run.stoppedAt == nil ? "finished" : "stopped at \(run.stoppedAt!)") : "failed", kind: run.error == nil ? .pass : .fail)
            }
            ForEach(run.turns) { turn in
                let person = turn.who.hasPrefix("person")
                HStack {
                    if person { Spacer(minLength: 60) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(turn.step) · \(turn.tool) · \(turn.who)").wbFont(10.5, mono: true).foregroundStyle(t.text2.color)
                        if !person, let q = turn.input["question"]?.string ?? turn.input["action"]?.string { Text(q).wbFont(12.5).foregroundStyle(t.text.color) }
                        Text(turn.output.map { $0.text } ?? turn.note).wbFont(12, mono: true).foregroundStyle(t.text.color).lineLimit(3)
                        if !turn.note.isEmpty && turn.output != nil { Text(turn.note).wbFont(12).foregroundStyle(t.text2.color) }
                    }
                    .padding(10)
                    .background((person ? t.selection : t.control).color, in: RoundedRectangle(cornerRadius: 12))
                    if !person { Spacer(minLength: 60) }
                }
            }
            if let e = run.error { Text(e).wbFont(12).foregroundStyle(t.needsText.color) }
        }
    }
}
