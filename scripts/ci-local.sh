#!/usr/bin/env bash
# Run the CI steps of .github/workflows/hooks.yml here, on one commit, from fresh clones on main in temp HOMEs.
# usage: ci-local.sh [ref]     test that commit (default HEAD); a pass is recorded in .git/ci-local-passed
#        ci-local.sh --install add a git pre-push hook that refuses a main whose commit has no recorded pass
# What only CI can still catch: the other two systems, and a suite that breaks a later one (there they share a
# clone, here each gets its own). On Windows, Python and Node see the real home folder, not the temp HOME.
set -uo pipefail
# a git hook or an outer git command must not point the clones at this repo
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
# CI has none of what Claude Code or Orca sets; PYTHONUTF8, for one, hides encoding bugs that fail on the Windows runner
for v in $(compgen -e | grep -E '^(CLAUDE|ORCA_|PYTHON|NODE_OPTIONS$)'); do unset "$v"; done
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
YML=.github/workflows/hooks.yml

if [ "${1:-}" = --install ]; then
  dir=$(git -C "$ROOT" rev-parse --path-format=absolute --git-path hooks) && mkdir -p "$dir" || exit 1
  hook=$dir/pre-push
  if [ -e "$hook" ] && ! grep -q 'ci-local\.sh --install' "$hook"; then
    echo "$hook exists and is not ours: merge it by hand" >&2; exit 1
  fi
  # stands alone, so it still works when the checked-out commit has no scripts/ci-local.sh
  cat > "$hook" <<EOF
#!/bin/sh
# written by scripts/ci-local.sh --install
passed="\$(git rev-parse --git-common-dir)/ci-local-passed"
while read -r _ sha ref _; do
  [ "\$ref" = refs/heads/main ] || continue
  case \$sha in *[!0]*) ;; *) continue ;; esac
  grep -qxF "\$sha" "\$passed" 2>/dev/null && continue
  echo "Push refused: the CI steps have not passed here on \$sha. Run them (about a minute), then push again:" >&2
  echo "  bash \"$ROOT/scripts/ci-local.sh\" \$sha" >&2
  exit 1
done
exit 0
EOF
  chmod +x "$hook" && echo "installed $hook"
  exit
fi

die() { echo "$1" >&2; exit 2; }
SHA=$(git -C "$ROOT" rev-parse --verify -q "${1:-HEAD}^{commit}") || die "no such commit: ${1:-HEAD}"
# Git Bash would rewrite the commit:path argument
WORKFLOW=$(cd "$ROOT" && MSYS_NO_PATHCONV=1 git show "$SHA:$YML") || die "$SHA has no $YML"

# steps: the name of every workflow step that runs something, or its command when it has no name
steps() {
  awk '
    function flush() { if (run != "") print (name != "" ? name : run); name = ""; run = "" }
    function prop(l) { if (l ~ /^name: /) name = substr(l, 7); else if (l ~ /^run: /) run = substr(l, 6) }
    /^      - / { flush(); prop(substr($0, 9)); next }
    /^        [a-z]/ { prop(substr($0, 9)) }
    END { flush() }' <<<"$WORKFLOW"
}

# step NAME: the run text of that workflow step
step() {
  awk -v want="$1" '
    body { match($0, /^ */); if ($0 ~ /^ *$/ || RLENGTH > ind) { print; next } exit }
    /^ *- / { on = 0 }
    /^ *- name: / { n = $0; sub(/^ *- name: /, "", n); on = (n == want) }
    on && /^ *run: / {
      match($0, /^ */); ind = RLENGTH; sub(/^ *run: /, "")
      if ($0 == "|") { body = 1; next }
      print; exit
    }' <<<"$WORKFLOW"
}

# a step this script does not know must stop it: skipping it would record a pass that CI may not give
while read -r s; do
  case "$s" in
    "a changed mod bumps its version"|syntax|"bootstrap plan"|tests) ;;
    "clone into a temp HOME"|"bash --version | head -1 && jq --version") ;;  # job() does the clone
    "install and update under macOS /bin/bash") ;;  # needs a Mac
    *) die "$YML has a step this script does not know: '$s'. Run it here or skip it on purpose" ;;
  esac
done <<<"$(steps)"
for s in "a changed mod bumps its version" syntax "bootstrap plan" tests; do
  [ -n "$(step "$s")" ] || die "$YML has no step named '$s'"
done
tests=$(step tests)
while read -r line; do
  [[ "$line" =~ ^bash\ [A-Za-z0-9_/-]+\.test\.sh$ ]] || die "the tests step has a line this script cannot split out: $line"
done <<<"$tests"

W=$(mktemp -d) || exit 1
git clone -q --no-hardlinks "$ROOT" "$W/ws" && git -C "$W/ws" checkout -q -B main "$SHA" || exit 1
BASE=$(git -C "$ROOT" rev-parse -q --verify origin/main || true)
JOBS=""

# job NAME TEXT: run TEXT in the shell the workflow uses, in its own clone and HOME
job() {
  # jobs report by name, so two with one name would hide a failure
  case " $JOBS " in *" $1 "*) wait; die "two jobs are named $1" ;; esac
  (
    h=$W/$1; mkdir -p "$h" && git clone -q "$W/ws" "$h/.claude" && cd "$h/.claude" || exit 1
    printf '%s\n' "$2" > "$W/$1.step"
    t0=$SECONDS
    HOME="$h" BASE="$BASE" "$BASH" --noprofile --norc -eo pipefail "$W/$1.step" > "$W/$1.log" 2>&1
    echo "$? $((SECONDS - t0))s" > "$W/$1.rc"
  ) &
  JOBS="$JOBS $1"
}

for s in "a changed mod bumps its version" syntax "bootstrap plan"; do
  job "${s// /-}" "$(step "$s")"
done
# 2026-12-24: the compaction suite checks a time budget, so it runs alone, after the rest: with 16 jobs at once it
# measured 184 to 366 ms, alone 129 ms
timed=""
while read -r line; do
  [ "$line" = "bash hooks/compaction.test.sh" ] && { timed=$line; continue; }
  n=${line#bash }; n=${n%.test.sh}; job "${n//\//-}" "$line"
done <<<"$tests"
wait
if [ -n "$timed" ]; then job hooks-compaction "$timed"; wait; fi

fail=0
for n in $JOBS; do
  rc=$(cat "$W/$n.rc" 2>/dev/null || echo "no result")
  case "$rc" in
    "0 "*) echo "ok    $n ${rc#0 }" ;;
    *) echo "FAIL  $n ($rc)"; tail -n 15 "$W/$n.log" 2>/dev/null | sed 's/^/      /'; fail=1 ;;
  esac
done
if [ "$fail" != 0 ]; then echo "$SHA failed; logs in $W" >&2; exit 1; fi
echo "$SHA" >> "$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir)/ci-local-passed"
rm -rf "$W"
echo "all steps pass on $SHA ($(uname -s) only)"
