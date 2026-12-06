# roof-relay

**Status:** LIVE · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-IPHONE (LAB-2806: LAB-2779 relay, LAB-2780 alert server)

> **One line:** a stateless WebSocket pipe between a Mac running the One Roof helper and the owner's iPhone, plus the
> APNs alert sender, at `relay.zibajoon.com`. It carries end-to-end sealed frames it cannot read, and holds nothing.

Design and threat model: `docs/strategy/20261205_01_iphone-gaps-features-and-relay.md` § 3.4 and § 6. The sealed
protocol inside each stream is `bridge/README.md` § "0.8.0 · Keys, revoke, audit".

| | Production | Staging |
|---|---|---|
| Base URL | `https://relay.zibajoon.com` | `https://relay.staging.zibajoon.com` |
| Mac | `wss://relay.zibajoon.com/v1/mac` | `wss://relay.staging.zibajoon.com/v1/mac` |
| Phone | `wss://relay.zibajoon.com/v1/phone?mac=<mac id>` | same on staging |
| APNs | production and sandbox (the push message says which) | same |

## Why Go

One static binary (≈ 10 MB image on distroless, no shell), the standard library does HTTP/2 to Apple, ES256 (JWT) and
X25519 (the Mac hello) with no third-party crypto, and goroutines fit "one reader and one writer per connection". The only
dependency is `github.com/coder/websocket` (no transitive dependencies). The builder needs nothing new: Kaniko builds
this Dockerfile like every other image on the platform.

## Endpoints

| Method + path | Answer |
|---|---|
| `GET /healthz`, `GET /api/health` | `200 {"ok":true,"service":"roof-relay","version":"1.0.0","commit":"<sha12>"}` |
| `GET /v1/info` | `200 {"service","version","commit","protocol":1,"push":<bool>,"pushEnvs":["production","sandbox"],"topic","macs":<n>,"limits":{…}}` |
| `GET /v1/mac` (WebSocket) | the Mac's one connection (below) |
| `GET /v1/phone?mac=<id>` (WebSocket) | one phone stream (below) |

`/v1/push` is **not** an HTTP route: a push travels as a control message on the Mac's connection, so only a connected
Mac that proved its key can push.

`limits` in `/v1/info`: `maxFrameBytes` 16384 · `maxStreamsPerMac` 4 · `dailySoftBytesPerMac` 52428800 ·
`streamIdleSeconds` 600 · `helloTimeoutSeconds` 10 · `pingSeconds` 25 · `ipBurst` 20 · `ipConnectsPerMinute` 30 ·
`pushBurst` 20 · `pushPerHour` 120.

## Wire protocol (version 1), byte for byte

Notation: `b64u` = base64url without padding. `‖` = concatenation. `u32be(n)` = n as 4 bytes, big-endian. "Text" and
"binary" are WebSocket message types. Every control message is **one text message holding one JSON object** with a
`"type"` field; every data message is **one binary message**. Unknown JSON fields are ignored (forward compatible).

### Mac id

`mac id` = the first 16 hex digits (lowercase) of SHA-256(M), where M is the Mac's static X25519 public key (32 bytes,
the same `mk` the pairing link carries). Example: M = 32 bytes of `0x09` → `mac id` = `hex(SHA-256(M))[0:16]`.

### Mac connection: `GET /v1/mac`

Request header `X-Roof-Mac: <mac id>` (16 lowercase hex). Missing or malformed → `400 {"error":"bad_mac_id"}` before
the upgrade. Then, after the upgrade:

1. **relay → Mac (text):** `{"type":"challenge","v":1,"e":"<b64u E_r>","n":"<b64u nonce>"}`
   E_r = a fresh X25519 public key (32 bytes) made for this connection; nonce = 32 random bytes.
2. **Mac → relay (text), within 10 s:** `{"type":"hello","v":1,"mk":"<b64u M>","proof":"<b64u proof>"}`
   ```
   ss    = X25519(M_private, E_r)                       32 bytes
   proof = HMAC-SHA256(key = ss,
                       msg = "oneroof/relay hello v1" ‖ nonce ‖ mac_id)   32 bytes
   ```
   `"oneroof/relay hello v1"` is those 22 ASCII bytes; `nonce` is the 32 raw bytes from the challenge; `mac_id` is
   the 16 ASCII hex characters from the header. The relay checks `mac id = hex(SHA-256(mk))[0:16]` and the HMAC
   (constant time; an all-zero ss is refused). This proves the Mac holds M's private half, so nobody who merely knows
   the (public) mac id can take its place. It is not the end-to-end authentication; that stays inside the streams.
   Failure (wrong key, bad proof, wrong `v`, timeout, binary hello) → close **4001**.
3. **One live connection per mac id.** If the id already has a connection, the relay pings it (3 s). It answers → the
   new connection gets `{"type":"error","code":"mac_busy"}` then close **4009**. Silence → the old one is closed
   (**4010**) and the new one takes the id. So a Mac that changed networks reconnects at once; a second copy of the
   helper is refused.
4. **relay → Mac (text):** `{"type":"ready","v":1,"mac":"<id>","push":<bool>,"limits":{"maxFrameBytes":16384,"maxStreams":4,"streamIdleSeconds":600}}`

After `ready`:

| Direction | Message | Meaning |
|---|---|---|
| relay → Mac | text `{"type":"open","stream":<n>}` | a phone connected; `n` = stream id (uint32, from 1, increasing, never reused on this connection). Always sent **before** that stream's first data |
| relay → Mac | binary `u32be(n) ‖ payload` | one phone message on stream n, payload unchanged |
| Mac → relay | binary `u32be(n) ‖ payload` | send payload to stream n's phone (payload ≤ 16384 bytes). Unknown/closed n: dropped silently (a close may be in flight) |
| relay → Mac | text `{"type":"close","stream":<n>,"reason":"<r>"}` | stream n ended; r = `phone` (phone closed), `idle`, `binary only` (phone sent text), `phone too slow`, `mac too slow`, `frame too big`, `write failed`, `ping timeout` |
| Mac → relay | text `{"type":"close","stream":<n>}` | end stream n; the phone gets close 1000. No reply |
| Mac → relay | text `{"type":"push",…}` | send an alert (§ Push) |
| relay → Mac | text `{"type":"push_result",…}` | Apple's answer (§ Push) |
| relay → Mac | text `{"type":"warn","code":"daily_soft_cap","bytes":<n>,"cap":52428800}` | once per UTC day when this Mac passes 50 MB (both directions). Traffic is **not** cut |
| relay → Mac | text `{"type":"error","code":"unknown_type","got":"<t>"}` | an unknown control type (the connection stays up) |
| Mac → relay | text `{"type":"noop"}` / `{"type":"pong"}` | ignored (keep-alive if the Mac wants one) |

Keep-alive: the relay sends a WebSocket **ping** every 25 s; no pong within 10 s → close **4011**. Every WebSocket
library answers pings by itself while it is reading, so the helper only has to keep reading. The Mac connection is never
idle-closed (it must stay reachable for phones and pushes).

Size: any Mac message over 16388 bytes (4 + 16384) closes the Mac connection with **1009**. A binary message shorter than
4 bytes or a text message that is not JSON closes it with **4002**.

### Phone stream: `GET /v1/phone?mac=<id>`

Refusals before the upgrade (JSON body `{"error":"<code>"}`, so the phone can fall back fast):
`400 bad_mac_id` · `404 mac_offline` (no Mac connected with that id) · `429 too_many_streams` (4 already) ·
`429 rate_limited` (per-IP limit; `Retry-After: 10`) · `503 shutting_down`.

After the upgrade the phone sends and receives **binary messages only**, each one an opaque payload of at most 16384
bytes; the relay adds/strips the 4-byte stream id. **Keep a receive pending at all times** (as for the Mac): the
relay's pings are answered only while the client is reading, and an unanswered ping closes the stream (4011). Order is kept in both directions. A text message → close **4002**;
a payload over 16384 bytes → close **1009**. The relay pings the phone every 25 s (ping timeout → **4011**). No data
either way for 10 minutes → close **4008**. The Mac's connection ends → every stream on it gets close **4004**.

### Close codes

| Code | Side | Meaning | What to do |
|---|---|---|---|
| 1000 | phone | the Mac closed this stream | normal |
| 1001 | Mac | relay restarting (deploy) | reconnect after 1–3 s |
| 1009 | either | message over the size limit | bug in the sender |
| 4001 | Mac | hello failed (no hello in 10 s, bad proof, wrong version) | fix the key/version; do not retry in a loop |
| 4002 | either | protocol error (text on a phone stream, short frame, bad JSON) | bug |
| 4004 | phone | the Mac went away | try direct, or reopen later |
| 4008 | phone | idle 10 min | reopen when needed |
| 4009 | Mac | another live connection holds this mac id | another helper is running; back off (≥ 30 s) |
| 4010 | Mac | replaced by a newer proven connection | normal after a network change |
| 4011 | either | ping timeout | reconnect |
| 4013 | phone | the other side did not take a frame within 5 s | reopen |

Reconnect policy for the helper: on any close except 4001, reconnect with backoff 1 s, 2 s, 4 s … capped at 60 s, plus
jitter; reset after a connection lasted 5 minutes.

### Push (alert server)

Mac → relay (text):

```json
{"type":"push","id":"<your correlation id>","token":"<APNs device token, hex>","env":"production|sandbox",
 "kind":"needsYou|finished","sealed":"<b64u>","category":"QUESTION","sid":"<session id>"}
```

| Field | Rule |
|---|---|
| `id` | optional, ≤ 160 chars of `A-Z a-z 0-9 _ - = . :`; echoed in the result |
| `token` | lowercase hex, 32–100 bytes (64–200 hex digits) |
| `env` | `production` (App Store / TestFlight builds) or `sandbox` (debug builds); the phone says which when it registers |
| `kind` | `needsYou` → alert text "A session needs you"; `finished` → "A session finished" |
| `sealed` | optional, base64url, ≤ 3000 chars: the real alert text sealed to the phone's device key (the Notification Service Extension opens it) |
| `category` | optional, `^[A-Z][A-Z0-9_]{0,63}$` (`QUESTION`, `QUESTION_RISKY`, …) |
| `sid` | optional, ≤ 160 chars, same alphabet as `id` |

The relay sends `POST https://api.push.apple.com/3/device/<token>` (or `api.sandbox.push.apple.com`) over HTTP/2 with
`authorization: bearer <JWT>`, `apns-topic: io.github.gaurav8936.oneroof.ios`, `apns-push-type: alert`,
`apns-priority: 10`, `apns-expiration: now + 1 h`, body:

```json
{"aps":{"alert":{"title":"One Roof","body":"A session needs you"},"sound":"default","mutable-content":1,"category":"QUESTION"},
 "kind":"needsYou","sealed":"<as sent>","sid":"<as sent>"}
```

JWT: header `{"alg":"ES256","kid":"<key id>"}`, claims `{"iss":"<team id>","iat":<unix>}`, signed with the APNs key,
re-signed every 50 minutes.

Relay → Mac (text): `{"type":"push_result","id":"<id>","status":<n>,"reason":"<r>","apnsId":"<uuid>"}`.
`status` 200 = Apple accepted it. Apple's own refusals pass through (`400 BadDeviceToken`, `410 Unregistered` → drop
that token, `403 …`). The relay's own: `400 bad_token|bad_env|bad_kind|bad_sealed|bad_category|bad_sid|bad_id` ·
`429 rate_limited` (20 burst, 120 per hour per Mac) · `429 too_many_inflight` (4 at once) · `503 push_disabled` (no key
loaded; `/v1/info` says `push:false`) · `502 apns_unreachable`.

### Inside a stream (helper and phone; the relay never looks)

Proposed for the helper/phone lane (the relay only moves bytes, so any layout works): the phone's **first** message on a
new stream is a UTF-8 JSON header, the rest follow the 0.8.0 sealed formats unchanged:

- `{"v":1,"kind":"http"}` → each later phone message is exactly the body of a `POST /api/s` (`seq ‖ sealed request`,
  with `sid` in the header: `{"v":1,"kind":"http","sid":"<sid>"}`); each Mac message answers one request, in order:
  `u16be(HTTP status) ‖ body` (200 + the sealed response, or 401/409/400/413 + the plain JSON refusal). The
  unauthenticated `POST /api/session-key` and `POST /api/pair` can ride the same way with
  `{"v":1,"kind":"http","path":"/api/session-key"}`.
- `{"v":1,"kind":"ws","sid":"<sid>","channel":"<b64u 16 bytes>"}` → the sealed live view: every later message in both
  directions is one sealed WebSocket frame of `GET /api/s/terminal`, byte for byte.

## Logs and what the relay keeps

- **Nothing on disk.** No database, no volume. Restarting loses nothing but live connections (Macs reconnect).
- **Per Mac per hour, one JSON line:** `{"msg":"period","mac","connects","streams","framesIn","framesOut","bytesIn","bytesOut","pushes","pushFails","refused"}`.
  Plus `mac connected` / `mac disconnected`, `push refused` (status + Apple's reason) and `daily soft cap passed`.
- **Never logged:** payloads, push text, device tokens, keys, client IP addresses. IPs live only in memory for the
  per-IP limit and are dropped after 10 idle minutes (well under the 24 h promise).
- Kubernetes keeps container logs on the node (rotated); they hold only the lines above.

## Run

```bash
cd relay && go test ./... && go run ./cmd/roof-relay          # :8080, push off
docker build -t roof-relay relay/ && docker run -p 8080:8080 roof-relay   # self-hosted: one container
```

| Variable | Default | |
|---|---|---|
| `RELAY_ADDR` | `:8080` | listen address |
| `RELAY_TRUST_PROXY` | off | `1` behind a proxy: client IP = last `X-Forwarded-For` entry |
| `APNS_DIR` | none | folder with `key.p8`, `key_id`, `team_id`; re-read every minute (push turns on without a restart) |
| `APNS_TOPIC` | `io.github.gaurav8936.oneroof.ios` | bundle id |
| `RELAY_MAX_FRAME`, `RELAY_MAX_STREAMS`, `RELAY_DAILY_SOFT_BYTES`, `RELAY_STREAM_IDLE`, `RELAY_PING_INTERVAL`, `RELAY_IP_BURST`, `RELAY_IP_PER_MINUTE`, `RELAY_PUSH_BURST`, `RELAY_PUSH_PER_HOUR`, `RELAY_STATS_EVERY` | the limits above | |

**One replica only:** a Mac's connection lives in one process, so a phone must reach the same one. Scaling out needs
routing by mac id first.

## Deploy (Woodpecker → Kargo → Argo CD, runbook `_common/docs/runbooks/20261020_01_cicd-woodpecker-kargo-argo.md`)

- **Build:** `.woodpecker/relay.yaml`. PRs touching `relay/` run `go vet` + `go test` + a secret scan of `relay/`. Every
  push to `develop` builds `oneroof/relay:oss-b<unix>-<sha12>` with Kaniko (the Dockerfile runs the tests again), signs
  it with cosign, scans it with Trivy and attests the SBOM.
- **Kargo project `oneroof-relay`** (`_common/infra/environments/platform/k8s/oneroof-relay.yaml`): Warehouse = oneroof
  develop + that image; staging promotes by itself, prod by hand; verification = cosign signature + `/api/health` reports
  the freight's sha12.
- **Argo CD** apps `oneroof-relay-staging` / `oneroof-relay-prod` → namespaces `oneroof-relay-{staging,prod}` on the
  platform cluster, from `gaurav8936/oneroof-deploy` `oneroof-relay/<stage>/` (Kargo writes it; never by hand).
- **Chart:** `relay/helm/oneroof-relay` (+ `values-staging.yaml` / `values-prod.yaml` for the hosts). TLS from
  cert-manager (`letsencrypt-prod`, HTTP-01 through Traefik), DNS A records `relay` and `relay.staging` in the
  `zibajoon.com` zone (Terraform `_common/infra/environments/platform`, `var.hostnames`).
- **Ship:** `bash ~/Projects/_common/scripts/ci/cicd-trace.sh --repo oneroof …` with a targeted `CICD_LIFT` (oneroof's live
  holds other sessions' work; never a Rule-4 reset of oneroof).
- **APNs key:** `bash relay/scripts/add-apns-key.sh` writes Secret `oneroof-relay-apns` (key.p8, key_id, team_id) in both
  namespaces from `$ONEROOF_KEY_DIR/*AuthKey_<KEYID>.p8` (the owner's private key folder). Rotate: new key file, run it again, revoke the
  old key in the developer portal.
- **Check it live:** `cd relay && go run ./cmd/relay-probe -url https://relay.zibajoon.com -want-push` (test Mac + test
  phone: frames both ways, limits, a push to a fake token that must come back `400 BadDeviceToken`; `-hold 90s` for
  proxy timeouts, `-ratelimit` for the per-IP limit).

## Tests

`go test -race ./...` (relay/server): framing and byte order, mac id, the hello proof (valid, wrong key, replayed,
low-order point), token buckets, IP table forgetting, push validation and payload, ES256 JWT (verified with the public
key) and its 50-minute cache, the soft cap once per UTC day; and over real WebSockets (httptest): health and info,
frames both ways (incl. a full 16 KB), two streams, unknown streams, close from either side, Mac gone → 4004, offline
→ 404, 5th stream → 429, oversized frames (phone and Mac) → 1009, text from a phone → 4002, short Mac frame, idle
close, per-IP limit, soft cap warns but traffic flows, hello refusals (wrong id, no header, silence), a second live Mac
refused, a dead (frozen) Mac replaced, the hourly stats line has no payload and no IP, pushes through a fake APNs over
HTTP/2 (path, topic, push type, JWT signature, payload) incl. BadDeviceToken passthrough, push validation and rate
limit, push disabled without a key, a phone cannot push, shutdown tells Macs 1001.
