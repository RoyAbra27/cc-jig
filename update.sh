#!/usr/bin/env bash
# Update this config from its public repo: bash ~/.claude/update.sh
# Your work stays: your commits are rebased onto upstream/main (origin/main when there is no upstream
# remote), uncommitted edits are carried over, and settings.json is merged key by key by the
# cc-jig-settings merge driver (scripts/settings-merge.js: where both sides changed a value, yours stays).
# Anything that still conflicts stops the update and leaves everything as it was, and so does a file the
# update would add where you have an untracked or git-ignored one. Interrupted after the rebase, the next
# run finishes the rest (the marker .git/cc-jig-update holds where the update started).
# Then the new version's `update.sh --after <old commit>` finishes: your recorded choices (local/choices),
# bootstrap.sh when it changed, plugins (installed and updated), third-party skills, the hook tests and
# a summary of what changed.
# UPDATE_SKIP_INSTALL=1 stops after the choices (hooks/update.test.sh).
# Everything runs inside main, read before it runs: the rebase rewrites this file.

die() { printf '%s\n' "$@" >&2; exit 1; }
in_progress() { [ -d "$GITDIR/rebase-merge" ] || [ -d "$GITDIR/rebase-apply" ]; }

setup() {
  GITDIR=$(git rev-parse --absolute-git-dir 2>/dev/null) || die "$PWD is not a git clone of cc-jig."
  git remote get-url upstream >/dev/null 2>&1 && REMOTE=upstream || REMOTE=origin
  MARK="$GITDIR/cc-jig-update"
}

# restore: undo a failed rebase so the branch, commits and uncommitted edits are as before; prints why
restore() {
  local files
  files=$(git diff --name-only --diff-filter=U | sed 's/^/  /')
  if in_progress && [ -n "$files" ]; then
    # a commit of yours conflicts; abort brings back your branch and re-applies the autostash
    git rebase --abort >/dev/null 2>&1
    echo "Your commits change the same lines as the update in:"; echo "$files"
    echo "To resolve by hand: git -C \"$PWD\" rebase $REMOTE/main, fix the files, git add them, git rebase --continue."
  elif in_progress; then
    # replaying a commit of yours failed without a conflict (no git name and email, commit signing, a hook)
    git rebase --abort >/dev/null 2>&1
    grep -vE '^(Created|Applied) autostash' "$GITDIR/cc-jig-update.out" | tr '\r' '\n' | grep -v '^Rebasing' | sed 's/^/  /'
    echo "git could not replay your commits onto the update (reason above); fix that and rerun."
  elif [ -n "$files" ]; then
    # the rebase finished but your uncommitted edits conflict; they are in the autostash on top of git stash
    if [ "$(git stash list | wc -l)" -gt "$STASHES" ] && [ "$(git log -g -1 --format=%gs refs/stash)" = autostash ]; then
      git reset -q --hard "$START" && { git stash pop -q --index 2>/dev/null || git stash pop -q; }
    else
      echo "Could not find the autostash; your edits are in git stash list. Run: git -C \"$PWD\" reset --hard $START && git stash pop"
    fi
    echo "Your uncommitted edits change the same lines as the update in:"; echo "$files"
    echo "To take the update and keep a copy of yours: for each file, cp FILE FILE.mine && git checkout -- FILE; then rerun."
    echo "Personal rules belong in personal.md, which updates never touch."
  else
    grep -vE '^(Created|Applied) autostash' "$GITDIR/cc-jig-update.out" | sed 's/^/  /'
    echo "If files are named above, move them out of the way and rerun."
  fi
  [ "$(git rev-parse HEAD)" = "$START" ] && echo "Nothing was changed." || echo "warning: HEAD is $(git rev-parse --short HEAD), was $START." >&2
  if in_progress; then echo "git rebase --abort failed; rerun bash update.sh to undo the update."
  # an earlier update that stopped before finishing: the next run still reports (and reruns bootstrap.sh) from there
  elif [ "$BEFORE" != "$START" ]; then printf '%s\n' "$BEFORE" > "$MARK"
  else rm -f "$MARK"; fi
}

# ours_in_progress: the rebase in progress is the one an update started (the marker's last line is its starting commit)
ours_in_progress() {
  local o
  o=$(cat "$GITDIR/rebase-merge/orig-head" "$GITDIR/rebase-apply/orig-head" 2>/dev/null | head -1)
  [ -f "$MARK" ] && [ -n "$o" ] && [ "$(tail -n 1 "$MARK")" = "$o" ]
}

interrupted() {
  if in_progress || [ -n "$(git ls-files -u)" ]; then
    printf '\nInterrupted: putting everything back.\n' >&2
    restore >&2
  else
    # the rebase had finished: the marker makes the rerun finish from the same starting point
    printf '\nInterrupted after the update was applied; rerun bash update.sh to finish it.\n' >&2
  fi
  exit 130
}

# added_collisions: paths the update starts tracking where you have a file git does not track; git would refuse
# an untracked one and silently overwrite an ignored one (.gitignore ignores every top-level file)
added_collisions() {
  local p x rest
  git diff -z --name-only --diff-filter=A HEAD "$REMOTE/main" | while IFS= read -r -d '' p; do
    x="" rest="$p"
    while :; do
      x="${x:+$x/}${rest%%/*}"
      if [ "$x" = "$p" ]; then { [ -e "$p" ] || [ -L "$p" ]; } && printf '  %s\n' "$p"; break; fi
      rest="${rest#*/}"
      if { [ -L "$x" ] || { [ -e "$x" ] && [ ! -d "$x" ]; }; } && ! git cat-file -e "HEAD:$x" 2>/dev/null; then printf '  %s\n' "$x"; break; fi
    done
  done | LC_ALL=C sort -u
}

update() {
  local c rc
  setup
  for c in git jq node; do command -v "$c" >/dev/null || die "$c is not on PATH; run bash \"$PWD/bootstrap.sh\" first."; done
  # first: a rebase in progress also detaches HEAD
  if in_progress; then
    ours_in_progress || die "A rebase is in progress. Finish it (git rebase --continue) or cancel it (git rebase --abort), then rerun."
    echo "== an earlier update was interrupted: undoing it"
    git rebase --abort || die "git rebase --abort failed; run it yourself, then rerun."
  fi
  git symbolic-ref -q HEAD >/dev/null || die "HEAD is detached; check out your branch first: git -C \"$PWD\" checkout main"
  for c in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
    [ ! -f "$GITDIR/$c" ] || die "A git merge, cherry-pick or revert is in progress ($c). Finish or abort it, then rerun."
  done
  [ -z "$(git ls-files -u)" ] || die "These files have unresolved conflicts; resolve them (or git checkout -- <file>) and rerun:" "$(git diff --name-only --diff-filter=U)"
  [ ! -e settings.json ] || jq empty settings.json 2>/dev/null || die "settings.json is not valid JSON, so Claude Code ignores it. Fix it and rerun:" "$(jq empty settings.json 2>&1)"
  git config merge.cc-jig-settings.driver 'node scripts/settings-merge.js %O %B %A %A'
  git config merge.cc-jig-settings.name 'cc-jig settings.json, key by key'

  echo "== fetch $REMOTE"
  # no terminal (an agent, CI): fail instead of waiting for a password nobody can type
  [ -t 0 ] || export GIT_TERMINAL_PROMPT=0
  # the URL can hold a token: print it without the user:password@ part
  git fetch -q "$REMOTE" || die "Fetch failed; check your network and the $REMOTE remote ($(git remote get-url "$REMOTE" | sed -E 's#://[^/@]*@#://#')). Nothing was changed."
  git rev-parse -q --verify "$REMOTE/main" >/dev/null || die "$REMOTE has no main branch. Nothing was changed."
  # the new release may need a newer Claude Code; its install.sh says which
  if git cat-file -e "$REMOTE/main:install.sh" 2>/dev/null; then
    git show "$REMOTE/main:install.sh" | bash -s -- --check-claude >&2 || die "Nothing was changed."
  fi

  c=$(added_collisions)
  [ -z "$c" ] || die "The update adds files where you have your own; move these out of $PWD and rerun:" "$c" "Nothing was changed."

  # START is where a failed rebase goes back to; BEFORE, where the summary and the bootstrap.sh check count from
  START=$(git rev-parse HEAD) BEFORE=$(git rev-parse HEAD)
  # an update stopped after its rebase: report from where it started
  [ -f "$MARK" ] && git cat-file -e "$(head -1 "$MARK")^{commit}" 2>/dev/null && BEFORE=$(head -1 "$MARK")
  printf '%s\n%s\n' "$BEFORE" "$START" > "$MARK"
  export CC_JIG_MERGE_LOG="$GITDIR/cc-jig-merge.log"
  : > "$CC_JIG_MERGE_LOG"
  STASHES=$(git stash list | wc -l)
  echo "== rebase onto $REMOTE/main"
  trap interrupted INT TERM HUP
  git rebase --autostash "$REMOTE/main" >"$GITDIR/cc-jig-update.out" 2>&1; rc=$?
  trap - INT TERM HUP
  if [ "$rc" -ne 0 ] || [ -n "$(git ls-files -u)" ]; then
    restore >&2
    exit 1
  fi
  # the rebase may have replaced this file: the new version does the rest
  exec "$BASH" update.sh --after "$BEFORE"
}

after() {
  local BEFORE="$1" WARN=0 n
  setup
  if [ -s "$GITDIR/cc-jig-merge.log" ]; then
    echo "== settings.json: both you and cc-jig changed these; yours were kept (cc-jig's: git -C \"$PWD\" show $REMOTE/main:settings.json)"
    sed 's/^/  /' "$GITDIR/cc-jig-merge.log"
  fi
  bash bootstrap.sh --choices-only </dev/null || { echo "warning: could not re-apply local/choices; rerun bash bootstrap.sh" >&2; WARN=1; }
  if [ "${UPDATE_SKIP_INSTALL:-}" != 1 ]; then
    if ! git diff --quiet "$BEFORE" HEAD -- bootstrap.sh; then
      echo "== bootstrap.sh changed: running it"
      # --skills none: new third-party skills only when asked for (bash scripts/install-skills.sh)
      bash bootstrap.sh --skills none </dev/null || { echo "warning: bootstrap.sh reported problems (above)" >&2; WARN=1; }
    else
      echo "== plugins"
      bash scripts/sync-plugins.sh --update || WARN=1
    fi
    echo "== third-party skills"
    bash scripts/install-skills.sh --update </dev/null || { echo "warning: skills update failed" >&2; WARN=1; }
    echo "== tests"
    # their stderr is git's line-ending notices from the test repos; shown only when a test fails. No terminal
    # input: a test that asks (rm on read-only git objects does) must not wait for an answer
    for n in smoke guard; do
      bash "hooks/$n.test.sh" 2>"$GITDIR/cc-jig-tests.err" </dev/null || { cat "$GITDIR/cc-jig-tests.err" >&2; WARN=1; }
    done
  fi
  rm -f "$MARK"
  n=$(git rev-list --count "$BEFORE..$REMOTE/main")
  if [ "$n" -eq 0 ]; then echo "" "cc-jig was already up to date ($(git rev-parse --short HEAD))."
  else
    echo "" "== what changed: $n new commit(s) from $REMOTE"
    git log --no-decorate --format='  %h %s' -n 20 "$BEFORE..$REMOTE/main"
    [ "$n" -le 20 ] || echo "  ... and $((n - 20)) more: git -C \"$PWD\" log $BEFORE..$REMOTE/main"
  fi
  # a fork's commits were rebased, so a plain push to it is refused
  if [ "$REMOTE" = upstream ] && git rev-parse -q --verify origin/main >/dev/null && ! git merge-base --is-ancestor origin/main HEAD; then
    echo "Your fork's main has the old commits; to publish the rebased ones: git -C \"$PWD\" push --force-with-lease origin main"
  fi
  echo "Restart Claude Code (quit open sessions, start claude again) to load what changed."
  [ "$WARN" = 0 ] || echo "Finished with warnings (above)." >&2
  return "$WARN"
}

main() {
  set -uo pipefail
  cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
  if [ "${1:-}" = --after ]; then after "${2:?--after needs the commit before the update}"; else update; fi
}

main "$@"; exit $?
