#!/usr/bin/env python3
"""ONR-92 · iPhone/iPad PROD release: put a TestFlight build that is already VALID up for App Store review.
  python3 ios/appstore-submit.py --build 202612170130 --notes-file ios/release-notes/1.4.0.txt          # dry run
  python3 ios/appstore-submit.py --build 202612170130 --notes-file ios/release-notes/1.4.0.txt --submit # do it
Steps (App Store Connect API, the same key as ios/asc-build-state.py):
  1. the build exists and is VALID, and its version (CFBundleShortVersionString) is the one we ship;
  2. the App Store version for it exists (created if not; an editable one with another number is renamed);
  3. "What's New" is set in every localization from --notes-file;
  4. the build is attached and export compliance is answered (no non-exempt encryption: HTTPS only);
  5. a review submission holding that version is created and submitted.
Apple's review decides when it goes live (release type: after approval). Safe to run again: each step checks first.
Dev vs prod (owner 2026-12-14): ios/dev-release.sh is the fast TestFlight path; this is the prod step after it.
"""
import argparse, importlib.util, json, os, sys, urllib.error, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
_s = importlib.util.spec_from_file_location("ascstate", os.path.join(HERE, "asc-build-state.py"))
asc = importlib.util.module_from_spec(_s); _s.loader.exec_module(asc)
APP = asc.APP_ID
API = "https://api.appstoreconnect.apple.com"
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}


def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + path, data=data, method=method,
                                 headers={"Authorization": "Bearer " + asc.token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit("✗ %s %s → HTTP %s: %s" % (method, path, e.code, e.read().decode()[:800]))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", required=True, help="the build number (CFBundleVersion) TestFlight already has")
    ap.add_argument("--notes-file", required=True)
    ap.add_argument("--submit", action="store_true", help="without it: print what would happen, change nothing")
    a = ap.parse_args()
    notes = open(a.notes_file).read().strip()
    if not notes or len(notes) > 4000:
        sys.exit("✗ release notes must be 1–4000 characters")
    dry = not a.submit
    act = (lambda what: print("  would: " + what)) if dry else (lambda what: print("  doing: " + what))

    b = call("GET", "/v1/builds?filter[app]=%s&filter[version]=%s&include=preReleaseVersion&limit=1" % (APP, a.build))
    if not b.get("data"):
        sys.exit("✗ build %s not found in App Store Connect" % a.build)
    build = b["data"][0]
    st = build["attributes"].get("processingState")
    ver = next((x["attributes"]["version"] for x in b.get("included", []) if x["type"] == "preReleaseVersions"), None)
    print("build %s · version %s · %s · expired=%s" % (a.build, ver, st, build["attributes"].get("expired")))
    if st != "VALID":
        sys.exit("✗ the build must be VALID first (ios/asc-build-state.py --build %s --wait 1800)" % a.build)

    vs = call("GET", "/v1/apps/%s/appStoreVersions?filter[platform]=IOS&limit=20" % APP).get("data", [])
    live = [v for v in vs if v["attributes"]["appStoreState"] == "READY_FOR_SALE"]
    print("on sale: %s" % ", ".join(v["attributes"]["versionString"] for v in live) or "-")
    mine = next((v for v in vs if v["attributes"]["versionString"] == ver), None)
    if mine and mine["attributes"]["appStoreState"] not in EDITABLE:
        print("✓ version %s is already %s: nothing to do" % (ver, mine["attributes"]["appStoreState"]))
        return
    editable = next((v for v in vs if v["attributes"]["appStoreState"] in EDITABLE), None)
    if not mine and editable:
        act("rename the editable version %s → %s" % (editable["attributes"]["versionString"], ver))
        if not dry:
            call("PATCH", "/v1/appStoreVersions/" + editable["id"],
                 {"data": {"type": "appStoreVersions", "id": editable["id"], "attributes": {"versionString": ver}}})
        mine = editable
    if not mine:
        act("create App Store version %s (release after approval)" % ver)
        if dry:
            print("  (dry run stops here: the next steps need the new version's id)")
            print("  notes:\n" + "\n".join("    " + l for l in notes.splitlines()))
            return
        mine = call("POST", "/v1/appStoreVersions", {"data": {"type": "appStoreVersions",
                    "attributes": {"platform": "IOS", "versionString": ver, "releaseType": "AFTER_APPROVAL"},
                    "relationships": {"app": {"data": {"type": "apps", "id": APP}}}}})["data"]
    vid = mine["id"]
    print("version %s · id %s · %s" % (ver, vid, mine["attributes"].get("appStoreState", "new")))

    for loc in call("GET", "/v1/appStoreVersions/%s/appStoreVersionLocalizations" % vid).get("data", []):
        act("What's New (%s, %d chars)" % (loc["attributes"]["locale"], len(notes)))
        if not dry:
            call("PATCH", "/v1/appStoreVersionLocalizations/" + loc["id"],
                 {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": {"whatsNew": notes}}})

    if build["attributes"].get("usesNonExemptEncryption") is None:
        act("answer export compliance: no non-exempt encryption")
        if not dry:
            call("PATCH", "/v1/builds/" + build["id"],
                 {"data": {"type": "builds", "id": build["id"], "attributes": {"usesNonExemptEncryption": False}}})
    act("attach build %s to %s" % (a.build, ver))
    if not dry:
        call("PATCH", "/v1/appStoreVersions/%s/relationships/build" % vid, {"data": {"type": "builds", "id": build["id"]}})

    act("create a review submission with %s and submit it" % ver)
    if dry:
        print("dry run: nothing changed. Add --submit to do it.")
        return
    sys.exit(submit_version(call, vid, ver))


SUBMITTED = {"WAITING_FOR_REVIEW", "IN_REVIEW"}


def _item_version(item):
    return ((item.get("relationships") or {}).get("appStoreVersion") or {}).get("data", {}) or {}


def _all(call, path, limit=20):
    """Every page of a list (R3 #9: follows links.next). Raises RuntimeError when the pages do not end."""
    out, nxt = [], path
    for _ in range(limit):
        r = call("GET", nxt)
        out += r.get("data", []) or []
        nxt = ((r.get("links") or {}).get("next") or "")
        if not nxt:
            return out
        if nxt.startswith(API):
            nxt = nxt[len(API):]
    raise RuntimeError("more than %d pages at %s" % (limit, path))


def submit_version(call, vid, ver, say=print):
    """Review R1/R2 (Codex #3/#4): submit the draft that holds this version and only that one, and report success only
    when App Store Connect says the version is waiting for (or in) review. Returns an exit status (0 = submitted)."""
    try:
        return _submit(call, vid, ver, say)
    except RuntimeError as e:   # never submit on a partial view of the drafts
        say("✗ could not read every review draft item (%s): not submitting" % e)
        return 1


def _submit(call, vid, ver, say):
    drafts = _all(call, "/v1/reviewSubmissions?filter[app]=%s&filter[platform]=IOS&filter[state]=READY_FOR_REVIEW" % APP)
    sub = None
    for d in drafts:
        items = _all(call, "/v1/reviewSubmissions/%s/items?include=appStoreVersion" % d["id"])
        held = {_item_version(i).get("id") for i in items}
        if not items or held == {vid}:
            sub = d
            break
        say("✗ review draft %s holds other items (%s), not only %s: remove them in App Store Connect first"
            % (d["id"], ", ".join(sorted(x or "?" for x in held)), ver))
        return 1   # one draft per platform: never submit someone else's items, never open a second draft
    if sub is None:
        sub = call("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions",
                   "attributes": {"platform": "IOS"}, "relationships": {"app": {"data": {"type": "apps", "id": APP}}}}})["data"]
    items = _all(call, "/v1/reviewSubmissions/%s/items?include=appStoreVersion" % sub["id"])
    if not items:
        call("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
             "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
             "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
        items = _all(call, "/v1/reviewSubmissions/%s/items?include=appStoreVersion" % sub["id"])
    if {_item_version(i).get("id") for i in items} != {vid}:
        say("✗ review draft %s does not hold exactly version %s: not submitting" % (sub["id"], ver))
        return 1
    call("PATCH", "/v1/reviewSubmissions/" + sub["id"],
         {"data": {"type": "reviewSubmissions", "id": sub["id"], "attributes": {"submitted": True}}})
    after = call("GET", "/v1/appStoreVersions/" + vid)["data"]["attributes"]["appStoreState"]
    if after not in SUBMITTED:
        say("✗ %s was sent for review but its state is still %s: check App Store Connect" % (ver, after))
        return 1
    say("✓ %s submitted for App Store review (state %s)" % (ver, after))
    return 0

if __name__ == "__main__":
    main()
