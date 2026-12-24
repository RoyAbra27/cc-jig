#!/usr/bin/env bash
# PreToolUse(Edit|Write|Bash|PowerShell|Read|Grep): hard guard. Exits 2 to BLOCK (stderr = reason
# shown to Claude). Fires before permission-mode checks, so it holds even under
# bypassPermissions. Keep patterns narrow; this is a firewall, not a linter.
# Speed (2026-12-07): process start dominates on Windows, so the hot path starts one jq and nothing else:
# every field comes out of a single jq call and the pattern checks are bash builtins (m/mi below).
# Only the commit (a Bash commit, or a shell script written with one), CLAUDE.md-size and background-push paths
# still start processes (git, awk, wc, grep).
command -v jq >/dev/null || { echo "Blocked by guard hook: jq is not installed, so the guard can't inspect tool calls. Install jq (winget install jqlang.jq / brew install jq / apt install jq)." >&2; exit 2; }
# Added 2026-11-25 (audit M21): input jq can't read, or without a tool name, fails closed (OK stays unset).
# @sh quotes every value, so eval only assigns; a non-object tool_input reads as empty fields.
OK=
eval "$(jq -r --arg q "'" 'if .tool_name then ((.tool_input | objects) // {}) as $i | (if .tool_name == "Bash" or .tool_name == "PowerShell" then ($i.command // "" | tostring | gsub("\\$" + $q + "([^" + $q + "\\\\\n]|\\\\.)*" + $q + "|" + $q + "[^" + $q + "\n]*" + $q + "|\"([^\"\\\\\n]|\\\\.)*\"|\\\\(?<c>.)"; .c // "") | sub("\n+\\z";"")) else "" end) as $u | @sh "OK=1 AGENT=\(.agent_id // "" | tostring) TOOL=\(.tool_name | tostring) UNQUOTED=\($u) JOINED=\($u | gsub("\n";";") | gsub("[0-9]?>&[0-9]";"")) CMD=\($i.command // "" | tostring) NEW=\($i.content // $i.new_string // "" | tostring) FILE=\($i.file_path // (if $i.output_mode == "content" then "\($i.path // "")/\($i.glob // "")" else "" end) | tostring) OLD=\($i.old_string // "" | tostring)" else empty end' 2>/dev/null)"
[ "$OK" = 1 ] || { echo "Blocked by guard hook: unreadable hook input (not JSON, or no tool_name)." >&2; exit 2; }
# $(...) used to drop trailing newlines from each value; keep that.
CMD=${CMD%"${CMD##*[!$'\n']}"}; NEW=${NEW%"${NEW##*[!$'\n']}"}; FILE=${FILE%"${FILE##*[!$'\n']}"}; OLD=${OLD%"${OLD##*[!$'\n']}"}

# m RE TEXT [PRE]: grep -qE over each line of TEXT (^ and $ anchor per line, as grep does). mi: grep -qiE.
# PRE is a cheap regex naming a token every match of RE contains: a text or line without it skips the big regex,
# so a command of thousands of lines costs one small match per line instead of one large regcomp.
m() {
  local l
  [[ -z $3 || $2 =~ $3 ]] || return 1
  if [[ $2 != *$'\n'* ]]; then [[ $2 =~ $1 ]]; return; fi
  while IFS= read -r l || [ -n "$l" ]; do [[ -z $3 || $l =~ $3 ]] && [[ $l =~ $1 ]] && return 0; done <<<"$2"
  return 1
}
mi() { local r; shopt -s nocasematch; m "$@"; r=$?; shopt -u nocasematch; return $r; }
# bn PATH: basename into BN. bytes TEXT: byte count (not characters) into BYTES.
bn() { BN=$1; while [[ $BN == ?*/ ]]; do BN=${BN%/}; done; BN=${BN##*/}; }
bytes() { local LC_ALL=C; BYTES=${#1}; }
# subjects MODE TEXT [WHOLE]: the subject of each commit in TEXT, one per line. A commit is `git ... commit` at a line start
# or after &&, ; or | outside quotes. Read: the first line of a heredoc the commit reads (-F -, -m "$(cat <<X", or
# `<<X ... | git commit -F -`); its first -m string, except in MODE file without a Claude-Session trailer (test
# fixtures commit with -m init; WHOLE, default TEXT, is searched for it). With the trailer, another heredoc whose body has no commit is a message written for
# -F <file>, so its first line counts too; a body that has one is a script, scanned one level deep.
subjects() {
  local tr=; [[ ${3-$2} == *Claude-Session* ]] && tr=1
  printf '%s\n' "$2" | awk -v mode="$1" -v tr="$tr" '
    BEGIN { SQ = "'\''"; C = "git[[:space:]]+([^;&|]*[[:space:]])?commit([[:space:]]|$)"; AT = "^[[:space:]]*" C
            AFTER = "(&&|;|[|])[[:space:]]*" C; FROMSTDIN = "[[:space:]](-[a-zA-Z]*F|--file)[[:space:]=]*-([[:space:]<]|$)"
            CATM = "[[:space:]](-[a-zA-Z]*m|--message)[[:space:]=]*\"?[$][(]cat[[:space:]]*<<"
            MSG = "[[:space:]](-[a-zA-Z]*m|--message)[[:space:]=]*"; OPEN = "<<-?[[:space:]]*[^<[:space:]]" }
    # mask S: S with quoted text replaced by _ (same length), so separators and flags inside quotes are not read
    function mask(s,   i, n, c, q, o) {
      n = length(s); o = ""; q = ""
      for (i = 1; i <= n; i++) { c = substr(s, i, 1)
        if (q == "") { o = o c; if (c == "\\") { o = o substr(s, i + 1, 1); i++ } else if (c == "\"" || c == SQ) q = c }
        else if (c == q) { o = o c; q = "" }
        else if (q == "\"" && c == "\\") { o = o "_" (i < n ? "_" : ""); i++ }
        else o = o "_" }
      return o }
    # scan L M: print the -m subject of each commit on line L (M = mask(L)); FOUND: a commit, READS: one reads a heredoc
    function scan(L, M,   from, re, c, own, s, q, e) {
      FOUND = 0; READS = 0; from = 1; re = (M ~ AT) ? AT : AFTER
      while (match(substr(M, from), re)) {
        FOUND = 1; re = AFTER; c = from + RSTART + RLENGTH - 2
        own = substr(M, c); if (match(own, /&&|;|[|]/)) own = substr(own, 1, RSTART - 1)
        from = c + length(own)
        if ((own ~ FROMSTDIN && M ~ /<</) || substr(L, c, length(own)) ~ CATM) { READS = 1; continue }
        if ((mode == "file" && !tr) || !match(own, MSG)) continue
        s = substr(L, c + RSTART + RLENGTH - 1); q = substr(s, 1, 1)
        if (q == "\"" || q == SQ) { s = substr(s, 2); e = index(s, q); if (e) s = substr(s, 1, e - 1) }
        else sub(/[[:space:];&|].*$/, "", s)
        print s } }
    # opener S L: S opens a heredoc; its word, read from L at the same place, goes to DELIM (DASH: <<-)
    function opener(S, L,   d) {
      if (!match(S, OPEN) || (RSTART > 1 && substr(S, RSTART - 1, 1) == "<")) return 0
      DASH = substr(S, RSTART, RLENGTH) ~ /<<-/; d = substr(L, RSTART + RLENGTH - 1); sub(/^[\\"'\'']/, "", d)
      match(d, /^[^"'\''[:space:];&|)<>]+/); DELIM = substr(d, 1, RLENGTH); return RLENGTH > 0 }
    body {
      t = $0; if (DASH) sub(/^\t+/, "", t)
      if (t == DELIM) { if (keep && !script && cand != "") print cand; body = 0; next }
      if (msg) { if (!got && $0 ~ /[^[:space:]]/) { print; got = 1 }; next }
      if (!keep) next
      if (cand == "" && $0 ~ /[^[:space:]]/) cand = $0 }
    want { if ($0 ~ /[^[:space:]]/) { print; want = 0 }; next }
    { M = mask($0); scan($0, M)
      if (body) { if (FOUND) script = 1; if (READS) want = 1; next }
      if (opener(M, $0) || (READS && opener($0, $0))) { body = 1; msg = READS; keep = tr && !READS; got = 0; cand = ""; script = 0 }
      else if (READS) want = 1 }'
}
# private_print TEXT: 0 when a statement in TEXT prints a file matching PRIV (the list in local/private-files).
# A loop, an assignment or a cd that names one taints the later statements that use a variable or a path.
private_print() {
  local text=${1//\\$'\n'/ } out= q s nq taint=
  local start='(^|[|({`]|\$\(|-exec(dir)?[[:space:]]|-c[[:space:]]+["'\''])[[:space:]]*(([a-z_][a-z_0-9]*=[^[:space:]]*|rtk|command|env|time|do|then|else|!|xargs|timeout|-[^[:space:]]+|[0-9]+[smh]?)[[:space:]]+)*'
  local show='(cat|tac|nl|head|tail|less|more|type|bat|get-content|gc|select-string|sls|sed|g?awk|[efz]?grep|zcat|rg|diff|jq|cut|sort|uniq|strings|xxd|od|column|paste|git[[:space:]]([^|]*[[:space:]])?(show|diff|blame|grep|log[[:space:]]([^|]*[[:space:]])?-p))([[:space:]]|$)'
  local hold='^[[:space:](]*((for|while)[[:space:]]|(export[[:space:]]+)?[a-z_][a-z_0-9]*=[^[:space:]]*[[:space:]]*$|(cd|pushd)[[:space:]])'
  local count='(grep|rg)[[:space:]]([^|]*[[:space:]])?(-[a-zA-Z]*[cqlL][a-zA-Z]*|--count|--quiet|--files-with(out)?-match(es)?)([[:space:]]|$)'
  local quiet='\|[[:space:]]*(wc|cksum|md5sum|sha256sum|measure(-object)?)([[:space:]]|$)|diff[[:space:]]([^|]*[[:space:]])?(-[a-z]*q[a-z]*|--brief|--quiet|--exit-code|--(short|num)?stat|--name-(only|status))([[:space:]]|$)|sed[[:space:]]+(-[^[:space:]]+[[:space:]]+)*(-[a-z]*i|--in-place)|(^|[^0-9>])[1&]?>>?[[:space:]]*[^&>[:space:]]'
  # separators inside quotes are not separators
  while [[ $text =~ ^([^\"\']*)(\"[^\"]*\"|\'[^\']*\') ]]; do
    text=${text:${#BASH_REMATCH[0]}}; q=${BASH_REMATCH[2]//[;&|>$'\n']/ }; out+=${BASH_REMATCH[1]}$q
  done
  out+=$text; out=${out//&&/$'\n'}; out=${out//||/$'\n'}
  while IFS= read -r s || [ -n "$s" ]; do
    if mi "$PRIV" "$s"; then
      if mi "$hold" "$s" && ! mi "$start$show" "$s"; then taint=1; continue; fi
    elif [ -z "$taint" ] || [[ $s != *[\$./*]* ]]; then continue; fi
    mi "$start$show" "$s" || continue
    nq=$s; while [[ $nq =~ \"[^\"]*\"|\'[^\']*\' ]]; do nq=${nq/"${BASH_REMATCH[0]}"/Q}; done
    m "$count" "$nq" || mi "$quiet" "$nq" || return 0
  done <<<"${out//;/$'\n'}"
  return 1
}
# Delete rule pieces (2026-12-20). P: a command start. DELRM: rm and friends with a recursive flag (after a space, so
# --force is not one; PowerShell names, and every name under the PowerShell tool, need a -Recurse prefix), rd /s,
# rimraf, git worktree remove (it deletes ignored files and empties junction targets). DELFIND: find -delete. DELAPI: delete calls in Python, Node and .NET code.
# repo_var PATH: PATH into RV, with a leading $NAME or ${NAME} replaced by the value this command assigns to it.
repo_var() {
  RV=$1; [[ $1 =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?(.*)$ ]] || return 0
  local rest=${BASH_REMATCH[2]} re="(^|[[:space:];&|(])${BASH_REMATCH[1]}=(\"[^\"]*\"|'[^']*'|[^[:space:];&|)]+)"
  [[ $CMD =~ $re ]] || return 0
  RV=${BASH_REMATCH[2]}; RV=${RV#[\"\']}; RV=${RV%[\"\']}$rest
}
P='(^|[[:space:];&|(`/{!])'; E='([[:space:];&|)`:]|$)'
DELPRE='rm|rd|del|erase|remove|find|rimraf|worktree|ri[[:space:]]'
REC="[[:space:]]([^;&|]*[[:space:]])?-r(e(c(u(r(s(e)?)?)?)?)?)?$E"
if [ "$TOOL" = PowerShell ]; then DELRM="${P}(ri|remove-item|rm|rmdir|rd|del|erase)$REC"
else DELRM="${P}(rm|rmdir|rd|del|erase)(\.exe)?[[:space:]]([^;&|]*[[:space:]])?(-[a-z]*r[a-z]*|--recursive)$E|${P}(ri|remove-item)$REC"; fi
DELRM="$DELRM|${P}(rmdir|rd|del|erase)(\.exe)?[[:space:]]([^;&|]*[[:space:]])?//?s$E|${P}rimraf$E|${P}git(\.exe)?[[:space:]]([^;&|]*[[:space:]])?worktree[[:space:]]+remove$E"
DELFIND="${P}find(\.exe)?[[:space:]][^;&|]*[[:space:]]-delete$E"; DELRE="$DELRM|$DELFIND"
DELAPI='shutil\.rmtree|rmtree\(|(^|[^a-z0-9_])rm(dir)?(sync)?\([^;]*recursive|removedirs\(|directory\]::delete\('
# INTERP: an interpreter word, a sourced file, or a $VAR as the command word ("$PY" -c ...).
INTERP='(^|[[:space:];&|(`/\\{!])(bash|sh|zsh|dash|ksh|eval|python[0-9.]*|py|node|deno|bun|pwsh|powershell|cmd|wsl|perl|ruby|source)(\.exe)?([[:space:];&|)`]|$)|(^|[;&|(`{!])[[:space:]]*(\.|\$\{?[a-z_][a-z0-9_]*\}?)[[:space:]]'
ALLPAT='[[:space:]]-(i?name|i?path|i?wholename|i?regex)[[:space:]]+["'"'"']?(\*|\.\*|\./\*|\*/\*)["'"'"']?([[:space:];&|)]|$)'
# delseg TEXT: 0 when a command in TEXT is a recursive delete. Not one: git rm without -f (git refuses to drop changed
# files) and find -delete with a -name/-path/-regex/-empty test, unless its pattern matches everything (ALLPAT, on CMD).
delseg() {
  local s
  mi "$DELRE" "$1" "$DELPRE" || return 1
  while IFS= read -r s || [ -n "$s" ]; do
    if mi "$DELRM" "$s" "$DELPRE"; then
      mi '(^|[[:space:]])git(\.exe)?([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+rm[[:space:]]' "$s" \
        && ! mi '[[:space:]](-[a-z]*f[a-z]*|--force)([[:space:]]|$)' "$s" && continue
      return 0
    fi
    mi "$DELFIND" "$s" find || continue
    mi '[[:space:]]-empty([[:space:]]|$)' "$s" && continue
    mi '[[:space:]]-(i?name|i?path|i?wholename|i?regex)([[:space:]]|$)' "$s" && ! mi "$ALLPAT" "$CMD" && continue
    return 0
  done <<<"${1//[;&|(\`]/$'\n'}"
  return 1
}
# code_view TEXT: TEXT as bash runs it, for the delete rule: the code, a \036, then the text an interpreter reads.
# Code: quoted text (across lines) and comments dropped, $( ) inside double quotes kept. Read: quoted text given to
# a command with an interpreter (INTERP) before it, and heredoc bodies and quoted values given to a variable
# (X='...', run later as sh -c "$X") when any command runs an interpreter or ./x.
# A quote, $( or heredoc still open at the end prints only UNBALANCED.
code_view() {
  LC_ALL=C RE="$INTERP" awk '
    function qbeg(s) { st = s; fq = tolower(seg) ~ ENVIRON["RE"]; fa = seg ~ /(^|[[:space:]])[A-Za-z_][A-Za-z0-9_]*=$/ }
    function qend() { st = ""; if (seg ~ /^[[:space:]]*$/) seg = seg q; if (fq) fed = fed q "\n"; if (fa) body = body q "\n"; q = "" }
    function segend() { if (tolower(seg) ~ ENVIRON["RE"] || seg ~ /^[[:space:]]*\.\//) run = 1; seg = "" }
    BEGIN { SQ = "'\''"; qh = 1 }
    { sub(/\r$/, "") }
    inb { t = $0; if (dash[qh]) sub(/^\t+/, "", t)
          if (t == dl[qh]) { if (++qh > qt) { inb = 0; qh = 1; qt = 0 } } else body = body $0 "\n"
          next }
    { n = length($0); o = ""; i = 1
      while (i <= n) {
        c = substr($0, i, 1); c2 = substr($0, i, 2)
        if (st == "S") { if (c == SQ) qend(); else q = q c; i++; continue }
        if (st == "A") { if (c == "\\") q = q substr($0, ++i, 1); else if (c == SQ) qend(); else q = q c; i++; continue }
        if (st == "D") {
          if (c == "\\") q = q substr($0, ++i, 1)
          else if (c == "\"") qend()
          else if (substr($0, i, 3) == "$((") { q = q "$(("; i += 2 }
          else if (c2 == "$(") { ret[++k] = "D"; rfq[k] = fq; rfa[k] = fa; dep[k] = 0; qend(); segend(); o = o "$("; i++ }
          else q = q c
          i++; continue }
        if (c == "\\") { if (i == n) cont = 1; else o = o substr($0, i + 1, 1); i += 2; continue }
        if (c == SQ) { qbeg("S"); i++; continue }
        if (c == "\"") { qbeg("D"); i++; continue }
        if (c2 == "$" SQ) { qbeg("A"); i += 2; continue }
        if (c == "#" && (i == 1 || substr($0, i - 1, 1) ~ /[[:space:];&|(]/)) break
        if (c2 == "((") { ar++; o = o c2; i += 2; continue }
        if (c2 == "))" && ar) { ar--; o = o c2; i += 2; continue }
        if (c == "(") dep[k]++
        else if (c == ")") { if (dep[k]) dep[k]--; else if (k) { st = ret[k]; fq = rfq[k]; fa = rfa[k--] } }
        else if (substr($0, i, 3) == "<<<") { o = o "<<<"; i += 3; continue }
        else if (c2 == "<<" && !ar) {
          i += 2; d = 0; if (substr($0, i, 1) == "-") { d = 1; i++ }
          while (substr($0, i, 1) ~ /[ \t]/) i++
          w = ""
          while (i <= n) {
            c = substr($0, i, 1)
            if (c == SQ || c == "\"") { e = index(substr($0, i + 1), c); if (!e) e = n - i + 1; w = w substr($0, i + 1, e - 1); i += e + 1 }
            else if (c == "\\") { w = w substr($0, i + 1, 1); i += 2 }
            else if (c ~ /[[:space:];&|()<>]/) break
            else { w = w c; i++ } }
          if (w != "") { dl[++qt] = w; dash[qt] = d }
          o = o "<<"; continue }
        o = o c; if (c ~ /[;&|(){}`]/) segend(); else seg = seg c
        i++ }
      out = out o; if (!cont) out = out "\n"
      if (st != "") q = q "\n"; else if (!cont) segend()
      cont = 0
      if (qt >= qh && st == "") inb = 1 }
    END {
      if (st != "" || inb || qt >= qh || k) { print "UNBALANCED"; exit }
      segend(); printf "%s\036%s%s", out, fed, run ? body : "" }' <<<"$1"
}
# cd_git TEXT: 0 when a git commit or push in TEXT comes after a cd and names no absolute -C <repo>. A cd inside ( ) or
# $( ) is forgotten when the bracket closes.
CDGIT='^([^;]*[[:space:]/])?[Gg][Ii][Tt](\.exe)?([[:space:]]+(-c([[:space:]]+[^[:space:]]+)?|--(git-dir|work-tree|namespace)[[:space:]]+[^[:space:]]+|-C[[:space:]]+[^/~$:[:space:]][^:[:space:]]*|-[^cC[:space:]][^[:space:]]*))*[[:space:]]+(commit|push)([[:space:])]|$)'
cd_git() {
  local s d=0 at= t=${1//[;&|\`]/$'\n'}
  t=${t//\(/$'\n(\n'}; t=${t//\)/$'\n)\n'}
  while IFS= read -r s || [ -n "$s" ]; do
    case $s in
      '(') ((d++)) ;;
      ')') ((d > 0)) && ((d--)); [ -n "$at" ] && ((d < at)) && at= ;;
      *cd*|*pushd*) [[ $s =~ ^[[:space:]{!]*((then|do|else|if|while|until|builtin|command)[[:space:]]+)*(cd|pushd)([[:space:]]|$) ]] && at=${at:-$d} ;;
    esac
    [ -n "$at" ] && [[ $s == *[Gg][Ii][Tt]* && $s =~ $CDGIT ]] && return 0
  done <<<"$t"
  return 1
}
CONV='^[[:space:]]*((feat|fix|refactor|docs|test|chore|perf|build|ci|style|revert)(\([^)]+\))?!?: |Merge |Revert "|(fixup|squash|amend)! |\$)'

# Added 2026-11-25 (U-1): STYLE_CHECKS=drop in local/choices (written by bootstrap.sh) skips the owner's
# style checks; every safety rule still runs.
STYLE=1
HERE=${BASH_SOURCE[0]%/*}; [ "$HERE" = "${BASH_SOURCE[0]}" ] && HERE=.
if [ -f "$HERE/../local/choices" ]; then
  while IFS= read -r l || [ -n "$l" ]; do [ "$l" = 'STYLE_CHECKS=drop' ] && STYLE=""; done < "$HERE/../local/choices"
fi

# Added 2026-12-22 (ratchet, 3rd print of personal data into the chat): never print a file that local/private-files
# lists (one regex per line, untracked; no list, no rule). Counts, yes/no, in-place edits and output sent to a file
# pass. Not a permissions.deny Read rule: that one also refuses wc -l and grep -c on the file (tested on 2.1.355).
# Not seen: a recursive search from a folder above the file, or what a script prints.
PRIV= PRIVMSG="Blocked by guard hook: that prints a file listed as personal data (local/private-files) into the chat. Get a count or a yes/no instead: grep -c, grep -q, wc -l, diff -q, or a script that prints only counts and asserts."
if [ -f "$HERE/../local/private-files" ]; then
  while IFS= read -r l || [ -n "$l" ]; do l=${l%$'\r'}; [[ -z $l || $l == \#* ]] || PRIV+="${PRIV:+|}$l"; done < "$HERE/../local/private-files"
fi
if [ "$TOOL" = Read ] || [ "$TOOL" = Grep ]; then
  if [ -n "$PRIV" ] && [ -n "$FILE" ] && mi "$PRIV" "$FILE"; then echo "$PRIVMSG" >&2; exit 2; fi
  exit 0
fi

if [ "$TOOL" = "Bash" ] || [ "$TOOL" = "PowerShell" ]; then
  # Narrowed 2026-10-29: push matches only outside quotes, so a grep pattern or echo that names it passes;
  # DROP/TRUNCATE still match quoted text because SQL arrives quoted.
  # Revised 2026-12-20: every recursive delete is blocked and sent to scripts/scrub.py, which judges the expanded
  # path (the hook sees $S/x, not where it points).
  # ponytail: a delete inside a script file the command runs by path is not seen; the classifier is the backstop.
  # Cases live in guard.test.sh.
  # The background push block also leaves to the classifier: git aliases (alias.*), eval, sh -c, a quoted "git".
  # Revised 2026-11-25 (audit M1): both rm -rf exceptions apply only to one line with no quote, backtick or /..,
  # matched on the raw command, so a second line or a quoted target can't ride along.
  # Revised 2026-12-07: a backslash escapes one character (outside quotes, inside "..." and $'...'), as in bash,
  # and ( ` / start a command for the rm, adb and pkill rules: \" and (rm -rf x) walked past both.
  case "$CMD" in
    *$'\n'*|*$'\r'*|*\"*|*\'*|*\`*|*/..*) ;;
    *)
      # Added 2026-11-10: SDD plan workspaces are git-ignored scratch; allow rm -rf when every target is under .superpowers/sdd/.
      if [[ $CMD =~ ^[[:space:]]*rm[[:space:]]+-[fF]?[rR][fF]?([[:space:]]+(\./)?\.superpowers/sdd/[A-Za-z0-9._-]+/?)+[[:space:]]*$ ]]; then exit 0; fi
      # Added 2026-11-25 (user-approved): a background session's own scratch ($CLAUDE_JOB_DIR/tmp) is disposable;
      # 4 rm -rf blocks since 11-20 were scratch cleanup. Literal variable only, so a typo can't widen it.
      if m '^[[:space:]]*rm[[:space:]]+-[fF]?[rR][fF]?([[:space:]]+\$\{?CLAUDE_JOB_DIR\}?/tmp/[A-Za-z0-9._-]+/?)+[[:space:]]*$' "$CMD"; then exit 0; fi ;;
  esac
  # Widened 2026-11-25 (audit M6): every force-push spelling (-uf, +refspec, --force-with-lease: the user runs any force push).
  if mi 'git[[:space:]]+push([[:space:]]+[^;&|]*)?[[:space:]](--force[a-z-]*([[:space:];&|)`]|=|$)|-[a-z]*f[a-z]*([[:space:];&|)`]|$)|\+[^[:space:];&|])' "$UNQUOTED" 'push' \
     || mi 'DROP[[:space:]]+(TABLE|DATABASE|SCHEMA)|TRUNCATE[[:space:]]+TABLE' "$CMD" 'DROP|TRUNCATE'; then
    echo "Blocked by guard hook: command matches a destructive pattern (git push --force / DROP|TRUNCATE). If this is truly intended, run it yourself in the terminal." >&2
    exit 2
  fi
  DEL=; delseg "$UNQUOTED" && DEL=1
  # Bash: $UNQUOTED drops $( ) inside double quotes and code an interpreter reads, and keeps a multi-line quote.
  # code_view fixes all three; awk starts only when the text, quotes blanked, names a delete. UNBALANCED keeps the verdict.
  NOQ=${CMD//[\"\']/ }
  if [ "$TOOL" = Bash ] && { [ -z "$DEL" ] || [[ $CMD == *$'\n'* ]]; } && mi "$DELRE|$DELAPI" "$NOQ" "$DELPRE"; then
    CODE=$(code_view "$CMD")
    if [ "$CODE" != UNBALANCED ]; then
      FED=${CODE#*$'\036'}; FED=${FED//[\"\']/ }
      DEL=; { delseg "${CODE%%$'\036'*}"$'\n'"$FED" || mi "$DELAPI" "$FED" "$DELPRE"; } && DEL=1
    fi
  fi
  if [ -n "$DEL" ]; then
    echo "Blocked by guard hook: recursive delete. Use the delete helper instead: python ~/.claude/scripts/scrub.py <path>... It checks each real path: throwaway folders are deleted, others move to a 30-day trash, real work is refused. Paths are relative to the current folder, not to git -C; give the absolute path. When it refuses, give the user the command to run." >&2
    exit 2
  fi
  # Added 2026-11-25: background sessions (CLAUDE_JOB_DIR set; CLAUDE_CODE_SESSION_KIND does not
  # reach hooks, probed on 2.1.332) push and open draft PRs without asking. Block both; the user pushes.
  # Widened 2026-11-25 (audit M4): (git push), git.exe, /usr/bin/git, any git options, subtree push, gh pr new, gh api .../pulls.
  if [ -n "$CLAUDE_JOB_DIR" ] && m '(^|[;&|(`[:space:]/])(git(\.exe)?([[:space:]]+-[^[:space:];&|]+([[:space:]]+[^-[:space:];&|][^[:space:];&|]*)?)*[[:space:]]+(subtree[[:space:]]+)?push|gp|gh[[:space:]]+pr[[:space:]]+(create|new)|gh[[:space:]]+api[^;&|]*pulls)([[:space:];&|)`]|$)' "$UNQUOTED" 'git|gp|gh'; then
    REPO=$(printf '%s' "$CMD" | grep -oE "git[[:space:]]+-C[[:space:]]+(\"[^\"]+\"|'[^']+'|[^[:space:];&|]+)" | head -1 | sed -E "s/^git[[:space:]]+-C[[:space:]]+//; s/^[\"']//; s/[\"']\$//")
    REPO=$(cd "${REPO:-.}" 2>/dev/null && pwd || echo "${REPO:-$(pwd)}")
    echo "Blocked by guard hook: background sessions never push or open PRs. Commit, then tell the user to run: git -C \"$REPO\" push origin $(git -C "$REPO" branch --show-current 2>/dev/null || echo '<branch>')" >&2
    exit 2
  fi
  # Added 2026-12-07 (ratchet; the CLAUDE.md rule "commit, push, merge freely; on main/master ask first"): a push that
  # lands on main or master is the user's to run. Caught: a named destination (main, HEAD:main, refs/heads/main, :main,
  # --delete main), --all/--mirror, and no refspec or HEAD while main/master is checked out (in -C <repo> or the cwd).
  # Only a command segment that starts with git counts, and only when the push is outside quotes; bash -c passes.
  if [[ $UNQUOTED == *push* ]] && m '(^|[;&|(`[:space:]/])git(\.exe)?([[:space:]][^;&|]*)?[[:space:]]push([[:space:];&|)`]|$)' "$UNQUOTED" push; then
    lands_on_main() {
      local -a T P; local i n t R= del= tags=
      read -ra T <<<"$1"; n=${#T[@]}
      for ((i = 0; i < n; i++)); do t=${T[i]}; t=${t#[\(\`]}; t=${t%[\)\`]}; t=${t#[\"\']}; t=${t%[\"\']}; T[i]=$t; done
      i=0; while ((i < n)) && [[ ${T[i]} == *=* || ${T[i]} == env || ${T[i]} == command ]]; do ((i++)); done
      [[ ${T[i]} == git || ${T[i]} == git.exe || ${T[i]} == */git || ${T[i]} == */git.exe ]] || return 1
      ((i++))
      while ((i < n)) && [[ ${T[i]} == -* ]]; do
        case ${T[i]} in -C) R=${T[i+1]}; ((i += 2)) ;; -c|--git-dir|--work-tree|--namespace) ((i += 2)) ;; *) ((i++)) ;; esac
      done
      [[ ${T[i]} == push ]] || return 1
      for ((i = i + 1; i < n; i++)); do
        case ${T[i]} in
          --all|--mirror|--branches) return 0 ;;
          --tags) tags=1 ;;
          -d|--delete) del=1 ;;
          -o|--push-option|--repo|--receive-pack|--exec) ((i++)) ;;
          -*|*'>'*|*'<'*) ;;
          *) P+=("${T[i]}") ;;
        esac
      done
      # P[0] is the remote; with no refspec git pushes the current branch
      if ((${#P[@]} > 1)); then P=("${P[@]:1}"); elif [ -n "$tags" ]; then return 1; else P=(HEAD); fi
      for t in "${P[@]}"; do
        t=${t#+}; [[ $t == *:* ]] && t=${t#*:}; t=${t#refs/heads/}
        if [[ -z $del && ( $t == HEAD || $t == @ || -z $t ) ]]; then
          repo_var "$R"; R=$RV; [[ $R == '~'* ]] && R=$HOME${R#\~}
          t=$(git -C "${R:-.}" branch --show-current 2>/dev/null)
        fi
        [[ $t == main || $t == master ]] && return 0
      done
      return 1
    }
    S=${CMD//&&/$'\n'}; S=${S//||/$'\n'}; S=${S//;/$'\n'}; S=${S//|/$'\n'}; S=${S//&/$'\n'}
    while IFS= read -r l || [ -n "$l" ]; do
      if lands_on_main "$l"; then
        AS='a ! command'; [ -z "${ORCA_USER_DATA_PATH:-}" ] || AS='a plain command, without `!`, for a terminal tab,'  # ! does not run in an Orca chat
        echo "Blocked by guard hook: this push lands on main or master, which only the user pushes. Commit, then give the user the push as $AS with the repo's absolute path." >&2
        exit 2
      fi
    done <<<"$S"
  fi
  # Added 2026-11-25: uninstall or pm clear wipes app data on the device (sessions recorded on the phone).
  if m '(^|[;&|(`[:space:]/])adb([[:space:]]+-s[[:space:]]+[^[:space:]]+)?[[:space:]]+(uninstall|shell[[:space:]]+pm[[:space:]]+clear)[[:space:]]' "$UNQUOTED" adb; then
    echo "Blocked by guard hook: adb uninstall / pm clear deletes the app's data on the device. If intended, run it yourself in the terminal." >&2
    exit 2
  fi
  # Added 2026-11-09 (ported from mattpocock git-guardrails): commands that discard local work.
  # Case-sensitive on purpose: `branch -d` (merged only) must pass while `-D` blocks.
  if m 'git[[:space:]]+(reset[[:space:]]+([^;&|]*[[:space:]])?--hard|clean[[:space:]]+([^;&|]*[[:space:]])?-[a-zA-Z]*f|branch[[:space:]]+([^;&|]*[[:space:]])?-D([[:space:]]|$)|(checkout|restore)[[:space:]]+(--[[:space:]]+)?\.([[:space:];&|]|$))' "$UNQUOTED" git; then
    echo "Blocked by guard hook: command discards local work (git reset --hard / clean -f / branch -D / checkout . / restore .). If this is truly intended, run it yourself in the terminal." >&2
    exit 2
  fi
  # Added 2026-09-01 (ratchet): no bot attribution trailers in commits.
  # Narrowed 2026-09-02: `git commit` must start a command segment, so the strings inside a
  # quoted test script or heredoc do not trigger it.
  if [ -n "$STYLE" ] && m '(^|&&|;|\|)[[:space:]]*git[[:space:]]+commit' "$CMD" commit && [[ $CMD == *[Cc][Oo]-[Aa][Uu][Tt][Hh][Oo][Rr][Ee][Dd]-[Bb][Yy]* ]]; then
    echo "Blocked by guard hook: commit message contains a Co-Authored-By trailer. Re-run the commit without any bot attribution line (CLAUDE.md rule)." >&2
    exit 2
  fi
  # Added 2026-12-06 (was a CLAUDE.md line): conventional commit subject of every git commit in the command (subjects
  # above); a message from -F <file> without the trailer, an editor or a variable is not inspected.
  if [ -n "$STYLE" ] && m '(^|&&|;|\|)[[:space:]]*git[[:space:]]+([^;&|]*[[:space:]])?commit([[:space:]]|$)' "$CMD" commit; then
    while IFS= read -r SUBJECT; do
      if [ -n "$SUBJECT" ] && ! m "$CONV" "$SUBJECT"; then
        echo "Blocked by guard hook: the commit subject is not a conventional commit. Start it with feat:, fix:, refactor:, docs:, test:, chore:, perf:, build:, ci:, style: or revert: (a scope in brackets is fine)." >&2
        exit 2
      fi
    done <<<"$(subjects bash "$CMD")"
  fi
  # Added 2026-12-06 (was a CLAUDE.md line since 2026-10-29): a check piped into tail/head/grep/tee reports the
  # pipe's status, so a commit chained after it lands on a red suite. Same command only; the proof mod reports
  # a piped check in an earlier call. The command list mirrors CHECK in mods/proof/hooks/register.ts.
  # The regex needs a literal | and `commit`, so the line-joining and redirect-stripping run only when both appear.
  CHECKS='(npm[[:space:]]+(run[[:space:]]+)?(test|verify[a-z:-]*|lint|typecheck|build|check)|npx[[:space:]]+(vitest|jest|tsc|eslint)|tsc|vitest|jest|pytest|ruff[[:space:]]+check|mypy|(\./)?gradlew[^;&|]*|bash[[:space:]]+[^;&|[:space:]]*\.test\.sh|cargo[[:space:]]+(test|check|build)|go[[:space:]]+test|claude[[:space:]]+plugin[[:space:]]+test)'
  if [[ $CMD != *pipefail* && $UNQUOTED == *'|'* && $UNQUOTED == *commit* ]]; then
    if m "(^|[;&|[:space:]])$CHECKS([[:space:]][^;&|]*)?\|[[:space:]]*(tail|head|grep|tee)[^;&]*(&&|;).*git[[:space:]]+([^;&|]*[[:space:]])?commit([[:space:]]|\$)" "$JOINED"; then
      echo "Blocked by guard hook: a check piped into tail/head/grep/tee exits with the pipe's status, so this commit would not depend on it. Run the check alone, read its exit code, then commit." >&2
      exit 2
    fi
  fi
  # Added 2026-09-02 (ratchet): no secret-shaped strings in what Claude commits.
  # ponytail: regex grep on the staged diff; swap for gitleaks if false negatives show up.
  # Revised 2026-12-07 (audit M6): a commit is a plain `git commit` anywhere in the command (scans the session cwd,
  # as before), or `git <options> commit` at the start of a command segment. When that one opens with -C <repo> and
  # <repo> is a git tree, its staged diff is scanned (path as written: no variables expanded); a -C that names no
  # tree falls back to the cwd. A commit after a cd is blocked further down (cd_git).
  NL=$'\n' Q="'"
  TOK="(\"[^\"]*\"|$Q[^$Q]*$Q|[^-[:space:];&|][^[:space:];&|]*)"
  GC="(^|[;&|$NL])[[:space:]]*git([[:space:]]+-[^[:space:];&|]+([[:space:]]+$TOK)?)+[[:space:]]+commit([[:space:]]|\$)"
  PLAIN=; m 'git[[:space:]]+commit' "$CMD" commit && PLAIN=.
  REPO=
  if [[ $CMD == *commit* && $CMD =~ $GC ]]; then
    PLAIN=${PLAIN:-opt}
    RC="(^|[;&|$NL])[[:space:]]*git[[:space:]]+-C[[:space:]]+$TOK[[:space:]]"
    if [[ $CMD =~ $RC ]]; then
      REPO=${BASH_REMATCH[2]}; REPO=${REPO#[\"\']}; REPO=${REPO%[\"\']}
      repo_var "$REPO"; REPO=$RV; [[ $REPO == '~'* ]] && REPO=$HOME${REPO#\~}
      git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || REPO=
    fi
  fi
  if [ -n "$PLAIN" ]; then
    SECRET_RE='(^|[^A-Za-z0-9_])(sk-ant-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{32,}|gh[pousr]_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,})|BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY'
    # the cwd tree unless the only commit in the command is the one on the -C repo
    CWD=.; [ -n "$REPO" ] && [ "$PLAIN" = opt ] && CWD=
    ALL=; m '(^|[[:space:]])(-[a-zA-Z]*a[a-zA-Z]*|--all)([[:space:]]|$)' "$CMD" && ALL=1
    DIFF=
    for R in "$REPO" "$CWD"; do
      [ -n "$R" ] || continue
      DIFF="$DIFF
$(git -C "$R" diff --cached -U0 2>/dev/null)"
      [ -z "$ALL" ] || DIFF="$DIFF
$(git -C "$R" diff HEAD -U0 2>/dev/null)"
    done
    REPO=${REPO:-.}
    # Revised 2026-11-25 (audit M10): name the files only; this stderr reaches the model, so never the line.
    HIT=$(printf '%s\n' "$DIFF" | awk '/^\+\+\+ /{f=substr($0,7); next} /^\+/{print f "\t" $0}' | grep -E "$SECRET_RE" | cut -f1 | sort -u | head -3)
    if [ -n "$HIT" ]; then
      echo "Blocked by guard hook: the diff about to be committed contains a secret-shaped string in:" >&2
      printf '%s\n' "$HIT" >&2
      echo "Unstage or redact it. If it is a documented placeholder, the user commits manually." >&2
      exit 2
    fi
    # Added 2026-12-06 (was a debugging-protocol line): a temporary probe carries DEBUG_MODE: in its comment so
    # cleanup is one grep; a line tagged that way never reaches a commit. Comment form only: a YAML or env key
    # with that name passes.
    PROBE=$(printf '%s\n' "$DIFF" | awk '/^\+\+\+ /{f=substr($0,7); next} /^\+/{print f "\t" $0}' | grep -E '(#|//|--|/\*|<!--)[[:space:]]*DEBUG_MODE:' | cut -f1 | grep -v '\.md$' | sort -u | head -3)
    if [ -n "$PROBE" ]; then
      echo "Blocked by guard hook: a temporary probe tagged DEBUG_MODE: is about to be committed in:" >&2
      printf '%s\n' "$PROBE" >&2
      echo "Remove the probe (grep -rn 'DEBUG_MODE:'), then commit." >&2
      exit 2
    fi
    # Added 2026-12-07 (a marker comment was the only place a known ceiling lived, and nothing failed when it was reached):
    # an added comment that starts with the shortcut marker blocks the commit. Removed and context lines never count.
    # Revised 2026-12-07 (audit M8): any case; the comment opens the line or trails code (after whitespace or ; ( ) { });
    # a * bullet in a .md file is not a comment; skipped while the repo is mid-merge (the diff holds the other branch).
    if [ -n "$STYLE" ] && [[ $DIFF == *[Pp][Oo][Nn][Yy][Tt][Aa][Ii][Ll]* || $DIFF == *[Ss][Hh][Oo][Rr][Tt][Cc][Uu][Tt]* ]] \
       && [ ! -f "$(git -C "$REPO" rev-parse --absolute-git-dir 2>/dev/null)/MERGE_HEAD" ]; then
      MARK=$(printf '%s\n' "$DIFF" | awk '/^\+\+\+ /{f=substr($0,7); next} /^\+/{ l = tolower($0)
        if ((l ~ /^\+[[:space:]]*(#|\/\/|\/?\*|--|<!--|;)[[:space:]]*(ponytail|shortcut):/ && !(f ~ /\.md$/ && l ~ /^\+[[:space:]]*\*[[:space:]]/)) \
            || l ~ /[[:space:];(){}](#|\/\/|\/\*|--|<!--|;)[[:space:]]*(ponytail|shortcut):/) { print f; exit } }')
      if [ -n "$MARK" ]; then
        echo "Blocked by guard hook: this commit adds a ponytail:/shortcut: marker comment ($MARK). Encode the ceiling as a check (a test, a type, a lint rule) or file an issue, then delete the marker." >&2
        exit 2
      fi
    fi
  fi
  # Added 2026-12-06 (ratchet: the CLAUDE.md rule since 2026-10-26): a bare pip install skips the project's
  # lockfile. Only at the start of a command segment, so a Dockerfile line or prose that names it passes.
  if m '(^|[;&|(])[[:space:]]*(sudo[[:space:]]+)?(pip[0-9.]*|py(thon[0-9.]*)?(\.exe)?[[:space:]]+-m[[:space:]]+pip)[[:space:]]+install([[:space:]]|$)' "$UNQUOTED" pip; then
    echo "Blocked by guard hook: bare pip install. In a uv project (pyproject.toml + uv.lock) use uv add; where there is no lockfile use uv pip install." >&2
    exit 2
  fi
  # Added 2026-11-16 (ratchet, 3rd credential leak into the chat): never dump
  # a credential-looking file into the chat. Counts (`wc -c`, `grep -c`) and key names still pass.
  SECRET_FILE='([^[:space:]/\\]*(passw|cred|secret|token)[^[:space:]/\\]*\.txt|users[ _]data[^[:space:]]*\.txt|(^|[[:space:]/\\"'"'"'])\.env([[:space:]"'"'"']|$))'
  if mi "(^|[;&|(]|[[:space:]])(cat|head|tail|less|more|type|bat|Get-Content|gc|sed[[:space:]]+-n)([[:space:]][^;&|]*)?$SECRET_FILE" "$CMD" 'passw|cred|secret|token|users[ _]data|\.env'; then
    echo "Blocked by guard hook: that prints a credential-looking file (password/cred/token .txt, users_data .txt, .env) into the chat. Check it with wc -c / grep -c, or read .env key names only (grep -oE '^[A-Z_]+=' .env)." >&2
    exit 2
  fi
  if [ -n "$PRIV" ] && mi "$PRIV" "$CMD" && private_print "$CMD"; then
    echo "$PRIVMSG" >&2
    exit 2
  fi
  # Added 2026-11-16 (ratchet): killing every node/python by image name takes down unrelated tools
  # (MCP servers, other sessions); CLAUDE.md says kill leftovers by PID (`taskkill //F //T //PID <pid>`).
  if mi 'taskkill[^;&|]*[/-]+IM[[:space:]]+"?(node|python|pythonw)(\.exe)?|(^|[;&|(`[:space:]/])(pkill|killall)[[:space:]]+(-[a-z0-9]+[[:space:]]+)*(node|python3?)([[:space:];&|)`]|$)|Stop-Process[^;&|]*-Name[[:space:]]+"?(node|python)' "$UNQUOTED" 'taskkill|pkill|killall|Stop-Process'; then
    echo "Blocked by guard hook: that kills every node/python process on the machine. Kill the leftover by PID instead (find it with netstat -ano | grep :<port>, then taskkill //F //T //PID <pid>)." >&2
    exit 2
  fi
  # Added 2026-11-25 (ratchet: "edit files with Edit" was ignored; a sed replacement holding \Users became \U,
  # uppercasing the rest of the line). Narrowed 2026-12-14: only a backslash before a letter (\U, \t, a Windows
  # path) changes what sed writes, so \. \[ \( \1 pass (25 blocks in a week were nearly all those), and sed -i
  # matches outside quotes, so a grep pattern naming it passes. The heredoc-to-python/node backslash block
  # (2026-11-24) is gone: Claude Code 2.1.340 passes backslashes as Git Bash does, checked byte for byte.
  if m '\\[A-Za-z]' "$CMD" && m '(^|[;&|[:space:]/])sed([[:space:]]+-[^[:space:]]+)*[[:space:]]+(-[a-zA-Z]*i|--in-place)' "$UNQUOTED" sed; then
    echo "Blocked by guard hook: in-place sed with a backslash before a letter, which sed reads as an escape (\\U uppercases, \\t is a tab, so a Windows path breaks). Make the change with the Edit tool." >&2
    exit 2
  fi
  # Added 2026-12-07 (ratchet, 6 times in a week; a later "pipeline" test run ran the admin suite): a cd that
  # starts a chained command moves the session's folder for every later call. A lone `cd <dir>` still passes:
  # it is the deliberate move, and the way back. Last, so a rule above still names its own reason.
  # Revised 2026-12-22: a subagent (AGENT) may start with cd; its folder resets after every call (docs: tools-reference;
  # 0 of 2,610 subagent calls moved it) and the rule had stopped 82 of 107 subagents.
  # The push-to-main and secret rules above read the hook's own folder, so in every session a git commit or push after a
  # cd, in brackets or not, needs -C <absolute path> (10 of 10,086 commands in 14 days had that shape). awk starts only
  # when the text names all three words. Not seen: "git" push in quotes, a script file run by path,
  # a quoted relative -C, a -C variable set outside the command, PowerShell Set-Location.
  if [[ $CMD == *cd[[:space:]]* || $CMD == *pushd* ]] && mi 'git' "$CMD" && m 'commit|push([^d]|$)' "$CMD"; then
    CODE=$(code_view "$CMD"); [ "$CODE" = UNBALANCED ] && CODE=$UNQUOTED
    if cd_git "${CODE//$'\036'/$'\n'}"; then
      echo "Blocked by guard hook: git commit or push after a cd: the guard would check the wrong repo. Use git -C <absolute repo path> commit / push." >&2
      exit 2
    fi
  fi
  CDRE='^[[:space:]]*(cd|pushd)([[:space:]][^;&|]*)?[;&|][[:space:];&|]*[^[:space:];&|]'
  if [ -z "$AGENT" ] && [[ $JOINED =~ $CDRE ]]; then
    echo "Blocked by guard hook: a command that starts with cd and runs more moves the session's folder for every later call. Use ( cd <dir> && ... ), git -C <dir> or npm --prefix <dir>." >&2
    exit 2
  fi
  exit 0
fi

# Added 2026-09-01 (ratchet): no em-dashes in new Edit|Write content; use '-'.
# ponytail: edits whose old_string already has an em-dash are exempt, so
# preserving existing text never blocks; tighten to per-occurrence diff if abused.
EMDASH=$'\342\200\224'
# Narrowed 2026-09-02: throwaway scripts in the session scratchpad are exempt; the rule is
# about files that ship.
TARGET=${FILE//\\//}
if [ -n "$STYLE" ] && [[ $NEW == *"$EMDASH"* ]] && ! m 'AppData/Local/Temp/claude/|^/tmp/claude' "$TARGET"; then
  if [[ $OLD != *"$EMDASH"* ]]; then
    echo "Blocked by guard hook: new content contains an em-dash. Use a regular hyphen (-) per CLAUDE.md. Edits preserving existing em-dashes are allowed." >&2
    exit 2
  fi
fi
# Added 2026-12-15 (5de432e reached main through a commit script): a shell script written or edited here, scratchpad
# included, gets the commit subject check in file mode. An Edit takes the trailer from the file on disk too, since it
# sits at the end of the script. The builtin test comes first so other scripts start no awk.
if [ -n "$STYLE" ] && [[ $TARGET == *.sh || $TARGET == *.bash ]] && [[ $NEW == *commit* || $NEW == *Claude-Session* ]]; then
  WHOLE=$NEW; [ "$TOOL" = Edit ] && [ -f "$TARGET" ] && IFS= read -rd '' WHOLE < "$TARGET"; WHOLE+=$NEW
  while IFS= read -r SUBJECT; do
    if [ -n "$SUBJECT" ] && ! m "$CONV" "$SUBJECT"; then
      echo "Blocked by guard hook: in $TARGET the commit subject '$SUBJECT' is not a conventional commit. Start it with feat:, fix:, refactor:, docs:, test:, chore:, perf:, build:, ci:, style: or revert: (a scope in brackets is fine)." >&2
      exit 2
    fi
  done <<<"$(subjects file "$NEW" "$WHOLE")"
fi

# Added 2026-12-06 (was the CLAUDE.md line "this file does not grow"): the config repo's CLAUDE.md loads on
# every request, so an edit that grows it past the ceiling is blocked. Lower the number when the file shrinks.
# ponytail: an Edit is sized as one replacement (replace_all undercounts); a Bash write is seen only by text.test.sh.
CLAUDE_MD_MAX=6100
bn "$TARGET"
if [ -n "$STYLE" ] && [ "$BN" = CLAUDE.md ]; then
  DN=${TARGET%/*}; [ "$DN" = "$TARGET" ] && DN=.
  if [ -f "$DN/hooks/guard.sh" ]; then
    NOW=$(wc -c < "$TARGET" 2>/dev/null || echo 0)
    bytes "$NEW"; AFTER=$BYTES
    if [ "$TOOL" != "Write" ]; then
      bytes "$OLD"; AFTER=$(( NOW - BYTES + AFTER ))
    fi
    if [ "$AFTER" -gt "$CLAUDE_MD_MAX" ] && [ "$AFTER" -gt "$NOW" ]; then
      echo "Blocked by guard hook: CLAUDE.md would be about $AFTER bytes, over its ceiling of $CLAUDE_MD_MAX. It loads on every request: replace or merge an existing rule, or make this one a hook or a skill." >&2
      exit 2
    fi
  fi
fi

# Edit|Write: protect secrets, lockfiles, and .git internals.
[ -z "$FILE" ] && exit 0
bn "$FILE"; BASE=$BN

# Allow the harmless env templates that are meant to be edited/committed.
case "$BASE" in
  .env.example|.env.template|.env.sample|.env.dist) exit 0 ;;
esac

case "$FILE" in
  */.git/*)
    echo "Blocked by guard hook: '$FILE' is inside .git/. Use git commands, don't hand-edit repo internals." >&2
    exit 2 ;;
esac

case "$BASE" in
  .env|*.env|.env.*|credentials.json)
    echo "Blocked by guard hook: '$BASE' looks like a secrets file. Edit it manually if intended." >&2
    exit 2 ;;
  package-lock.json|yarn.lock|pnpm-lock.yaml|poetry.lock|uv.lock|Cargo.lock|composer.lock|Gemfile.lock)
    echo "Blocked by guard hook: '$BASE' is a lockfile. Change dependencies via the package manager, not by editing the lockfile." >&2
    exit 2 ;;
esac
exit 0
