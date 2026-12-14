#!/usr/bin/env bash
# Install the plugins settings.json enables; --update also updates the installed ones.
# Third-party marketplaces (this repo's local-mods included) never auto-update by default, so without
# this an update.sh run would leave every mod at the version first installed.
# Claude Code adds the settings.json marketplaces only when a session starts, so a missing one is added
# by a one-off print-mode start (no login needed; a few minutes on a first install).
# Usage: bash scripts/sync-plugins.sh [--update] [--dry-run]. Exits 1 if any plugin failed.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$REPO/settings.json"
UPDATE=0 DRY=0
for a in "$@"; do
  case "$a" in --update) UPDATE=1 ;; --dry-run) DRY=1 ;; *) echo "unknown argument: $a" >&2; exit 2 ;; esac
done
command -v claude >/dev/null && command -v jq >/dev/null || { echo "sync-plugins needs claude and jq on PATH" >&2; exit 1; }

# missing_marketplaces: settings.json marketplaces Claude Code has not added yet, one per line
missing_marketplaces() {
  comm -23 <(jq -r '.extraKnownMarketplaces // {} | keys[]' "$S" | tr -d '\r' | LC_ALL=C sort) \
    <(claude plugin marketplace list --json 2>/dev/null </dev/null | jq -r '.[].name' 2>/dev/null | tr -d '\r' | LC_ALL=C sort) | grep -v '^$'
}
failed=()
new_mk=$(missing_marketplaces)
if [ -n "$new_mk" ]; then
  echo "adding marketplaces: $(echo $new_mk) (a few minutes the first time)"
  if [ "$DRY" = 1 ]; then echo "would run: claude -p /usage (one print-mode start that adds them)"
  else
    # MSYS_NO_PATHCONV: Git Bash would turn the /usage argument into a Windows path
    (cd "$REPO" && MSYS_NO_PATHCONV=1 CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1 claude --setting-sources user --no-session-persistence -p /usage </dev/null >/dev/null 2>&1)
    still=$(missing_marketplaces)
    [ -z "$still" ] || { echo "failed    marketplaces not added: $(echo $still)" >&2; failed+=("marketplaces"); }
  fi
fi

[ "$UPDATE" = 1 ] && [ "$DRY" = 0 ] && { claude plugin marketplace update </dev/null >/dev/null 2>&1 || echo "warning: marketplace refresh failed; updating from the cached copies" >&2; }
installed=$(claude plugin list --json 2>/dev/null </dev/null | jq -r '.[] | select(.scope == "user") | .id' 2>/dev/null | tr -d '\r')
known=$(claude plugin marketplace list --json 2>/dev/null </dev/null | jq -r '.[].name' 2>/dev/null | tr -d '\r')
for id in $(jq -r '.enabledPlugins // {} | to_entries[] | select(.value == true) | .key' "$S" | tr -d '\r'); do
  # a plugin you enabled from a marketplace that is not added (yours, not cc-jig's): nothing can install it
  if [ "$DRY" = 0 ] && ! printf '%s\n' "$known" | grep -qxF "${id##*@}"; then
    echo "skipped   $id: marketplace ${id##*@} is not added (claude plugin marketplace add <source>)"; continue
  fi
  if printf '%s\n' "$installed" | grep -qxF "$id"; then
    [ "$UPDATE" = 1 ] || { echo "ok        $id"; continue; }
    verb=update
  else
    verb=install
  fi
  if [ "$DRY" = 1 ]; then echo "would run: claude plugin $verb $id --scope user"; continue; fi
  out=$(claude plugin "$verb" "$id" --scope user --json </dev/null 2>&1 | tr -d '\r')
  # git's own stderr (a failed SSH try before HTTPS) can land after the JSON line, so take the last JSON line
  res=$(printf '%s\n' "$out" | grep '^{' | tail -1)
  if [ "$(printf '%s' "$res" | jq -r '.outcome // empty' 2>/dev/null)" = ok ]; then
    case "$(printf '%s' "$res" | jq -r '.updateOutcome // empty')" in
      up_to_date) echo "ok        $id" ;;
      "") echo "installed $id" ;;
      *) echo "updated   $id" ;;
    esac
  else
    msg=$(printf '%s' "$res" | jq -r '.message // .error // empty' 2>/dev/null)
    echo "failed    $id: ${msg:-$(printf '%s\n' "$out" | grep -v '^[[:space:]]*$' | tail -1)}" >&2; failed+=("$id")
  fi
done
[ ${#failed[@]} -eq 0 ] || { echo "failed: ${failed[*]} (retry: bash \"$REPO/scripts/sync-plugins.sh\")" >&2; exit 1; }
