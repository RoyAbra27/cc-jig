"""Freeze every test in a git repo's tracked test files into a numbered list.

Usage (from the repo root):
    python extract_tests.py OUT_DIR [--root REPO] [--only PATH ...] [--exclude GLOB ...]

Writes OUT_DIR/tests.jsonl (id, file, line, end, name, suite, flags) and OUT_DIR/suite-<dir>.md
(each test's full source with its flags, for reading). Prints counts per suite and per flag.

Test files: test_*.py, *_test.py, *.spec.ts/js, *.test.ts/js, *.e2e-spec.ts. Python tests are found
with ast (functions and methods named test_*); TS/JS tests by it(/test( lines with brace matching,
so a brace inside a string can cut a block short: the source in the suite file shows it.
Flags are hints for where to look first, never verdicts. conftest.py / setup files that skip whole
suites are listed in the summary, since a silent module skip makes every test in it look green.
"""
import argparse, ast, fnmatch, json, os, re, subprocess
from collections import Counter

PY_TEST = re.compile(r"(^|/)(test_[^/]*|[^/]*_test)\.py$")
TS_TEST = re.compile(r"\.(spec|test|e2e-spec)\.(ts|tsx|js|mjs)$")
SKIP_DIRS = ("node_modules/", "dist/", "build/", ".venv/", "__pycache__/")
TS_START = re.compile(r"^\s*(it|test)(\.(skip|only|todo|each\([^)]*\)))?\s*\(")
FLAGS = {
    "xfail": r"xfail|\.fails\(",
    "skip": r"\bskip(If|Unless|if)?\b|pytest\.skip\(|\.skip\(|\.todo\(",
    "only": r"\.only\(",
    "sleep": r"\bsleep\(|setTimeout\(|waitForTimeout",
    "retry": r"\b(retry|retries|flaky|rerun)\b",
    "broad-raises": r"raises\(\s*(Exception|BaseException)\b|toThrow\(\s*\)",
    "swallow": r"except[^\n:]*:\s*\n\s*pass\b|except[^\n:]*:\s*pass\b|catch\s*(\([^)]*\))?\s*\{\s*\}",
    "loose-assert": r"assert\s+len\([^\n]*\)\s*(>|>=)\s*[01]\b|is not None\s*$|toBeTruthy\(\)|toBeDefined\(\)"
                    r"|toBeGreaterThan\(0\)|^\s*assert\s+[\w.\[\]'\"]+\s*$",
    "mock": r"mock\.patch|\bpatch\(|MagicMock|monkeypatch\.setattr|vi\.mock|vi\.spyOn|jest\.mock",
}
ASSERTS = re.compile(r"\bassert\b|expect\(|raises\(|assert[A-Z_]\w*\(|self\.assert|assertRaises|\.should\b")
SUITE_SKIP = re.compile(r"pytest\.skip\(|pytestmark\s*=.*skip|skipif|describe\.skip|\.skipIf\(")


def tracked(root):
    out = subprocess.run(["git", "ls-files"], cwd=root, capture_output=True, text=True, check=True).stdout
    return [p for p in out.splitlines() if not any(d in p for d in SKIP_DIRS)]


def flags_for(src):
    f = [k for k, rx in FLAGS.items() if re.search(rx, src, re.M)]
    if not ASSERTS.search(src):
        f.append("no-assert")
    return f


def py_tests(path, src):
    try:
        tree = ast.parse(src)
    except SyntaxError:
        return
    lines = src.splitlines()

    def emit(node, prefix, cls_src=""):
        start = min([d.lineno for d in node.decorator_list] + [node.lineno])
        body = "\n".join(lines[start - 1: node.end_lineno])
        yield start, node.end_lineno, prefix + node.name, body, flags_for(body + "\n" + cls_src)

    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name.startswith("test"):
            yield from emit(node, "")
        elif isinstance(node, ast.ClassDef):
            cls_src = "\n".join(lines[(min([d.lineno for d in node.decorator_list] + [node.lineno])) - 1: node.lineno])
            for m in node.body:
                if isinstance(m, (ast.FunctionDef, ast.AsyncFunctionDef)) and m.name.startswith("test"):
                    yield from emit(m, node.name + ".", cls_src)


def ts_tests(path, src):
    lines = src.splitlines()
    i = 0
    while i < len(lines):
        m = TS_START.match(lines[i])
        if not m:
            i += 1
            continue
        depth, j, opened = 0, i, False
        while j < len(lines):
            depth += lines[j].count("(") + lines[j].count("{") - lines[j].count(")") - lines[j].count("}")
            opened = opened or "{" in lines[j] or ")" in lines[j]
            if opened and depth <= 0:
                break
            j += 1
        body = "\n".join(lines[i: j + 1])
        name = re.search(r"\(\s*(['\"`])(.*?)\1", lines[i])
        yield i + 1, j + 1, name.group(2) if name else lines[i].strip()[:60], body, flags_for(body)
        i += 1  # nested it() inside describe bodies are found on their own lines


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--root", default=".")
    ap.add_argument("--only", nargs="*", default=[], help="path prefixes to keep")
    ap.add_argument("--exclude", nargs="*", default=[])
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    rows, suites, suite_skips = [], {}, []
    for p in tracked(a.root):
        if a.only and not any(p.startswith(o) for o in a.only):
            continue
        if any(fnmatch.fnmatch(p, g) for g in a.exclude):
            continue
        full = os.path.join(a.root, p)
        base = p.rsplit("/", 1)[-1]
        if base in ("conftest.py", "setup.ts", "vitest.setup.ts") or base.startswith("vitest.config"):
            if SUITE_SKIP.search(open(full, encoding="utf-8", errors="replace").read()):
                suite_skips.append(p)
            continue
        if PY_TEST.search(p):
            gen = py_tests
        elif TS_TEST.search(p):
            gen = ts_tests
        else:
            continue
        src = open(full, encoding="utf-8", errors="replace").read()
        if SUITE_SKIP.search(src):
            suite_skips.append(p)
        suite = p.split("/", 1)[0] if "/" in p else "."
        for start, end, name, body, fl in gen(p, src):
            r = {"id": f"T{len(rows) + 1:04d}", "file": p, "line": start, "end": end, "name": name, "suite": suite,
                 "flags": fl}
            rows.append(r)
            suites.setdefault(suite, []).append((r, body))
    with open(os.path.join(a.out, "tests.jsonl"), "w", encoding="utf-8") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    for suite, items in suites.items():
        with open(os.path.join(a.out, f"suite-{suite.replace('/', '_')}.md"), "w", encoding="utf-8") as f:
            for r, body in items:
                f.write(f"## {r['id']} {r['file']}:{r['line']} {r['name']}  flags: {', '.join(r['flags']) or '-'}\n")
                f.write("```\n" + body + "\n```\n\n")
    print(f"{len(rows)} tests")
    for s, n in Counter(r["suite"] for r in rows).most_common():
        print(f"  suite {s}: {n}")
    for fl, n in Counter(x for r in rows for x in r["flags"]).most_common():
        print(f"  flag {fl}: {n}")
    for p in suite_skips:
        print(f"  suite-level skip logic: {p}")


if __name__ == "__main__":
    main()
