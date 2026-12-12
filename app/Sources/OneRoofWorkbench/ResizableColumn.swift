import SwiftUI
import AppKit
import OneRoofCore

/// LAB-3097…3101 · a side column whose edge a person drags to resize it (the owner, 2026-12-11: "I cannot drag a
/// divider to increase the size" in Factory, Agents and the other places). The width is kept per column
/// (`PaneWidth.storeKey`) in `ResizableColumn.store`; a double-click on the edge goes back to the preferred width.
/// The grab strip is 9 pt wide over the 1 pt line, with the resize cursor; VoiceOver adjusts it 20 pt a step.
public enum ResizableColumn {
    /// Where widths are kept: the app sets its preferences store at launch (a self-test's own suite in a test run).
    nonisolated(unsafe) public static var store: UserDefaults = .standard
}

public extension View {
    /// This view as a column `pane` wide, resizable from its `edge` (`.trailing`: the right side, for a column on the
    /// left; `.leading`: the left side, for a column on the right). The 1 pt separator line is drawn on that edge.
    func resizableColumn(_ pane: PaneWidth, edge: HorizontalEdge, line: Color? = nil) -> some View {
        modifier(ResizableColumnModifier(pane: pane, edge: edge, line: line))
    }
}

struct ResizableColumnModifier: ViewModifier {
    let pane: PaneWidth
    let edge: HorizontalEdge
    let line: Color?
    @State private var width: Double?
    @State private var dragFrom: Double?
    @State private var hovering = false

    private var current: Double { width ?? pane.width(saved: ResizableColumn.store.object(forKey: pane.storeKey) as? Double) }

    func body(content: Content) -> some View {
        content
            .frame(width: CGFloat(current))
            .overlay(alignment: edge == .trailing ? .trailing : .leading) { handle }
            .zIndex(1)   // the grab strip reaches over the neighbour's first points
    }

    private func set(_ w: Double, save: Bool) {
        width = w
        if save { ResizableColumn.store.set(w, forKey: pane.storeKey) }
    }

    private var handle: some View {
        ZStack {
            if let line { Rectangle().fill(line).frame(width: 1) }
            Color.clear.frame(width: 9).contentShape(Rectangle())
        }
        .frame(width: 9)
        .offset(x: edge == .trailing ? 4.5 : -4.5)
        .onHover { inside in
            guard inside != hovering else { return }
            hovering = inside
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hovering { NSCursor.pop(); hovering = false } }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { v in
                let from = dragFrom ?? current
                if dragFrom == nil { dragFrom = from }
                set(pane.dragged(from: from, delta: Double(v.translation.width), trailing: edge == .trailing), save: false)
            }
            .onEnded { _ in dragFrom = nil; set(current, save: true) })
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            width = pane.preferred; ResizableColumn.store.removeObject(forKey: pane.storeKey)
        })
        .accessibilityElement()
        .accessibilityLabel("Resize column")
        .accessibilityValue("\(Int(current)) points")
        .accessibilityIdentifier("pane.resize." + pane.key)
        .accessibilityAdjustableAction { dir in set(pane.stepped(from: current, up: dir == .increment), save: true) }
        .help("Drag to resize · double-click for the usual width")
    }
}
