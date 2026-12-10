#!/usr/bin/env python3
"""LAB-2876 · the iPad parity check: does One Roof for iPad reach every place and Settings pane of the Mac app?

  python3 ios/parity-check.py            prints the table, exits 1 on any gap (the release gate runs it, LAB-2878)
  python3 ios/parity-check.py --json     the same as JSON

Reads the sources, nothing else:
  Mac places      app/Sources/OneRoofCore/Look.swift          `enum Place` cases
  Mac Settings    app/Sources/OneRoof/UI/SettingsView.swift   `v2Panes`
  iPad places     ios/OneRoofPad/PadPlace.swift               `enum PadPlace` cases, `version`, `builtVersion`
  iPad pages      ios/OneRoofPad/PadApp.swift                 `PadPage` routes a place to its own page (not PadComing)
  iPad Settings   bridge/parity.py                            `PANES` (the Mac's panes the iPad shows)
"""
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(REPO, rel)) as f:
        return f.read()


def enum_cases(src, name):
    m = re.search(r"enum %s\b[^{]*\{(.*?)\n\s*(?:var|public var|static|public static|func|public func|///)" % name, src, re.S)
    body = m.group(1) if m else ""
    out = []
    for line in body.splitlines():
        line = line.split("//")[0]
        mm = re.match(r"\s*case\s+(.+)", line)
        if mm:
            out += [c.strip() for c in mm.group(1).split(",") if c.strip()]
    return out


def check():
    mac_places = enum_cases(read("app/Sources/OneRoofCore/Look.swift"), "Place")
    pad_src = read("ios/OneRoofPad/PadPlace.swift")
    pad_places = enum_cases(pad_src, "PadPlace")
    built = int(re.search(r"static let builtVersion = (\d+)", pad_src).group(1))
    versions = {}
    vm = re.search(r"var version: Int \{(.*?)\n    \}", pad_src, re.S)
    for line in (vm.group(1) if vm else "").splitlines():
        mm = re.match(r"\s*case (.+?): return (\d+)", line)
        if mm:
            for c in mm.group(1).split(","):
                versions[c.strip().lstrip(".")] = int(mm.group(2))
    app = read("ios/OneRoofPad/PadApp.swift")
    page = re.search(r"struct PadPage: View \{(.*?)\n\}", app, re.S)
    routed = set(re.findall(r"case \.(\w+):", page.group(1) if page else ""))
    # Places with a three-column split view of their own (the shell's `switch current`, before PadPage).
    shell = re.search(r"switch current \{(.*?)default:", app, re.S)
    routed |= set(re.findall(r"case \.(\w+):", shell.group(1) if shell else ""))
    mac_panes = json.loads("[" + re.search(r"static let v2Panes = \[(.*?)\]", read("app/Sources/OneRoof/UI/SettingsView.swift")).group(1) + "]")
    pad_panes = json.loads("[" + re.search(r"PANES = \[(.*?)\]", read("bridge/parity.py"), re.S).group(1).replace("\n", " ") + "]")

    rows, gaps = [], []
    for p in mac_places:
        has, live, page_ok = p in pad_places, versions.get(p, 99) <= built, p in routed
        ok = has and live and page_ok
        rows.append({"kind": "place", "name": p, "onIPad": has, "version": versions.get(p), "live": live, "ownPage": page_ok, "ok": ok})
        if not ok:
            gaps.append("place %s: %s" % (p, "missing on the iPad" if not has else "not live (v%s > built v%d)" % (versions.get(p), built)
                                           if not live else "routed to PadComing"))
    pad_dir = os.path.join(REPO, "ios/OneRoofPad")
    pad_all = "".join(open(os.path.join(pad_dir, f)).read() for f in sorted(os.listdir(pad_dir)) if f.endswith(".swift"))
    # Other Mac surfaces the iPad must reach: the view exists and something opens it.
    for name, view in (("Settings (every pane)", "PadMacSettings"), ("Workbench canvas", "PadWorkbench")):
        ok = ("struct %s" % view) in pad_all and pad_all.count(view + "(") >= 1
        rows.append({"kind": "surface", "name": name, "onIPad": ok, "ok": ok})
        if not ok:
            gaps.append("%s: no %s on the iPad" % (name, view))
    settings_page = "struct PadMacSettings" in pad_all
    for p in mac_panes:
        ok = p in pad_panes and settings_page
        rows.append({"kind": "settings", "name": p, "onIPad": ok, "ok": ok})
        if not ok:
            gaps.append("Settings pane %s: not on the iPad" % p)
    return {"builtVersion": built, "macPlaces": len(mac_places), "macPanes": len(mac_panes), "rows": rows, "gaps": gaps}


def main():
    out = check()
    if "--json" in sys.argv:
        print(json.dumps(out, indent=2))
    else:
        for r in out["rows"]:
            print("%s  %-9s %-22s %s" % ("ok  " if r["ok"] else "GAP ", r["kind"], r["name"], "" if r["ok"] else "←"))
        print("\niPad v%d: %d/%d places, %d/%d Settings panes. %s" % (
            out["builtVersion"], sum(r["ok"] for r in out["rows"] if r["kind"] == "place"), out["macPlaces"],
            sum(r["ok"] for r in out["rows"] if r["kind"] == "settings"), out["macPanes"],
            "PARITY" if not out["gaps"] else "%d gap(s): %s" % (len(out["gaps"]), "; ".join(out["gaps"]))))
    sys.exit(1 if out["gaps"] else 0)


if __name__ == "__main__":
    main()
