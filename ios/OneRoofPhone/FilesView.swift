import QuickLook
import SwiftUI
import UIKit

// LAB-2828 / 2829 / 2830 · iPhone 1.2 · Files: the files your agents made on your Mac, newest first, by day; a tap
// brings the file over (sealed, in chunks) and opens it in Apple's viewer (PDF, Excel, Word, PowerPoint, Keynote,
// Numbers, CSV, images, video). Share sends it on (Slack, Mail, AirDrop, Files). The Files tab shows every recent
// session's files; a session's menu shows just its own. An alert for a file sent with roof-share opens it.

/// Downloads and thumbnails, shared by every list so a file's progress shows wherever it is listed.
@MainActor @Observable
final class FileFetcher {
    static let shared = FileFetcher()
    var progress: [String: Double] = [:]     // file id → 0…1 while it comes over
    var thumbs: [String: UIImage] = [:]      // "<id>-<version>" → the Mac's Quick Look picture
    /// Bumped when a file is fetched or removed, so rows re-check; the lookups themselves never change observed state
    /// (a row's body reads them).
    var revision = 0
    @ObservationIgnored private var onDisk: [String: Bool] = [:]   // "<id>-<version>" → cached on this iPhone
    @ObservationIgnored private var asked: Set<String> = []

    static let thumbKinds: Set<String> = ["pdf", "image", "slides", "doc", "sheet", "video"]

    func key(_ f: RoofFile) -> String { "\(f.id)-\(f.version)" }

    func isCached(_ f: RoofFile) -> Bool {
        _ = revision
        if let v = onDisk[key(f)] { return v }
        let v = FileCache.local(f) != nil
        onDisk[key(f)] = v
        return v
    }

    func forget() { onDisk = [:]; thumbs = [:]; revision += 1 }

    /// The file on this iPhone (fetched from the Mac if needed).
    func fetch(_ f: RoofFile, client: BridgeClient) async throws -> URL {
        if let u = FileCache.local(f) { return u }
        progress[f.id] = 0
        defer { progress[f.id] = nil }
        let id = f.id
        let got = try await FileCache.download(f, client: client) { p in
            Task { @MainActor in if FileFetcher.shared.progress[id] != nil { FileFetcher.shared.progress[id] = p } }
        }
        onDisk[key(f)] = nil                 // the list's version may be older than what came over
        onDisk[key(got.file)] = true
        revision += 1
        return got.url
    }

    func remove(_ f: RoofFile) {
        FileCache.removeVersions(of: f)
        onDisk[key(f)] = false
        revision += 1
    }

    func loadThumb(_ f: RoofFile, client: BridgeClient) async {
        let k = key(f)
        guard Self.thumbKinds.contains(f.kind), thumbs[k] == nil, !asked.contains(k) else { return }
        asked.insert(k)
        let disk = FileCache.root.appendingPathComponent("thumbs", isDirectory: true).appendingPathComponent(FileCache.safe(k) + ".png")
        if let d = try? Data(contentsOf: disk), let img = UIImage(data: d) { thumbs[k] = img; return }
        guard let d = try? await client.fileThumb(f.id, size: 180), let img = UIImage(data: d) else {
            asked.remove(k)   // a blip: try again next time the row shows
            return
        }
        thumbs[k] = img
        try? FileManager.default.createDirectory(at: disk.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: disk)
    }
}

extension AppModel {
    func client(forFile f: RoofFile) -> BridgeClient? {
        clients.first { $0.pairing.name == f.mac } ?? client
    }

    /// Every paired Mac's files, merged newest first; a Mac with an older helper is noted, not an error.
    @MainActor
    func refreshFiles() async {
        let cs = clients.filter { !$0.pairing.isDemo || pairings.count == 1 }
        var all: [RoofFile] = []
        var old: Set<String> = []
        var errs: [String] = []
        await withTaskGroup(of: (String, Result<[RoofFile], Error>).self) { g in
            for c in cs {
                g.addTask { do { return (c.pairing.name, .success(try await c.files())) } catch { return (c.pairing.name, .failure(error)) } }
            }
            for await (name, r) in g {
                switch r {
                case .success(let l): all += l
                case .failure(let e):
                    if e.localizedDescription == "not found" { old.insert(name) } else { errs.append(multiMac ? "\(name): \(e.localizedDescription)" : e.localizedDescription) }
                }
            }
        }
        all.sort { $0.date > $1.date }
        if all != files { files = all }
        filesOldHelper = old
        filesError = errs.isEmpty || !all.isEmpty ? nil : errs.joined(separator: "\n")
        filesLoaded = true
    }

    /// Shared files newer than the last look at the Files tab (the tab's badge).
    func newFiles(since: Double) -> Int { files.filter { $0.shared && ($0.sharedAt ?? $0.modified) > since }.count }
}

/// The Files tab: every recent session's files on every paired Mac.
struct FilesTab: View {
    @Environment(AppModel.self) private var model
    @AppStorage("filesSeenAt") private var seenAt: Double = 0

    var body: some View {
        NavigationStack {
            // New files keep their dot while the tab is open; leaving the tab marks them seen (the badge clears).
            FilesList(session: nil, seenAt: seenAt)
                .onDisappear { seenAt = Date().timeIntervalSince1970 }
        }
    }
}

/// One list of files: the whole Mac (session nil) or one session's.
struct FilesList: View {
    @Environment(AppModel.self) private var model
    let session: RemoteSession?
    var seenAt: Double = .infinity
    @AppStorage("tab") private var tab: ListKind = .sessions
    @State private var mine: [RoofFile] = []
    @State private var loaded = false
    @State private var oldHelper = false
    @State private var error: String?
    @State private var filter: FileFilter = .all
    @State private var query = ""
    @State private var preview: URL?
    @State private var problem: String?
    @State private var fetcher = FileFetcher.shared

    private var source: [RoofFile] { session == nil ? model.files : mine }
    private var shown: [RoofFile] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return source.filter { filter.matches($0) && (q.isEmpty || $0.name.lowercased().contains(q)
            || ($0.sessionName ?? "").lowercased().contains(q) || ($0.note ?? "").lowercased().contains(q)) }
    }
    private var isLoaded: Bool { session == nil ? model.filesLoaded : loaded }
    private var isOld: Bool { session == nil ? !model.filesOldHelper.isEmpty && model.files.isEmpty : oldHelper }
    private var problemText: String? { session == nil ? model.filesError : error }

    var body: some View {
        List {
            if source.count > 3 {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(FileFilter.allCases) { f in
                                let n = f == .all ? source.count : source.filter(f.matches).count
                                if n > 0 || f == filter {
                                    Button { filter = f } label: {
                                        Text(f == .all ? "All \(n)" : "\(f.rawValue) \(n)")
                                            .font(.subheadline.weight(filter == f ? .semibold : .regular))
                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                            .background(filter == f ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                    .listRowBackground(Color.clear)
                }
            }
            if session == nil, !model.filesOldHelper.isEmpty, !model.files.isEmpty {
                Text("Update the helper on \(model.filesOldHelper.sorted().joined(separator: ", ")) to see its files.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(FileDay.group(shown), id: \.0) { day, rows in
                Section(day.title) {
                    ForEach(FileEntry.bundle(rows)) { entry in
                        switch entry {
                        case .one(let f):
                            row(f)
                        case .folder(let dir, let fs):
                            DisclosureGroup {
                                ForEach(fs) { row($0) }
                            } label: { FolderRow(folder: dir, files: fs, showSession: session == nil) }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { emptyState }
        .searchable(text: $query, prompt: "Search files")
        .refreshable { await load() }
        .navigationTitle(session == nil ? "Files" : "Files")
        .navigationBarTitleDisplayMode(session == nil ? .large : .inline)
        .quickLookPreview($preview)
        .alert("Can't open the file", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .task(id: session?.id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onChange(of: model.openFile) { openRequested() }
        .onChange(of: model.files) { openRequested() }
        .onChange(of: model.filesLoaded) { openRequested() }
        .onAppear { openRequested() }
    }

    private func row(_ f: RoofFile) -> some View {
        Button { open(f) } label: {
            FileRow(file: f, showSession: session == nil, isNew: f.shared && (f.sharedAt ?? f.modified) > seenAt)
        }
        .buttonStyle(.plain)
        .contextMenu { menu(f) }
        .swipeActions(edge: .trailing) {
            Button { share(f) } label: { Label("Share", systemImage: "square.and.arrow.up") }.tint(.blue)
            if fetcher.isCached(f) {
                Button(role: .destructive) { fetcher.remove(f) } label: { Label("Remove", systemImage: "trash") }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if shown.isEmpty {
            if !isLoaded {
                ProgressView()
            } else if isOld {
                ContentUnavailableView {
                    Label("Update the helper", systemImage: "arrow.down.circle")
                } description: {
                    Text("Files need the helper 0.10 or later on your Mac. On the Mac, run the installer again: curl -fsSL gaurav8936.github.io/oneroof/helper/install.sh | bash")
                }
            } else if let p = problemText, source.isEmpty {
                ContentUnavailableView("Can't reach the Mac", systemImage: "wifi.exclamationmark", description: Text(p))
            } else if !query.isEmpty || filter != .all {
                ContentUnavailableView.search(text: query)
            } else {
                ContentUnavailableView {
                    Label("No files yet", systemImage: "doc.on.doc")
                } description: {
                    Text(session == nil
                         ? "PDFs, spreadsheets, decks and images your agents make on the Mac show here. An agent can send one to you with roof-share <file>."
                         : "Files this session makes (PDFs, spreadsheets, decks, images) show here.")
                }
            }
        }
    }

    @ViewBuilder private func menu(_ f: RoofFile) -> some View {
        Button { open(f) } label: { Label("Open", systemImage: "eye") }
        Button { share(f) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
        if session == nil, let sid = f.sid, model.sessions.contains(where: { $0.id == sid }) {
            Button { openSession(sid) } label: { Label("Open its session", systemImage: "rectangle.stack") }
        }
        Button { UIPasteboard.general.string = f.path } label: { Label("Copy the path on the Mac", systemImage: "doc.on.clipboard") }
        if fetcher.isCached(f) {
            Button(role: .destructive) { fetcher.remove(f) } label: { Label("Remove from this \(thisDevice)", systemImage: "trash") }
        }
    }

    private func load() async {
        if let s = session {
            guard let c = model.client(for: s) else { return }
            do {
                let l = try await c.files(session: s.id)
                if l != mine { mine = l }
                error = nil
                oldHelper = false
            } catch {
                if error.localizedDescription == "not found" { oldHelper = true } else if mine.isEmpty { self.error = error.localizedDescription }
            }
            loaded = true
        } else {
            await model.refreshFiles()
        }
    }

    private func open(_ f: RoofFile) {
        Task {
            if let u = await get(f) { preview = u }
        }
    }

    private func share(_ f: RoofFile) {
        Task {
            if let u = await get(f) { ShareSheet.present(u) }
        }
    }

    private func get(_ f: RoofFile) async -> URL? {
        guard let c = model.client(forFile: f) else { return nil }
        do { return try await fetcher.fetch(f, client: c) } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    private func openSession(_ sid: String) {
        guard let s = model.sessions.first(where: { $0.id == sid }) else { return }
        tab = s.shell ? .terminals : .sessions
        model.openSessionId = sid
    }

    /// LAB-2830: an alert for a shared file was tapped: open it once it is in the list (or ask the Mac for it).
    private func openRequested() {
        guard session == nil, let id = model.openFile else { return }
        if let f = model.files.first(where: { $0.id == id }) {
            model.openFile = nil
            open(f)
        } else if model.filesLoaded {
            model.openFile = nil
            Task {
                for c in model.allClients {
                    if let f = try? await c.file(id) { open(f); return }
                }
                problem = "That file is no longer on the Mac (it moved or was deleted)."
            }
        }
    }
}

/// One file: its picture (or kind icon), name, kind · size · when, the session it came from, the note.
struct FileRow: View {
    @Environment(AppModel.self) private var model
    let file: RoofFile
    var showSession = true
    var isNew = false
    @State private var fetcher = FileFetcher.shared

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            FileThumbView(file: file)
                .frame(width: 46, height: 58)
                .overlay(alignment: .topTrailing) {
                    if isNew { Circle().fill(Color.accentColor).frame(width: 9, height: 9).offset(x: 3, y: -3) }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name).font(.body.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
                Text("\(file.kindLabel) · \(file.sizeText) · \(file.date.formatted(.relative(presentation: .named)))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let n = file.note, !n.isEmpty {
                    Text(n).font(.caption).foregroundStyle(.primary.opacity(0.8)).lineLimit(2)
                }
                HStack(spacing: 6) {
                    if file.shared {
                        Label("Sent to you", systemImage: "paperplane.fill").font(.caption2.weight(.semibold))
                            .foregroundStyle(.teal)
                    }
                    if showSession, let s = file.sessionName, !s.isEmpty {
                        Label(s, systemImage: "rectangle.stack").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    } else if showSession, file.sid == nil {
                        Label("From a terminal", systemImage: "apple.terminal").font(.caption2).foregroundStyle(.secondary)
                    }
                    if model.multiMac, let m = file.mac {
                        Label(m, systemImage: "desktopcomputer").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            Group {
                if let p = fetcher.progress[file.id] {
                    ProgressView(value: p).progressViewStyle(.circular).controlSize(.small)
                } else if fetcher.isCached(file) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("On this \(thisDevice)")
                } else {
                    Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("On the Mac")
                }
            }
            .font(.callout)
            .frame(width: 22)
            .padding(.top, 2)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Many files from one folder: the first three pictures fanned out, "40 images", the folder and the session.
struct FolderRow: View {
    let folder: String
    let files: [RoofFile]
    var showSession = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                ForEach(Array(files.prefix(3).enumerated().reversed()), id: \.offset) { i, f in
                    FileThumbView(file: f).frame(width: 40, height: 50)
                        .rotationEffect(.degrees(Double(i) * 6 - 6)).offset(x: CGFloat(i) * 3)
                }
            }
            .frame(width: 46, height: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text(FileEntry.summary(files)).font(.body.weight(.medium))
                Text((folder as NSString).lastPathComponent + " · " + (files.first?.date.formatted(.relative(presentation: .named)) ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if showSession, let s = files.first?.sessionName, !s.isEmpty {
                    Label(s, systemImage: "rectangle.stack").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// The Mac's Quick Look picture of the file, or a tinted icon for its kind.
struct FileThumbView: View {
    @Environment(AppModel.self) private var model
    let file: RoofFile
    @State private var fetcher = FileFetcher.shared

    private var tint: Color {
        switch file.kind {
        case "pdf": return .red
        case "sheet": return .green
        case "doc", "text": return .blue
        case "slides": return .orange
        case "image": return .purple
        case "video", "audio": return .pink
        default: return .gray
        }
    }

    var body: some View {
        ZStack {
            if let img = fetcher.thumbs[fetcher.key(file)] {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                tint.opacity(0.14)
                VStack(spacing: 2) {
                    Image(systemName: file.symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(tint)
                    Text(file.ext.uppercased()).font(.system(size: 8, weight: .bold)).foregroundStyle(tint.opacity(0.9))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5))
        .task(id: fetcher.key(file)) {
            if let c = model.client(forFile: file), !c.pairing.isDemo { await fetcher.loadThumb(file, client: c) }
        }
    }
}

/// The system share sheet (Slack, Mail, AirDrop, Save to Files) for a file on this iPhone.
enum ShareSheet {
    @MainActor static func present(_ url: URL) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var top = scene.keyWindow?.rootViewController else { return }
        while let p = top.presentedViewController { top = p }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        top.present(vc, animated: true)
    }
}

/// Settings › Files: what is kept on this iPhone, and a way to clear it.
struct FilesSettingsSection: View {
    @State private var size: Int64 = 0

    var body: some View {
        Section {
            LabeledContent("Kept on this \(thisDevice)", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            Button("Remove downloaded files", role: .destructive) {
                FileCache.clear()
                FileFetcher.shared.forget()
                size = FileCache.size()
            }
            .disabled(size == 0)
        } header: { Text("Files") } footer: {
            Text("Files stay on your Mac. A file comes to this \(thisDevice) only when you open or share it, sealed like everything else, and is kept here until iOS needs the space or you remove it. Through the relay, files up to 25 MB.")
        }
        .task { size = FileCache.size() }
    }
}
