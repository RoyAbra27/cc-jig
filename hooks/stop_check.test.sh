#!/usr/bin/env bash
# Run: bash ~/.claude/hooks/stop_check.test.sh
# The Stop hook blocks once when code changed after the last passing check; every other path is silent.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY=$(command -v python3 || command -v python)
T=$(mktemp -d)
FAIL=0
N=0

user() { jq -cn --arg t "$1" '{type:"user",isSidechain:false,message:{role:"user",content:$t}}'; }
edit() { jq -cn --arg i "$1" --arg f "$2" '{type:"assistant",isSidechain:false,message:{role:"assistant",content:[{type:"tool_use",id:$i,name:"Edit",input:{file_path:$f,old_string:"a",new_string:"b"}}]}}'; }
write() { jq -cn --arg i "$1" --arg f "$2" '{type:"assistant",isSidechain:false,message:{role:"assistant",content:[{type:"tool_use",id:$i,name:"Write",input:{file_path:$f,content:"x"}}]}}'; }
bashc() { jq -cn --arg i "$1" --arg c "$2" '{type:"assistant",isSidechain:false,message:{role:"assistant",content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c}}]}}'; }
result() { jq -cn --arg i "$1" --argjson e "$2" '{type:"user",isSidechain:false,message:{role:"user",content:[{type:"tool_result",tool_use_id:$i,content:"out",is_error:$e}]}}'; }
bounced() { jq -cn --arg t "$1" '{type:"user",isSidechain:false,isMeta:true,rowSource:"hook",message:{role:"user",content:("Stop hook feedback:\n" + $t)}}'; }
meta() { jq -cn --arg t "$1" '{type:"user",isSidechain:false,isMeta:true,message:{role:"user",content:$t}}'; }
bgc() { bashc "$1" "$2" | jq -c '.message.content[0].input.run_in_background = true'; }
# a background task's completion notice: <id> <exit code>; turn-starting user record or mid-turn queued command
notice_text() { printf '<task-notification>\n<task-id>t1</task-id>\n<tool-use-id>%s</tool-use-id>\n<status>completed</status>\n<summary>Background command "suite" completed (exit code %s)</summary>\n</task-notification>' "$1" "$2"; }
notified() { jq -cn --arg t "$(notice_text "$1" "$2")" '{type:"user",isSidechain:false,origin:{kind:"task-notification"},message:{role:"user",content:$t}}'; }
queued() { jq -cn --arg t "$(notice_text "$1" "$2")" '{type:"attachment",isSidechain:false,attachment:{type:"queued_command",prompt:$t,commandMode:"task-notification"}}'; }
said() { jq -cn '{type:"assistant",isSidechain:false,message:{role:"assistant",content:[{type:"text",text:"No check applies: fixtures."}]}}'; }

# case <want block|ok> <name> <transcript lines...>; stop_hook_active comes from $ACTIVE
case_() {
  local want="$1" name="$2"; shift 2
  N=$((N + 1))
  local f="$T/t$N.jsonl" out code
  printf '%s\n' "$@" > "$f"
  out=$(jq -cn --arg p "$f" --argjson a "${ACTIVE:-false}" '{session_id:"s",transcript_path:$p,stop_hook_active:$a,hook_event_name:"Stop"}' | "$PY" -u "$DIR/stop_check.py")
  code=$?
  verdict "$want" "$name" "$out" "$code"
}
verdict() {
  local want="$1" name="$2" out="$3" code="$4"
  [ "$code" -eq 0 ] || { echo "FAIL $name: exit $code"; FAIL=1; return; }
  if [ "$want" = block ]; then
    printf '%s' "$out" | jq -e '.decision == "block" and (.reason | length) < 300' >/dev/null || { echo "FAIL $name: expected a block, got: $out"; FAIL=1; }
  else
    [ -z "$out" ] || { echo "FAIL $name: expected silence, got: $out"; FAIL=1; }
  fi
}
check_clears() { # check_clears <command>
  case_ ok "check clears: $1" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)" "$(bashc b1 "$1")" "$(result b1 false)"
}

case_ block "edit then stop" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)"
case_ block "write then stop" "$(user go)" "$(write e1 /p/src/a.py)" "$(result e1 false)"
case_ ok "edit, passing check" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)" "$(bashc b1 'npm test')" "$(result b1 false)"
case_ block "edit, failing check" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)" "$(bashc b1 'npm test')" "$(result b1 true)"
case_ block "edit, check piped into tail" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'npm test 2>&1 | tail -3')" "$(result b1 false)"
case_ block "edit, check piped into tee" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'npx vitest run | tee out.log')" "$(result b1 false)"
case_ ok "pipefail makes a piped check count" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'set -o pipefail; npm test | tail -3')" "$(result b1 false)"
case_ block "check followed by ; reports the last command" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'npm test; echo done')" "$(result b1 false)"
case_ block "check || true never fails" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'npm test || true')" "$(result b1 false)"
case_ block "pipefail does not excuse || true" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'set -o pipefail; npm test || true')" "$(result b1 false)"
case_ block "a line after the check reports that line" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 "$(printf 'npm test\necho done')")" "$(result b1 false)"
case_ block "check sent to the background" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'npm test & echo done')" "$(result b1 false)"
case_ ok "a comment line after the check" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 "$(printf 'npm test 2>&1\n# fg')")" "$(result b1 false)"
case_ ok "check on the last line" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 "$(printf 'T=/p\nnpm test')")" "$(result b1 false)"
case_ ok "check && echo still fails with the check""$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'npm test && echo ok')" "$(result b1 false)"
case_ ok "PowerShell check" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'npm test' | jq -c '.message.content[0].name = "PowerShell"')" "$(result b1 false)"
case_ ok "a slash command starts a new turn" "$(user first)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)" "$(user '<command-name>/simplify</command-name>')"
case_ block "check, then another edit" "$(user go)" "$(bashc b1 'npm test')" "$(result b1 false)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)"
case_ block "non-check command does not clear" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bashc b1 'git status')" "$(result b1 false)"
case_ ok "docs-only edit (md)" "$(user go)" "$(edit e1 /p/README.md)"
case_ ok "docs-only edit (txt)" "$(user go)" "$(write e1 /p/notes.txt)"
case_ ok "docs-only edit (docs dir)" "$(user go)" "$(edit e1 /p/docs/guide.py)"
case_ ok "scratchpad edit (windows)" "$(user go)" "$(write e1 'C:\Users\u\AppData\Local\Temp\claude\x\scratchpad\a.py')"
case_ ok "scratchpad edit (tmp)" "$(user go)" "$(write e1 /tmp/claude/x/a.py)"
case_ ok "edit before the last user message" "$(user first)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)" "$(user second)"
case_ block "harness text after the edit is not a user message" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(user '<task-notification>done</task-notification>')"
B="Code changed after the last passing check (a.ts). Run the project's check."
case_ ok "edits already bounced once, then a task notification" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)" "$(bounced "$B")" "$(said)" "$(user '<task-notification>done</task-notification>')"
case_ block "an edit after the earlier bounce" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bounced "$B")" "$(said)" "$(user '<task-notification>done</task-notification>')" "$(edit e2 /p/src/b.ts)" "$(result e2 false)"
case_ block "another Stop hook's feedback is no boundary" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bounced "Impeccable: fix the contrast.")" "$(said)"
case_ block "bounce text quoted in a meta record that is not hook feedback" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(meta "Earlier: $B")" "$(said)"
case_ ok "background check passed, turn-starting notice" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'npm test')" "$(result b1 false)" "$(notified b1 0)"
case_ ok "background check passed, mid-turn notice" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'npm test')" "$(result b1 false)" "$(queued b1 0)"
case_ block "background check failed" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'npm test')" "$(result b1 false)" "$(notified b1 1)"
case_ block "background non-check passed" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'sleep 5')" "$(result b1 false)" "$(notified b1 0)"
case_ block "notice for another tool id does not clear" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'npm test')" "$(result b1 false)" "$(notified b9 0)" "$(notified b1 1)"
case_ block "edit while the background check ran" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'npm test')" "$(result b1 false)" "$(edit e2 /p/src/b.ts)" "$(notified b1 0)"
case_ ok "background check still running holds the bounce" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'npm test')" "$(result b1 false)"
case_ block "edit after a running background check started" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'npm test')" "$(result b1 false)" "$(edit e2 /p/src/b.ts)"
case_ block "a notice with no exit code ends the hold" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(bgc b1 'npm test')" "$(result b1 false)" "$(notified b1 0 | sed 's/completed (exit code 0)/was stopped/')"
ACTIVE=true case_ ok "stop_hook_active true" "$(user go)" "$(edit e1 /p/src/a.ts)" "$(result e1 false)"

for c in 'npm test' 'npx vitest run' 'pytest -q' './gradlew testDebugUnitTest' 'bash hooks/x.test.sh' 'cargo test' 'go test ./...' 'cd app && npm run verify:core' 'uv run pytest -q' 'claude plugin validate .'; do check_clears "$c"; done

# fail open
out=$(jq -cn '{session_id:"s",transcript_path:"/nonexistent/x.jsonl",stop_hook_active:false}' | "$PY" -u "$DIR/stop_check.py"); verdict ok "missing transcript" "$out" $?
out=$("$PY" -u "$DIR/stop_check.py" < /dev/null); verdict ok "empty stdin" "$out" $?
out=$(printf '%s' 'not json' | "$PY" -u "$DIR/stop_check.py"); verdict ok "garbage stdin" "$out" $?
printf '%s\n' "$(user go)" "$(edit e1 /p/src/a.ts)" '{"type":"assistant", broken' > "$T/broken.jsonl"
out=$(jq -cn --arg p "$T/broken.jsonl" '{transcript_path:$p,stop_hook_active:false}' | "$PY" -u "$DIR/stop_check.py"); verdict ok "broken JSON line" "$out" $?

[ "$FAIL" -eq 0 ] && echo "stop_check: all cases pass"
exit "$FAIL"
