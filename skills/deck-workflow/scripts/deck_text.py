"""Dump every slide's visible text and speaker notes, in deck order, for a copy review.

usage: python deck_text.py <root> <out.txt>
"""
import html
import json
import re
import sys
from pathlib import Path

d = Path(sys.argv[1]) / "project"
order = json.loads((d / "deck.json").read_text(encoding="utf-8"))["order"]
out = []
for i, sid in enumerate(order, 1):
    src = (d / "slides" / f"{sid}.html").read_text(encoding="utf-8")
    src = re.sub(r"<x-embed\b.*?</x-embed>", "", src, flags=re.S)
    src = src.replace("<aside>", "\n[notes]\n")
    src = re.sub(r"<(p|h[1-3]|div|li|td|th|tr|br)\b[^>]*>", "\n", src)
    lines = [l.strip() for l in html.unescape(re.sub(r"<[^>]+>", "", src)).splitlines() if l.strip()]
    out.append(f"=== {i} {sid}\n" + "\n".join(lines))
Path(sys.argv[2]).write_text("\n\n".join(out) + "\n", encoding="utf-8")
print(len(order), "slides ->", sys.argv[2])
