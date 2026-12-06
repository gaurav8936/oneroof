import SwiftUI
import AppKit
import OneRoofCore

// LAB-2654 · V2 F9 batch 4 · Copy and paste on the canvas: ⌘C copies the selected blocks as YAML text (the general
// pasteboard, so it pastes into another workbench, a pull-request comment or a chat), ⌘V reads YAML from the pasteboard
// (a whole comment is fine: the block set is found inside it) and pastes it as ONE undo step, re-prefixed when an id
// clashes. While a text field or the YAML view has the keyboard, ⌘C / ⌘V stay that field's own.

public extension WorkbenchModel {
    /// The selected blocks as YAML text, also put on `pasteboard` (nil: not on any pasteboard). nil when nothing is selected.
    @discardableResult
    func copySelection(to pasteboard: NSPasteboard? = .general) -> String? {
        guard let clip = BlockClipboard.copy(selection.blockIds, from: graph, layout: layout) else {
            message = "Select blocks to copy"; messageIsWarning = false
            return nil
        }
        let text = clip.yaml
        if let pb = pasteboard { pb.clearContents(); pb.setString(text, forType: .string) }
        let n = clip.blocks.count
        message = "Copied \(n == 1 ? clip.blocks[0].label : "\(n) blocks") as YAML · paste into a workbench or a comment"; messageIsWarning = false
        announce(message ?? "")
        return text
    }

    /// Pastes the block set in `text` (YAML, or a comment holding it) with its top-left corner at `at` (default: just
    /// below the graph when that is in view, else the middle of the view). Selects what it pasted.
    @discardableResult
    func paste(_ text: String, at: GraphPoint? = nil) -> [BlockID] {
        let clip: BlockClipboard
        do { clip = try BlockClipboard.read(text) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsWarning = true
            announce(message ?? "")
            return []
        }
        let v = visibleRect, b = scene.bounds
        let origin = at ?? (v.contains(CanvasPoint(b.x, b.maxY + 48)) && !graph.blocks.isEmpty ? GraphPoint(x: b.x, y: b.maxY + 48) : GraphPoint(x: v.mid.x - 150, y: v.mid.y - 60))
        do {
            let r = try editor.paste(clip, at: origin)
            selection = .of(Set(r.ids))
            let n = r.ids.count
            message = "Pasted \(n == 1 ? "1 block" : "\(n) blocks")" + (r.prefix.map { " as \($0)… (the ids were taken)" } ?? "") + " · ⌘Z undoes it"
            messageIsWarning = r.prefix != nil
            announce(message ?? "")
            return r.ids
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsWarning = true
            return []
        }
    }

    /// ⌘V: pastes the general pasteboard's text.
    @discardableResult
    func pasteFromPasteboard(_ pasteboard: NSPasteboard = .general) -> [BlockID] {
        guard let s = pasteboard.string(forType: .string) else { message = "Nothing to paste"; messageIsWarning = false; return [] }
        return paste(s)
    }
}

/// ⌘C / ⌘V for the canvas, as hidden key-equivalent buttons (like `WorkbenchShortcuts`). A text field that has the
/// keyboard keeps its own copy and paste: the action is sent on to it.
struct ClipboardShortcuts: View {
    @Bindable var model: WorkbenchModel
    var body: some View {
        ZStack {
            if model.viewMode == .graph {
                Button("Copy blocks") {
                    if Self.textHasFocus { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) } else { model.copySelection() }
                }.keyboardShortcut("c", modifiers: .command)
                Button("Paste blocks") {
                    if Self.textHasFocus { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) } else { model.pasteFromPasteboard() }
                }.keyboardShortcut("v", modifiers: .command)
            }
        }
        .buttonStyle(.plain).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }

    static var textHasFocus: Bool { NSApp.keyWindow?.firstResponder is NSText }
}
