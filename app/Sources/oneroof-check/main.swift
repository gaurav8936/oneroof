import Foundation
import OneRoofCore

// LAB-2604 · V2 F2 · `oneroof-check <project> [--json] [--place design|agents|factory|rehearse|ship]`
//
// Runs the canvas checks (R0, C1–C17: `CanvasChecks.standard`) on every recipe of a system project and the project
// checks on its other files: the same list the canvas run bar runs, so its recipe entries equal the run bar.
// Exit 0 = no errors (warnings allowed), 1 = errors, 2 = usage. `<project>` is a folder, or a reference's name
// (`acme-2015`) found under `references/` from the current folder upwards.
//
//     swift run oneroof-check ../references/acme-2015 --json

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: oneroof-check <project> [--json] [--place design|agents|factory|rehearse|ship]\n".utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
var asJSON = false
var place = CheckContext.Place.factory
var project: String?
while let a = args.first {
    args.removeFirst()
    switch a {
    case "--json": asJSON = true
    case "--place":
        guard let v = args.first, let p = CheckContext.Place(rawValue: v) else { usage() }
        args.removeFirst(); place = p
    case "-h", "--help": usage()
    default:
        if a.hasPrefix("-") || project != nil { usage() }
        project = a
    }
}
guard let given = project else { usage() }

func resolve(_ p: String) -> String? {
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { return p }
    var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    for _ in 0..<6 {
        let c = dir.appendingPathComponent("references").appendingPathComponent(p).path
        if FileManager.default.fileExists(atPath: c, isDirectory: &isDir), isDir.boolValue { return c }
        dir.deleteLastPathComponent()
    }
    return nil
}

guard let path = resolve(given) else {
    FileHandle.standardError.write(Data("oneroof-check: no project at \(given)\n".utf8))
    exit(2)
}

// V2 F9 batch 4 (LAB-2655): a project's own agent types add their rules (`T:<type>`); without types.yaml this is the standard list.
let report = ProjectCheck.run(project: path, place: place, checks: ProjectTypes.load(project: path).allChecks)
print(asJSON ? report.jsonText : report.text)
exit(report.ok ? 0 : 1)
