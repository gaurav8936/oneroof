import AppKit
import SwiftUI
import OneRoofCore

// 2.0.16 · E4 · system projects (design reference § 5.2): what the studio designs is a folder of files. The
// reference, Acme 2015, ships inside the app and opens read-only; "Copy to a new project" writes it to a folder you
// choose and opens it read-write. The open project is what every place shows under DESIGNING, and what the emulator
// runs.

struct ProjectRef: Identifiable, Equatable, Codable {
    var id: String { path }
    var name: String
    var path: String
    var readOnly: Bool
    /// LAB-3071 · a bundled example desk (Resources/examples), read-only like the reference.
    var example: Bool? = nil
    var label: String { example == true ? "\(name) · example · read-only" : readOnly ? "\(name) · reference · read-only" : name }
}

final class ProjectCenter: ObservableObject {
    static let shared = ProjectCenter()
    private static let key = "studio.projects"
    private static let currentKey = "studio.project.current"

    @Published private(set) var projects: [ProjectRef] = []
    @Published private(set) var currentPath: String = ""

    /// The reference inside the app bundle (copied there by bundle.sh); nil when this build has none.
    static var referencePath: String? { SystemProjectChecks.bundledReference() }

    static let reference = "Acme 2015"

    init() {
        var list: [ProjectRef] = []
        if let p = Self.referencePath { list.append(ProjectRef(name: Self.reference, path: p, readOnly: true)) }
        // LAB-3071 · the example desks the app bundles (Vendor renewals, Proposal desk), read-only beside the reference.
        let examples = BundledExamples.available().map { ProjectRef(name: $0.desk.name, path: $0.path, readOnly: true, example: true) }
        list += examples
        if let d = UserDefaults.standard.data(forKey: Self.key), let mine = try? JSONDecoder().decode([ProjectRef].self, from: d) {
            list += mine.filter { m in FileManager.default.fileExists(atPath: m.path) && m.path != Self.referencePath && !examples.contains { $0.path == m.path } }
        }
        if list.isEmpty { list.append(ProjectRef(name: Self.reference, path: "", readOnly: true)) }
        projects = list
        let saved = UserDefaults.standard.string(forKey: Self.currentKey)
        currentPath = list.first { $0.path == saved }?.path ?? list[0].path
    }

    var current: ProjectRef { projects.first { $0.path == currentPath } ?? projects[0] }

    func open(_ path: String) {
        guard projects.contains(where: { $0.path == path }) else { return }
        currentPath = path
        UserDefaults.standard.set(path, forKey: Self.currentKey)
        EmulatorCenter.shared.load(project: current)
    }

    /// 2.2.0 self-test (ONEROOF_SELFTEST_STUDIO_PROJECT): open a project folder for this run only (never remembered).
    func useForSelfTest(_ path: String) {
        guard FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent("system.yaml")) else { return }
        if !projects.contains(where: { $0.path == path }) { projects.append(ProjectRef(name: (path as NSString).lastPathComponent, path: path, readOnly: false)) }
        currentPath = path
    }

    /// A project made elsewhere (New system): remember it and open it.
    func adopt(_ p: ProjectRef) { remember(p) }

    private func remember(_ p: ProjectRef) {
        projects.removeAll { $0.path == p.path }
        projects.append(p)
        let mine = projects.filter { !$0.readOnly }
        if let d = try? JSONEncoder().encode(mine) { UserDefaults.standard.set(d, forKey: Self.key) }
        open(p.path)
    }

    /// Open a folder that holds a system project (a `system.yaml` at its root).
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.message = "Choose a system project folder (it holds system.yaml)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("system.yaml").path) else {
            NSSound.beep(); return
        }
        remember(ProjectRef(name: url.lastPathComponent, path: url.path, readOnly: false))
    }

    /// Copy the open (reference) project to a folder you choose and open the copy read-write.
    func copyCurrentToNewProject() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "my-system"
        panel.message = "Where should the new project go? The copy is yours to edit; the emulator runs it the same way."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try SystemProjectChecks.copyProject(from: current.path, to: url.path, name: url.lastPathComponent)
            remember(ProjectRef(name: url.lastPathComponent, path: url.path, readOnly: false))
        } catch {
            NSSound.beep()
        }
    }
}

/// File operations on a project folder.
enum ProjectFiles {
    /// Copy a project folder and stamp where it came from in its system.yaml (`reference: <id>`).
    static func copy(from src: String, to dst: String, reference: String) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst) { throw CocoaError(.fileWriteFileExists) }
        try fm.copyItem(atPath: src, toPath: dst)
        // A reference inside the app bundle is read-only; the copy must not be.
        if let e = fm.enumerator(atPath: dst) {
            for case let f as String in e {
                var dir: ObjCBool = false
                fm.fileExists(atPath: dst + "/" + f, isDirectory: &dir)
                try? fm.setAttributes([.posixPermissions: dir.boolValue ? 0o755 : 0o644], ofItemAtPath: dst + "/" + f)
            }
        }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst)
        let sys = dst + "/system.yaml"
        if var text = try? String(contentsOfFile: sys, encoding: .utf8), !text.contains("\nreference:") {
            text += (text.hasSuffix("\n") ? "" : "\n") + "reference: \(reference)\n"
            try text.write(toFile: sys, atomically: true, encoding: .utf8)
        }
    }
}

/// One role as the emulator plays it: real code, a recording (mock), or a plug-in slot (real).
struct EmulatorRoleRow: Equatable {
    var name: String
    var mode: String       // "real code" · "mock" · "real"
    var detail: String
    var model: Bool        // a model role (has a slot)
}

/// The emulator for the open project, started on first use (§ 5.4): OneRoofCore's engine served on a loopback port.
/// Every studio place reads it through `SystemClient` like any target; this center adds the emulator-only calls.
final class EmulatorCenter: ObservableObject {
    static let shared = EmulatorCenter()
    @Published private(set) var port: Int?
    @Published private(set) var loadedPath: String?
    @Published var roles: [EmulatorRoleRow] = []
    @Published var note: String?
    @Published var error: String?
    @Published private(set) var status: JSONValue?
    @Published private(set) var recordings: JSONValue?
    @Published var trace: JSONValue?
    @Published var running = false
    @Published private(set) var casesSinceReset = 0
    /// A lesson asked for this sample request (Run a case picks it).
    var pendingRequest: String?

    /// Model roles answered from recordings right now (shown with a dashed "mock" mark).
    var mockedRoles: Set<String> { Set(roles.filter { $0.model && $0.mode == "mock" }.map(\.name)) }

    var client: SystemClient? { port.map { SystemClient(.emulator(port: $0, project: ProjectCenter.shared.current.name)) } }

    /// "Every recording covers every input in the dataset" or the gaps.
    var coverageLine: String {
        let rs = recordings?["roles"]?.array ?? []
        guard !rs.isEmpty else { return "Recording coverage shows once the emulator answers." }
        let gaps = rs.filter { r in
            guard let n = r["inputs"]?.double, n > 0 else { return false }
            return (r["covered"]?.double ?? 0) < n
        }
        return gaps.isEmpty ? "Every recording covers every input it is asked about."
            : gaps.map { "\($0["role"]?.string ?? ""): \(Int($0["covered"]?.double ?? 0)) of \(Int($0["inputs"]?.double ?? 0)) inputs" }.joined(separator: " · ") + " (a miss says \"no recording\" and the role's rule applies)."
    }

    /// Start the engine for the open project if it is not running, and make it the studio's first target.
    func ensureStarted() {
        let project = ProjectCenter.shared.current
        guard !project.path.isEmpty else { error = "This build has no reference project to run."; return }
        if port != nil, loadedPath == project.path { refresh(); return }
        do {
            let p = try EmulatorHost.start(projectPath: project.path)
            port = p; loadedPath = project.path; error = nil
            StudioCenter.shared.useEmulator(port: p)
            refresh()
        } catch {
            self.error = "The emulator could not start: \(error.localizedDescription)"
        }
    }

    private var startTask: Task<EmulatorEngine?, Never>?
    private var startingPath: String?

    /// Non-blocking startup for Build canvases: runs `SystemProject.load` + `EmulatorHub.start` off the main thread (LAB-3129).
    @MainActor
    func ensureStartedAsync() async -> EmulatorEngine? {
        let project = ProjectCenter.shared.current
        guard !project.path.isEmpty else { error = "This build has no reference project to run."; return nil }
        let path = project.path
        if port != nil, loadedPath == path {
            refresh()
            return EmulatorHub.shared.server(for: path)?.engine
        }
        if let task = startTask, startingPath == path {
            return await task.value
        }
        startingPath = path
        let task = Task<EmulatorEngine?, Never> {
            let result: Result<Int, Error> = await Task.detached(priority: .userInitiated) {
                Result { try EmulatorHost.start(projectPath: path) }
            }.value
            switch result {
            case .success(let p):
                self.port = p
                self.loadedPath = path
                self.error = nil
                StudioCenter.shared.useEmulator(port: p)
                self.refresh()
                self.startTask = nil
                self.startingPath = nil
                return EmulatorHub.shared.server(for: path)?.engine
            case .failure(let err):
                self.error = "The emulator could not start: \(err.localizedDescription)"
                self.startTask = nil
                self.startingPath = nil
                return nil
            }
        }
        startTask = task
        return await task.value
    }

    func load(project: ProjectRef) {
        EmulatorHost.stop()
        port = nil; loadedPath = nil; trace = nil; casesSinceReset = 0
        ensureStarted()
    }

    func refresh() {
        guard let c = client else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let st = try? c.get("/emulator/status"), rec = try? c.get("/emulator/recordings")
            DispatchQueue.main.async {
                guard let self else { return }
                self.status = st; self.recordings = rec
                // Every role the project's crews name: "real" (code) or a model's mode ("mock" / "plug-in · …").
                let cov = Dictionary((rec?["roles"]?.array ?? []).compactMap { r in r["role"]?.string.map { ($0, r) } }, uniquingKeysWith: { a, _ in a })
                self.roles = (st?["modes"]?.object ?? [:]).sorted { $0.key < $1.key }.map { name, m in
                    let mode = m.string ?? "real"
                    let isModel = mode != "real"
                    let c = cov[name]
                    let detail = isModel
                        ? "\(Int(c?["recordings"]?.double ?? 0)) recordings\(c?["inputs"]?.double.map { n in " · covers \(Int(c?["covered"]?.double ?? 0)) of \(Int(n)) inputs" } ?? "") · on a miss: \(c?["on_missing"]?.string ?? "escalate")"
                        : "computed here, exactly"
                    return EmulatorRoleRow(name: name, mode: mode.hasPrefix("plug-in") ? "real" : mode == "real" ? "real code" : mode, detail: detail, model: isModel)
                }
                self.casesSinceReset = Int(st?["counts"]?["cases"]?.double ?? Double(self.casesSinceReset))
            }
        }
    }

    func reset() {
        guard let c = client else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = try? c.post("/emulator/reset")
            DispatchQueue.main.async { self?.trace = nil; self?.casesSinceReset = 0; self?.refresh(); StudioCenter.shared.refresh() }
        }
    }

    func run(request r: EmulatorFiles.Request) {
        var body = r.raw.object
        body.removeValue(forKey: "expected"); body.removeValue(forKey: "teaches")
        submit(.object(body))
    }

    func run(text: String) { submit(.object(["channel": .string("rest"), "text": .string(text)])) }

    private func submit(_ body: JSONValue) {
        guard let c = client else { ensureStarted(); return }
        running = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var tr: JSONValue?, err: String?
            do {
                let a = try c.post("/intake", body)
                if let id = a["case_id"]?.string ?? a["case"]?["id"]?.string {
                    if a["decision"]?.string == "route" || a["decision"]?.string == "split" { _ = try? c.post("/cases/\(id)/run") }
                    tr = try c.get("/emulator/trace/\(id)")
                } else { tr = a }
            } catch { err = error.localizedDescription }
            DispatchQueue.main.async {
                guard let self else { return }
                self.running = false; self.trace = tr; self.error = err
                self.casesSinceReset += 1
                StudioCenter.shared.refresh()
            }
        }
    }

    // Plug-in slots (§ 5.5): off by default; data-class rules are the engine's.
    func setSlot(role: String, kind: String, value: String?) {
        guard let c = client else { return }
        var body: [String: JSONValue] = ["kind": .string(kind)]
        if let value { body["value"] = .string(value) }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var msg: String?
            do { _ = try c.put("/emulator/slots/\(role)", .object(body)) } catch { msg = error.localizedDescription }
            DispatchQueue.main.async { self?.note = msg; self?.refresh() }
        }
    }

    func chooseCommand(role: String) {
        let p = NSOpenPanel(); p.message = "An executable that reads one JSON request on stdin and writes one JSON answer on stdout"
        guard p.runModal() == .OK, let u = p.url else { return }
        setSlot(role: role, kind: "command", value: u.path)
    }

    func chooseHosted(role: String) {
        let a = NSAlert(); a.messageText = "Hosted model for \(role)"
        a.informativeText = "provider:model, with its key in the Keychain under the provider's name (e.g. anthropic:claude-haiku-4-5). Refused for a role that sees restricted or confidential data."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24)); a.accessoryView = f
        a.addButton(withTitle: "Use"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn, !f.stringValue.isEmpty else { return }
        setSlot(role: role, kind: "hosted", value: f.stringValue)
    }

    func chooseLocalFile(role: String) {
        let p = NSOpenPanel(); p.message = "A model file (GGUF runs with llama-server)"
        guard p.runModal() == .OK, let u = p.url else { return }
        setSlot(role: role, kind: "local-file", value: u.path)
    }
}

extension StudioCenter {
    /// The target's words in the header: "Emulator · 127.0.0.1:8115" or "Acme Lab · this Mac".
    static func targetLabel(_ s: StudioSystem) -> String {
        let host = s.baseURL.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: "")
        return s.isEmulator ? "Emulator · \(host)" : "\(s.name) · \(s.placement)"
    }
    /// Evidence on the emulator reads LIVE · EMULATOR (D15).
    var isEmulator: Bool { system.isEmulator }

    /// The emulator is always the first target; it becomes the selected one unless a connected system was chosen.
    func useEmulator(port: Int) {
        let e = StudioSystem.emulator(port: port, project: ProjectCenter.shared.current.name)
        systems.removeAll { $0.id == e.id }
        systems.insert(e, at: 0)
        // The emulator is the default target (E3); a connected system you picked stays picked.
        let chosen = UserDefaults.standard.string(forKey: "studio.target")
        if chosen == nil || chosen == e.id || !systems.contains(where: { $0.id == chosen }) { systemId = e.id } else { refresh() }
    }
}
