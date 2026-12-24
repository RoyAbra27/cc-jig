"""The prompt files (CLAUDE.md, the router, skills, agents) checked as data. Run: bash hooks/text.test.sh

These checks replace prose rules that said "keep these in step": names resolve, required files exist,
and the text that loads on every request has a ceiling. Prints one FAIL line per problem, exits 1 on any.
lint-on-save.sh runs this after an edit to a prompt file, so it has to stay one fast process.
"""
import json, os, re, subprocess, sys

R = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# bytes; injected at every session start (the second one only inside Orca)
ROUTER_MAX = {"skill-router.md": 5600, "skill-router.orca.md": 1500}
DESC_MAX = 12000  # bytes; our skill and agent descriptions are listed on every request (third-party ones not counted)
TOOLS = {"agent-browser", "claude-in-chrome", "close", "orca", "ponytail-review"}  # bare router names that are not skills here
fails = []


def read(*parts):
    with open(os.path.join(R, *parts), encoding="utf-8") as f:
        return f.read()


def frontmatter(text):
    out = {}
    lines = text.split("\n")
    if not lines or not lines[0].startswith("---"):
        return out
    for line in lines[1:]:
        if line.startswith("---"):
            break
        key, sep, value = line.partition(": ")
        if sep and re.fullmatch(r"[A-Za-z-]+", key):
            out[key] = value.strip()
    return out


def exists(*parts):
    return os.path.exists(os.path.join(R, *parts))


def is_link(path):
    # a junction is Windows only, and Python before 3.12 has no name for it
    return os.path.islink(path) or getattr(os.path, "isjunction", os.path.islink)(path)


# Third-party skills are installed from upstream and git-ignored; everything else under skills/ is ours.
third = set(re.findall(r"^/skills/([a-z0-9-]+)/$", read(".gitignore"), re.M)) - {"synced"}
# Skills another program installs (the Orca app): ignored by name without a trailing slash, or a link.
foreign = set(re.findall(r"^/skills/([a-z0-9-]+)$", read(".gitignore"), re.M))
skills_dir = os.path.join(R, "skills")
own_skills = set()
listing = 0
for name in sorted(os.listdir(skills_dir)) if os.path.isdir(skills_dir) else []:
    if name in third | foreign or name == "synced" or name.endswith("-workspace") or not exists("skills", name, "SKILL.md"):
        continue
    if is_link(os.path.join(skills_dir, name)):
        continue
    own_skills.add(name)
    text = read("skills", name, "SKILL.md")
    fm = frontmatter(text)
    if fm.get("name") != name:
        fails.append(f"skills/{name}: frontmatter name is not the folder name")
    if not fm.get("description"):
        fails.append(f"skills/{name}: no description")
    listing += len(fm.get("description", "").encode("utf-8"))
    try:
        json.loads(read("skills", name, "evals", "evals.json"))
    except (OSError, ValueError):
        fails.append(f"skills/{name}: evals/evals.json is missing or not JSON (a skill ships with its eval cases)")
    # A script the skill tells the reader to run has to exist.
    for script in sorted(set(re.findall(r"(?<![\w/.-])(scripts/[\w.-]+\.(?:py|sh))", text))):
        if not exists("skills", name, script) and not exists(script):
            fails.append(f"skills/{name}: names {script}, which does not exist")

agents_dir = os.path.join(R, "agents")
own_agents = set()
for file in sorted(os.listdir(agents_dir)) if os.path.isdir(agents_dir) else []:
    name = file[:-3]
    if not file.endswith(".md") or name.startswith("impeccable-"):
        continue
    own_agents.add(name)
    fm = frontmatter(read("agents", file))
    if fm.get("name") != name:
        fails.append(f"agents/{file}: frontmatter name is not the file name")
    if not fm.get("description"):
        fails.append(f"agents/{file}: no description")
    listing += len(fm.get("description", "").encode("utf-8"))
if listing > DESC_MAX:
    fails.append(f"skill and agent descriptions are {listing} bytes, over {DESC_MAX}: they are listed on every request, so trim one before adding one")

# Router: every bare name it tells Claude to reach for exists. Plugin skills (name:skill) and slash commands
# are not checked. One direction only: whether a skill needs a row is a judgment the weekly review covers.
# skill-router.orca.md has no table, so there every bare name counts.
for file, limit in ROUTER_MAX.items():
    if not exists("hooks", file):
        continue
    router = read("hooks", file)
    known = own_skills | own_agents | third | foreign | TOOLS
    named = set() if "|---" in router else set(re.findall(r"`([a-z][a-z0-9-]*)`", router))
    for line in router.split("\n"):
        cells = line.strip().strip("|").split("|")
        if len(cells) >= 2 and cells[0].strip() not in ("Situation", "") and set(cells[0].strip()) - {"-"}:
            named |= set(re.findall(r"`([a-z][a-z0-9-]*)`", cells[1]))
    for name in sorted(named - known):
        fails.append(f"{file} names `{name}`, which is not a skill or agent here (renamed or removed?)")
    size = len(router.encode("utf-8"))
    if size > limit:
        fails.append(f"{file} is {size} bytes, over {limit}: it loads on every request, so merge or cut a row before adding one")

# Third-party skills: an ignore line, an install line and a README credit go together.
install, readme = read("scripts", "install-skills.sh"), read("README.md")
for name in sorted(third):
    if name not in install:
        fails.append(f"{name} is git-ignored as third-party but scripts/install-skills.sh does not install it")
    if name not in readme:
        fails.append(f"{name} is installed from upstream but has no credit in README.md")
# The other direction: a catalog skill without its ignore line would get committed into this public repo.
for name in sorted(set(re.findall(r"--skill ([a-z0-9-]+)", install)) - third):
    fails.append(f"scripts/install-skills.sh installs {name} but .gitignore has no /skills/{name}/ line")

# Questions are denied by default (no-questions.sh), so no prompt file may route a decision through the dialog,
# and skills hidden from the skill list need the router sentence that says how to open them.
ours = [("skills", name, "SKILL.md") for name in sorted(own_skills)] + [
    (d, f) for d in ("commands", "agents") if exists(d) for f in sorted(os.listdir(os.path.join(R, d)))
    if f.endswith(".md") and not f.startswith("impeccable-")
]
for parts in ours:
    if "AskUserQuestion" in read(*parts):
        fails.append(f"{'/'.join(parts)} tells Claude to use AskUserQuestion, which no-questions.sh denies by default")
if exists("settings.json") and json.loads(read("settings.json")).get("skillOverrides") and "your skill list lacks" not in read("hooks", "skill-router.md"):
    fails.append("settings.json hides skills (skillOverrides) but skill-router.md no longer says how to open one")

tracked = subprocess.run(["git", "-C", R, "ls-files"], capture_output=True, text=True).stdout.split("\n")
EM = chr(0x2014)
for path in tracked:
    if not path.endswith((".md", ".sh", ".py", ".ts", ".js", ".json", ".yml")) or not exists(path):
        continue
    try:
        text = read(path)
    except UnicodeDecodeError:
        continue
    # guard.sh checks new Edit/Write content only; this catches an em-dash that arrived another way.
    if EM in text:
        fails.append(f"em-dash in {path}")
    if not path.endswith(".md"):
        continue
    # ~/.claude/<path> references in prompt files point at files that exist (third-party folders excepted).
    for ref in sorted(set(re.findall(r"~/\.claude/((?:skills|scripts|hooks|commands|agents|workflows)/[\w./-]*[\w-])", text))):
        parts = ref.split("/")
        if parts[0] == "skills" and len(parts) > 1 and parts[1] in third:
            continue
        if not exists(ref):
            fails.append(f"{path} points at ~/.claude/{ref}, which does not exist")

# CLAUDE.md loads on every request. guard.sh blocks an Edit or Write that grows it past the ceiling; this
# keeps the two in step and catches a change made another way.
found = re.search(r"^CLAUDE_MD_MAX=(\d+)", read("hooks", "guard.sh"), re.M)
if not found:
    fails.append("guard.sh has no CLAUDE_MD_MAX")
elif exists("CLAUDE.md") and os.path.getsize(os.path.join(R, "CLAUDE.md")) > int(found.group(1)):
    fails.append(f"CLAUDE.md is over CLAUDE_MD_MAX ({found.group(1)} bytes): a new rule replaces or merges an old one, or becomes a hook or a skill")

# Words a hook matches on have to stay in the skill that tells Claude to write them.
for skill, hook, word in (("plan-redteam", "plan-redteam-gate.sh", "## Red team"), ("video-iteration", "costly_loop.py", "# final")):
    if skill in own_skills and not (word in read("skills", skill, "SKILL.md") and word in read("hooks", hook)):
        fails.append(f"{skill}: the skill and hooks/{hook} no longer agree on the '{word}' marker")

for line in fails:
    print("FAIL", line)
if not fails:
    print("text: all checks pass")
sys.exit(1 if fails else 0)
