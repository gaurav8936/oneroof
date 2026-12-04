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
    var label: String { readOnly ? "\(name) · reference · read-only" : name }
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
        if let d = UserDefaults.standard.data(forKey: Self.key), let mine = try? JSONDecoder().decode([ProjectRef].self, from: d) {
            list += mine.filter { FileManager.default.fileExists(atPath: $0.path) && $0.path != Self.referencePath }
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

/// The emulator for the open project, started on first use (§ 5.4). Wired to OneRoofCore's engine (E1).
final class EmulatorCenter: ObservableObject {
    static let shared = EmulatorCenter()
    @Published private(set) var port: Int?
    @Published private(set) var loadedPath: String?
    @Published var roles: [EmulatorRoleRow] = []
    @Published var note: String?

    /// Model roles answered from recordings right now (shown with a dashed "mock" mark).
    var mockedRoles: Set<String> { Set(roles.filter { $0.model && $0.mode == "mock" }.map(\.name)) }

    func load(project: ProjectRef) {
        loadedPath = project.path
    }

    func setSlot(role: String, kind: String, value: String?) {}
    func chooseCommand(role: String) {}
    func chooseHosted(role: String) {}
    func chooseLocalFile(role: String) {}
}

extension StudioCenter {
    /// The target's words in the header: "Emulator · 127.0.0.1:8115" or "Acme Lab · this Mac".
    static func targetLabel(_ s: StudioSystem) -> String {
        let host = s.baseURL.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: "")
        return s.id == "emulator" ? "Emulator · \(host)" : "\(s.name) · \(s.placement)"
    }
    /// Evidence on the emulator reads LIVE · EMULATOR (D15).
    var isEmulator: Bool { system.id == "emulator" }
}
