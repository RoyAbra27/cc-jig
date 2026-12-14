#!/usr/bin/env bash
# corrections.py: which transcript turns, hook blocks and memories reach the weekly review
set -euo pipefail
cd "$(dirname "$0")"
PY=$(command -v python || command -v python3)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/p/memory" "$T/ab-fixture-x"
cat > "$T/p/s.jsonl" <<'EOF'
{"type":"assistant","message":{"content":[{"type":"text","text":"I pushed the fix."}]}}
{"type":"user","origin":{"kind":"human"},"message":{"content":"no, run the tests first"}}
{"type":"user","entrypoint":"sdk-cli","message":{"content":"never say this"}}
{"type":"user","origin":{"kind":"task-notification"},"message":{"content":"stop notice"}}
{"type":"user","origin":{"kind":"human"},"message":{"content":"see <pasted_content id=a>don't</pasted_content>"}}
{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"PreToolUse:Bash hook error: [x]: Blocked by guard hook: a heredoc fed to python. Write it."}]}}
EOF
echo '{"type":"user","origin":{"kind":"human"},"message":{"content":"wrong again"}}' > "$T/ab-fixture-x/s.jsonl"
printf -- '---\nname: m\n---\n\nRun tests before a push.\n\n**Why:** pushed without tests\n' > "$T/p/memory/m.md"
echo '- [m](m.md)' > "$T/p/memory/MEMORY.md"
OUT=$("$PY" -I corrections.py 7 "$T")

fail=0
has() { grep -q -F -- "$1" <<< "$OUT" || { echo "FAIL: missing: $1"; fail=1; }; }
hasnt() { ! grep -q -F -- "$1" <<< "$OUT" || { echo "FAIL: should not appear: $1"; fail=1; }; }
has '(1 sessions, last 7 days)'
has 'USER: no, run the tests first	CLAUDE BEFORE: ...I pushed the fix.'
hasnt 'never say this'
hasnt 'stop notice'
hasnt 'USER: see'
hasnt 'wrong again'
has '1	guard hook: a heredoc fed to python'
has 'm.md	**Why:** pushed without tests'
hasnt 'MEMORY.md'
[ "$fail" = 0 ] && echo "corrections: all cases pass"
exit "$fail"
