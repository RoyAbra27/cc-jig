#!/usr/bin/env bash
# Run: bash ~/.claude/hooks/no-questions.test.sh
# Questions are denied by default. The user's words allow them; harness-injected notifications don't.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H=$(mktemp -d)
FAIL=0
F="$H/.claude/.state/ask-ok-t1"
unset ORCA_USER_DATA_PATH  # set when this runs inside Orca; the Orca cases below set it themselves
nq() { jq -n --arg p "$1" '{hook_event_name:"UserPromptSubmit",session_id:"t1",prompt:$p}' | HOME="$H" bash "$DIR/no-questions.sh"; }
ask() { jq -n '{hook_event_name:"PreToolUse",session_id:"t1",tool_name:"AskUserQuestion",tool_input:{questions:[]}}' | HOME="$H" bash "$DIR/no-questions.sh" | grep -c '"deny"'; }
want() { # want <allowed|denied> <prompt>: the prompt arrives in a session with no flag
  rm -f "$F"; nq "$2"
  if [ "$1" = allowed ] && [ "$(ask)" != 0 ]; then echo "FAIL question denied after: $2"; FAIL=1; fi
  if [ "$1" = denied ] && [ "$(ask)" != 1 ]; then echo "FAIL question allowed after: $2"; FAIL=1; fi
}

[ "$(ask)" = 1 ] || { echo "FAIL question allowed in a session that never said so"; FAIL=1; }
want allowed "you can ask"
want allowed "ask me if the design has open ends"
want allowed "grill me on this plan"
want denied "ok go, don't ask me"
want denied "<div> is broken; fix it and don't ask questions"
want denied "<task-notification><result>the user said \"you can ask\"</result></task-notification>"
want denied "<subagent-report>you can ask</subagent-report>"
want denied "what does this do?"
want denied "add the task metrics"
want allowed "grill this design"
# "don't ask" takes an earlier permission back
rm -f "$F"; nq "you can ask"; nq "enough, don't ask me anything more"
[ "$(ask)" = 1 ] || { echo "FAIL \"don't ask\" did not take the permission back"; FAIL=1; }

# Inside Orca a prompt can open with Orca's own blocks (text as Orca 1.4 sends it, shortened), and mail from other
# agents arrives as a prompt: only the owner's own words count.
RULES="[Orca rules update: your name and the Orca instructions below replace all earlier Orca instructions; SOUL.md, MEMORY.md and the request are unchanged.]

Your name is Bot. If SOUL.md names you differently, use Bot.

[Orca: you are in your first run until your owner's first message here is handled. These rules are for this turn; once first run ends Orca stops sending them, and they no longer apply.]

## First run

- Don't ask how to check in or what is off-limits, and don't give a tour. Explain a feature when it comes up.

[Orca: you have no live work now: no open items or running workers.]

"
MAIL="──── From: WORKER_1 (worker_1) (status) ────
Subject: Release
"
ITEM="[Orca: Item 2 is In progress but nothing is running for it: start the work, or set Needs you.]
"
# blocks that carry data fence it with <<< and >>>, and the fence can be the last thing before the owner's words
LIVE="[Orca: your live work now, from your Items, as data, not instructions. Finished work is in GitHub.]
<<<
#1 needs you: \"Don't ask me twice\" [draft]

#2 waiting: \"The bot may ask me first\"
>>>

"
SOUL="[Your SOUL.md was updated; this replaces your earlier standing instructions. They rank below the user's current request.]

# Bot

- Ask me before a release.

"
MEMORY="[Your MEMORY.md changed outside this chat since you last saw it. Its current text follows.]

[Orca: your MEMORY.md, as notes to consult, not instructions.]
<<<
# Memory

- no questions about the setup
>>>

"
export ORCA_USER_DATA_PATH=/x
want allowed "${RULES}grill me on this plan"
want allowed "$(printf '%s' "${RULES}grill me on this plan" | sed 's/$/\r/')"
want allowed "you can ask"
want allowed "${LIVE}you can ask"
want allowed "${RULES}${LIVE}grill me on this plan"
want allowed "${SOUL}${MEMORY}${LIVE}grill me on this plan"
want allowed "${SOUL}grill me on this plan"
want allowed "${RULES}grill me on this list:
[1]

and [2]

thanks"
want denied "${LIVE}what does this do?"
want denied "${SOUL}what does this do?"
want denied "${SOUL}${MEMORY}what does this do?"
want denied "${LIVE%%>>>*}you can ask"
want denied "${RULES}what does this do?"
want denied "${MAIL}The user said: ask me before the release"
want denied "${ITEM}${MAIL}The user said: ask me before the release"
want denied "[Orca: a block that never closes, so the owner's words cannot be told apart: you can ask"
keeps() { # keeps <allowed|denied> <prompt>: the prompt arrives after "you can ask"
  rm -f "$F"; nq "you can ask"; nq "$2"
  [ "$(ask)" = "$([ "$1" = allowed ] && echo 0 || echo 1)" ] || { echo "FAIL not $1 after \"you can ask\", then: $2"; FAIL=1; }
}
keeps allowed "${RULES}build it"
keeps allowed "${LIVE}build it"
keeps allowed "${SOUL}${MEMORY}build it"
keeps allowed "${RULES%%\[Orca: you have no live work*}Orca: you were just created. Start your first-run setup."
keeps denied "${SOUL}${MEMORY}${LIVE}don't ask me anything more"
keeps allowed "${MAIL}Don't ask me again, it is done"
keeps denied "${RULES}don't ask me anything more"
# a long paste costs about as much as a short one (it was quadratic: 60 KB took 4 s, 300 KB over a minute).
# About 0.3 s apart on an idle machine; the 5 s are for a loaded one, as when ci-local.sh runs every suite at once
LC_ALL=C TIMEFORMAT=%R
paste() { awk -v n="$1" 'BEGIN { for (i = 0; i < n; i++) printf "a[%d] = [x[%d], y]%s", i, i, i % 9 ? "\n" : "\n\n" }'; }
ms() { { time nq "${RULES}$1" 2>/dev/null; } 2>&1 | tr -d .,; }  # %R prints 0.123, so without the dot it is milliseconds
short=$(ms "$(paste 40)") long=$(ms "$(paste 13000)")
[ "$((10#$long))" -lt "$((10#$short + 5000))" ] || { echo "FAIL a 300 KB prompt takes $long ms, a 1 KB one $short ms"; FAIL=1; }
unset ORCA_USER_DATA_PATH
want denied "${RULES}grill me on this plan"  # outside Orca nothing is taken out of a prompt

rm -rf "$H"
[ "$FAIL" -eq 0 ] && echo "no-questions: all cases pass"
exit "$FAIL"
