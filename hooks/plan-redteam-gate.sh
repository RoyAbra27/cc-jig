#!/usr/bin/env bash
# Added 2026-10-26 (ratchet): every plan gets a plan-redteam pass before it is executed.
# PreToolUse(ExitPlanMode): exit 2 BLOCKS unless the plan has a "## Red team" section
# (written by plan-redteam step 6) or an explicit opt-out line "red-team: skip - <reason>" (short plans only, see below).
# PostToolUse(Write|Edit) on docs/superpowers/{plans,specs}/*.md: reminder only (no single
# tool call means "about to execute" there, so it cannot block).
IFS= read -r -d '' INPUT || true
# Started jq for every Edit and Write; only a plan-mode exit or a path under superpowers/ can concern this hook
# (`superpowers`, not `docs/superpowers/`, so a JSON-escaped Windows path still reaches the checks below).
[[ $INPUT == *'"ExitPlanMode"'* || $INPUT == *superpowers* ]] || exit 0
TOOL=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)

if [ "$TOOL" = "ExitPlanMode" ]; then
  PLAN=$(printf '%s' "$INPUT" | jq -r '.tool_input.plan // empty' 2>/dev/null)
  if [ -z "$PLAN" ]; then
    F=$(printf '%s' "$INPUT" | jq -r '.tool_input.planFilePath // empty' 2>/dev/null)
    # ponytail: falls back to the newest plan file; wrong with two plan-mode sessions at once.
    [ -z "$F" ] && F=$(ls -t "$HOME"/.claude/plans/*.md 2>/dev/null | head -1)
    [ -n "$F" ] && [ -f "$F" ] && PLAN=$(cat "$F")
  fi
  printf '%s' "$PLAN" | grep -qE '^##[[:space:]]+Red team' && exit 0
  # 2026-11-24: a large plan self-waived with a skip line and the user rejected it; skip only counts on short plans.
  if printf '%s' "$PLAN" | grep -qE '^red-team: skip - [^[:space:]]' \
     && [ "$(printf '%s\n' "$PLAN" | grep -c '[^[:space:]]')" -le 30 ]; then
    exit 0
  fi
  echo "Blocked by plan-redteam gate: run the plan-redteam skill on this plan first; its apply step adds a '## Red team' section. Only a short plan (30 non-blank lines or fewer) may use the line 'red-team: skip - <reason>' instead." >&2
  exit 2
fi

if [ "$TOOL" = "Write" ] || [ "$TOOL" = "Edit" ]; then
  F=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null | sed 's#\\#/#g')
  if printf '%s' "$F" | grep -qE 'docs/superpowers/(plans|specs)/[^/]+\.md$'; then
    jq -n --arg f "$F" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: ("Plan/spec edited: " + $f + ". Before executing it, run the plan-redteam skill (or record red-team: skip - <reason> in the file for a trivial change, plans of 30 non-blank lines or fewer).")}}'
  fi
fi
exit 0
