import SwiftUI
import OneRoofCore

/// ONR-67 (owner 12-15) · While a session's adversarial review runs, the session is ON HOLD: this bar sits above its
/// terminal with each reviewer's state and what the owner can do. The coder was told in its opening message to end
/// its turn and wait for the result; nothing here types into it.
struct ReviewHoldBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    @Environment(\.theme) private var t
    static let height: CGFloat = 58

    /// The selected session when its review is running (the bar shows only then).
    static func holding(_ model: AppModel, _ win: WindowState) -> BoardItem? {
        guard let id = win.selectedId, let item = model.item(id), let o = item.session.orchestration,
              ReviewHold.showsBar(sessionViewShown: V2SessionTabs.shows(centre: win.centre, viewerPath: win.viewerPath),
                                  enabled: o.adversarialReviewEnabled, phase: o.reviewPhase) else { return nil }
        return item
    }

    var body: some View {
        if let item = Self.holding(model, win), let o = item.session.orchestration {
            let p = ReviewHold.progress(o)
            TimelineView(.periodic(from: .now, by: 5)) { ctx in
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "pause.circle.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(t.needsText.color)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("On hold: waiting for the adversarial review · \(p.done) of \(p.total) done")
                            .ui(12.5, .bold).foregroundStyle(t.text.color)
                        HStack(spacing: 10) {
                            ForEach(o.activeReviewers) { r in
                                Text(line(r, o, now: ctx.date)).ui(11.5).foregroundStyle(t.text2.color).lineLimit(1)
                            }
                            Text("· limit \(Int(ReviewHold.limit(o) / 60)) min").ui(11.5).foregroundStyle(t.text3.color)
                        }
                    }
                    Spacer(minLength: 8)
                    RoofButton("Go on with the verdicts in hand") { model.goOnWithVerdictsInHand(item) }
                        .help("Stop waiting for reviewers still at work: findings already in still go to the agent")
                    RoofButton("Stop reviews") { model.stopAdversarialReview(item) }
                }
                .padding(.horizontal, 14)
                .frame(height: Self.height)
                .background(t.needsText.color.opacity(0.10))
                .overlay(alignment: .bottom) { Rectangle().fill(t.needsText.color.opacity(0.6)).frame(height: 2) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("On hold: waiting for the adversarial review, \(p.done) of \(p.total) done")
            }
        }
    }

    private func line(_ r: ReviewerVerdict, _ o: SessionOrchestration, now: Date) -> String {
        switch ReviewHold.state(of: r.sessionId ?? "", in: o, now: now) {
        case .working(let s): return "\(r.agent.displayName): reviewing \(ReviewHold.elapsedLabel(s))"
        case .pass: return "\(r.agent.displayName): PASS"
        case .findings(let n): return "\(r.agent.displayName): FINDINGS · \(n)"
        case .notAnswered: return "\(r.agent.displayName): no answer"
        case .idle: return r.agent.displayName
        }
    }
}
