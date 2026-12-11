import AppKit
import SwiftUI
import OneRoofCore

// LAB-2997 · Trace › Traces (the list, the span waterfall, a span's attributes and its redacted payloads), Trace › Cost
// (daily cost, errors, slow tools, quota burn, loops) and Trace › Settings (retention, redaction, alerts, export).
// Colours only from the theme; SF Pro and SF Mono.

enum TraceFormat {
    static func duration(_ d: TimeInterval) -> String {
        if d < 1 { return "\(Int((d * 1000).rounded())) ms" }
        if d < 60 { return String(format: "%.1f s", d) }
        if d < 3600 { return "\(Int(d) / 60) m \(Int(d) % 60) s" }
        return "\(Int(d) / 3600) h \(Int(d) % 3600 / 60) m"
    }
    static func usd(_ x: Double?) -> String {
        guard let x else { return "no price" }
        return x < 0.01 && x > 0 ? String(format: "$%.4f", x) : String(format: "$%.2f", x)
    }
    static func tokens(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? String(format: "%.1fk", Double(n) / 1e3) : "\(n)"
    }
    static func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
    static func symbol(_ s: SpanSource) -> String {
        switch s { case .app: return "macwindow"; case .roofd: return "terminal"; case .agent: return "person.crop.square"; case .studio: return "rectangle.3.group" }
    }
}

// MARK: Traces

struct TraceSpansPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var tel = AppTelemetry.shared
    @State private var filter: TraceFilter = SelfTestTrace.filter ?? .all
    @State private var query = ""
    @State private var selected: String?
    @State private var span: String?

    var body: some View {
        let traces = TraceAnalytics.traces(tel.all)
        let shown = TraceAnalytics.filter(traces, filter, query: query)
        HStack(spacing: 0) {
            list(shown, total: traces.count).frame(width: 340)
            Rectangle().fill(t.separator.color).frame(width: 1)
            Group {
                if let cur = shown.first(where: { $0.traceId == selected }) ?? shown.first { detail(cur) }
                else { empty }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(t.window.color)
        .onAppear { tel.watch(true); pickForSelfTest(shown) }
        .onDisappear { tel.watch(false) }
        .onChange(of: tel.refreshed) { _, _ in pickForSelfTest(TraceAnalytics.filter(TraceAnalytics.traces(tel.all), filter, query: query)) }
    }

    /// ONEROOF_SELFTEST_TRACEPICK: select the first trace of a kind and the span to show (self-test captures).
    private func pickForSelfTest(_ shown: [TraceSummary]) {
        guard let want = SelfTestTrace.pick, selected == nil else { return }
        let all = shown.flatMap { s in tel.all.filter { $0.traceId == s.traceId } }
        let hit: TraceSpan?
        switch want {
        case "redacted": hit = all.first { ($0[SpanKeys.redactions]?.int ?? 0) > 0 && $0[SpanKeys.toolName] != nil } ?? all.first { ($0[SpanKeys.redactions]?.int ?? 0) > 0 }
        case "tool": hit = all.first { $0[SpanKeys.toolName] != nil && $0.source != .agent } ?? all.first { $0[SpanKeys.toolName] != nil }
        case "agent": hit = all.first { $0.source == .agent && $0[SpanKeys.toolName] != nil && $0.isError } ?? all.first { $0.source == .agent && $0[SpanKeys.toolName] != nil }
        default: hit = all.first { $0.source == .app }
        }
        if let hit { selected = hit.traceId; span = hit.spanId }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tel.loading ? "Reading traces…" : "No traces yet").ui(TypeScale.title, .semibold).foregroundStyle(t.text.color)
            Text("One Roof records its own work (launches, places, sessions, loops, tool calls) and reads your agents' transcripts into traces. They stay on this Mac.")
                .ui(TypeScale.body).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
    }

    private func list(_ shown: [TraceSummary], total: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Traces").ui(TypeScale.title, .semibold).foregroundStyle(t.text.color)
                Spacer()
                if tel.loading { ProgressView().controlSize(.small) }
                Button { tel.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(t.text2.color).help("Read again").accessibilityLabel("Refresh traces")
            }
            Text("\(shown.count) of \(total) · last \(tel.days) day\(tel.days == 1 ? "" : "s")" + (tel.refreshed.map { " · read \(TraceFormat.when($0))" } ?? ""))
                .ui(TypeScale.caption).foregroundStyle(t.text3.color)
            Picker("Show", selection: $filter) { ForEach(TraceFilter.allCases, id: \.self) { Text($0.title).tag($0) } }
                .pickerStyle(.menu).labelsHidden().frame(maxWidth: 200, alignment: .leading)
            TextField("Find a trace (name or account)", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(shown.prefix(400)) { s in row(s, on: s.traceId == (selected ?? shown.first?.traceId)) }
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 14)
        .background(t.sidebar.color)
    }

    private func row(_ s: TraceSummary, on: Bool) -> some View {
        Button { selected = s.traceId; span = nil } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: TraceFormat.symbol(s.source)).font(.system(size: 12)).foregroundStyle(t.text2.color).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.root.name).ui(12.5, .medium).foregroundStyle(t.text.color).lineLimit(1)
                    Text([TraceFormat.when(s.start), TraceFormat.duration(s.duration), s.toolCalls > 0 ? "\(s.toolCalls) tools" : "",
                          s.costUSD.map(TraceFormat.usd) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .ui(11, mono: true).foregroundStyle(t.text3.color).lineLimit(1)
                }
                Spacer(minLength: 4)
                if s.errors > 0 {
                    Text("\(s.errors) err").ui(10.5, .semibold).foregroundStyle(t.needsText.color)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .overlay(Capsule().strokeBorder(t.needsText.color.opacity(0.6)))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(on ? t.selection.color : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(s.root.name), \(TraceFormat.duration(s.duration))\(s.errors > 0 ? ", \(s.errors) errors" : "")")
    }

    // MARK: Waterfall + detail

    private func detail(_ s: TraceSummary) -> some View {
        let spans = tel.all.filter { $0.traceId == s.traceId }
        let rows = TraceAnalytics.waterfall(spans)
        let cur = spans.first { $0.spanId == span } ?? s.root
        return VSplitView {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.root.name).ui(TypeScale.section, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                    Text("\(s.source.title) · \(spans.count) span\(spans.count == 1 ? "" : "s") · \(TraceFormat.duration(s.duration))"
                         + (s.costUSD.map { " · \(TraceFormat.usd($0)) (estimate)" } ?? "") + " · trace \(s.traceId.prefix(12))…")
                        .ui(12).foregroundStyle(t.text2.color).textSelection(.enabled)
                }
                GeometryReader { g in
                    let barW = max(60, g.size.width - 320)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(rows.prefix(1500)) { r in waterRow(r, barW: barW, on: r.span.spanId == cur.spanId) }
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 14)
            .frame(minHeight: 180)
            SpanDetail(span: cur).frame(minHeight: 160)
        }
    }

    private func barColour(_ sp: TraceSpan) -> Color {
        if sp.isError { return t.needsText.color }
        if sp[SpanKeys.toolName] != nil { return t.statusColor(.done).color }
        return sp.source == .agent ? t.accent.color : t.text3.color
    }

    private func waterRow(_ r: WaterfallRow, barW: CGFloat, on: Bool) -> some View {
        Button { span = r.span.spanId } label: {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text(String(repeating: "  ", count: min(r.depth, 6)) + (r.depth > 0 ? "└ " : "")).ui(11, mono: true).foregroundStyle(t.text3.color)
                    Text(r.span.name).ui(12, r.depth == 0 ? .semibold : .regular).foregroundStyle(r.span.isError ? t.needsText.color : t.text.color).lineLimit(1)
                }
                .frame(width: 220, alignment: .leading)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(t.separator.color.opacity(0.35)).frame(width: barW, height: 12)
                    RoundedRectangle(cornerRadius: 3).fill(barColour(r.span))
                        .frame(width: max(3, barW * CGFloat(r.width)), height: 12)
                        .offset(x: barW * CGFloat(min(r.offset, 0.995)))
                }
                .frame(width: barW, alignment: .leading)
                Text(TraceFormat.duration(r.span.duration)).ui(11, mono: true).foregroundStyle(t.text2.color).lineLimit(1).frame(width: 76, alignment: .trailing)
            }
            .padding(.vertical, 2).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? t.selection.color : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(r.span.name), \(TraceFormat.duration(r.span.duration))\(r.span.isError ? ", error" : "")")
    }
}

/// A span's attributes and its payloads (already redacted when stored; redactions are marked and counted).
struct SpanDetail: View {
    @Environment(\.theme) private var t
    let span: TraceSpan

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(span.name).ui(TypeScale.section, .semibold).foregroundStyle(t.text.color).lineLimit(2)
                    Spacer()
                    Text(span.isError ? "ERROR" : "OK").ui(10.5, .bold).foregroundStyle(span.isError ? t.needsText.color : t.text2.color)
                }
                if let m = span.status.message, !m.isEmpty { Text(m).ui(12.5).foregroundStyle(span.isError ? t.needsText.color : t.text2.color).textSelection(.enabled) }
                Text("\(span.source.title) · \(TraceFormat.when(span.start)) · \(TraceFormat.duration(span.duration)) · span \(span.spanId)")
                    .ui(11.5, mono: true).foregroundStyle(t.text3.color).textSelection(.enabled)
                if let n = span[SpanKeys.redactions]?.int, n > 0 {
                    Text("\(n) item\(n == 1 ? "" : "s") redacted before this was stored (keys, tokens, emails, your rules)")
                        .ui(12, .medium).foregroundStyle(t.accentText.color)
                }
                payload("Input", span[SpanKeys.input]?.string)
                payload("Output", span[SpanKeys.output]?.string)
                MicroLabel("Attributes")
                ForEach(span.attributes.keys.filter { $0 != SpanKeys.input && $0 != SpanKeys.output }.sorted(), id: \.self) { k in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(k).ui(11.5, mono: true).foregroundStyle(t.text2.color).frame(width: 250, alignment: .leading)
                        Text(span.attributes[k]!.description).ui(11.5, mono: true).foregroundStyle(t.text.color).textSelection(.enabled).lineLimit(3)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.surface.color)
    }

    @ViewBuilder private func payload(_ title: String, _ text: String?) -> some View {
        if let text, !text.isEmpty {
            MicroLabel(title)
            Text(text).ui(11.5, mono: true).foregroundStyle(t.text.color).textSelection(.enabled)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(t.window.color))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(t.separator.color))
        }
    }
}

// MARK: Cost

struct TraceCostPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var tel = AppTelemetry.shared

    var body: some View {
        let all = tel.all
        let week = Date().addingTimeInterval(-7 * 86_400), today = Calendar.current.startOfDay(for: Date())
        let cost = TraceAnalytics.dailyCost(all)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    tile("Today", TraceFormat.usd(TraceAnalytics.cost(all, since: today)), "estimated from list prices")
                    tile("Last 7 days", TraceFormat.usd(TraceAnalytics.cost(all, since: week)), "\(Set(cost.map(\.account)).count) accounts")
                    tile("Errors · 24 h", "\(all.filter { $0.isError && $0.end > Date().addingTimeInterval(-86_400) }.count)", "agents, tools, app")
                    tile("Tool calls · 24 h", "\(all.filter { $0[SpanKeys.toolName] != nil && $0.end > Date().addingTimeInterval(-86_400) }.count)", "one span each")
                }
                TraceTables(spans: all, since: week, costRows: Array(cost.prefix(40)))
                Text("Costs are estimates from list prices per million tokens (Anthropic, checked \(ModelPrices.checked)); subscription seats are not billed per token. A model without a price shows \"no price\": add yours in telemetry/prices.json.")
                    .ui(11.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .background(t.window.color)
        .onAppear { tel.watch(true) }
        .onDisappear { tel.watch(false) }
    }

    private func tile(_ label: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            MicroLabel(label)
            Text(value).ui(22, .semibold, mono: true).foregroundStyle(t.text.color)
            Text(note).ui(11.5).foregroundStyle(t.text3.color)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(t.separator.color))
    }
}

/// Cost per account and model, errors per agent and tool, the slowest tools, quota burn, loops (Trace › Cost and,
/// shorter, the Machine page).
struct TraceTables: View {
    @Environment(\.theme) private var t
    @ObservedObject var tel = AppTelemetry.shared
    let spans: [TraceSpan]
    let since: Date
    var costRows: [TraceAnalytics.CostRow]
    var compact = false

    var body: some View {
        let errors = TraceAnalytics.errors(spans, since: since)
        let slow = TraceAnalytics.slowTools(spans, since: since)
        let loops = TraceAnalytics.loops(spans, since: since)
        let n = compact ? 3 : 40
        if compact {
            // The Machine page: two columns, three rows each, so the page's own cards keep their room.
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) { costSection(n); quotaSection }.frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 12) { errorSection(errors, n); slowSection(slow, n) }.frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                costSection(n)
                errorSection(errors, 20)
                slowSection(slow, 8)
                quotaSection
                section("Loop runs") {
                    if loops.isEmpty { none("No loop runs recorded yet.") }
                    ForEach(loops, id: \.name) { l in line([l.name], ["\(l.runs) runs", "\(l.failed) failed"], warn: l.failed > 0) }
                }
            }
        }
    }

    private func costSection(_ n: Int) -> some View {
        section("Cost per day, account and model") {
            if costRows.isEmpty { none("No agent turns read yet.") }
            ForEach(costRows.prefix(n)) { r in
                line([r.day, r.account, r.model], [r.priced ? TraceFormat.usd(r.costUSD) : "no price", "\(TraceFormat.tokens(r.inputTokens)) in", "\(TraceFormat.tokens(r.outputTokens)) out"])
            }
        }
    }
    private func errorSection(_ errors: [TraceAnalytics.ErrorRow], _ n: Int) -> some View {
        section("Errors per agent and tool") {
            if errors.isEmpty { none("No errors.") }
            ForEach(errors.prefix(n)) { e in
                line([e.who, e.tool] + (compact ? [] : [e.lastMessage]), ["\(e.count)", TraceFormat.when(e.last)], warn: true)
            }
        }
    }
    private func slowSection(_ slow: [TraceAnalytics.ToolRow], _ n: Int) -> some View {
        section("Slowest tools (p95)") {
            if slow.isEmpty { none("Not enough tool calls yet.") }
            ForEach(slow.prefix(n)) { r in
                line([r.who, r.tool], ["p50 \(TraceFormat.duration(r.p50))", "p95 \(TraceFormat.duration(r.p95))"] + (compact ? [] : ["\(r.calls) calls"]))
            }
        }
    }
    private var quotaSection: some View {
        section("Quota burn (per hour, last hour)") {
            if tel.seatPoints.isEmpty { none("No seat readings yet (one a minute while One Roof runs).") }
            ForEach(tel.seatPoints.keys.sorted(), id: \.self) { seat in
                let pts = tel.seatPoints[seat] ?? []
                line([seat], ["\(Int((pts.last?.value ?? 0).rounded()))% used", TraceAnalytics.burnPerHour(pts).map { String(format: "%+.1f%% / h", $0) } ?? "steady"])
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) { MicroLabel(title); c() }
    }
    private func none(_ s: String) -> some View { Text(s).ui(12).foregroundStyle(t.text3.color) }
    private func line(_ left: [String], _ right: [String], warn: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(left.filter { !$0.isEmpty }.joined(separator: " · ")).ui(12).foregroundStyle(t.text.color).lineLimit(1)
            Spacer(minLength: 8)
            ForEach(Array(right.enumerated()), id: \.offset) { i, r in
                Text(r).ui(11.5, mono: true).foregroundStyle(warn && i == 0 ? t.needsText.color : t.text2.color).lineLimit(1).fixedSize()
            }
        }
        .padding(.vertical, 3)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color.opacity(0.5)).frame(height: 0.5) }
    }
}

// MARK: Machine page card (Resources)

/// LAB-2997 · on the Machine (Resources) page: agent cost today, errors, slow tools and quota burn, with a way to Trace.
struct TraceMachineCard: View {
    @Environment(\.theme) private var t
    @ObservedObject var tel = AppTelemetry.shared
    let open: () -> Void

    var body: some View {
        let all = tel.all, day = Date().addingTimeInterval(-86_400)
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("Agents and tools · last 24 h").ui(TypeScale.section, .semibold).foregroundStyle(t.text.color)
                    Text("cost " + TraceFormat.usd(TraceAnalytics.cost(all, since: Calendar.current.startOfDay(for: Date()))) + " today (estimate)")
                        .ui(12.5, .medium, mono: true).foregroundStyle(t.text.color)
                    let n = all.filter { $0.isError && $0.end > day }.count
                    Text("\(n) error\(n == 1 ? "" : "s")").ui(12.5, .medium, mono: true).foregroundStyle(n > 0 ? t.needsText.color : t.text2.color)
                    Spacer()
                    if tel.loading { ProgressView().controlSize(.small) }
                    RoofButton("Open Trace", .secondary) { open() }.fixedSize()
                }
                TraceTables(spans: all, since: day, costRows: TraceAnalytics.dailyCost(all.filter { $0.start > day }), compact: true)
            }
        }
        .onAppear { tel.watch(true) }
        .onDisappear { tel.watch(false) }
    }
}
