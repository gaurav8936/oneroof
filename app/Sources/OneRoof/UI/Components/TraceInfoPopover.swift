import AppKit
import SwiftUI
import OneRoofCore

/// ONR-151 · the "More information" button: a small info icon that opens the IDs of one lead or crew member
/// (project, session/thread, turn/trace, run, parent run, dotted order, runtime, the agent's own session) with copy buttons.
struct TraceInfoButton: View {
    @Environment(\.theme) private var t
    let info: () -> TraceInfo
    var size: CGFloat = 11
    @State private var shown = false
    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: size, weight: .semibold)).foregroundStyle(t.text3.color)
                .frame(width: size + 6, height: size + 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("More information: the IDs for debugging")
        .accessibilityLabel("More information")
        .popover(isPresented: $shown, arrowEdge: .trailing) { TraceInfoPopover(info: info()) }
    }
}

struct TraceInfoPopover: View {
    @Environment(\.theme) private var t
    let info: TraceInfo
    @State private var copied: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(info.title).ui(12.5, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                Spacer(minLength: 12)
                Button(copied == "*" ? "Copied" : "Copy all") { copy(info.text, "*") }.controlSize(.small)
            }
            Divider()
            ForEach(info.lines) { l in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l.label).ui(10.5, .semibold).foregroundStyle(t.text2.color)
                        Text(l.value).ui(11, mono: true).foregroundStyle(t.text.color).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(l.meaning).ui(10).foregroundStyle(t.text3.color)
                    }
                    Spacer(minLength: 8)
                    Button { copy(l.value, l.label) } label: {
                        Image(systemName: copied == l.label ? "checkmark" : "doc.on.doc").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(t.text2.color).frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Copy \(l.label)").accessibilityLabel("Copy \(l.label)")
                }
            }
        }
        .padding(12)
        .frame(width: 400)
        .background(t.surface.color)
    }
    private func copy(_ s: String, _ key: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string); copied = key
    }
}
