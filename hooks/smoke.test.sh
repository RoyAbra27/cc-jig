#!/usr/bin/env bash
# Run: bash ~/.claude/hooks/smoke.test.sh
# Every hook on a sample input, plus the install-skills frontmatter patch. CI runs this on macOS and Linux.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAIL=0
# Run from inside Orca, its variables would change what the hooks print; a case that needs one sets it itself
for v in $(compgen -e | grep '^ORCA_'); do unset "$v"; done

hook() {
  local want="$1" name="$2" input="$3" got err
  err=$(printf '%s' "$input" | bash "$DIR/$name" 2>&1 >/dev/null)
  got=$?
  if [ "$got" -ne "$want" ] || printf '%s' "$err" | grep -qiE 'command not found|illegal option|invalid option|unknown option'; then
    echo "FAIL $name (want $want, got $got): $err"
    FAIL=1
  fi
}

hook 2 plan-redteam-gate.sh '{"tool_name":"ExitPlanMode","tool_input":{"plan":"# P\n- a"}}'
hook 0 plan-redteam-gate.sh '{"tool_name":"ExitPlanMode","tool_input":{"plan":"# P\nred-team: skip - tiny\n- a"}}'
LONG=$(jq -n --arg p "$(printf '# P\nred-team: skip - tiny\n'; for i in $(seq 1 29); do echo "- step $i"; done)" '{tool_name: "ExitPlanMode", tool_input: {plan: $p}}')
hook 2 plan-redteam-gate.sh "$LONG"
err=$(printf '%s' '{"tool_name":"Write","tool_input":{"file_path":"/x/docs/superpowers/plans/p.md"}}' | bash "$DIR/plan-redteam-gate.sh")
printf '%s' "$err" | grep -q '30 non-blank lines or fewer' || { echo "FAIL plan reminder omits the skip limit: $err"; FAIL=1; }
# A plan written anywhere gets one reminder per file and session, once it is long enough or touches the Claude setup
PG=$(mktemp -d)
steps() { for i in $(seq "$1"); do echo "- step $i"; done; }
plan() { # plan WANT SESSION NAME TEXT: write the file, then the hook as after an Edit; WANT reminders (0 or 1)
  local got; printf '%s\n' "$4" > "$PG/$3"
  got=$(jq -n --arg f "$PG/$3" --arg s "$2" '{hook_event_name:"PostToolUse",session_id:$s,tool_name:"Edit",tool_input:{file_path:$f}}' \
    | HOME="$PG" bash "$DIR/plan-redteam-gate.sh" | grep -c 'run the plan-redteam skill')
  [ "$got" = "$1" ] || { echo "FAIL plan reminder for $3 in session $2 (want $1, got $got): $(printf '%s' "$4" | head -n 2)"; FAIL=1; }
}
plan 1 s1 orca-move-plan.md "$(printf '1. Add a row to hooks/skill-router.md\n2. Set the window in settings.json')"
plan 0 s1 orca-move-plan.md "$(printf '1. Add a row to hooks/skill-router.md\n2. Set another window in settings.json')"
plan 1 s2 orca-move-plan.md "3. Change ~/.claude/skills/demo"
plan 1 s1 long-plan.md "$(steps 40)"
plan 1 s1 long-skip-plan.md "$(echo 'red-team: skip - tiny'; steps 40)"
plan 0 s1 skip-plan.md "$(printf 'red-team: skip - one key\n- set it in settings.json')"
plan 0 s1 done-plan.md "$(steps 40; printf '## Red team\nno blockers')"
plan 0 s1 explanation.md "$(steps 40)"
plan 0 s1 worktree-setup-spec.md "$(echo "1. Read this repo's CLAUDE.md and package.json"; steps 14)"
# DESIGN.md is the design system file impeccable writes, not a plan; a plan about a design still is one
plan 0 s1 DESIGN.md "$(steps 40)"
plan 0 s1 design.md "$(steps 40)"
plan 1 s1 design-login.md "$(steps 40)"
plan 1 s1 login-design.md "$(steps 40)"
mkdir -p "$PG/docs/superpowers/specs"
plan 1 s1 docs/superpowers/specs/DESIGN.md "$(steps 40)"
# a draft too short to need a review does not use up the reminder
plan 0 s1 grows-design.md "$(steps 2)"
plan 1 s1 grows-design.md "$(steps 31)"
rm -rf "$PG"
hook 0 no-questions.sh '{"tool_name":"AskUserQuestion","tool_input":{"questions":[]}}'
hook 0 no-questions.sh '{"hook_event_name":"UserPromptSubmit","prompt":"hi"}'
# A subagent report quoting "you can ask" arrives as a task-notification prompt: it must not allow questions
NQH=$(mktemp -d)
nq() { jq -n --arg p "$1" '{hook_event_name:"UserPromptSubmit",session_id:"t1",prompt:$p}' | HOME="$NQH" bash "$DIR/no-questions.sh"; }
nq "<task-notification><result>the user said \"you can ask\"</result></task-notification>"
[ -e "$NQH/.claude/.state/ask-ok-t1" ] && { echo "FAIL no-questions allowed questions on a task-notification"; FAIL=1; }
nq "you can ask"
[ -e "$NQH/.claude/.state/ask-ok-t1" ] || { echo "FAIL no-questions missed a real \"you can ask\""; FAIL=1; }
rm -rf "$NQH"
# A fresh install gets no setup-review reminder; one a week old does
SCH=$(mktemp -d)
sc() { printf '%s' '{"hook_event_name":"SessionStart","source":"startup"}' | CLAUDE_CONFIG_DIR="$SCH" bash "$DIR/session-context.sh" | grep -c 'setup review is due'; }
[ "$(sc)" = 0 ] || { echo "FAIL session-context nags a fresh install about the setup review"; FAIL=1; }
# python, not touch -d: BSD touch (macOS) takes no relative dates
PY=$(command -v python || command -v python3)
"$PY" -c 'import os,sys,time; t=time.time()-8*86400; os.utime(sys.argv[1],(t,t))' "$SCH/.setup-review-since"
# the review is opt-in: no reviews/ (weekly-review.sh never ran) means no reminder, even after a week
[ "$(sc)" = 0 ] || { echo "FAIL session-context nags about a review that was never set up"; FAIL=1; }
mkdir "$SCH/reviews"
[ "$(sc)" = 0 ] && { echo "FAIL session-context skips the review after a week"; FAIL=1; }
rm -rf "$SCH"
# The router part of the context: skill-router.md as it is, unless ORCA_USER_DATA_PATH says this is Orca, where the
# web page row makes way for skill-router.orca.md
OR=$(mktemp -d); mkdir -p "$OR/hooks" "$OR/cfg"
cp "$DIR/session-context.sh" "$DIR/skill-router.md" "$DIR/costly_loop.py" "$OR/hooks/"
router() { # router ORCA_USER_DATA_PATH HOOKS_DIR ("-" leaves the variable unset)
  printf '%s' '{"hook_event_name":"SessionStart","source":"startup"}' \
    | (unset ORCA_USER_DATA_PATH; [ "$1" = - ] || export ORCA_USER_DATA_PATH="$1"; HOME="$OR/cfg" CLAUDE_CONFIG_DIR="$OR/cfg" bash "$2/session-context.sh") \
    | jq -r '.hookSpecificOutput.additionalContext' | tr -d '\r' | sed -n '/^## Skill and agent router/,$p'
}
SHIPPED=$(cat "$DIR/skill-router.md")
[ "$(grep -c '^| Drive or screenshot a web page' "$DIR/skill-router.md")" = 1 ] \
  || { echo "FAIL skill-router.md needs exactly one row that starts '| Drive or screenshot a web page': session-context.sh drops it inside Orca"; FAIL=1; }
[ "$(router - "$DIR")" = "$SHIPPED" ] || { echo "FAIL session-context outside Orca prints more or less than skill-router.md"; FAIL=1; }
[ "$(router '' "$DIR")" = "$SHIPPED" ] || { echo "FAIL session-context with an empty ORCA_USER_DATA_PATH prints more or less than skill-router.md"; FAIL=1; }
[ "$(router /x "$OR/hooks")" = "$SHIPPED" ] || { echo "FAIL session-context in Orca without skill-router.orca.md does not fall back to skill-router.md"; FAIL=1; }
out=$(router /x "$DIR")
rows=$(printf '%s\n' "$out" | grep '^|')
{ [ "$(printf '%s\n' "$rows" | grep -c .)" -eq $(($(grep -c '^|' "$DIR/skill-router.md") - 1)) ] && ! printf '%s' "$rows" | grep -q 'agent-browser'; } \
  || { echo "FAIL session-context in Orca does not drop exactly the web page row"; FAIL=1; }
ORCA_FILE=$(cat "$DIR/skill-router.orca.md" 2>/dev/null)
{ [ -n "$ORCA_FILE" ] && [[ "$out" == *"$ORCA_FILE" ]]; } || { echo "FAIL session-context in Orca does not end with skill-router.orca.md"; FAIL=1; }
grep -q 'any rule that asks for a `!` block' "$DIR/skill-router.orca.md" || { echo "FAIL skill-router.orca.md does not say it wins over the rules that ask for a \`!\` block"; FAIL=1; }
# Claude Code swaps context over 10,000 characters for a file path and a preview, router included. A busy start (a long
# list of changed files, the weekly review and the trial step due) has to stay under it by listing fewer files
git init -q "$OR/repo"; git -C "$OR/repo" config user.email a@example.com; git -C "$OR/repo" config user.name a
for i in 1 2 3 4 5; do git -C "$OR/repo" commit -q --allow-empty -m "feat(settings): add the panel for account number $i to the page"; done
start() { # start ORCA_USER_DATA_PATH ("-" leaves it unset): the whole context for the repo
  jq -n --arg d "$OR/repo" '{hook_event_name:"SessionStart",source:"startup",cwd:$d}' \
    | (unset ORCA_USER_DATA_PATH; [ "$1" = - ] || export ORCA_USER_DATA_PATH="$1"; HOME="$OR/busy" CLAUDE_CONFIG_DIR="$OR/busy" bash "$DIR/session-context.sh") \
    | jq -r '.hookSpecificOutput.additionalContext' | tr -d '\r'
}
fits() { # fits NAME TEXT ENDING: at most 9,500 characters, and the router and all after it are whole
  local n; n=$(printf '%s' "$2" | jq -Rs length)
  { [ "$n" -le 9500 ] && [[ "$2" == *"$3" ]]; } || { echo "FAIL session-context, $1: $n characters, or a cut router"; FAIL=1; }
}
mkdir "$OR/busy"
for i in $(seq 10 34); do echo x > "$OR/repo/settings-panel-number-$i-for-the-account-page.component.ts"; done
git -C "$OR/repo" add . 2>/dev/null  # line-ending notices on Windows
out=$(start -)
{ [ "$(printf '%s\n' "$out" | grep -c '^    A  settings-panel')" = 20 ] && ! printf '%s' "$out" | grep -q 'more changed files'; } \
  || { echo "FAIL session-context shortened a list that fits"; FAIL=1; }
mkdir "$OR/busy/reviews" "$OR/busy/metrics"; echo '{}' > "$OR/busy/metrics/baseline-2026-11-24.json"; : > "$OR/busy/.setup-review-since"
"$(command -v python || command -v python3)" -c 'import os,sys,time; t=time.time()-8*86400; os.utime(sys.argv[1],(t,t))' "$OR/busy/.setup-review-since"
ROUTERS="$(grep -v '^| Drive or screenshot a web page' "$DIR/skill-router.md")

$ORCA_FILE"
out=$(start /x); fits "busy start in Orca" "$out" "$ROUTERS"
listed=$(printf '%s\n' "$out" | grep -c '^    A  settings-panel'); left=$(printf '%s\n' "$out" | sed -n 's/^    (\([0-9]*\) more changed files.*/\1/p')
{ [ "$listed" -gt 0 ] && [ "$((listed + ${left:-0}))" = 25 ]; } || { echo "FAIL session-context lists $listed of 25 changed files and says ${left:-nothing} left out"; FAIL=1; }
printf '%s' "$out" | grep -q 'When done: touch' || { echo "FAIL session-context cut the weekly review text"; FAIL=1; }
fits "busy start outside Orca" "$(start -)" "$SHIPPED"
# with nothing left to drop from the list, the state before the router gives way, never the router
for i in 1 2 3 4 5; do git -C "$OR/repo" commit -q --allow-empty -m "$(head -c 900 /dev/zero | tr '\0' 'm')"; done
fits "five endless commit subjects" "$(start /x)" "$ROUTERS"
rm -rf "$OR/repo"
find "$OR" -type f -delete; find "$OR" -depth -type d -exec rmdir {} \;
hook 0 lint-on-save.sh '{"tool_name":"Edit","tool_input":{"file_path":"/tmp/x.md"}}'
# A prompt file edit in a config repo runs that repo's text checks and returns failures as context, exit 0
LS=$(mktemp -d); mkdir -p "$LS/hooks" "$LS/scripts"
cp "$DIR/text_check.py" "$DIR/guard.sh" "$LS/hooks/"; : > "$LS/.gitignore"; : > "$LS/README.md"; : > "$LS/scripts/install-skills.sh"
head -c 20000 /dev/zero | tr '\0' 'a' > "$LS/CLAUDE.md"
out=$(jq -n --arg f "$LS/CLAUDE.md" '{tool_name: "Edit", tool_input: {file_path: $f}}' | bash "$DIR/lint-on-save.sh"); rc=$?
{ [ "$rc" -eq 0 ] && printf '%s' "$out" | jq -e '.hookSpecificOutput.additionalContext | test("CLAUDE_MD_MAX")' >/dev/null; } || { echo "FAIL lint-on-save did not report the text check (exit $rc): $out"; FAIL=1; }
printf '`gone-skill`\n' > "$LS/hooks/skill-router.orca.md"
out=$(jq -n --arg f "$LS/hooks/skill-router.orca.md" '{tool_name: "Edit", tool_input: {file_path: $f}}' | bash "$DIR/lint-on-save.sh")
printf '%s' "$out" | grep -q 'skill-router.orca.md names' || { echo "FAIL lint-on-save does not check skill-router.orca.md: $out"; FAIL=1; }
find "$LS" -type f -delete; find "$LS" -depth -type d -exec rmdir {} \;
hook 0 session-context.sh '{"hook_event_name":"SessionStart","source":"startup"}'

# settings.json: repo hooks run through bash (file mode is irrelevant), and every repo hook
# command plus the status line starts on this OS (not 126/127) when run verbatim.
# settings.json as cc-jig ships it: update.sh runs this on users' machines, where the working file also
# holds their own hooks, which these checks must neither judge nor run
CLT=$(mktemp -d)
S="$CLT/settings.json"
git -C "$DIR/.." show '@{u}:settings.json' > "$S" 2>/dev/null || git -C "$DIR/.." show HEAD:settings.json > "$S" 2>/dev/null \
  || cp "$DIR/../settings.json" "$S"
export CL_STATE="$CLT/state" CL_LOG="$CLT/log.jsonl" CL_DURATIONS="$CLT/dur"
while IFS= read -r cmd; do
  case "$cmd" in *skills/impeccable*) continue ;; esac
  case "$cmd" in
    */hooks/*.sh*)
      case "$cmd" in *'bash "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/hooks/'*) ;; *) echo "FAIL settings hook not run via bash from the config dir: $cmd"; FAIL=1 ;; esac ;;
  esac
  printf '{}' | CLAUDE_CONFIG_DIR="$DIR/.." sh -c "$cmd" >/dev/null 2>&1
  rc=$?
  if [ "$rc" -eq 126 ] || [ "$rc" -eq 127 ]; then echo "FAIL settings command cannot start (exit $rc): $cmd"; FAIL=1; fi
  # `MSYS_NO_PATHCONV=1 claude -p "/cmd"` passes the variable to hooks: Python then gets an unconverted /c/... path and
  # exits 2, which blocks the tool call or the compaction. The wrapper unsets it.
  case "$cmd" in *.py*)
    printf '{}' | MSYS_NO_PATHCONV=1 CLAUDE_CONFIG_DIR="$DIR/.." sh -c "$cmd" >/dev/null 2>&1
    rc=$?
    [ "$rc" -ne 2 ] || { echo "FAIL python hook exits 2 under MSYS_NO_PATHCONV=1 (unset it in the wrapper): $cmd"; FAIL=1; } ;;
  esac
done < <(jq -r '(.hooks[][].hooks[].command), .statusLine.command' "$S")
# Hook commands follow CLAUDE_CONFIG_DIR; only ccline keeps $HOME/.claude (its npm postinstall writes there)
grep -n '\$HOME/\.claude/' "$S" | grep -v 'ccline/ccline' | sed 's/^/FAIL settings.json hard-codes $HOME\/.claude: /' | grep . && FAIL=1
cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$S")
printf '%s' '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | HOME=/nonexistent CLAUDE_CONFIG_DIR="$DIR/.." sh -c "$cmd" >/dev/null 2>&1 \
  || { echo "FAIL guard command does not run from CLAUDE_CONFIG_DIR"; FAIL=1; }

# costly_loop command with no python on PATH exits 0 quietly
mkdir -p "$CLT/bin"
printf '#!%s\nexec %s "$@"\n' "$BASH" "$BASH" > "$CLT/bin/bash"; chmod +x "$CLT/bin/bash"
cmd=$(jq -r '[.hooks[][].hooks[].command | select(test("costly_loop"))][0]' "$S")
err=$(printf '{}' | PATH="$CLT/bin" "$BASH" -c "$cmd" 2>&1 >/dev/null); rc=$?
if [ "$rc" -ne 0 ] || [ -n "$err" ]; then echo "FAIL costly_loop without python (exit $rc): $err"; FAIL=1; fi
unset CL_STATE CL_LOG CL_DURATIONS

# loop-metrics stamps its report with the code that produced it (no transcripts: exit 1 is fine)
PY=$(command -v python || command -v python3)
HOME="$CLT" USERPROFILE="$CLT" "$PY" "$DIR/../scripts/loop-metrics.py" --since 2026-11-24 --until 2026-11-24 --out "$CLT/r.json" >/dev/null 2>&1
jq -e '.script.gate_version and (.script | has("head") and has("argv"))' "$CLT/r.json" >/dev/null 2>&1 \
  || { echo "FAIL loop-metrics report has no script stamp"; FAIL=1; }
find "$CLT" -type f -delete; find "$CLT" -depth -type d -exec rmdir {} \;

# Third-party CLIs run at a pinned version, never @latest or unversioned
grep -nE '@latest|npx -y [a-z@/-]+ ' "$DIR/../scripts/install-skills.sh" | grep -vE 'npx -y [a-z@/-]+@[0-9]' | sed 's/^/FAIL unpinned CLI in install-skills.sh: /' | grep . && FAIL=1

# install-skills.sh marks unslop user-invoke-only without touching the rest of the file, once
T=$(mktemp -d)
mkdir -p "$T/unslop"
printf -- '---\nname: unslop\ndescription: x\n---\nbody name: stays\n' > "$T/unslop/SKILL.md"
# --select 3 is unslop; its SKILL.md already exists, so nothing installs and only the patch runs (twice)
SKILLS_DIR="$T" bash "$DIR/../scripts/install-skills.sh" --select 3 >/dev/null 2>&1
SKILLS_DIR="$T" bash "$DIR/../scripts/install-skills.sh" --select 3 >/dev/null 2>&1
if [ "$(sed -n 2p "$T/unslop/SKILL.md")" != "disable-model-invocation: true" ] \
   || [ "$(grep -c '^disable-model-invocation:' "$T/unslop/SKILL.md")" -ne 1 ] \
   || [ "$(grep -c '^name: unslop$' "$T/unslop/SKILL.md")" -ne 1 ] \
   || ! grep -q '^body name: stays$' "$T/unslop/SKILL.md"; then
  echo "FAIL install-skills.sh frontmatter patch:"; cat "$T/unslop/SKILL.md"; FAIL=1
fi
find "$T" -type f -delete; find "$T" -depth -type d -exec rmdir {} \;

# rule-hits.py: each hit kind counts once; a subagent transcript and a skill-less row never count
R=$(mktemp -d); mkdir -p "$R/hooks" "$R/projects/p/subagents"
printf '| Situation | Reach for |\n|---|---|\n| a | `alpha` |\n| b | `beta` |\n| c | `gamma` |\n| d | `delta` |\n| e | `chrome-x` |\n| f | `zeta` |\n| g | the Monitor tool |\n' > "$R/hooks/skill-router.md"
{
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"plug:alpha"}}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"subagent_type":"beta"}}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Using gamma to check it"}]}}'
  printf '%s\n' '{"type":"user","message":{"content":"<command-name>/delta</command-name>"}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__chrome-x__navigate","input":{}}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"subagent_type":"builder","isolation":"worktree","prompt":"x"}}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"subagent_type":"builder","prompt":"x"}}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"prompt":"x"}}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"subagent_type":"general-purpose","model":"sonnet","prompt":"x"}}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"subagent_type":"builder","prompt":"Do not create a worktree"}}]}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"subagent_type":"general-purpose","prompt":"x"}}]}}'
  printf '%s\n' 'not json "assistant"'
} > "$R/projects/p/s.jsonl"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"zeta"}}]}}' > "$R/projects/p/subagents/s.jsonl"
# Windows ships a python3 Store stub that runs nothing; take the first interpreter that executes
PY=; for c in python3 python; do "$c" -c '' 2>/dev/null && { PY=$c; break; }; done
OUT=$(HOME="$R" CLAUDE_CONFIG_DIR="$R" "$PY" "$DIR/../scripts/rule-hits.py" 30)
for want in '| a | alpha | 1 |' '| b | beta | 1 |' '| c | gamma | 1 |' '| d | delta | 1 |' '| e | chrome-x | 1 |' '| f | zeta | 0 |' '| g |  | n/a (names no skill) |' 'isolated writers: 1 of 3' 'general-purpose calls with no model: 1' 'calls with no subagent_type: 1'; do
  printf '%s' "$OUT" | grep -qF -- "$want" || { echo "FAIL rule-hits.py missing: $want"; printf '%s\n' "$OUT"; FAIL=1; }
done
printf '%s' "$OUT" | grep -qF 'shape notes' && { echo "FAIL rule-hits.py still counts shape notes"; FAIL=1; }
find "$R" -type f -delete; find "$R" -depth -type d -exec rmdir {} \;

# install-skills.sh --select takes a skill name as well as a number
out=$(SKILLS_DIR="$(mktemp -d)" bash "$DIR/../scripts/install-skills.sh" --select brainstorming --dry-run 2>&1)
[ "$(printf '%s\n' "$out" | grep -c '^would run ')" = 1 ] && printf '%s' "$out" | grep -q -- '--skill brainstorming ' \
  || { echo "FAIL install-skills.sh --select brainstorming: $out"; FAIL=1; }

# install-skills.sh --update keeps a skill you edited, and backs up one it has no record of
SK=$(mktemp -d); mkdir -p "$SK/bin" "$SK/cfg/skills"
# a stub npx: writes the --skill it is given with $STUB_BODY, as `skills add` would. Like the real CLI with no
# terminal, without its own -y (after `add`; the first -y is npx's) it asks to proceed and exits 0 having installed nothing
cat > "$SK/bin/npx" <<'SH'
#!/usr/bin/env bash
a=0 y=0; while [ $# -gt 0 ]; do case "$1" in add) a=1 ;; --skill) n=$2 ;; -y) [ "$a" = 1 ] && y=1 ;; esac; shift; done
[ "$y" = 1 ] && [ -z "${STUB_NOOP:-}" ] || exit 0
mkdir -p "$SKILLS_DIR/$n" && printf '%s\n' "$STUB_BODY" > "$SKILLS_DIR/$n/SKILL.md"
SH
chmod +x "$SK/bin/npx"
# a stub node for the version check (CI runners ship older ones); STUB_OLD_NODE=1 makes it too old. A script
# (skill-edited.mjs) goes to the real node, which reads the lock file in $SK/state, not yours
NODE=$(command -v node)
printf '#!/usr/bin/env bash\n[ "$1" = --version ] && { echo v18.19.1; exit 0; }\ncase "$1" in *.mjs) exec "%s" "$@" ;; esac\n[ "${STUB_OLD_NODE:-}" != 1 ]\n' "$NODE" > "$SK/bin/node"; chmod +x "$SK/bin/node"
isk() { STUB_BODY="$1" SKILLS_DIR="$SK/cfg/skills" XDG_STATE_HOME="$SK/state" GITHUB_TOKEN="${TK:-}" GH_TOKEN= PATH="$SK/bin:$PATH" bash "$DIR/../scripts/install-skills.sh" --select grilling ${2:+"$2"} 2>&1; }
body() { cat "$SK/cfg/skills/grilling/SKILL.md"; }
isk v1 >/dev/null; isk v2 --update >/dev/null
[ "$(body)" = v2 ] || { echo "FAIL install-skills.sh --update did not update an unedited skill: $(body)"; FAIL=1; }
printf 'mine\n' > "$SK/cfg/skills/grilling/SKILL.md"
out=$(isk v3 --update)
{ [ "$(body)" = mine ] && printf '%s' "$out" | grep -q '^kept      grilling: you edited it'; } || { echo "FAIL install-skills.sh --update overwrote an edited skill: $(body) / $out"; FAIL=1; }
rm "$SK/cfg/local/skill-sums"
out=$(isk v4 --update)
b=$(find "$SK/cfg/local/skill-backups" -name SKILL.md 2>/dev/null)
{ [ "$(body)" = v4 ] && [ -n "$b" ] && [ "$(cat "$b")" = mine ] && printf '%s' "$out" | grep -q 'your copy from before is in'; } \
  || { echo "FAIL install-skills.sh --update with no record: no backup of the old copy: $(body) / $b / $out"; FAIL=1; }
find "$SK/cfg/local/skill-backups" -type f -delete; find "$SK/cfg/local/skill-backups" -depth -type d -exec rmdir {} \;
rm "$SK/cfg/local/skill-sums"; isk v4 --update >/dev/null
[ -e "$SK/cfg/local/skill-backups" ] && { echo "FAIL install-skills.sh kept a backup the reinstall did not change"; FAIL=1; }
# no record, but the skills CLI's lock file says what it installed: as its own sha256 of the files (computed here
# from its formula: path NUL length NUL content) or as a GitHub tree, listed by a local stand-in for the API
lock() { mkdir -p "$SK/state/skills"; printf '{"version":3,"skills":{"grilling":{"sourceType":"github","source":"o/r","skillFolderHash":"%s"}}}' "$1" > "$SK/state/skills/.skill-lock.json"; }
sha() { printf 'SKILL.md\0%s\0%s\n' $(( ${#1} + 1 )) "$1" | { sha256sum || shasum -a 256; } 2>/dev/null | awk '{print $1}'; }
rm "$SK/cfg/local/skill-sums"; lock "$(sha v4)"; out=$(isk v5 --update)
{ [ "$(body)" = v5 ] && [ ! -e "$SK/cfg/local/skill-backups" ]; } || { echo "FAIL install-skills.sh --update, no record, lock says untouched: not updated, or backed up: $(body) / $out"; FAIL=1; }
rm "$SK/cfg/local/skill-sums"; printf 'mine\n' > "$SK/cfg/skills/grilling/SKILL.md"; lock "$(sha v5)"; out=$(isk v6 --update)
{ [ "$(body)" = mine ] && printf '%s' "$out" | grep -q '^kept      grilling: you edited it'; } || { echo "FAIL install-skills.sh --update, no record, lock says edited: $(body) / $out"; FAIL=1; }
printf '{"tree":[{"path":"SKILL.md","type":"blob","sha":"%s"}]}' "$(printf 'v5\n' | git hash-object --stdin)" > "$SK/tree.json"
# The stand-in logs each Authorization header, refuses any token (401) as GitHub refuses an expired one, and with
# $SK/limit answers as GitHub does when the hourly limit is used up
"$NODE" -e 'const f=require("fs"),d=process.argv.at(-1);require("http").createServer((q,r)=>{f.appendFileSync(d+"/auth",(q.headers.authorization||"-")+"\n");if(f.existsSync(d+"/limit")){r.writeHead(403,{"x-ratelimit-remaining":"0","x-ratelimit-reset":"1797330657"});return r.end("{}")}if(q.headers.authorization){r.writeHead(401);return r.end("{}")}r.setHeader("content-type","application/json");r.end(f.readFileSync(d+"/tree.json"))}).listen(0,"127.0.0.1",function(){f.writeFileSync(d+"/port",String(this.address().port))})' "$SK" & srv=$!
for _ in $(seq 50); do [ -s "$SK/port" ] && break; sleep 0.1; done
lock 0123456789abcdef0123456789abcdef01234567
out=$(GITHUB_API_URL="http://127.0.0.1:$(cat "$SK/port")" isk v6 --update)
{ [ "$(body)" = mine ] && printf '%s' "$out" | grep -q '^kept      grilling: you edited it'; } || { echo "FAIL install-skills.sh --update, no record, GitHub tree says edited: $(body) / $out"; FAIL=1; }
printf 'v5\n' > "$SK/cfg/skills/grilling/SKILL.md"; out=$(TK=stale GITHUB_API_URL="http://127.0.0.1:$(cat "$SK/port")" isk v6 --update)
{ [ "$(body)" = v6 ] && [ ! -e "$SK/cfg/local/skill-backups" ]; } || { echo "FAIL install-skills.sh --update, no record, GitHub tree says untouched: $(body) / $out"; FAIL=1; }
[ "$(cat "$SK/auth")" = "$(printf -- '-\nBearer stale\n-')" ] || { echo "FAIL skill-edited.mjs: token not sent, or not dropped after a 401: $(cat "$SK/auth")"; FAIL=1; }
rm "$SK/cfg/local/skill-sums"; : > "$SK/limit"; out=$(GITHUB_API_URL="http://127.0.0.1:$(cat "$SK/port")" isk v7 --update)
{ [ "$(body)" = v6 ] && printf '%s' "$out" | grep -q "^kept      grilling: could not check it for your edits (GitHub's hourly limit for requests without a token is used up until [0-9][0-9]:[0-9][0-9]; gh auth login raises it)"; } \
  || { echo "FAIL install-skills.sh --update, no record, GitHub hourly limit used up: not kept, or no reset time: $(body) / $out"; FAIL=1; }
kill "$srv"
rm -f "$SK/cfg/local/skill-sums"; out=$(GITHUB_API_URL=http://127.0.0.1:9 isk v7 --update)
{ [ "$(body)" = v6 ] && printf '%s' "$out" | grep -q '^kept      grilling: could not check it for your edits (GitHub could not be reached)'; } \
  || { echo "FAIL install-skills.sh --update, no record, GitHub unreachable: not kept: $(body) / $out"; FAIL=1; }
rm -r "$SK/state"
# a Node too old for the skills installer: one line that says so, and the installer is not run
rm -r "$SK/cfg/skills/grilling"
out=$(STUB_OLD_NODE=1 isk v5); rc=$?
{ [ "$rc" -ne 0 ] && [ ! -e "$SK/cfg/skills/grilling" ] && printf '%s' "$out" | grep -q 'grilling: the skills installer needs Node 22.20 or newer (yours: v18.19.1)'; } \
  || { echo "FAIL install-skills.sh with an old Node: rc $rc / $out"; FAIL=1; }
# an installer that exits 0 without installing anything is a failure, not "installed"
out=$(STUB_NOOP=1 isk v6); rc=$?
{ [ "$rc" -ne 0 ] && ! printf '%s' "$out" | grep -q '^installed' && printf '%s' "$out" | grep -q 'failed: skill grilling'; } \
  || { echo "FAIL install-skills.sh reported a skill the installer did not install: rc $rc / $out"; FAIL=1; }
find "$SK" -type f -delete; find "$SK" -depth -type d -exec rmdir {} \;

# impeccable: the pinned bundle and engine arrive in ranges, are checked, and reach the installer and the launcher's
# path; a bundle that fails its check falls back to the plain installer, an engine that fails is left out
IT=$(mktemp -d); mkdir -p "$IT/bin" "$IT/files"
sum() { { sha256sum "$1" || shasum -a 256 "$1"; } 2>/dev/null | awk '{print $1}'; }
# a stub curl serving $STUB_FILES/<url basename>: content-length for -I, the bytes of -r a-b into -o
cat > "$IT/bin/curl" <<'SH'
#!/usr/bin/env bash
h=0 r="" o="" u=""
while [ $# -gt 0 ]; do case "$1" in -[a-zA-Z]*I*) h=1 ;; -r) r=$2; shift ;; -o) o=$2; shift ;; --connect-timeout|-m) shift ;; *://*) u=$1 ;; esac; shift; done
f="$STUB_FILES/${u##*/}"; [ -f "$f" ] || exit 22; n=$(wc -c < "$f" | tr -d ' ')
[ "$h" = 0 ] || { printf 'HTTP/1.1 200 OK\r\ncontent-length: %s\r\n\r\n' "$n"; exit 0; }
s=${r%-*} e=${r#*-}; [ "$e" -lt "$n" ] || e=$((n - 1))
tail -c +$((s + 1)) "$f" | head -c $((e - s + 1)) > "$o"
SH
# a stub npx: like impeccable's installer it replaces the skill dir; it uses the bundle it is handed (or "plain")
cat > "$IT/bin/npx" <<'SH'
#!/usr/bin/env bash
d="$SKILLS_DIR/impeccable"; [ -n "${STUB_KEEP:-}" ] && [ -f "$d/SKILL.md" ] && exit 0  # "already up to date"
rm -rf "$d"; mkdir -p "$d/scripts"
if [ -n "${IMPECCABLE_BUNDLE_PATH:-}" ]; then cmp -s "$IMPECCABLE_BUNDLE_PATH" "$STUB_FILES/universal.zip" || exit 1; echo bundle > "$d/SKILL.md"
else echo plain > "$d/SKILL.md"; fi
echo 9.9.9 > "$d/scripts/VERSION"; printf '9.9.9 impeccable-linux-x64 %s\r\n' "$STUB_ENGINE_SUM" > "$d/scripts/engine-checksums.txt"
[ -z "${IMPECCABLE_DOWNLOAD_BASE:-}" ] || echo "Could not download the impeccable engine v9.9.9 for linux-x64"
SH
printf '#!/usr/bin/env bash\n[ "$1" = -m ] && echo x86_64 || echo Linux\n' > "$IT/bin/uname"
chmod +x "$IT/bin/curl" "$IT/bin/npx" "$IT/bin/uname"
head -c 70000 /dev/urandom > "$IT/files/universal.zip"
{ printf '#!/bin/sh\necho impeccable-engine 9.9.9\nexit 0\n'; head -c 50000 /dev/urandom; } > "$IT/files/impeccable-linux-x64"
sed "s/IMP_SUM=[0-9a-f]\{64\}/IMP_SUM=$(sum "$IT/files/universal.zip")/" "$DIR/../scripts/install-skills.sh" > "$IT/isk.sh"
imp() { [ -n "${3:-}" ] || rm -rf "$IT/skills"; STUB_FILES="$IT/files" STUB_ENGINE_SUM="$1" SKILLS_DIR="$IT/skills" PATH="$IT/bin:$PATH" bash "$2" --select impeccable ${3:+"$3"} 2>&1; }
E="$IT/skills/impeccable/scripts/bin/linux-x64/impeccable"
out=$(imp "$(sum "$IT/files/impeccable-linux-x64")" "$IT/isk.sh"); rc=$?
{ [ "$rc" -eq 0 ] && [ "$(cat "$IT/skills/impeccable/SKILL.md")" = bundle ] && cmp -s "$E" "$IT/files/impeccable-linux-x64" \
  && [ "$("$E" engine-probe)" = "impeccable-engine 9.9.9" ] && printf '%s' "$out" | grep -q '^installed impeccable' \
  && ! printf '%s' "$out" | grep -qE 'Could not download|failed'; } || { echo "FAIL install-skills.sh impeccable fast path: rc $rc / $out"; FAIL=1; }
# an update the installer finds up to date keeps the engine in place without fetching it again (nothing to fetch here)
mv "$IT/files/impeccable-linux-x64" "$IT/engine"
out=$(STUB_KEEP=1 imp "$(sum "$IT/engine")" "$IT/isk.sh" --update); rc=$?
{ [ "$rc" -eq 0 ] && cmp -s "$E" "$IT/engine" && ! printf '%s' "$out" | grep -q 'engine downloads'; } \
  || { echo "FAIL install-skills.sh impeccable update fetched an engine already in place: rc $rc / $out"; FAIL=1; }
mv "$IT/engine" "$IT/files/impeccable-linux-x64"
out=$(imp "$(sum "$IT/files/impeccable-linux-x64")" "$DIR/../scripts/install-skills.sh"); rc=$?
{ [ "$rc" -eq 0 ] && [ "$(cat "$IT/skills/impeccable/SKILL.md")" = plain ] && printf '%s' "$out" | grep -q 'fast download failed'; } \
  || { echo "FAIL install-skills.sh impeccable with a bundle that fails its checksum: rc $rc / $out"; FAIL=1; }
out=$(imp 0000 "$IT/isk.sh"); rc=$?
{ [ "$rc" -eq 0 ] && [ ! -e "$E" ] && printf '%s' "$out" | grep -q 'engine downloads the first time it runs'; } \
  || { echo "FAIL install-skills.sh impeccable placed an engine that fails its checksum: rc $rc / $out"; FAIL=1; }
rm -rf "$IT"

# weekly-review.sh --data on a config dir whose repos.txt lists no repo, then one product repo and fix subjects
WR=$(mktemp -d); mkdir -p "$WR/hooks" "$WR/scripts" "$WR/skills/s" "$WR/local" "$WR/projects/C--my-repo-app" "$WR/my_fix_repo"
cp "$DIR/../scripts/weekly-review.sh" "$DIR/../scripts/corrections.py" "$WR/scripts/"; printf '{"enabledPlugins":{}}' > "$WR/settings.json"; printf '{}' > "$WR/.claude.json"
: > "$WR/CLAUDE.md"; : > "$WR/hooks/skill-router.md"; : > "$WR/scripts/trials.tsv"; printf '{}\n' > "$WR/projects/C--my-repo-app/s.jsonl"
printf '# nothing yet\n' > "$WR/local/repos.txt"
wr() { HOME="$WR" CLAUDE_CONFIG_DIR="$WR" bash "$WR/scripts/weekly-review.sh" --data 2>&1; }
out=$(wr); rc=$?
{ [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'Where the work went' && printf '%s' "$out" | grep -q 'got wrong: raw signals (1 sessions'; } || { echo "FAIL weekly-review.sh with a comments-only repos.txt (exit $rc): $out"; FAIL=1; }
git init -q "$WR/my_fix_repo" && git -C "$WR/my_fix_repo" config user.email a@example.com && git -C "$WR/my_fix_repo" config user.name a
for m in "feat: a" "Fix: b" "fixture: c"; do git -C "$WR/my_fix_repo" commit -q --allow-empty -m "$m" -m "fix: body line"; done
printf '%s\nC:\\my_repo\n' "$WR/my_fix_repo" > "$WR/local/repos.txt"
out=$(wr)
printf '%s\n' "$out" | grep -q 'my_fix_repo.3.1.33%' || { echo "FAIL weekly-review.sh counts a fix by body line or prefix: $out"; FAIL=1; }
printf '%s\n' "$out" | grep -q '^product.1.' || { echo "FAIL weekly-review.sh did not map C:\\my_repo to its project dir: $out"; FAIL=1; }
find "$WR" -type f -delete 2>/dev/null; find "$WR" -depth -type d -exec rmdir {} \; 2>/dev/null

# fix-mining export and tally on a throwaway repo (the check builds its own temp repo)
bash "$DIR/../scripts/fix-mining/selfcheck.sh" || FAIL=1

# ab-setup.sh --dry-run: one-run verdict, own temp folder only, pilot runs every task, errored rows stay out of the median
AB=$(mktemp -d); mkdir "$AB/cfg"
ab() { AB_ROOT="$AB/root" CLAUDE_CONFIG_DIR="$AB/cfg" bash "$DIR/../scripts/ab-setup.sh" --dry-run "$@" 2>/dev/null; }
mkdir "$AB/root"
out=$(ab --runs 1 --tasks "bug" --no-pilot)
printf '%s' "$out" | grep -q 'no spread (1 run)' && ! printf '%s' "$out" | grep -q 'gap outside' || { echo "FAIL ab-setup.sh --runs 1 verdict: $out"; FAIL=1; }
[ -z "$(find "$AB/cfg" "$AB/root" -mindepth 1)" ] || { echo "FAIL ab-setup.sh --dry-run left files: $(find "$AB/cfg" "$AB/root" -mindepth 1)"; FAIL=1; }
m1=$(printf '%s' "$out" | grep '^mapping:'); m2=$(ab --runs 1 --tasks "bug" --no-pilot | grep '^mapping:')
[ -n "$m1" ] && [ "$m1" != "$m2" ] || { echo "FAIL ab-setup.sh two runs share one map file: $m1 / $m2"; FAIL=1; }
out=$(ab --runs 1 --tasks "bait bug"); rc=$?
{ [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'pilot ok'; } || { echo "FAIL ab-setup.sh pilot stopped though vanilla failed a task (exit $rc): $out"; FAIL=1; }
AB_STUB_PASS="vanilla:1" ab --runs 1 --tasks "bait bug" >/dev/null; [ $? -eq 3 ] || { echo "FAIL ab-setup.sh pilot did not exit 3 when vanilla passes every task"; FAIL=1; }
out=$(AB_STUB_ERR="full:bug full:feature" ab --runs 1 --tasks "bug feature refactor" --no-pilot)
printf '%s' "$out" | grep -q '^full: .*errored 2.*median tokens 150,' || { echo "FAIL ab-setup.sh errored rows enter the token median: $out"; FAIL=1; }
grep -q 'ab-vanilla' "$DIR/../scripts/ab-setup.sh" && { echo "FAIL ab-setup.sh names the vanilla config folder after its arm"; FAIL=1; }
find "$AB" -type f -delete 2>/dev/null; find "$AB" -depth -type d -exec rmdir {} \; 2>/dev/null

[ "$FAIL" -eq 0 ] && echo "smoke: all cases pass"
exit "$FAIL"
