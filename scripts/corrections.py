"""Raw signals of what Claude got wrong in the last N days, for the weekly setup review.

Four sources: user turns that read as corrections (the ratchet mod's prefilter), turns the user
stopped with Esc (the transcript's interrupt marker), tool calls a hook blocked, and memories
saved in the window (their Why line usually names the mistake).
Usage: python corrections.py [days] [projects_dir]
"""
import json, os, re, sys, time
from collections import Counter

sys.stdout.reconfigure(encoding="utf-8")
DAYS = int(sys.argv[1]) if len(sys.argv) > 1 else 7
ROOT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.expanduser("~"), ".claude", "projects")
# keep in step with CORRECTION in mods/ratchet/hooks/register.ts
CORRECTION = re.compile(
    r"^\s*(no|nope|wrong)\b|\b(don'?t|do not|stop|again|wrong|never|i told you|i said|not what i|that'?s not|why did you)\b"
    r"|תפסיק|שוב|אמרתי|לא נכון|אל תעשה", re.I)
# an unclosed paste runs to the end of the turn
PASTE = re.compile(r"<pasted_content[^>]*>(?:.*?</pasted_content>|.*)", re.S)
BLOCK = re.compile(r"Blocked by ([\w-]+ hook)[:.]?\s*([^.\n]{0,90})")
SKIP = ("ab-fixture-", "-probe-repo")
INTERRUPT = "[Request interrupted by user"
cutoff = time.time() - DAYS * 86400


def text_of(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(b.get("text", "") for b in content if isinstance(b, dict) and b.get("type") == "text")
    return ""


def one_line(s, n):
    return re.sub(r"\s+", " ", s).strip()[:n]


corrections, blocks, memories, sessions = [], Counter(), [], 0
# a resumed or forked session copies earlier rows, so an interrupt counts once per uuid
interrupts, seen = [], set()
for d in sorted(os.listdir(ROOT)):
    pdir = os.path.join(ROOT, d)
    if any(s in d for s in SKIP) or not os.path.isdir(pdir):
        continue
    mdir = os.path.join(pdir, "memory")
    if os.path.isdir(mdir):
        for f in sorted(os.listdir(mdir)):
            p = os.path.join(mdir, f)
            if f.endswith(".md") and f != "MEMORY.md" and os.path.getmtime(p) >= cutoff:
                why = next((l for l in open(p, encoding="utf-8", errors="replace") if l.lower().startswith("**why")), "")
                memories.append((time.strftime("%Y-%m-%d", time.localtime(os.path.getmtime(p))), d[-28:], f, one_line(why, 260)))
    for f in os.listdir(pdir):
        p = os.path.join(pdir, f)
        if not f.endswith(".jsonl") or os.path.getmtime(p) < cutoff:
            continue
        sessions += 1
        last_said, last_tool, waiting = "", "", None
        for line in open(p, encoding="utf-8", errors="replace"):
            try:
                e = json.loads(line)
            except ValueError:
                continue
            content = (e.get("message") or {}).get("content")
            if e.get("type") == "assistant":
                last_said = text_of(content).strip() or last_said
                uses = [b for b in content if isinstance(b, dict) and b.get("type") == "tool_use"] if isinstance(content, list) else []
                if uses:
                    i = uses[-1].get("input") or {}
                    last_tool = f"{uses[-1].get('name')} {one_line(str(i.get('command') or i.get('file_path') or i.get('prompt') or ''), 80)}"
                continue
            if e.get("type") != "user" or e.get("isMeta") or e.get("isCompactSummary"):
                continue
            for b in content if isinstance(content, list) else []:
                if isinstance(b, dict) and b.get("type") == "tool_result" and b.get("is_error"):
                    r = b.get("content")
                    r = " ".join(x.get("text", "") for x in r if isinstance(x, dict)) if isinstance(r, list) else r
                    m = BLOCK.search(r if isinstance(r, str) else "")
                    if m:
                        blocks[f"{m.group(1)}: {m.group(2).strip()}"] += 1
            # only turns a person typed: headless runs (sdk-cli) and task notifications are not corrections
            if e.get("entrypoint") == "sdk-cli" or (e.get("origin") or {}).get("kind", "human") != "human":
                continue
            t = PASTE.sub("[paste]", text_of(content)).strip()
            if t.startswith(INTERRUPT):
                key = e.get("uuid") or line
                if key not in seen:
                    seen.add(key)
                    kind = "tool" if t.startswith(INTERRUPT + " for tool use") else "turn"
                    did = last_tool if kind == "tool" else "..." + one_line(last_said, 10**6)[-160:]
                    waiting = [(e.get("timestamp") or "")[:10], d[-28:], kind, did, ""]
                    interrupts.append(waiting)
                # the user's own words can follow the marker in the same row
                t = t.split("]", 1)[1].strip()
            if t and waiting and not t.startswith("<"):
                waiting[4], waiting = one_line(t, 160), None
            # slash commands, injected notices and continuation summaries are not the user's words
            if not t or t.startswith("<") or "<command-name>" in t or t.startswith("This session is being continued"):
                continue
            if CORRECTION.search(t):
                corrections.append(((e.get("timestamp") or "")[:10], d[-28:], one_line(t, 220), one_line(last_said, 10**6)[-160:]))

print(f"## What Claude got wrong: raw signals ({sessions} sessions, last {DAYS} days)")
print("### User turns that read as corrections (date, project dir, user said, end of Claude's previous reply; a regex prefilter, so some are not corrections)")
for ts, d, t, before in sorted(corrections):
    print(f"{ts}\t{d}\tUSER: {t}\tCLAUDE BEFORE: ...{before}")
print("### Turns the user stopped with Esc (date, project dir, tool = a tool call or turn = a reply, what Claude was doing, what the user said next)")
for row in sorted(interrupts):
    print("\t".join(row[:4]) + f"\tNEXT: {row[4]}")
print("### Tool calls a hook blocked (count, hook: reason)")
for k, n in blocks.most_common(25):
    print(f"{n}\t{k}")
print("### Memories saved or edited in the window (date, project dir, file, Why line; a prune pass also edits old ones)")
for row in memories:
    print("\t".join(row))
