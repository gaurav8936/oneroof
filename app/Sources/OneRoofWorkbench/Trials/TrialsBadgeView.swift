import SwiftUI
import OneRoofCore

// LAB-2713 · Trials T3d · The header badge's look (design 08_trials § 4): a pill next to "Running on", `Trials 12/12 ·
// 40 s ago`, green / amber "changed" / red / grey "stale", that links to the run. The reading is `TrialBadgeReader`
// (OneRoofCore): it never runs anything. Colours are theme tokens only.

public struct TrialsBadgeView: View {
    let badge: TrialBadge
    var interactive: Bool
    var action: () -> Void
    @Environment(\.wbTheme) private var t

    public init(badge: TrialBadge, interactive: Bool = true, action: @escaping () -> Void = {}) {
        self.badge = badge; self.interactive = interactive; self.action = action
    }

    public var body: some View {
        let (fill, ink, dot) = colours
        let label = HStack(spacing: 6) {
            Circle().fill(dot.color).frame(width: 7, height: 7)
            Text(badge.text).wbFont(11.5, .semibold).foregroundStyle(ink.color).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(fill.color, in: Capsule())
        .fixedSize()
        Group {
            if interactive {
                Button(action: action) { label }.buttonStyle(.plain)
                    .disabled(badge.run == nil)
            } else { label }
        }
        .help(badge.help)
        .accessibilityLabel(badge.text)
        .accessibilityHint(badge.run.map { "Opens trial run \($0)" } ?? "No trial run yet")
        .accessibilityIdentifier("header.trialsBadge")
    }

    var colours: (RGB, RGB, RGB) {
        switch badge.tone {
        case .green: return (t.diffAddFill, t.diffAddText, t.diffAddText)
        case .amber: return (t.mockFill, t.mockInk, t.mockInk)
        case .red: return (t.diffDelFill, t.diffDelText, t.diffDelText)
        case .grey, .none: return (t.control, t.text2, t.text3)
        }
    }
}

/// Keeps one project's badge fresh: reads every `interval` seconds (cheap: a folder listing, the run file only when a new
/// run appears, file dates for staleness). The app shares one per project.
@Observable
public final class TrialsBadgeModel {
    public private(set) var badge: TrialBadge = .none
    @ObservationIgnored let reader: TrialBadgeReader
    @ObservationIgnored var timer: Timer?
    public let interval: TimeInterval

    public init(root: String, base: String = RunStore.defaultBase, interval: TimeInterval = 2) {
        reader = TrialBadgeReader(root: root, base: base)
        self.interval = interval
    }

    public var root: String { reader.root }
    public var lastReadMs: Double { reader.lastReadMs }

    public func refresh(now: Date = Date()) {
        let b = reader.read(now: now)
        if b != badge { badge = b }
    }

    public func start() {
        guard timer == nil else { return }
        refresh()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = interval / 2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func stop() { timer?.invalidate(); timer = nil }
    deinit { timer?.invalidate() }
}
