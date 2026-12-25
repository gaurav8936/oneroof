#!/usr/bin/env python3
"""oneroof-bugs-open.py — the Linear half of oneroof-bugs-check.sh (LAB-2314).

Prints two lines about the Bugs in Backlog in a project:
  open: KEY KEY ...            bugs the loop can work on (the check fails while this is not empty)
  blocked: KEY (by KEY, ...)   one line per bug that an open issue blocks ("blocked by" in Linear)
A bug blocked by an open issue is not the loop's to fix: LAB-2225 waited on AE content (LAB-2243) and stopped
every night's run on the same failure. Any label set with Bug counts, so (Claude,Bug) is no longer missed.
The 2026-12-15 rebaseline renamed LAB-ONEROOF-BUGS to LAB-BUGS-AND-ASKS (it still holds the older One Roof bugs)
and new One Roof bugs go to ONR-BUGS-AND-ASKS, so both are read by default.
  python3 oneroof-bugs-open.py [--project CODE ...] [--fixture issues.json | projects.json]
A fixture is a list of issues, or an object keyed by project code (a code missing from it has no project).
"""
import argparse, json, os, sys

DONE = {"completed", "canceled", "duplicate"}
PROJECTS = ["ONR-BUGS-AND-ASKS", "LAB-BUGS-AND-ASKS"]


def split(issues):
    open_, blocked = [], []
    for i in issues:
        if i["state"]["type"] != "backlog" or "Bug" not in [l["name"] for l in i["labels"]["nodes"]]:
            continue
        by = [r["issue"]["identifier"] for r in i["inverseRelations"]["nodes"]
              if r["type"] == "blocks" and r["issue"]["state"]["type"] not in DONE]
        (blocked if by else open_).append((i["identifier"], by))
    return open_, blocked


def fetch(code):
    sys.path.insert(0, os.path.dirname(os.environ.get("LT", os.path.expanduser("~/Projects/_common/scripts/linear/lt.py"))))
    from lin import gql
    ps = gql('{projects(first:5, filter:{name:{startsWithIgnoreCase:"%s ·"}}){nodes{id}}}' % code)["projects"]["nodes"]
    if not ps:
        sys.exit(f"no project with code {code}")
    q = ('{project(id:"%s"){issues(first:50, filter:{state:{type:{eq:"backlog"}}}){nodes{identifier state{type} '
         'labels(first:10){nodes{name}} inverseRelations(first:10){nodes{type issue{identifier state{type}}}}}}}}' % ps[0]["id"])
    return gql(q)["project"]["issues"]["nodes"]


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--project", action="append", help="project code; repeat for several (default: %s)" % " ".join(PROJECTS))
    a.add_argument("--fixture")
    a = a.parse_args()
    codes = a.project or PROJECTS
    fixture = json.load(open(a.fixture)) if a.fixture else None
    issues = []
    for code in codes:
        if isinstance(fixture, list):
            issues += fixture
        elif isinstance(fixture, dict):
            if code not in fixture:
                sys.exit(f"no project with code {code}")
            issues += fixture[code]
        else:
            issues += fetch(code)
    open_, blocked = split(issues)
    print("open: " + " ".join(k for k, _ in open_))
    for k, by in blocked:
        print(f"blocked: {k} (by {', '.join(by)})")


if __name__ == "__main__":
    main()
