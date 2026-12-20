#!/usr/bin/env python3
"""Delete helper: the guard hook sends every recursive delete here.

usage: python scrub.py [--dry-run] PATH...
       python scrub.py --list
       python scrub.py --restore ENTRY

The shell has already expanded each PATH, so the real folder is judged:
  deleted   throwaway: session temp folders, plan ledgers, trash entries, folders
            in a repo that git can restore or that hold only caches; a clean
            linked worktree goes through `git worktree remove` (its branch stays)
  trashed   anything else that is not refused: moved to a trash kept 30 days,
            purged on every run; --list shows it, --restore puts it back;
            a worktree's links are removed first (their targets stay)
  refused   drive roots, home and its top folders, the current folder, git
            internals, ~/.claude except what it git-ignores, project checkouts,
            uncommitted or unpushed work, secret-shaped files
Every path is judged before anything changes: one refusal and nothing changes.
Exit 0 done, 1 refused, 2 stopped mid-way (the lines above it say what was done).
Test overrides: SCRUB_TEMP, SCRUB_HOME, SCRUB_TRASH.
"""
import sys

if sys.version_info < (3, 12):
    sys.exit("scrub.py needs Python 3.12 or newer")

import filecmp
import fnmatch
import os
import re
import shlex
import shutil
import stat
import subprocess
import tempfile
import time
from collections import namedtuple

KEEP_DAYS = 30
CACHE_NAMES = {"__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".playwright-mcp",
               "test-results", "node_modules", ".gradle", ".next", ".turbo", ".parcel-cache",
               "coverage", "htmlcov", ".tox", ".nyc_output", ".venv", "venv"}
SECRET_GLOBS = ("*.keystore", "*.jks", "*.p12", "*.pfx", "*.pem", "*.key", "*.ppk",
                "id_rsa*", "id_dsa*", "id_ecdsa*", "id_ed25519*", "credentials",
                "credentials*.json", "client_secret*.json", "service-account*.json",
                "keystore.properties", "signing.properties", ".netrc", ".pypirc")
SHARED_ENV = {".env.example", ".env.sample", ".env.template", ".env.dist"}
ENTRY_RE = re.compile(r"\d{8}-\d{6}-")
WIN = os.name == "nt"

HOME = os.path.realpath(os.environ.get("SCRUB_HOME") or os.path.expanduser("~"))
TEMP = os.path.realpath(os.environ.get("SCRUB_TEMP") or tempfile.gettempdir())
TRASH = os.path.realpath(os.environ.get("SCRUB_TRASH") or os.path.join(
    os.environ.get("LOCALAPPDATA") or os.path.expanduser("~/.local/share"), "claude-trash"))
GIT_ENV = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")}

Verdict = namedtuple("Verdict", "kind path reason size links", defaults=(0, ()))


def real(p):
    """Absolute path with the parent's links resolved; a final link stays a link."""
    if WIN and re.match(r"/[a-zA-Z](/|$)", p):  # Git Bash /c/... form
        p = p[1] + ":/" + p[3:]
    head, tail = os.path.split(os.path.abspath(p))
    return os.path.join(os.path.realpath(head), tail) if tail else os.path.realpath(head)


def key(p):
    return os.path.normcase(p)


def within(p, root):
    k, r = key(p), key(root).rstrip(os.sep)
    return k == r or k.startswith(r + os.sep)


def parts(p):
    return [x.lower() for x in re.split(r"[\\/]", p) if x]


def show(p):
    return p.replace("\\", "/") if WIN else p


def human(n):
    for unit in ("B", "KB", "MB"):
        if n < 1024:
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024
    return f"{n:.1f} GB"


def git(cwd, *args):
    try:
        r = subprocess.run(["git", "-C", cwd, "-c", "core.quotepath=false", *args], env=GIT_ENV,
                           capture_output=True, text=True, encoding="utf-8", errors="replace")
    except OSError as e:
        return 127, "", str(e)
    return r.returncode, r.stdout, r.stderr


def toplevel(d):
    if not os.path.isdir(d):
        return None
    rc, out, _ = git(d, "rev-parse", "--show-toplevel")
    return os.path.realpath(out.strip()) if rc == 0 and out.strip() else None


def linked_main(d):
    """The main checkout when d is the root of a linked worktree, else None."""
    rc, out, _ = git(d, "rev-parse", "--path-format=absolute", "--show-toplevel",
                     "--git-dir", "--git-common-dir")
    lines = out.splitlines()
    if rc or len(lines) < 3:
        return None
    top, gitdir, common = (os.path.realpath(x) for x in lines[:3])
    if key(top) != key(d) or key(gitdir) == key(common):
        return None
    rc, out, _ = git(d, "worktree", "list", "--porcelain")
    first = out.splitlines()[0] if out else ""
    return os.path.realpath(first[9:]) if rc == 0 and first.startswith("worktree ") else None


def lit(outer, p):
    return ":(literal)" + os.path.relpath(p, outer).replace("\\", "/")


def is_secret(name):
    n = name.lower()
    if n == ".env" or n.startswith(".env."):
        return n not in SHARED_ENV
    return any(fnmatch.fnmatchcase(n, g) for g in SECRET_GLOBS)


def in_cache(f, base):
    return any(x in CACHE_NAMES for x in parts(os.path.relpath(f, base)))


def walk(r, base):
    """Size, files, secret-shaped files outside caches, repo roots (folders holding .git),
    unreadable folders, links. Never enters links, junctions or .git."""
    size, files, secrets, repos, bad, links = 0, [], [], [], [], []
    if not os.path.isdir(r):
        files.append(r)
        if is_secret(os.path.basename(r)):
            secrets.append(r)
        return os.lstat(r).st_size, files, secrets, repos, bad, links
    stack = [r]
    while stack:
        d = stack.pop()
        try:
            with os.scandir(d) as it:
                for e in it:
                    if e.name.lower() == ".git":
                        repos.append(d)
                    elif e.is_symlink() or e.is_junction():
                        files.append(e.path)
                        links.append(e.path)
                    elif e.is_dir(follow_symlinks=False):
                        stack.append(e.path)
                    else:
                        size += e.stat(follow_symlinks=False).st_size
                        files.append(e.path)
                        if is_secret(e.name) and not in_cache(e.path, base):
                            secrets.append(e.path)
        except OSError:
            bad.append(d)
    return size, files, secrets, repos, bad, links


def busy(d, *args):
    """True when the git command fails or prints anything."""
    rc, out, _ = git(d, *args)
    return bool(rc or out.strip())


def repo_problem(d):
    if busy(d, "status", "--porcelain"):
        return "uncommitted or new files"
    if busy(d, "stash", "list"):
        return "a stash"
    rc, out, _ = git(d, "remote")
    if rc or not out.strip():
        return "no remote"
    if busy(d, "rev-list", "--branches", "HEAD", "--not", "--remotes"):
        return "commits not on any remote"
    return None


def worktree_problem(d, main, secrets, repos):
    if busy(d, "status", "--porcelain"):
        return f"the worktree {show(d)} has uncommitted or new files"
    if busy(d, "rev-list", "HEAD", "--not", "--branches", "--remotes", "--tags"):
        return f"the worktree {show(d)} has commits on no branch"
    for f in secrets:
        if within(f, d):
            twin = os.path.join(main, os.path.relpath(f, d))
            if not (os.path.isfile(twin) and filecmp.cmp(f, twin, shallow=False)):
                return f"{show(f)} differs from the main checkout's copy"
    for n in repos:
        if key(n) != key(d) and within(n, d):
            why = repo_problem(n)
            if why:
                return f"{show(n)}: {why}"
    return None


def changed(outer, r, nested):
    """First uncommitted or new path under r, ignoring nested repo roots (checked on their own)."""
    rc, out, err = git(outer, "status", "--porcelain", "-z", "-uall", "--", lit(outer, r))
    if rc:
        return err.strip() or "git status failed"
    skip = {key(d) for d in nested}
    for e in out.split("\0"):
        if len(e) > 3 and not (e[:2] == "??" and key(os.path.join(outer, e[3:].rstrip("/"))) in skip):
            return e[3:]
    return None


def location_refusal(r):
    if os.path.dirname(r) == r:
        return "a drive root"
    for root, what in ((HOME, "your home folder"), (TEMP, "the temp folder"),
                       (os.path.join(TEMP, "claude"), "the Claude temp folder"), (TRASH, "the trash"),
                       (os.path.realpath(os.getcwd()), "the current folder")):
        if within(root, r):
            return f"{what} or a folder holding it"
    if key(os.path.dirname(r)) == key(HOME):
        return "a top folder of your home"
    if ".git" in parts(r):
        return "git internals"
    return None


def is_throwaway(r):
    if within(r, TEMP):
        rel = parts(os.path.relpath(r, TEMP))
        if rel[0].startswith("tmp") or (rel[0] == "claude" and len(rel) >= 4):
            return True
    jobs = os.path.join(HOME, ".claude", "jobs")
    if within(r, jobs):
        rel = parts(os.path.relpath(r, jobs))
        if len(rel) >= 3 and rel[1] == "tmp":
            return True
    p = parts(r)
    return any(p[i:i + 2] == [".superpowers", "sdd"] for i in range(len(p) - 2))


def same_volume(r):
    t = TRASH
    while not os.path.exists(t) and os.path.dirname(t) != t:
        t = os.path.dirname(t)
    return os.lstat(r).st_dev == os.stat(t).st_dev


def classify(p):
    r = real(p)
    if not os.path.lexists(r):
        return Verdict("skip", r, "not there")
    why = location_refusal(r)
    if why:
        return Verdict("refuse", r, why)
    if os.path.islink(r) or os.path.isjunction(r):
        return Verdict("unlink", r, "a link; its target stays")
    if within(r, TRASH):
        return Verdict("delete", r, "already in the trash")
    parent = os.path.dirname(r)
    outer = toplevel(parent)
    # a folder inside a linked worktree is real work even in temp: the worktree holds a branch
    throwaway = is_throwaway(r) and not (outer and linked_main(outer))
    # the guard and its config are tracked there; ignored caches and copies follow the rules below
    claude = os.path.join(HOME, ".claude")
    if not throwaway and within(r, claude) and git(claude, "check-ignore", "-q", "--", os.path.relpath(r, claude))[0]:
        return Verdict("refuse", r, "inside ~/.claude and not git-ignored")
    size, files, secrets, repos, bad, links = walk(r, outer or parent)
    if bad:
        return Verdict("refuse", r, f"cannot read {show(bad[0])}")
    # git must remove a linked worktree of a repo kept elsewhere, or its registration and branch state go wrong
    for d in repos:
        main = linked_main(d)
        if main and not within(main, r):
            why = worktree_problem(d, main, secrets, repos)
            if why and links:
                why += (f"; remove links first: scrub.py {show(links[0])} keeps its target,"
                        " git worktree remove --force empties it")
            if why:
                return Verdict("refuse", r, why)
            if key(d) != key(r):
                return Verdict("refuse", r, f"holds the git worktree {show(d)}; remove that first")
            # git worktree remove deletes ignored files for good and empties what a junction points to
            # (Git for Windows, probed 2026-12-20): only caches, and no links, may go that way
            rc, out, _ = git(r, "ls-files", "-z")
            tracked = {key(os.path.normpath(os.path.join(r, f))) for f in out.split("\0") if f}
            copies = {key(f) for f in secrets}  # worktree_problem found each identical to the main checkout's
            if rc == 0 and not links and all(key(f) in tracked or key(f) in copies or in_cache(f, r) for f in files):
                return Verdict("worktree", r, f"a clean worktree of {show(main)}; its branch stays", size)
            if not same_volume(r):
                return Verdict("refuse", r, "on another drive than the trash")
            return Verdict("trash", r, f"a worktree of {show(main)} holding ignored files or links, kept {KEEP_DAYS} days;"
                           " its branch stays, a restore brings back the files only", size, links)
    if throwaway:
        return Verdict("delete", r, "throwaway", size)
    nested = [d for d in repos if key(d) != key(r)]
    root = len(nested) < len(repos)
    if root and not outer:
        return Verdict("refuse", r, "a project checkout")
    if nested and not outer:
        return Verdict("refuse", r, f"holds the project checkout {show(nested[0])}")
    for d in repos:
        why = repo_problem(d)
        if why:
            return Verdict("refuse", r, f"{show(d)}: {why}")
    if secrets:
        return Verdict("refuse", r, f"secret-shaped file {show(secrets[0])}")
    if outer and not root:
        what = changed(outer, r, nested)
        if what:
            return Verdict("refuse", r, f"uncommitted or new files ({what})")
        rc, out, _ = git(outer, "ls-files", "-z", "--", lit(outer, r))
        tracked = {key(os.path.normpath(os.path.join(outer, f))) for f in out.split("\0") if f}
        extra = [f for f in files if key(f) not in tracked]
        if rc == 0 and not nested and all(in_cache(f, outer) for f in extra):
            return Verdict("delete", r, "cache only" if extra else "git can restore it", size)
    if not same_volume(r):
        return Verdict("refuse", r, "on another drive than the trash")
    return Verdict("trash", r, f"kept {KEEP_DAYS} days", size)


def onexc(func, path, exc):
    if not isinstance(exc, PermissionError):
        raise exc
    for p in (path, os.path.dirname(path)):
        try:
            os.chmod(p, stat.S_IRWXU)
        except OSError:
            pass
    func(path)


def delete(r):
    if os.path.isdir(r):
        shutil.rmtree(r, onexc=onexc)
    else:
        try:
            os.remove(r)
        except PermissionError as e:
            onexc(os.remove, r, e)


def unlink(r):
    try:
        os.unlink(r)
    except OSError:
        os.rmdir(r)  # a directory link or junction: removes the link only


def trash(r):
    os.makedirs(TRASH, exist_ok=True)
    name = os.path.basename(r)
    entry = base = os.path.join(TRASH, f"{time.strftime('%Y%m%d-%H%M%S')}-{name}")
    n = 1
    while os.path.lexists(entry):
        n += 1
        entry = f"{base}-{n}"
    os.mkdir(entry)
    origin = os.path.join(entry, ".scrub-origin")
    with open(origin, "w", encoding="utf-8") as f:
        f.write(r)
    try:
        os.rename(r, os.path.join(entry, name))
    except OSError:
        os.remove(origin)
        os.rmdir(entry)
        raise
    return entry


def remove_worktree(r):
    main = linked_main(r)
    rc, _, err = git(main, "worktree", "remove", r)
    if rc:
        raise OSError(err.strip() or "git worktree remove failed")
    git(main, "worktree", "prune")


def entries():
    if not os.path.isdir(TRASH):
        return []
    return sorted(e.path for e in os.scandir(TRASH) if ENTRY_RE.match(e.name) and e.is_dir(follow_symlinks=False))


def purge():
    cutoff = time.time() - KEEP_DAYS * 86400
    for entry in entries():
        origin = os.path.join(entry, ".scrub-origin")
        try:
            if os.stat(origin if os.path.exists(origin) else entry).st_mtime < cutoff:
                shutil.rmtree(entry, onexc=onexc)
        except OSError as err:
            print(f"purge: {show(entry)}: {err}", file=sys.stderr)


def origin_of(entry):
    with open(os.path.join(entry, ".scrub-origin"), encoding="utf-8") as f:
        return f.read().strip()


def list_trash():
    now = time.time()
    for entry in entries():
        try:
            age = int((now - os.stat(os.path.join(entry, ".scrub-origin")).st_mtime) / 86400)
            print(f"{show(entry)}  {age}d  {show(origin_of(entry))}")
        except OSError:
            print(f"{show(entry)}  ?  ?")
    return 0


def restore(arg):
    entry = real(arg if os.path.dirname(arg) else os.path.join(TRASH, arg))
    if key(os.path.dirname(entry)) != key(TRASH) or not ENTRY_RE.match(os.path.basename(entry)):
        print(f"refused: {show(entry)}: not a trash entry (see --list)")
        return 1
    origin = origin_of(entry)
    if os.path.lexists(origin):
        print(f"refused: {show(origin)}: something is already there")
        return 1
    os.makedirs(os.path.dirname(origin), exist_ok=True)
    os.rename(os.path.join(entry, os.path.basename(origin)), origin)
    os.remove(os.path.join(entry, ".scrub-origin"))
    os.rmdir(entry)
    print(f"restored: {show(origin)}")
    return 0


def main(argv):
    for s in (sys.stdout, sys.stderr):
        s.reconfigure(encoding="utf-8", errors="replace")
    if argv == ["--list"]:
        purge()
        return list_trash()
    if len(argv) == 2 and argv[0] == "--restore":
        purge()
        return restore(argv[1])
    dry = argv[:1] == ["--dry-run"]
    paths = argv[1:] if dry else argv
    if paths[:1] == ["--"]:
        paths = paths[1:]
    if not paths or any(p.startswith("-") for p in paths):
        print(__doc__)
        return 2
    verdicts = []
    for p in paths:
        try:
            verdicts.append(classify(p))
        except OSError as e:
            verdicts.append(Verdict("refuse", p, str(e)))
    refused = [v for v in verdicts if v.kind == "refuse"]
    for v in refused:
        print(f"refused: {show(v.path)}: {v.reason}")
    if refused:
        print("nothing changed")
        return 1
    if not dry:
        purge()
    me = shlex.quote(show(os.path.abspath(__file__)))
    would = {"delete": "delete", "trash": "trash", "worktree": "remove worktree", "unlink": "remove link"}
    for v in verdicts:
        r, size = show(v.path), human(v.size)
        if v.kind == "skip":
            print(f"skipped: {r} ({v.reason})")
            continue
        if dry:
            print(f"would {would[v.kind]}: {r} ({size}; {v.reason})")
            continue
        try:
            if v.kind == "delete":
                delete(v.path)
                print(f"deleted: {r} ({size}; {v.reason})")
            elif v.kind == "unlink":
                unlink(v.path)
                print(f"link removed: {r} (its target stays)")
            elif v.kind == "worktree":
                remove_worktree(v.path)
                print(f"worktree removed: {r} ({v.reason})")
            else:
                main = linked_main(v.path) if os.path.isdir(v.path) else None
                for link in v.links:  # a link left in the trash would point at live files for 30 days
                    unlink(link)
                entry = show(trash(v.path))
                if main:
                    git(main, "worktree", "prune")
                print(f"trashed: {r} -> {entry} ({size}; {v.reason})"
                      f"  restore: python {me} --restore {shlex.quote(entry)}")
        except PermissionError as e:
            how = "locked by another process; close it and rerun" if v.kind == "trash" else str(e)
            print(f"stopped: {r}: {how}")
            return 2
        except OSError as e:
            print(f"stopped: {r}: {e}")
            return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
