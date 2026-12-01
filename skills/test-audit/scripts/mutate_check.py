"""Plant one bug at a time in source code, run the tests that should catch it, and restore the file.

Usage (from the repo root):
    python mutate_check.py SPEC.json [--out RESULTS.jsonl] [--timeout 600]

SPEC.json is a list of {"id", "file", "find", "replace", "cwd", "cmd", "runner"}:
  find/replace  exact text; `find` must occur exactly once in `file`, or the entry is refused
  cwd, cmd      where and how to run the tests (cmd is a list, e.g. ["uv","run","python","-m","pytest",
                "tests/test_x.py::test_y"]); the script appends the report flags itself
  runner        "pytest" or "vitest"
The same spec runs the PR gap check: `find` = the hunk's new text, `replace` = its old text.

Each distinct (cwd, cmd) first runs once unmutated. Results per entry:
  caught    the planted bug failed at least one test (the test is a Guard for it)
  missed    tests ran and all passed with the bug in place
  no-run    nothing ran: everything skipped or no test collected (database down, wrong node id)
  crashed   no assertion failed, only setup/collection errors (a migration that no longer applies, an
            import error): the mutation broke the harness, not the behavior; write a subtler one
  baseline  the tests already fail or skip without the bug, so this entry proves nothing
Only `caught` and `missed` are evidence. pytest only: a planted bug that raises inside a test body
counts as a failure, so read the `caught` rows of tests with no assert (they pass on "no exception").

Safety: a file with uncommitted changes is refused, the original bytes are written back in a
finally block and compared, and on a hard kill `git checkout -- <file>` restores it.
"""
import argparse, json, os, shutil, subprocess, sys, tempfile, xml.etree.ElementTree as ET


def run(cwd, cmd, runner, timeout):
    fd, rep = tempfile.mkstemp(suffix=".xml" if runner == "pytest" else ".json")
    os.close(fd)
    os.remove(rep)
    extra = ["--junitxml", rep, "-p", "no:cacheprovider", "-q"] if runner == "pytest" else \
        ["--reporter=json", f"--outputFile={rep}"]
    exe = shutil.which(cmd[0]) or cmd[0]
    # A same-size mutation written within the source's mtime granularity can load stale bytecode, so every run
    # gets an empty pycache.
    cache = tempfile.mkdtemp(prefix="mutpyc-")
    try:
        p = subprocess.run([exe, *cmd[1:], *extra], cwd=cwd, capture_output=True, text=True, timeout=timeout,
                           env={**os.environ, "PYTHONPYCACHEPREFIX": cache})
    except subprocess.TimeoutExpired:
        return {"ran": 0, "failed": 0, "skipped": 0, "error": "timeout"}
    finally:
        shutil.rmtree(cache, ignore_errors=True)
    if not os.path.exists(rep):
        return {"ran": 0, "failed": 0, "skipped": 0, "error": (p.stdout + p.stderr)[-400:]}
    try:
        if runner == "pytest":
            root = ET.parse(rep).getroot()
            suites = [root] if root.tag == "testsuite" else list(root)
            tot = sum(int(s.get("tests", 0)) for s in suites)
            bad = sum(int(s.get("failures", 0)) for s in suites)
            err = sum(int(s.get("errors", 0)) for s in suites)
            skp = sum(int(s.get("skipped", 0)) for s in suites)
        else:
            d = json.load(open(rep, encoding="utf-8"))
            tot, bad, err = d["numTotalTests"], d["numFailedTests"], d.get("numRuntimeErrorTestSuites", 0)
            skp = d.get("numPendingTests", 0) + d.get("numTodoTests", 0)
    finally:
        os.remove(rep)
    return {"ran": tot - skp, "failed": bad, "errors": err, "skipped": skp}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("spec")
    ap.add_argument("--out")
    ap.add_argument("--timeout", type=int, default=600)
    a = ap.parse_args()
    spec = json.load(open(a.spec, encoding="utf-8"))
    out = open(a.out, "a", encoding="utf-8") if a.out else None
    baselines = {}
    for e in spec:
        key = json.dumps([e["cwd"], e["cmd"]])
        res = {"id": e["id"], "file": e["file"]}
        if subprocess.run(["git", "diff", "--quiet", "HEAD", "--", e["file"]]).returncode != 0:
            res["result"] = "refused: file has uncommitted changes"
        else:
            raw = open(e["file"], "rb").read()
            find, repl = e["find"].encode(), e["replace"].encode()
            if raw.count(find) != 1:
                res["result"] = f"refused: find occurs {raw.count(find)} times"
            else:
                if key not in baselines:
                    baselines[key] = run(e["cwd"], e["cmd"], e["runner"], a.timeout)
                b = baselines[key]
                if b["ran"] == 0 or b["failed"] or b.get("errors"):
                    res.update(result="baseline", baseline=b)
                else:
                    try:
                        open(e["file"], "wb").write(raw.replace(find, repl))
                        r = run(e["cwd"], e["cmd"], e["runner"], a.timeout)
                    finally:
                        open(e["file"], "wb").write(raw)
                        assert open(e["file"], "rb").read() == raw, f"RESTORE FAILED: git checkout -- {e['file']}"
                    res.update(r)
                    res["result"] = ("no-run" if r["ran"] == 0 else "caught" if r["failed"] else
                                     "crashed" if r.get("errors") else "missed")
        line = json.dumps(res)
        print(line, flush=True)
        if out:
            out.write(line + "\n")
            out.flush()


if __name__ == "__main__":
    sys.exit(main())
