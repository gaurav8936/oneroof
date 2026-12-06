#!/usr/bin/env python3
"""Renewals example · The price block of the contract-renewal recipe (a command block, plug-in slot contract).

Pricing is restricted data at Acme: it never goes to a model, hosted or not. This block is code. It reads the
fee schedule that `split_schedule` cut out of the contract text (Blueprint v2: the only block that ever sees the fees)
and answers the current and renewal annual fees, the change in percent, and the exact lines it read them from.

stdin:  {"role", "input": {"block", "case": {...}, "carried": {"split_schedule.schedule": {"lines"},
         "split_schedule.document": {"text"}, "read_terms.fields": [...]}}}
stdout: {"result": "ok", "outputs": {...}, "summary": "..."}

A contract with no fee schedule is not guessed: the outputs say so (`price.found: false`) and the decision block
sends the case to a person. Standard library only; deterministic.
"""
import json
import re
import sys

FEE = re.compile(r"^(Current|Renewal) annual fee:\s*USD\s*([0-9][0-9,]*(?:\.[0-9]{2})?)\s*$", re.I | re.M)


def main():
    req = json.load(sys.stdin)
    inp = req.get("input") or {}
    case = inp.get("case") or {}
    carried = inp.get("carried") or {}
    ref = next((a.get("ref") for a in case.get("attachments") or [] if a.get("kind") == "document"), None)
    schedule = carried.get("split_schedule.schedule") or {}
    if not ref or not isinstance(schedule, dict):
        print(json.dumps({"result": "ok", "summary": "no contract and no fee schedule handed over: no price read",
                          "outputs": {"price": {"found": False, "quotes": []}}}))
        return
    # The fees come only from the schedule split_schedule handed over; the vendor check reads the readers' text.
    text = "\n".join(schedule.get("lines") or [])
    shown = ((carried.get("split_schedule.document") or {}).get("text")) or ""
    fees = {}
    quotes = []
    for m in FEE.finditer(text):
        fees[m.group(1).lower()] = float(m.group(2).replace(",", ""))
        quotes.append(m.group(0).strip())
    if "current" not in fees or "renewal" not in fees:
        print(json.dumps({"result": "ok", "summary": f"{ref}: no fee schedule with a current and a renewal fee",
                          "outputs": {"price": {"found": False, "quotes": quotes}}}))
        return
    # The schedule is used only for the vendor the reader found in this contract (the proved terms, carried).
    vendor = next((f.get("value") for f in ((req.get("input") or {}).get("carried") or {}).get("read_terms.fields") or []
                   if isinstance(f, dict) and f.get("name") == "vendor_name"), None)
    if vendor and vendor.lower() not in shown.lower():
        print(json.dumps({"result": "ok", "summary": f"{ref}: the fee schedule does not belong to {vendor}",
                          "outputs": {"price": {"found": False, "quotes": quotes, "vendor": vendor}}}))
        return
    cur, new = fees["current"], fees["renewal"]
    pct = round((new - cur) / cur * 100, 2) if cur else None
    print(json.dumps({
        "result": "ok",
        "summary": f"{ref}: fee schedule read by code (restricted, no model): change {pct:+.2f}%",
        "outputs": {"price": {"found": True, "current_annual_usd": cur, "renewal_annual_usd": new,
                              "uplift_pct": pct, "quotes": quotes, "vendor": vendor}},
    }, sort_keys=True))


if __name__ == "__main__":
    main()
