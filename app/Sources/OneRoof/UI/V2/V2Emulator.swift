import SwiftUI
import OneRoofCore

// 2.0.16 · E2 · the Emulator place (design reference § 8.7): what is loaded, what runs for real and what replays,
// the system, the dataset, endpoints and mocks, a case step by step, and the capabilities the project exercises.

struct V2EmulatorPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("LEARN · A WHOLE SYSTEM, RUNNING ON THIS MAC").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
                Text("Emulator").ui(TypeScale.title, .bold).foregroundStyle(t.text.color)
                Text("How does a whole agent system work, piece by piece?").ui(22, .bold).foregroundStyle(t.text.color)
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.window.color)
    }
}
