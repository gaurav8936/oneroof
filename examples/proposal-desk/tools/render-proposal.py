#!/usr/bin/env python3
"""Proposal desk · render a composed proposal as HTML with the brand template (code, no model). Fictitious data.

The renderer is code, not a model: the template's slots ({{title}}, {{client}}, {{date}}, {{sections}}, {{css}}, …)
are filled from the contract; section bodies are escaped (limited Markdown: paragraphs, '- ' bullets, **bold**,
*italics*); the pricing table is drawn from the line items and totals, never from prose.

One JSON request on stdin: {"proposal": {...}}. One answer: {"result": "ok", "outputs": {"html": "...", "bytes": n},
"summary"}, or {"result": "escalate", ...} when the proposal has no sections.
"""
import html
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "ship" / "package" / "templates" / "brightline-brand@1.0.0"
VERSION = "render-proposal/1"


def md(text: str) -> str:
    out, items = [], []
    for para in re.split(r"\n\s*\n", text.strip()):
        lines = para.splitlines()
        if lines and all(l.strip().startswith("- ") for l in lines):
            out.append("<ul>" + "".join(f"<li>{inline(l.strip()[2:])}</li>" for l in lines) + "</ul>")
        else:
            out.append(f"<p>{inline(' '.join(l.strip() for l in lines))}</p>")
    return "".join(out) + "".join(items)


def inline(s: str) -> str:
    s = html.escape(s)
    s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)
    return re.sub(r"\*(.+?)\*", r"<em>\1</em>", s)


def money(x) -> str:
    return f"${float(x):,.2f}".replace(".00", "")


def table(p: dict) -> str:
    rows = "".join(f"<tr><td>{html.escape(str(li.get('description', li.get('sku', ''))))}</td><td>{li.get('qty')}"
                   f" {html.escape(str(li.get('unit', '')))}</td><td>{money(li.get('unit_price', 0))}</td>"
                   f"<td>{money(li.get('amount', 0))}</td></tr>" for li in p.get("line_items") or [])
    t = p.get("totals") or {}
    d = t.get("discount")
    disc = (f"<tr><td colspan=3>{html.escape(str(d.get('code', 'discount')))} ({d.get('percent')}%)</td>"
            f"<td>-{money(d.get('amount', 0))}</td></tr>") if isinstance(d, dict) else ""
    return (f"<table class=pricing><tr><th>Item</th><th>Qty</th><th>Unit price</th><th>Amount</th></tr>{rows}"
            f"<tr><td colspan=3>Subtotal</td><td>{money(t.get('subtotal', 0))}</td></tr>{disc}"
            f"<tr><td colspan=3><strong>Total</strong></td><td><strong>{money(t.get('total', 0))}</strong></td></tr></table>")


def main() -> int:
    p = (json.loads(sys.stdin.read() or "{}")).get("proposal") or {}
    secs = [s for s in p.get("sections") or [] if isinstance(s, dict)]
    if not secs:
        print(json.dumps({"result": "escalate", "outputs": {}, "summary": "no sections to render: a person decides"}))
        return 0
    body = "".join(f"<section id=\"{html.escape(str(s.get('id')))}\"><h2>{html.escape(str(s.get('title', '')))}</h2>"
                   f"{md(str(s.get('body', '')))}{table(p) if s.get('id') == 'pricing' else ''}</section>" for s in secs)
    tpl = (BRAND / "template.html").read_text()
    css = (BRAND / "style.css").read_text() if (BRAND / "style.css").is_file() else ""
    pb, ct = p.get("playbook") or {}, p.get("contract") or {}
    vals = {"title": html.escape(str(p.get("title", ""))), "client": html.escape(str(p.get("client", ""))),
            "date": html.escape(str(p.get("date", ""))), "sections": body, "css": css,
            "request_id": html.escape(str((p.get("request") or {}).get("id", ""))),
            "playbook": html.escape(f"{pb.get('id')}@{pb.get('version')}"),
            "contract": html.escape(f"{ct.get('id')}@{ct.get('version')}"),
            "brand_template": "brightline-brand@1.0.0", "renderer_version": VERSION}
    out = re.sub(r"\{\{(\w+)\}\}", lambda m: vals.get(m.group(1), ""), tpl)
    print(json.dumps({"result": "ok", "outputs": {"html": out, "bytes": len(out.encode())},
                      "summary": f"{len(secs)} sections rendered with brightline-brand@1.0.0 ({len(out.encode())} bytes)"}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
