"""Read-only on the repo: export each fix commit (message, diff, and where the lines it changes came from)
into batch files for classification, plus a TSV of the deterministic fields.
Usage: export_fixes.py <repo> <outdir> <batch size> [version file] [version pattern] [window days]
A fix commit is one whose subject starts with "fix" as a word (the same test as weekly-review.sh).
The version pair counts releases between a change and its fix (a line matching the pattern changed in that file),
e.g. app/build.gradle.kts versionName, or package.json '"version"'. Without them the count is 0.
The window is how many days back to look (default 60). Dates are author dates."""
import collections, datetime, os, re, subprocess, sys

if len(sys.argv) < 4 or sys.argv[1] in ("-h", "--help"):
    print(__doc__)
    sys.exit(0 if len(sys.argv) > 1 and sys.argv[1] in ("-h", "--help") else 2)
repo, outdir, bsize = sys.argv[1], sys.argv[2], int(sys.argv[3])
VERSION_FILE = sys.argv[4] if len(sys.argv) > 4 else None
VERSION_PATTERN = sys.argv[5] if len(sys.argv) > 5 else "version"
WINDOW = sys.argv[6] if len(sys.argv) > 6 else "60"
CODE = re.compile(r"\.(kt|java|xml|kts|gradle|pro|json|toml|properties|[cm]?[jt]sx?|py|sql|sh|ya?ml|css|html)$")
HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def git(*args):
    return subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, encoding="utf-8", errors="replace").stdout


def meta(sha):
    h, d, s = git("show", "-s", "--format=%h%x09%aI%x09%s", sha).strip().split("\t", 2)
    return h, datetime.datetime.fromisoformat(d), s


shas = []
for line in git("log", f"--since={WINDOW} days ago", "--no-merges", "--reverse", "--pretty=%H%x09%s").splitlines():
    sha, _, subj = line.partition("\t")
    if re.match(r"fix\b", subj, re.I):
        shas.append(sha)
rows, blocks = [], []
for sha in shas:
    h, when, subject = meta(sha)
    body = git("show", "-s", "--format=%b", sha).strip()
    files = [l.split("\t") for l in git("diff-tree", "--no-commit-id", "-r", "--numstat", sha).splitlines() if l]
    code_files = [f[2] for f in files if f[0] != "-" and CODE.search(f[2])]
    test_only = bool(code_files) and all(re.search(r"(^|/)(tests?|androidTest|__tests__)/|\.(test|spec)\.", f) for f in code_files)
    blamed = collections.Counter()
    added = removed = 0
    for f in code_files:
        cur = None
        for line in git("diff", "-U0", sha + "^", sha, "--", f).splitlines():
            m = HUNK.match(line)
            if not m:
                continue
            a, b = int(m.group(1)), int(m.group(2) if m.group(2) is not None else 1)
            d = int(m.group(4) if m.group(4) is not None else 1)
            added += d
            removed += b
            if b == 0:
                if a == 0:
                    continue
                rng = f"{a},{a}"
            else:
                rng = f"{a},{a + b - 1}"
            for bl in git("blame", "--porcelain", "-L", rng, sha + "^", "--", f).splitlines():
                bm = re.match(r"^([0-9a-f]{40}) \d+ \d+", bl)
                if bm:
                    blamed[bm.group(1)] += 1
    if blamed:
        culprit = blamed.most_common(1)[0][0]
        ch, cwhen, csubj = meta(culprit)
        days = (when - cwhen).total_seconds() / 86400
        bumps = len(git("log", "--pretty=%h", f"{culprit}..{sha}", "-G", VERSION_PATTERN, "--", VERSION_FILE).split()) if VERSION_FILE else 0
        origin_kind = "fix" if re.match(r"fix", csubj, re.I) else "feat" if re.match(r"feat", csubj, re.I) else "other"
        n_origins = len(blamed)
    else:
        ch, csubj, days, bumps, origin_kind, n_origins = "-", "-", -1.0, -1, "none", 0
    scope = (re.match(r"fix\(([^)]+)\)", subject, re.I) or [None, "-"])[1]
    rows.append((h, when.date().isoformat(), scope, len(code_files), added, removed, int(test_only), ch, origin_kind, f"{days:.1f}", bumps, n_origins, subject))
    patch = git("show", sha, "--format=", "-U6", "--", *code_files) if code_files else "(no code files changed)"
    plines = patch.splitlines()
    if len(plines) > 380:
        plines = plines[:380] + [f"... diff cut here, {len(plines) - 380} more lines not shown ..."]
    blocks.append(
        f"## COMMIT {h}\nSubject: {subject}\nDate: {when.date()}\nMessage body:\n{body or '(none)'}\n"
        f"Lines it changes were last written by: {ch} \"{csubj}\" ({days:.1f} days earlier; app version bumps in between: {bumps})\n"
        f"Files: {', '.join(code_files) or '(none)'}\n\n```diff\n" + "\n".join(plines) + "\n```\n"
    )

os.makedirs(outdir, exist_ok=True)
with open(os.path.join(outdir, "fixes.tsv"), "w", encoding="utf-8", newline="\n") as fh:
    fh.write("sha\tdate\tscope\tcode_files\tadded\tremoved\ttest_only\torigin_sha\torigin_kind\tdays_since_origin\tbumps_between\torigin_commits\tsubject\n")
    for r in rows:
        fh.write("\t".join(str(x) for x in r) + "\n")
n = 0
for i in range(0, len(blocks), bsize):
    n += 1
    path = os.path.join(outdir, f"batch-{n:02d}.md")
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(f"# Fix commits, batch {n} (oldest first)\n\n" + "\n".join(blocks[i:i + bsize]))
    print(f"batch-{n:02d}.md", len(blocks[i:i + bsize]), "commits", os.path.getsize(path), "bytes", "shas:", " ".join(r[0] for r in rows[i:i + bsize]))
print("commits:", len(rows))
