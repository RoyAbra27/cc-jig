#!/usr/bin/env bash
# SessionStart(startup|resume|clear|compact|fork): the context block below is injected into
# Claude's context, restoring working state that a summary drops and a fresh start never had.
# Ground truth from the repo, not from what a session file claims was done.
# Revised 2026-11-18: output is JSON so a due setup review also reaches the user as a
# systemMessage; plain stdout is shown to Claude only, and Claude did not relay it.
INPUT=$(cat)
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CWD=$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)
[ -n "$CWD" ] && cd "$CWD" 2>/dev/null

SOURCE=$(printf '%s' "$INPUT" | jq -r '.source // "unknown"' 2>/dev/null)

# Added 2026-11-11: setup review reminder, shown on fresh starts in any project. Weekly since
# 2026-11-18 (one marker per ISO week), with a memory prune step.
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
REVIEW_WEEK="$(date +%G-W%V)"
REVIEW_DUE=""
# Added 2026-11-25: a fresh install has nothing to review; the first review comes a week after the first session.
[ -f "$CFG/.setup-review-since" ] || touch "$CFG/.setup-review-since" 2>/dev/null
# Added 2026-11-25: opt-in; reviews/ exists only once weekly-review.sh (or ab-setup.sh) has run.
if [ "$SOURCE" = "startup" ] && [ -d "$CFG/reviews" ] && [ ! -f "$CFG/.setup-review-$REVIEW_WEEK-done" ] \
   && [ -n "$(find "$CFG/.setup-review-since" -mtime +6 2>/dev/null)" ]; then
  REVIEW_DUE=1
fi
TRIAL_STEP=""
[ -f "$CFG/metrics/baseline-2026-11-24.json" ] && [ ! -f "$CFG/.costly-loop-trial-done" ] && [ "$(date +%F)" \> "2026-12-21" ] \
  && TRIAL_STEP="; (5) run \`python $CFG/scripts/loop-metrics.py --since 2026-11-25 --until <today> --out $CFG/metrics/trial-2026-12-22.json\`, compare it with $CFG/metrics/baseline-2026-11-24.json by the decision rules in loop-metrics.py, and touch $CFG/.costly-loop-trial-done once the user decides"

context() {
  echo "## Working state from the repo (session start: $SOURCE)"
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "- Branch: $(git branch --show-current 2>/dev/null)"
    echo "- Recent commits:"
    git log --oneline -5 2>/dev/null | sed 's/^/    /'
    ALL=$(git status --short 2>/dev/null)
    CHANGES=$(printf '%s\n' "$ALL" | head -20)
    if [ -n "$CHANGES" ]; then
      echo "- Uncommitted changes:"
      # \001, the number of changed files, the list, \001: marks for FIT below, which takes them out again
      printf '\001%s\n' "$(printf '%s\n' "$ALL" | grep -c .)"
      printf '%s\n' "$CHANGES" | sed 's/^/    /'
      printf '\001'
    fi
  fi

  # Added 2026-11-24: steps that usually take 30s+ in this repo, learned by costly_loop.py from real durations.
  PY=$(command -v python || command -v python3)
  if [ -n "$CWD" ] && [ -n "$PY" ]; then
    SLOW=$("$PY" "$HOOK_DIR/costly_loop.py" --slow-list "$CWD" 2>/dev/null)
    [ -n "$SLOW" ] && echo "- $SLOW"
  fi

  if [ -n "$REVIEW_DUE" ]; then
    echo "- Weekly setup review is due ($REVIEW_WEEK). Raise it in your first reply, before new work: (1) summarize the newest $CFG/reviews/setup-review-*.md (written by $CFG/scripts/weekly-review.sh; if none is from this week, tell the user to run that script, do not start it yourself) and apply only the disables the user approves; (2) run /doctor; (3) present the review's What Claude got wrong list (the user does not keep one) and let the user strike or add items, then propose a Ratchet conversion for its top heading; (4) memory prune pass on the current project's memory dir: propose merges, stale facts and duplicates of CLAUDE.md, apply only what the user approves$TRIAL_STEP. When done: touch $CFG/.setup-review-$REVIEW_WEEK-done"
  fi

  # Added 2026-09-02: skill/agent router, injected every session start (incl. compact) the
  # same way the superpowers plugin injects using-superpowers. Revised 2026-11-11: no
  # <EXTREMELY_IMPORTANT> wrapper; Claude 5 models over-apply shouted rules (claude.dev
  # context-engineering post, 2026-07-24).
  printf '\002'
  ROUTER="$HOOK_DIR/skill-router.md"
  if [ -f "$ROUTER" ]; then
    echo
    # Added 2026-12-24: inside Orca (it sets this variable in its chats and its terminals) the web page row names the
    # wrong browser, so it makes way for Orca's own rules.
    if [ -n "${ORCA_USER_DATA_PATH:-}" ] && [ -f "$HOOK_DIR/skill-router.orca.md" ]; then
      grep -v '^| Drive or screenshot a web page' "$ROUTER"
      echo
      cat "$HOOK_DIR/skill-router.orca.md"
    else
      cat "$ROUTER"
    fi
  fi
}

# Added 2026-12-24: Claude Code swaps context over 10,000 characters for a file path and a 2,000 character preview, and
# the router goes with it. Over MAX, list fewer changed files and say how many are left out; if that is not enough, cut
# the end of the working state. The part after \002, the router and the Orca rules, always stays whole.
FIT='def lines: rtrimstr("\n") | split("\n");
  (split("\u0002") | [.[0], (.[1:] | join(""))]) as [$state, $rules]
  | ($max - ($rules | length)) as $room
  | ($state | split("\u0001")) as $p
  | (if ($p | length) == 3 then ($p[1] | lines) else null end) as $l
  | (if $l == null then $state else $p[0] + ($l[1:] | map(. + "\n") | join("")) + $p[2] end) as $full
  | if ($full | length) <= $room then $full
    else (if $l == null then $full else
        ($l[1:]) as $files
        | first(range(($files | length) - 1; -1; -1) as $n
            | $p[0] + ($files[:$n] + ["    (\(($l[0] | tonumber) - $n) more changed files: git status --short)"] | map(. + "\n") | join("")) + $p[2]
            | select($n == 0 or length <= $room))
      end)
      | if length <= $room then . else .[:$room - 20] + "\n(cut to fit)\n" end
    end
  | . + $rules'

MSG=""
[ -n "$REVIEW_DUE" ] && MSG="Weekly setup review is due ($REVIEW_WEEK): skill usage, /doctor, what Claude got wrong, memory prune."
context | jq -Rs --arg msg "$MSG" --argjson max 9500 "($FIT) as \$text | "'{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $text}} + (if $msg != "" then {systemMessage: $msg} else {} end)'
exit 0
