#!/usr/bin/env bash
# Install third-party skills from upstream (credited in README.md).
# Usage: bash install-skills.sh                 pick interactively (no terminal: none)
#        bash install-skills.sh --select all|none|1,2,5|unslop,brainstorming (numbers or skill names)
#        add --dry-run to print the commands instead of running them
#        add --update to reinstall skills that are already installed
# Already-installed skills are skipped unless --update. Exits 1 if any selected install failed.
# Your edits survive --update: each install records the skill's .md checksums in local/skill-sums, and a skill
# whose .md files no longer match is kept as it is. One installed before that record existed is copied to
# local/skill-backups first; the copy stays only when the reinstall changed it.
set -uo pipefail
SKILLS_DIR="${SKILLS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills}"
LOCAL="$(dirname "$SKILLS_DIR")/local" SUMS="$(dirname "$SKILLS_DIR")/local/skill-sums"
# mdsum <dir>: one checksum over the names and contents of the .md files in <dir>
mdsum() { (cd "$1" 2>/dev/null && find . -type f -name '*.md' | LC_ALL=C sort | while IFS= read -r f; do printf '%s ' "$f"; cksum < "$f"; done) | cksum; }
# Pinned CLIs, each published at least two weeks before it was picked: skills 1.8.1 (2026-11-11), impeccable 4.8.2 (2026-11-09)
sk='npx -y skills@1.8.1 add'
# -y: without it the CLI asks to proceed once per skill, and with no terminal (and no agent) it exits 0 having installed nothing
T=(-g -a claude-code -y)
# skills 1.8.1 needs Node 22.20 or newer; distro packages are older (Ubuntu 24.04: 18.19)
OLD_NODE=""
node -e 'const [a, b] = process.versions.node.split(".").map(Number); process.exit(a > 22 || (a === 22 && b >= 20) ? 0 : 1)' 2>/dev/null ||
  OLD_NODE=$(node --version 2>/dev/null || echo "not installed")

CATALOG=(
  "archify|diagrams and one-page explainers|$sk https://github.com/tt-a1i/archify --skill archify ${T[*]}"
  "impeccable|frontend design, critique and polish (+ 4 agents, design hook)|npx -y impeccable@4.8.2 install --providers=claude --scope=global"
  "unslop|turn AI-looking UI into a designed interface|$sk heydamir/unslop --skill unslop ${T[*]}"
  "security-audit|Cloudflare's security review workflow|$sk cloudflare/security-audit-skill --skill security-audit ${T[*]}"
  "codebase-design|deep-module design vocabulary (mattpocock)|$sk mattpocock/skills --skill codebase-design ${T[*]}"
  "improve-codebase-architecture|find refactor opportunities (mattpocock)|$sk mattpocock/skills --skill improve-codebase-architecture ${T[*]}"
  "grilling|walk a design decision tree with recommended answers (mattpocock)|$sk mattpocock/skills --skill grilling ${T[*]}"
  "domain-modeling|GLOSSARY.md and ADRs while designing (mattpocock)|$sk mattpocock/skills --skill domain-modeling ${T[*]}"
  "to-tickets|plan to dependency-ordered tickets (mattpocock)|$sk mattpocock/skills --skill to-tickets ${T[*]}"
  "wizard|guided bash scripts for manual steps (mattpocock)|$sk mattpocock/skills --skill wizard ${T[*]}"
  "brainstorming|turn an idea into a design before building (superpowers)|$sk obra/superpowers --skill brainstorming ${T[*]}"
  "writing-plans|multi-step implementation plans (superpowers)|$sk obra/superpowers --skill writing-plans ${T[*]}"
  "subagent-driven-development|run a plan task by task with subagents (superpowers)|$sk obra/superpowers --skill subagent-driven-development ${T[*]}"
  "android-material3-design-system|Material 3 theming for Android|$sk krutikJain/android-agent-skills --skill android-material3-design-system ${T[*]}"
  "android-viewsystem-foundations|XML layouts, Fragments, classic Android UI|$sk krutikJain/android-agent-skills --skill android-viewsystem-foundations ${T[*]}"
)

SELECT="" DRY=0 UPDATE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --update) UPDATE=1; shift ;;
    --select) SELECT="${2:-}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ "$UPDATE" = 1 ] && SELECT="${SELECT:-all}"
if [ -z "$SELECT" ]; then
  i=1
  for row in "${CATALOG[@]}"; do
    IFS='|' read -r name desc _ <<<"$row"
    printf '%3d) %-32s %s\n' "$i" "$name" "$desc"; i=$((i+1))
  done
  # No terminal (update.sh, CI): install nothing nobody picked
  if [ -t 0 ]; then read -rp "Install which skills? [all / none / e.g. 1,2,5] (all): " SELECT; SELECT="${SELECT:-all}"
  else SELECT=none; fi
fi

case "$SELECT" in
  all)  PICK=$(seq 1 ${#CATALOG[@]}) ;;
  none) echo "skipping third-party skills"; exit 0 ;;
  *)    PICK=$(printf '%s' "$SELECT" | tr ', ' '\n\n' | grep -v '^$') ;;
esac

failed=() done_names=() baks=() old_node=()
for n in $PICK; do
  want=$n
  if ! [[ "$n" =~ ^[0-9]+$ ]]; then  # a skill name: look up its row number
    n=0; for i in "${!CATALOG[@]}"; do [ "${CATALOG[$i]%%|*}" = "$want" ] && n=$((i+1)); done
  fi
  if ! [[ "$n" =~ ^[0-9]+$ ]] || [ "$n" -lt 1 ] || [ "$n" -gt ${#CATALOG[@]} ]; then
    echo "invalid choice: $want (expected a skill name or 1-${#CATALOG[@]})" >&2; failed+=("choice $want"); continue
  fi
  IFS='|' read -r name _ cmd <<<"${CATALOG[$((n-1))]}"
  # --update touches only what is installed; a fresh install is the job of plain runs
  if [ "$UPDATE" = 1 ] && [ ! -f "$SKILLS_DIR/$name/SKILL.md" ]; then continue; fi
  if [ "$UPDATE" = 0 ] && [ -f "$SKILLS_DIR/$name/SKILL.md" ]; then echo "ok        $name"; continue; fi
  if [ "$DRY" = 1 ]; then echo "would run $cmd"; continue; fi
  if [ -n "$OLD_NODE" ] && [ "${cmd#"$sk"}" != "$cmd" ]; then old_node+=("$name"); continue; fi
  bak=""
  if [ "$UPDATE" = 1 ]; then
    rec=$(awk -v n="$name" '$1 == n {print $2, $3}' "$SUMS" 2>/dev/null)
    if [ -n "$rec" ] && [ "$rec" != "$(mdsum "$SKILLS_DIR/$name")" ]; then
      echo "kept      $name: you edited it (for upstream's version: move $SKILLS_DIR/$name away, then bash install-skills.sh --select $name)"
      continue
    fi
    if [ -z "$rec" ]; then
      bak="$LOCAL/skill-backups/$name-$(date +%Y%m%d-%H%M%S)"
      mkdir -p "$bak" && cp -R "$SKILLS_DIR/$name/." "$bak/" || { failed+=("skill $name (could not back it up first)"); continue; }
    fi
  fi
  if eval "$cmd" && [ -f "$SKILLS_DIR/$name/SKILL.md" ]; then echo "installed $name"; done_names+=("$name"); baks+=("$bak")
  else failed+=("skill $name"); [ -z "$bak" ] || echo "          your copy of $name from before is in $bak"; fi
done

# frontend-flow runs unslop itself; upstream lets it self-trigger and compete with Impeccable
HM="$SKILLS_DIR/unslop/SKILL.md"
if [ "$DRY" = 0 ] && [ -f "$HM" ] && ! grep -q '^disable-model-invocation:' "$HM"; then
  # awk, not sed -i: GNU and BSD (macOS) sed disagree on -i and on the 0,/re/ address
  awk '!d && /^name:/ {print "disable-model-invocation: true"; d=1} {print}' "$HM" > "$HM.tmp" && mv "$HM.tmp" "$HM" && echo "patched   unslop (user-invoke only)"
fi

# record what this run installed (after the patch above); a backup the reinstall left unchanged is not needed
i=0
while [ "$i" -lt ${#done_names[@]} ]; do
  n="${done_names[$i]}" b="${baks[$i]}" s=$(mdsum "$SKILLS_DIR/${done_names[$i]}")
  mkdir -p "$LOCAL" && { awk -v n="$n" '$1 != n' "$SUMS" 2>/dev/null; echo "$n $s"; } > "$SUMS.tmp" && mv "$SUMS.tmp" "$SUMS"
  if [ -n "$b" ]; then
    if [ "$(mdsum "$b")" = "$s" ]; then rm -rf "$b"; rmdir "$LOCAL/skill-backups" 2>/dev/null
    else echo "          $n changed; your copy from before is in $b (in case you had edited it)"; fi
  fi
  i=$((i + 1))
done

[ ${#old_node[@]} -eq 0 ] || failed+=("${old_node[*]}: the skills installer needs Node 22.20 or newer (yours: $OLD_NODE). Install it (https://nodejs.org/en/download), then rerun bash \"$0\"")
[ ${#failed[@]} -eq 0 ] || { printf 'failed: %s\n' "${failed[@]}" >&2; exit 1; }
