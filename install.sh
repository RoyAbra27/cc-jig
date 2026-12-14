#!/usr/bin/env bash
# Install cc-jig into ~/.claude (or $CLAUDE_CONFIG_DIR), keeping what is already there:
#   curl -fsSL https://raw.githubusercontent.com/RoyAbra27/cc-jig/main/install.sh | bash
#   curl -fsSL .../install.sh | bash -s -- --skills none --mods all   (bootstrap.sh flags, see its header)
#   bash ~/.claude/install.sh --dry-run | --uninstall | --check-claude | --help
# Needs git and Claude Code MIN_CLAUDE or newer. In a folder that already exists, only the files cc-jig
# also ships are moved aside, to <folder>.bak-<time>: bootstrap.sh merges your old settings.json in, and
# your old CLAUDE.md becomes personal.md. Login, history, projects and plugins stay where they are.
# Rerunning it repairs (bootstrap.sh again); updating is update.sh.
# Env: CC_JIG_REPO (clone URL, for forks), CLAUDE_CONFIG_DIR, INSTALL_SKIP_BOOTSTRAP=1 (hooks/install.test.sh).
# Everything runs inside main, so a download cut short runs nothing.

# The oldest Claude Code this config is tested with; README.md states the same number (hooks/install.test.sh)
MIN_CLAUDE=2.1.341
REPO_URL="${CC_JIG_REPO:-https://github.com/RoyAbra27/cc-jig.git}"
# for messages: a URL can hold a token (https://user:token@host/...)
SHOWN_URL=$(printf '%s' "$REPO_URL" | sed -E 's#://[^/@]*@#://#')

say() { printf '%s\n' "$@"; }
die() { printf 'cc-jig install: %s\n' "$*" >&2; exit 1; }

usage() {
  say "Install cc-jig into ${CLAUDE_CONFIG_DIR:-~/.claude}, keeping what is already there." \
    "Usage: bash install.sh [--dry-run] [bootstrap.sh flags: --skills --mods --style-checks --skip --editor]" \
    "       bash install.sh --uninstall      move cc-jig out and put back what install moved aside" \
    "       bash install.sh --check-claude   check that Claude Code $MIN_CLAUDE or newer is installed"
}

# version_ge A B: version A >= B, numerically per dot-separated part
version_ge() {
  local IFS=. i
  local -a a b
  a=($1) b=($2)
  for i in 0 1 2 3; do
    [ "${a[i]:-0}" -gt "${b[i]:-0}" ] && return 0
    [ "${a[i]:-0}" -lt "${b[i]:-0}" ] && return 1
  done
  return 0
}

check_claude() {
  local v
  if ! command -v claude >/dev/null 2>&1; then
    say "Claude Code is not installed, or not on PATH in this terminal. Install it, open a new terminal and rerun:"
    case "$(uname -s)" in
      MINGW*|MSYS*|CYGWIN*) say "  in PowerShell: irm https://claude.ai/install.ps1 | iex" ;;
      *) say "  curl -fsSL https://claude.ai/install.sh | bash" ;;
    esac
    return 1
  fi
  v=$(claude --version 2>/dev/null </dev/null | sed -nE '1s/^[^0-9]*([0-9]+(\.[0-9]+)+).*/\1/p')
  [ -n "$v" ] || { say "Could not read the Claude Code version (claude --version failed)."; return 1; }
  version_ge "$v" "$MIN_CLAUDE" || { say "cc-jig needs Claude Code $MIN_CLAUDE or newer; this is $v. Update it (claude update) and rerun."; return 1; }
}

# is_cc_jig <dir>: a clone of cc-jig or a fork of it
is_cc_jig() { git -C "$1" ls-files --error-unmatch bootstrap.sh update.sh hooks/guard.sh >/dev/null 2>&1; }

# collisions <dir> <repo> <rev>: paths in <dir> that would block checking out <rev> of <repo>: a file where
# cc-jig has one, or a file or symlink where cc-jig needs a folder. Topmost only, one per line.
collisions() {
  local p pre rest comp
  git -C "$2" ls-tree -r -z --name-only "$3" | while IFS= read -r -d '' p; do
    pre="" rest="$p"
    while :; do
      comp="${rest%%/*}"; pre="${pre:+$pre/}$comp"
      if [ "$comp" = "$rest" ]; then { [ -e "$1/$pre" ] || [ -L "$1/$pre" ]; } && printf '%s\n' "$pre"; break; fi
      rest="${rest#*/}"
      if [ -L "$1/$pre" ] || { [ -e "$1/$pre" ] && [ ! -d "$1/$pre" ]; }; then printf '%s\n' "$pre"; break; fi
    done
  done | LC_ALL=C sort -u
}

# move_tree <from> <to> <path...>: move each path, keeping its place under the folder
move_tree() {
  local from="$1" to="$2" p
  shift 2
  for p in "$@"; do
    mkdir -p "$to/$(dirname "$p")" && mv "$from/$p" "$to/$p" || return 1
  done
}

# rmdirs <dir> <path...>: remove the folders of these paths that are now empty, deepest first
rmdirs() {
  local d="$1" p
  shift
  printf '%s\n' "$@" | sed -n 's|/[^/]*$||p' | awk -F/ '{p=""; for (i=1;i<=NF;i++) {p=p (i>1?"/":"") $i; print p}}' |
    LC_ALL=C sort -ru | while IFS= read -r p; do rmdir "$d/$p" 2>/dev/null; done
}

run_bootstrap() {
  local T="$1"; shift
  if [ "${INSTALL_SKIP_BOOTSTRAP:-}" = 1 ]; then say "skipping bootstrap.sh (INSTALL_SKIP_BOOTSTRAP=1)"; return 0; fi
  say "" "== bootstrap.sh"
  # curl | bash leaves no stdin for questions: ask on the terminal when there is one (as rustup does)
  if [ -t 0 ]; then bash "$T/bootstrap.sh" "$@"
  elif [ -t 1 ] && (exec </dev/tty) 2>/dev/null; then bash "$T/bootstrap.sh" "$@" </dev/tty
  else
    say "No terminal to ask on: recorded answers or defaults are used (third-party skills: none)." \
      "To choose later, run in a terminal: bash \"$T/bootstrap.sh\""
    bash "$T/bootstrap.sh" "$@" </dev/null
  fi
}

uninstall() {
  local T="$1" U B p
  local files=() extra=() back=() keep=()
  is_cc_jig "$T" || die "no cc-jig install in $T"
  U="$T.uninstalled-$(date +%Y%m%d-%H%M%S)"
  B=$(cat "$T/local/install-backup" 2>/dev/null)
  say "Moving cc-jig out of $T into $U (your edits and commits go with it)."
  mkdir -p "$U" || die "cannot create $U"
  # tracked files, then what bootstrap.sh installed into the folder that Claude Code would still load:
  # third-party skills and their agents. The ccline program stays: a statusLine of yours may run it.
  while IFS= read -r -d '' p; do { [ -e "$T/$p" ] || [ -L "$T/$p" ]; } && files+=("$p"); done < <(git -C "$T" ls-files -z)
  # untracked only: tracked files move with the rest
  extra_if() { { [ -e "$T/$1" ] || [ -L "$T/$1" ]; } && [ -z "$(git -C "$T" ls-files -- "$1" | head -1)" ] && extra+=("$1"); }
  for p in $(sed -nE 's/^  "([a-z0-9-]+)\|.*/\1/p' "$T/scripts/install-skills.sh" 2>/dev/null); do extra_if "skills/$p"; done
  for p in "$T"/agents/impeccable-*.md; do extra_if "${p#"$T/"}"; done
  extra_if personal.md
  # cc-jig's records only: local/ can also hold Claude Code's own npm install (local/claude, local/node_modules)
  for p in choices install-backup previous-settings.json previous-settings.merged.json previous-settings.invalid.json \
    skill-sums skill-backups trials.tsv repos.txt; do extra_if "local/$p"; done
  move_tree "$T" "$U" "${files[@]}" ${extra[@]+"${extra[@]}"} || die "could not move every file; what moved is in $U"
  mv "$T/.git" "$U/.git" || die "could not move $T/.git to $U"
  rmdirs "$T" "${files[@]}" ${extra[@]+"${extra[@]}"}
  if [ -n "$B" ] && [ -d "$B" ]; then
    while IFS= read -r p; do back+=("${p#"$B/"}"); done < <(find "$B" \( -type f -o -type l \) | LC_ALL=C sort)
    for p in ${back[@]+"${back[@]}"}; do
      if [ -e "$T/$p" ] || [ -L "$T/$p" ]; then keep+=("$p"); else move_tree "$B" "$T" "$p"; fi
    done
    find "$B" -depth -type d -empty -exec rmdir {} \; 2>/dev/null
    say "Put back the files install had moved to $B."
    [ ${#keep[@]} -eq 0 ] || say "Left in $B, since $T has a file by that name again: ${keep[*]}"
  fi
  [ ! -f "$U/settings.json" ] || say "The settings.json you used with cc-jig (and what you added to it since) is $U/settings.json."
  [ ! -f "$U/personal.md" ] || say "Your personal rules are in $U/personal.md; Claude Code reads $T/CLAUDE.md, so copy what you want to keep there."
  say "" "Done: Claude Code runs without cc-jig now; restart open sessions. Delete $U when you no longer need it." \
    "bootstrap.sh may also have added (remove what you do not use):" \
    "  claude mcp remove --scope user mobile" \
    "  npm uninstall -g agent-browser @cometix/ccline, and ~/.claude/ccline unless your statusLine runs it" \
    "  uv tool uninstall markitdown" \
    "  plugins (claude plugin list, then claude plugin uninstall <name>) and ~/.claude-mods-data"
}

do_install() {
  local T="$1" DRY="$2"; shift 2
  local made_dir=0 made_git=0 made_personal=0 B="" p tmp
  local moved=()
  command -v git >/dev/null 2>&1 || die "git is not installed. Install it (Windows: Git for Windows, macOS: xcode-select --install, Linux: your package manager) and rerun."
  check_claude >&2 || exit 1
  [ ! -e "$T" ] || [ -d "$T" ] || die "$T exists and is not a folder."

  if [ -e "$T/.git" ]; then
    if is_cc_jig "$T"; then
      say "cc-jig is already installed in $T. To update it: bash \"$T/update.sh\""
      [ "$DRY" = 1 ] && { say "Dry run: would rerun bootstrap.sh (it installs what is missing)."; return 0; }
      run_bootstrap "$T" "$@"; return
    fi
    # a repository with no commit and no branch (an install that stopped early) is reused; any other is yours
    { [ -z "$(git -C "$T" for-each-ref refs/heads 2>/dev/null)" ] && ! git -C "$T" rev-parse -q --verify HEAD >/dev/null 2>&1; } ||
      die "$T is a git repository that is not cc-jig. Move it away (or set CLAUDE_CONFIG_DIR to another folder) and rerun."
  elif [ -d "$T" ] && [ -n "$(git -C "$T" ls-files -- . 2>/dev/null | head -1)" ]; then
    die "$T is tracked by the git repository at $(git -C "$T" rev-parse --show-toplevel). Move it out of that repository (or set CLAUDE_CONFIG_DIR) and rerun."
  fi

  if [ "$DRY" = 1 ]; then
    tmp=$(mktemp -d) || die "mktemp failed"
    git -c init.defaultBranch=main init -q "$tmp" && git -C "$tmp" fetch -q "$REPO_URL" main || { rm -rf "$tmp"; die "could not download $SHOWN_URL"; }
    [ -d "$T" ] && while IFS= read -r p; do moved+=("$p"); done < <(collisions "$T" "$tmp" FETCH_HEAD)
    rm -rf "$tmp"
    say "Dry run: would install cc-jig into $T."
    if [ ${#moved[@]} -gt 0 ]; then say "First it would move these to $T.bak-<time>:"; printf '  %s\n' "${moved[@]}"
    else say "Nothing there would be moved."; fi
    say "Then bootstrap.sh runs; once installed, bash \"$T/bootstrap.sh\" --dry-run shows its plan."
    return 0
  fi

  [ -d "$T" ] || { mkdir -p "$T" || die "cannot create $T"; made_dir=1; }
  [ -e "$T/.git" ] || made_git=1
  # rollback <why>: undo this run (files git wrote, the moves, a new .git or folder), then stop
  rollback() {
    local f sha
    git -C "$T" ls-tree -r origin/main 2>/dev/null | while read -r _ _ sha f; do
      [ "$(git -C "$T" hash-object -- "$T/$f" 2>/dev/null)" = "$sha" ] && rm -f "$T/$f"
    done
    rmdirs "$T" $(git -C "$T" ls-tree -r --name-only origin/main 2>/dev/null)
    for f in ${moved[@]+"${moved[@]}"}; do [ -e "$B/$f" ] && move_tree "$B" "$T" "$f"; done
    [ -z "$B" ] || find "$B" -depth -type d -empty -exec rmdir {} \; 2>/dev/null
    rm -f "$T/local/install-backup" "$T/local/previous-settings.json"; rmdir "$T/local" 2>/dev/null
    [ "$made_personal" = 0 ] || rm -f "$T/personal.md"
    [ "$made_git" = 0 ] || rm -rf "$T/.git"
    [ "$made_dir" = 0 ] || rmdir "$T" 2>/dev/null
    die "$1 Nothing was changed."
  }
  trap 'trap - INT TERM HUP; rollback "Interrupted."' INT TERM HUP
  say "== downloading cc-jig into $T"
  git -c init.defaultBranch=main init -q "$T" || rollback "git init failed."
  git -C "$T" remote add origin "$REPO_URL" 2>/dev/null || git -C "$T" remote set-url origin "$REPO_URL"
  git -C "$T" fetch -q origin "+refs/heads/main:refs/remotes/origin/main" || rollback "Download from $SHOWN_URL failed: check your network."

  while IFS= read -r p; do moved+=("$p"); done < <(collisions "$T" "$T" origin/main)
  if [ ${#moved[@]} -gt 0 ]; then
    B="$T.bak-$(date +%Y%m%d-%H%M%S)"
    say "Moving the files cc-jig replaces to $B:"
    printf '  %s\n' "${moved[@]}"
    move_tree "$T" "$B" "${moved[@]}" || rollback "Could not move the files above."
  fi
  git -C "$T" checkout -q -B main origin/main || rollback "git checkout failed."
  git -C "$T" branch -q --set-upstream-to=origin/main main

  mkdir -p "$T/local"
  if [ -n "$B" ]; then
    printf '%s\n' "$B" > "$T/local/install-backup" || rollback "Could not write $T/local/install-backup."
    if [ -f "$B/settings.json" ]; then
      cp "$B/settings.json" "$T/local/previous-settings.json" || rollback "Could not copy your settings.json."
      say "bootstrap.sh merges your old settings.json into cc-jig's; where both set a value, yours is kept."
    fi
    if [ -f "$B/CLAUDE.md" ]; then
      if [ ! -e "$T/personal.md" ]; then
        cp "$B/CLAUDE.md" "$T/personal.md" && made_personal=1 || rollback "Could not copy your CLAUDE.md to personal.md."
        say "Your old CLAUDE.md is now personal.md, which cc-jig's CLAUDE.md loads."
      else say "Your old CLAUDE.md is in $B; personal.md already exists, so copy into it what you still need."; fi
    fi
  fi
  trap - INT TERM HUP
  say "Installed cc-jig $(git -C "$T" log -1 --date=short --format='%h (%cd)')."
  run_bootstrap "$T" "$@"
}

main() {
  set -u
  local T="${CLAUDE_CONFIG_DIR:-$HOME/.claude}" DRY=0 UNINSTALL=0
  local pass=()
  # C:\Users\me\.claude in CLAUDE_CONFIG_DIR: the /c/... form Git Bash tools expect
  command -v cygpath >/dev/null 2>&1 && T=$(cygpath -u "$T")
  T="${T%/}"
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help) usage; return 0 ;;
      --check-claude) check_claude; return ;;
      --uninstall) UNINSTALL=1; shift ;;
      --dry-run) DRY=1; shift ;;
      --skills|--mods|--style-checks|--skip|--editor)
        [ $# -ge 2 ] || die "$1 needs a value (see bootstrap.sh)"
        pass+=("$1" "$2"); shift 2 ;;
      *) die "unknown argument: $1 (see --help)" ;;
    esac
  done
  if [ "$UNINSTALL" = 1 ]; then
    [ "$DRY" = 0 ] && [ ${#pass[@]} -eq 0 ] || die "--uninstall takes no other arguments (it has no dry run; it moves cc-jig out, and putting it back is reinstalling)."
    uninstall "$T"; return
  fi
  do_install "$T" "$DRY" ${pass[@]+"${pass[@]}"}
}

main "$@"; exit $?
