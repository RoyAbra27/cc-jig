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

rm -rf "$TMP"
[ "$FAIL" -eq 0 ] && echo "compaction: all cases pass"
exit "$FAIL"
