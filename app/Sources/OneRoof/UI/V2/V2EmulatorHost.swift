import Foundation
import OneRoofCore

/// The app's one door to OneRoofCore's emulator engine (E1): start it for a project folder, stop it.
enum EmulatorHost {
    static func start(projectPath: String) throws -> Int {
        throw StudioError(status: 0, message: "the emulator engine is not in this build yet")
    }
    static func stop() {}
}

extension StudioSystem {
    /// The emulator as a target (until StudioSystem carries its kind).
    static func emulatorTarget(port: Int) -> StudioSystem {
        StudioSystem(id: "emulator", name: "Emulator", baseURL: "http://127.0.0.1:\(port)", placement: "this Mac (emulator)")
    }
}
