#!/usr/bin/env bash
# Run: bash ~/.claude/hooks/install.test.sh (CI also runs it under macOS /bin/bash 3.2: every script runs in $BASH)
# install.sh against a small stand-in repo: fresh and existing folders, refusals that change nothing,
# rerun, dry run, failure rollback, flags reaching bootstrap.sh, uninstall, and the README version.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
R="$DIR/.."
TMP=$(mktemp -d)
FAIL=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset CLAUDE_CONFIG_DIR INSTALL_SKIP_BOOTSTRAP
fail() { echo "FAIL: $1"; FAIL=1; }
mkdir -p "$TMP/bin" && printf '#!/bin/sh\necho "2.1.346 (Claude Code)"\n' > "$TMP/bin/claude" && chmod +x "$TMP/bin/claude"
PATH="$TMP/bin:$PATH"
# snap <dir>: every path and file checksum, to prove a run changed nothing
snap() { (cd "$1" 2>/dev/null && find . -print | LC_ALL=C sort && find . -type f -exec cksum {} + | LC_ALL=C sort); }
# inst <home> [args]: run install.sh as `curl | bash -s -- args` does; output in $TMP/out, exit code in $rc
inst() { local h="$1"; shift; HOME="$h" "$BASH" -s -- "$@" < "$R/install.sh" >"$TMP/out" 2>&1; rc=$?; }

# the stand-in cc-jig: its bootstrap.sh reports its arguments and whether it can ask
U="$TMP/up"
mkdir -p "$U/hooks" "$U/scripts" "$U/agents" "$U/skills/x"
cp "$R/install.sh" "$R/.gitignore" "$R/.gitattributes" "$U/"
printf '#!/usr/bin/env bash\necho "BOOTSTRAP args=[$*] tty=$([ -t 0 ] && echo y || echo n)"\n' > "$U/bootstrap.sh"
echo true > "$U/update.sh"; echo true > "$U/hooks/guard.sh"
printf 'SKILLS=(\n  "archify|diagrams|x"\n)\n' > "$U/scripts/install-skills.sh"
printf '{\n  "model": "cc",\n  "permissions": {\n    "allow": ["B"]\n  }\n}\n' > "$U/settings.json"
echo "cc rules" > "$U/CLAUDE.md"; echo "builder" > "$U/agents/builder.md"; echo "x" > "$U/skills/x/SKILL.md"
git -c init.defaultBranch=main init -q "$U" && git -C "$U" add -A && git -C "$U" commit -qm "cc-jig"
export CC_JIG_REPO="$U"
cc_jig_ok() { [ "$(git -C "$1" rev-parse HEAD 2>/dev/null)" = "$(git -C "$U" rev-parse HEAD)" ] && [ "$(git -C "$1" rev-parse --abbrev-ref main@{u} 2>/dev/null)" = origin/main ] && [ -z "$(git -C "$1" status --porcelain -uno)" ]; }

# 1. fresh install, HOME with a space, no terminal: flags reach bootstrap.sh, which cannot ask
H1="$TMP/Jo Smith"; mkdir -p "$H1"
inst "$H1" --skills none --mods proof,ready
[ "$rc" -eq 0 ] && cc_jig_ok "$H1/.claude" || fail "fresh: rc $rc: $(cat "$TMP/out")"
grep -q 'BOOTSTRAP args=\[--skills none --mods proof,ready\] tty=n' "$TMP/out" || fail "fresh: flags or stdin wrong: $(cat "$TMP/out")"
grep -q 'No terminal to ask on' "$TMP/out" || fail "fresh: no note that nothing could be asked"
ls -d "$H1"/.claude.bak-* >/dev/null 2>&1 && fail "fresh: made a backup of nothing"

# 2. rerun: says so, reruns bootstrap.sh, changes nothing in git
before=$(snap "$H1/.claude")
inst "$H1"
[ "$rc" -eq 0 ] && grep -q 'already installed' "$TMP/out" && grep -q BOOTSTRAP "$TMP/out" || fail "rerun: rc $rc: $(cat "$TMP/out")"
[ "$before" = "$(snap "$H1/.claude")" ] || fail "rerun: the folder changed"

# 3. an existing Claude Code folder: only what cc-jig ships moves aside; login, history, plugins stay
H3="$TMP/h3"; T="$H3/.claude"
mkdir -p "$T/projects/p" "$T/plugins" "$T/hooks" "$T/skills"
echo '{"token":"x"}' > "$T/.credentials.json"; echo "h" > "$T/history.jsonl"; echo "s" > "$T/projects/p/s.jsonl"
echo "{}" > "$T/plugins/installed_plugins.json"; echo "mine" > "$T/hooks/mine.sh"
echo "my rules" > "$T/CLAUDE.md"
printf '{"model": "mine", "permissions": {"allow": ["A"]}}' > "$T/settings.json"
echo "a file where cc-jig has a folder" > "$T/agents"
echo "my guard" > "$T/hooks/guard.sh"
ln -s "$TMP" "$T/skills/x" 2>/dev/null; [ -L "$T/skills/x" ] && LINK=1 || { rm -rf "$T/skills/x"; LINK=0; }
keep=$(cd "$T" && cksum .credentials.json history.jsonl projects/p/s.jsonl plugins/installed_plugins.json hooks/mine.sh)
inst "$H3"
[ "$rc" -eq 0 ] && cc_jig_ok "$T" || fail "existing: rc $rc: $(cat "$TMP/out")"
B=$(ls -d "$H3"/.claude.bak-* 2>/dev/null)
[ -n "$B" ] && [ "$(cat "$T/local/install-backup")" = "$B" ] || fail "existing: no backup recorded"
[ "$(cat "$B/CLAUDE.md")" = "my rules" ] && [ "$(cat "$B/hooks/guard.sh")" = "my guard" ] && [ -f "$B/agents" ] || fail "existing: backup is incomplete: $(cd "$B" && find . | tr '\n' ' ')"
[ "$LINK" = 0 ] || [ -L "$B/skills/x" ] || fail "existing: the symlink where cc-jig has a folder was not moved"
[ "$keep" = "$(cd "$T" && cksum .credentials.json history.jsonl projects/p/s.jsonl plugins/installed_plugins.json hooks/mine.sh)" ] || fail "existing: a file cc-jig does not ship changed"
[ ! -e "$B/.credentials.json" ] && [ ! -e "$B/history.jsonl" ] || fail "existing: moved files cc-jig does not ship"
[ "$(cat "$T/personal.md")" = "my rules" ] || fail "existing: old CLAUDE.md is not personal.md"
cmp -s "$B/settings.json" "$T/local/previous-settings.json" || fail "existing: old settings.json not kept for bootstrap.sh"
[ "$(cat "$T/CLAUDE.md")" = "cc rules" ] || fail "existing: CLAUDE.md is not cc-jig's"

# 4. uninstall: cc-jig and your edits move out, what install moved aside comes back
echo "rule" >> "$T/personal.md"; mkdir -p "$T/skills/archify" && echo a > "$T/skills/archify/SKILL.md"
echo "mine" > "$T/my-commit.md" && git -C "$T" add -f my-commit.md && git -C "$T" commit -qm mine
# Claude Code's own npm install lives in local/ on some machines; the ccline program (ccline.exe on Windows)
mkdir -p "$T/local/node_modules/cc" "$T/ccline" && echo cc > "$T/local/claude" && echo cc > "$T/local/node_modules/cc/cli.js"
echo bin > "$T/ccline/ccline.exe" && echo bin > "$T/ccline/ccline" && echo "MODS=all" > "$T/local/choices"
# refusals first: --uninstall with any other argument changes nothing
before=$(snap "$H3")
for a in "--dry-run --uninstall" "--uninstall --dry-run" "--uninstall --skills none"; do
  HOME="$H3" "$BASH" "$T/install.sh" $a >"$TMP/out" 2>&1; rc=$?
  [ "$rc" -eq 1 ] && grep -q 'takes no other arguments' "$TMP/out" || fail "uninstall $a: rc $rc: $(cat "$TMP/out")"
done
[ "$before" = "$(snap "$H3")" ] || fail "uninstall with other arguments: changed the folder"
HOME="$H3" "$BASH" "$T/install.sh" --uninstall >"$TMP/out" 2>&1; rc=$?
Un=$(ls -d "$H3"/.claude.uninstalled-* 2>/dev/null)
[ "$rc" -eq 0 ] && [ -n "$Un" ] || fail "uninstall: rc $rc: $(cat "$TMP/out")"
[ ! -e "$T/.git" ] && [ ! -e "$T/local/choices" ] && [ ! -e "$T/local/install-backup" ] && [ ! -e "$T/personal.md" ] && [ ! -e "$T/skills/archify" ] && [ ! -e "$T/my-commit.md" ] || fail "uninstall: cc-jig left in $T: $(cd "$T" && find . | tr '\n' ' ')"
[ -f "$T/local/claude" ] && [ -f "$T/local/node_modules/cc/cli.js" ] && [ -f "$T/ccline/ccline.exe" ] && [ -f "$T/ccline/ccline" ] || fail "uninstall: moved Claude Code's own install or the ccline program: $(cd "$T" && find . | tr '\n' ' ')"
[ -f "$Un/local/choices" ] && [ -f "$Un/local/install-backup" ] || fail "uninstall: cc-jig's records are not in $Un"
grep -q "The settings.json you used with cc-jig .* is $Un/settings.json" "$TMP/out" || fail "uninstall: does not say where your cc-jig settings.json went"
[ "$(cat "$T/CLAUDE.md")" = "my rules" ] && [ "$(cat "$T/hooks/guard.sh")" = "my guard" ] && [ -f "$T/agents" ] || fail "uninstall: backup not restored: $(cd "$T" && find . | tr '\n' ' ')"
[ "$(tr -d ' \n' < "$T/settings.json")" = '{"model":"mine","permissions":{"allow":["A"]}}' ] || fail "uninstall: old settings.json not restored"
[ "$keep" = "$(cd "$T" && cksum .credentials.json history.jsonl projects/p/s.jsonl plugins/installed_plugins.json hooks/mine.sh)" ] || fail "uninstall: a file cc-jig does not ship changed"
[ -f "$Un/my-commit.md" ] && grep -q rule "$Un/personal.md" && [ -d "$Un/.git" ] && [ -f "$Un/skills/archify/SKILL.md" ] || fail "uninstall: your cc-jig edits are not in $Un"
[ ! -e "$B" ] || fail "uninstall: the emptied backup folder is still there"
grep -q 'claude mcp remove' "$TMP/out" || fail "uninstall: does not list what lives outside the folder"
grep -q "Your personal rules are in $Un/personal.md" "$TMP/out" || fail "uninstall: does not say where personal.md went"
# and install again on top of the restored folder
inst "$H3"
[ "$rc" -eq 0 ] && cc_jig_ok "$T" || fail "reinstall after uninstall: rc $rc: $(cat "$TMP/out")"

# 4b. uninstall a clone made before install.sh existed (no install-backup): memories stay, the rest is pointed at
H4="$TMP/h4"; T4="$H4/.claude"
git clone -q "$U" "$T4" && mkdir -p "$T4/projects/p/memory" && echo "a memory" > "$T4/projects/p/memory/MEMORY.md"
echo "my rule" > "$T4/personal.md"; echo '{"model": "mine"}' > "$T4/settings.json"
HOME="$H4" "$BASH" "$T4/install.sh" --uninstall >"$TMP/out" 2>&1; rc=$?
Un=$(ls -d "$H4"/.claude.uninstalled-* 2>/dev/null)
[ "$rc" -eq 0 ] && [ -n "$Un" ] && [ "$(cat "$T4/projects/p/memory/MEMORY.md")" = "a memory" ] || fail "uninstall, old clone: rc $rc: $(cat "$TMP/out")"
[ "$(cat "$Un/personal.md")" = "my rule" ] && [ "$(cat "$Un/settings.json")" = '{"model": "mine"}' ] && [ ! -e "$T4/settings.json" ] || fail "uninstall, old clone: personal.md or settings.json not moved"
grep -q "is $Un/settings.json" "$TMP/out" && grep -q "Your personal rules are in $Un/personal.md" "$TMP/out" || fail "uninstall, old clone: does not say where settings.json and personal.md went: $(cat "$TMP/out")"

# 5. personal.md already there: kept, and the old CLAUDE.md is pointed at
H5="$TMP/h5"; mkdir -p "$H5/.claude"; echo old > "$H5/.claude/CLAUDE.md"; echo kept > "$H5/.claude/personal.md"
inst "$H5"
[ "$rc" -eq 0 ] && [ "$(cat "$H5/.claude/personal.md")" = kept ] && grep -q 'personal.md already exists' "$TMP/out" || fail "personal.md exists: rc $rc: $(cat "$TMP/out")"

# 6. dry run: lists what would move, changes nothing
H6="$TMP/h6"; mkdir -p "$H6/.claude"; echo mine > "$H6/.claude/CLAUDE.md"; echo h > "$H6/.claude/history.jsonl"
before=$(snap "$H6")
inst "$H6" --dry-run
[ "$rc" -eq 0 ] && grep -q '^  CLAUDE.md$' "$TMP/out" && ! grep -q history "$TMP/out" || fail "dry run: rc $rc: $(cat "$TMP/out")"
[ "$before" = "$(snap "$H6")" ] || fail "dry run: changed the folder"

# 7. refusals change nothing
H7="$TMP/h7"; mkdir -p "$H7/.claude"; echo mine > "$H7/.claude/CLAUDE.md"
git -C "$H7/.claude" init -q && git -C "$H7/.claude" add -A 2>/dev/null && git -C "$H7/.claude" commit -qm mine
before=$(snap "$H7")
inst "$H7"
[ "$rc" -eq 1 ] && grep -q 'not cc-jig' "$TMP/out" && [ "$before" = "$(snap "$H7")" ] || fail "foreign repo: rc $rc: $(cat "$TMP/out")"
H8="$TMP/h8"; mkdir -p "$H8/.claude"; echo mine > "$H8/.claude/CLAUDE.md"
git -C "$H8" init -q && git -C "$H8" add -A 2>/dev/null && git -C "$H8" commit -qm dotfiles
before=$(snap "$H8")
inst "$H8"
[ "$rc" -eq 1 ] && grep -q 'tracked by the git repository' "$TMP/out" && [ "$before" = "$(snap "$H8")" ] || fail "parent repo: rc $rc: $(cat "$TMP/out")"
H9="$TMP/h9"; mkdir -p "$H9"; echo file > "$H9/.claude"
inst "$H9"
[ "$rc" -eq 1 ] && grep -q 'is not a folder' "$TMP/out" || fail "a file at ~/.claude: rc $rc"
inst "$H1" --bogus
[ "$rc" -eq 1 ] && grep -q 'unknown argument' "$TMP/out" || fail "unknown argument: rc $rc"
inst "$H1" --skills
[ "$rc" -eq 1 ] && grep -q 'needs a value' "$TMP/out" || fail "flag without a value: rc $rc"

# 8. Claude Code missing or too old: stops before touching anything
H10="$TMP/h10"; mkdir -p "$H10/.claude"; echo mine > "$H10/.claude/CLAUDE.md"
before=$(snap "$H10")
# PATH without any folder that has a claude in it
nocl=$(printf '%s\n' "$PATH" | tr ':' '\n' | while IFS= read -r d; do
  [ -e "$d/claude" ] || [ -e "$d/claude.exe" ] || [ -e "$d/claude.cmd" ] || printf '%s:' "$d"; done)
HOME="$H10" PATH="${nocl%:}" "$BASH" "$R/install.sh" >"$TMP/out" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -q 'Claude Code is not installed' "$TMP/out" && grep -q 'claude.ai/install' "$TMP/out" || fail "no claude: rc $rc: $(cat "$TMP/out")"
mkdir -p "$TMP/old" && printf '#!/bin/sh\necho "2.1.0 (Claude Code)"\n' > "$TMP/old/claude" && chmod +x "$TMP/old/claude"
HOME="$H10" PATH="$TMP/old:$PATH" "$BASH" "$R/install.sh" >"$TMP/out" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -q 'needs Claude Code .* this is 2.1.0' "$TMP/out" || fail "old claude: rc $rc: $(cat "$TMP/out")"
[ "$before" = "$(snap "$H10")" ] || fail "claude check: changed the folder"

# 9. download fails: nothing changed, nothing left behind
H11="$TMP/h11"; mkdir -p "$H11/.claude"; echo mine > "$H11/.claude/CLAUDE.md"
before=$(snap "$H11")
CC_JIG_REPO="$TMP/nowhere" inst "$H11"
[ "$rc" -eq 1 ] && grep -q 'Nothing was changed' "$TMP/out" && [ "$before" = "$(snap "$H11")" ] || fail "download fails: rc $rc: $(cat "$TMP/out"; snap "$H11")"
H12="$TMP/h12"; mkdir -p "$H12"
CC_JIG_REPO="$TMP/nowhere" inst "$H12"
[ "$rc" -eq 1 ] && [ ! -e "$H12/.claude" ] || fail "download fails, no folder before: a folder was left"
# a token in the repository URL is never printed
CC_JIG_REPO="https://jo:SECRET123@127.0.0.1:1/cc-jig.git" GIT_TERMINAL_PROMPT=0 inst "$H11"
[ "$rc" -eq 1 ] && ! grep -q SECRET123 "$TMP/out" && [ "$before" = "$(snap "$H11")" ] || fail "token URL: rc $rc: $(cat "$TMP/out")"
# the records cannot be written (here: a file named local): the checkout and the moves are undone
H15="$TMP/h15"; mkdir -p "$H15/.claude"; echo mine > "$H15/.claude/CLAUDE.md"; echo f > "$H15/.claude/local"
before=$(snap "$H15")
inst "$H15"
[ "$rc" -eq 1 ] && grep -q 'Could not write' "$TMP/out" && grep -q 'Nothing was changed' "$TMP/out" || fail "records fail: rc $rc: $(cat "$TMP/out")"
[ "$before" = "$(snap "$H15")" ] && [ -z "$(ls -d "$H15"/.claude.bak-* 2>/dev/null)" ] || fail "records fail: not rolled back: $(cd "$H15" && find . | tr '\n' ' ')"

# 10. an install that stopped early (a repository with no commit) is picked up again
H13="$TMP/h13"; mkdir -p "$H13/.claude"; git -C "$H13/.claude" init -q; echo mine > "$H13/.claude/CLAUDE.md"
git -C "$H13/.claude" fetch -q "$U" "+refs/heads/main:refs/remotes/origin/main"
inst "$H13"
[ "$rc" -eq 0 ] && cc_jig_ok "$H13/.claude" && [ "$(cat "$H13/.claude/personal.md")" = mine ] || fail "half-done install: rc $rc: $(cat "$TMP/out")"

# 11. CLAUDE_CONFIG_DIR picks the folder
H14="$TMP/h14"; mkdir -p "$H14"
CLAUDE_CONFIG_DIR="$TMP/custom dir/" inst "$H14"
[ "$rc" -eq 0 ] && cc_jig_ok "$TMP/custom dir" && [ ! -e "$H14/.claude" ] || fail "CLAUDE_CONFIG_DIR: rc $rc: $(cat "$TMP/out")"

# 12. README states the same minimum Claude Code version as install.sh
min=$(sed -n 's/^MIN_CLAUDE=//p' "$R/install.sh")
grep -q "Claude Code $min+" "$R/README.md" || fail "README does not say Claude Code $min+"

rm -rf "$TMP"
[ "$FAIL" -eq 0 ] && echo "install: all cases pass"
exit "$FAIL"
