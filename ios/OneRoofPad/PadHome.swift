import SwiftUI

// LAB-2866 · Home on iPad: the Mac's front page as the helper composes it (bridge 0.11.0 /api/home): the lead story
// (a session waiting, a loop that failed, the Mac short of memory, or a quiet desk), the other stories, what needs you,
// what is working, what just finished, last day's loops and the Mac's vitals. A story or a row opens its place.

struct PadHome: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @Environment(\.padOpen) private var padOpen
    @State private var pages: [String: HomePage] = [:]
    @State private var errors: [String: String] = [:]
    @State private var loaded = false
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    masthead
                    if !loaded { ProgressView().frame(maxWidth: .infinity) }
                    ForEach(model.pairings, id: \.name) { p in
                        if let page = pages[p.name] {
                            macSection(p.name, page)
                        } else if let e = errors[p.name] {
                            Label("\(p.name): \(e)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }
                }
                .padding(28)
                .frame(maxWidth: 1200, alignment: .leading)
            }
            .background(look.window.ignoresSafeArea())
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task {
                while !Task.isCancelled {
                    await load()
                    try? await Task.sleep(for: .seconds(20))
                }
            }
        }
    }

    private func load() async {
        for c in model.allClients {
            do { pages[c.pairing.name] = try await c.home(); errors[c.pairing.name] = nil }
            catch { errors[c.pairing.name] = DeskError.explain(error) }
        }
        loaded = true
    }

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                .font(.caption.weight(.heavy)).tracking(1.2).foregroundStyle(look.text2)
            Text(greeting).font(.system(size: 40, weight: .bold, design: .serif)).foregroundStyle(look.text)
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "The morning"
        case 12..<18: return "The afternoon"
        default: return "The evening"
        }
    }

    @ViewBuilder private func macSection(_ mac: String, _ page: HomePage) -> some View {
        if model.multiMac { Text(mac.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(look.text2) }
        story(page.lead, lead: true)
        if !page.stories.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14)], spacing: 14) {
                ForEach(page.stories, id: \.self) { story($0, lead: false) }
            }
        }
        ticker(page)
        DeskHome(mac: mac, page: page) // ONR-94
        HStack(alignment: .top, spacing: 14) {
            column("Needs you", page.needsYou, symbol: "tray.full", empty: "Nothing waits for you.")
            column("Working", page.working, symbol: "bolt.horizontal", empty: "No agent is working right now.")
            column("Just finished", page.finished, symbol: "checkmark.circle", empty: "Nothing finished today.")
        }
        loops(page.loops)
    }

    private func story(_ s: HomeStory, lead: Bool) -> some View {
        Button { if let p = PadPlace(rawValue: s.place) { padOpen.open(p) } } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(kindLabel(s.kind)).font(.caption.weight(.heavy)).tracking(1).foregroundStyle(tint(s.kind))
                Text(s.title).font(lead ? .system(size: 30, weight: .bold, design: .serif) : .title3.weight(.semibold))
                    .foregroundStyle(look.text).multilineTextAlignment(.leading)
                if !s.detail.isEmpty {
                    Text(s.detail).font(lead ? .title3 : .callout).foregroundStyle(look.text2).lineLimit(lead ? 3 : 2)
                        .multilineTextAlignment(.leading)
                }
                if let p = PadPlace(rawValue: s.place) {
                    Label("Open \(p.title)", systemImage: p.symbol).font(.caption.weight(.semibold)).foregroundStyle(look.accent)
                }
            }
            .padding(lead ? 22 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(look.surface))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(lead ? tint(s.kind) : look.border, lineWidth: lead ? 2 : 1))
        }
        .buttonStyle(.plain)
    }

    private func ticker(_ page: HomePage) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
            tile("\(page.counts.needsYou)", "need you", page.counts.needsYou > 0 ? look.alert : look.text)
            tile("\(page.counts.working)", "working", look.text)
            tile("\(page.counts.live)", "agents live", look.text)
            tile("\(page.counts.terminals)", "terminals", look.text)
            if let f = page.mac.memoryFreePercent { tile("\(f)%", "memory free", f < 18 ? look.alert : look.text) }
            if let u = page.mac.swapUsedMB, let t = page.mac.swapTotalMB, t > 0 {
                tile(String(format: "%.1f GB", Double(u) / 1024), "swap of \(Int((Double(t) / 1024).rounded())) GB", Double(u) > 0.85 * Double(t) ? look.alert : look.text)
            }
            if let d = page.mac.diskFreeGB { tile(String(format: "%.0f GB", d), "disk free", d < 30 ? look.alert : look.text) }
        }
    }

    private func tile(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(look.text2).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(look.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(look.border))
    }

    private func column(_ title: String, _ rows: [HomeBrief], symbol: String, empty: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title.uppercased(), systemImage: symbol).font(.caption.weight(.heavy)).foregroundStyle(look.text2)
            if rows.isEmpty { Text(empty).font(.callout).foregroundStyle(look.text3) }
            ForEach(rows) { r in
                Button { model.openSessionId = r.id } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title).font(.callout.weight(.semibold)).foregroundStyle(look.text).lineLimit(1)
                        Text(r.caption ?? r.status?.capitalized ?? "").font(.caption).foregroundStyle(look.text2).lineLimit(2)
                        Text([r.seat, r.workstream].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption2.monospaced()).foregroundStyle(look.text3).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14).fill(look.surface))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(look.border))
    }

    private func loops(_ l: HomeLoops) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("LOOPS · LAST 24 HOURS", systemImage: "arrow.triangle.2.circlepath").font(.caption.weight(.heavy)).foregroundStyle(look.text2)
            if !l.ledger {
                Text("No loop ledger on this Mac.").font(.callout).foregroundStyle(look.text3)
            } else {
                Text("\(l.total) runs · \(l.ok) ok · \(l.failed) failed · $\(String(format: "%.2f", l.spend))")
                    .font(.callout.monospacedDigit()).foregroundStyle(l.failed > 0 ? look.alert : look.text)
                ForEach(l.failedLoops, id: \.self) { f in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.loop).font(.callout.weight(.semibold).monospaced()).foregroundStyle(look.text)
                        Text(f.summary).font(.caption).foregroundStyle(look.text2).lineLimit(2)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(look.surface))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(look.border))
    }

    private func kindLabel(_ k: String) -> String {
        switch k {
        case "needsYou": return "DECIDE NOW"
        case "seat": return "SEAT USAGE"
        case "issue": return "WAITING IN LINEAR"
        case "loopsFailed": return "OVERNIGHT"
        case "loopsDecide": return "LOOPS TO DECIDE"
        case "mac": return "THE MAC"
        default: return "ALL QUIET"
        }
    }

    private func tint(_ k: String) -> Color {
        switch k {
        case "needsYou", "loopsFailed", "mac": return look.alert
        case "loopsDecide": return .orange
        default: return look.accent
        }
    }
}
