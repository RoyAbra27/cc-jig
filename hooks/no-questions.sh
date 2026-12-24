#!/usr/bin/env bash
# Added 2026-11-18 (Ratchet: "don't ask questions" corrected 5 times in one week).
# Inverted 2026-12-07 (1.08 question dialogs per session): questions are off unless the user turns them on.
# UserPromptSubmit: "you can ask", "ask me" or "grill" allows questions for the session; "don't ask" takes
# that back. PreToolUse(AskUserQuestion): denied unless allowed, so Claude decides, names the choice in one
# line, and continues.
INPUT=$(cat)
EVENT=$(printf '%s' "$INPUT" | jq -r '.hook_event_name // empty' 2>/dev/null)
SID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null | tr -cd 'A-Za-z0-9-')
[ -z "$SID" ] && exit 0
DIR="$HOME/.claude/.state"
FLAG="$DIR/ask-ok-$SID"

# Added 2026-12-24: inside Orca a prompt can open with Orca's own blocks, whose text also says "don't ask", and mail
# from other agents arrives as a prompt. This prints the owner's words, or exits 3 when they cannot be told apart, and
# then nothing changes. A block opens with "[Orca" or "[Your SOUL.md"/"[Your MEMORY.md", may fence data between <<< and
# >>>, and ends at a "]" or a closing >>> with a blank line after it. SOUL.md and the rules follow their block unfenced:
# there only the last paragraph is surely the owner's, and in a first run not even that.
# awk by line, not ${PROMPT##*...}, which is quadratic in Git Bash: a 300 KB paste hung for over a minute.
OWNER_TEXT='
  { sub(/\r$/, ""); line[NR] = $0 }
  fence { if ($0 == ">>>") fence = 0; prev = $0; next }
  index($0, "──── From: ") == 1 { unclear = 1; exit }
  NR == 1 { orca = ($0 ~ /^\[(Orca|Your [A-Z]+\.md)/); start = 1 }
  orca && /^\[(Orca[: ]|Your [A-Z]+\.md )/ { open = 1; head = $0 }
  open && $0 == "<<<" { fence = 1; next }
  open && $0 == "" && (prev ~ /\]$/ || prev == ">>>") { open = 0; start = NR + 1; loose = (prev == ">>>") ? "" : head }
  $0 != "" && prev == "" { para = NR }
  { prev = $0 }
  END {
    if (unclear || open || loose ~ /^\[Orca: you are in your first run/) exit 3
    if (loose ~ /^\[(Your |Orca rules update)/) start = (para > start) ? para : start
    for (i = start; i <= NR; i++) print line[i]
  }'

case "$EVENT" in
  UserPromptSubmit)
    PROMPT=$(printf '%s' "$INPUT" | jq -r '.prompt // empty' 2>/dev/null)
    # Harness-injected prompts (task notifications, subagent reports) are not the user speaking.
    # Narrowed 2026-11-25: only those tags, not every prompt starting with "<" (a pasted <div> is the user).
    case "$PROMPT" in "<subagent"*|*"<task-notification>"*) exit 0 ;; esac
    if [ -n "${ORCA_USER_DATA_PATH:-}" ]; then
      PROMPT=$(printf '%s\n' "$PROMPT" | awk "$OWNER_TEXT") || exit 0
    fi
    # "don't ask me" also holds "ask me", so the refusal is tested first.
    if printf '%s' "$PROMPT" | grep -qiE "(don'?t|do not|no need to|without) ask(ing)?( me)?( any)?( more)?( questions?)?|no questions|בלי שאלות|אל תשאל"; then
      rm -f "$FLAG"
    elif printf '%s' "$PROMPT" | grep -qiE "(^|[^[:alnum:]])(you can ask|feel free to ask|ask me|grill(ing)?)([^[:alnum:]]|$)|אפשר לשאול|תשאל אותי"; then
      mkdir -p "$DIR" && touch "$FLAG"
      # Old flags from finished sessions: keep the directory small.
      find "$DIR" \( -name 'ask-ok-*' -o -name 'no-questions-*' \) -mtime +7 -delete 2>/dev/null
    fi
    ;;
  PreToolUse)
    if [ ! -f "$FLAG" ]; then
      jq -n '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny",
        permissionDecisionReason: "Questions are off unless the user says \"you can ask\" or \"grill me\". Pick the most sensible option, name the choice in one line, and continue. A choice that changes what gets built, or writes a rule into config, goes to the user as text (options, your pick first) and ends the turn. A destructive or irreversible step still waits: list it at the end as a blocked step instead of asking."}}'
    fi
    ;;
esac
exit 0
