#!/usr/bin/env bash
# Screenshot preview pages at the slide size with agent-browser and print check.js's verdict per slide.
# usage: shoot.sh <root> [id ...]     (no ids: every slide in <root>/preview/order.txt)
# Output: "<id>: fonts ok; fits | <screenshot path>" per slide, then DONE. Shots in <root>/shots/.
set -u
D="$1"; shift
HERE="$(cd "$(dirname "$0")" && pwd)"
JS="$(cat "$HERE/check.js")"
W=1920; grep -q '"size": *"4:3"' "$D/project/deck.json" 2>/dev/null && W=1440
mkdir -p "$D/shots"
# One browser session per deck folder, so two decks checked at once don't share a tab.
export AGENT_BROWSER_SESSION="${AGENT_BROWSER_SESSION:-deck$(printf %s "$D" | cksum | cut -d' ' -f1)}"
ids=("$@"); [ ${#ids[@]} -eq 0 ] && mapfile -t ids < "$D/preview/order.txt"
agent-browser set viewport "$W" 1080 >/dev/null 2>&1 || true
for id in "${ids[@]}"; do
  [ -z "$id" ] && continue
  agent-browser open "file:///$D/preview/$id.html" >/dev/null 2>&1
  agent-browser wait 800 >/dev/null 2>&1   # web fonts and the fixup script
  res="$(agent-browser eval "$JS" 2>&1 | tail -1)"
  shot="$(agent-browser screenshot "$D/shots/$id.png" 2>&1 | tail -1)"
  echo "$id: $res | $shot"
done
agent-browser close >/dev/null 2>&1
echo DONE
