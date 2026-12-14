#!/usr/bin/env bash
# Run: bash ~/.claude/hooks/update.test.sh (CI also runs it under macOS /bin/bash 3.2: every script runs in $BASH)
# update.sh against a temp upstream and clone: settings.json merges key by key, any other conflict
# changes nothing, refusals leave the clone as it was, and the new update.sh finishes the update.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
R="$DIR/.."
TMP=$(mktemp -d)
FAIL=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t UPDATE_SKIP_INSTALL=1
# CI has no Claude Code: the version gate reads this stub
mkdir -p "$TMP/bin" && printf '#!/bin/sh\necho "2.1.346 (Claude Code)"\n' > "$TMP/bin/claude" && chmod +x "$TMP/bin/claude"
export PATH="$TMP/bin:$PATH"
fail() { echo "FAIL: $1"; FAIL=1; }
# upd: run update.sh in the clone; stdout in $TMP/out, stderr in $TMP/err, exit code in $rc
upd() { (cd "$C" && "$BASH" update.sh "$@" </dev/null >"$TMP/out" 2>"$TMP/err"); rc=$?; }
# set_json <file> <jq filter>
set_json() { jq "$2" "$1" | tr -d '\r' > "$TMP/j" && mv "$TMP/j" "$1"; }
head_is() { [ "$(git -C "$C" rev-parse HEAD)" = "$1" ]; }
clean_state() {
  [ ! -d "$C/.git/rebase-merge" ] && [ ! -d "$C/.git/rebase-apply" ] && [ -z "$(git -C "$C" ls-files -u)" ] && [ ! -f "$C/.git/cc-jig-update" ]
}

U="$TMP/up"; C="$TMP/clone"
git -c init.defaultBranch=main init -q "$U"
mkdir -p "$U/scripts"
printf '{\n  "a": 1,\n  "b": 2,\n  "c": 3\n}\n' > "$U/settings.json"
printf '# rules\nline one\n' > "$U/CLAUDE.md"
cp "$R/update.sh" "$R/bootstrap.sh" "$R/install.sh" "$R/.gitattributes" "$U/"
cp "$R/scripts/settings-merge.js" "$R/scripts/install-skills.sh" "$U/scripts/"
git -C "$U" add -A && git -C "$U" commit -qm init
git clone -q "$U" "$C"

# 1. committed settings.json edits on both sides: merged key by key, yours kept where both changed a value
set_json "$U/settings.json" '.b = 20 | .c = 30' && git -C "$U" commit -qam "upstream b c"
set_json "$C/settings.json" '.b = 99 | .mine = true' && git -C "$C" commit -qam "local b"
upd
[ "$rc" -eq 0 ] || fail "committed merge: want exit 0, got $rc: $(cat "$TMP/err")"
jq -e '.b == 99 and .c == 30 and .mine == true' "$C/settings.json" >/dev/null || fail "committed merge: got $(tr -d '\n ' < "$C/settings.json")"
# the key only, never its values: a value can be a token
grep -qx '  settings.json b: you and cc-jig both changed it; kept yours' "$TMP/out" || fail "committed merge: the kept key is not reported: $(cat "$TMP/out")"
grep -q 'upstream b c' "$TMP/out" || fail "committed merge: the summary does not list the new commit"
grep -q 'Restart Claude Code' "$TMP/out" || fail "committed merge: no restart notice"
clean_state || fail "committed merge: rebase state left behind"

# 2. nothing new: up to date, nothing changes
H=$(git -C "$C" rev-parse HEAD)
upd
[ "$rc" -eq 0 ] && head_is "$H" && grep -q 'already up to date' "$TMP/out" || fail "no-op update: rc $rc, $(cat "$TMP/out" "$TMP/err")"

# 3. uncommitted settings.json edits (as Claude Code writes them): merged, still uncommitted
set_json "$U/settings.json" '.b = 21 | .d = 4' && git -C "$U" commit -qam "upstream b d"
set_json "$C/settings.json" '.b = 77 | .permissions = {"allow": ["Bash(ls:*)"]}'
upd
[ "$rc" -eq 0 ] || fail "uncommitted merge: want exit 0, got $rc: $(cat "$TMP/err")"
jq -e '.b == 77 and .d == 4 and .permissions.allow == ["Bash(ls:*)"]' "$C/settings.json" >/dev/null || fail "uncommitted merge: got $(tr -d '\n ' < "$C/settings.json")"
git -C "$C" diff --quiet HEAD -- settings.json && fail "uncommitted merge: your edits were committed"
[ -z "$(git -C "$C" stash list)" ] || fail "uncommitted merge: a stash was left behind"
clean_state || fail "uncommitted merge: rebase state left behind"
git -C "$C" checkout -q -- settings.json

# 4. an uncommitted CLAUDE.md edit that conflicts with the update: nothing changes, the edit stays
printf '# rules\nline one upstream\n' > "$U/CLAUDE.md" && git -C "$U" commit -qam "upstream CLAUDE.md"
printf '# rules\nline one mine\n' > "$C/CLAUDE.md"
set_json "$C/settings.json" '.mine2 = 1'
H=$(git -C "$C" rev-parse HEAD)
upd
[ "$rc" -eq 1 ] || fail "uncommitted conflict: want exit 1, got $rc"
head_is "$H" || fail "uncommitted conflict: HEAD moved"
grep -q 'line one mine' "$C/CLAUDE.md" || fail "uncommitted conflict: your CLAUDE.md edit is gone"
grep -q '<<<<<<<' "$C/CLAUDE.md" && fail "uncommitted conflict: conflict markers left"
jq -e '.mine2 == 1' "$C/settings.json" >/dev/null || fail "uncommitted conflict: your other uncommitted edit is gone"
[ -z "$(git -C "$C" stash list)" ] || fail "uncommitted conflict: a stash was left behind"
clean_state || fail "uncommitted conflict: rebase state left behind"
grep -q 'CLAUDE.md' "$TMP/err" && grep -q 'Nothing was changed' "$TMP/err" || fail "uncommitted conflict: message: $(cat "$TMP/err")"
git -C "$C" checkout -q -- .

# 5. a commit that conflicts with the update: nothing changes, uncommitted edits stay
printf '# rules\nline one committed\n' > "$C/CLAUDE.md" && git -C "$C" commit -qam "local CLAUDE.md"
set_json "$C/settings.json" '.mine3 = 1'
H=$(git -C "$C" rev-parse HEAD)
upd
[ "$rc" -eq 1 ] && head_is "$H" || fail "commit conflict: rc $rc, HEAD $(git -C "$C" rev-parse --short HEAD)"
clean_state || fail "commit conflict: rebase state left behind"
jq -e '.mine3 == 1' "$C/settings.json" >/dev/null || fail "commit conflict: your uncommitted edit is gone"
grep -q 'rebase upstream/main\|rebase origin/main' "$TMP/err" && grep -q 'Nothing was changed' "$TMP/err" || fail "commit conflict: message: $(cat "$TMP/err")"
git -C "$C" checkout -q -- . && git -C "$C" reset -q --hard HEAD~1
upd
[ "$rc" -eq 0 ] || fail "after dropping the conflicting commit: rc $rc: $(cat "$TMP/err")"

# 5b. a commit of yours cannot be replayed for another reason (here: git has no name and email for you)
printf 'mine\n' > "$C/mine.md" && git -C "$C" add mine.md && git -C "$C" commit -qm "local mine.md"
printf 'upstream\n' > "$U/up.md" && git -C "$U" add up.md && git -C "$U" commit -qm "upstream up.md"
set_json "$C/settings.json" '.mine4 = 1'
H=$(git -C "$C" rev-parse HEAD)
git -C "$C" config user.useConfigOnly true
: > "$TMP/nogit"
(unset GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL; export GIT_CONFIG_GLOBAL="$TMP/nogit" GIT_CONFIG_NOSYSTEM=1; upd; echo "$rc" > "$TMP/rc"); rc=$(cat "$TMP/rc")
git -C "$C" config --unset user.useConfigOnly
[ "$rc" -eq 1 ] && head_is "$H" || fail "no git identity: rc $rc, HEAD $(git -C "$C" rev-parse --short HEAD)"
clean_state || fail "no git identity: rebase state left behind"
jq -e '.mine4 == 1' "$C/settings.json" >/dev/null || fail "no git identity: your uncommitted edit is gone"
grep -q 'tell me who you are' "$TMP/err" && grep -q 'Nothing was changed' "$TMP/err" || fail "no git identity: git's reason not shown: $(cat "$TMP/err")"
grep -q 'same lines' "$TMP/err" && fail "no git identity: reported as a conflict"
git -C "$C" checkout -q -- settings.json
upd
[ "$rc" -eq 0 ] && [ -f "$C/mine.md" ] && [ -f "$C/up.md" ] || fail "no git identity, then with one: rc $rc: $(cat "$TMP/err")"
git -C "$C" reset -q --hard HEAD~1

# 6. an untracked file where the update adds one: nothing changes, the file stays
printf 'theirs\n' > "$U/new.md" && git -C "$U" add new.md && git -C "$U" commit -qm "upstream new.md"
printf 'mine\n' > "$C/new.md"
H=$(git -C "$C" rev-parse HEAD)
upd
[ "$rc" -eq 1 ] && head_is "$H" || fail "untracked collision: rc $rc"
[ "$(cat "$C/new.md")" = mine ] || fail "untracked collision: your file changed"
grep -q 'new.md' "$TMP/err" || fail "untracked collision: the file is not named: $(cat "$TMP/err")"
clean_state || fail "untracked collision: state left behind"
rm "$C/new.md"

# 6b. ignored files where the update adds files (cc-jig's .gitignore ignores every top-level file): git would
# overwrite them without asking; nothing changes, they are named
mkdir -p "$U/sub" "$U/pf" && printf 'theirs\n' > "$U/notes.md" && printf 'theirs\n' > "$U/sub/x.md" && printf 'theirs\n' > "$U/pf/y.md"
git -C "$U" add -A && git -C "$U" commit -qm "upstream notes sub pf"
printf 'notes.md\nsub/\npf\n' >> "$C/.git/info/exclude"
mkdir -p "$C/sub" && printf 'mine\n' > "$C/notes.md" && printf 'mine\n' > "$C/sub/x.md" && printf 'mine\n' > "$C/sub/keep.md" && printf 'mine\n' > "$C/pf"
H=$(git -C "$C" rev-parse HEAD)
upd
[ "$rc" -eq 1 ] && head_is "$H" || fail "ignored collision: rc $rc"
[ "$(cat "$C/notes.md" "$C/sub/x.md" "$C/sub/keep.md" "$C/pf")" = "$(printf 'mine\nmine\nmine\nmine')" ] || fail "ignored collision: your files changed"
for p in notes.md sub/x.md pf; do grep -qx "  $p" "$TMP/err" || fail "ignored collision: $p not named: $(cat "$TMP/err")"; done
grep -q 'keep.md' "$TMP/err" && fail "ignored collision: named a file the update does not add"
grep -q 'Nothing was changed' "$TMP/err" && clean_state || fail "ignored collision: state left behind"
rm -r "$C/notes.md" "$C/sub" "$C/pf"

# 6c. a marker left by an earlier update that stopped, a commit made since, then a conflict: HEAD goes back
# to that commit (not to the marker's), and the marker still points where the earlier update started
OLD=$(git -C "$C" rev-parse HEAD~1)
printf '%s\n%s\n' "$OLD" "$OLD" > "$C/.git/cc-jig-update"
printf 'later\n' > "$C/later.md" && git -C "$C" add later.md && git -C "$C" commit -qm "local later"
printf '# rules\nline one upstream2\n' > "$U/CLAUDE.md" && git -C "$U" commit -qam "upstream CLAUDE.md 2"
printf '# rules\nline one mine2\n' > "$C/CLAUDE.md"
H=$(git -C "$C" rev-parse HEAD)
upd
[ "$rc" -eq 1 ] && head_is "$H" || fail "stale marker: rc $rc, HEAD $(git -C "$C" rev-parse --short HEAD), want the later commit"
[ "$(cat "$C/CLAUDE.md")" = "$(printf '# rules\nline one mine2')" ] || fail "stale marker: your CLAUDE.md edit is gone"
[ "$(cat "$C/.git/cc-jig-update" 2>/dev/null)" = "$OLD" ] || fail "stale marker: the earlier starting point was lost"
[ -z "$(git -C "$C" stash list)" ] && [ ! -d "$C/.git/rebase-merge" ] && [ -z "$(git -C "$C" ls-files -u)" ] || fail "stale marker: state left behind"
git -C "$C" checkout -q -- CLAUDE.md && rm "$C/.git/cc-jig-update" && git -C "$C" reset -q --hard HEAD~1

# 6d. a signal after the rebase finished: the update stays, the marker stays, a rerun finishes from the start
H=$(git -C "$C" rev-parse HEAD)
set_json "$C/settings.json" '.mine5 = 1'
printf '#!/bin/sh\nkill -TERM "$(cat "%s")"\n' "$TMP/pid" > "$C/.git/hooks/post-rewrite"; chmod +x "$C/.git/hooks/post-rewrite"
(cd "$C" && "$BASH" -c 'echo $$ > "$1"; exec "$BASH" update.sh' _ "$TMP/pid" </dev/null >"$TMP/out" 2>"$TMP/err"); rc=$?
rm "$C/.git/hooks/post-rewrite"
[ "$rc" -eq 130 ] && grep -q 'Interrupted after the update was applied' "$TMP/err" || fail "signal after rebase: rc $rc: $(cat "$TMP/err")"
git -C "$C" merge-base --is-ancestor "$(git -C "$U" rev-parse HEAD)" HEAD || fail "signal after rebase: the update was undone"
[ "$(head -1 "$C/.git/cc-jig-update" 2>/dev/null)" = "$H" ] || fail "signal after rebase: the marker is not the starting point"
jq -e '.mine5 == 1' "$C/settings.json" >/dev/null || fail "signal after rebase: your uncommitted edit is gone"
upd
[ "$rc" -eq 0 ] && grep -q 'upstream CLAUDE.md 2' "$TMP/out" && clean_state || fail "signal after rebase, rerun: rc $rc: $(cat "$TMP/out" "$TMP/err")"
jq -e '.mine5 == 1' "$C/settings.json" >/dev/null || fail "signal after rebase, rerun: your uncommitted edit is gone"
git -C "$C" checkout -q -- settings.json

# 7. refusals: each leaves the clone as it was
H=$(git -C "$C" rev-parse HEAD)
git -C "$C" checkout -q --detach
upd
[ "$rc" -eq 1 ] && grep -q 'detached' "$TMP/err" || fail "detached HEAD: rc $rc: $(cat "$TMP/err")"
git -C "$C" checkout -q main
printf '{ broken' > "$C/settings.json"
upd
[ "$rc" -eq 1 ] && grep -q 'not valid JSON' "$TMP/err" && head_is "$H" || fail "invalid settings.json: rc $rc: $(cat "$TMP/err")"
git -C "$C" checkout -q -- settings.json
git -C "$C" remote set-url origin "$TMP/nowhere"
upd
[ "$rc" -eq 1 ] && grep -q 'Fetch failed' "$TMP/err" && head_is "$H" || fail "fetch failure: rc $rc: $(cat "$TMP/err")"
# a remote URL with a token in it: the token is never printed
git -C "$C" remote set-url origin "https://jo:SECRET123@127.0.0.1:1/cc-jig.git"
upd
[ "$rc" -eq 1 ] && grep -q 'Fetch failed' "$TMP/err" || fail "token URL: rc $rc: $(cat "$TMP/err")"
grep -q SECRET123 "$TMP/out" "$TMP/err" && fail "token URL: the token was printed"
git -C "$C" remote set-url origin "$U"
# a rebase someone else started
git -C "$C" rebase -q -x false HEAD~1 >/dev/null 2>&1
upd
[ "$rc" -eq 1 ] && grep -q 'A rebase is in progress' "$TMP/err" || fail "foreign rebase: rc $rc: $(cat "$TMP/err")"
# ... also with a marker an earlier update left: it names another starting commit, so the rebase is not undone
printf '%s\n%s\n' "$H" "$(git -C "$C" rev-parse "$H~1")" > "$C/.git/cc-jig-update"
upd
[ "$rc" -eq 1 ] && grep -q 'A rebase is in progress' "$TMP/err" && [ -d "$C/.git/rebase-merge" ] || fail "foreign rebase, leftover marker: rc $rc: $(cat "$TMP/out" "$TMP/err")"
# the same rebase left by an interrupted update: undone, then the update runs
printf '%s\n' "$H" > "$C/.git/cc-jig-update"
upd
[ "$rc" -eq 0 ] && grep -q 'interrupted' "$TMP/out" || fail "interrupted update: rc $rc: $(cat "$TMP/out" "$TMP/err")"
clean_state || fail "interrupted update: state left behind"

# 8. the new release needs a newer Claude Code: nothing changes
sed 's/^MIN_CLAUDE=.*/MIN_CLAUDE=99.0.0/' "$R/install.sh" > "$U/install.sh" && git -C "$U" commit -qam "needs 99"
H=$(git -C "$C" rev-parse HEAD)
upd
[ "$rc" -eq 1 ] && head_is "$H" && grep -q 'needs Claude Code 99.0.0' "$TMP/err" || fail "version gate: rc $rc: $(cat "$TMP/err")"
cp "$R/install.sh" "$U/install.sh" && git -C "$U" commit -qam "back to the real minimum"

# 9. the update changes update.sh: the new version finishes it
awk '{print} /^after\(\) \{/{print "  echo NEW-PHASE-TWO"}' "$R/update.sh" > "$U/update.sh" && git -C "$U" commit -qam "new update.sh"
upd
[ "$rc" -eq 0 ] && grep -q NEW-PHASE-TWO "$TMP/out" || fail "self-update: the new update.sh did not finish: rc $rc: $(cat "$TMP/out" "$TMP/err")"
cp "$R/update.sh" "$U/update.sh" && git -C "$U" commit -qam "update.sh back"
upd

# 10. install-skills with no terminal installs nothing unless asked
out=$(SKILLS_DIR="$TMP/skills" "$BASH" "$R/scripts/install-skills.sh" --dry-run </dev/null 2>&1)
printf '%s' "$out" | grep -q 'would run' && fail "install-skills non-tty: would install skills nobody picked"

# 11. recorded bootstrap answers (local/choices) are replayed over what upstream ships, uncommitted
mkdir -p "$C/local" && printf 'MODS=ready\nSTYLE_CHECKS=drop\nSKIP=none\nEDITOR_CMD=none\n' > "$C/local/choices"
set_json "$U/settings.json" '.enabledPlugins = {"proof@local-mods": true, "ready@local-mods": true} | .attribution = {commit: ""}'
git -C "$U" commit -qam "upstream enables mods, hides attribution"
H=$(git -C "$U" rev-parse HEAD)
upd
[ "$rc" -eq 0 ] || fail "replay: want exit 0, got $rc: $(cat "$TMP/err")"
jq -e '.enabledPlugins["proof@local-mods"] == false and .enabledPlugins["ready@local-mods"] == true' "$C/settings.json" >/dev/null || fail "replay: upstream's mod default won over the recorded answer"
jq -e 'has("attribution") | not' "$C/settings.json" >/dev/null || fail "replay: style checks dropped, yet attribution is still set"
# the clone's only commit of its own is still "local b" from case 1
[ "$(git -C "$C" rev-list --count "$H..HEAD")" = 1 ] && ! git -C "$C" diff --quiet HEAD -- settings.json || fail "replay: the choices were committed"
# a non-tty bootstrap with no flags keeps the recorded answers too
(cd "$C" && "$BASH" bootstrap.sh --choices-only </dev/null >/dev/null 2>&1)
grep -qx 'MODS=ready' "$C/local/choices" || fail "replay: a non-tty run overwrote the recorded mods"
# a flag changes one answer and keeps the rest
(cd "$C" && "$BASH" bootstrap.sh --choices-only --mods all </dev/null >/dev/null 2>&1)
grep -qx 'MODS=all' "$C/local/choices" && grep -qx 'STYLE_CHECKS=drop' "$C/local/choices" || fail "replay: --mods did not change only the mods answer"
jq -e '.enabledPlugins["proof@local-mods"] == true' "$C/settings.json" >/dev/null || fail "replay: --mods all did not enable proof"
# the next update merges those uncommitted choices with upstream's change
set_json "$U/settings.json" '.e = 5' && git -C "$U" commit -qam "upstream e"
upd
[ "$rc" -eq 0 ] && jq -e '.e == 5 and .enabledPlugins["proof@local-mods"] == true and (has("attribution") | not)' "$C/settings.json" >/dev/null ||
  fail "replay then update: rc $rc: $(tr -d '\n ' < "$C/settings.json")"

# 12. a fork: update.sh pulls from upstream and says how to publish the rebased commits
F="$TMP/fork"; git clone -q --bare "$U" "$F"
git -C "$C" remote rename origin upstream && git -C "$C" remote add origin "$F" && git -C "$C" fetch -q origin
printf 'fork\n' > "$C/fork.md" && git -C "$C" add fork.md && git -C "$C" commit -qm "fork file" && git -C "$C" push -q origin main
set_json "$U/settings.json" '.f = 6' && git -C "$U" commit -qam "upstream f"
upd
[ "$rc" -eq 0 ] && jq -e '.f == 6' "$C/settings.json" >/dev/null && [ -f "$C/fork.md" ] || fail "fork: rc $rc: $(cat "$TMP/err")"
grep -q 'push --force-with-lease origin main' "$TMP/out" || fail "fork: no hint about the rebased commits"

# 13. Windows checkout with core.autocrlf=true: settings.json still merges
W="$TMP/crlf"; git -c core.autocrlf=true clone -q "$U" "$W" && git -C "$W" config core.autocrlf true
jq '.g = 7' "$W/settings.json" > "$TMP/j" && mv "$TMP/j" "$W/settings.json"
set_json "$U/settings.json" '.h = 8' && git -C "$U" commit -qam "upstream h"
(cd "$W" && "$BASH" update.sh </dev/null >"$TMP/out" 2>"$TMP/err"); rc=$?
[ "$rc" -eq 0 ] && jq -e '.g == 7 and .h == 8' "$W/settings.json" >/dev/null || fail "autocrlf: rc $rc: $(cat "$TMP/err")"

rm -rf "$TMP"
[ "$FAIL" -eq 0 ] && echo "update: all cases pass"
exit "$FAIL"
