"""Compaction handoff (added 2026-12-09): a session's working state survives a compaction.

Subcommands, each reading the hook JSON on stdin:
- remind (PostToolBatch): from REMIND_FROM tokens of context, and again at every further REMIND_STEP,
  ask the model to keep its handoff file current. Context size = the newest assistant usage in the
  transcript tail.
- keep (PreCompact): a keep-list for the summary writer (PreCompact stdout becomes summary instructions).
- save (PostCompact): append compact_summary to <handoff stem>.summaries.md.
- start (SessionStart): on compact, inject this session's handoff; on clear or startup, one line pointing
  at a recent handoff for this repo.
- newest <cwd> (no stdin): kind and path of the newest saved session, for /resume-session.
Files: handoffs sessions/auto/<repo>-<session8>.md (the model writes them), reminder state
state/compaction/<session_id>.json; both git-ignored. A session keeps the handoff it has even when its cwd
moves (find_handoff). Silent for subagents (agent_id) and without session_id. Fails open: any error exits 0
and prints nothing, since exit 2 blocks a compaction or stops the agent loop. Never rewrites a tool call.
Cases live in compaction.test.sh.
"""
import json, os, re, sys, time

# Tuned to the owner's local autoCompactWindow 250000 (compaction near 217K; that setting is not in this repo).
# With a larger window, reminders repeat every 40K up to the compaction; with a window under ~200K they never fire.
REMIND_FROM = 170_000
REMIND_STEP = 40_000
RESET_DROP = 50_000  # a drop this large means a compaction happened
TAIL = 262_144
TAIL_WIDE = 4_194_304
INJECT_CAP = 9_000  # SessionStart text past 10,000 characters is swapped for a file path and a preview
RECENT = 86_400
CONFIG = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
AUTO_DIR = os.path.join(CONFIG, "sessions", "auto")
STATE_DIR = os.path.join(CONFIG, "state", "compaction")
FIRST_LINE = "auto handoff, unverified"
HEADINGS = ["Goal", "Done (each with a commit, path or command)", "Ruled out and why",
            "Identifiers found (paths, names, ids, exact commands)", "In progress", "Remaining",
            "Constraints the user set"]


def fwd(p):
    return p.replace("\\", "/")


def session8(sid):
    return re.sub(r"[^\w-]", "_", sid[:8])


def read_input():
    try:
        d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except ValueError:
        return {}
    return d if isinstance(d, dict) else {}


def out(text):
    sys.stdout.buffer.write(text.encode("utf-8"))
    sys.stdout.buffer.flush()


def repo_name(cwd):
    """The main repository's folder name (shared by its worktrees and subfolders); outside git, cwd's name."""
    import subprocess
    cwd = cwd or "."
    name = ""
    try:
        r = subprocess.run(["git", "-C", cwd, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                           capture_output=True, timeout=10)
        g = r.stdout.decode("utf-8", "replace").strip().rstrip("/\\") if r.returncode == 0 else ""
        if g:
            base = os.path.basename(g)
            name = os.path.basename(os.path.dirname(g)) if base == ".git" else re.sub(r"\.git$", "", base)
    except (OSError, subprocess.SubprocessError):
        pass
    name = name or os.path.basename(os.path.abspath(cwd).rstrip("/\\"))
    return re.sub(r"[^\w.-]", "_", name)


def handoff_path(cwd, sid):
    return fwd(os.path.join(AUTO_DIR, "%s-%s.md" % (repo_name(cwd), session8(sid))))


def summaries_path(cwd, sid):
    return fwd(os.path.join(AUTO_DIR, "%s-%s.summaries.md" % (repo_name(cwd), session8(sid))))


def find_handoff(sid):
    """This session's existing handoff, whatever repo cwd is in now; the newest if several."""
    tail = "-%s.md" % session8(sid)
    try:
        found = [os.path.join(AUTO_DIR, n) for n in os.listdir(AUTO_DIR) if n.endswith(tail)]
        return fwd(max(found, key=os.path.getmtime)) if found else None
    except OSError:
        return None


def context_tokens(path):
    """Input + cache tokens of the newest assistant line with usage, from the file's tail; None if not found."""
    try:
        size = os.path.getsize(path)
        with open(path, "rb") as f:
            for tail in (TAIL, TAIL_WIDE):
                start = max(0, size - tail)
                f.seek(start)
                lines = f.read().split(b"\n")
                for line in reversed(lines[1:] if start else lines):  # a tail starts mid-line
                    if b'"usage"' not in line or b'"assistant"' not in line:
                        continue
                    try:
                        o = json.loads(line)
                        if o.get("type") != "assistant":
                            continue
                        u = o["message"]["usage"]
                        n = sum(u.get(k) or 0 for k in
                                ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
                    except (ValueError, KeyError, TypeError, AttributeError):
                        continue
                    if n > 0:
                        return n
                if not start:
                    return None
    except OSError:
        return None
    return None


def step(n):
    return -1 if n < REMIND_FROM else (n - REMIND_FROM) // REMIND_STEP


def remind(d):
    sid, tp = d.get("session_id"), d.get("transcript_path")
    if d.get("agent_id") or not sid or not tp:
        return None
    n = context_tokens(tp)
    if not n:
        return None
    sp = os.path.join(STATE_DIR, re.sub(r"[^\w-]", "_", sid) + ".json")
    try:
        last = json.load(open(sp, encoding="utf-8")).get("last")
    except (OSError, ValueError, AttributeError):
        last = None
    new = None if last is not None and n <= last - RESET_DROP else last
    fire = step(n) >= 0 and (new is None or step(n) > step(new))
    if fire:
        new = n
    if new != last:
        os.makedirs(STATE_DIR, exist_ok=True)
        tmp = "%s.tmp%d" % (sp, os.getpid())
        try:
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump({"last": new}, f)
            os.replace(tmp, sp)
        finally:
            if os.path.exists(tmp):
                os.remove(tmp)
    if not fire:
        return None
    path = find_handoff(sid) or handoff_path(d.get("cwd"), sid)
    return ("Context is at %dK tokens. Keep this session's handoff file current: %s. Read it first if it exists, "
            "then Edit or Write it, only if something new is worth keeping. Format: first line `%s`, then the "
            "headings %s. Keep it under 8,000 characters, it is re-injected after a compaction. Make it one write, "
            "then continue the task." % (n // 1000, path, FIRST_LINE, "; ".join("## " + h for h in HEADINGS)))


def keep_list(d):
    sid = d.get("session_id")
    if d.get("agent_id") or not sid:
        return None
    text = ("Keep the following in the summary, verbatim where possible:\n"
            "- these sections, under these headings: %s\n"
            "- every approach that was ruled out, with its reason\n"
            "- exact identifiers: paths, names, ids, commands\n"
            "- every file edited\n"
            "- the step in flight and its next action\n"
            "- every constraint the user set\n" % "; ".join("## " + h for h in HEADINGS))
    h = find_handoff(sid)
    if h:
        text += ("The handoff file %s is the source of truth for the work in progress: name its path in the "
                 "summary.\n" % h)
    return text


def save(d):
    sid = d.get("session_id")
    if d.get("agent_id") or not sid:
        return
    h = find_handoff(sid)
    target = h[:-3] + ".summaries.md" if h else summaries_path(d.get("cwd"), sid)
    os.makedirs(AUTO_DIR, exist_ok=True)
    summary = d.get("compact_summary")
    if not summary or not isinstance(summary, str):
        import subprocess
        cwd = d.get("cwd") or "."
        try:
            r = subprocess.run(["git", "-c", "core.quotePath=false", "-C", cwd, "status", "--short"],
                               capture_output=True, timeout=10)
            status = r.stdout.decode("utf-8", "replace") if r.returncode == 0 else "(git status failed)"
        except (OSError, subprocess.SubprocessError):
            status = "(git status failed)"
        summary = "(compact_summary was empty or missing; git status --short of %s:)\n%s" % (fwd(cwd), status)
    with open(target, "a", encoding="utf-8") as f:
        f.write("## %s %s\n\n%s\n\n" % (time.strftime("%Y-%m-%d %H:%M"), d.get("trigger") or "unknown",
                                       summary.rstrip("\n")))


def auto_handoffs(repo):
    """This repo's handoffs. A full match, so `proj-extra-*` never counts as `proj` and summaries never match."""
    pat = re.compile(re.escape(repo) + r"-[\w-]{8}\.md")
    try:
        return [fwd(os.path.join(AUTO_DIR, n)) for n in os.listdir(AUTO_DIR) if pat.fullmatch(n)]
    except OSError:
        return []


def start(d):
    sid, src = d.get("session_id"), d.get("source")
    if d.get("agent_id") or not sid:
        return None
    if src == "compact":
        h = find_handoff(sid)
        if not h:
            return None
        with open(h, encoding="utf-8", errors="replace") as f:
            body = f.read()
        if len(body) > INJECT_CAP:
            body = body[:INJECT_CAP] + "\n[cut at %s of %s characters: Read %s for the rest]" % (
                format(INJECT_CAP, ","), format(len(body), ","), h)
        return ("## Auto handoff for this session (unverified; source of truth for the work in progress): %s\n\n%s\n"
                % (h, body.rstrip("\n")))
    if src in ("clear", "startup"):  # a fresh start stays fresh: a pointer, never the content
        found = auto_handoffs(repo_name(d.get("cwd")))
        h = max(found, key=os.path.getmtime) if found else None
        if h and time.time() - os.path.getmtime(h) < RECENT:
            return ("Auto handoff from an earlier session in this repo, under 24 hours old: %s. /resume-session "
                    "reads it.\n" % h)
    return None


def newest(cwd):
    """(kind, path) of the newest curated session (/save-session) or auto handoff for cwd's repo."""
    sdir = os.path.join(CONFIG, "sessions")
    try:
        found = [("curated", fwd(os.path.join(sdir, n))) for n in os.listdir(sdir) if n.endswith(".md")]
    except OSError:
        found = []
    found = [c for c in found if os.path.isfile(c[1])] + [("auto", p) for p in auto_handoffs(repo_name(cwd))]
    return max(found, key=lambda c: os.path.getmtime(c[1])) if found else None


def main():
    try:
        cmd = sys.argv[1] if len(sys.argv) > 1 else ""
        if cmd == "newest":
            hit = newest(sys.argv[2]) if len(sys.argv) > 2 else None
            if hit:
                out("%s\t%s\n" % hit)
        elif cmd == "start":
            text = start(read_input())
            if text:
                out(text)
        elif cmd == "remind":
            text = remind(read_input())
            if text:
                out(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolBatch", "additionalContext": text}}))
        elif cmd == "keep":
            text = keep_list(read_input())
            if text:
                out(text)
        elif cmd == "save":
            save(read_input())
    except Exception:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
