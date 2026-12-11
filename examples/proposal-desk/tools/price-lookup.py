#!/usr/bin/env python3
"""Proposal desk · price lookup (code, no model). Brightline Studio and its price list are fictitious.

One JSON request on stdin: {"sku": "seo-audit"} or {"query": "website"} (words matched against the list's names), and
optionally {"price_list": "brightline-price-list@2026-12"}. One JSON answer on stdout:
  {"result": "ok" | "not_found", "outputs": {"items": [{sku, name, unit, price, currency, price_source}]}, "summary"}
The list is the package's bound template (ship/package/templates/<id>@<version>/price_list.yaml), never a copy.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT = "brightline-price-list@2026-12"


def load(ref: str) -> dict:
    p = ROOT / "ship" / "package" / "templates" / ref / "price_list.yaml"
    out, cur = {"services": []}, None
    for line in p.read_text().splitlines():       # the file's own small YAML: flow maps under services/discounts
        s = line.strip()
        if s.startswith("#") or not s:
            continue
        m = re.match(r"^(id|version|currency):\s*\"?([^\"]+)\"?$", s)
        if m:
            out[m.group(1)] = m.group(2)
        elif s in ("services:", "discounts:"):
            cur = s[:-1]
        elif s.startswith("- {") and cur == "services":
            row = dict(kv.split(": ", 1) for kv in re.findall(r"(\w+: [^,}]+(?:\([^)]*\))?[^,}]*)", s[3:-1]))
            row = {k.strip(): v.strip() for k, v in row.items()}
            row["price"] = float(row["price"])
            out["services"].append(row)
    return out


def main() -> int:
    req = json.loads(sys.stdin.read() or "{}")
    ref = req.get("price_list") or DEFAULT
    try:
        pl = load(ref)
    except OSError:
        print(json.dumps({"result": "not_found", "outputs": {"items": []}, "summary": f"no price list {ref} in the package"}))
        return 0
    rows = pl["services"]
    if req.get("sku"):
        hits = [r for r in rows if r["sku"] == req["sku"]]
    else:
        words = [w for w in re.findall(r"[a-z0-9]+", str(req.get("query", "")).lower()) if len(w) > 2]
        hits = [r for r in rows if words and all(w in (r["name"] + " " + r["sku"]).lower() for w in words)]
    items = [{"sku": r["sku"], "name": r["name"], "unit": r["unit"], "price": r["price"],
              "currency": pl.get("currency", "USD"), "price_source": ref} for r in hits]
    what = req.get("sku") or req.get("query") or "nothing"
    print(json.dumps({"result": "ok" if items else "not_found", "outputs": {"items": items},
                      "summary": f"{len(items)} item(s) for {what!r} from {ref}"}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
