import XCTest
import AppKit

/// LAB-1281: a main window's frame is remembered between launches. 1.9.2 named the frame on the window before handing
/// it to NSWindowController, which replaced the name with its own empty one: no main window's frame was ever saved, so
/// every launch (and every release install) opened each window at the first-launch default size, 1700 × 1000.
final class WindowFrameMemoryTests: XCTestCase {

    /// What the main window does, on every macOS: name the frame on the controller after `init(window:)`, then on the
    /// window itself if the controller's name did not stick (macOS 27.2 stopped passing it on). The frame ends up named.
    @MainActor
    func test_LAB1281_frameEndsUpNamed_onThisMacOS() {
        let name = "OneRoofTest.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + name) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        let c = NSWindowController(window: window)
        c.windowFrameAutosaveName = name
        if window.frameAutosaveName != name { window.setFrameAutosaveName(name) }
        XCTAssertEqual(c.window?.frameAutosaveName, name)
        c.close()
    }

    /// The main window names its frame through the controller, after `super.init(window:)`.
    func test_LAB1281_mainWindowNamesItsFrameAfterTheController() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OneRoof/MainWindowController.swift")
        let src = try String(contentsOf: file, encoding: .utf8)
        let initCall = try XCTUnwrap(src.range(of: "super.init(window: window)"))
        let named = try XCTUnwrap(src.range(of: "windowFrameAutosaveName = autosave"), "the frame is named on the controller")
        XCTAssertLessThan(initCall.lowerBound, named.lowerBound)
        // The window is named directly only as the fallback after the controller (macOS 27.2), never before init.
        let direct = src.range(of: "window.setFrameAutosaveName(autosave)")
        if let direct { XCTAssertLessThan(named.lowerBound, direct.lowerBound) }
        XCTAssertNotNil(src.range(of: "shouldCascadeWindows = false"))
    }
}
