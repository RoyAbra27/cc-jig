#!/usr/bin/env bash
# Run: bash ~/.claude/hooks/text.test.sh
# The prompt files checked as data (see text_check.py), then proof that the checker can fail.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Windows ships a python3 Store stub that runs nothing; take the first interpreter that executes
PY=; for c in python3 python; do "$c" -c '' 2>/dev/null && { PY=$c; break; }; done
FAIL=0
"$PY" "$DIR/text_check.py" || FAIL=1

# The checker has to fail on a broken copy: a router name that resolves to nothing, a skill without evals,
# and a CLAUDE.md or skill descriptions over the ceiling.
T=$(mktemp -d)
mkdir -p "$T/hooks" "$T/skills/demo" "$T/scripts"
cp "$DIR/text_check.py" "$DIR/guard.sh" "$T/hooks/"
printf '/skills/third/\n/skills/ignored\n' > "$T/.gitignore"
# a skill another program installed: ignored by name, or a link (a junction on Windows, where ln -s copies)
mkdir -p "$T/skills/ignored" "$T/elsewhere"
for d in "$T/skills/ignored" "$T/elsewhere"; do printf -- '---\nname: x\n---\n' > "$d/SKILL.md"; done
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) MSYS_NO_PATHCONV=1 cmd /c mklink /J "$(cygpath -w "$T/skills/linked")" "$(cygpath -w "$T/elsewhere")" >/dev/null ;;
  *) ln -s "$T/elsewhere" "$T/skills/linked" ;;
esac
[ -f "$T/skills/linked/SKILL.md" ] || { echo "FAIL could not make a linked skill"; FAIL=1; }
printf 'third --skill loose\n' > "$T/scripts/install-skills.sh"; printf 'third\n' > "$T/README.md"
printf -- '---\nname: demo\ndescription: %s\n---\nAsk with AskUserQuestion\n' "$(head -c 13000 /dev/zero | tr '\0' 'a')" > "$T/skills/demo/SKILL.md"
printf '{"skillOverrides":{"demo":"user-invocable-only"}}\n' > "$T/settings.json"
printf '| Situation | Reach for |\n|---|---|\n| a | `demo` then `gone-skill` |\n' > "$T/hooks/skill-router.md"
printf '%s\n' '`demo`, `ignored` and `gone-tool`' "$(head -c 1500 /dev/zero | tr '\0' 'a')" > "$T/hooks/skill-router.orca.md"
head -c 20000 /dev/zero | tr '\0' 'a' > "$T/CLAUDE.md"
OUT=$("$PY" "$T/hooks/text_check.py" 2>&1)
for want in 'names `gone-skill`' 'skills/demo: evals/evals.json is missing' 'CLAUDE.md is over CLAUDE_MD_MAX' \
  'installs loose but .gitignore' 'skills/demo/SKILL.md tells Claude to use AskUserQuestion' 'no longer says how to open one' \
  'descriptions are 13000 bytes' 'skill-router.orca.md names `gone-tool`' 'skill-router.orca.md is 1535 bytes, over 1500'; do
  printf '%s' "$OUT" | grep -qF -- "$want" || { echo "FAIL the checker missed: $want"; FAIL=1; }
done
printf '%s' "$OUT" | grep -qF 'names `demo`' && { echo "FAIL the checker flagged a skill that exists"; FAIL=1; }
printf '%s' "$OUT" | grep -E 'skills/(linked|ignored)|names `ignored`' && { echo "FAIL the checker judged a skill another program installed"; FAIL=1; }
rm "$T/skills/linked" 2>/dev/null || rmdir "$T/skills/linked"  # the link only; before find, which must not follow it
find "$T" -type f -delete; find "$T" -depth -type d -exec rmdir {} \;

[ "$FAIL" -eq 0 ] && echo "text.test: all cases pass"
exit "$FAIL"
