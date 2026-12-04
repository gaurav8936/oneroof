# Ship: package, promote, deploy, roll back

**Status:** AS BUILT (2.0.13; install shown as command/target/smoke in 2.0.14) · **Date:** 2026-12-03 · **Linear:**
LAB-2482 (stage 6, 14 capabilities) · **Overview:** `00_studio-overview.md`

> **One line:** Ship decides whether a version of the system may move on, and keeps the way back open. One Roof
> **checks the system's package** (pinned images, no secrets, configuration from env, exams named, an install path),
> **allows promotion only when every gated exam passes and the package is clean**, shows **where the system is
> deployed**, and keeps **every downloaded bundle by version**, so rolling back means installing the previous one.

Screenshots: `design/screens/20261203_studio-current-state/13_ship-*.png`.

Ship sits in the rail's RUN group, after Resources: it's where Build hands over to operations.

## 1. What the place shows

| Card | What | System call |
|---|---|---|
| **Package · name version** | customer, images and their tags, install (command, target, smoke test), then the five checks with ✓ or ✕ | `GET /package` (`manifest`) |
| **Promote · allowed / blocked** | the promotion decision and, when blocked, every reason | reads `/package` and `/evals` |
| **Deploys** | each place the system runs: target, kind, path, URL | `GET /deploys` |
| **Bundles** | downloaded bundles by version, size and date; **Download this version**; **Show in Finder**; how to install on a VM | `GET /package/bundle` |
| Capabilities | the stage's 14 with evidence | overview § 5 |

## 2. Package checks

**`PackageChecks.run(manifest)`** (`StudioChecks.swift`) reads the system's manifest and returns five findings:

| Check | Passes when | Detail on failure |
|---|---|---|
| **Pinned images** | every image has a fixed tag or an `@sha256:` digest; no `latest`, no missing tag; at least one image listed | "floating: api, worker" or "no images listed" |
| **No secrets in the package** | no key- or token-shaped value anywhere in the manifest (API keys `sk-…`, cloud access keys, private-key blocks, chat-bot tokens, code-host tokens) | "N secret-looking value(s)" |
| **Configuration from env** | an `env` section names the settings | "no env section" |
| **Exams that must pass** | the manifest names its exams | "no exams named" |
| **Install path** | an `install` section exists | "no install section" |

The secret check scans the manifest's whole text, so a secret hidden in a nested field or a comment is still found.
It finds shapes, not meaning, which is why the manifest must also name its settings as env (values come from the
environment at install, never from the package).

## 3. Promotion

**`PromotionGate.decide(exams:package:)`**: a version may move to the next place only when:

1. at least one exam with a must-pass bar has run (otherwise "no exam with a must-pass bar has run");
2. every gated exam passes, judged by One Roof from the counts (`04_evals.md` § 5; a bar with no data fails);
3. every package check passes.

When blocked, the card lists every reason, not just the first, so all of them can be fixed in one pass. When allowed,
it says the version may move from staging to production **once staging verifies it**: promotion is permission, not
deployment. Moving a version is the system's own release path.

## 4. Deploys

`GET /deploys` lists where the system runs. For Acme Lab: hosted staging, hosted production, and a customer VM. Each
shows its target, kind, path and URL. Deploys are read-only in One Roof.

## 5. Bundles and rollback

**`BundleStore`** (`StudioTrain.swift`) keeps downloaded install bundles in `studio-bundles/<system>/`, one file per
version.

- **Download this version** fetches `GET /package/bundle` (raw bytes) and saves it under the manifest's version.
- The list is newest first, with size and date.
- **Rollback is an install of the previous bundle.** On a VM: copy the bundle, untar it, run `./install.sh`, which
  runs a pre-flight check, pulls the pinned images, starts, and runs the smoke test.

That's the blueprint's *One-step rollback*: the previous version is always one install away, on this Mac, even when
the hosted registry is unavailable.

## 6. Capabilities (stage 6, 14)

On Acme Lab: **10 of 14 provided, 7 live, 3 One Roof, 4 missing**.

| Capability | Status | Evidence |
|---|---|---|
| Package manifest, Install script, Configuration and secrets, Images and charts | live | fields in `/package` |
| Control-plane console | live | `/control` answers |
| Hosted service, On the customer's premises | live | `/deploys` lists them |
| Promotion rules, Pinned models, One-step rollback | One Roof | `PromotionGate`, the model registry, `BundleStore` |
| Canary and shadow, Signing and SBOM | **missing** | LAB-2472 (engine) |
| Migrations | **missing** | LAB-2489 (engine) |
| Compliance and agreements | **missing** | LAB-2475 (engine) |

## 7. Decisions

| Decision | Why |
|---|---|
| Promotion is a decision in the studio; the move is the system's release | One Roof never deploys a customer's system |
| Every reason listed when blocked | fix them all at once |
| Secrets checked by shape across the whole manifest | a nested secret is still a leak |
| Bundles kept locally by version | rollback works even when the hosted side doesn't |
| Ship is in RUN, not BUILD | it hands the system to operations |

## 8. Open items

- Engine: canary and shadow, signing and SBOM (LAB-2472), migrations (LAB-2489), compliance (LAB-2475).
- Installing a bundle onto a VM from One Roof (today: copy it and run `install.sh` there).
- Old bundles are kept with no cap; a retention rule (keep the last N) isn't built yet.

## 9. Code

`OneRoofCore/StudioChecks.swift` (`PackageChecks`, `PromotionGate`), `OneRoofCore/StudioTrain.swift` (`BundleStore`),
`OneRoof/UI/V2/V2Studio.swift` (`StudioShip`). Tests: `StudioTests`.
