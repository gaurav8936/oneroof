#!/usr/bin/env python3
"""One Roof 2.2.0 · an example MCP server (stdio, JSON-RPC 2.0, one message per line), so the Tools place can import a
server's tools on any Mac (LAB-2985). Fictitious desk notes, read-only, standard library only.

Tools: list_notes, read_note, search_notes (all readOnlyHint: true). Run by hand:
    printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | python3 server.py
"""
import json
import sys

NOTES = {
    "leeds-floor-2": "Leeds, floor 2: window desks L2-01 to L2-12; the quiet room is next to the lifts.",
    "porto-access": "Porto: badge in at the side door before 08:00; desks P1-01 to P1-08 are on the ground floor.",
    "booking-rules": "Book a desk at most 14 days ahead; a booking not checked in by 10:00 is released.",
}

TOOLS = [
    {"name": "list_notes", "title": "List notes", "description": "The ids of every desk note.",
     "inputSchema": {"type": "object", "properties": {}},
     "outputSchema": {"type": "object", "required": ["notes"], "properties": {"notes": {"type": "array", "items": {"type": "string"}}}},
     "annotations": {"readOnlyHint": True, "openWorldHint": False}},
    {"name": "read_note", "title": "Read a note", "description": "One desk note by its id.",
     "inputSchema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}}},
     "outputSchema": {"type": "object", "required": ["id", "text"], "properties": {"id": {"type": "string"}, "text": {"type": "string"}}},
     "annotations": {"readOnlyHint": True, "openWorldHint": False}},
    {"name": "search_notes", "title": "Search notes", "description": "Notes whose text contains a word (case-insensitive).",
     "inputSchema": {"type": "object", "required": ["word"], "properties": {"word": {"type": "string"}}},
     "outputSchema": {"type": "object", "required": ["hits"], "properties": {"hits": {"type": "array"}}},
     "annotations": {"readOnlyHint": True, "openWorldHint": False}},
]


def call(name, args):
    if name == "list_notes":
        return {"notes": sorted(NOTES)}
    if name == "read_note":
        nid = args.get("id", "")
        if nid not in NOTES:
            raise KeyError(f"no note {nid}")
        return {"id": nid, "text": NOTES[nid]}
    if name == "search_notes":
        w = str(args.get("word", "")).lower()
        return {"hits": [{"id": k, "text": v} for k, v in sorted(NOTES.items()) if w and w in v.lower()]}
    raise KeyError(f"no tool {name}")


def answer(mid, result=None, error=None):
    msg = {"jsonrpc": "2.0", "id": mid}
    if error:
        msg["error"] = {"code": -32601, "message": error}
    else:
        msg["result"] = result
    sys.stdout.write(json.dumps(msg) + "\n")
    sys.stdout.flush()


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except ValueError:
            continue
        mid, method, params = req.get("id"), req.get("method"), req.get("params") or {}
        if mid is None:
            continue  # a notification (notifications/initialized)
        if method == "initialize":
            answer(mid, {"protocolVersion": params.get("protocolVersion", "2025-06-18"), "capabilities": {"tools": {}},
                         "serverInfo": {"name": "desk-notes", "version": "1.0.0"}})
        elif method == "tools/list":
            answer(mid, {"tools": TOOLS})
        elif method == "tools/call":
            try:
                out = call(params.get("name"), params.get("arguments") or {})
                answer(mid, {"content": [{"type": "text", "text": json.dumps(out)}], "structuredContent": out, "isError": False})
            except KeyError as e:
                answer(mid, {"content": [{"type": "text", "text": str(e)}], "isError": True})
        elif method == "ping":
            answer(mid, {})
        else:
            answer(mid, error=f"no method {method}")


if __name__ == "__main__":
    main()
