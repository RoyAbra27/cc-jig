#!/usr/bin/env bash
# Run: bash ~/.claude/hooks/guard.test.sh
GUARD="${GUARD:-$(dirname "${BASH_SOURCE[0]}")/guard.sh}"
FAIL=0
# Run from inside Orca, its variables would change a message; the case that needs one sets it itself
for v in $(compgen -e | grep '^ORCA_'); do unset "$v"; done

check() { # want cmd [tool, default Bash]
  local want="$1" cmd="$2" tool="${3:-Bash}" got
  jq -n --arg c "$cmd" --arg t "$tool" '{tool_name: $t, tool_input: {command: $c}}' | env -u CLAUDE_JOB_DIR bash "$GUARD" 2>/dev/null
  got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $tool (want $want, got $got): $cmd"
    FAIL=1
  fi
}

check 2 'rm -rf build'
check 2 'cd x && rm -fr build'
check 0 'rm -rf $CLAUDE_JOB_DIR/tmp/l5 ${CLAUDE_JOB_DIR}/tmp/unz/'
check 2 'rm -rf $CLAUDE_JOB_DIR/tmp/..'
check 2 'rm -rf $CLAUDE_JOB_DIR/tmp/x build'
check 2 'rm -rf $CLAUDE_JOB_DIR/tmp/x && rm -rf build'
check 2 'git push --force origin main'
check 2 'git push -f'
check 2 'psql -c "DROP TABLE x"'
check 2 'git commit -m "feat: x

Co-Authored-By: Bot <b@x>"'
check 2 'git commit -m "feat: x

CO-AUTHORED-BY: Bot <b@x>"'
check 2 'rm -fr build'
check 2 'rm -fR build'
check 0 'npm run perform -fr'
# One left-to-right quote strip: an apostrophe inside two double-quoted strings must not hide the command between them
check 2 "echo \"it's\" ; rm -rf ~/x ; echo \"don't\""
# A backslash escapes the next character, outside quotes and inside double quotes, as in bash
check 2 'echo \" ; rm -rf ~/x ; echo \"'
check 2 $'echo "a\\" \' " ; rm -rf x ; echo \' \''
check 2 '\rm -rf build'
check 2 $'echo $\'it\\\'s\' ; rm -rf x ; echo \'a\''
check 0 'echo "say \"rm -rf\" twice"'
# A subshell, a command substitution and a path all start a command
check 2 '(rm -rf build)'
check 2 'echo $(rm -rf build)'
check 2 'echo `rm -rf build`'
check 2 '/bin/rm -rf build'
check 2 '(adb uninstall com.x)'
check 2 '(pkill node)'
# ; & | ) ` end a command
check 2 'pkill node; echo done'
check 2 'rm -r build -f; ls'
check 2 'git push -f; echo'
check 2 'git push --force&& echo'

check 2 'git reset --hard HEAD~1'
check 2 'git clean -fd'
check 2 'cd x && git clean -xdf'
check 2 'git branch -D feature'
check 2 'git checkout .'
check 2 'git checkout -- .'
check 2 'git restore .'

check 0 "grep -nE 'pipefail|rm -rf|DROP' file"
check 0 'grep -n "git reset --hard" notes.md'
check 0 'git reset --soft HEAD~1'
check 0 'git clean -n'
check 0 'git branch -d merged'
check 0 'git checkout main'
check 0 'git checkout ./src/a.ts'
check 0 'git restore src/a.ts'
check 0 'echo "git push --force is blocked"'
check 0 'rm file.txt'
# A push that lands on main or master is the user's (CLAUDE.md Git Workflow); any other branch passes
check 2 'git push origin main'
# The block hands the push to the user as a ! command; inside Orca, where ! does not run, as a plain one
push_msg() { # push_msg ORCA_USER_DATA_PATH ("-" leaves it unset) WANTED_WORDS: exit 2 and the exact message
  local got rc want="Blocked by guard hook: this push lands on main or master, which only the user pushes. Commit, then give the user the push as $2 with the repo's absolute path."
  got=$(jq -n '{tool_name: "Bash", tool_input: {command: "git push origin main"}}' \
    | (unset ORCA_USER_DATA_PATH; [ "$1" = - ] || export ORCA_USER_DATA_PATH="$1"; env -u CLAUDE_JOB_DIR bash "$GUARD" 2>&1)); rc=$?
  { [ "$rc" = 2 ] && [ "$got" = "$want" ]; } || { echo "FAIL push message with ORCA_USER_DATA_PATH '$1' (exit $rc): $got"; FAIL=1; }
}
push_msg - 'a ! command'
push_msg '' 'a ! command'
push_msg /x 'a plain command, without `!`, for a terminal tab,'
check 2 'git push -u origin master'
check 2 'git push origin HEAD:main'
check 2 'git push origin +feat:refs/heads/main'
check 2 'git push origin :main'
check 2 'git push origin --delete master'
check 2 'git push --all origin'
check 2 'npm test && git push origin main 2>&1'
check 2 '(git push origin main)'
check 0 'git push origin trial/pstack-recs'
check 0 'git push origin feat/main-menu 2>&1 | tail -3'
check 0 'git push origin v1.2.0'
check 0 'git push --tags'
check 0 'git commit -m "docs: git push origin main is blocked"'
check 0 'echo "git push origin main" > notes.txt'
RM_=$(mktemp -d); git -C "$RM_" init -q -b main; RF_=$(mktemp -d); git -C "$RF_" init -q -b feat
check 2 "git -C $RM_ push"
check 2 "git -C \"$RM_\" push -u origin HEAD"
check 0 "git -C $RM_ push origin feat"
check 0 "git -C $RF_ push"
check 0 "git -C $RF_ push -u origin HEAD"
# GUARD is relative when the suite runs as bash hooks/guard.test.sh, so the cd needs it absolute
AG=$(cd "$(dirname "$GUARD")" && pwd)/${GUARD##*/}
( GUARD=$AG; cd "$RM_" && check 2 'git push' ) | grep . && FAIL=1
( GUARD=$AG; cd "$RF_" && check 0 'git push' ) | grep . && FAIL=1
rm -rf "$RM_" "$RF_"

check 2 'head -c 1500 "users data/alice/token.txt"'
check 2 'cat ~/Downloads/users_data/notes.txt'
check 2 'cd x && cat .env'
check 2 'sed -n 1,5p rclone-token.txt'
check 2 'Get-Content C:\x\passwords.txt'
check 0 "grep -oE '^[A-Z_]+=' .env"
check 0 'wc -c "users data/alice/token.txt"'
check 2 'taskkill //F //IM node.exe //FI "WINDOWTITLE eq none"'
check 2 'taskkill /f /im python.exe'
check 2 'pkill node'
check 2 'Stop-Process -Name node -Force'
check 0 'taskkill //F //T //PID 1234'
check 0 'grep -n taskkill notes.md'
check 2 'pip install requests'
check 2 'cd app && pip3 install -r requirements.txt'
check 2 'python -m pip install requests'
check 0 'uv pip install requests'
check 0 'uv add requests'
check 0 'pipx install ruff'
check 0 'grep -rn "pip install" docs/'
check 0 "cat > Dockerfile <<'EOF'
RUN pip install -r requirements.txt
EOF"
check 0 'cat .env.example'
check 0 'cat README.txt'
check 0 'head -5 out/nights.csv'
# Backslashes in a heredoc into python/node pass since 2026-12-14 (Claude Code 2.1.340 fixed the mangling)
check 0 "C:/Python312/python.exe - <<'EOF'
import re; print(re.sub(r'\\bx', 'y', 'x'))
EOF"

# Background sessions (CLAUDE_JOB_DIR set) never push or open PRs; interactive ones still can.
check_bg() {
  local want="$1" cmd="$2" got
  jq -n --arg c "$cmd" '{tool_name: "Bash", tool_input: {command: $c}}' | CLAUDE_JOB_DIR=/tmp/job bash "$GUARD" 2>/dev/null
  got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL bg (want $want, got $got): $cmd"
    FAIL=1
  fi
}
check_bg 2 'gp'
check_bg 2 'git push origin x'
check_bg 2 'git -C repo push'
check_bg 2 'git -c x=y push'
check_bg 2 'git -c "a=b c" push'
check_bg 2 'cd x && gh pr create --fill'
check_bg 0 'echo "git push"'
check_bg 0 'grep -n "gp" x'
check_bg 0 'git status'
# The block message names the repo the push targeted (git -C), not the session's cwd.
msg=$(jq -n '{tool_name: "Bash", tool_input: {command: "git -C \"/some/repo\" push origin main"}}' | CLAUDE_JOB_DIR=/tmp/job bash "$GUARD" 2>&1)
printf '%s' "$msg" | grep -q 'git -C "/some/repo" push' || { echo "FAIL bg message names the wrong repo: $msg"; FAIL=1; }
check 0 'git push origin x'
check 0 'gh pr create --fill'

check 2 'adb uninstall com.example.app'
check 2 'adb -s emulator-5554 shell pm clear com.example.app'
check 0 'adb install -r app.apk'
check 0 'adb shell pm list packages'

check 2 "sed -i 's#under C:\\Users\\x#y#' f.sh"
check 0 "sed -i.bak 's/a\\(b\\)/\\1/' f"
check 0 "sed -i 's/a/b/' f"
check 0 "sed -n '1,5p' 'C:\\Users\\x.txt'"
check 2 "sed -E -i 's/\\bx/y/' f"
check 0 "/usr/bin/sed -i 's/1\\.38\\.1/1.38.2/' f"
check 2 "/usr/bin/sed -i 's#x#C:\\temp#' f"
check 0 'grep -n "sed -i\\|\\bx" f'

# rm -rf exceptions hold only for one plain line: no second line, no quoted target
for base in '$CLAUDE_JOB_DIR/tmp/x' '.superpowers/sdd/x'; do
  check 2 "rm -rf $base
rm -rf build"
  check_bg 2 "rm -rf $base
git push"
  check 2 "rm -rf $base \"\$HOME\""
  check 2 "rm -rf $base\"/../..\""
done
check 2 'rm -rf .superpowers/sdd/..'
check 0 'rm -rf .superpowers/sdd/plan-1'

# Force-push and recursive-delete spellings; --force-with-lease too (the user runs any force push)
check 2 'git push -uf origin main'
check 2 'git push origin +main'
check 2 'git push --force-with-lease'
check 2 'rm -r -f build'
check 2 'rm -f -r build'
check 2 'rm --recursive --force build'
check 0 'git push -u origin feat'
check 0 'git push --follow-tags origin feat'
check 0 'rm -f file.txt'

# Every recursive delete goes to scripts/scrub.py; text that only names one passes (2026-12-20)
check 2 'rm -r build'
check 2 'rm -R build'
check 2 'rm --recursive build'
check 2 'rm -r -- build'
check 2 'find build -delete'
check 2 'find . -type f -delete'
check 2 "find . -name '*' -delete"
check 2 'find . -name x -exec rm -r {} +'
check 2 'npx rimraf build'
check 2 'git worktree remove --force wt'
check 2 'git worktree remove -f wt'
check 2 'git worktree remove wt'
check 2 'git -C repo worktree remove wt'
check 2 'git worktree remove "$W"'
check 2 'git rm -rf x'
check 2 'git rm -r x && rm -r y'
check 2 'bash -c "rm -rf x"'
check 2 "sh -c 'rm -r x'"
check 2 'eval "rm -rf x"'
check 2 'cmd //c "rd /s /q x"'
check 2 'cmd //c rd /s /q x'
check 2 "python -c \"import shutil; shutil.rmtree('x')\""
check 2 "node -e \"require('fs').rmSync('x',{recursive:true})\""
check 2 'node -e "require(\"fs/promises\").rm(\"x\",{recursive:true})"'
check 2 "\"\$PY\" -c \"import shutil; shutil.rmtree('x')\""
check 2 "\"C:/Program Files/Python312/python.exe\" -c \"import shutil; shutil.rmtree('x')\""
check 2 $'bash <<\'EOF\'\nrm -rf build\nEOF'
check 2 $'python - <<\'EOF\'\nimport shutil; shutil.rmtree(\'x\')\nEOF'
# Accepted false positive: an interpreter's heredoc is code, so one that only prints the words blocks too
check 2 $'python - <<\'EOF\'\nprint("git worktree remove")\nEOF'
check 2 $'cat > x.sh <<\'EOF\'\nrm -rf build\nEOF\nbash x.sh'
check 2 $'cat > x.sh <<\'EOF\'\nrm -rf build\nEOF\nsource x.sh'
check 2 $'cat > x.sh <<\'EOF\'\nrm -rf build\nEOF\n./x.sh'
check 2 $'# don\'t\nrm -rf build\necho \'x\''
check 2 $'x=$((1<<3))\nrm -r build'
check 2 $'echo "a\nb"\nrm -r build'
check 2 $'bash <<\'EOF\'\r\nrm -rf build\r\nEOF\r'
# An open heredoc or quote at the end keeps the verdict on the text
check 2 $'cat > n.md <<EOF\nrm -rf x'
# $( ) inside double quotes runs; quoted code an interpreter reads counts, across lines too
check 2 'echo "$(rm -rf x)"'
check 2 'X="$(rm -rf x)"'
check 2 $'python -c "\nimport shutil\nshutil.rmtree(\'x\')\n"'
check 2 $'"$PY" - <<\'EOF\'\nimport shutil; shutil.rmtree(\'x\')\nEOF'
check 2 'Remove-Item x -Recurse -Force' PowerShell
check 2 'Remove-Item x -Rec' PowerShell
check 2 'ri x -r' PowerShell
check 2 'rm -r x' PowerShell
check 0 'python ~/.claude/scripts/scrub.py build'
check 0 'rm a b'
check 0 'rm --force x.txt'
check 0 'git worktree prune'
check 0 'git worktree list'
check 0 'git commit -m "docs: git worktree remove x"'
check 0 'grep -n "worktree remove" f'
check 0 'git rm -r --cached node_modules'
check 0 'git -C repo rm -r old'
check 0 'find . -name "*.pyc" -delete'
check 0 'find . -type d -empty -delete'
check 0 "grep -c 'rm -rf' x && python y.py"
check 0 'echo "rm -r x"'
check 0 'echo "never rm -r here" && python x.py'
check 0 'grep -n "shutil.rmtree" s.py && python s.py'
# Replay 2026-12-20: an interpreter elsewhere in the command doesn't make other text code
check 0 'python x.py && git rm -q -r --cached x'
check 0 $'git commit -q -m "fix: bash 3.2 safe; rm -fr at the start"\nbash t.test.sh'
check 0 $'t() { bash g.sh; }\nt \'rm -rf x\''
check 0 $'cat >> n.md <<\'EOF\'\nnever rm -rf\nEOF\ngit commit -m "docs: bash"'
check 0 'git commit -m "docs: run bash, never rm -r"'
# Replay row 27: a value stored in a variable is code when the command also runs an interpreter, like a heredoc body
check 2 $'clean=\'find /w -name c -exec rm -rf {} +\'\ndocker exec c sh -c "$clean"'
check 2 'X="rm -rf build"; bash -c "$X"'
check 0 'MSG="docs: never rm -rf"; git commit -m "$MSG"'
check 0 'rm -r .superpowers/sdd/plan-1'
check 0 $'cat >> notes.md <<\'EOF\'\nnever rm -rf here\nEOF'
check 0 $'cat >> notes.md <<\'EOF\'\r\nnever rm -rf here\r\nEOF\r'
check 0 $'git commit -F - <<\'EOF\'\nfix: x\n\nstop using rm -rf\nEOF'
check 0 $'git commit -m "$(cat <<\'EOF\'\nfix: x\n\nrm -rf text\nEOF\n)"'
check 0 $'git commit -m "fix: x\n\nrm -rf note"'
check 0 $'git commit -F - <<\'EOF\'\ndocs: note\n\nbash scripts/x.sh no longer runs rm -r\nEOF'
check 0 'Remove-Item foo.txt -ErrorAction SilentlyContinue' PowerShell
check 0 'Remove-Item -LiteralPath foo.txt' PowerShell
check 0 'Remove-Item foo.txt -Force' PowerShell
check 0 'del foo.txt -Force' PowerShell
M=$(jq -n '{tool_name: "Bash", tool_input: {command: "rm -r build"}}' | env -u CLAUDE_JOB_DIR bash "$GUARD" 2>&1 >/dev/null)
[[ $M == *scripts/scrub.py* ]] || { echo "FAIL delete block does not name scripts/scrub.py"; FAIL=1; }
M=$(jq -n '{tool_name: "Bash", tool_input: {command: "git -C r worktree remove wt"}}' | env -u CLAUDE_JOB_DIR bash "$GUARD" 2>&1 >/dev/null)
[[ $M == *"not to git -C"* ]] || { echo "FAIL worktree block does not say paths ignore git -C"; FAIL=1; }

# More background push and PR forms
check_bg 2 '(git push)'
check_bg 2 'git.exe push origin x'
check_bg 2 '/usr/bin/git push'
check_bg 2 'git --no-pager push'
check_bg 2 'git -c x=y -C repo push'
check_bg 2 'git subtree push --prefix d origin b'
check_bg 2 'gh pr new --fill'
check_bg 2 'gh api repos/o/r/pulls -f title=x'
check_bg 0 'git log --oneline -5'
check_bg 0 'gh pr view 12'

# Unreadable hook input fails closed
printf 'not json' | bash "$GUARD" 2>/dev/null; [ $? -eq 2 ] || { echo "FAIL malformed input passes"; FAIL=1; }

# A secret in the staged diff blocks the commit, and the message names the file, never the secret
SR=$(mktemp -d)
git -C "$SR" init -q
TOK="sk-ant-$(printf 'q%.0s' $(seq 1 30))"
printf 'key=%s\n' "$TOK" > "$SR/conf.txt"
git -C "$SR" add conf.txt 2>/dev/null
GA="$(cd "$(dirname "$GUARD")" && pwd)/$(basename "$GUARD")"
msg=$(cd "$SR" && jq -n '{tool_name: "Bash", tool_input: {command: "git commit -m \"chore: x\""}}' | env -u CLAUDE_JOB_DIR bash "$GA" 2>&1); rc=$?
[ "$rc" -eq 2 ] || { echo "FAIL staged secret not blocked (got $rc)"; FAIL=1; }
printf '%s' "$msg" | grep -q 'conf.txt' || { echo "FAIL secret message does not name the file"; FAIL=1; }
printf '%s' "$msg" | grep -q 'qqqqqqqqqq' && { echo "FAIL secret message prints the secret"; FAIL=1; }
rm -rf "$SR"

# A temporary probe tagged in a comment blocks the commit; a YAML or env key with the same name does not
SR=$(mktemp -d)
git -C "$SR" init -q
staged() {  # want file content
  printf '%s\n' "$3" > "$SR/$2"; git -C "$SR" add -A 2>/dev/null
  msg=$(cd "$SR" && jq -n '{tool_name: "Bash", tool_input: {command: "git commit -m \"chore: x\""}}' | env -u CLAUDE_JOB_DIR bash "$GA" 2>&1)
  [ $? -eq "$1" ] || { echo "FAIL staged probe (want $1): $2: $3"; FAIL=1; }
  git -C "$SR" rm -q --cached -f "$2" 2>/dev/null; find "$SR" -maxdepth 1 -type f -name "$2" -delete
}
TAG='DEBUG''_MODE:'
staged 2 a.py "x = 1  # $TAG dump the row"
printf '%s' "$msg" | grep -q 'a.py' || { echo "FAIL probe message does not name the file"; FAIL=1; }
staged 2 a.ts "console.log(row) // $TAG"
staged 0 compose.yml "  $TAG \"false\""
staged 0 app.env "$TAG off"
staged 0 notes.md "tag probes with \`# $TAG\`"
rm -rf "$SR"

# A shortcut marker comment in an added line blocks the commit; removed lines and prose do not.
# The words are built from parts so this file's own diff holds no comment opener followed by a marker.
W1='ponytail'; W2='shortcut'
mc() {  # want label command [guard]: run the guard on a commit command inside $SR
  msg=$(cd "${MCDIR:-$SR}" && jq -n --arg c "$3" '{tool_name: "Bash", tool_input: {command: $c}}' | env -u CLAUDE_JOB_DIR bash "${4:-$GA}" 2>&1)
  [ $? -eq "$1" ] || { echo "FAIL marker (want $1): $2"; FAIL=1; }
}
CM='git commit -m "chore: x"'
GIT="git -c user.name=t -c user.email=t@t"
SR=$(mktemp -d); git -C "$SR" init -q
printf '# %s: global lock\n' "$W1" > "$SR/a.sh"; git -C "$SR" add -A 2>/dev/null
mc 2 "hash marker" "$CM"
printf '%s' "$msg" | grep -q 'a.sh' || { echo "FAIL marker message does not name the file"; FAIL=1; }
OPT=$(mktemp -d); mkdir -p "$OPT/hooks" "$OPT/local"
cp "$GUARD" "$OPT/hooks/guard.sh"; echo 'STYLE_CHECKS=drop' > "$OPT/local/choices"
mc 0 "marker with STYLE_CHECKS=drop" "$CM" "$OPT/hooks/guard.sh"
find "$OPT" -type f -delete; find "$OPT" -depth -type d -exec rmdir {} \;
printf '// %s: O(n^2) scan\n' "$W2" > "$SR/a.sh"; git -C "$SR" add -A 2>/dev/null
mc 2 "slash marker" "$CM"
printf '<!-- %s: no pagination -->\n' "$W2" > "$SR/a.sh"; git -C "$SR" add -A 2>/dev/null
mc 2 "html marker" "$CM"
printf 'the %s: mode is on\n' "$W1" > "$SR/a.sh"; git -C "$SR" add -A 2>/dev/null
mc 0 "prose without opener" "$CM"
printf '# %s: global lock\nx=1\n' "$W1" > "$SR/a.sh"; git -C "$SR" add -A 2>/dev/null
$GIT -C "$SR" commit -q --no-verify -m "chore: seed" 2>/dev/null
printf 'x=1\n' > "$SR/a.sh"; git -C "$SR" add -A 2>/dev/null
mc 0 "removing a marker" "$CM"
$GIT -C "$SR" commit -q --no-verify -m "chore: clean" 2>/dev/null
printf 'x=1\n# %s: global lock\n' "$W1" > "$SR/a.sh"
mc 2 "unstaged marker with commit -a" 'git commit -am "chore: x"'
mc 0 "unstaged marker without -a" "$CM"
printf 'x=1\n' > "$SR/a.sh"
printf '# %s: x\n' 'Pony''tail' > "$SR/b.sh"; git -C "$SR" add -A 2>/dev/null
mc 2 "capitalised marker" "$CM"
# A git -C that sits in the message, or names no repo, does not move the scan away from the cwd repo
mc 2 "git -C inside the message" 'git commit -m "docs: run git -C other commit to test"'
mc 2 "git -C to a missing repo, then a plain commit" 'git -C /nonexistent-x log --grep commit; git commit -m "chore: x"'
mc 2 "git -C to a missing repo" 'git -C /nonexistent-x commit -m "chore: x"'
mc 2 "options before commit" 'git -c core.editor=true --no-pager commit -m "chore: x"'
# a command that only holds the word is not a commit
mc 0 "git log --grep commit" 'git log --grep commit'
mc 0 "stash message with the word" 'git stash push -m "wip commit"'
# git -C <repo> commit scans that repo's staged diff, from any cwd
MCDIR=$(mktemp -d)
mc 2 "marker with git -C" "git -C \"$SR\" commit -m \"chore: x\""
printf 'y=1\n' > "$SR/b.sh"; git -C "$SR" add -A 2>/dev/null
mc 0 "clean diff with git -C" "git -C \"$SR\" commit -m \"chore: x\""
# and only that repo: a marker staged in the cwd repo belongs to another commit
git -C "$MCDIR" init -q; printf '# %s: x\n' "$W1" > "$MCDIR/c.sh"; git -C "$MCDIR" add -A 2>/dev/null
mc 0 "git -C to a clean repo from a repo with a staged marker" "git -C \"$SR\" commit -m \"chore: x\""
find "$MCDIR" -type f -delete; find "$MCDIR" -depth -type d -exec rmdir {} \; 2>/dev/null; MCDIR=
# Only a comment counts: a Markdown bullet or bold label passes; a trailing comment and a block-comment line still block
printf '* %s: Ctrl+K opens search\n' "$W2" > "$SR/a.md"; git -C "$SR" add -A 2>/dev/null
mc 0 "markdown bullet" "$CM"
printf '**%s:** text\n' "$W2" > "$SR/a.md"; git -C "$SR" add -A 2>/dev/null
mc 0 "markdown bold label" "$CM"
rm -f "$SR/a.md"
printf 'x = 1  # %s: later\n' "$W1" > "$SR/b.sh"; git -C "$SR" add -A 2>/dev/null
mc 2 "trailing marker comment" "$CM"
printf 'x=1;// %s: later\n' "$W2" > "$SR/b.sh"; git -C "$SR" add -A 2>/dev/null
mc 2 "trailing comment glued to code" "$CM"
printf ' * %s: O(n^2)\n' "$W1" > "$SR/b.sh"; git -C "$SR" add -A 2>/dev/null
mc 2 "block comment line" "$CM"
# A merge commit carries the other branch's lines, so the marker rule waits until the merge is done
GD=$(git -C "$SR" rev-parse --absolute-git-dir); git -C "$SR" rev-parse HEAD > "$GD/MERGE_HEAD"
mc 0 "marker during a merge" "$CM"
rm -f "$GD/MERGE_HEAD"
find "$SR" -type f -delete; find "$SR" -depth -type d -exec rmdir {} \; 2>/dev/null

# Conventional commit subject (style check): read from -m or the first heredoc line
check 2 'git commit -m "update stuff"'
check 2 'git add -A && git commit -am "WIP"'
check 2 'git commit -m wip'
check 2 "git commit -m \"\$(cat <<'EOF'
added things

body
EOF
)\""
check 0 "git commit -m \"\$(cat <<'EOF'
fix: y

body
EOF
)\""
check 0 'git commit -m "feat(guard)!: block x"'
check 0 'git commit -m "fixup! feat: x"'
check 0 'git commit -m "Merge branch main into x"'
check 0 'git commit --amend --no-edit'
check 0 'git commit -m "$MSG"'
check 0 'python -m pytest -q && git commit -m "test: cover x"'
check 0 'echo "git commit -m wip"'
# A heredoc message read with -F - or --file=-, and every commit in the command, not only the first
check 2 $'git -C "$R" commit -q -F - <<\'MSG\'\nupdate stuff\n\nbody\nMSG'
check 0 $'git -C "$R" commit -q -F - <<\'MSG\'\nfix(x): y\n\nbody\nMSG'
check 2 $'git commit --file=- <<MSG\n\nadded things\nMSG'
check 2 $'git commit -F-<<MSG\nadded things\nMSG'
check 2 'git commit -m "fix: a" && git commit -m "wip"'
check 0 'git commit -F msg.txt'
check 0 $'echo "git commit -F - <<X"\necho done'
check 2 $'git commit -qF - <<\'MSG\'\nadded x\nMSG'
check 2 $'cat <<\'MSG\' | git commit -F -\nadded x\nMSG'
# Quoted text is masked per line, so a commit inside a string is not read and an apostrophe stays on its line
check 0 'echo "a; git commit -m wip"'
check 0 'printf x && git commit -m "feat: a" && echo "b; git commit -m wip"'
check 2 $'echo "don\'t"\ngit commit -m wip'
# A heredoc no commit reads is skipped (a fixture written by cat), unless the command carries the Claude-Session
# trailer: then a body with no commit is a message for -F <file>, and a body with one is a script, scanned
TRL='Claude-''Session: https://claude.ai/code/session_x'
check 0 $'cat > t.test.sh <<\'EOF\'\ngit -C "$P" commit -q --allow-empty -m init\nEOF'
check 2 $'cat > m <<\'EOF\'\nadded x\n\n'"$TRL"$'\nEOF\ngit commit -F m'
check 0 $'cat > m <<\'EOF\'\nfix: x\n\n'"$TRL"$'\nEOF\ngit commit -F m'
check 2 $'cat > c.sh <<\'EOF\'\n#!/bin/bash\ngit commit -F - <<\'MSG\'\nadded x\n\n'"$TRL"$'\nMSG\nEOF'
check 0 $'cat > c.sh <<\'EOF\'\n#!/bin/bash\ngit commit -F - <<\'MSG\'\nfix: x\n\n'"$TRL"$'\nMSG\nEOF'
# A commit script Claude writes (.sh or .bash, scratchpad included) gets the same check. Without the trailer only a
# heredoc a commit reads counts, so a test fixture's -m init stays writable
wr() { jq -n --arg t "$1" --arg f "$2" --arg c "$3" '{tool_name: $t, tool_input: {file_path: $f, content: $c, old_string: "x", new_string: $c}}' | env -u CLAUDE_JOB_DIR bash "$GUARD" 2>/dev/null; echo $?; }
SP='C:\Users\u\AppData\Local\Temp\claude\p\s\scratchpad'
BADC=$'set -e\nR=C:/r\ngit -C "$R" commit -q -F - <<\'MSG\'\ninstall-skills --update: keep\n\nbody\nMSG\ngit -C "$R" log -1'
GOODC=${BADC/install-skills --update/feat(skills)}
BADF=$'set -e\nM=$(mktemp -d)\ncat > "$M/msg" <<\'EOF\'\nadded x\n\nbody\n\n'"$TRL"$'\nEOF\ngit -C "$R" commit -q -F "$M/msg"'
GOODF=${BADF/added x/fix(x): y}
VARF="TRAILER='$TRL'"$'\ncat > "$M/1" <<EOF\nfeat: one\n\n$TRAILER\nEOF\ncat > "$M/2" <<EOF\nupdate two\n\n$TRAILER\nEOF\nc "$M/1"; c "$M/2"'
for c in "Write|$SP\\commit.sh|$BADC|2" "Write|$SP\\commit.sh|$GOODC|0" "Edit|/x/commit.bash|$BADC|2" "Write|/x/notes.md|$BADC|0" \
  "Write|/x/fixture.test.sh|$(printf 'git -C "$P" commit -q --allow-empty -m init')|0" \
  "Write|/x/c.sh|$(printf 'f() {\n  git commit -m "$(cat <<EOF\nwip\nEOF\n)"\n}')|2" \
  "Write|/x/two.sh|$(printf 'git commit -F - <<A\nfix: a\nA\ngit commit -F - <<B\nadded b\nB')|2" \
  "Write|$SP\\c2.sh|$BADF|2" "Write|$SP\\c2.sh|$GOODF|0" "Write|$SP\\c1.sh|$VARF|2" \
  "Write|/x/m.sh|git commit -m \"update x\" -m \"$TRL\"|2" "Write|/x/m.test.sh|git commit -m \"update x\" -m b|0" \
  "Write|/x/plain.sh|echo hi|0"; do
  t=${c%%|*}; r=${c#*|}; f=${r%%|*}; r=${r#*|}; body=${r%|*}; want=${c##*|}
  [ "$(wr "$t" "$f" "$body")" = "$want" ] || { echo "FAIL (want $want) $t $f: ${body:0:60}"; FAIL=1; }
done
# An Edit reads the trailer from the file on disk as well: it sits at the end, outside a new_string near the top
TS=$(mktemp -d); printf '%s\n' "$GOODF" > "$TS/c.sh"; printf 'echo hi\n' > "$TS/plain.sh"
[ "$(wr Edit "$TS/c.sh" 'git -C x commit -m "bad" -m b')" = 2 ] || { echo "FAIL Edit of a trailer script with a bad -m passes"; FAIL=1; }
[ "$(wr Edit "$TS/plain.sh" 'git -C x commit -m "bad" -m b')" = 0 ] || { echo "FAIL Edit of a fixture script with -m is blocked"; FAIL=1; }
find "$TS" -type f -delete; rmdir "$TS"

# A check piped into tail/head/grep/tee in the same command as a commit
check 2 'npm test | tail -3 && git commit -m "feat: x"'
check 2 'bash hooks/guard.test.sh 2>&1 | tail -3; git commit -m "fix: y"'
check 2 'cd app && npx vitest run | grep -c fail
git commit -m "fix: z"'
check 0 'npm test && git commit -m "feat: x"'
check 0 'set -o pipefail; npm test | tail -3 && git commit -m "feat: x"'
check 0 'git log --oneline | head -3 && git commit -m "docs: z"'
check 0 'npm test | tail -3'

# CLAUDE.md of a config repo (hooks/guard.sh beside it) cannot grow past the ceiling; other files can
CM=$(mktemp -d); mkdir -p "$CM/hooks" "$CM/other"
cp "$GUARD" "$CM/hooks/guard.sh"
MAX=$(grep -oE '^CLAUDE_MD_MAX=[0-9]+' "$GUARD" | cut -d= -f2)
# An empty MAX makes the count negative, and head then copies /dev/zero until the disk is full (it did, 2026-12-06).
[ -n "$MAX" ] || { echo "FAIL guard has no CLAUDE_MD_MAX"; FAIL=1; MAX=6400; }
head -c $((MAX - 20)) /dev/zero | tr '\0' 'a' > "$CM/CLAUDE.md"
cp "$CM/CLAUDE.md" "$CM/other/CLAUDE.md"
grow() {  # want tool file old new
  jq -n --arg t "$2" --arg f "$3" --arg o "$4" --arg n "$5" '{tool_name: $t, tool_input: ({file_path: $f} + (if $t == "Write" then {content: $n} else {old_string: $o, new_string: $n} end))}' | bash "$GUARD" 2>/dev/null
  [ $? -eq "$1" ] || { echo "FAIL CLAUDE.md ceiling (want $1): $2 $3 +${#5}"; FAIL=1; }
}
LONG=$(printf 'b%.0s' $(seq 1 60))
grow 2 Edit "$CM/CLAUDE.md" aaa "$LONG"
grow 0 Edit "$CM/CLAUDE.md" aaaaaaaaaa bbb
grow 2 Write "$CM/CLAUDE.md" "" "$(cat "$CM/CLAUDE.md")$LONG"
grow 0 Edit "$CM/other/CLAUDE.md" aaa "$LONG"
find "$CM" -type f -delete; find "$CM" -depth -type d -exec rmdir {} \;

# A cd that starts a chained command moves the session's folder; a lone cd, a subshell and -C/--prefix pass
check 2 'cd x && npm test'
check 2 'cd /c/repo 2>/dev/null; gh pr view 28'
check 2 'cd "C:/a b" && npm test'
check 2 $'cd x\nnpm test'
check 2 'pushd x && make'
check 0 'cd /c/Users/me/Desktop'
check 0 'cd x 2>&1'
check 0 '( cd x && npm test )'
check 0 'git -C x status'
check 0 'npm --prefix app test'
check 0 'cdk deploy && echo ok'
check 0 'echo "cd x && y"'
# known gap: only the first command is read
check 0 'npm test && cd x'
check 0 'A=1 cd x && y'
# the cd rule runs last, so a rule above still gives its own reason
jq -n '{tool_name: "Bash", tool_input: {command: "cd x && cat .env"}}' | env -u CLAUDE_JOB_DIR bash "$GUARD" 2>&1 | grep -q credential || { echo "FAIL cd x && cat .env lost the credential reason"; FAIL=1; }
# git commit or push after a cd, in any session: the secret and push-to-main rules read the hook's own folder, not the
# one after cd, so the command must name the repo with an absolute -C
check 2 '( cd x && git push )'
check 2 '( cd x && git add -A && git commit -m "feat: y" )'
check 2 '(cd "C:/a b"; git -c a=b push origin HEAD)'
check 2 $'( cd x && git \\\n push )'
check 2 'npm test && cd x && GIT push'
check 2 '( cd x && git -C . push )'
check 2 '( cd x && git -C sub/repo commit -m "feat: y" )'
check 2 'if true; then cd x; git push; fi'
check 2 'bash -c "cd x && git push"'
check 0 '( cd x && npm test ) && git -C /c/repo commit -m "feat: y"'
check 0 '( cd x && npm test ) && git -C "C:/a b" push origin feat'
check 0 '( cd x && npm test ) && git -C "$R" push origin feat'
check 0 '( cd x && git stash push && git log --grep commit )'
check 0 'git push origin feat && ( cd x && npm test )'
check 0 $'cat > notes.md <<\'EOF\'\ncd x\ngit push origin feat\nEOF'
check 0 'grep -n "cd x && git push" f'
check 2 'if cd x; then git push; fi'
check 2 '( builtin cd x && git push )'
check 2 'for d in a b; do (cd $d && git push); done'
check 2 '( cd x && git push origin HEAD 2>&1 | tail -3 )'
check 2 '( cd x && git -c "user.name=A" commit -m "feat: y" )'
check 2 '( cd x && git --git-dir .git push )'
# a cd in a bracket that closed does not move the git after it
check 0 '( cd app && npm test ) && git commit -m "feat: x"'
check 0 '( cd app && npm test ) && git push origin feat'
check 0 'D=$(cd .. && pwd); git commit -m "feat: x"'
# -C "$R" with R set in the same command: the push and secret rules read that repo
VR=$(mktemp -d); git -C "$VR" init -q -b main; echo "k=sk-ant-""abcdefghijklmnopqrstuvwx" > "$VR/f"; git -C "$VR" add f 2>/dev/null
check 2 "R=$VR; git -C \"\$R\" push"
check 2 "R=\"$VR\"; ( cd x; npm test ); git -C \"\${R}\" push origin HEAD"
check 2 "R=$VR; git -C \"\$R\" commit -m 'feat: x'"
check 0 "R=$VR; git -C \"\$R\" push origin feat"
git -C "$VR" rm -q --cached f; echo ok > "$VR/g"; git -C "$VR" add g 2>/dev/null
check 0 "R=$VR; git -C \"\$R\" commit -m 'feat: x'"
rm -rf "$VR"
# a subagent's cd never reaches a later call, so agent_id lifts the cd rule
check_agent() { # want agent_id cmd
  local got
  jq -n --arg a "$2" --arg c "$3" '{tool_name: "Bash", agent_id: $a, agent_type: "builder", tool_input: {command: $c}}' | env -u CLAUDE_JOB_DIR bash "$GUARD" 2>/dev/null
  got=$?
  [ "$got" -eq "$1" ] || { echo "FAIL agent_id '$2' (want $1, got $got): $3"; FAIL=1; }
}
check_agent 0 a1 'cd x && npm test'
check_agent 0 a1 'cd x && git status --short'
check_agent 0 a1 'cd x && git log --oneline | head'
check_agent 2 '' 'cd x && npm test'
check_agent 2 a1 'cd x && git push'
check_agent 2 a1 'cd x && GIT push'
check_agent 2 a1 $'cd x && git \\\n push'
check_agent 2 a1 'cd x && git push origin main'
check_agent 2 a1 'cd "$W" && git -c a=b push origin HEAD'
check_agent 2 a1 "cd x && git add -A && git commit -m 'feat: y'"
check_agent 2 a1 'cd x && rm -rf build'
check_agent 2 a1 'cd x && cat .env'

# Style checks: em-dash and Co-Authored-By block by default; an adopter's STYLE_CHECKS=drop skips only those
ED=$(printf '\342\200\224')
edit() { jq -n --arg c "$2" '{tool_name: "Write", tool_input: {file_path: "/x/a.md", content: $c}}' | bash "$1" 2>/dev/null; echo $?; }
[ "$(edit "$GUARD" "a $ED b")" = 2 ] || { echo "FAIL em-dash not blocked"; FAIL=1; }
OPT=$(mktemp -d); mkdir -p "$OPT/hooks" "$OPT/local"
cp "$GUARD" "$OPT/hooks/guard.sh"; echo 'STYLE_CHECKS=drop' > "$OPT/local/choices"
[ "$(edit "$OPT/hooks/guard.sh" "a $ED b")" = 0 ] || { echo "FAIL STYLE_CHECKS=drop still blocks em-dashes"; FAIL=1; }
for b in "$BADC" "$BADF"; do
  [ "$(GUARD="$OPT/hooks/guard.sh" wr Write /x/c.sh "$b")" = 0 ] || { echo "FAIL STYLE_CHECKS=drop still checks commit scripts"; FAIL=1; }
done
GUARD="$OPT/hooks/guard.sh" bash -c '
  t() { jq -n --arg c "$2" "{tool_name: \"Bash\", tool_input: {command: \$c}}" | env -u CLAUDE_JOB_DIR bash "$GUARD" 2>/dev/null; [ $? -eq "$1" ] || echo "FAIL STYLE_CHECKS=drop (want $1): $2"; }
  t 0 "git commit -m \"x

Co-Authored-By: Bot <b@x>\""
  t 0 "git commit -m wip"
  t 2 "rm -rf build"
  t 2 "git push --force"' | grep . && FAIL=1
rm -rf "$OPT"

# Personal data (2026-12-22): a file listed in local/private-files is never printed; counts and yes/no pass. No list, no rule.
PRV=$(mktemp -d); mkdir "$PRV/hooks" "$PRV/local"; cp "$GUARD" "$PRV/hooks/guard.sh"
printf '# fixture\r\npeople[/\\\\]+(in|raw)([^[:alnum:]_-]|$)\nsend_list\\.py\n' > "$PRV/local/private-files"
REAL=$GUARD; GUARD="$PRV/hooks/guard.sh"
for c in 'cat people/in/a.csv' 'head -3 "people/in/a.csv"' 'grep -n anna src/send_list.py' "sed -E 's/[0-9]{7,}/<num>/g' src/send_list.py" \
  "awk '{print; exit}' people/in/a.csv" 'diff people/in/a.csv b.csv' 'sed s/a/b/ people/in/a.csv | diff - b.csv' 'git diff src/send_list.py' \
  'git -C repo show HEAD:src/send_list.py' 'git log -p src/send_list.py' 'for f in people/in/*.csv; do head -2 "$f"; done' '( cd people/in && head -1 a.csv )' \
  'D=people/in; cat $D/a.csv' 'ls people/in | xargs -n1 head -1' 'find people/in -name "*.csv" -exec cat {} \;' 'grep -rn anna people/in' 'echo "$(cat people/in/a.csv)"' \
  'timeout 5 cat people/in/a.csv 2>/dev/null' 'cat people/in/a.csv 2>&1 | head -2' "grep -nE 'x -c y' people/in/a.csv" 'wc -l people/in/a.csv && tail -1 people/in/a.csv' \
  'bash -c "cat people/in/a.csv"' 'cut -d, -f1 people/in/a.csv | sort | uniq -c' $'wc -l people/in/a.csv\ncat people/in/a.csv' 'rtk grep anna people/raw/x'; do check 2 "$c"; done
check 2 'Get-Content people\in\a.csv -TotalCount 2' PowerShell
for c in 'wc -l people/in/a.csv' 'grep -c anna src/send_list.py' "grep -cE 'a|b' people/in/a.csv" 'grep -rl anna people/in' 'grep -q x people/in/a.csv && echo yes' 'diff -q people/in/a.csv b.csv' \
  'cmp -s people/in/a.csv b.csv' 'cat people/in/*.csv | wc -l' 'cut -d, -f1 people/in/a.csv | sort -u | wc -l' 'sort people/in/a.csv > out.csv' 'ls people/in' 'git diff --stat src/send_list.py' \
  'git add src/send_list.py' 'git log --oneline -3 src/send_list.py' "sed -i 's/a/b/' src/send_list.py" 'python src/send_list.py --dry-run' 'IS_DIR=../people/in uv run pytest tests/test_real.py' \
  'cat people/index.md' 'cat README.md; wc -l people/in/a.csv' 'git commit -m "fix: sort send_list.py rows"'; do check 0 "$c"; done
check 0 'Get-Content people\in\a.csv | Measure-Object -Line' PowerShell
tool() { printf '%s' "$2" | bash "$GUARD" 2>/dev/null; local got=$?; [ "$got" -eq "$1" ] || { echo "FAIL (want $1, got $got): $2"; FAIL=1; }; }
tool 2 '{"tool_name":"Read","tool_input":{"file_path":"C:\\x\\people\\in\\a.csv"}}'
tool 2 '{"tool_name":"Grep","tool_input":{"pattern":"anna","path":"/x/people/in","output_mode":"content"}}'
tool 2 '{"tool_name":"Grep","tool_input":{"pattern":"anna","glob":"send_list.py","output_mode":"content"}}'
tool 0 '{"tool_name":"Grep","tool_input":{"pattern":"anna","path":"/x/people/in","output_mode":"count"}}'
tool 0 '{"tool_name":"Grep","tool_input":{"pattern":"anna","path":"/x/people/in"}}'
tool 0 '{"tool_name":"Read","tool_input":{"file_path":"/x/package-lock.json"}}'
tool 0 '{"tool_name":"Read","tool_input":{"file_path":"/x/.env.example"}}'
rm "$PRV/local/private-files"; check 0 'cat people/in/a.csv'
tool 0 '{"tool_name":"Read","tool_input":{"file_path":"/x/people/in/a.csv"}}'
GUARD=$REAL; rm "$PRV/hooks/guard.sh"; rmdir "$PRV/hooks" "$PRV/local" "$PRV"

# Fail-closed paths pinned before the single-jq rewrite: no jq on PATH, input that is not JSON, JSON without tool_name
# An empty PATH: /usr/bin holds jq on macOS and Linux, so pointing PATH there hides nothing.
NOJQ=$(mktemp -d); BASHX=$(command -v bash)
printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | env PATH="$NOJQ" "$BASHX" "$GUARD" 2>/dev/null; [ $? -eq 2 ] || { echo "FAIL missing jq passes"; FAIL=1; }
rmdir "$NOJQ"
printf 'not json' | bash "$GUARD" 2>/dev/null; [ $? -eq 2 ] || { echo "FAIL non-JSON input passes"; FAIL=1; }
printf '{"tool_input":{"command":"ls"}}' | bash "$GUARD" 2>/dev/null; [ $? -eq 2 ] || { echo "FAIL input without tool_name passes"; FAIL=1; }

# settings.json as cc-jig ships it: the guard sees Read and Grep, and secret files are denied by name. `~/` and `//`
# make a rule hold outside the project too; no `.env.*` or `secrets.*`, which would also refuse .env.example and
# src/secrets.py. guard.sh does not judge a Read of these files.
WANT='["Read(~/.ssh/**)","Read(~/.aws/**)","Read(~/.gnupg/**)","Read(//**/.env)","Read(//**/.env.local)","Read(//**/.env.*.local)",
  "Read(//**/.env.development)","Read(//**/.env.production)","Read(//**/.env.staging)","Read(//**/.env.test)","Read(//**/credentials.json)",
  "Read(//**/secrets.json)","Read(//**/secrets.yml)","Read(//**/secrets.yaml)","Read(//**/secrets.toml)","Read(//**/secrets.env)","Bash(curl * | bash*)"]'
problems() { # settings.json on stdin: one line per problem
  jq -r --argjson want "$WANT" '
    ([.hooks.PreToolUse[]? | select(any(.hooks[].command; test("guard\\.sh"))) | .matcher | split("|")[]]) as $tools
    | (.permissions.deny // []) as $deny
    | ((["Bash", "PowerShell", "Edit", "Write", "Read", "Grep"] - $tools)[] | "guard.sh does not run on \(.)"),
      (($want - $deny)[] | "no deny rule \(.)"),
      ($deny[] | select(test("\\.env\\.\\*\\)|secrets\\.\\*\\)|\\(ssh |\\(scp |Users")) | "not a rule for every user: \(.)")'
}
# The working file holds a user's own rules, HEAD holds them too when they are committed, and between a merge and its push
# upstream is still the old version. So either HEAD or upstream has to be right; in CI they are the same commit.
shipped() { # shipped REPO: nothing when one of the two has no problem, else the problems of the first
  local v s p first=""
  for v in HEAD '@{u}'; do
    s=$(git -C "$1" show "$v:settings.json" 2>/dev/null) || continue
    p=$(printf '%s' "$s" | problems)
    [ -n "$p" ] || return 0
    first=${first:-$p}
  done
  [ -n "$first" ] || first=$(problems < "$1/settings.json")
  printf '%s' "$first"
}
# A clone in each state: after a merge that is not pushed yet, a user whose own rules are committed or only in the
# working file, and settings that miss the rules everywhere
GR=$(mktemp -d)
r() { git -C "$GR/$1" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "${@:2}"; }
OLD='{"permissions":{"deny":["Bash(git push -f:*)"]},"hooks":{"PreToolUse":[{"matcher":"Edit|Write|Bash|PowerShell","hooks":[{"command":"guard.sh"}]}]}}'
NEW=$(jq -nc --argjson want "$WANT" '{permissions:{deny:$want},hooks:{PreToolUse:[{matcher:"Edit|Write|Bash|PowerShell|Read|Grep",hooks:[{command:"guard.sh"}]}]}}')
OWN=$(printf '%s' "$NEW" | jq -c '.permissions.deny += ["Bash(ssh *)","Read(**/.env.*)"]')
state() { # state NAME UPSTREAM HEAD WORKING
  git init -q -b main "$GR/$1.up"; printf '%s' "$2" > "$GR/$1.up/settings.json"; r "$1.up" add .; r "$1.up" commit -qm "chore: a"
  git clone -q "$GR/$1.up" "$GR/$1"; printf '%s' "$3" > "$GR/$1/settings.json"; r "$1" commit -qam "chore: b" >/dev/null 2>&1; printf '%s' "$4" > "$GR/$1/settings.json"
}
state merged "$OLD" "$NEW" "$OWN"; state committed "$NEW" "$OWN" "$OWN"; state working "$NEW" "$NEW" "$OWN"; state missing "$OLD" "$OLD" "$NEW"
for n in merged committed working; do p=$(shipped "$GR/$n"); [ -z "$p" ] || { echo "FAIL the settings check, repo state '$n': $p"; FAIL=1; }; done
[ -n "$(shipped "$GR/missing")" ] || { echo "FAIL the settings check passes when neither HEAD nor upstream has the rules"; FAIL=1; }
rm -rf "$GR"
p=$(shipped "$(dirname "${BASH_SOURCE[0]}")/.."); [ -z "$p" ] || { printf '%s\n' "$p" | sed 's/^/FAIL settings.json: /'; FAIL=1; }
[ "$FAIL" -eq 0 ] && echo "guard: all cases pass"
exit "$FAIL"
