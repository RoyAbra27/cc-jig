#!/usr/bin/env bash
# Added 2026-10-26 (ratchet): every plan gets a plan-redteam pass before it is executed.
# PreToolUse(ExitPlanMode): exit 2 BLOCKS unless the plan has a "## Red team" section
# (written by plan-redteam step 6) or an explicit opt-out line "red-team: skip - <reason>" (short plans only, see below).
# PostToolUse(Write|Edit) on a plan or spec file: reminder only (no single tool call means "about to
# execute" there, so it cannot block), once per file and session.
# Widened 2026-12-24 from docs/superpowers/{plans,specs}/ to any .md with plan, spec or design in its name:
# a plan written elsewhere went to the user for approval with no review. Not DESIGN.md: impeccable's design system file.
IFS= read -r -d '' INPUT || true
# Started jq for every Edit and Write; only a plan-mode exit or a .md with one of these words can concern this hook
# (`superpowers`, not `docs/superpowers/`, so a JSON-escaped Windows path still reaches the checks below).
PLANNISH='superpowers|[Pp][Ll][Aa][Nn]|[Ss][Pp][Ee][Cc]|[Dd][Ee][Ss][Ii][Gg][Nn]'
[[ $INPUT == *'"ExitPlanMode"'* || ( $INPUT == *'.md"'* && $INPUT =~ $PLANNISH ) ]] || exit 0
TOOL=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)

long() { [ "$(printf '%s\n' "$1" | grep -c '[^[:space:]]')" -gt 30 ]; }
reviewed() {
  printf '%s' "$1" | grep -qE '^##[[:space:]]+Red team' && return 0
  # 2026-11-24: a large plan self-waived with a skip line and the user rejected it; skip only counts on short plans.
  printf '%s' "$1" | grep -qE '^red-team: skip - [^[:space:]]' && ! long "$1"
}

if [ "$TOOL" = "ExitPlanMode" ]; then
  PLAN=$(printf '%s' "$INPUT" | jq -r '.tool_input.plan // empty' 2>/dev/null)
  if [ -z "$PLAN" ]; then
    F=$(printf '%s' "$INPUT" | jq -r '.tool_input.planFilePath // empty' 2>/dev/null)
    # ponytail: falls back to the newest plan file; wrong with two plan-mode sessions at once.
    [ -z "$F" ] && F=$(ls -t "$HOME"/.claude/plans/*.md 2>/dev/null | head -1)
    [ -n "$F" ] && [ -f "$F" ] && PLAN=$(cat "$F")
  fi
  reviewed "$PLAN" && exit 0
  echo "Blocked by plan-redteam gate: run the plan-redteam skill on this plan first; its apply step adds a '## Red team' section. Only a short plan (30 non-blank lines or fewer) may use the line 'red-team: skip - <reason>' instead." >&2
  exit 2
fi

if [ "$TOOL" = "Write" ] || [ "$TOOL" = "Edit" ]; then
  F=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null | sed 's#\\#/#g')
  if [ -f "$F" ]; then BODY=$(cat "$F"); else BODY=$(printf '%s' "$INPUT" | jq -r '.tool_input.content // empty' 2>/dev/null); fi
  if printf '%s' "$F" | grep -qE 'docs/superpowers/(plans|specs)/[^/]+\.md$' \
     || { ! printf '%s' "${F##*/}" | grep -qix 'design\.md' && printf '%s' "${F##*/}" | grep -qiE '(^|[^a-z0-9])(plan|spec|design)([^a-z0-9].*)?\.md$' \
          && { long "$BODY" || printf '%s' "$BODY" | grep -qE 'settings\.json|hooks/|skill-router|\.claude/(CLAUDE|skills|agents)'; }; }; then
    reviewed "$BODY" && exit 0
    SID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null | tr -cd 'A-Za-z0-9-')
    if [ -n "$SID" ]; then
      DIR="$HOME/.claude/.state"
      SEEN="$DIR/plan-reminded-$SID-$(printf '%s' "$F" | cksum | tr -cd '0-9')"
      [ -f "$SEEN" ] && exit 0
      mkdir -p "$DIR" && touch "$SEEN"
      find "$DIR" -name 'plan-reminded-*' -mtime +7 -delete 2>/dev/null
    fi
    jq -n --arg f "$F" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: ("Plan/spec edited: " + $f + ". Before you ask for approval or execute it, run the plan-redteam skill (or record red-team: skip - <reason> in the file for a trivial change, plans of 30 non-blank lines or fewer).")}}'
  fi
fi
exit 0
