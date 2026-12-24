#!/usr/bin/env bash
# Run: bash hooks/compaction.test.sh
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY=$(command -v python || command -v python3)
TMP=$(mktemp -d)
export CLAUDE_CONFIG_DIR="$TMP/cfg" GIT_CEILING_DIRECTORIES="$TMP"
AUTO="$CLAUDE_CONFIG_DIR/sessions/auto"
P="$TMP/proj"; mkdir -p "$P/sub"; git -C "$P" init -q
FAIL=0
fail() { echo "FAIL: $*"; FAIL=1; }
# hk <subcommand> <stdin>: stdout lands in $OUT; any exit but 0 fails (2 would block a compaction)
hk() { OUT=$(printf '%s' "$2" | "$PY" "$DIR/compaction.py" "$1" 2>"$TMP/err"); local rc=$?; [ "$rc" -eq 0 ] || fail "$1 exited $rc: $(cat "$TMP/err")"; }
# tx <tokens>: append a synthetic assistant line whose input usage sums to <tokens>
tx() { jq -nc --argjson t "$1" '{type:"assistant",message:{role:"assistant",usage:{input_tokens:10,cache_creation_input_tokens:0,cache_read_input_tokens:($t-10),output_tokens:5}}}' >> "$TX"; }
batch() { jq -nc --arg s "$SID" --arg t "$TX" --arg c "${CWD:-$P}" --arg a "${AGENT:-}" '{session_id:$s,transcript_path:$t,cwd:$c,hook_event_name:"PostToolBatch",tool_calls:[]} + (if $a != "" then {agent_id:$a} else {} end)'; }
at() { tx "$1"; hk remind "$(batch)"; }

# {} and bad input: silent, exit 0, nothing written (smoke runs every registered command this way)
for sub in remind keep save start newest bogus; do
  hk "$sub" '{}'; [ -z "$OUT" ] || fail "$sub printed on {}: $OUT"
  hk "$sub" 'not json'
done
[ ! -e "$CLAUDE_CONFIG_DIR" ] || fail "{} or bad input wrote files: $(find "$CLAUDE_CONFIG_DIR")"

# Reminder: from 170K, again at every further 40K step, once per step; a 50K drop resets; never for subagents
SID=abcdefgh-0001; TX="$TMP/t1.jsonl"; : > "$TX"
at 100000; [ -z "$OUT" ] || fail "reminded at 100K"
at 170000; printf '%s' "$OUT" | jq -e '.hookSpecificOutput.hookEventName == "PostToolBatch" and (.hookSpecificOutput.additionalContext | test("170K") and test("proj-abcdefgh\\.md"))' >/dev/null || fail "no reminder at 170K: $OUT"
at 175000; [ -z "$OUT" ] || fail "second reminder inside the 170K step"
at 190000; [ -z "$OUT" ] || fail "reminded at 190K"
at 210000; printf '%s' "$OUT" | grep -q '210K' || fail "no reminder at 210K: $OUT"
at 100000; [ -z "$OUT" ] || fail "reminded right after a drop"
at 170000; [ -n "$OUT" ] || fail "a 50K drop did not reset the reminder"
AGENT=sub1 at 260000; [ -z "$OUT" ] || fail "reminded a subagent"
mkdir -p "$AUTO"; printf 'auto handoff, unverified\n' > "$AUTO/proj-abcdefgh.md"
CWD="$TMP/plain dir" at 250000; printf '%s' "$OUT" | grep -q 'proj-abcdefgh\.md' || fail "after a cwd move the reminder lost the handoff: $OUT"

# Size source: zero-usage and system lines skipped; a usage line 400 KB from the end still found; else silent
SID=zzzzzzzz-0002; TX="$TMP/t2.jsonl"; : > "$TX"; tx 180000
jq -nc '{type:"assistant",message:{usage:{input_tokens:0,cache_creation_input_tokens:0,cache_read_input_tokens:0}}}' >> "$TX"
jq -nc '{type:"system",subtype:"compact_boundary"}' >> "$TX"
hk remind "$(batch)"; printf '%s' "$OUT" | grep -q '180K' || fail "a zero-usage or system line hid the size: $OUT"
SID=wwwwwwww-0003; TX="$TMP/t3.jsonl"; : > "$TX"; tx 180000
"$PY" -c 'import json,sys; f=open(sys.argv[1],"a"); [f.write(json.dumps({"type":"user","message":{"content":"x"*1000}})+"\n") for _ in range(400)]' "$TX"
hk remind "$(batch)"; [ -n "$OUT" ] || fail "missed a usage line 400 KB from the end"
SID=nnnnnnnn-0004; TX="$TMP/t4.jsonl"; jq -nc '{type:"user",message:{content:"hi"}}' > "$TX"
hk remind "$(batch)"; [ -z "$OUT" ] || fail "reminded with no usage line"
TX="$TMP/missing.jsonl"; hk remind "$(batch)"; [ -z "$OUT" ] || fail "reminded with no transcript"
TX="$TMP"; hk remind "$(batch)"; [ -z "$OUT" ] || fail "reminded with a folder as the transcript"

# Repo name: main checkout, subfolder and worktree share it; outside git, the folder name, sanitized
nm() { "$PY" -c 'import sys; sys.path.insert(0, sys.argv[1]); from compaction import repo_name; print(repo_name(sys.argv[2]))' "$DIR" "$1"; }
git -C "$P" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
git -C "$P" worktree add -q "$TMP/wt-feature" -b feature
mkdir -p "$TMP/plain dir"
[ "$(nm "$P")" = proj ] || fail "repo name: $(nm "$P")"
[ "$(nm "$P/sub")" = proj ] || fail "repo name from a subfolder: $(nm "$P/sub")"
[ "$(nm "$TMP/wt-feature")" = proj ] || fail "worktree name: $(nm "$TMP/wt-feature")"
[ "$(nm "$TMP/plain dir")" = plain_dir ] || fail "name outside git: $(nm "$TMP/plain dir")"

# PreCompact keep-list: under 10,000 characters, every heading, names the handoff only when it exists; silent for subagents
pre() { jq -nc --arg s "$SID" --arg c "${CWD:-$P}" --arg a "${AGENT:-}" '{session_id:$s,cwd:$c,hook_event_name:"PreCompact",trigger:"auto",custom_instructions:null} + (if $a != "" then {agent_id:$a} else {} end)'; }
SID=kkkkkkkk-0005
hk keep "$(pre)"
{ [ -n "$OUT" ] && [ "${#OUT}" -lt 10000 ]; } || fail "keep-list empty or ${#OUT} chars"
for h in 'Goal' 'Done' 'Ruled out' 'Identifiers found' 'In progress' 'Remaining' 'Constraints the user set'; do
  printf '%s' "$OUT" | grep -qF "$h" || fail "keep-list lacks '$h'"
done
printf '%s' "$OUT" | grep -q 'proj-kkkkkkkk.md' && fail "keep-list names a handoff that does not exist"
mkdir -p "$AUTO"; printf 'auto handoff, unverified\n' > "$AUTO/proj-kkkkkkkk.md"
hk keep "$(pre)"
{ printf '%s' "$OUT" | grep -q 'proj-kkkkkkkk.md' && printf '%s' "$OUT" | grep -q 'source of truth'; } || fail "keep-list does not point at the handoff"
CWD="$TMP/plain dir"; hk keep "$(pre)"; CWD=""
printf '%s' "$OUT" | grep -q 'proj-kkkkkkkk.md' || fail "after a cwd move the keep-list lost the handoff"
AGENT=sub1; hk keep "$(pre)"; AGENT=""; [ -z "$OUT" ] || fail "keep-list for a subagent"

# PostCompact save: appends time, trigger and summary; an empty or missing summary leaves a marker and git status
pc() { jq -nc --arg s "$SID" --arg c "$P" --arg t "$1" --arg a "${AGENT:-}" '{session_id:$s,cwd:$c,hook_event_name:"PostCompact",trigger:$t} + (if ($ARGS.positional | length) > 0 then {compact_summary:$ARGS.positional[0]} else {} end) + (if $a != "" then {agent_id:$a} else {} end)' --args "${@:2}"; }
SID=ssssssss-0006; SUM="$AUTO/proj-ssssssss.summaries.md"
hk save "$(pc auto 'Ruled out: retry with --force, it breaks the lock')"
{ grep -qF 'Ruled out: retry with --force' "$SUM" && grep -q '^## .*auto' "$SUM"; } || fail "summary not saved with its trigger"
hk save "$(pc manual 'second summary')"; [ "$(grep -c '^## ' "$SUM")" = 2 ] || fail "second save did not append"
: > "$P/untracked-file.txt"
hk save "$(pc auto '')"; grep -q 'untracked-file.txt' "$SUM" || fail "empty summary left no git status"
hk save "$(pc auto)"; [ "$(grep -c 'compact_summary was empty or missing' "$SUM")" = 2 ] || fail "missing summary left no marker"
# Raw UTF-8 on stdin (Claude Code sends it unescaped) is saved byte-exact
"$PY" -c 'import json,sys; sys.stdout.buffer.write(json.dumps({"session_id":sys.argv[1],"cwd":sys.argv[2],"trigger":"auto","compact_summary":"\u05e0\u05e4\u05e1\u05dc: --force"}, ensure_ascii=False).encode("utf-8"))' "$SID" "$P" > "$TMP/he.json"
hk save "$(cat "$TMP/he.json")"
"$PY" -c 'import sys; sys.exit(0 if "\u05e0\u05e4\u05e1\u05dc: --force" in open(sys.argv[1], encoding="utf-8").read() else 1)' "$SUM" || fail "non-ASCII summary not saved as UTF-8"
AGENT=sub1; SID=aaaaaaaa-0007; hk save "$(pc auto 'x')"; AGENT=""
[ ! -e "$AUTO/proj-aaaaaaaa.summaries.md" ] || fail "saved a subagent's summary"
mkdir -p "$TMP/cfg-bad/sessions"; : > "$TMP/cfg-bad/sessions/auto"
CLAUDE_CONFIG_DIR="$TMP/cfg-bad" hk save "$(pc auto 'x')"   # sessions/auto is a file: exit 0, nothing printed
[ -z "$OUT" ] || fail "save printed on an error: $OUT"
CLAUDE_CONFIG_DIR="$TMP/cfg-bad" hk keep "$(pre)"   # not an error path: the generic keep-list, no handoff path
printf '%s' "$OUT" | grep -q 'sessions/auto' && fail "keep named a handoff under a broken folder: $OUT"

# SessionStart: compact injects this session's handoff (capped, with a note); clear and startup give one pointer line
ss() { jq -nc --arg s "$SID" --arg c "${CWD:-$P}" --arg src "$1" '{session_id:$s,cwd:$c,hook_event_name:"SessionStart",source:$src}'; }
age() { "$PY" -c 'import os,sys,time; t=time.time()-float(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$1" "$2"; }
SID=cccccccc-0008; H="$AUTO/proj-cccccccc.md"
hk start "$(ss compact)"; [ -z "$OUT" ] || fail "compact with no handoff printed: $OUT"
printf 'auto handoff, unverified\n## Goal\nship the parser\n' > "$H"
hk start "$(ss compact)"
{ printf '%s' "$OUT" | grep -q 'ship the parser' && printf '%s' "$OUT" | grep -q 'proj-cccccccc.md'; } || fail "compact did not inject the handoff: $OUT"
CWD="$TMP/plain dir"; hk start "$(ss compact)"; CWD=""
printf '%s' "$OUT" | grep -q 'ship the parser' || fail "after a cwd move compact lost the handoff: $OUT"
CLAUDE_CONFIG_DIR="$TMP/cfg-bad" hk start "$(ss compact)"; [ -z "$OUT" ] || fail "start printed under a broken folder: $OUT"
hk start "$(ss resume)"; [ -z "$OUT" ] || fail "resume printed"
"$PY" -c 'import sys; open(sys.argv[1],"w",encoding="utf-8").write("auto handoff, unverified\n" + "x" * 20000)' "$H"
hk start "$(ss compact)"
{ [ "${#OUT}" -lt 10000 ] && printf '%s' "$OUT" | grep -q 'proj-cccccccc.md for the rest'; } || fail "long handoff: ${#OUT} chars, or no note"
"$PY" -c 'import sys; open(sys.argv[1],"w",encoding="utf-8").write("auto handoff, unverified\n\u05e0\u05e4\u05e1\u05dc\n")' "$H"
hk start "$(ss compact)"
printf '%s' "$OUT" | "$PY" -c 'import sys; sys.exit(0 if "\u05e0\u05e4\u05e1\u05dc" in sys.stdin.buffer.read().decode("utf-8") else 1)' || fail "non-ASCII handoff not injected as UTF-8"
SID=dddddddd-0009
for f in "$AUTO"/*; do age "$f" 7200; done
age "$H" 3600; : > "$AUTO/proj-zzzzzzzz.summaries.md"   # the newest files: a summaries file
: > "$AUTO/proj-extra-ffffffff.md"                       # and another repo whose name extends this one
hk start "$(ss clear)"
{ printf '%s' "$OUT" | grep -q 'proj-cccccccc.md' && printf '%s' "$OUT" | grep -q '/resume-session' \
  && [ "$(printf '%s\n' "$OUT" | grep -c .)" = 1 ]; } || fail "clear: want one pointer line to proj-cccccccc.md: $OUT"
printf '%s' "$OUT" | grep -q 'auto handoff, unverified' && fail "clear injected handoff content"
CWD="$TMP/plain dir"; hk start "$(ss startup)"; CWD=""; [ -z "$OUT" ] || fail "pointed at another repo's handoff"
for f in "$AUTO"/*; do age "$f" 90000; done
hk start "$(ss startup)"; [ -z "$OUT" ] || fail "pointed at a handoff over 24 h old"

# newest: the newer of the curated sessions and this repo's auto handoffs; never summaries or other repos
TAB=$(printf '\t')
nw() { "$PY" "$DIR/compaction.py" newest "$1"; }
CUR="$CLAUDE_CONFIG_DIR/sessions/2026-12-01-topic.md"; echo x > "$CUR"; age "$CUR" 50000
echo x > "$AUTO/other-eeeeeeee.md"; : > "$AUTO/proj-extra-ffffffff.md"   # both newer than everything else
age "$H" 40000; nw "$P" | grep -q "^auto${TAB}.*proj-cccccccc\.md\$" || fail "newest, auto: $(nw "$P")"
age "$H" 60000; nw "$P" | grep -q "^curated${TAB}.*2026-12-01-topic\.md\$" || fail "newest, curated: $(nw "$P")"
[ -z "$(CLAUDE_CONFIG_DIR="$TMP/empty" nw "$P")" ] || fail "newest printed with no sessions"

# Registration: each event runs compaction.py with its subcommand once, through the python wrapper
S="$DIR/../settings.json"
for pair in PostToolBatch:remind PreCompact:keep PostCompact:save SessionStart:start; do
  e=${pair%%:*} sub=${pair#*:}
  [ "$(jq -r --arg e "$e" '.hooks[$e][]?.hooks[].command' "$S" | grep -cF "/hooks/compaction.py\" $sub'")" = 1 ] || fail "settings: $e does not run compaction.py $sub exactly once"
done
[ "$(jq -r '.hooks.SessionStart[] | select(.hooks[0].command | test("compaction.py")) | .matcher' "$S")" = 'compact|clear|startup' ] || fail "settings: SessionStart matcher for compaction.py"
# With the script missing (git rewriting the live config), every registered command exits 0 silently: exit 2 would block a compaction
for e in PostToolBatch PreCompact PostCompact SessionStart; do
  c=$(jq -r --arg e "$e" '[.hooks[$e][]?.hooks[].command | select(test("compaction.py"))][0]' "$S")
  o=$( (export CLAUDE_CONFIG_DIR="$TMP/nohooks"; printf '{"session_id":"x1234567-0"}' | eval "$c") 2>&1 ); rc=$?
  { [ "$rc" -eq 0 ] && [ -z "$o" ]; } || fail "$e with no script: exit $rc, output: $o"
done
# Hot path: the registered PostToolBatch command, 2 MB transcript below 170K, 5 runs; budget enforced off CI only
# 250 ms, was 100: alone on this Windows machine it measured 139 to 174 ms on 2026-12-24, on fd1084c too
mkdir -p "$CLAUDE_CONFIG_DIR/hooks"; cp "$DIR/compaction.py" "$CLAUDE_CONFIG_DIR/hooks/"
cmd=$(jq -r '.hooks.PostToolBatch[0].hooks[0].command' "$S")
SID=uuuuuuuu-0011; TX="$TMP/sanity.jsonl"; : > "$TX"; tx 180000   # proves the timed command really runs the script
printf '%s' "$(batch)" | eval "$cmd" | grep -q '"PostToolBatch"' || fail "the registered remind command did not run the script"
SID=tttttttt-0010; TX="$TMP/big.jsonl"
"$PY" -c 'import json,sys; f=open(sys.argv[1],"w"); [f.write(json.dumps({"type":"user","message":{"content":"y"*2000}})+"\n") for _ in range(1000)]' "$TX"; tx 120000
inp=$(batch); : > "$TMP/terr"
TIMEFORMAT=%R
secs=$(LC_ALL=C; { time (for i in 1 2 3 4 5; do printf '%s' "$inp" | eval "$cmd" >/dev/null 2>>"$TMP/terr" || echo "exit nonzero" >> "$TMP/terr"; done); } 2>&1 )
[ -s "$TMP/terr" ] && fail "registered remind failed: $(cat "$TMP/terr")"
case "$secs" in ''|*[!0-9.]*) fail "timing not measured: $secs" ;; esac
ms=$(awk -v s="$secs" 'BEGIN { printf "%d", s * 1000 / 5 }')
echo "compaction: remind ~${ms} ms per batch through the registered command"
[ -n "${CI:-}" ] || [ "$ms" -lt 250 ] || fail "remind takes ${ms} ms per batch; budget 250 ms"

rm -rf "$TMP"
[ "$FAIL" -eq 0 ] && echo "compaction: all cases pass"
exit "$FAIL"
