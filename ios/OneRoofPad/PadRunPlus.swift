// ONR-95 · Read-only Run pages shared by Trace, Loops, Ship and Resources.
import SwiftUI

struct RunSection: Codable {
    struct Item: Codable {
        let title, subtitle, detail: String
        let trace, run: String?
        let offset, width: Double?
        let depth: Int?
    }
    let title, empty: String
    let rows: [Item]
}

struct RunSections: View {
    let sections: [RunSection]
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        ForEach(sections.indices, id: \.self) { i in
            let group = sections[i]
            Section(group.title) {
                if group.rows.isEmpty { Text(group.empty).foregroundStyle(look.text2) }
                ForEach(group.rows.indices, id: \.self) { j in
                    item(group.rows[j])
                }
            }
        }
    }

    @ViewBuilder private func item(_ r: RunSection.Item) -> some View {
        if let trace = r.trace, let key = trace.addingPercentEncoding(withAllowedCharacters: BuildPlus.unreserved) {
            NavigationLink {
                PadRunPlus(title: "Span waterfall", path: "/api/trace/spans?trace=" + key)
            } label: { summary(r) }
        } else if let run = r.run, let key = run.addingPercentEncoding(withAllowedCharacters: BuildPlus.unreserved) {
            NavigationLink {
                PadRunPlus(title: "Run report", path: "/api/loops/runs/" + key)
            } label: { summary(r) }
        } else if !r.detail.isEmpty {
            DisclosureGroup {
                Text(r.detail).font(.callout.monospaced()).textSelection(.enabled).foregroundStyle(look.text)
            } label: { summary(r) }
        } else {
            summary(r)
        }
    }

    private func summary(_ r: RunSection.Item) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(r.title).font(.headline).foregroundStyle(look.text)
                .padding(.leading, CGFloat(min(r.depth ?? 0, 6)) * 10)
            if !r.subtitle.isEmpty {
                Text(r.subtitle).font(.callout.monospacedDigit()).foregroundStyle(look.text2)
            }
            if let offset = r.offset, let width = r.width {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(look.chip)
                        Capsule().fill(look.accent)
                            .frame(width: max(2, g.size.width * width))
                            .offset(x: max(0, (g.size.width - 2) * offset))
                    }
                }
                .frame(height: 7)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct PadRunPlus: View {
    struct Page: Codable {
        let sections: [RunSection]
        let projects: [StudioProjectRow]?
        let selected: String?
    }
    let title, path: String
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: Page?
    @State private var error: String?
    @State private var project = ""
    @State private var window = "today"
    private var url: String {
        if path == "/api/loops/runs" { return path + "?window=" + window }
        return path + BuildPlus.projectQuery(project)
    }

    var body: some View {
        List {
            if path == "/api/loops/runs" {
                Picker("Show", selection: $window) {
                    Text("Today").tag("today")
                    Text("Last 24 h").tag("24h")
                    Text("Runs · 7 days").tag("week")
                    Text("Tonight").tag("tonight")
                }
            }
            if let projects = page?.projects, projects.count > 1 {
                ProjectPicker(projects: projects, project: Binding(
                    get: { project.isEmpty ? page?.selected ?? "" : project },
                    set: { project = $0 }
                ))
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if let page {
                RunSections(sections: page.sections)
            } else { ProgressView() }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Look(stored: lookName).window)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let c = model.client else { error = "Connect to the Mac to load this page."; return }
        let requestURL = url
        do {
            let next: Page = try await c.request("GET", requestURL)
            guard !Task.isCancelled, requestURL == url else { return }
            page = next
            error = nil
        } catch {
            if !Task.isCancelled {
                self.error = DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: "0.21.0")
            }
        }
    }
}

// The full telemetry scan is separate from the five-second process poll.
struct ResourceTraceCard: View {
    @Environment(AppModel.self) private var model
    @State private var today = "Cost, errors, slow tools and quota"

    var body: some View {
        NavigationLink {
            PadRunPlus(title: "Trace", path: "/api/trace/cost")
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label("Trace", systemImage: "waveform.path.ecg").font(.headline)
                Text(today).font(.callout).foregroundStyle(.secondary)
            }
        }
        .task {
            guard let c = model.client, let page = try? await c.cost(),
                  let price = page.sections?.first?.rows.first?.subtitle else { return }
            today = "\(price) today (estimate) · Errors, slow tools and quota"
        }
    }
}
