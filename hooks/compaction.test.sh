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

rm -rf "$TMP"
[ "$FAIL" -eq 0 ] && echo "compaction: all cases pass"
exit "$FAIL"
