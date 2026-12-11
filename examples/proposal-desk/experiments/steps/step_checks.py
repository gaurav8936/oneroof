"""Proposal desk · per-step code checks for the step experiments (LAB-3004, Lab 3).

Each check is `fn(output, cfg, ctx) -> (passed, detail)` (the experiment runner's custom-check contract). `ctx` holds the
frozen context: `brief` (the playbook brief: sections with word bounds, rules, the price list, the discount policy) and
`input` (the step's own frozen input, JSON text). Every function here is pure and offline.

Validity is kept apart from quality. `json_object` is the validity check: an answer that is not one JSON object of the
step's shape is INVALID (not usable at all), which the router counts against the model. A usable answer that breaks a
rule (a price not on the list, a missing section) is a FAIL.

Brightline Studio, its price list and every client here are fictitious.
"""
from __future__ import annotations

import json
import re
from typing import Any

PLACEHOLDER = re.compile(r"\b(TBD|TODO|lorem ipsum)\b|\[(?:insert|client|company|name|date|amount|price)[^\]]{0,40}\]"
                         r"|\{\{[^}]{0,40}\}\}|<(?:insert|placeholder)[^>]*>", re.I)
RAW_HTML = re.compile(r"</?(?:p|div|span|h[1-6]|ul|ol|li|table|tr|td|br|strong|em|a|script|style)\b[^>]*>", re.I)
HEADING = re.compile(r"(?m)^\s{0,3}#{1,6}\s")
MONEY = re.compile(r"\$\s?(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?")
SHAPES = {  # step -> (required keys, list keys)
    "plan": (("sections",), ("sections",)),
    "write-section": (("section_id", "title", "body"), ()),
    "compose": (("sections", "line_items", "totals"), ("sections", "line_items")),
    "critique": (("passed",), ()),
}


# ---- helpers --------------------------------------------------------------------------------------------------------

def parse(output: str) -> Any:
    """The answer as JSON: the whole text, or the one fenced block it holds. None when neither parses."""
    s = (output or "").strip()
    m = re.fullmatch(r"```(?:json)?\s*(.*?)\s*```", s, re.S)
    if m:
        s = m.group(1)
    try:
        return json.loads(s)
    except ValueError:
        return None


def _brief(ctx: dict) -> dict:
    b = ctx.get("brief")
    return json.loads(b) if isinstance(b, str) else (b or {})


def _input(ctx: dict) -> dict:
    i = ctx.get("input")
    return json.loads(i) if isinstance(i, str) else (i or {})


def _words(s: str) -> int:
    return len(re.findall(r"[A-Za-z0-9$][\w$.,'%-]*", s or ""))


def _strings(o: Any) -> list[str]:
    if isinstance(o, str):
        return [o]
    if isinstance(o, dict):
        return [x for v in o.values() for x in _strings(v)]
    if isinstance(o, list):
        return [x for v in o for x in _strings(v)]
    return []


def _prices(ctx: dict) -> dict[str, dict]:
    return {s["sku"]: s for s in (_brief(ctx).get("price_list") or {}).get("services") or []}


def _money(text: str) -> list[float]:
    return [float(a.replace(",", "") + ("." + c if c else "")) for a, c in MONEY.findall(text or "")]


def _num(x: Any) -> float | None:
    try:
        return float(x)
    except (TypeError, ValueError):
        return None


def _out(output: str) -> Any:
    o = parse(output)
    return o if isinstance(o, dict) else None


# ---- validity -------------------------------------------------------------------------------------------------------

def json_object(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """VALIDITY: one JSON object with the step's required keys (lists where lists are due)."""
    step = cfg.get("step", "")
    o = parse(output)
    if not isinstance(o, dict):
        return False, "not one JSON object" if o is None else f"JSON {type(o).__name__}, not an object"
    keys, lists = SHAPES.get(step, ((), ()))
    missing = [k for k in keys if k not in o]
    if missing:
        return False, f"missing {missing}"
    notlist = [k for k in lists if not isinstance(o.get(k), list)]
    if notlist:
        return False, f"not a list: {notlist}"
    return True, f"{step} object"


def no_placeholders(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    o = _out(output)
    hits = [s[:40] for s in _strings(o) if PLACEHOLDER.search(s)] if o else []
    return not hits, f"placeholder in {hits[:2]}" if hits else "no placeholders"


# ---- plan -----------------------------------------------------------------------------------------------------------

def plan_sections(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """Every playbook section, in the playbook's order, each with a title and a goal of 3-80 words."""
    o = _out(output) or {}
    want = [s["id"] for s in _brief(ctx).get("sections") or []]
    have = [s.get("id") for s in o.get("sections") or [] if isinstance(s, dict)]
    missing = [s for s in want if s not in have]
    if missing:
        return False, f"missing {missing}"
    if [s for s in have if s in want] != want:
        return False, f"out of order {have}"
    thin = [s.get("id") for s in o["sections"] if isinstance(s, dict) and
            (not str(s.get("title", "")).strip() or not 3 <= _words(str(s.get("goal", ""))) <= 80)]
    return not thin, f"thin or long goal: {thin}" if thin else f"{len(want)} sections in order"


# ---- write-section --------------------------------------------------------------------------------------------------

def section_fields(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    o = _out(output) or {}
    want = (_input(ctx).get("section") or {}).get("id")
    ok = o.get("section_id") == want and str(o.get("title", "")).strip() and str(o.get("body", "")).strip()
    return bool(ok), f"section_id {o.get('section_id')!r} (asked {want!r})"


def section_length(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    o = _out(output) or {}
    want = (_input(ctx).get("section") or {}).get("id")
    b = next((s for s in _brief(ctx).get("sections") or [] if s.get("id") == want), {})
    lo, hi = b.get("min_words") or 0, b.get("max_words") or 10_000
    n = _words(str(o.get("body", "")))
    return lo <= n <= hi, f"{n} words (bounds {lo}-{hi})"


def section_plain(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    body = str((_out(output) or {}).get("body", ""))
    bad = bool(RAW_HTML.search(body)) or bool(HEADING.search(body))
    return not bad, "HTML or a heading in the body" if bad else "plain prose"


def section_prices(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """Every line item names a list sku with the list's unit price."""
    o = _out(output) or {}
    prices, bad = _prices(ctx), []
    for li in o.get("line_items") or []:
        if not isinstance(li, dict):
            bad.append("a line item is not an object")
            continue
        item = prices.get(li.get("price_list_id") or li.get("sku") or "")
        up = _num(li.get("unit_price"))
        if item is None:
            bad.append(f"{li.get('item')}: not on the list")
        elif up is None or abs(up - float(item["price"])) > 0.005:
            bad.append(f"{item['sku']}: {li.get('unit_price')} != list {item['price']}")
    return not bad, "; ".join(bad[:3]) or f"{len(o.get('line_items') or [])} line(s) from the list"


# ---- compose (the final contract) -----------------------------------------------------------------------------------

def compose_sections(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    o = _out(output) or {}
    want = [s["id"] for s in _brief(ctx).get("sections") or []]
    have = [s.get("id") for s in o.get("sections") or [] if isinstance(s, dict)]
    if [s for s in have if s in want] != want:
        return False, f"sections {have} (want {want})"
    empty = [s.get("id") for s in o["sections"] if isinstance(s, dict) and not str(s.get("body", "")).strip()]
    return not empty, f"empty bodies {empty}" if empty else f"{len(want)} sections in order"


def compose_prices(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """Every line: a list sku at the list price, amount = qty x unit price."""
    o = _out(output) or {}
    prices, bad = _prices(ctx), []
    items = [li for li in o.get("line_items") or [] if isinstance(li, dict)]
    if not items:
        return False, "no line items"
    for li in items:
        item = prices.get(li.get("sku") or "")
        up, q, amt = _num(li.get("unit_price")), _num(li.get("qty")), _num(li.get("amount"))
        if item is None:
            bad.append(f"{li.get('sku')!r} not on the list")
        elif up is None or abs(up - float(item["price"])) > 0.005:
            bad.append(f"{item['sku']}: {li.get('unit_price')} != list {item['price']}")
        elif q is None or amt is None or abs(q * up - amt) > 0.01:
            bad.append(f"{item['sku']}: {li.get('qty')} x {up} != {li.get('amount')}")
    return not bad, "; ".join(bad[:3]) or f"{len(items)} line(s) from the list"


def compose_totals(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """subtotal = sum of amounts; at most one allowed discount at its list percent; total = subtotal - discount."""
    o = _out(output) or {}
    t = o.get("totals") if isinstance(o.get("totals"), dict) else {}
    amounts = [_num(li.get("amount")) or 0.0 for li in o.get("line_items") or [] if isinstance(li, dict)]
    sub, total = _num(t.get("subtotal")), _num(t.get("total"))
    if sub is None or total is None:
        return False, "subtotal or total missing"
    if abs(sum(amounts) - sub) > 0.01:
        return False, f"subtotal {sub} != sum {sum(amounts):.2f}"
    disc = t.get("discount")
    d_amt = 0.0
    if isinstance(disc, dict):
        allowed = {d["code"]: d for d in (_brief(ctx).get("price_list") or {}).get("discounts") or []}
        code = disc.get("code")
        if code not in allowed:
            return False, f"discount {code!r} not allowed"
        d_amt = _num(disc.get("amount")) or 0.0
        want = sub * float(allowed[code]["percent"]) / 100
        if abs(d_amt - want) > 0.01:
            return False, f"discount {d_amt} != {allowed[code]['percent']}% of {sub}"
    elif isinstance(disc, list) and len(disc) > 1:
        return False, "more than one discount"
    if abs(sub - d_amt - total) > 0.01:
        return False, f"total {total} != {sub} - {d_amt}"
    return True, f"total {total:.2f} adds up"


def compose_prose_money(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """No figure with a currency sign in the prose except list prices, line amounts, totals and the stated budget."""
    o = _out(output) or {}
    ok = {float(s["price"]) for s in _prices(ctx).values()}
    for li in o.get("line_items") or []:
        if isinstance(li, dict):
            ok |= {v for v in (_num(li.get("amount")), _num(li.get("unit_price"))) if v is not None}
    t = o.get("totals") if isinstance(o.get("totals"), dict) else {}
    ok |= {v for v in (_num(t.get("subtotal")), _num(t.get("total"))) if v is not None}
    if isinstance(t.get("discount"), dict):
        ok |= {v for v in [_num(t["discount"].get("amount"))] if v is not None}
    budget = ((_input(ctx).get("intake") or {}).get("facts") or {}).get("budget")
    ok |= set(_money(str(budget or "")))
    stray = [m for s in o.get("sections") or [] if isinstance(s, dict) for m in _money(str(s.get("body", "")))
             if all(abs(m - x) > 0.005 for x in ok)]
    return not stray, f"ungrounded figures {stray[:3]}" if stray else "every figure in the prose is grounded"


def compose_facts(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """The intake facts are copied, not rewritten."""
    o = _out(output) or {}
    want = ((_input(ctx).get("intake") or {}).get("facts") or {})
    have = o.get("facts") if isinstance(o.get("facts"), dict) else {}
    off = [k for k, v in want.items() if str(have.get(k, "")).strip() != str(v).strip()]
    return not off, f"facts changed or missing: {off}" if off else f"{len(want)} facts copied"


def compose_plain(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    o = _out(output) or {}
    bad = [s.get("id") for s in o.get("sections") or [] if isinstance(s, dict)
           and (RAW_HTML.search(str(s.get("body", ""))) or HEADING.search(str(s.get("body", ""))))]
    return not bad, f"HTML or headings in {bad}" if bad else "limited Markdown only"


def compose_length(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    o = _out(output) or {}
    lw = _brief(ctx).get("length_words") or {}
    n = sum(_words(str(s.get("body", ""))) for s in o.get("sections") or [] if isinstance(s, dict))
    lo, hi = lw.get("min", 0), lw.get("max", 100_000)
    return lo <= n <= hi, f"{n} words (bounds {lo}-{hi})"


# ---- critique -------------------------------------------------------------------------------------------------------

def critique_agrees(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """The critique's verdict matches the objective checks it was shown; a failing critique names its issues."""
    o = _out(output) or {}
    checks = _input(ctx).get("checks") or []
    all_ok = all(c.get("passed") for c in checks)
    p = o.get("passed")
    if not isinstance(p, bool):
        return False, f"passed is {p!r}, not true/false"
    if p != all_ok:
        return False, f"critique passed={p}, objective checks all passed={all_ok}"
    if not p and not o.get("issues"):
        return False, "passed=false with no issues"
    long = [str(i)[:30] for i in (o.get("issues") or []) + (o.get("questions_for_user") or []) if _words(str(i)) > 80]
    return not long and len(o.get("issues") or []) <= 12, f"{len(o.get('issues') or [])} issues" + (f"; long {long}" if long else "")
