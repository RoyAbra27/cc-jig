#!/usr/bin/env bash
# Weekly read-only setup review (run by hand, or from cron/launchd/Task Scheduler on Mondays).
# Writes ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/reviews/setup-review-<date>.md.
# The data is gathered here and piped in, so the headless session needs only Read/Grep/Glob inside the config dir.
set -euo pipefail
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
cd "$CFG"
mkdir -p reviews
OUT="$CFG/reviews/setup-review-$(date +%F).md"
NOW_MS=$(( $(date +%s) * 1000 ))
# with CLAUDE_CONFIG_DIR set, Claude Code keeps its global state file inside it
STATE_JSON="$CFG/.claude.json"; [ -f "$STATE_JSON" ] || STATE_JSON="$HOME/.claude.json"

DATA_ONLY=0; [ "${1:-}" = "--data" ] && DATA_ONLY=1

data() {
  echo "## Skill usage (name, uses, days since last use)"
  jq -r --argjson now "$NOW_MS" '.skillUsage // {} | to_entries | sort_by(-.value.usageCount)[]
    | "\(.key)\t\(.value.usageCount)\t\((($now - (.value.lastUsedAt // 0)) / 86400000) | floor)"' "$STATE_JSON"
  echo
  echo "## Installed skills (folders in skills/ and enabled plugins)"
  ls -1 skills | grep -v -E '\-workspace$|^synced$'
  jq -r '.enabledPlugins | to_entries[] | select(.value) | .key' settings.json
  echo
  echo "## Turned off (skillOverrides \"off\" in settings.json; already load nothing)"
  jq -r '.skillOverrides // {} | to_entries[] | select(.value == "off") | .key' settings.json
  echo
  echo "## Session-start text size (characters; tokens ~ chars/4)"
  for f in CLAUDE.md hooks/skill-router.md; do printf '%s\t%s\n' "$f" "$(wc -c < "$f")"; done
  printf 'session-context.sh output\t%s\n' "$(echo '{"source":"startup"}' | bash hooks/session-context.sh 2>/dev/null | wc -c)"
  # the whole prefix (skills, plugins, MCP, tools, injections), not just the files above; ~$0.33 per run
  # ab-fixture- dir name keeps this run out of the trial counts below
  if [ "$DATA_ONLY" = 1 ]; then
    printf 'measured prefix tokens per request (claude -p, empty dir)\tskipped\n'
  else
    fx=$(mktemp -d -t ab-fixture-prefix.XXXXXX)
    printf 'measured prefix tokens per request (claude -p, empty dir)\t%s\n' "$(cd "$fx" && claude -p 'Reply with just: ok' --output-format json 2>/dev/null | jq '.usage | .input_tokens + .cache_creation_input_tokens + .cache_read_input_tokens' || echo unknown)"
    rmdir "$fx" 2>/dev/null || true
  fi
  echo
  echo "## Trials (name, since, sessions that used it since then; '-' = passive)"
  # local/trials.tsv (untracked, no header) holds your own trials; same columns
  { tail -n +2 scripts/trials.tsv; if [ -f local/trials.tsv ]; then cat local/trials.tsv; fi; } | while IFS=$'\t' read -r name since pat; do
    if [ "$pat" = "-" ]; then n="-"; else
      # ab-fixture- dirs are A/B harness runs, not real sessions
      n=$(find projects -name '*.jsonl' -not -path '*/subagents/*' -not -path '*ab-fixture-*' -newermt "$since" -print0 2>/dev/null | { xargs -0 -r grep -l -E -- "$pat" 2>/dev/null || true; } | wc -l)
    fi
    printf '%s\t%s\t%s\n' "$name" "$since" "$n"
  done
  if [ -f "$HOME/.claude-mods-data/ratchet.json" ]; then echo; echo "## Ratchet corrections per CLAUDE.md heading"; cat "$HOME/.claude-mods-data/ratchet.json"; fi
  echo
  PY=$(command -v python || command -v python3 || true)
  if [ -n "$PY" ]; then "$PY" -I scripts/corrections.py 7 "$CFG/projects"; else echo "## What Claude got wrong: no python found, nothing harvested"; fi
  echo
  echo "## Fix share per repo (60 days, merges excluded)"
  REPOS="$CFG/local/repos.txt"
  if [ -f "$REPOS" ]; then
    { grep -v -E '^[[:space:]]*(#|$)' "$REPOS" || true; } | tr -d '\r' | while IFS= read -r repo; do
      if ! git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then printf '%s\tmissing\n' "$(basename "$repo")"; continue; fi
      git -C "$repo" log --since="60 days ago" --no-merges --format=%s | awk -v n="$(basename "$repo")" '{t++} tolower($0) ~ /^fix([^a-z0-9_]|$)/ {f++} END {printf "%s\t%d\t%d\t%d%%\n", n, t, f, t ? f * 100 / t : 0}'
    done
  else
    echo "no repos listed: add one absolute repo path per line to local/repos.txt (Windows form, C:\\path, on Windows)"
  fi
  echo
  echo "## Where the work went (30 days): kind, sessions, Bash calls, % of sessions, % of Bash calls"
  # product = project dir starts with the dir form of a repos.txt path (every non-alphanumeric becomes -)
  # a plain prefix match: repo `app` also claims `app2`, because the dir name cannot tell them apart
  prod=""; [ -f "$REPOS" ] && prod=$({ grep -v -E '^[[:space:]]*(#|$)' "$REPOS" || true; } | tr -d '\r' | sed 's/[^A-Za-z0-9]/-/g')
  find projects -name '*.jsonl' -not -path '*/subagents/*' -mtime -30 -print0 2>/dev/null | while IFS= read -r -d '' f; do
    d=$(basename "$(dirname "$f")"); k=other
    case "$f" in *ab-fixture-*) k=eval ;; *) while IFS= read -r p; do if [ -n "$p" ] && [ "${d#"$p"}" != "$d" ]; then k=product; fi; done <<< "$prod" ;; esac
    printf '%s\t%s\n' "$k" "$(grep -o -E '"type":"tool_use"[^{}]*"name":"Bash"' "$f" | wc -l)"
  done | awk -F'\t' '{s[$1]++; b[$1]+=$2; S++; B+=$2} END {n=split("product eval other", K, " "); for (i=1;i<=n;i++) {k=K[i]; printf "%s\t%d\t%d\t%d%%\t%d%%\n", k, s[k], b[k], S ? s[k]*100/S : 0, B ? b[k]*100/B : 0}}'
}

if [ "$DATA_ONLY" = 1 ]; then data; exit 0; fi

data | claude -p --tools "Read,Grep,Glob" --permission-mode dontAsk "$(cat scripts/weekly-review-prompt.md)" > "$OUT"

echo "wrote $OUT"
