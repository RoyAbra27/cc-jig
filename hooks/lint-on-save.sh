#!/usr/bin/env bash
# PostToolUse(Edit|Write): format/lint TS/JS on save using the project's OWN
# eslint/prettier (nearest node_modules/.bin). No-ops silently when absent.
# Non-blocking by contract: always exit 0 so a formatter never blocks Claude.
set -o pipefail
IFS= read -r -d '' INPUT || true
# Only TS/JS files and the prompt files below (CLAUDE.md, the router files, SKILL.md, agents/*.md: all .md) can
# matter; skip jq for anything else. A JSON string ends its path with a quote, so test the ending with one.
case "$INPUT" in
  *.ts\"*|*.tsx\"*|*.js\"*|*.jsx\"*|*.mjs\"*|*.cjs\"*|*.md\"*) ;;
  *) exit 0 ;;
esac
FILE=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null)
[ -z "$FILE" ] && exit 0
[ -f "$FILE" ] || exit 0

# Added 2026-12-06: a prompt file of a config repo was edited, so run that repo's text checks now and not
# only in CI. Failures come back as context; this never blocks.
F=$(printf '%s' "$FILE" | tr '\\' '/')
case "$F" in
  */CLAUDE.md|*/hooks/skill-router.md|*/hooks/skill-router.orca.md|*/skills/*/SKILL.md|*/agents/*.md)
    D=$(dirname "$F")
    PY=$(command -v python || command -v python3) || exit 0
    for up in "$D" "$(dirname "$D")" "$(dirname "$(dirname "$D")")"; do
      [ -f "$up/hooks/text_check.py" ] || continue
      OUT=$("$PY" "$up/hooks/text_check.py" 2>/dev/null | grep '^FAIL' | head -8)
      [ -n "$OUT" ] && jq -n --arg o "$OUT" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: ("hooks/text_check.py fails after this edit:\n" + $o)}}'
      break
    done
    exit 0 ;;
esac

case "$FILE" in
  *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs) ;;
  *) exit 0 ;;
esac

# Walk up from the file's directory to find the project's local tool binary.
find_bin() {
  local dir="$1" name="$2" parent
  # Stop when dirname makes no progress: catches "/" and "." but also Windows
  # drive roots ("C:" is a dirname fixpoint in Git Bash, which looped forever).
  while [ -n "$dir" ]; do
    if [ -x "$dir/node_modules/.bin/$name" ]; then
      printf '%s' "$dir/node_modules/.bin/$name"; return 0
    fi
    parent=$(dirname "$dir")
    [ "$parent" = "$dir" ] && return 1
    dir=$parent
  done
  return 1
}

DIR=$(dirname "$FILE")
if ESLINT=$(find_bin "$DIR" eslint); then
  "$ESLINT" --fix "$FILE" >/dev/null 2>&1 || true
fi
if PRETTIER=$(find_bin "$DIR" prettier); then
  "$PRETTIER" --write "$FILE" >/dev/null 2>&1 || true
fi
exit 0
