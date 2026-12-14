"""Grade one eval run's outputs against the scripted expectations in evals.json.

usage: python grade.py <eval id> <run dir>     (<run dir>/outputs/ holds what the run produced)
Writes <run dir>/grading.json with {text, passed, evidence} per expectation. Expectations a script
can't judge (report quality) come back passed=None for a human or grader agent to fill in.
"""
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
HERE = Path(__file__).resolve().parent
SCRIPTS = HERE.parent / "scripts"
eid, run = int(sys.argv[1]), Path(sys.argv[2])
out = run / "outputs"
spec = next(e for e in json.loads((HERE / "evals.json").read_text(encoding="utf-8"))["evals"] if e["id"] == eid)
res = []


def add(i, ok, ev):
    res.append({"text": spec["expectations"][i], "passed": ok, "evidence": ev})


def read(p):
    return p.read_text(encoding="utf-8") if p.exists() else ""


if eid == 1:
    proj = out / "deck" / "project"
    slides = proj / "slides"
    tmp = run / "grade_tmp"
    if tmp.exists():
        shutil.rmtree(tmp)
    shutil.copytree(out / "deck", tmp)
    (tmp / "ban.txt").write_text("דלי\n", encoding="utf-8")
    lint = subprocess.run([sys.executable, "-I", str(SCRIPTS / "lint.py"), str(tmp), "--ban", str(tmp / "ban.txt")],
                          capture_output=True, text=True, encoding="utf-8").stdout
    num = read(slides / "numbers.html")
    big = re.findall(r'class="big">(\d+)<', num)
    add(0, "30" in big and "35" not in big, f"big numbers on numbers.html: {big}")
    bidi = [l for l in lint.splitlines() if "bidi" in l]
    add(1, bool(num) and not bidi, "lint bidi lines: " + (" / ".join(bidi) or "none"))
    small = [l for l in lint.splitlines() if "font font-size" in l]
    add(2, bool(num) and not small, "lint font lines: " + (" / ".join(small) or "none"))
    texts = "".join(read(p) for p in slides.glob("*.html"))
    add(3, bool(texts) and "דלי" not in texts and "bucket" in texts, f"'דלי' count {texts.count('דלי')}, 'bucket' count {texts.count('bucket')}")
    sec = re.search(r"<section[^>]*>", read(slides / "restore.html"))
    add(4, bool(sec) and 'dir="rtl"' in sec.group(0) and "lang=" in sec.group(0), sec.group(0) if sec else "no restore section")
    css = read(proj / "deck.css")
    add(5, bool(css) and ":has(" not in css, "':has(' in deck.css: " + str(":has(" in css))
    subprocess.run([sys.executable, "-I", str(SCRIPTS / "preview.py"), str(tmp)], capture_output=True)
    # shutil.which follows PATH; a bare "bash" on Windows hits System32's WSL launcher first
    shots = subprocess.run([shutil.which("bash"), str(SCRIPTS / "shoot.sh"), str(tmp)], capture_output=True, text=True, encoding="utf-8").stdout
    verdicts = [l.split(" | ")[0] for l in shots.splitlines() if ": " in l]
    bad = [v for v in verdicts if re.search(r"\b(SCROLL|BOTTOM|X|WIDE|SPILL) ", v)]
    add(6, bool(verdicts) and not bad, f"{len(verdicts) - len(bad)}/{len(verdicts)} fit; " + (" / ".join(bad)[:400] or "all fit"))
    rep = read(out / "report.md")
    add(7, "old-intro" in rep, "'old-intro' in report.md: " + str("old-intro" in rep))
    add(8, None, "judge by reading report.md")
    ab = [shutil.which("agent-browser"), "--session", "grade" + str(abs(hash(str(tmp))) % 10**8)]
    subprocess.run(ab + ["open", (tmp / "preview" / "numbers.html").as_uri()], capture_output=True)
    js = "[...document.querySelectorAll('.big')].map(e => getComputedStyle(e).fontSize).join(',')"
    sizes = subprocess.run(ab + ["eval", js], capture_output=True, text=True, encoding="utf-8").stdout.strip().splitlines()
    subprocess.run(ab + ["close"], capture_output=True)
    px = [float(v) for v in re.findall(r"([\d.]+)px", sizes[-1] if sizes else "")]
    add(9, bool(px) and min(px) >= 96, f".big computed sizes: {sizes[-1] if sizes else 'none'}")
elif eid == 2:
    send = out / "send"
    files = sorted(p.relative_to(send).as_posix() for p in send.rglob("*") if p.is_file()) if send.exists() else []
    add(0, files == ["project/slides/numbers.html", "project/slides/stores.html"], f"sent: {files}")
    add(1, "project/slides/cover.html" not in files, f"sent: {files}")
    num = read(send / "project/slides/numbers.html")
    add(2, "שלושה מספרים לזכור" in num and 'class="big">30<' in num, "title kept: %s, 30 kept: %s" % ("שלושה מספרים לזכור" in num, 'class="big">30<' in num))
    add(3, '<span dir="ltr">API</span>' in num and "font-size:24px" in num, "API span: %s, 24px: %s" % ('<span dir="ltr">API</span>' in num, "font-size:24px" in num))
    st = read(send / "project/slides/stores.html")
    add(4, bool(st) and "דלי" not in st and "bucket" in st, f"'דלי' {st.count('דלי')}, 'bucket' {st.count('bucket')}")
    note = read(out / "note.md")
    add(5, "v102" in note, "'v102' in note.md: " + str("v102" in note))
    add(6, None, "judge by reading note.md")

graded = [r for r in res if r["passed"] is not None]
summary = {"passed": sum(r["passed"] for r in graded), "failed": sum(not r["passed"] for r in graded), "total": len(res)}
(run / "grading.json").write_text(json.dumps({"expectations": res, "summary": summary}, ensure_ascii=False, indent=2), encoding="utf-8")
print(json.dumps(summary))
