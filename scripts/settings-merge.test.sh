#!/usr/bin/env bash
# Run: bash ~/.claude/scripts/settings-merge.test.sh
# settings-merge.js: key-path merge, set-merged arrays, conflicts keep yours, values never printed,
# and in a git merge (side unknown) a conflict is left to git.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP=$(mktemp -d)
FAIL=0
fail() { echo "FAIL: $1"; FAIL=1; }
# m <base|-> <yours> <cc-jig>: merge JSON strings as update.sh does (CC_JIG_MERGE_LOG set); result in $TMP/out,
# printed lines in $OUT, exit code in $RC
m() {
  local b="$1"
  [ "$b" = - ] || { printf '%s' "$1" > "$TMP/base"; b="$TMP/base"; }
  printf '%s' "$2" > "$TMP/yours"; printf '%s' "$3" > "$TMP/cc"
  OUT=$(CC_JIG_MERGE_LOG="$TMP/mlog" node "$DIR/settings-merge.js" "$b" "$TMP/yours" "$TMP/cc" "$TMP/out" 2>&1); RC=$?
}
want() { jq -e "$1" "$TMP/out" >/dev/null 2>&1 || fail "$2: got $(cat "$TMP/out" 2>/dev/null)"; }

m '{"a":1,"b":1}' '{"a":2,"b":1}' '{"a":1,"b":2,"c":3}'
want '. == {"a":2,"b":2,"c":3}' "disjoint changes both apply"
[ -z "$OUT" ] || fail "disjoint changes printed: $OUT"

m '{"model":"a"}' '{"model":"mine"}' '{"model":"theirs"}'
want '.model == "mine"' "a value both changed keeps yours"
printf '%s' "$OUT" | grep -q '^settings.json model: you and cc-jig both changed it; kept yours$' || fail "conflict line: $OUT"
[ "$RC" = 0 ] || fail "a conflict in an update: want exit 0, got $RC"

# values are never printed, whatever the key: a hook command can hold a token as well as env can
m '{"env":{"API_TOKEN":"s0"},"statusLine":{"command":"c0"}}' '{"env":{"API_TOKEN":"s1-mine"},"statusLine":{"command":"curl -H tok-mine"}}' \
  '{"env":{"API_TOKEN":"s2-theirs"},"statusLine":{"command":"curl -H tok-theirs"}}'
want '.env.API_TOKEN == "s1-mine" and .statusLine.command == "curl -H tok-mine"' "secret conflict keeps yours"
printf '%s' "$OUT" | grep -q '^settings.json env.API_TOKEN: ' && printf '%s' "$OUT" | grep -q '^settings.json statusLine.command: ' || fail "conflict paths: $OUT"
printf '%s' "$OUT" | grep -qE 's1-mine|s2-theirs|tok-mine|tok-theirs|s0|c0' && fail "a value was printed: $OUT"

m '{"p":["A","B"]}' '{"p":["A","B","C"]}' '{"p":["A","D"]}'
want '.p == ["A","D","C"]' "plain arrays merge as sets"
m '{"p":["A","B"]}' '{"p":["A"]}' '{"p":["A","B","D"]}'
want '.p == ["A","D"]' "an item you removed stays removed when cc-jig adds another"

H1='{"matcher":"Bash","hooks":[{"type":"command","command":"g.sh"}]}'
m "{\"h\":[$H1]}" "{\"h\":[$H1,{\"y\":1}]}" "{\"h\":[$H1,{\"n\":1}]}"
want '.h | length == 3 and .[1] == {"n":1} and .[2] == {"y":1}' "hook added on both sides keeps both"
m "{\"h\":[$H1]}" '{"h":[{"edited":"mine"}]}' '{"h":[{"edited":"theirs"}]}'
want '.h == [{"edited":"mine"}]' "the same hook edited on both sides keeps yours, not both"
printf '%s' "$OUT" | grep -q '^settings.json h: you and cc-jig both changed it; kept yours$' || fail "edited hook conflict not reported: $OUT"
# key order inside an object does not make it a different item
m '{"h":[{"a":1,"b":2}]}' '{"h":[{"b":2,"a":1}]}' '{"h":[{"a":1,"b":2},{"n":1}]}'
want '.h | length == 2' "reordered keys count as the same item"

m '{"k":1,"j":1}' '{"j":1}' '{"k":1,"j":1,"n":1}'
want 'has("k") | not' "a key you removed stays removed"
m '{"k":1,"j":1}' '{"k":1,"j":2}' '{"j":1}'
want '. == {"j":2}' "a key cc-jig removed goes, your other edits stay"

# install carry-over: no base
m - '{"model":"mine","permissions":{"allow":["A"]},"hooks":{"PreToolUse":[{"u":1}]},"mine":true}' \
    '{"model":"cc","permissions":{"allow":["B"],"defaultMode":"auto"},"hooks":{"PreToolUse":[{"g":1}]}}'
want '.model == "mine" and .permissions.allow == ["B","A"] and .permissions.defaultMode == "auto" and .hooks.PreToolUse == [{"g":1},{"u":1}] and .mine' "carry-over"
[ "$(jq -c 'keys_unsorted' "$TMP/out")" = '["model","permissions","hooks","mine"]' ] || fail "key order is not cc-jig's then yours: $(jq -c 'keys_unsorted' "$TMP/out")"

m '' '{"__proto__":{"x":1},"a":1}' '{"a":1}'
grep -q '"__proto__"' "$TMP/out" || fail "a __proto__ key was dropped"
want '.a == 1' "empty base file counts as {}"
printf '\357\273\277{"a":1}' > "$TMP/bom"; printf '{"a":2}' > "$TMP/cc2"
node "$DIR/settings-merge.js" - "$TMP/bom" "$TMP/cc2" "$TMP/out" >/dev/null 2>&1 && want '.a == 1' "a BOM is read"

printf 'keep' > "$TMP/out"
m - '{"a":' '{"a":1}'
[ "$RC" = 2 ] || fail "invalid JSON: want exit 2, got $RC"
[ "$(cat "$TMP/out")" = keep ] || fail "invalid JSON: output was written"
m - '[1]' '{"a":1}'
[ "$RC" = 2 ] || fail "a non-object: want exit 2, got $RC"
node "$DIR/settings-merge.js" a b >/dev/null 2>&1; [ $? = 2 ] || fail "bad usage: want exit 2"

# CC_JIG_MERGE_LOG collects the conflict lines for update.sh
: > "$TMP/log"
printf '{"m":"a"}' > "$TMP/base"; printf '{"m":"b"}' > "$TMP/yours"; printf '{"m":"c"}' > "$TMP/cc"
CC_JIG_MERGE_LOG="$TMP/log" node "$DIR/settings-merge.js" "$TMP/base" "$TMP/yours" "$TMP/cc" "$TMP/out" >/dev/null
grep -q '^settings.json m: you and cc-jig both changed it; kept yours$' "$TMP/log" || fail "CC_JIG_MERGE_LOG not written"

# Side unknown (no update, no rebase): a value both changed stays as checked out (%A, the 3rd argument), exit 1
printf '{"m":"a","k":1}' > "$TMP/base"; printf '{"m":"b","k":1}' > "$TMP/B"; printf '{"m":"c","k":2}' > "$TMP/A"
OUT=$(cd "$TMP" && node "$DIR/settings-merge.js" "$TMP/base" "$TMP/B" "$TMP/A" "$TMP/out" 2>&1); RC=$?
[ "$RC" = 1 ] || fail "side unknown with a conflict: want exit 1, got $RC"
want '. == {"m":"c","k":2}' "side unknown keeps the checked-out value"
printf '%s' "$OUT" | grep -q '^settings.json m: both sides changed it; left as checked out' || fail "side unknown line: $OUT"

# Through git: the driver as bootstrap.sh configures it, in a merge (%A is yours) and in a rebase (%B is yours)
G="$TMP/g"; git init -q -b main "$G"
git -C "$G" config user.name t; git -C "$G" config user.email t@example.com; git -C "$G" config core.autocrlf false
git -C "$G" config merge.cc-jig-settings.driver "node \"$DIR/settings-merge.js\" %O %B %A %A"
echo 'settings.json merge=cc-jig-settings' > "$G/.gitattributes"
printf '{"model":"a","x":1,"y":1}\n' > "$G/settings.json"; git -C "$G" add -A; git -C "$G" commit -qm base
git -C "$G" checkout -qb up; printf '{"model":"theirs","x":2,"y":1}\n' > "$G/settings.json"; git -C "$G" commit -qam up
git -C "$G" checkout -q main; printf '{"model":"mine","x":1,"y":2}\n' > "$G/settings.json"; git -C "$G" commit -qam mine
git -C "$G" merge -q up >/dev/null 2>&1 && fail "git merge with a value both changed: want a conflict"
[ -n "$(git -C "$G" ls-files -u)" ] || fail "git merge: settings.json not marked as conflicted"
jq -e '. == {"model":"mine","x":2,"y":2}' "$G/settings.json" >/dev/null || fail "git merge: want yours plus both edits, got $(cat "$G/settings.json")"
git -C "$G" merge --abort
git -C "$G" rebase -q up >/dev/null 2>&1 || fail "git rebase with a value both changed: want your value, not a stop"
jq -e '. == {"model":"mine","x":2,"y":2}' "$G/settings.json" >/dev/null || fail "git rebase: want yours plus both edits, got $(cat "$G/settings.json")"
git -C "$G" rebase --abort 2>/dev/null
git -C "$G" checkout -qb disjoint up~1; printf '{"model":"a","x":1,"y":3}\n' > "$G/settings.json"; git -C "$G" commit -qam y
git -C "$G" merge -q --no-edit up >/dev/null 2>&1 || fail "git merge with disjoint edits: want a clean merge"
jq -e '. == {"model":"theirs","x":2,"y":3}' "$G/settings.json" >/dev/null || fail "git merge disjoint: got $(cat "$G/settings.json")"

rm -rf "$TMP"
[ "$FAIL" -eq 0 ] && echo "settings-merge: all cases pass"
exit "$FAIL"
