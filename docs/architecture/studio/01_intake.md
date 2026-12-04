# Intake: how requests come in, and the contract that decides what happens to them

**Status:** AS BUILT (2.0.13 studio, 2.0.15 contract designer) · **Date:** 2026-12-03 · **Linear:** LAB-2477 (stage 1,
15 capabilities), LAB-2453 (contract designer) · **Overview:** `00_studio-overview.md`

> **One line:** Intake is where a request first meets the system. The **contract** says which requests the system
> takes (use cases), how it recognises them (intents, keywords, examples), and what it does with each: route to
> agents, hand to a person, or refuse. In One Roof you **send a real request** and see every decision the system made,
> **switch use cases and controls**, and **design the contract** itself, checking it against the runtime's own rules
> before it ships.

Screenshots: `design/screens/20261203_studio-current-state/05_intake-*.png`.

## 1. Why Intake is its own stage

Most agent failures start before an agent runs: a request that should have gone to a person, a restricted action
taken automatically, an attachment that was never read. The blueprint puts these decisions in one place, in front of
everything else, and makes them a written contract the customer can read and agree to. One Roof's job is to make that
contract easy to write, to try, and to prove.

## 2. What the place shows (top to bottom)

| Section | What | System call |
|---|---|---|
| System bar | which system, reachable, Refresh, Add a system | every read endpoint (overview § 4) |
| **Try a request** | channel, sender, text, attachments; checks first, then sends | `POST /intake` |
| **Answer** | the decision with its reason, intents with scores, restrictions hit, controls applied, safety checks, file hash, document reader verdict | from the answer |
| **Use cases** | the system's menu with recipe, channels, data class, and an on/off switch | `GET /intake/use-cases`; switch = `PUT /control {use_cases: {id: on}}` |
| **Intents** | each intent with its risk; restricted ones marked; the route threshold in the title | `GET /intake/intents` |
| **Customer controls** | stop switch, small-model refinement, thresholds, approval limits, budgets, data classes | `GET /control`; switches = `PUT /control` |
| **Audit** | the newest entries (kind, actor, subject, detail) | `GET /audit?limit=20` |
| **Design a contract** | the contract designer (§ 5) | reads intake endpoints; writes files only |
| Capabilities | the stage's 15 capabilities with evidence | overview § 5 |

## 3. Try a request

**`IntakeRequest`** (`OneRoofCore/StudioChecks.swift`) is the one shape every channel is turned into. One Roof checks
it **before** it leaves (the blueprint's *Request schemas* capability), so a malformed request never reaches the
system:

| Check | Rule |
|---|---|
| Channel | one of `rest`, `upload`, `mailbox`, `webhook` |
| Content | text or at least one attachment |
| Size | text ≤ 20,000 characters; each file ≤ 25 MB |
| Mailbox | needs the sender's address (contains `@`) |
| Upload | needs a file |
| Files | each one readable |

Problems are listed in plain words, and **Send** stays off until there are none. The body carries attachments as
`content_b64` with their name and type.

**The answer** (`IntakeAnswer` view) shows:

- **Decision:** route (to a recipe), person, or refuse, with the reason in the system's words.
- **Intents:** each with its score; the ones above the threshold are marked present.
- **Restrictions hit:** the restricted intents that matched.
- **Controls applied:** which customer switches changed the outcome (stop switch, a use case turned off, an approval
  limit).
- **Safety checks:** every input-safety check with its result (`input_safety.checks`).
- **Files:** each attachment's hash; for a PDF, the document reader's verdict.

The newest answer is kept in `StudioCenter.lastIntake` and joins the snapshot. Capabilities whose evidence is an
`intake(field)` probe show **UNPROVEN** until one request has been sent, and LIVE afterwards if the field is there.

## 4. Controls and use cases

**`ControlsCard`** shows the customer's switches and limits as the system reports them in `/control`. Each switch writes
`PUT /control` with just that key; the system records the change in its audit log, and the card refreshes from the
system (One Roof never assumes a write worked).

A **use case's switch** turns it on or off on the system (`use_cases: {id: true|false}`). A request for a use case
that's off is answered by the system's own rule (normally a refusal with the reason), so the effect shows the next
time you try a request.

## 5. Design a contract (LAB-2453, 2.0.15)

### 5.1 The model

`OneRoofCore/IntakeContract.swift`:

```
IntakeContract   system · threshold (default 0.85) · useCases · intents
ContractUseCase  id · title · description · recipe (nil = restricted) · channels · restricted
ContractIntent   id · useCase · description · risk (low|medium|high) · decision (route|person|refuse)
                 · keywords (lower-case substrings) · examples (messages that must be recognised)
```

Examples become the **first golden items** for the intake exam (see `04_evals.md`).

### 5.2 Where a contract starts

- **From the connected system:** `IntakeContract.from(system:useCases:intents:)` reads `/intake/use-cases` and
  `/intake/intents`.
- **A starter:** one routable use case (`main`, maker → checker, REST and upload), one restricted use case, and three
  intents: `main_request`, `payment_change` (high risk, goes to a person) and `out_of_scope` (refuse).
- **A file:** a contract saved before (`contract.json`).

### 5.3 The checks (as you type)

`problems` lists everything wrong, in plain words. **Export** stays off until the list is empty.

| Rule | Why |
|---|---|
| Ids unique, lower-case letters, digits, `_`, `-` | the runtime keys files by them |
| Every intent's use case exists | no orphan intents |
| Decision ∈ route/person/refuse; risk ∈ low/medium/high | the runtime's vocabulary |
| A routable use case names a recipe | a route needs a team to run |
| Channels are some of the four | matches `IntakeRequest` |
| **A restricted use case's intents never route** | a person or a refusal, never an agent |
| **A high-risk intent never routes** | high risk goes to a person |
| Every intent has a keyword and ≥ 2 examples | it can be recognised and tested |
| An `out_of_scope` intent exists | every system needs a real "none of these" |
| Threshold between 0.3 and 0.99 | outside that, everything or nothing matches |

### 5.4 Scoring: the runtime's own rule, reproduced

The designer must predict what the runtime will do, so it uses the **same keyword rule** as Acme Lab's intake:

- A keyword that is a phrase (or a long word) weighs **0.6**; a short word weighs **0.45**.
- Hits combine as a noisy-or: `score = 1 − Π(1 − wᵢ)`.
- An intent is **present** when its score reaches the threshold; when none does, the **best** one is reported.

`tryExamples()` runs every example and reports one of three results:

| Result | Meaning |
|---|---|
| Recognised | its intent is present (≥ threshold) |
| Best guess only | its intent is the top score but below the threshold (the runtime would hand it to its refinement model or a person) |
| Missed | another intent wins |

The designer shows the counts and each example's result, so a contract is tuned before it ships. `IntakeContractTests` pins the weights; a change in the runtime’s rule has to be copied here.

### 5.5 Export

`export(to:)` writes three files into the folder you choose:

- `use_cases.json` and `intents.json`, in the runtime's own shape (`registry()`): the files a system reads at start.
- `contract.json`, the contract itself, to edit again later.

One Roof never writes into the system's repo or pushes a contract live. Installing the files is the system owner's
step, through the system's own release process.

## 6. Capabilities (stage 1, 15)

On Acme Lab: **15 of 15 provided, 14 live, 1 One Roof** (Request schemas, provided by `IntakeRequest`). The others are
proved by the intake answer (decision, intents, safety checks, file hashes, document reader), the use-case and intent
registries, controls, and the audit log.

## 7. Decisions

| Decision | Why |
|---|---|
| Validate the request in One Roof before sending | the blueprint's request schema is a studio guarantee too; a bad request never reaches the customer's system |
| Controls write through the system's API, never to its files | the system records the change in its own audit log |
| The designer reproduces the runtime's scoring rule exactly | a contract that passes in the studio must behave the same in production |
| Restricted and high-risk intents can't route | a safety floor no contract can lower |
| Export to files, never push | the system owner installs contracts through their own release |

## 8. Open items

- Model-based intent recognition (the runtime's refinement step) isn't simulated in the designer; "best guess only"
  marks where it would apply.
- A diff between a designed contract and the running one is not yet shown.
- Mailbox and webhook channels are tried through the same `POST /intake`; a real mailbox connection is the system's
  part.

## 9. Code

`OneRoofCore/StudioChecks.swift` (`IntakeRequest`), `OneRoofCore/IntakeContract.swift`, `OneRoof/UI/V2/V2Studio.swift`
(`StudioIntake`, `IntakeAnswer`, `ControlsCard`, `ContractDesigner`). Tests: `StudioTests`, `IntakeContractTests`.
