import ActivityKit
import Foundation

// LAB-2660 · Starts the Live Activity while anything is working or needs you; its push token goes to the Mac, which
// keeps it updated (and ends it after a quiet minute). In front, the app updates it directly from the list.
@MainActor
enum RoofLiveActivity {
    private static var tokenTask: Task<Void, Never>?

    static func sync(_ sessions: [RemoteSession], mac: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let agents = sessions.filter { !$0.shell && !$0.exited }
        let needs = agents.filter(\.wantsYou)
        let working = agents.filter { $0.status == "working" && !$0.wantsYou }
        let state = RoofActivityAttributes.ContentState(
            needs: needs.count, working: working.count,
            top: needs.prefix(2).map { .init(id: $0.id, name: $0.displayName, seat: $0.badge?.mono ?? $0.seat, caption: $0.caption) })
        let current = Activity<RoofActivityAttributes>.activities.first
        if needs.isEmpty && working.isEmpty {
            if let current { Task { await current.end(.init(state: state, staleDate: nil), dismissalPolicy: .after(.now + 60)) } }
            return
        }
        if let current {
            if current.content.state != state { Task { await current.update(.init(state: state, staleDate: nil)) } }
            return
        }
        do {
            // With the push capability the Mac keeps it fresh; without it (a build signed without push) the app updates it.
            let a: Activity<RoofActivityAttributes>
            do {
                a = try Activity.request(attributes: RoofActivityAttributes(mac: mac), content: .init(state: state, staleDate: nil), pushType: .token)
            } catch {
                a = try Activity.request(attributes: RoofActivityAttributes(mac: mac), content: .init(state: state, staleDate: nil), pushType: nil)
            }
            tokenTask?.cancel()
            tokenTask = Task {
                for await t in a.pushTokenUpdates {
                    Push.shared.liveActivityToken = t.map { String(format: "%02x", $0) }.joined()
                    await Push.shared.registerWithMacs()
                }
            }
        } catch {
            Push.shared.lastError = "Live Activity: \(error.localizedDescription)"
        }
    }
}
