"""Join agent rows with fixes.tsv, check every evidence quote against the batch files, and tally.
Usage: tally_rows.py <rows.txt> <batches dir> <repo> [old-code cutoff] [restack cutoff]
Cutoffs are ISO dates with an offset: origin commits before the first count as old code; fixes before the
second fall in a period whose dates a restack flattened. Leave them out when neither applies."""
import collections, csv, datetime, glob, os, re, subprocess, sys

rows_path, bdir, repo = sys.argv[1], sys.argv[2], sys.argv[3]


def norm(t):
    return re.sub(r"\s+", " ", t).strip().lower()


blocks = {}
for p in sorted(glob.glob(os.path.join(bdir, "batch-*.md"))):
    for part in open(p, encoding="utf-8").read().split("## COMMIT ")[1:]:
        blocks[part.split("\n", 1)[0].strip()] = norm(part)

det = {r["sha"]: r for r in csv.DictReader(open(os.path.join(bdir, "fixes.tsv"), encoding="utf-8"), delimiter="\t", quoting=csv.QUOTE_NONE)}


def adate(sha):
    out = subprocess.run(["git", "-C", repo, "show", "-s", "--format=%aI", sha], capture_output=True, text=True).stdout.strip()
    return datetime.datetime.fromisoformat(out)


OLD = datetime.datetime.fromisoformat(sys.argv[4]) if len(sys.argv) > 4 else None
STACK = datetime.datetime.fromisoformat(sys.argv[5]) if len(sys.argv) > 5 else None
rows, missing_quotes = [], []
for line in open(rows_path, encoding="utf-8"):
    f = [x.strip() for x in line.rstrip("\n").split(" | ")]
    if len(f) != 9:
        print("BAD ROW", len(f), line[:60])
        continue
    sha, symptom, cls, kind, found, catch, same, evid, conf = f
    quotes = re.findall(r'"([^"]{8,})"', evid)
    ok = bool(quotes) and all(norm(q) in blocks.get(sha, "") for q in quotes)
    if not ok:
        # tolerate a quote that itself contains quotes: fall back to the longest quote-free fragment
        frags = [x for x in re.split(r'["()]', evid) if len(x.strip()) > 14]
        ok = any(norm(x) in blocks.get(sha, "") for x in frags)
    if not ok:
        missing_quotes.append(sha)
    d = det.get(sha)
    if d is None:
        print("unknown sha (not in fixes.tsv):", sha)
        continue
    fdate = adate(sha)
    if d["origin_sha"] == "-":
        age = "no origin"
    else:
        o = adate(d["origin_sha"])
        if OLD and o < OLD:
            age = "A old code (before the cutoff)"
        elif STACK and fdate < STACK:
            age = "B inside restacked period (dates flattened)"
        else:
            days = (fdate - o).total_seconds() / 86400
            age = "C1 recent code, fixed same day" if days < 1 else ("C2 recent code, fixed later, version bump between" if int(d["bumps_between"]) > 0 else "C3 recent code, fixed later, no bump between")
    rows.append(dict(sha=sha, cls=cls.replace("+MULTI", ""), multi="+MULTI" in cls, kind=kind, found=found, catch=catch, same=same, conf=conf, scope=d["scope"], age=age, origin_kind=d["origin_kind"], symptom=symptom))

n = len(rows)
print("rows:", n, "| shas matching export:", sum(1 for r in rows if r["sha"] in det), "| distinct:", len({r["sha"] for r in rows}))
print("evidence quote not found in that commit's block:", len(missing_quotes), missing_quotes)
for key in ("cls", "kind", "found", "catch", "conf", "age", "origin_kind"):
    print(f"\n## {key}")
    for k, v in collections.Counter(r[key] for r in rows).most_common():
        print(f"{v}\t{100 * v / n:.0f}%\t{k}")
print("\nbundled (+MULTI):", sum(r["multi"] for r in rows))
print("rows naming a same_as sibling:", sum(r["same"] != "NONE" for r in rows))
print("\n## class x catchable_by")
x = collections.Counter((r["cls"], r["catch"]) for r in rows)
for (a, b), v in sorted(x.items(), key=lambda t: -t[1]):
    print(f"{v}\t{a}\t{b}")
print("\n## class x fix_kind")
for (a, b), v in sorted(collections.Counter((r["cls"], r["kind"]) for r in rows).items(), key=lambda t: -t[1]):
    print(f"{v}\t{a}\t{b}")
print("\n## class x age")
for (a, b), v in sorted(collections.Counter((r["cls"], r["age"][:2]) for r in rows).items()):
    print(f"{v}\t{a}\t{b}")
print("\n## STATE rows")
for r in rows:
    if r["cls"] == "STATE":
        print(r["sha"], r["scope"], r["kind"], r["catch"], r["age"][:2], "|", r["symptom"])
