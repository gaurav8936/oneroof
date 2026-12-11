import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// 2.2.0 · LAB-2982 · the Tools place (BUILD, between Intake and Factory: recipes and agents use tools, so tools come
// first; decision docs/decisions/20261210_01_tools-place-and-what-a-tool-is.md).

struct V2ToolsPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var projects = ProjectCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tools").ui(22, .semibold).foregroundStyle(t.text.color)
            Text("Every tool the open project's recipes and agents can call.").ui(13).foregroundStyle(t.text2.color)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(t.window.color)
    }
}
