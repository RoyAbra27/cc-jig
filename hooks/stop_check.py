#!/usr/bin/env python3
"""Stop hook: send the session back once when code was edited after the last passing check."""
import json
import os
import re
import sys

CHECK = re.compile(
    r"(^|[;&|\s])(npm\s+(run\s+)?(test|verify[\w:-]*|lint|typecheck|build|check)\b|npx\s+(vitest|jest|tsc|eslint|playwright\s+test)\b"
    r"|tsc\b|vitest\b|jest\b|pytest\b|uv\s+run\s+(pytest|ruff|mypy)\b|ruff\s+check\b|mypy\b"
    r"|\./gradlew\s+\S*(test|assemble|build|check|lint)\w*|gradlew(\.bat)?\s+\S*(test|assemble|build|check|lint)\w*"
    r"|bash\s+\S*\.test\.sh\b|cargo\s+(test|check|build)\b|go\s+test\b|claude\s+plugin\s+(validate|test)\b)"
)
CODE = re.compile(r"\.(tsx?|[cm]?jsx?|py|kts?|java|gradle|sh|rs|go|swift|cs|rb|php|c|cc|cpp|h|sql)$", re.I)
CHUNK = 1 << 18
BOUNCE = "Code changed after the last passing check"
NOTICE = re.compile(r"<task-notification>.*?<tool-use-id>([^<]+)</tool-use-id>.*?<summary>([^<]*)</summary>", re.S)


def is_check(command):
    """A check proves something only when the command's exit status is the check's own."""
    lines = [l for l in command.strip().split("\n") if l.strip() and not l.lstrip().startswith("#")]
    if not lines:
        return False
    last = lines[-1]  # a multi-line command exits with its last line
    m = CHECK.search(last)
    if not m:
        return False
    pipefail = re.search(r"\bset\s+-\w*o\s+pipefail\b", "\n".join(lines[:-1]) + "\n" + last[: m.start()])
    parts = re.split(r"(;|&&|\|\||(?<![>&])&(?![>&]))", re.sub(r"'[^']*'|\"[^\"]*\"", "", last[m.end(1):]))
    # The check's own pipeline may feed a pipe only under pipefail, and after it only `&&` keeps its exit
    # status: `; echo done`, `|| true` and `& echo done` report something else.
    return (pipefail is not None or "|" not in parts[0]) and all(sep == "&&" for sep in parts[1::2])


def counts(path):
    p = path.replace("\\", "/")
    low = p.lower()
    if not CODE.search(p):
        return False
    if "/docs/" in "/" + low or "appdata/local/temp/claude/" in low or low.startswith("/tmp/claude"):
        return False
    return True


def real_user(rec):
    if rec.get("type") != "user" or rec.get("isMeta"):
        return False
    c = (rec.get("message") or {}).get("content")
    if isinstance(c, str):
        s = c.lstrip()
        return s != "" and (s[:1] != "<" or s.startswith(("<command-name>", "<command-message>")))
    if isinstance(c, list):
        return any(
            isinstance(b, dict) and b.get("type") == "text" and b.get("text", "").lstrip()[:1] not in ("<", "")
            for b in c
        )
    return False


def own_bounce(rec):
    """This gate's earlier feedback: the edits before it were sent back once already, so a turn that
    a task notification starts does not send them back again."""
    c = (rec.get("message") or {}).get("content")
    return (rec.get("type") == "user" and rec.get("isMeta") is True and isinstance(c, str)
            and c.startswith("Stop hook feedback:") and BOUNCE in c)


def notice(rec):
    """Text of a background task's notice: a user record that starts a turn, or a command queued mid-turn."""
    a = rec.get("attachment") or {}
    if rec.get("type") == "attachment" and a.get("type") == "queued_command":
        return str(a.get("prompt") or "")
    c = (rec.get("message") or {}).get("content")
    return c if rec.get("type") == "user" and isinstance(c, str) else ""


def last_turn(path):
    """Records after the last real user message or this gate's last bounce, in file order. Reads backwards in chunks, never the whole file."""
    out = []
    with open(path, "rb") as f:
        pos = f.seek(0, 2)
        tail = b""
        while pos > 0:
            n = min(CHUNK, pos)
            pos -= n
            f.seek(pos)
            buf = f.read(n) + tail
            lines = buf.split(b"\n")
            tail = lines[0] if pos > 0 else b""
            for raw in reversed(lines[1:] if pos > 0 else lines):
                raw = raw.strip()
                if not raw:
                    continue
                if not (raw[:1] == b"{" and raw[-1:] == b"}"):
                    raise ValueError("broken line")
                if b'"type":"user"' not in raw and b'"type":"assistant"' not in raw and b'"type":"queued_command"' not in raw:
                    continue
                rec = json.loads(raw)
                if rec.get("isSidechain"):
                    continue
                if real_user(rec) or own_bounce(rec):
                    out.reverse()
                    return out
                out.append(rec)
    out.reverse()
    return out


def unchecked_files(records):
    # files: (edit number, path); bg: id of a running background check -> edit number when it started.
    # Its notice ends the wait; only exit code 0 clears, and only the edits made before it started.
    files, checks, bg, n = [], set(), {}, 0
    for rec in records:
        m = NOTICE.search(notice(rec))
        if m and m.group(1) in bg:
            start = bg.pop(m.group(1))
            if m.group(2).endswith("(exit code 0)"):
                files = [f for f in files if f[0] >= start]
        c = (rec.get("message") or {}).get("content")
        if not isinstance(c, list):
            continue
        for b in c:
            if not isinstance(b, dict):
                continue
            if b.get("type") == "tool_use":
                inp = b.get("input") or {}
                if b.get("name") in ("Edit", "Write", "NotebookEdit"):
                    fp = str(inp.get("file_path") or inp.get("notebook_path") or "")
                    if counts(fp):
                        files.append((n, fp))
                        n += 1
                elif b.get("name") in ("Bash", "PowerShell") and is_check(str(inp.get("command", ""))):
                    if inp.get("run_in_background"):
                        bg[b.get("id")] = n
                    else:
                        checks.add(b.get("id"))
            elif b.get("type") == "tool_result" and b.get("tool_use_id") in checks and b.get("is_error") is not True:
                files = []
    # A check still running holds the bounce for what it covers; its notice starts a turn and decides.
    # ponytail: a background check that never ends (watch mode) holds it until the next user message.
    if bg:
        files = [f for f in files if f[0] >= max(bg.values())]
    return [fp for _, fp in files]


def main():
    # Fail open: this is a reminder, so any problem means no output and exit 0.
    try:
        data = json.loads(sys.stdin.read())
        if data.get("stop_hook_active"):
            return
        files = unchecked_files(last_turn(data["transcript_path"]))
        if not files:
            return
        names = ", ".join(list(dict.fromkeys(os.path.basename(x) for x in files))[-3:])
        reason = (
            BOUNCE + " (%s). Run the project's check (only `&&` may follow it) and paste the result, "
            "or say in one line why no check applies, then stop." % names
        )
        print(json.dumps({"decision": "block", "reason": reason[:299]}))
    except Exception:
        return


if __name__ == "__main__":
    main()
