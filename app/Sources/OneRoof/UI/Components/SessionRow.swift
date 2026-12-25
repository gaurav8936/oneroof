import AppKit
import SwiftUI
import OneRoofCore

/// What a session row shows, computed once by the model so rows stay cheap to draw (60 sessions × 6 windows).
struct RowData: Equatable, Identifiable {
    var id: String
    var name: String
    var mark: SeatMark   // LAB-1999: account-aware (X2, G3)
    var status: SessionStatus
    var caption: LiveCaption
    /// "Claude1" and "main +3 −1" (the account never truncates; the branch does).
    var account: String
    var meta: String
    var stickers: [Sticker]
    var age: String
    var unread: Bool
    var pinned: Bool
    var scheduled: String?
    var tint: Pastel?
    /// The session's own emoji (v0.1), shown before the name.
    var icon: String?
    var busy: Bool
    var ticket: String?
    var workstream: String?
    /// "3 files changed since the last commit (⌥⌘R to review)" or "Branch, nothing uncommitted".
    var branchHelp: String?
}

extension AppModel {
    func rowData(_ i: BoardItem, now: Date = Date()) -> RowData {
        var meta: [String] = []
        var help: String?
        if let st = repoStats[i.session.repoPath] {
            var b = st.branch
            if st.added > 0 || st.removed > 0 { b += " +\(st.added) −\(st.removed)" }
            else if st.files > 0 { b += " \(st.files) new" }
            meta.append(b)
            help = st.files > 0 ? "\(st.files) files changed since the last commit (⌥⌘R to review)" : "Branch, nothing uncommitted"
        } else {
            meta.append(i.repoLabel)
        }
        return RowData(id: i.id, name: i.session.name, mark: SeatMark(agent: i.session.agent, account: i.account ?? i.session.account), status: i.status,
                       caption: caption(for: i), account: i.account ?? i.session.agent.displayName, meta: meta.joined(separator: " · "),
                       stickers: Sticker.forSession(i.session, status: i.status).filter { $0.id != "dnu" && !($0.id == "next" && i.status == .next)
                           // ONR-66: a reviewer row says REVIEWER in its own tag; its "review"/"adversarial" stickers repeat it.
                           && !(ReviewFold.isReview(i.session) && ["review", "adversarial"].contains($0.id)) },
                       age: ageText(lastActiveDate(i), now: now), unread: isUnread(i), pinned: i.session.pinned,
                       scheduled: scheduleLabel(i), tint: settings.tintRows ? Pastel.named(i.session.color) : nil,
                       icon: i.session.icon, busy: busy.contains(i.id), ticket: i.session.ticketChip, workstream: i.session.workstream,
                       branchHelp: help)
    }
}

/// The session row (COMPONENTS SessionRow): full (Sessions panel), compact (Overview cards) or rail (folded panel).
struct SessionRow: View {
    @Environment(\.theme) private var t
    enum Density { case full, compact, rail }
    let row: RowData
    var density: Density = .full
    var selected = false
    var ring: RGB?
    var onRename: ((String) -> Void)?
    /// The row's ✕ (LAB-460), shown on hover or when selected: close a live session (asks first) or remove a stopped one.
    var onClose: (() -> Void)?
    var closeHelp = "Close"
    /// ONR-66: an extra line inside the card, under everything else (the parent's "▾ 2 reviewers" pill).
    var footer: AnyView? = nil
    /// ONR-151: the "More information" button (the IDs for debugging).
    var info: (() -> TraceInfo)? = nil
    @State private var editing = false
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast

    private var dimmed: Bool { row.status == .exited && !hovering && !selected }
    @State private var draft = ""

    var body: some View {
        Group {
            switch density {
            case .full: full   // dims its own parts (LAB-3085: the stickers stay readable)
            case .compact: compact.modifier(ExitedDim(on: dimmed, contrast: contrast))
            case .rail: AgentBadge(row.mark, size: 32, status: row.status, ring: ring).padding(6).modifier(ExitedDim(on: dimmed, contrast: contrast))
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .hoverHighlight(radius: Radius.row, selected: selected)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
            .fill(row.tint.map { t.sticker($0).fill.color } ?? .clear))
        // The session on screen stands out (LAB-240: a light fill alone was hard to find): accent outline and a bar
        // down the left edge.
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Radius.row, style: .continuous).strokeBorder(t.accent.color, lineWidth: 2)
            }
        }
        .overlay(alignment: .leading) {
            if selected {
                Capsule().fill(t.accent.color).frame(width: 4).padding(.vertical, 8).offset(x: -2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.name), \(StatusPalette.label(row.status)), \(row.caption.text)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: closeHelp) { onClose?() }
    }

    private var full: some View {
        HStack(alignment: .top, spacing: 10) {
            AgentBadge(row.mark, size: 30, status: row.status, ring: ring).modifier(ExitedDim(on: dimmed, contrast: contrast))
            VStack(alignment: .leading, spacing: 2) {
                Group {
                HStack(spacing: 6) {
                    if editing {
                        InlineRenameField(
                            text: $draft,
                            textColor: NSColor(t.text.color),
                            caretColor: NSColor(t.accent.color),
                            onCommit: { val in
                                editing = false
                                let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty { onRename?(trimmed) }
                            },
                            onCancel: { editing = false }
                        )
                        .frame(height: 22)
                        .padding(.horizontal, 5)
                        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(t.accent.color, lineWidth: 1.5))
                    } else {
                        if let e = row.icon { Text(e).ui(12) }
                        Text(row.name).ui(TypeScale.row, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                            .onTapGesture(count: 2) { guard onRename != nil else { return }; draft = row.name; editing = true }
                    }
                    if row.pinned { Text("●").ui(7).foregroundStyle(t.text3.color).accessibilityLabel("pinned") }
                    if row.unread { Circle().fill(t.accent.color).frame(width: 6, height: 6).accessibilityLabel("unread") }
                    Spacer(minLength: 4)
                    if row.busy { ProgressView().controlSize(.mini) }
                    if let s = row.scheduled { StatusPill(status: row.status, scheduled: s) }
                    else if [.next, .planned, .doNotUse].contains(row.status) { StatusPill(status: row.status) }
                    Text(row.age).ui(11).foregroundStyle(t.text3.color)
                    if let info { TraceInfoButton(info: info, size: 10) }
                    if let onClose {
                        let show = hovering || selected
                        Button(action: onClose) {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(t.text2.color)
                                .frame(width: 16, height: 16).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(closeHelp)
                        .opacity(show ? 1 : 0)
                        .allowsHitTesting(show)
                        .accessibilityHidden(true)
                    }
                }
                CaptionLine(caption: row.caption)
                HStack(spacing: 6) {
                    (Text(row.account).fontWeight(.semibold) + Text(" · " + row.meta))
                        .ui(10.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.tail)
                        .layoutPriority(1)
                        .help(row.branchHelp ?? "")
                }
                }
                // LAB-461: an exited session reads as stopped: no colour, faded, until it is pointed at or selected.
                .modifier(ExitedDim(on: dimmed, contrast: contrast))
                // LAB-2491: stickers on their own line, twice the size and in bold colours, so they read at a glance.
                if !row.stickers.isEmpty {
                    HStack(spacing: 5) {
                        // LAB-3085 (owner 2026-12-11): 13 pt read oversized and soft; the row's own scale, crisp.
                        ForEach(row.stickers.prefix(3)) { StickerTag(sticker: $0, size: StickerTag.rowSize, bold: true).help($0.meaning) }
                        if row.stickers.count > 3 { Text("+\(row.stickers.count - 3)").ui(StickerTag.rowSize, .semibold).foregroundStyle(t.text2.color) }
                    }
                    .padding(.top, 2)
                    .opacity(dimmed ? 0.8 : 1)   // LAB-3085: an exited row's stickers keep their colour, a little faded
                }
                if row.ticket != nil || row.workstream != nil {
                    HStack(spacing: 5) {
                        if let tk = row.ticket { RowChip(text: tk, strong: true) }
                        if let ws = row.workstream { RowChip(text: ws, strong: false) }
                    }
                    .opacity(dimmed ? 0.8 : 1)
                }
                if let footer { footer.padding(.top, 3) }
            }
        }
        .padding(.vertical, 7).padding(.horizontal, 8)
    }

    private var compact: some View {
        HStack(alignment: .top, spacing: 8) {
            AgentBadge(row.mark, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.name).ui(TypeScale.small, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                    Spacer(minLength: 4)
                    StatusPill(status: row.status, scheduled: row.scheduled)
                }
                CaptionLine(caption: row.caption, size: 11.5)
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 10)
    }
}

/// Ticket and workstream chips on a row (v0.1): ticket filled, workstream outlined in the accent.
struct RowChip: View {
    @Environment(\.theme) private var t
    let text: String
    let strong: Bool
    var body: some View {
        // LAB-3085: the project code read hazy (accent text on a faint outline in the dark looks); body text on a light
        // accent fill with a firm outline, so it is sharp and high-contrast in every look.
        Text(text).ui(10, strong ? .bold : .semibold, mono: true)
            .foregroundStyle(strong ? t.text.color : t.text2.color)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(strong ? t.text.color.opacity(0.08) : t.accent.color.opacity(t.isDark ? 0.18 : 0.10)))
            .overlay { if !strong { Capsule().strokeBorder(t.accent.color.opacity(0.7), lineWidth: 1) } }
            .lineLimit(1).fixedSize()
    }
}

/// LAB-461 · an exited session reads as stopped: no colour, faded (LAB-3085: 0.55 was too faint; the row's stickers and
/// chips are left out of it, so they stay readable).
struct ExitedDim: ViewModifier {
    let on: Bool
    let contrast: ColorSchemeContrast
    func body(content: Content) -> some View {
        content.saturation(on ? 0 : 1).opacity(on ? (contrast == .increased ? 0.85 : 0.7) : 1)
    }
}

/// LAB-3133 · High-contrast inline session rename field: automatically focuses, selects text, and forces a visible
/// insertion caret (`insertionPointColor`) in both light and dark sidebar themes.
struct InlineRenameField: NSViewRepresentable {
    @Binding var text: String
    let textColor: NSColor
    let caretColor: NSColor
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> RenameNSTextField {
        let f = RenameNSTextField(string: text)
        f.caretColor = caretColor
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = NSFont.systemFont(ofSize: TypeScale.row, weight: .semibold)
        f.textColor = textColor
        f.lineBreakMode = .byTruncatingTail
        f.usesSingleLineMode = true
        f.delegate = context.coordinator
        DispatchQueue.main.async {
            guard let w = f.window else { return }
            w.makeFirstResponder(f)
            if let editor = f.currentEditor() as? NSTextView {
                editor.insertionPointColor = caretColor
                // ONR-150: caret at the end, nothing selected. A selection hides the caret (owner: "impossible to
                // know where you are"); ⌘A still selects all.
                editor.setSelectedRange(NSRange(location: (f.stringValue as NSString).length, length: 0))
            }
        }
        return f
    }

    func updateNSView(_ f: RenameNSTextField, context: Context) {
        f.caretColor = caretColor
        f.textColor = textColor
        if f.currentEditor() == nil, f.stringValue != text {
            f.stringValue = text
        }
        if let editor = f.currentEditor() as? NSTextView {
            editor.insertionPointColor = caretColor
        }
    }

    final class RenameNSTextField: NSTextField {
        var caretColor: NSColor = .controlAccentColor
        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok, let editor = currentEditor() as? NSTextView {
                editor.insertionPointColor = caretColor
            }
            return ok
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineRenameField
        var finished = false
        init(_ parent: InlineRenameField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            if let f = obj.object as? NSTextField {
                parent.text = f.stringValue
                if let editor = f.currentEditor() as? NSTextView {
                    editor.insertionPointColor = parent.caretColor
                }
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            textView.insertionPointColor = parent.caretColor
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                finished = true
                parent.onCommit(control.stringValue)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                finished = true
                parent.onCancel()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard !finished, let f = obj.object as? NSTextField else { return }
            finished = true
            parent.onCommit(f.stringValue)
        }
    }
}

/// LAB-3133 · Shared modal Rename session dialog with guaranteed first-responder focus and high-contrast insertion caret.
enum SessionRenameDialog {
    @MainActor
    static func run(currentName: String) -> String? {
        let a = NSAlert()
        a.messageText = "Rename session"
        let f = InlineRenameField.RenameNSTextField(string: currentName)
        f.caretColor = .controlAccentColor
        f.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        f.isBezeled = true
        f.bezelStyle = .roundedBezel
        f.isEditable = true
        f.isSelectable = true
        a.accessoryView = f
        a.addButton(withTitle: "Rename")
        a.addButton(withTitle: "Cancel")
        a.layout()
        a.window.initialFirstResponder = f
        // ONR-150: after the modal window is on screen, focus the field with a visible caret at the end of the name
        // and nothing selected (a selection hides the caret). Runs in the modal run loop mode so it fires.
        RunLoop.main.perform(inModes: [.modalPanel, .common]) {
            a.window.makeFirstResponder(f)
            SessionRenameDialog.placeCaretAtEnd(f)
        }
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return f.stringValue
    }

    /// ONR-150: the caret is visible (accent colour) at the end of the text, with no selection.
    @MainActor
    static func placeCaretAtEnd(_ f: NSTextField) {
        guard let editor = f.currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = .controlAccentColor
        editor.setSelectedRange(NSRange(location: (f.stringValue as NSString).length, length: 0))
        editor.updateInsertionPointStateAndRestartTimer(true)
    }
}
