#!/usr/bin/env bash
# scrub.py: what is deleted, trashed or refused, and that a refusal changes nothing.
# Every path lives under one mktemp dir; the env overrides point temp, home and trash there.
cd "$(dirname "$0")"
PY=$(command -v python || command -v python3)
S="$PWD/scrub.py"
T=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$T"' EXIT  # -P: scrub prints resolved paths (macOS /var is /private/var)
WIN=; [[ $OSTYPE == msys* || $OSTYPE == cygwin* ]] && WIN=1 && T=$(cygpath -m "$T") && S=$(cygpath -m "$S")
export SCRUB_TEMP="$T/temp" SCRUB_HOME="$T/home" SCRUB_TRASH="$T/trash"
H=$SCRUB_HOME P=$SCRUB_HOME/p
mkdir -p "$SCRUB_TEMP/claude/a/b" "$H/dl" "$H/Desktop" "$P"
FAIL=0

run() { OUT=$("$PY" -X utf8 "$S" "$@" 2>&1); RC=$?; }
expect() { # name rc prefix args...: exit code and an output fragment
  local n=$1 rc=$2 pre=$3; shift 3; run "$@"
  [[ $RC == "$rc" && $OUT == *"$pre"* ]] || { echo "FAIL $n (want $rc, '$pre'): rc=$RC $OUT"; FAIL=1; }
}
gone() { [ ! -e "$2" ] || { echo "FAIL $1: $2 still exists"; FAIL=1; }; }
there() { [ -e "$2" ] || { echo "FAIL $1: $2 is missing"; FAIL=1; }; }
trash_empty() { [ -z "$(ls -A "$SCRUB_TRASH" 2>/dev/null)" ] || { echo "FAIL $1: trash not empty"; FAIL=1; }; }
g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main -c core.autocrlf=false "$@"; }
link() { if [ -n "$WIN" ]; then "$PY" -c 'import _winapi, sys; _winapi.CreateJunction(sys.argv[1], sys.argv[2])' "$1" "$2"; else ln -s "$1" "$2"; fi; }
entry() { sed -n 's/.* -> \([^ ]*\) .*/\1/p' <<<"$OUT" | head -1; }  # the trash entry a "trashed:" line names
wt_left() { # name fragment branch: git no longer lists the worktree, and its branch stays
  [[ $(git -C "$P/proj" worktree list) != *"$2"* ]] || { echo "FAIL $1: still listed"; FAIL=1; }
  [ -n "$(git -C "$P/proj" branch --list "$3")" ] || { echo "FAIL $1: branch $3 gone"; FAIL=1; }
}

# canary: if the overrides did not reach scrub.py, $T (a temp dir) would read as throwaway; stop before anything runs
mkdir -p "$H/dl/canary"
run --dry-run "$H/dl/canary"
[[ $OUT == "would trash:"* ]] || { echo "FAIL canary: env overrides not applied: $OUT"; exit 1; }

# temp_delete
mkdir -p "$SCRUB_TEMP/claude/a/b/x" "$SCRUB_TEMP/tmp.abc"; echo 1 > "$SCRUB_TEMP/claude/a/b/x/f"
expect temp_delete 0 "deleted:" "$SCRUB_TEMP/claude/a/b/x" "$SCRUB_TEMP/tmp.abc"
gone temp_delete "$SCRUB_TEMP/claude/a/b/x"; gone temp_delete "$SCRUB_TEMP/tmp.abc"; trash_empty temp_delete

# sdd_and_job
mkdir -p "$H/w/.superpowers/sdd/p1" "$H/.claude/jobs/j/tmp/x"
expect sdd_and_job 0 "deleted:" "$H/w/.superpowers/sdd/p1" "$H/.claude/jobs/j/tmp/x"
gone sdd_and_job "$H/w/.superpowers/sdd/p1"; gone sdd_and_job "$H/.claude/jobs/j/tmp/x"

# dotdot: a temp spelling that resolves under home is judged where it lands
mkdir -p "$H/dl/dd"
expect dotdot 0 "would trash:" --dry-run "$SCRUB_TEMP/claude/a/b/../../../../home/dl/dd"

# link_only: a link goes, its target stays; a dir holding a link is deleted without following it
mkdir -p "$H/keep" "$H/keep2" "$SCRUB_TEMP/claude/a/b/d"; echo k > "$H/keep/f"; echo k > "$H/keep2/f"
link "$H/keep" "$SCRUB_TEMP/claude/a/b/lnk"; link "$H/keep2" "$SCRUB_TEMP/claude/a/b/d/j"
link "$H/keep" "$SCRUB_TEMP/claude/a/b/lnk2"
expect link_only 0 "link removed:" "$SCRUB_TEMP/claude/a/b/lnk"
expect link_slash 0 "link removed:" "$SCRUB_TEMP/claude/a/b/lnk2/"
expect link_only 0 "deleted:" "$SCRUB_TEMP/claude/a/b/d"
there link_only "$H/keep/f"; there link_only "$H/keep2/f"; gone link_only "$SCRUB_TEMP/claude/a/b/lnk"

# trash_roundtrip
mkdir -p "$H/dl/unz"; echo hello > "$H/dl/unz/f"
expect trash_roundtrip 0 "trashed:" "$H/dl/unz"
gone trash_roundtrip "$H/dl/unz"
ENTRY=$(entry)
expect trash_list 0 "$H/dl/unz" --list
expect trash_restore 0 "restored:" --restore "$ENTRY"
[ "$(cat "$H/dl/unz/f" 2>/dev/null)" = hello ] || { echo "FAIL trash_restore: content"; FAIL=1; }
trash_empty trash_restore

# secret
mkdir -p "$H/dl/a"; echo K=1 > "$H/dl/a/.env"
expect secret 1 ".env" "$H/dl/a"
there secret "$H/dl/a/.env"

# locations (dry run, so a bug cannot reach a real folder)
mkdir -p "$H/.claude/skills/x" "$T/w2/sub"
for p in "$H" "$H/Desktop" "$H/.claude/skills/x" "$SCRUB_TEMP" "$SCRUB_TEMP/claude" "$SCRUB_TRASH"; do
  expect "location $p" 1 "refused:" --dry-run "$p"
done
# in a ~/.claude repo only tracked config is refused; ignored caches and copies are judged as usual
mkdir -p "$H/.claude/cache/c/__pycache__" "$H/.claude/cache/d"; echo x > "$H/.claude/cache/c/__pycache__/m.pyc"
echo x > "$H/.claude/cache/d/f"; echo "cache/" > "$H/.claude/.gitignore"; g init -q "$H/.claude"
expect claude_tracked 1 "refused:" --dry-run "$H/.claude/skills/x"
expect claude_cache 0 "would delete:" --dry-run "$H/.claude/cache/c/__pycache__"
expect claude_copy 0 "would trash:" --dry-run "$H/.claude/cache/d"
for p in "$T/w2" .. ./ .; do
  OUT=$(cd "$T/w2/sub" && "$PY" -X utf8 "$S" --dry-run "$p" 2>&1); RC=$?
  [[ $RC == 1 && $OUT == *refused:* ]] || { echo "FAIL location cwd $p: rc=$RC $OUT"; FAIL=1; }
done
# the drive root is judged without the CLI, so no bug in the dry-run path can reach it
ROOT=/; [ -n "$WIN" ] && ROOT=C:/
K=$("$PY" -c 'import sys; sys.path.insert(0, sys.argv[1]); import scrub; print(scrub.classify(sys.argv[2]).kind)' "$PWD" "$ROOT")
[ "$K" = refuse ] || { echo "FAIL location root: $K"; FAIL=1; }

# repo
g init -q "$P/proj"
# node_modules without a slash: git off Windows sees a symlink as a file, which node_modules/ would leave untracked
printf 'build/\ndist/\n__pycache__/\nnode_modules\n.env\n' > "$P/proj/.gitignore"
mkdir -p "$P/proj/src" "$P/proj/src2"; echo a > "$P/proj/src/a.txt"; echo b > "$P/proj/src2/b.txt"
g -C "$P/proj" add -A; g -C "$P/proj" commit -qm "chore: init"
expect repo_root 1 "refused:" --dry-run "$P/proj"
expect repo_gitdir 1 "refused:" --dry-run "$P/proj/.git"
expect repo_tracked 0 "deleted:" "$P/proj/src"
gone repo_tracked "$P/proj/src"; g -C "$P/proj" checkout -q -- src; there repo_tracked "$P/proj/src/a.txt"
echo changed > "$P/proj/src2/b.txt"
expect repo_modified 1 "refused:" "$P/proj/src2"
mkdir -p "$P/proj/new"; echo n > "$P/proj/new/n.txt"
expect repo_untracked 1 "refused:" "$P/proj/new"
there repo_untracked "$P/proj/new/n.txt"
mkdir -p "$P/proj/__pycache__"; echo c > "$P/proj/__pycache__/x.pyc"
expect repo_cache 0 "deleted:" "$P/proj/__pycache__"
mkdir -p "$P/proj/build/out"; echo o > "$P/proj/build/out/app.bin"
expect repo_build 0 "trashed:" "$P/proj/build"
mkdir -p "$P/proj/dist/keys"; echo s > "$P/proj/dist/keys/release.jks"
expect repo_secret 1 "release.jks" "$P/proj/dist"
mkdir -p "$P/proj/node_modules/lib/test"; echo f > "$P/proj/node_modules/lib/test/key.pem"
expect cache_fixture 0 "deleted:" "$P/proj/node_modules"

# nested_clone: clones of a local bare repo inside the project
g init -q --bare "$P/remote.git"
g clone -q "$P/remote.git" "$T/seed" 2>/dev/null; echo r > "$T/seed/r.txt"
g -C "$T/seed" add -A; g -C "$T/seed" commit -qm "chore: seed"; g -C "$T/seed" push -q origin main 2>/dev/null
for c in c1 c2 c3; do g clone -q "$P/remote.git" "$P/proj/vendor/$c" 2>/dev/null; done
expect nested_clean 0 "trashed:" "$P/proj/vendor/c1"
echo u > "$P/proj/vendor/c2/u.txt"; g -C "$P/proj/vendor/c2" add -A; g -C "$P/proj/vendor/c2" commit -qm "chore: local"
expect nested_unpushed 1 "refused:" "$P/proj/vendor/c2"
echo x >> "$P/proj/vendor/c3/r.txt"; g -C "$P/proj/vendor/c3" stash -q
expect nested_stash 1 "refused:" "$P/proj/vendor/c3"
# a folder holding only a clean clone: the clone's own checks stand in for the outer repo's untracked line
g clone -q "$P/remote.git" "$P/proj/vendor2/c4" 2>/dev/null
expect nested_parent 0 "trashed:" "$P/proj/vendor2"

# worktree
g -C "$P/proj" worktree add -q "$P/wt1" -b b1 2>/dev/null
mkdir -p "$P/wt1/__pycache__"; echo o > "$P/wt1/__pycache__/o.pyc"
expect wt_clean 0 "worktree removed:" "$P/wt1"
gone wt_clean "$P/wt1"; wt_left wt_clean /wt1 b1
# ignored files outside caches: the worktree goes to the trash, not through git worktree remove
g -C "$P/proj" worktree add -q "$P/wt6" -b b6 2>/dev/null
mkdir -p "$P/wt6/build"; echo o > "$P/wt6/build/o.bin"
expect wt_ignored 0 "trashed:" "$P/wt6"
gone wt_ignored "$P/wt6"; wt_left wt_ignored /wt6 b6
# a linked node_modules: git worktree remove would empty its target; scrub removes the link, then trashes the rest
mkdir -p "$P/shared/pkg"; echo k > "$P/shared/pkg/index.js"
g -C "$P/proj" worktree add -q "$P/wt7" -b b7 2>/dev/null; link "$P/shared" "$P/wt7/node_modules"
expect wt_link 0 "trashed:" "$P/wt7"
[[ $OUT == *"restore brings back the files only"* ]] || { echo "FAIL wt_link: no restore note: $OUT"; FAIL=1; }
ENTRY=$(entry); there wt_link "$ENTRY/wt7"; gone wt_link "$ENTRY/wt7/node_modules"
there wt_link "$P/shared/pkg/index.js"; wt_left wt_link /wt7 b7
# nested in the main checkout (.claude/worktrees) with node_modules linked to the main one's
mkdir -p "$P/proj/node_modules/pkg"; echo k > "$P/proj/node_modules/pkg/index.js"
W8=$P/proj/.claude/worktrees/w8
g -C "$P/proj" worktree add -q "$W8" -b b8 2>/dev/null; link "$P/proj/node_modules" "$W8/node_modules"; echo n > "$W8/new.txt"
expect wt_nested_refused 1 "remove links first" "$W8"
expect wt_nested_unlink 0 "link removed:" "$W8/node_modules"
there wt_nested_unlink "$P/proj/node_modules/pkg/index.js"
rm "$W8/new.txt"; link "$P/proj/node_modules" "$W8/node_modules"
expect wt_nested 0 "trashed:" "$W8"
ENTRY=$(entry); there wt_nested "$ENTRY/w8"; gone wt_nested "$ENTRY/w8/node_modules"
there wt_nested "$P/proj/node_modules/pkg/index.js"; wt_left wt_nested worktrees/w8 b8
g -C "$P/proj" worktree add -q "$P/proj/.claude/worktrees/w9" -b b9 2>/dev/null
expect wt_nested_clean 0 "worktree removed:" "$P/proj/.claude/worktrees/w9"
# a worktree in the session temp area is still a worktree
g -C "$P/proj" worktree add -q "$SCRUB_TEMP/claude/a/b/wt" -b bt 2>/dev/null; echo n > "$SCRUB_TEMP/claude/a/b/wt/new.txt"
expect temp_worktree 1 "refused:" "$SCRUB_TEMP/claude/a/b/wt"
mkdir -p "$SCRUB_TEMP/claude/a/b/wt/notes"; echo n > "$SCRUB_TEMP/claude/a/b/wt/notes/n.txt"
expect temp_worktree_sub 1 "refused:" "$SCRUB_TEMP/claude/a/b/wt/notes"
expect temp_worktree_tracked 0 "git can restore it" --dry-run "$SCRUB_TEMP/claude/a/b/wt/src"
there temp_worktree "$SCRUB_TEMP/claude/a/b/wt/new.txt"
g -C "$P/proj" worktree add -q "$P/wt2" -b b2 2>/dev/null; echo n > "$P/wt2/new.txt"
expect wt_untracked 1 "refused:" "$P/wt2"
g -C "$P/proj" worktree add -q --detach "$P/wt3" 2>/dev/null
echo d > "$P/wt3/d.txt"; g -C "$P/wt3" add -A; g -C "$P/wt3" commit -qm "chore: detached"
expect wt_detached 1 "refused:" "$P/wt3"
echo A=1 > "$P/proj/.env"
g -C "$P/proj" worktree add -q "$P/wt4" -b b4 2>/dev/null; echo A=2 > "$P/wt4/.env"
expect wt_secret_differs 1 ".env" "$P/wt4"
g -C "$P/proj" worktree add -q "$P/wt5" -b b5 2>/dev/null; cp "$P/proj/.env" "$P/wt5/.env"
expect wt_secret_same 0 "worktree removed:" "$P/wt5"

# all_or_nothing
mkdir -p "$SCRUB_TEMP/tmp.ok"
expect all_or_nothing 1 "refused:" "$SCRUB_TEMP/tmp.ok" "$H/Desktop"
there all_or_nothing "$SCRUB_TEMP/tmp.ok"

# missing
expect missing 0 "skipped:" "$H/dl/nope"

# purge: entries older than 30 days go on the next run, younger ones stay
for e in 20000101-000000-old:31 20000101-000000-young:29; do
  n=${e%%:*}; mkdir -p "$SCRUB_TRASH/$n/x"; echo "$H/x" > "$SCRUB_TRASH/$n/.scrub-origin"
  "$PY" -c 'import os,sys,time; t=time.time()-int(sys.argv[1])*86400; os.utime(sys.argv[2],(t,t))' "${e##*:}" "$SCRUB_TRASH/$n/.scrub-origin"
done
run "$SCRUB_TEMP/tmp.ok"
gone purge "$SCRUB_TRASH/20000101-000000-old"; there purge "$SCRUB_TRASH/20000101-000000-young"

# readonly: a git clone (read-only objects) in temp is deleted
g clone -q "$P/remote.git" "$SCRUB_TEMP/claude/a/b/ro" 2>/dev/null
expect readonly 0 "deleted:" "$SCRUB_TEMP/claude/a/b/ro"
gone readonly "$SCRUB_TEMP/claude/a/b/ro"

# spelling: case, slashes, /c/ form, a space and Hebrew give the same verdict
mkdir -p "$H/dl/sp" "$H/dl/a b שלום"
expect spelling_hebrew 0 "would trash:" --dry-run "$H/dl/a b שלום"
if [ -n "$WIN" ]; then
  X="$H/dl/sp"
  for v in "${X//\//\\}" "${X^^}"; do expect "spelling $v" 0 "would trash:" --dry-run "$v"; done
  c=${X:0:1}; v="/${c,,}/${X:3}"  # Git Bash form, reaching Python as is
  OUT=$(MSYS_NO_PATHCONV=1 "$PY" -X utf8 "$S" --dry-run "$v" 2>&1)
  [[ $OUT == "would trash:"* ]] || { echo "FAIL spelling $v: $OUT"; FAIL=1; }

  # locked: a file held open by another process stops the move and nothing moves
  rm -rf "$SCRUB_TRASH"; mkdir -p "$H/dl/lk"; echo l > "$H/dl/lk/f"
  "$PY" -c 'import sys, time; f = open(sys.argv[1]); time.sleep(6)' "$H/dl/lk/f" & HOLD=$!
  sleep 2
  expect locked 2 "locked" "$H/dl/lk"
  there locked "$H/dl/lk/f"
  trash_empty locked
  wait $HOLD
fi

[ "$FAIL" = 0 ] && echo ok
exit $FAIL
