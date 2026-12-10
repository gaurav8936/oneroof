#!/usr/bin/env python3
"""Proposal desk · HTML checks (code, no model). Brightline Studio is fictitious; every input is synthetic.

The code checks archetype 4 runs before any rubric critique (initiative "Intelligent model routing", step 7):

  valid       the HTML parses: a doctype, html/head/title/body, every non-void tag closed in order
  sections    every section the playbook requires is there, as <section id="…">, in the playbook's order
  prices      every currency amount comes from the price list: a pricing row is unit price x quantity of a listed
              service, the total is the rows' sum less one listed discount, and any amount in the prose is one of those
  placeholders no template marker ({{…}}), TBD, TODO, "[insert", lorem ipsum, XXX
  links       internal links point at an id in the page; external links only to brightline.example
  length      the visible words are within the playbook's bounds (front matter `length_words: [min, max]`)

Two ways to run it:

  python3 tools/html-checks.py proposal.html [--playbook services-sales-proposal]   # a file; prints the report
  echo '{"carried": {"html.html": "…", "match.playbook": {…}}}' | python3 tools/html-checks.py   # a command block

As a command block (One Roof's plug-in slot contract: one JSON request on stdin, one answer on stdout) it reads the
carried outputs `html.html` and `match.playbook` and answers {result: ok|escalate, outputs: {failures, checks}, summary}.
Exit code: 0 = every check passed, 1 = a check failed, 2 = usage.
"""
import json
import re
import sys
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}
PLACEHOLDERS = [(r"\{\{", "{{"), (r"\}\}", "}}"), (r"\bTBD\b", "TBD"), (r"\bTODO\b", "TODO"), (r"\[insert", "[insert"),
                (r"lorem ipsum", "lorem ipsum"), (r"\bXXX\b", "XXX"), (r"<client>", "<client>"), (r"\[client", "[client")]
AMOUNT = re.compile(r"\$\s?(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{2}))?")


def load_json(rel):
    return json.loads((ROOT / rel).read_text(encoding="utf-8"))


def front_matter(md):
    """The playbook's front matter as a dict (simple `key: value` lines; lists in [a, b])."""
    m = re.match(r"^---\n(.*?)\n---\n", md, re.S)
    out = {}
    for line in (m.group(1).splitlines() if m else []):
        if ":" not in line:
            continue
        k, v = line.split(":", 1)
        v = v.strip().strip('"')
        if v.startswith("[") and v.endswith("]"):
            v = [x.strip().strip('"') for x in v[1:-1].split(",") if x.strip()]
        out[k.strip()] = v
    return out


def playbook(pid):
    path = ROOT / "data" / "playbooks" / f"{pid}.md"
    md = path.read_text(encoding="utf-8")
    fm = front_matter(md)
    req = re.search(r"## Required sections\n(.*?)\n## ", md, re.S)
    ids = re.findall(r"^- `([a-z0-9-]+)`", req.group(1) if req else "", re.M)
    lo, hi = (int(x) for x in fm.get("length_words", ["0", "100000"]))
    return {"id": pid, "version": fm.get("version"), "sections": ids, "length": [lo, hi]}


class Walk(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack, self.errors, self.tags, self.ids, self.sections, self.links = [], [], set(), set(), [], []
        self.rows, self.total, self.text, self._row, self._skip = [], None, [], None, 0

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        self.tags.add(tag)
        if "id" in a:
            self.ids.add(a["id"])
        if tag == "section" and a.get("id"):
            self.sections.append(a["id"])
        if tag == "a" and a.get("href"):
            self.links.append(a["href"])
        if tag == "tr" and a.get("data-code"):
            self._row = {"code": a["data-code"], "qty": a.get("data-qty", "1"), "cells": []}
        if tag == "tr" and "data-total" in a:
            self.total = {"discount": a.get("data-discount") or None, "cells": []}
            self._row = self.total
        if tag in ("style", "script"):
            self._skip += 1
        if tag not in VOID:
            self.stack.append(tag)

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        if tag in ("style", "script"):
            self._skip = max(0, self._skip - 1)
        if not self.stack or self.stack[-1] != tag:
            self.errors.append(f"</{tag}> closes <{self.stack[-1] if self.stack else 'nothing'}>")
            if tag in self.stack:
                while self.stack and self.stack.pop() != tag:
                    pass
            return
        self.stack.pop()
        if tag == "tr" and self._row is not None:
            if self._row is not self.total:
                self.rows.append(self._row)
            self._row = None

    def handle_data(self, data):
        if self._skip:
            return
        self.text.append(data)
        if self._row is not None and data.strip():
            self._row["cells"].append(data.strip())


def money(s):
    m = AMOUNT.search(s)
    return None if not m else float(m.group(1).replace(",", "") + "." + (m.group(2) or "00"))


def check(html, pid):
    pb = playbook(pid)
    prices = load_json("data/price-list.yaml")
    listed = {s["code"]: s for s in prices["services"]}
    discounts = {d["code"]: d["percent"] for d in prices["discounts"]}
    w = Walk()
    w.feed(html)
    w.close()
    failures, checks = [], {}

    # valid
    bad = list(w.errors)
    if not html.lstrip().lower().startswith("<!doctype html"):
        bad.append("no <!doctype html>")
    for t in ("html", "head", "title", "body"):
        if t not in w.tags:
            bad.append(f"no <{t}>")
    if w.stack:
        bad.append("unclosed: " + ", ".join(f"<{t}>" for t in w.stack))
    checks["valid"] = not bad
    failures += [f"valid: {b}" for b in bad]

    # sections
    missing = [s for s in pb["sections"] if s not in w.sections]
    present = [s for s in w.sections if s in pb["sections"]]
    order_ok = present == [s for s in pb["sections"] if s in present]
    checks["sections"] = not missing and order_ok
    failures += [f"sections: `{s}` is required by {pid} v{pb['version']}" for s in missing]
    if not order_ok:
        failures.append(f"sections: not in the playbook's order ({', '.join(present)})")

    # prices
    price_fail, allowed = [], set()
    subtotal = 0.0
    for r in w.rows:
        s = listed.get(r["code"])
        if not s:
            price_fail.append(f"row {r['code']} is not a service on the price list")
            continue
        try:
            qty = float(r["qty"])
        except ValueError:
            price_fail.append(f"row {r['code']}: quantity {r['qty']} is not a number")
            continue
        amounts = [money(c) for c in r["cells"] if money(c) is not None]
        want = s["price"] * qty
        allowed |= {float(s["price"]), float(want)}
        subtotal += want
        if float(s["price"]) not in amounts:
            price_fail.append(f"row {r['code']}: the unit price is not the list's ${s['price']:,}")
        if float(want) not in amounts:
            price_fail.append(f"row {r['code']}: the amount is not ${s['price']:,} x {qty:g}")
    if w.rows:
        d = (w.total or {}).get("discount")
        if d and d not in discounts:
            price_fail.append(f"discount {d} is not on the price list")
        pct = discounts.get(d, 0) if d else 0
        total = round(subtotal * (100 - pct) / 100, 2)
        allowed |= {total, round(subtotal, 2), round(subtotal - total, 2)}
        got = [money(c) for c in (w.total or {}).get("cells", []) if money(c) is not None]
        if not w.total:
            price_fail.append("the pricing table has no total row (data-total)")
        elif total not in got:
            price_fail.append(f"the total is not the rows' sum less {pct} % (${total:,.2f})")
    for m in AMOUNT.finditer(" ".join(w.text)):
        v = float(m.group(1).replace(",", "") + "." + (m.group(2) or "00"))
        if v not in allowed:
            price_fail.append(f"{m.group(0)} is not a price from the list, a row amount or the total")
    checks["prices"] = not price_fail
    failures += [f"prices: {p}" for p in dict.fromkeys(price_fail)]

    # placeholders
    hits = [label for p, label in PLACEHOLDERS if re.search(p, html, re.I)]
    checks["placeholders"] = not hits
    failures += [f"placeholders: {h} found" for h in hits]

    # links
    link_fail = []
    for href in w.links:
        if href.startswith("#"):
            if href[1:] not in w.ids:
                link_fail.append(f"{href} points at no id in the page")
        elif href.startswith("mailto:"):
            continue
        elif not re.match(r"^https://([a-z0-9-]+\.)*brightline\.example(/|$)", href):
            link_fail.append(f"{href} is outside brightline.example")
    checks["links"] = not link_fail
    failures += [f"links: {l}" for l in link_fail]

    # length
    words = len(re.findall(r"[A-Za-z0-9][A-Za-z0-9'’-]*", " ".join(w.text)))
    lo, hi = pb["length"]
    checks["length"] = lo <= words <= hi
    if not checks["length"]:
        failures.append(f"length: {words} words, the playbook allows {lo}–{hi}")

    return {"playbook": pid, "version": pb["version"], "words": words, "checks": checks, "failures": failures}


def main(argv):
    if len(argv) > 1 and argv[1] in ("-h", "--help"):
        print(__doc__)
        return 0
    if len(argv) > 1:
        args = argv[1:]
        pid = "services-sales-proposal"
        if "--playbook" in args:
            i = args.index("--playbook")
            if i + 1 >= len(args):
                print("usage: html-checks.py FILE.html [--playbook ID]", file=sys.stderr)
                return 2
            pid = args[i + 1]
            del args[i:i + 2]
        if len(args) != 1:
            print("usage: html-checks.py FILE.html [--playbook ID]", file=sys.stderr)
            return 2
        report = check(Path(args[0]).read_text(encoding="utf-8"), pid)
        print(json.dumps(report, indent=2))
        return 0 if not report["failures"] else 1
    req = json.loads(sys.stdin.read() or "{}")
    carried = (req.get("input") or req).get("carried") or {}
    html = carried.get("html.html")
    pb = carried.get("match.playbook") or {}
    pid = pb.get("id") if isinstance(pb, dict) else None
    if not isinstance(html, str) or not html.strip() or not pid:
        print(json.dumps({"result": "escalate", "outputs": {"failures": ["no HTML or no playbook reached the checks"]},
                          "summary": "nothing to check: a person decides"}))
        return 0
    r = check(html, pid)
    passed = sum(1 for v in r["checks"].values() if v)
    print(json.dumps({"result": "ok" if not r["failures"] else "escalate",
                      "outputs": {"failures": r["failures"], "checks": r["checks"], "words": r["words"]},
                      "summary": f"{passed}/{len(r['checks'])} HTML checks passed ({pid} v{r['version']}, {r['words']} words)"
                                 + ("" if not r["failures"] else ": " + "; ".join(r["failures"][:3]))}))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
