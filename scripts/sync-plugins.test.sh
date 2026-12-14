#!/usr/bin/env bash
# Run: bash ~/.claude/scripts/sync-plugins.test.sh
# sync-plugins.sh against a stand-in claude: marketplaces added by one print-mode start, enabled plugins
# installed or updated, disabled ones left alone, a plugin from a marketplace that is not added skipped,
# failures reported with exit 1 (git's stderr after the JSON line is not one), and a dry run that changes nothing.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP=$(mktemp -d)
FAIL=0
fail() { echo "FAIL: $1"; FAIL=1; }
mkdir -p "$TMP/repo/scripts" "$TMP/bin" "$TMP/st"
cp "$DIR/sync-plugins.sh" "$TMP/repo/scripts/"
cat > "$TMP/repo/settings.json" <<'JSON'
{
  "extraKnownMarketplaces": {"mk-a": {"source": {"source": "github", "repo": "o/a"}}, "mk-b": {"source": {"source": "github", "repo": "o/b"}}},
  "enabledPlugins": {"one@mk-a": true, "two@mk-b": true, "off@mk-a": false, "mine@not-added": true}
}
JSON
# the stand-in claude: state in $ST (markets, installed, fail, updated), every call logged to $ST/log
cat > "$TMP/bin/claude" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$ST/log"
case "$*" in
  "plugin marketplace list --json") cat "$ST/markets" ;;
  "plugin marketplace update") ;;
  "plugin list --json") cat "$ST/installed" ;;
  "plugin install "*|"plugin update "*)
    if grep -qxF "$3" "$ST/fail" 2>/dev/null; then echo "progress line"; echo '{"outcome":"error","message":"boom"}'
    elif grep -qxF "$3" "$ST/crash" 2>/dev/null; then echo "fatal: no JSON at all" >&2
    elif grep -qxF "$3" "$ST/noisy" 2>/dev/null; then echo '{"outcome":"ok"}'; printf 'Please make sure you have the correct access rights\r\nand the repository exists.\r\n' >&2
    elif [ "$2" = update ]; then grep -qxF "$3" "$ST/updated" 2>/dev/null && echo '{"outcome":"ok","updateOutcome":"updated"}' || echo '{"outcome":"ok","updateOutcome":"up_to_date"}'
    else echo '{"outcome":"ok"}'; fi ;;
  *"-p /usage"*) [ -f "$ST/adds" ] && cp "$ST/adds" "$ST/markets" ;;
esac
SH
chmod +x "$TMP/bin/claude"
export ST="$TMP/st" PATH="$TMP/bin:$PATH"
# run [args]: output in $OUT, exit code in $RC, stand-in calls in $LOG
run() { : > "$ST/log"; OUT=$("$BASH" "$TMP/repo/scripts/sync-plugins.sh" "$@" 2>&1); RC=$?; LOG=$(cat "$ST/log"); }

# 1. first install: one print-mode start adds the marketplaces, then enabled plugins install
echo '[]' > "$ST/markets"; echo '[{"name":"mk-a"},{"name":"mk-b"}]' > "$ST/adds"; echo '[]' > "$ST/installed"
run --update
[ "$RC" = 0 ] || fail "first install: rc $RC: $OUT"
[ "$(printf '%s\n' "$LOG" | grep -c -- '-p /usage')" = 1 ] || fail "first install: want one print-mode start: $LOG"
printf '%s\n' "$OUT" | grep -qx 'installed one@mk-a' && printf '%s\n' "$OUT" | grep -qx 'installed two@mk-b' || fail "first install: plugins not installed: $OUT"
printf '%s\n' "$LOG" | grep -q 'off@mk-a' && fail "first install: touched a disabled plugin"
printf '%s\n' "$OUT" | grep -q '^skipped   mine@not-added: marketplace not-added is not added' || fail "first install: no skip line: $OUT"

# 2. update: installed plugins update, marketplaces are refreshed, no print-mode start
echo '[{"name":"mk-a"},{"name":"mk-b"}]' > "$ST/markets"; rm -f "$ST/adds"
echo '[{"id":"one@mk-a","scope":"user"},{"id":"two@mk-b","scope":"user"}]' > "$ST/installed"; echo two@mk-b > "$ST/updated"
run --update
[ "$RC" = 0 ] && printf '%s\n' "$OUT" | grep -qx 'ok        one@mk-a' && printf '%s\n' "$OUT" | grep -qx 'updated   two@mk-b' || fail "update: rc $RC: $OUT"
printf '%s\n' "$LOG" | grep -qx 'plugin marketplace update' || fail "update: marketplaces not refreshed: $LOG"
printf '%s\n' "$LOG" | grep -q -- '-p /usage' && fail "update: started claude though every marketplace was added"

# 3. without --update an installed plugin is left as it is
run
[ "$RC" = 0 ] && printf '%s\n' "$OUT" | grep -qx 'ok        one@mk-a' || fail "no --update: rc $RC: $OUT"
printf '%s\n' "$LOG" | grep -q '^plugin update' && fail "no --update: updated a plugin"

# 4. a plugin that only lives at project scope is installed for the user
echo '[{"id":"one@mk-a","scope":"project"}]' > "$ST/installed"
run
printf '%s\n' "$LOG" | grep -q '^plugin install one@mk-a --scope user' || fail "project-scope plugin: not installed for the user: $LOG"

# 5. a failed install is reported, the others still run, exit 1
echo '[]' > "$ST/installed"; echo one@mk-a > "$ST/fail"
run
[ "$RC" = 1 ] && printf '%s\n' "$OUT" | grep -q '^failed    one@mk-a: boom' && printf '%s\n' "$OUT" | grep -qx 'installed two@mk-b' || fail "failed install: rc $RC: $OUT"
rm -f "$ST/fail"

# 5b. git's stderr after the JSON line (a failed SSH try before HTTPS) is not a failure;
# a crash with no JSON reports its last line
echo two@mk-b > "$ST/noisy"; echo one@mk-a > "$ST/crash"
run
[ "$RC" = 1 ] && printf '%s\n' "$OUT" | grep -qx 'installed two@mk-b' || fail "stderr after JSON: rc $RC: $OUT"
printf '%s\n' "$OUT" | grep -qx 'failed    one@mk-a: fatal: no JSON at all' || fail "crash without JSON: $OUT"
rm -f "$ST/noisy" "$ST/crash"

# 6. a marketplace the print-mode start could not add: reported, exit 1
echo '[{"name":"mk-a"}]' > "$ST/markets"
run
[ "$RC" = 1 ] && printf '%s\n' "$OUT" | grep -q 'marketplaces not added: mk-b' || fail "marketplace not added: rc $RC: $OUT"

# 7. dry run: says what it would do, calls nothing that changes state
echo '[]' > "$ST/markets"
run --update --dry-run
[ "$RC" = 0 ] && printf '%s\n' "$OUT" | grep -q 'would run: claude plugin install one@mk-a' || fail "dry run: rc $RC: $OUT"
printf '%s\n' "$LOG" | grep -qE -- '-p /usage|^plugin (install|update)|marketplace update' && fail "dry run: changed something: $LOG"

# 8. bad argument, no claude
run --bogus
[ "$RC" = 2 ] || fail "unknown argument: want exit 2, got $RC"
OUT=$(PATH="/nowhere" "$BASH" "$TMP/repo/scripts/sync-plugins.sh" 2>&1); [ $? = 1 ] && printf '%s' "$OUT" | grep -q 'needs claude and jq' || fail "no claude: $OUT"

rm -rf "$TMP"
[ "$FAIL" -eq 0 ] && echo "sync-plugins: all cases pass"
exit "$FAIL"
