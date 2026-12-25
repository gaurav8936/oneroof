#!/usr/bin/env python3
"""ONR-37 · Print a TestFlight build's processing state (PROCESSING / VALID / INVALID / FAILED / MISSING).

  python3 ios/asc-build-state.py --build 202612141300 [--wait 1800]

Stdlib only: the App Store Connect token is an ES256 JWT signed with `openssl` using the API key in
~/.config/oneroof/sign.env (ONEROOF_ASC_KEY / _KEY_ID / _ISSUER, an App Manager key, when set; else ONEROOF_NOTARY_KEY /
_KEY_ID / _ISSUER). App "One Roof Sessions" = 6842314793.
"""
import argparse, base64, json, os, re, subprocess, sys, time, urllib.request, urllib.error

APP_ID = "6842314793"


def env():
    vals = {}
    for line in open(os.path.expanduser("~/.config/oneroof/sign.env")):
        m = re.match(r'\s*(?:export\s+)?([A-Z_]+)=(.*)', line)
        if m:
            vals[m.group(1)] = os.path.expandvars(os.path.expanduser(m.group(2).strip().strip('"').strip("'")))
    # ONR-232: an App Manager key (ONEROOF_ASC_*) when there is one: App Store versions, text, screenshots and review
    # submissions need that role; the notary key (Developer) only reads and uploads builds. Set by ios/asc-manager-key.sh.
    if vals.get("ONEROOF_ASC_KEY") and vals.get("ONEROOF_ASC_KEY_ID"):
        return vals["ONEROOF_ASC_KEY"], vals["ONEROOF_ASC_KEY_ID"], vals.get("ONEROOF_ASC_ISSUER") or vals["ONEROOF_NOTARY_ISSUER"]
    return vals["ONEROOF_NOTARY_KEY"], vals["ONEROOF_NOTARY_KEY_ID"], vals["ONEROOF_NOTARY_ISSUER"]


def b64(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_raw(der):
    # ECDSA-Sig-Value ::= SEQUENCE { r INTEGER, s INTEGER } → r||s, 32 bytes each
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    out = b""
    for _ in range(2):
        assert der[i] == 0x02
        n = der[i + 1]
        v = der[i + 2:i + 2 + n].lstrip(b"\x00")
        out += v.rjust(32, b"\x00")
        i += 2 + n
    return out


def token():
    key, kid, iss = env()
    head = b64(json.dumps({"alg": "ES256", "kid": kid, "typ": "JWT"}).encode())
    now = int(time.time())
    body = b64(json.dumps({"iss": iss, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}).encode())
    msg = f"{head}.{body}".encode()
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key], input=msg, capture_output=True, check=True).stdout
    return f"{head}.{body}.{b64(der_to_raw(der))}"


def state(build):
    url = (f"https://api.appstoreconnect.apple.com/v1/builds?filter[app]={APP_ID}"
           f"&filter[version]={build}&fields[builds]=processingState,version")
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token()}"})
    with urllib.request.urlopen(req, timeout=30) as r:
        data = json.load(r).get("data", [])
    return data[0]["attributes"]["processingState"] if data else "MISSING"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", required=True)
    ap.add_argument("--wait", type=int, default=0, help="seconds to keep polling until VALID/INVALID/FAILED")
    a = ap.parse_args()
    end = time.time() + a.wait
    while True:
        try:
            s = state(a.build)
        except urllib.error.HTTPError as e:
            s = f"HTTP {e.code}"
        print(f"{time.strftime('%H:%M:%S')} build {a.build}: {s}", flush=True)
        if s in ("VALID", "INVALID", "FAILED") or time.time() >= end:
            print(s)
            return 0 if s == "VALID" else 1
        time.sleep(30)


if __name__ == "__main__":
    sys.exit(main())
