#!/usr/bin/env bash
# Self-check for export_fixes.py and tally_rows.py on a throwaway repo. Prints FAIL lines; exit 1 on any.
# Usage: bash scripts/fix-mining/selfcheck.sh
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY=$(command -v python || command -v python3)
W=$(mktemp -d); R="$W/my_repo"; FAIL=0
fail() { echo "FAIL fix-mining: $1"; FAIL=1; }
git init -q "$R" && git -C "$R" config user.email a@example.com && git -C "$R" config user.name a
mkdir -p "$R/web"
printf 'one\ntwo\n' > "$R/web/a.test.ts"
git -C "$R" add -A && git -C "$R" commit -qm "feat: widget" -m "fix the thing later"
# a fix by subject, authored in 2020 (the committer date is now), touching only a .test.ts file
printf 'one\nTWO\n' > "$R/web/a.test.ts"
git -C "$R" add -A && GIT_AUTHOR_DATE="2020-01-02T03:04:05+00:00" git -C "$R" commit -qm "fix: two"
# not fixes: a body line, a longer word
printf 'one\nTWO\nthree\n' > "$R/web/a.test.ts"
git -C "$R" add -A && git -C "$R" commit -qm "feat: three" -m "fix: not a fix"
printf 'x\n' > "$R/web/b.txt"
git -C "$R" add -A && git -C "$R" commit -qm "fixture: setup"

out=$("$PY" "$D/export_fixes.py" "$R" "$W/out" 10 2>&1)
[ "$(tail -n +2 "$W/out/fixes.tsv" | wc -l | tr -d ' ')" = 1 ] || fail "only the subject-led fix exports: $out"
row=$(sed -n 2p "$W/out/fixes.tsv")
case "$row" in *"	2020-01-02	"*) ;; *) fail "date is not the author date: $row" ;; esac
[ "$(printf '%s' "$row" | cut -f7)" = 1 ] || fail "a .test.ts file is not a test file: $row"
"$PY" "$D/export_fixes.py" "$R" "$W/out3650" 10 "" "" 3650 >/dev/null 2>&1 || fail "window argument not accepted"

# tally_rows.py: a subject that starts with a double quote must not swallow the next row; an unknown sha is reported
s1=$(git -C "$R" rev-parse HEAD~1); s2=$(git -C "$R" rev-parse HEAD~3)
mkdir -p "$W/t"
printf '## COMMIT %s\nSubject: a long enough quote here\n' "$s1" > "$W/t/batch-01.md"
printf '## COMMIT %s\nSubject: another long quote here\n' "$s2" >> "$W/t/batch-01.md"
{
  printf 'sha\tdate\tscope\tcode_files\tadded\tremoved\ttest_only\torigin_sha\torigin_kind\tdays_since_origin\tbumps_between\torigin_commits\tsubject\n'
  printf '%s\t2020-01-02\t-\t1\t1\t1\t0\t-\tnone\t-1.0\t-1\t0\t"WIP save\n' "$s1"
  printf '%s\t2020-01-02\t-\t1\t1\t1\t0\t-\tnone\t-1.0\t-1\t0\tfix: two\n' "$s2"
} > "$W/t/fixes.tsv"
{
  printf '%s | s | BUG | k | f | c | NONE | "a long enough quote here" | high\n' "$s1"
  printf '%s | s | BUG | k | f | c | NONE | "another long quote here" | high\n' "$s2"
  printf '%s | s | BUG | k | f | c | NONE | "no such commit text" | high\n' "0000000000000000000000000000000000000000"
} > "$W/t/rows.txt"
tout=$("$PY" "$D/tally_rows.py" "$W/t/rows.txt" "$W/t" "$R" 2>&1)
case "$tout" in *"rows: 2 | shas matching export: 2"*) ;; *) fail "tally did not read both shas: $tout" ;; esac
case "$tout" in *"unknown sha"*) ;; *) fail "tally did not report the unknown sha: $tout" ;; esac

find "$W" -type f -delete 2>/dev/null; find "$W" -depth -type d -exec rmdir {} \; 2>/dev/null
exit "$FAIL"
