import AppKit
import SwiftUI
import OneRoofCore

// 2.0.16 · E5 · Factory › Recipes: recipe v2 (design reference § 9). Every recipe drawn as its stages, gates and
// transitions (each transition's `says` with the condition code decides on); a recipe opens in an editor over its
// file, checked as you type by the v2 validator; a built-in is saved as a new recipe of your own.

struct RecipeV2Library: View {
    @Environment(\.theme) private var t
    @State private var loaded = RecipesV2.load()
    @State private var open: String?
    @State private var text = ""
    @State private var note: String?

    var body: some View {
        StudioCard(title: "Recipes v2 · stages, transitions decided by code, gates, a lead · \(loaded.recipes.count)") {
            ForEach(loaded.recipes, id: \.id) { r in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(r.name).ui(13, .semibold).foregroundStyle(t.text.color)
                        Text("\(r.kind.rawValue) · v\(r.version)\(r.lead.map { " · lead \($0)" } ?? "")\(r.builtIn ? " · built-in" : "")").ui(11).foregroundStyle(t.text3.color)
                        Spacer()
                        RoofButton(open == r.id ? "Close" : (r.builtIn ? "New from this" : "Edit"), .secondary) { toggle(r) }.fixedSize()
                    }
                    StageChain(recipe: r)
                    if open == r.id { editor(r) }
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.control.color.opacity(0.35)))
            }
            ForEach(loaded.skipped, id: \.self) { Text($0).ui(11.5).foregroundStyle(t.needsText.color) }
        }
    }

    private func toggle(_ r: RecipeV2) {
        if open == r.id { open = nil; return }
        open = r.id; note = nil
        var copy = r
        if r.builtIn { copy.id = r.id + "-mine"; copy.name = r.name + " (mine)"; copy.builtIn = false }
        text = copy.json
    }

    @ViewBuilder private func editor(_ r: RecipeV2) -> some View {
        let parsed = Result { try RecipeV2.parse(text) }
        let problems: [String] = { switch parsed { case .success(let p): return p.problems; case .failure(let e): return ["not a recipe: \(e.localizedDescription)"] } }()
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $text).font(.system(size: 11.5, design: .monospaced)).frame(minHeight: 260)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(t.border.color, lineWidth: 1))
            if problems.isEmpty { Text("✓ the validator finds nothing wrong").ui(11.5).foregroundStyle(t.diffAddText.color) }
            ForEach(problems, id: \.self) { Text("✕ " + $0).ui(11.5).foregroundStyle(t.needsText.color) }
            HStack {
                RoofButton("Save", .primary) {
                    guard case .success(let p) = parsed, p.problems.isEmpty else { return }
                    do { let u = try RecipesV2.save(p); note = "Saved \(u.lastPathComponent)"; loaded = RecipesV2.load(); open = nil }
                    catch { note = error.localizedDescription }
                }.fixedSize().disabled(!problems.isEmpty)
                if let note { Text(note).ui(11.5).foregroundStyle(t.text2.color) }
            }
        }
    }
}

/// A recipe's stages in order, gates marked, and every transition's words (code decides; `says` explains).
struct StageChain: View {
    @Environment(\.theme) private var t
    let recipe: RecipeV2

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FlowRow(spacing: 6) {
                ForEach(Array(recipe.stages.enumerated()), id: \.offset) { i, st in
                    HStack(spacing: 6) {
                        if i > 0 { Text("→").ui(11).foregroundStyle(t.text3.color) }
                        Text("\(st.id)\(st.role.map { " · \($0)" } ?? "")").ui(11.5, .semibold, mono: true).foregroundStyle(t.text.color)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(t.surface.color))
                    }
                }
                ForEach(recipe.gates, id: \.id) { g in
                    Text("gate \(g.id) · asks \(g.asks)").ui(11.5, .semibold, mono: true).foregroundStyle(t.needsText.color)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.needsText.color.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                }
            }
            ForEach(Array(recipe.transitions.enumerated()), id: \.offset) { _, tr in
                Text("\(tr.from) → \(tr.to)\(tr.says.map { ": \($0)" } ?? "")").ui(11).foregroundStyle(t.text2.color)
            }
            Text("finish line `\(recipe.finishCheck)` · budget \(recipe.budget.minutes) min, $\(Int(recipe.budget.dollars)), \(recipe.budget.rounds) rounds").ui(11).foregroundStyle(t.text3.color)
        }
    }
}
