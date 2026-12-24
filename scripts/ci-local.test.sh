#!/usr/bin/env bash
# Tests for ci-local.sh: a tiny repo with its own workflow, pushed to a bare remote through the real pre-push hook.
set -u
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAIL=0
R=$T/repo
YML=$R/.github/workflows/hooks.yml
g() { git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
# expect NAME WANT_RC TEXT CMD...: CMD exits WANT_RC (0, or 1 for any failure) and prints TEXT
expect() {
  local name=$1 want=$2 text=$3 out rc; shift 3
  out=$("$@" 2>&1); rc=$?; [ "$rc" = 0 ] || rc=1
  if [ "$rc" != "$want" ] || [[ "$out" != *"$text"* ]]; then
    echo "FAIL $name: rc=$rc, wanted $want and '$text' in:"; printf '%s\n' "$out" | sed 's/^/  /'; FAIL=1
  fi
}

git init -q --bare "$T/remote.git"
git init -q "$R" && g checkout -q -b main
mkdir -p "$R/.github/workflows" "$R/scripts" "$R/hooks"
cp "$DIR/ci-local.sh" "$R/scripts/"
echo '* text=auto eol=lf' > "$R/.gitattributes"
cat > "$YML" <<'EOF'
jobs:
  test:
    steps:
      - uses: actions/checkout@v7
      - name: a changed mod bumps its version
        run: |
          echo "base $BASE"
      - name: syntax
        run: |
          for f in hooks/*.sh; do bash -n "$f" || exit 1; done

          echo syntax done
      # a comment between steps
      - name: bootstrap plan
        working-directory: x
        run: echo plan
      - name: tests
        run: |
          bash hooks/one.test.sh
          bash hooks/two.test.sh
      - name: install and update under macOS /bin/bash
        run: exit 9
EOF
# passes only as CI runs it: on main, inside a clone in a temp HOME
echo '[ "$(git branch --show-current)" = main ] && [ "$HOME/.claude" -ef "$PWD" ]' > "$R/hooks/one.test.sh"
echo 'exit 0' > "$R/hooks/two.test.sh"
g add . && g commit -qm "chore: start" && g remote add origin "$T/remote.git"
CI=("$BASH" "$R/scripts/ci-local.sh")

expect "install" 0 "installed" "${CI[@]}" --install
expect "install twice" 0 "installed" "${CI[@]}" --install
expect "untested main is refused" 1 "Push refused" g push -q origin main
expect "another branch is not" 0 "" g push -q origin main:refs/heads/feat/x
expect "all steps pass" 0 "all steps pass on $(g rev-parse HEAD)" "${CI[@]}"
expect "tested main goes through" 0 "" g push -q origin main

g checkout -q -b fix/y; echo 'echo two broke; exit 1' > "$R/hooks/two.test.sh"; g commit -qam "fix: y"
expect "a failing suite fails the run and is named" 1 "FAIL  hooks-two" "${CI[@]}"
expect "its output is shown" 1 "two broke" "${CI[@]}"
expect "a failed commit is refused as main" 1 "Push refused" g push -q origin fix/y:main
echo 'exit 0' > "$R/hooks/two.test.sh"
expect "an uncommitted fix does not count" 1 "FAIL  hooks-two" "${CI[@]}"
g commit -qam "fix: z"
expect "a ref can be named" 0 "all steps pass" "${CI[@]}" fix/y
expect "the tested branch goes to main" 0 "" g push -q origin fix/y:main

g checkout -q -b test/env fix/y
echo '[ -z "${PYTHONUTF8:-}${CLAUDE_X:-}${ORCA_X:-}" ]' > "$R/hooks/two.test.sh"; g commit -qam "test: env"
expect "variables Claude Code and Orca set do not reach a suite" 0 "all steps pass" env PYTHONUTF8=1 CLAUDE_X=1 ORCA_X=1 "${CI[@]}"

g checkout -q -b test/names fix/y
echo 'exit 1' > "$R/scripts/two.test.sh"
awk '{ print } /two\.test/ { sub(/hooks/, "scripts"); print }' "$YML" > "$T/yml" && cp "$T/yml" "$YML"
g add . && g commit -qm "test: one file name in two folders"
expect "suites that share a file name are told apart" 1 "FAIL  scripts-two" "${CI[@]}"

# hooks/compaction.test.sh checks a time budget, so it runs alone: listed first here, it still starts after every
# other job has ended, a failed one included
g checkout -q -b test/timed fix/y
O=$T/order
awk -v o="$O" '/run: echo plan/ { sub(/echo plan/, "sleep 2; echo ended >> " o) }
  /^ *bash hooks\/one/ { first = $0; sub(/one/, "compaction", first); print first } { print }' "$YML" > "$T/yml" && cp "$T/yml" "$YML"
echo "sleep 2; echo ended >> '$O'" > "$R/hooks/one.test.sh"
echo "echo ended >> '$O'" > "$R/hooks/two.test.sh"
echo "echo timed >> '$O'" > "$R/hooks/compaction.test.sh"
g add . && g commit -qm "test: a timed suite"
expect "the timed suite is one of the jobs" 0 "ok    hooks-compaction" "${CI[@]}"
[ "$(tr '\n' ' ' < "$O")" = "ended ended ended timed " ] || { echo "FAIL the timed suite did not wait for the others: $(tr '\n' ' ' < "$O")"; FAIL=1; }
echo "echo ended >> '$O'; exit 1" > "$R/hooks/two.test.sh"; g commit -qam "test: another suite fails"; : > "$O"
expect "a failure elsewhere still fails the run" 1 "FAIL  hooks-two" "${CI[@]}"
[ "$(tail -n 1 "$O")" = timed ] || { echo "FAIL the timed suite did not run after another one failed: $(tr '\n' ' ' < "$O")"; FAIL=1; }
echo "exit 0" > "$R/hooks/two.test.sh"; echo "echo too slow; exit 1" > "$R/hooks/compaction.test.sh"; g commit -qam "test: the timed suite fails"
expect "a failure in the timed suite fails the run" 1 "FAIL  hooks-compaction" "${CI[@]}"
grep -qxF "$(g rev-parse HEAD)" "$R/.git/ci-local-passed" && { echo "FAIL a failure in the timed suite was recorded as a pass"; FAIL=1; }

g checkout -q -b ci/new fix/y
printf '      - run: exit 9\n' >> "$YML"; g commit -qam "ci: new step"
expect "an unknown step stops the run" 1 "does not know: 'exit 9'" "${CI[@]}"
expect "and its commit is refused as main" 1 "Push refused" g push -q origin ci/new:main

g checkout -q -b ci/gone fix/y
sed '/name: bootstrap plan/,/run: echo plan/d' "$YML" > "$T/yml" && cp "$T/yml" "$YML"; g commit -qam "ci: drop a step"
expect "a missing step is an error, not a skip" 1 "no step named 'bootstrap plan'" "${CI[@]}"
expect "an unknown ref is an error" 1 "no such commit" "${CI[@]}" nope

echo '#!/bin/sh' > "$R/.git/hooks/pre-push"
expect "someone else's hook is kept" 1 "not ours" "${CI[@]}" --install

[ "$FAIL" = 0 ] && echo "ci-local: all cases pass"
exit "$FAIL"
