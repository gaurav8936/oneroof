import ActivityKit
import Foundation

// LAB-2660 · The Live Activity's data, shared by the app and the widget extension. The Mac's bridge pushes
// `content-state` with exactly these keys (needs, working, top[id, name, seat, caption]).
struct RoofActivityAttributes: ActivityAttributes {
    struct Row: Codable, Hashable {
        var id: String
        var name: String
        var seat: String?
        var caption: String?
    }
    struct ContentState: Codable, Hashable {
        var needs: Int
        var working: Int
        var top: [Row]
    }
    var mac: String
}
