#!/usr/bin/env bash
# Run: bash ~/.claude/hooks/no-questions.test.sh
# Questions are denied by default. The user's words allow them; harness-injected notifications don't.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H=$(mktemp -d)
FAIL=0
F="$H/.claude/.state/ask-ok-t1"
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

rm -rf "$H"
[ "$FAIL" -eq 0 ] && echo "no-questions: all cases pass"
exit "$FAIL"
