#!/usr/bin/env bash
# Sets up this Claude Code config on macOS (Homebrew), Linux (apt-get or dnf) and Windows (winget, from Git Bash):
# CLI tools, your choices, your previous settings.json (install.sh moves it to local/), the MCP server,
# plugins and third-party skills. install.sh runs it; rerun it any time, installed items are skipped.
# Updating is update.sh.
# Usage: bash ~/.claude/bootstrap.sh [--skills all|none|1,2,5] [--mods all|none|proof,shot]
#          [--style-checks keep|drop] [--skip none|mcp,statusline,lint,costly-loop] [--editor <cmd>|none]
#          [--dry-run] [--choices-only]
#        --skills        choose the third-party skills up front (default: asked interactively)
#        --mods          which mods to enable: proof, ready, shot, ratchet (default: all)
#        --style-checks  keep or drop the owner's style checks: guard.sh blocks em-dashes and Co-Authored-By,
#                        and settings.json hides the commit attribution trailer (default: keep)
#        --skip          components to leave out: mcp (the mobile MCP server), statusline (ccline),
#                        lint (lint-on-save hook), costly-loop (retry-loop hook) (default: none)
#        --editor        EDITOR for Claude Code sessions, none to unset it (default: the current value)
#        --dry-run       print the plan and change nothing
#        --choices-only  apply the recorded choices to settings.json and stop (update.sh uses this)
# A terminal run asks for each choice not given as a flag or recorded before. Answers are saved to the
# untracked local/choices and replayed on reruns, non-terminal runs and updates; a flag changes one.
set -uo pipefail
# The clone this script lives in (normally ${CLAUDE_CONFIG_DIR:-$HOME/.claude})
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILLS="" DRY=0 ONLY=0 F_MODS="" F_STYLE="" F_SKIP="" F_EDITOR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --skills) SKILLS="${2:?--skills needs all, none or a list like 1,2,5}"; shift 2 ;;
    --mods) F_MODS="${2:?--mods needs all, none or a list like proof,shot}"; shift 2 ;;
    --style-checks) F_STYLE="${2:?--style-checks needs keep or drop}"; shift 2 ;;
    --skip) F_SKIP="${2:?--skip needs none or a list like mcp,lint}"; shift 2 ;;
    --editor) F_EDITOR="${2:?--editor needs a command or none}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --choices-only) ONLY=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
case "$(uname -s)" in
  Darwin) OS=mac ;;
  MINGW*|MSYS*|CYGWIN*) OS=windows ;;
  *) OS=linux ;;
esac

step() { printf '\n== %s\n' "$1"; }
missing=()
# run <cmd...>: execute, or only print under --dry-run
run() { if [ "$DRY" = 1 ]; then echo "would run: $*"; else "$@"; fi; }

# Adopter choices (U-1): flag > recorded in local/choices > terminal prompt > the owner's setup
S="$REPO/settings.json" CHOICES="$REPO/local/choices"
MOD_NAMES="proof ready shot ratchet" COMPONENTS="mcp statusline lint costly-loop"
MODS="" STYLE_CHECKS="" SKIP="" EDITOR_CMD=""
RECORDED=0
if [ -f "$CHOICES" ]; then . "$CHOICES"; RECORDED=1; fi
[ -n "$F_MODS" ] && MODS="$F_MODS"
[ -n "$F_STYLE" ] && STYLE_CHECKS="$F_STYLE"
[ -n "$F_SKIP" ] && SKIP="$F_SKIP"
[ -n "$F_EDITOR" ] && EDITOR_CMD="$F_EDITOR"
FLAGGED="$F_MODS$F_STYLE$F_SKIP$F_EDITOR"
# settings.json merges key by key in updates and git pulls (scripts/settings-merge.js, .gitattributes).
# Before the --choices-only exits: an update from a release older than the driver runs this script that way.
if git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
  run git -C "$REPO" config merge.cc-jig-settings.driver 'node scripts/settings-merge.js %O %B %A %A'
  run git -C "$REPO" config merge.cc-jig-settings.name 'cc-jig settings.json, key by key'
fi
# --choices-only with nothing recorded or flagged: the tracked settings.json already is the default
if [ "$ONLY" = 1 ] && [ "$RECORDED" = 0 ] && [ -z "$FLAGGED" ]; then exit 0; fi
# sed, not jq: a fresh machine gets jq only further down
PREV="$REPO/local/previous-settings.json"
# the editor you had before installing, else the tracked default
for f in "$PREV" "$S"; do
  [ -f "$f" ] && EDITOR_DEF=$(sed -nE 's/^[[:space:]]*"EDITOR": "([^"]*)".*/\1/p' "$f" | head -1)
  [ -n "${EDITOR_DEF:-}" ] && break
done
EDITOR_DEF="${EDITOR_DEF:-none}"
if [ -t 0 ] && [ "$ONLY" = 0 ]; then
  ask() { local v; read -rp "$2 [$3]: " v; printf -v "$1" '%s' "${v:-$3}"; }
  [ -n "$MODS" ] || ask MODS "Enable which mods ($MOD_NAMES)? all / none / a comma list" all
  [ -n "$STYLE_CHECKS" ] || ask STYLE_CHECKS "Keep the owner's style checks (no em-dashes, no Co-Authored-By)? keep / drop" keep
  [ -n "$SKIP" ] || ask SKIP "Leave out any of: $COMPONENTS? none / a comma list" none
  [ -n "$EDITOR_CMD" ] || ask EDITOR_CMD "Editor command (none to unset)" "$EDITOR_DEF"
fi
MODS="${MODS:-all}" STYLE_CHECKS="${STYLE_CHECKS:-keep}" SKIP="${SKIP:-none}" EDITOR_CMD="${EDITOR_CMD:-$EDITOR_DEF}"
# in_list <value> <allowed names>: every comma-separated item is one of the names
in_list() { local x; for x in $(printf '%s' "$1" | tr ',' ' '); do case " $2 " in *" $x "*) ;; *) return 1 ;; esac; done; }
in_list "$MODS" "all none $MOD_NAMES" || { echo "--mods: expected all, none or a comma list of: $MOD_NAMES" >&2; exit 2; }
in_list "$SKIP" "none $COMPONENTS" || { echo "--skip: expected none or a comma list of: $COMPONENTS" >&2; exit 2; }
case "$STYLE_CHECKS" in keep|drop) ;; *) echo "--style-checks: expected keep or drop" >&2; exit 2 ;; esac
skipped() { case ",$SKIP," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }

# apply_choices: record the answers in local/choices and write them into settings.json
apply_choices() {
step "your choices"
echo "mods: $MODS / style checks: $STYLE_CHECKS / skip: $SKIP / editor: $EDITOR_CMD"
if ! command -v jq >/dev/null; then echo "would apply them to settings.json (needs jq)"; return 0; fi
CHOICES_TEXT=$(printf 'MODS=%q\nSTYLE_CHECKS=%q\nSKIP=%q\nEDITOR_CMD=%q\n' "$MODS" "$STYLE_CHECKS" "$SKIP" "$EDITOR_CMD")
if [ "$DRY" = 1 ]; then [ "$(cat "$CHOICES" 2>/dev/null)" = "$CHOICES_TEXT" ] || echo "would write: $CHOICES"
elif [ "$(cat "$CHOICES" 2>/dev/null)" != "$CHOICES_TEXT" ]; then
  mkdir -p "$REPO/local" && printf '%s\n' "$CHOICES_TEXT" > "$CHOICES" && echo "saved     $CHOICES"
fi
# Each choice maps to settings.json keys; the defaults reproduce the tracked file exactly.
# attribution.commit "" (empty) hides the commit trailer; guard.sh stays the backstop (STYLE_CHECKS=drop turns both off).
NEW_SETTINGS=$(jq --arg mods "$MODS" --arg style "$STYLE_CHECKS" --arg skip ",$SKIP," --arg editor "$EDITOR_CMD" --arg names "$MOD_NAMES" '
  ($names | split(" ")) as $all
  | (if $mods == "all" then $all elif $mods == "none" then [] else ($mods | split(",")) end) as $on
  | reduce $all[] as $m (.; .enabledPlugins["\($m)@local-mods"] = any($on[]; . == $m))
  | if $style == "keep" then .attribution = {commit: ""} else del(.attribution) end
  | if ($skip | contains(",statusline,")) then del(.statusLine, .subagentStatusLine) else . end
  | if ($skip | contains(",lint,")) then .hooks |= map_values(map(select(any(.hooks[]; .command | test("lint-on-save")) | not))) else . end
  | if ($skip | contains(",costly-loop,")) then .hooks |= map_values(map(select(any(.hooks[]; .command | test("costly_loop")) | not))) else . end
  | if $editor == "none" then del(.env.EDITOR) else .env.EDITOR = $editor end' "$S" | tr -d '\r') \
  || { echo "could not apply your choices to settings.json" >&2; return 1; }
if [ "$(jq -S . "$S")" = "$(printf '%s' "$NEW_SETTINGS" | jq -S .)" ]; then echo "ok        settings.json matches your choices"
elif [ "$DRY" = 1 ]; then echo "would update: settings.json from your choices"
else
  # uncommitted on purpose: update.sh merges settings.json key by key, and a commit could carry env secrets to a fork
  printf '%s\n' "$NEW_SETTINGS" > "$S" && echo "updated   settings.json from your choices"
fi
}
if [ "$ONLY" = 1 ]; then apply_choices; exit $?; fi

step "Claude Code"
if bash "$REPO/install.sh" --check-claude; then echo "ok        claude"
elif [ "$DRY" = 0 ]; then exit 1; fi

# Origin is the public repo; a fork needs `upstream` so update.sh pulls from the original
if git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 && ! git -C "$REPO" remote get-url upstream >/dev/null 2>&1; then
  case "$(git -C "$REPO" remote get-url origin 2>/dev/null)" in
    # claude-config is the repo's old name; clones made before the rename still point at it
    *RoyAbra27/cc-jig*|*RoyAbra27/claude-config*) ;;
    *) step "upstream remote"; run git -C "$REPO" remote add upstream https://github.com/RoyAbra27/cc-jig.git ;;
  esac
fi

SUDO=""
# no terminal (an agent, CI): sudo -n fails at once instead of waiting for a password
[ "$(id -u)" != 0 ] && command -v sudo >/dev/null && { [ -t 0 ] && SUDO="sudo" || SUDO="sudo -n"; }

# Essentials only: git, jq, uv, node (npx, npm) and python 3 for hooks/costly_loop.py
step "essential packages (git jq uv node)"
install_pkgs() {
  case "$OS" in
    windows)
      # a tool already on PATH counts, whoever installed it (scoop, nvm, an installer)
      for pair in git:Git.Git jq:jqlang.jq uv:astral-sh.uv node:OpenJS.NodeJS.LTS; do
        bin=${pair%%:*} id=${pair#*:}
        if command -v "$bin" >/dev/null || winget list --id "$id" -e --accept-source-agreements >/dev/null 2>&1; then echo "ok        $bin"
        else run winget install --id "$id" -e --silent --accept-package-agreements --accept-source-agreements || missing+=("winget $id"); fi
      done
      # winget puts new tools on PATH for new terminals only; add their folders for this run
      for d in "${LOCALAPPDATA:-}/Microsoft/WinGet/Links" "${PROGRAMFILES:-}/nodejs" "$HOME/.local/bin"; do
        d=$(cygpath -u "$d" 2>/dev/null) && [ -d "$d" ] && PATH="$PATH:$d"
      done ;;
    mac)
      for f in git jq uv node; do
        if command -v "$f" >/dev/null; then echo "ok        $f"
        elif ! command -v brew >/dev/null; then
          echo "$f is missing and Homebrew is not installed. Install Homebrew (https://brew.sh), then rerun: bash \"$REPO/bootstrap.sh\""
          [ "$DRY" = 1 ] || exit 1
        else run brew install "$f" || missing+=("brew $f"); fi
      done ;;
    linux)
      need=()
      # ssh: Claude Code's plugin update clones GitHub plugins over SSH and tries HTTPS only when an ssh
      # client exists (2.1.346); minimal images ship git without one
      for pair in git:git jq:jq node:nodejs npm:npm python3:python3 curl:curl ssh:openssh-client; do command -v "${pair%%:*}" >/dev/null || need+=("${pair#*:}"); done
      if [ ${#need[@]} -eq 0 ]; then echo "ok        git jq node npm python3 curl ssh"
      elif command -v apt-get >/dev/null; then
        { run $SUDO apt-get update && run $SUDO apt-get install -y "${need[@]}"; } || missing+=("apt-get ${need[*]}")
      elif command -v dnf >/dev/null; then
        run $SUDO dnf install -y "${need[@]/#openssh-client/openssh-clients}" || missing+=("dnf ${need[*]}")
      else
        echo "No apt-get or dnf found: install ${need[*]} yourself."; missing+=("${need[@]}")
      fi
      # uv is not in the distro repos
      if ! command -v uv >/dev/null; then
        if [ "$DRY" = 1 ]; then echo "would run: curl -LsSf https://astral.sh/uv/install.sh | sh"
        else curl -LsSf https://astral.sh/uv/install.sh | sh || missing+=("uv"); export PATH="$HOME/.local/bin:$PATH"; fi
      fi ;;
  esac
}
install_pkgs

if [ "$DRY" = 0 ]; then
  for bin in uv npx jq; do
    if ! command -v "$bin" >/dev/null; then
      echo "$bin is not on PATH yet. Open a new terminal (it sees newly installed tools) and rerun: bash \"$REPO/bootstrap.sh\""
      exit 1
    fi
  done
  # costly_loop.py runs on python or python3; `--version` catches the Windows Store stub that command -v finds
  if ! python --version >/dev/null 2>&1 && ! python3 --version >/dev/null 2>&1; then
    echo "Python 3 not found: hooks/costly_loop.py stays off until it is installed."
    missing+=("python 3")
  fi
fi

if [ -f "$PREV" ]; then
  step "your previous settings.json"
  if [ "$DRY" = 1 ]; then echo "would merge local/previous-settings.json into settings.json (where both set a value, yours is kept)"
  elif node "$REPO/scripts/settings-merge.js" - "$PREV" "$S" "$S.merged"; then
    mv "$S.merged" "$S" && mv "$PREV" "$REPO/local/previous-settings.merged.json" && echo "merged    your previous settings.json (copy: local/previous-settings.merged.json)"
  else
    rm -f "$S.merged"; mv "$PREV" "$REPO/local/previous-settings.invalid.json"
    missing+=("your previous settings.json is not valid JSON, so it was not merged: copy what you need from local/previous-settings.invalid.json")
  fi
fi

apply_choices || missing+=("your choices: rerun bootstrap.sh")

step "uv tools"
# markitdown[all] needs an Azure pre-release dependency, so list the extras explicitly
run uv tool install "markitdown[pdf,docx,pptx,xlsx,xls,outlook,audio-transcription,youtube-transcription]" || missing+=("uv markitdown")

step "MCP servers (user scope, stored in ~/.claude.json)"
add_mcp() {
  local name="$1"; shift
  # a dry run starts no claude process, not even the read-only probe
  if [ "$DRY" = 1 ]; then echo "would run (unless already added): claude mcp add --scope user $name -- $*"
  elif claude mcp get "$name" >/dev/null 2>&1; then echo "ok        $name"
  else run claude mcp add --scope user "$name" -- "$@" || missing+=("mcp $name"); fi
}
if skipped mcp; then echo "skipped   mcp (your choice)"; else add_mcp mobile npx -y @mobilenext/mobile-mcp@1.0.16; fi

# Non-root Linux: the distro npm puts globals under /usr (EACCES), so send them to ~/.local
if [ "$OS" = linux ] && command -v npm >/dev/null && [ ! -w "$(npm prefix -g 2>/dev/null)" ]; then
  run npm config set prefix "$HOME/.local"; export PATH="$HOME/.local/bin:$PATH"
fi

step "agent-browser (headless browser CLI the skill router uses)"
# The browser download runs even when the CLI exists: a first run can fail after the npm step
if command -v agent-browser >/dev/null; then echo "ok        agent-browser"; run agent-browser install || missing+=("agent-browser install")
else run npm i -g agent-browser@0.42.0 && run agent-browser install || missing+=("agent-browser"); fi

# CCometixLine 2.0.1 (npm, published 2026-10-24): its postinstall copies the platform binary to ~/.claude/ccline/,
# where the settings.json statusLine command looks for it. It ignores CLAUDE_CONFIG_DIR, so this stays $HOME.
step "ccline status line"
if skipped statusline; then echo "skipped   ccline (your choice)"
elif { [ -x "$HOME/.claude/ccline/ccline" ] || [ -x "$HOME/.claude/ccline/ccline.exe" ]; }; then echo "ok        ccline"
else run npm i -g @cometix/ccline@2.0.1 || missing+=("ccline"); fi

step "third-party skills (upstream, see README Credits)"
bash "$REPO/scripts/install-skills.sh" ${SKILLS:+--select "$SKILLS"} $([ "$DRY" = 1 ] && echo --dry-run) || missing+=("third-party skills: rerun scripts/install-skills.sh")

step "plugins (enabledPlugins in settings.json)"
if [ "$DRY" = 1 ]; then echo "would run: bash scripts/sync-plugins.sh --update"
else bash "$REPO/scripts/sync-plugins.sh" --update || missing+=("plugins: rerun bash scripts/sync-plugins.sh"); fi

step "self-check"
run uv run --script "$REPO/scripts/docread.py" --selftest || missing+=("docread selftest")

printf '\n== done\n'
if [ "$DRY" = 1 ]; then echo "Dry run: nothing was changed."
elif [ ${#missing[@]} -eq 0 ]; then
  echo "All steps succeeded. Start claude (log in if asked); restart any session that was already open."
else
  echo "Needs attention:"; printf '  - %s\n' "${missing[@]}"; exit 1
fi
