# One Roof help: Ship targets, deploy a package from Ship

**Status:** LIVE (next release) · **Date:** 2026-12-10

> **One line:** build a system in a studio project, package it in Ship, and deploy that package to a target with `roof ship deploy`; the target's kind is One Roof's, its adapter config lives with the system it deploys to, and every deploy can be rolled back.

## Goal

The studio's last stage, Ship, used to stop at the package and the promotion record. A **target** takes the package the rest of the way: it publishes the package into the system that runs it, rolls it out through that system's own pipeline, reads back its health, and keeps a history you can roll back along. The CLI (`roof ship`) is the contract; Ship › Targets in the app shows what it did.

## Words

| Word | Means |
|---|---|
| **Package** | One folder built from the project: the playbooks (in the runtime's format), the templates they bind, the contract refs, the routing policy and thresholds, Train's router model when there is one, the engine version pin, and a content hash. `package.json` describes it and records the gates. |
| **Target** | Where a package is deployed: a **kind** plus an **adapter config**. |
| **Kind** | How One Roof deploys. Today one: `gitops-argo`, a Kubernetes app synced by Argo CD from Git. |
| **Adapter config** | A YAML file that lives in the deployed system's repo: which repo, where the package goes in it, the lock, and three commands (ship, rollback, health). Nothing company-specific is in One Roof. |
| **Rollout** | One deploy, rollback or move, with the package, the revision it ran as, the PR and the health read after it. |

## What goes in a package

A project says what it packages in `ship/package.yaml`:

```json
{"format": "oneroof-package/1", "id": "proposal-desk", "version": "auto",
 "playbooks": "ship/package/playbooks", "templates": "ship/package/templates",
 "policy": "ship/package/policy.yaml", "router_model": "train/registry/router.joblib"}
```

- `version: auto` is the highest playbook version. A new playbook version is a new file (`<id>@<version>.yaml`); old versions stay and ship too.
- The contract is referenced by id and version (taken from each playbook's `final_contract`); the runtime holds the schema.
- The engine pin comes from the target (`engine: {name, pin}`), so the same project can ship to two engines.
- The content hash is sha256 over every file but `package.json` (`<path>\0<sha256>\n` per file, in path order). The runtime recomputes it, so a deploy is checked end to end.

**Gates.** Building a package runs the studio's gates through the Harness: the **exam bar**, the **package check** and the **Ship-gate trials**, plus the package's own data check (every bound template present, nothing that looks like a key). A gate with no data yet (no exam run, trials never run in real) is **skipped and the reason recorded** in `package.json`; a gate that fails on real evidence stops the deploy.

## The `gitops-argo` kind

1. **publish:** build the package and record the gates.
2. **pr:** in a worktree of the app repo that only One Roof uses, write the package at the config's `package.path` on a fresh branch from `repo.base`, commit, push, open a PR (`gh`).
3. **merge:** `gh pr merge --squash`, or leave it to the ship command (`pr.merge: ship-command`).
4. **ship:** run the target's ship command. It builds the images and moves the GitOps overlay; Argo CD syncs.
5. **health:** run the health command until it reports the package's version and hash, and healthy.

The whole deploy holds the target's **ship lock** (`lock.file`; shlock-compatible: the file holds the holder's pid, a dead holder's lock is taken over), so it never runs beside another ship to the same place.

**Command contract.** Commands run in the worktree's root. One Roof fills `{pr}`, `{what}`, `{revision}`, `{package_version}`, `{package_hash}` (shell-quoted). The ship and rollback commands end with a JSON line naming the `revision` they deployed; the health command's last line is `{"healthy": bool, "revision": "...", "package": {"version": "...", "hash": "..."}, "playbooks": [...], "detail": "..."}`. Secrets stay by reference: One Roof passes none to the commands and refuses a package file that looks like a key.

## Commands

```bash
roof ship targets                               # every target: kind, what it serves, version, health, last rollout
roof ship targets add <repo>/…/target.yaml      # register an adapter config (kept where it is)
roof ship targets default <project> <id>        # when more than one target serves a project
roof ship package <project> [--out DIR]         # build the package only; prints the hash and the gates
roof ship deploy <project> [--target ID] [--dry-run] [--what TEXT]
roof ship rollback [<project>] [--to ROLLOUT]   # previous healthy rollout, or a named one (forward too)
roof ship status                                # read health now
roof ship history                               # rollouts, newest first
```

**Target selection is automatic:** `--target`, else the project's default (`ship/targets.yaml` `default:`, or `roof ship targets default`), else the only registered target that serves the project.

**Deploying an unchanged package:** if the target already runs it, nothing happens; if it is already in the base branch but not running (after a rollback), One Roof ships the base branch as it is, so newer work others shipped from that branch is not rolled back. To move to one exact earlier rollout, use `roof ship rollback --to <rollout>`.

**Rollback on a shared environment** moves the whole revision: anything else shipped after it goes back too until the next ship. Roll forward soon after.

State lives in `~/.config/oneroof/ship/`: `targets.json`, `state/<target>.json` (health and rollouts), `packages/<id>/<version>-<hash>/` (every package deployed), `logs/<target>/`.

## Ship › Targets in the app

Ship has a fourth tab, **Targets**: one card per target with its kind, what it serves, the version and hash it runs, the revision, the playbooks, the last health reading, the last rollout and the recent ones. **Refresh** re-reads the state; the app never deploys by itself (run `roof ship deploy`, or ask an agent to).

## Worked example: the Proposal desk

`examples/proposal-desk` (archetype 4, playbook → HTML) carries a package: `ship/package/playbooks/services-sales-proposal@<version>.yaml`, the Brightline brand and price-list templates, and the v0 policy. The playbook exists twice on purpose:

| `data/playbooks/services-sales-proposal.md` | `ship/package/playbooks/services-sales-proposal@1.1.0.yaml` |
|---|---|
| the authoring page people read and the stand-in agents cite | the runtime form an engine loads |
| front matter `version: "2.1"` (the page's edition) | `version: 1.1.0` (SemVer; the package version) |
| *Required sections* | `sections` (id, title, word bounds, guidance) |
| *Rules* 1–7 | `rules` (plus the 30-day hold and sign-off) |
| discounts in the rules | `discount_policy` |
| `length_words: [250, 1600]` | `length_words: {min, max}` |
| the price list `data/price-list.yaml` | `templates.price_list` → `templates/brightline-price-list@2026-12/` |

Change the playbook by adding a new YAML version, then `roof ship deploy proposal-desk`. With one target registered that serves `proposal-desk`, it is picked by itself.

## Limits

- One kind so far (`gitops-argo`); the adapter interface (three commands and a JSON line each) is meant for more.
- The PR and merge steps use GitHub (`gh`).
- The gates need a `oneroof-harness` build (a checkout's `app/.build`, the app, or `ONEROOF_HARNESS_BIN`); without one they are skipped with that reason.
- No router model ships until Train has written one; the package records the skip.
