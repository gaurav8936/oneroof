#!/usr/bin/env python3
"""ONR-37 · Make sure this Mac has App Store provisioning profiles for the iOS app and its two extensions, signed by
the local "Apple Distribution" certificate, so ios/dev-release.sh can export without Xcode's cloud signing (the API
key's role has no access to cloud-managed certificates; found on the new M5 Mac, 2026-12-14).

  python3 ios/asc-profiles.py          # create any missing profile, install all three, print name per bundle id

Idempotent: an ACTIVE profile with our name is reused (downloaded again if it is not installed). Stdlib only; the
token comes from asc-build-state.py.
"""
import base64, importlib.util, json, os, subprocess, sys, urllib.error, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("asc", os.path.join(HERE, "asc-build-state.py"))
asc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(asc)

BUNDLES = ["io.github.gaurav8936.oneroof.ios", "io.github.gaurav8936.oneroof.ios.notify",
           "io.github.gaurav8936.oneroof.ios.widgets"]
NAMES = {"io.github.gaurav8936.oneroof.ios": "One Roof App Store app",
         "io.github.gaurav8936.oneroof.ios.notify": "One Roof App Store notify",
         "io.github.gaurav8936.oneroof.ios.widgets": "One Roof App Store widgets"}
DEST = os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles")
API = "https://api.appstoreconnect.apple.com"


def call(method, path, body=None, soft=False):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + path, data=data, method=method,
                                 headers={"Authorization": "Bearer " + asc.token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        if soft:
            return {"error": e.code}
        sys.exit(f"✗ {method} {path}: HTTP {e.code} {e.read().decode()[:400]}")


def local_serial():
    pem = subprocess.run(["security", "find-certificate", "-c", "Apple Distribution: Gaurav Narasimhan", "-p"],
                         capture_output=True, text=True, check=True).stdout
    out = subprocess.run(["openssl", "x509", "-noout", "-serial"], input=pem, capture_output=True, text=True, check=True)
    return out.stdout.strip().split("=", 1)[1].upper()


def main():
    serial = local_serial()
    certs = call("GET", "/v1/certificates?filter[certificateType]=DISTRIBUTION&fields[certificates]=serialNumber")["data"]
    cert = next((c["id"] for c in certs if c["attributes"]["serialNumber"].upper() == serial), None)
    if not cert:
        sys.exit(f"✗ the local Apple Distribution certificate ({serial}) is not on the team")
    ids = call("GET", "/v1/bundleIds?filter[identifier]=" + ",".join(BUNDLES) + "&fields[bundleIds]=identifier")["data"]
    bundle_id = {d["attributes"]["identifier"]: d["id"] for d in ids}
    os.makedirs(DEST, exist_ok=True)
    have = call("GET", "/v1/profiles?filter[profileType]=IOS_APP_STORE&fields[profiles]=name,profileState,profileContent,uuid&limit=200")["data"]
    missing = []
    for b in BUNDLES:
        name = NAMES[b]
        p = next((x for x in have if x["attributes"]["name"] == name and x["attributes"]["profileState"] == "ACTIVE"), None)
        if not p:
            r = call("POST", "/v1/profiles", {"data": {"type": "profiles", "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
                     "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_id[b]}},
                                       "certificates": {"data": [{"type": "certificates", "id": cert}]}}}}, soft=True)
            if "error" in r:   # the key's role may not create profiles (HTTP 403): the owner makes them once, by hand
                missing.append((b, name))
                continue
            p = r["data"]
            print(f"created {name}")
        a = p["attributes"]
        path = os.path.join(DEST, a["uuid"] + ".mobileprovision")
        with open(path, "wb") as f:
            f.write(base64.b64decode(a["profileContent"]))
        print(f"{b}\t{name}\t{a['uuid']}")
    if missing:
        print("✗ missing App Store profiles (the API key may not create them). Once, at "
              "https://developer.apple.com/account/resources/profiles/add : Distribution › App Store Connect, then for each:")
        for b, n in missing:
            print(f"    App ID {b}  ·  certificate Apple Distribution (exp. 2027-11-30)  ·  name exactly: {n}")
        sys.exit(3)


if __name__ == "__main__":
    main()
