import Foundation
import OneRoofCore

/// The app's one door to OneRoofCore's emulator engine (E1): one emulator per open project, on a loopback port.
enum EmulatorHost {
    private static var root: String?

    static func start(projectPath: String) throws -> Int {
        let readOnly = projectPath == ProjectCenter.referencePath
        let project = try SystemProject.load(projectPath, readOnly: readOnly)
        let server = try EmulatorHub.shared.start(project)
        guard let port = server.port else { throw StudioError(status: 0, message: "the emulator did not get a port") }
        root = project.root
        return port
    }

    static func stop() {
        if let r = root { EmulatorHub.shared.stop(r) }
        root = nil
    }
}
