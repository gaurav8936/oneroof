import Foundation

// LAB-2690 Q2 · LAB-2805 (owner, 5 Dec · D95) · Trials for One Roof's own builder crews.
//
// `references/builder-trials/` is a Trials project whose recipes are the builder recipes as One Roof writes them:
// build-and-check (the built-in, `RecipesV2.buildAndCheck`), maker → checker and fix until the trials pass (the recipe
// types' files, `RecipeTypes.file`). Its rig (`trials/rig.yaml` `builder:`) plays every agent and the fix loop's finish
// line with scripted stand-ins (`scripts/standin.py`) that answer recorded verdicts (`scripts/verdicts.json`), so
// `roof trials run --project references/builder-trials` exercises each crew's flow (send-backs, rounds, the spec gate,
// the finish line's on_fail loop) and never starts a paid agent.
//
// The recipe files are generated here and nowhere else: a test checks the committed files equal `recipes()` byte for
// byte, and `ONEROOF_WRITE_BUILDER_TRIALS=1` rewrites them. Everything else in the folder is written by hand.

public enum BuilderTrials {
    /// The folder, relative to the repository root.
    public static let folder = "references/builder-trials"

    /// The recipe files (path relative to the project → bytes), from the builder recipes themselves.
    public static func recipes() throws -> [(path: String, data: Data)] {
        var out: [(String, Data)] = [("recipes/build-and-check.yaml", Data((RecipesV2.buildAndCheck.json + "\n").utf8))]
        for id in ["maker-checker", "fix-until-trials-pass"] {
            guard let t = RecipeTypes.named(id) else { continue }
            out.append(("recipes/\(id).yaml", try RecipeTypes.file(t, id: id)))
        }
        return out
    }

    /// Writes the recipe files into `root` (a builder-trials project); returns the paths that changed.
    @discardableResult
    public static func writeRecipes(to root: String) throws -> [String] {
        var changed: [String] = []
        for (rel, data) in try recipes() {
            let url = URL(fileURLWithPath: root).appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic); changed.append(rel) }
        }
        return changed
    }
}
