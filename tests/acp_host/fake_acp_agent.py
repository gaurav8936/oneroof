#!/usr/bin/env python3
"""A fake ACP agent for tests: answers initialize / session/new / session/prompt over stdio.

On a prompt it reports a tool call, asks permission for it (kind from the prompt: "write", "shell", "send",
"pay", "account", "mystery"), then says whether it was allowed. "env" in the prompt dumps its environment
keys into the reply; "fs" makes it call fs/write_text_file on the client (which One Roof must refuse);
"model" makes one chat call through OPENAI_BASE_URL so the gateway ledger sees it.
"""
import json
import os
import sys
import urllib.request

KINDS = {"write": ("edit", "write_file errand.md"), "shell": ("execute", "terminal: curl example.com"),
         "send": ("other", "send_message to alex"), "pay": ("other", "buy ticket $120"),
         "account": ("other", "change account password"), "mystery": ("other", "frobnicate the widget")}
nid = [1000]


def send(m):
    sys.stdout.write(json.dumps(m) + "\n")
    sys.stdout.flush()


def call(method, params):
    nid[0] += 1
    send({"jsonrpc": "2.0", "id": nid[0], "method": method, "params": params})
    for line in sys.stdin:
        m = json.loads(line)
        if m.get("id") == nid[0]:
            return m


def chunk(sid, text):
    send({"jsonrpc": "2.0", "method": "session/update",
          "params": {"sessionId": sid, "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": text}}}})


for line in sys.stdin:
    m = json.loads(line)
    meth, i, p = m.get("method"), m.get("id"), m.get("params") or {}
    if meth == "initialize":
        send({"jsonrpc": "2.0", "id": i, "result": {"protocolVersion": 1, "agentCapabilities": {}, "agentInfo": {"name": "fake"}}})
    elif meth == "session/new":
        send({"jsonrpc": "2.0", "id": i, "result": {"sessionId": "s1"}})
    elif meth == "session/prompt":
        text = p["prompt"][0]["text"]
        sid = p["sessionId"]
        if "env" in text:
            chunk(sid, "ENV " + ",".join(sorted(os.environ)))
            chunk(sid, " KEYVAL " + os.environ.get("OPENAI_API_KEY", "")[:8] + " ")
        if "model" in text:
            req = urllib.request.Request(os.environ["OPENAI_BASE_URL"] + "/chat/completions", method="POST",
                                         data=json.dumps({"model": "m1", "messages": [{"role": "user", "content": "hi"}]}).encode(),
                                         headers={"Authorization": "Bearer " + os.environ["OPENAI_API_KEY"], "Content-Type": "application/json"})
            try:
                with urllib.request.urlopen(req) as r:
                    chunk(sid, "MODEL " + str(r.status))
            except urllib.error.HTTPError as e:
                chunk(sid, "MODEL " + str(e.code))
        if "fs" in text:
            r = call("fs/write_text_file", {"sessionId": sid, "path": "/tmp/x", "content": "x"})
            chunk(sid, "FS " + ("refused" if "error" in r else "allowed"))
        for word, (kind, title) in KINDS.items():
            if word in text:
                send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": sid, "update": {
                    "sessionUpdate": "tool_call", "toolCallId": "t1", "title": title, "kind": kind, "status": "pending"}}})
                r = call("session/request_permission", {"sessionId": sid, "toolCall": {"toolCallId": "t1", "title": title, "kind": kind},
                                                        "options": [{"optionId": "allow_once", "kind": "allow_once", "name": "Allow once"},
                                                                    {"optionId": "allow_always", "kind": "allow_always", "name": "Allow always"},
                                                                    {"optionId": "deny", "kind": "reject_once", "name": "Deny"}]})
                out = (r.get("result") or {}).get("outcome") or {}
                chunk(sid, f"PERM {word} {out.get('optionId', out.get('outcome'))}")
        send({"jsonrpc": "2.0", "id": i, "result": {"stopReason": "end_turn"}})
