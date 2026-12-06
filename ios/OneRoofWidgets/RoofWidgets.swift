import ActivityKit
import SwiftUI
import WidgetKit

// LAB-2660 · "2 need you · 5 working" on the Lock Screen and in the Dynamic Island, kept fresh by pushes the Mac
// sends itself (no server of ours). A tap opens the session that needs you, or the list.

@main
struct RoofWidgets: WidgetBundle {
    var body: some Widget { RoofLiveActivity() }
}

struct RoofLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RoofActivityAttributes.self) { ctx in
            LockScreenView(state: ctx.state, mac: ctx.attributes.mac)
                .activityBackgroundTint(Color(red: 0x1d / 255, green: 0x1f / 255, blue: 0x21 / 255))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(url(ctx.state))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(ctx.state.needs)", systemImage: "exclamationmark.bubble.fill").foregroundStyle(.orange).font(.title3.bold())
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Label("\(ctx.state.working)", systemImage: "gearshape.2.fill").foregroundStyle(.teal).font(.title3.bold())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(ctx.state.top, id: \.id) { r in
                            Text("\(r.name)\(r.caption.map { " · \($0)" } ?? "")").font(.caption).lineLimit(1)
                        }
                        if ctx.state.top.isEmpty { Text("Nothing needs you.").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } compactLeading: {
                Label("\(ctx.state.needs)", systemImage: "exclamationmark.bubble.fill").foregroundStyle(ctx.state.needs > 0 ? .orange : .gray)
                    .labelStyle(.titleAndIcon).font(.caption.bold())
            } compactTrailing: {
                Text("\(ctx.state.working)").foregroundStyle(.teal).font(.caption.bold())
            } minimal: {
                Text("\(ctx.state.needs > 0 ? ctx.state.needs : ctx.state.working)").foregroundStyle(ctx.state.needs > 0 ? .orange : .teal)
            }
            .widgetURL(url(ctx.state))
        }
    }

    private func url(_ s: RoofActivityAttributes.ContentState) -> URL? {
        if let first = s.top.first { return URL(string: "oneroof://session/\(first.id)") }
        return URL(string: "oneroof://sessions")
    }
}

struct LockScreenView: View {
    let state: RoofActivityAttributes.ContentState
    let mac: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Label("\(state.needs) need you", systemImage: "exclamationmark.bubble.fill")
                    .foregroundStyle(state.needs > 0 ? .orange : .gray)
                Label("\(state.working) working", systemImage: "gearshape.2.fill").foregroundStyle(.teal)
                Spacer()
                Text(mac).font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            .font(.callout.bold())
            ForEach(state.top, id: \.id) { r in
                HStack(spacing: 6) {
                    if let s = r.seat { Text(s).font(.caption2.monospaced()).padding(.horizontal, 4).background(.white.opacity(0.15), in: Capsule()) }
                    Text(r.name).font(.caption.bold()).lineLimit(1)
                    if let c = r.caption { Text(c).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                }
                .foregroundStyle(.white)
            }
        }
        .padding(14)
    }
}
