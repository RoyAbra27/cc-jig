"""Delete a verified list of comment lines, asserting each one's text first.

Usage (from the repo root):
    python delete_comments.py deletions.json

deletions.json is a list of {"file": path, "line": n, "expect": "start of the comment text", "inline": bool}.
- inline false: the whole line is removed; the stripped line must start with `expect`.
- inline true: only the comment is cut (from `expect` to the end of the line, trailing spaces trimmed);
  `expect` must occur exactly once on the line.
A multi-line block comment is one entry per line. Nothing is written unless every entry matches.
"""
import json, sys
from collections import defaultdict

entries = json.load(open(sys.argv[1], encoding="utf-8"))
by_file = defaultdict(list)
for e in entries:
    by_file[e["file"]].append(e)

edits = {}
for f, items in by_file.items():
    with open(f, encoding="utf-8", newline="") as fh:
        lines = fh.readlines()
    for e in items:
        line = lines[e["line"] - 1]
        if e.get("inline"):
            assert line.count(e["expect"]) == 1, (f, e["line"], line)
        else:
            assert line.strip().startswith(e["expect"]), (f, e["line"], line)
    for e in sorted(items, key=lambda e: -e["line"]):
        i = e["line"] - 1
        if e.get("inline"):
            line = lines[i]
            body = line.rstrip("\r\n")
            ending = line[len(body):]
            lines[i] = body[: body.index(e["expect"])].rstrip() + ending
        else:
            del lines[i]
    edits[f] = lines

for f, lines in edits.items():
    with open(f, "w", encoding="utf-8", newline="") as fh:
        fh.writelines(lines)
    print(f"{f}: {len(by_file[f])} removed")
