import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

/// LAB-2592 · V2 F1 part 1 · A developer-only window that shows the workbench on Acme 2015's docket recipe, loaded
/// through `RecipeCodec`. Normal users never see it: the menu item exists only when `ONEROOF_DEV_WORKBENCH=1` is set or
/// `defaults write io.github.gaurav8936.oneroof dev.workbenchPreview -bool YES`. The Factory's Build mode takes the
/// workbench over at F3; nothing here saves.
@MainActor
enum WorkbenchPreviewWindow {
    static var enabled: Bool {
        ProcessInfo.processInfo.environment["ONEROOF_DEV_WORKBENCH"] == "1" || UserDefaults.standard.bool(forKey: "dev.workbenchPreview")
    }

    private static var window: NSWindow?
    /// Hands the workbench's undo stack to the window, so Edit › Undo / Redo (and their action names) work on the canvas.
    private static var undoBridge: WorkbenchUndoBridge?

    /// Adds "Workbench Preview (F1)" to the Window menu, only when enabled.
    static func install(in menu: NSMenu?) {
        guard enabled, let menu else { return }
        let host = menu.items.first { $0.submenu?.title == "Window" }?.submenu ?? menu.items.last?.submenu
        guard let host, !host.items.contains(where: { $0.title == "Workbench Preview (F1)" }) else { return }
        host.addItem(.separator())
        let item = NSMenuItem(title: "Workbench Preview (F1)", action: #selector(Target.open(_:)), keyEquivalent: "")
        item.target = Target.shared
        host.addItem(item)
    }

    final class Target: NSObject {
        static let shared = Target()
        @objc func open(_ sender: Any?) { MainActor.assumeIsolated { WorkbenchPreviewWindow.show() } }
    }

    static func referencePath() -> String? {
        if let p = ProcessInfo.processInfo.environment["ONEROOF_REFERENCE_DIR"] { return p }
        return SystemProjectChecks.bundledReference()
    }

    static func show() {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        guard let ref = referencePath() else { NSSound.beep(); return }
        let model: WorkbenchModel
        do { model = try WorkbenchPreview.acmeDocket(reference: ref) } catch { NSSound.beep(); return }
        // V2 F9: History, parts and ⇧⌘K read the reference project (nothing is saved by the preview's canvas).
        model.versions.projectRoot = URL(fileURLWithPath: ref)
        model.versions.recipeURL = URL(fileURLWithPath: ref).appendingPathComponent(WorkbenchPreview.recipe)
        let theme: ThemeName = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .midnight : .daylight
        let host = NSHostingView(rootView: WorkbenchView(model: model, theme: theme))
        host.sizingOptions = []
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Workbench Preview · F1"
        let bridge = WorkbenchUndoBridge(model: model)
        w.delegate = bridge
        undoBridge = bridge
        w.contentView = host
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
        DispatchQueue.main.async { model.fit() }
    }
}
