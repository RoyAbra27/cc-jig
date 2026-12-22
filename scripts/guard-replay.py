"""Replay the Bash and PowerShell commands Claude really ran through two guard.sh versions and list
every command whose verdict changed. Run it before committing a guard rule change.
Usage: python -I scripts/guard-replay.py <old guard.sh> [new guard.sh] [days=30] [projects dir]
A command from a subagent transcript is replayed with an agent_id, as the live hook gets it.
Old guard from main: git -C ~/.claude show main:hooks/guard.sh > <scratch>/guard-main.sh
Ceiling: the commit and push rules read the git state of the repo a command names as it is now,
not as it was then, so a verdict there can differ from the one the session got."""
import concurrent.futures, json, os, re, shutil, subprocess, sys, tempfile, time

sys.stdout.reconfigure(encoding="utf-8", errors="replace")  # Windows console is cp1252; commands hold Hebrew

HOME = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
old = sys.argv[1]
new = sys.argv[2] if len(sys.argv) > 2 else os.path.join(HOME, "hooks", "guard.sh")
days = int(sys.argv[3]) if len(sys.argv) > 3 else 30
root = sys.argv[4] if len(sys.argv) > 4 else os.path.join(HOME, "projects")
# on Windows a bare "bash" can resolve to the WSL launcher; take the PATH one (Git Bash)
BASH = shutil.which("bash")
ENV = {k: v for k, v in os.environ.items() if k != "CLAUDE_JOB_DIR"}
CWD = tempfile.mkdtemp(prefix="guard-replay-")

def verdict(guard, tool, cmd, sub=False):
    data = {"tool_name": tool, "tool_input": {"command": cmd}, **({"agent_id": "replay"} if sub else {})}
    p = subprocess.run([BASH, guard], input=json.dumps(data),
                       capture_output=True, text=True, encoding="utf-8", errors="replace", env=ENV, cwd=CWD)
    if p.returncode == 0:
        return "allow"
    m = re.search(r"Blocked by guard hook: ([^.,(]{0,70})", p.stderr)
    return m.group(1).strip() if m else f"exit {p.returncode}: {p.stderr.strip()[:70]}"

# a guard that can't run (wrong bash, bad path) would block nothing in both versions and report no change
for g in (old, new):
    assert verdict(g, "Bash", "rm -rf build") != "allow", f"{g} let rm -rf through: wrong bash ({BASH}) or path?"

cutoff, cmds = time.time() - days * 86400, set()
for dp, _, fs in os.walk(root):
    sub = "subagents" in dp.replace("\\", "/").split("/")
    for f in fs:
        path = os.path.join(dp, f)
        if not f.endswith(".jsonl") or os.path.getmtime(path) < cutoff:
            continue
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if '"tool_use"' not in line:
                    continue
                try:
                    content = json.loads(line).get("message", {}).get("content")
                except (json.JSONDecodeError, AttributeError):
                    continue
                for b in content if isinstance(content, list) else []:
                    if isinstance(b, dict) and b.get("type") == "tool_use" and b.get("name") in ("Bash", "PowerShell"):
                        c = (b.get("input") or {}).get("command")
                        if isinstance(c, str) and c.strip():
                            cmds.add((b["name"], c, sub))

def both(tc):
    return tc, verdict(old, *tc), verdict(new, *tc)

with concurrent.futures.ThreadPoolExecutor(8) as ex:
    rows = list(ex.map(both, sorted(cmds)))
shutil.rmtree(CWD, ignore_errors=True)

tally = {}
for _, o, n in rows:
    for side, v in (("old", o), ("new", n)):
        if v != "allow":
            tally.setdefault(v, {"old": 0, "new": 0})[side] += 1
print(f"### Guard replay: {len(rows)} distinct commands from {days} days, old={old} new={new}")
print("old\tnew\tblock reason")
for k, v in sorted(tally.items(), key=lambda kv: -max(kv[1].values())):
    print(f"{v['old']}\t{v['new']}\t{k}")
changed = [(tc, o, n) for tc, o, n in rows if o != n]
print(f"\n### Verdict changed ({len(changed)})")
for (tool, cmd, sub), o, n in changed:
    print(f"{o} -> {n}\t{'subagent ' if sub else ''}{tool}: {' '.join(cmd.split())[:200]}")
