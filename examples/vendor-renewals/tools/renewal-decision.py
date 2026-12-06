#!/usr/bin/env python3
"""Renewals example · The decide block of the contract-renewal recipe (a command block, plug-in slot contract).

Turns the proved renewal terms, the customer's rules and the fee change into one recommendation:
renew · renegotiate · terminate · person. The policy is data (data/register/renewal_policy.json), the order of the
checks is fixed below, and every reason is said. It recommends; procurement decides at the gate.

Reads from stdin (the engine's command input):
  input.carried["read_terms.fields"]    the fast reader's fields (value, confidence, needs_review, reasons)
  input.carried["second_read.fields"]   the strong reader's second read of the fields that failed (when it ran)
  input.carried["floors.review"]        the customer rules' review items (a policy rule that failed names its id)
  input.carried["price.price"]          the fee schedule, read by code (restricted)
  input.today                           the run's date (the trials rig's virtual clock)
Standard library only; deterministic for the same input.
"""
import datetime as dt
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load(rel, default):
    try:
        with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def merged_fields(carried):
    fields = {}
    for f in carried.get("read_terms.fields") or []:
        if isinstance(f, dict) and f.get("name"):
            fields[f["name"]] = f
    for f in carried.get("second_read.fields") or []:
        if isinstance(f, dict) and f.get("name"):
            fields[f["name"]] = dict(f, second_read=True)
    return fields


def date(s):
    try:
        return dt.date.fromisoformat(str(s)[:10])
    except ValueError:
        return None


def main():
    req = json.load(sys.stdin)
    inp = req.get("input") or {}
    carried = inp.get("carried") or {}
    policy = load("data/register/renewal_policy.json", {})
    rules = load("data/register/rules.json", {})
    vendors = {v.get("name"): v for v in load("data/register/vendors.json", {}).get("vendors", [])}
    floors = load("data/register/floors.json", {}).get("floors") or {}
    floor = float(floors.get("renewal", floors.get("default", 0.85)))
    # Policy rules are the value rules (a cap, an expected value). A confidence rule is about reading, not policy: the
    # second read settles it, and step 1 below already holds any term still below its floor.
    policy_rules = {r.get("id") for r in rules.get("rules", [])
                    if r.get("doc_type") == "renewal" and ("max_value" in r or "expect" in r or "max_age_days" in r)}

    fields = merged_fields(carried)
    val = {k: f.get("value") for k, f in fields.items()}
    vendor = val.get("vendor_name")
    reasons, decision = [], None

    # 1. A term nobody could prove is never decided by code.
    unresolved = sorted(k for k, f in fields.items()
                        if f.get("value") is None or f.get("needs_review") or float(f.get("confidence") or 0) < floor)
    missing = [k for k in policy.get("required_terms", []) if k not in fields]
    if unresolved or missing:
        decision = "person"
        reasons.append("terms not proved: " + ", ".join(unresolved + missing))

    # 2. The notice window.
    today = date(inp.get("today") or dt.date.today().isoformat())
    end = date(val.get("end_date") or "")
    notice_deadline = days_left = None
    if end is not None and isinstance(val.get("notice_days"), (int, float)):
        nd = end - dt.timedelta(days=int(val["notice_days"]))
        notice_deadline, days_left = nd.isoformat(), (nd - today).days
    if decision is None and days_left is not None and days_left < 0:
        decision = "person"
        reasons.append(f"the notice deadline {notice_deadline} has passed"
                       + (": the contract renews by itself" if val.get("auto_renew") else ""))

    # 3. The fee schedule (read by code; restricted).
    price = carried.get("price.price") or {}
    price_found = price.get("found")
    uplift = price.get("uplift_pct")
    annual = price.get("renewal_annual_usd")
    if decision is None and price_found is not True:
        decision = "person"
        reasons.append("no fee schedule in the contract: pricing is never guessed")

    # 4. The vendor register: a vendor Acme is leaving.
    stance = (vendors.get(vendor) or {}).get("renewal_stance")
    if decision is None and stance == "exit":
        decision = "terminate"
        reasons.append(f"{vendor} is marked exit in the vendor register ({(vendors.get(vendor) or {}).get('why', 'no reason given')})")

    # 5. Above procurement's approval limit: the recommendation stands, a person above procurement approves it.
    limit = float(policy.get("approval_limit_usd", 250000))
    over_limit = isinstance(annual, (int, float)) and annual > limit
    approver = policy.get("over_limit_approver", "controller") if over_limit else policy.get("approver", "procurement-lead")
    if over_limit:
        # The limit changes who approves, not what is recommended.
        reasons.append(f"renewal value {annual:,.0f} is over the {limit:,.0f} approval limit: the {approver} approves")

    # 6. The customer's rules that failed (a term longer than the cap …) and the fee change.
    hits = []
    for item in carried.get("floors.review") or []:
        for r in item.get("reasons") or []:
            rid = str(r).split(":", 1)[0]
            if rid in policy_rules and rid not in hits:
                hits.append(rid)
    max_uplift = float(policy.get("max_uplift_pct", 5))
    if decision is None and (hits or (isinstance(uplift, (int, float)) and uplift > max_uplift)):
        decision = "renegotiate"
        if hits:
            reasons.append("policy rule(s) failed: " + ", ".join(hits))
        if isinstance(uplift, (int, float)) and uplift > max_uplift:
            reasons.append(f"fee change {uplift:+.2f}% is over the {max_uplift:.0f}% cap")

    if decision is None:
        decision = "renew"
        reasons.append(f"terms proved, notice deadline {notice_deadline} in {days_left} days, fee change "
                       f"{uplift:+.2f}% within the {max_uplift:.0f}% cap")

    if days_left is not None and 0 <= days_left <= int(policy.get("urgent_days", 30)):
        reasons.append(f"urgent: {days_left} days to the notice deadline")

    print(json.dumps({
        "result": "ok",
        "summary": f"{decision}: " + "; ".join(reasons),
        "outputs": {"fields": [fields[k] for k in sorted(fields)], "decision": decision, "approver": approver,
                    "recommendation": {"decision": decision, "approver": approver, "reasons": reasons, "vendor": vendor,
                                       "notice_deadline": notice_deadline, "days_left": days_left,
                                       "auto_renew": val.get("auto_renew"), "uplift_pct": uplift}},
    }, sort_keys=True))


if __name__ == "__main__":
    main()
