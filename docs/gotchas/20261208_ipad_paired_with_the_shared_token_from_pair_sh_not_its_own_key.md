# The iPad paired with the shared token (bridge/pair.sh), not its own key

**Found:** 2026-12-08 · **Project:** LAB-ONEROOF-IPAD (LAB-2859) · **Applies to:** `bridge/pair.sh`, `ios/pad-device.sh`, any new device

**Symptom:** the owner's iPad showed sessions, but `roof-phone devices` listed only the iPhone, and `roof-phone audit` labelled the iPad's calls `token pairing`. No `POST /api/pair` from the iPad in `bridge.log`.

**Why:** `pad-device.sh` ended with `bash ../bridge/pair.sh`, which opens a QR in Preview for the older v1 link: it carries the Mac's shared token. The owner scanned that one, not the keys code. A token-paired device works at home and on Tailscale, but not through the relay, and cannot be revoked on its own.

**Do instead:** pair new devices with `roof-phone pair` (v2 link: the Mac's key and a one-time code). `pad-device.sh` now does (98e48ebc). Check with `roof-phone devices` (the device is listed) and `bridge.log` (`POST /api/s` from its address). Scanning a v2 code later replaces a token pairing in place. Delete `${TMPDIR}/oneroof-pair.png`: it holds the token.
