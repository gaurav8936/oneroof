#!/usr/bin/env python3
"""ONR-232 · App Store screenshots for One Roof Sessions (6842314793) through the App Store Connect API.
  python3 ios/asc-screenshots.py list [--version 1.5.1]
  python3 ios/asc-screenshots.py upload --display-type APP_IPAD_PRO_3GEN_129 --dir <folder of .png> [--version 1.5.1]
                                        [--replace] [--submit]
upload, without --submit, prints what it would do. It works on an editable version (PREPARE_FOR_SUBMISSION and the
rejected states; make one with appstore-submit.py --prepare), every localization, the files in name order. A set that
already holds screenshots is left alone unless --replace (then its screenshots are deleted first). Each file:
reserve (POST appScreenshots) → PUT the parts Apple asks for → commit with its MD5 → wait for COMPLETE.
Display types: APP_IPHONE_67 (6.9", 1320x2868 / 1290x2796), APP_IPHONE_65 (1284x2778 / 1242x2688), APP_IPHONE_61,
APP_IPAD_PRO_3GEN_129 (13", 2064x2752 / 2048x2732).
"""
import argparse, hashlib, importlib.util, os, sys, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
_s = importlib.util.spec_from_file_location("appstore_submit", os.path.join(HERE, "appstore-submit.py"))
sub = importlib.util.module_from_spec(_s); _s.loader.exec_module(sub)
call, APP = sub.call, sub.APP


def editable_version(want=None):
    vs = call("GET", "/v1/apps/%s/appStoreVersions?filter[platform]=IOS&limit=20" % APP).get("data", [])
    for v in vs:
        a = v["attributes"]
        if (want and a["versionString"] == want) or (not want and a["appStoreState"] in sub.EDITABLE):
            return v
    return None


def sets_of(loc_id):
    out = []
    for ss in call("GET", "/v1/appStoreVersionLocalizations/%s/appScreenshotSets" % loc_id).get("data", []):
        shots = call("GET", "/v1/appScreenshotSets/%s/appScreenshots?limit=50" % ss["id"]).get("data", [])
        out.append((ss, shots))
    return out


def cmd_list(a):
    v = editable_version(a.version)
    if not v:
        sys.exit("✗ no %s version" % (a.version or "editable"))
    print("version %s · %s" % (v["attributes"]["versionString"], v["attributes"]["appStoreState"]))
    for loc in call("GET", "/v1/appStoreVersions/%s/appStoreVersionLocalizations" % v["id"]).get("data", []):
        print(" ", loc["attributes"]["locale"])
        for ss, shots in sets_of(loc["id"]):
            print("    %-24s %d  %s" % (ss["attributes"]["screenshotDisplayType"], len(shots), ", ".join(
                "%s[%s]" % (x["attributes"].get("fileName"), (x["attributes"].get("assetDeliveryState") or {}).get("state"))
                for x in shots)))


def put_parts(path, ops):
    with open(path, "rb") as f:
        blob = f.read()
    for op in ops:
        part = blob[op["offset"]:op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], data=part, method=op["method"],
                                     headers={h["name"]: h["value"] for h in op.get("requestHeaders", [])})
        with urllib.request.urlopen(req, timeout=120) as r:
            r.read()
    return hashlib.md5(blob).hexdigest()


def cmd_upload(a):
    files = sorted(os.path.join(a.dir, f) for f in os.listdir(a.dir) if f.lower().endswith((".png", ".jpg", ".jpeg")))
    if not 1 <= len(files) <= 10:
        sys.exit("✗ %d image files in %s: App Store takes 1 to 10 per set" % (len(files), a.dir))
    v = editable_version(a.version)
    if not v or v["attributes"]["appStoreState"] not in sub.EDITABLE:
        sys.exit("✗ no editable version%s (appstore-submit.py --prepare makes one)" % (" " + a.version if a.version else ""))
    dry = not a.submit
    say = (lambda w: print("  would: " + w)) if dry else (lambda w: print("  doing: " + w))
    print("version %s · %s · %s · %d files" % (v["attributes"]["versionString"], v["attributes"]["appStoreState"],
                                               a.display_type, len(files)))
    for loc in call("GET", "/v1/appStoreVersions/%s/appStoreVersionLocalizations" % v["id"]).get("data", []):
        locale = loc["attributes"]["locale"]
        mine = next(((ss, sh) for ss, sh in sets_of(loc["id"]) if ss["attributes"]["screenshotDisplayType"] == a.display_type), None)
        if mine and mine[1] and not a.replace:
            print("  ✓ %s %s already has %d screenshots (--replace to swap them)" % (locale, a.display_type, len(mine[1])))
            continue
        if mine:
            sid = mine[0]["id"]
            for x in mine[1]:
                say("delete %s from %s" % (x["attributes"].get("fileName"), locale))
                if not dry:
                    call("DELETE", "/v1/appScreenshots/" + x["id"])
        else:
            say("create the %s set for %s" % (a.display_type, locale))
            sid = None if dry else call("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets",
                  "attributes": {"screenshotDisplayType": a.display_type},
                  "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations",
                                                                             "id": loc["id"]}}}}})["data"]["id"]
        for path in files:
            name, size = os.path.basename(path), os.path.getsize(path)
            say("upload %s (%d KB) to %s" % (name, size // 1024, locale))
            if dry:
                continue
            shot = call("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots",
                        "attributes": {"fileName": name, "fileSize": size},
                        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": sid}}}}})["data"]
            md5 = put_parts(path, shot["attributes"]["uploadOperations"])
            call("PATCH", "/v1/appScreenshots/" + shot["id"], {"data": {"type": "appScreenshots", "id": shot["id"],
                 "attributes": {"uploaded": True, "sourceFileChecksum": md5}}})
            for _ in range(60):
                st = call("GET", "/v1/appScreenshots/" + shot["id"])["data"]["attributes"].get("assetDeliveryState") or {}
                if st.get("state") in ("COMPLETE", "FAILED"):
                    break
                time.sleep(3)
            if st.get("state") != "COMPLETE":
                sys.exit("✗ %s: %s %s" % (name, st.get("state"), st.get("errors")))
            print("    ✓ %s COMPLETE" % name)
    if dry:
        print("dry run: nothing changed. Add --submit to do it.")


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest="cmd", required=True)
    l = sp.add_parser("list"); l.add_argument("--version")
    u = sp.add_parser("upload")
    u.add_argument("--display-type", required=True)
    u.add_argument("--dir", required=True)
    u.add_argument("--version")
    u.add_argument("--replace", action="store_true")
    u.add_argument("--submit", action="store_true")
    a = ap.parse_args()
    (cmd_list if a.cmd == "list" else cmd_upload)(a)


if __name__ == "__main__":
    main()
