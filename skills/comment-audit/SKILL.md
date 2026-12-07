---
name: comment-audit
description: Audit every code comment in a repo or folder, sort each into Tautology, Excuse, Stale or Decision Record, delete the first three, and file one issue per hack an Excuse comment was covering for. Use whenever the user asks to review, clean up, prune or audit code comments, find stale or outdated comments, remove comments that just restate the code, find "TODO later / for now / ponytail" shortcuts hiding in comments, or turn comment debt into issues, even if they only say "look at the comments in my codebase" or name one folder. Not for writing new comments, docstring style or API docs.
---

# Comment audit

A comment earns its place only when it tells the reader something the code cannot: why a choice was made, a hidden constraint, a known ceiling. Everything else is noise (Tautology), a lie waiting to happen (Stale), or a hack's alibi (Excuse). Excuse comments are the costly kind: they let a shortcut look deliberate, and the next change copies the shortcut, sometimes citing the comment as precedent. Deleting the comment alone would hide the hack, so its fix moves to an issue where it gets tracked.

The output is: a deletion-only commit on its own branch, one issue per hack, and a report.

## 1. Freeze the list

From the repo root:

```bash
python ~/.claude/skills/comment-audit/scripts/extract_comments.py <scratch-dir>/comments
```

It writes `comments.jsonl` (ids C001...) and one `area-<dir>.md` per top-level folder with each block and its surrounding code. It skips generated files, vendored folders, shebangs and tool directives (`noqa`, `eslint-disable`, `-- migrate:up`, `@ts-expect-error`...), since deleting those changes behavior or comes back on regeneration. Python docstrings are out of scope unless the user asks; say so in the report. If a whole folder of generated code slips through (no header), rerun with `--exclude 'path/**'`.

Sanity-check the count against a rough grep before trusting it: a big gap means generated files or a scanner miss, and you want to know which. The list is frozen from here: every id gets exactly one verdict.
## 2. Classify each block

Read the area files yourself when the list is a few hundred blocks or less; the handoff loss of delegating costs more than the reading, since every deletion has to be checked against the code anyway. For a larger list, split by area across subagents with a fixed return row per block (`id | verdict | reason | evidence`) and verify every non-keep verdict yourself.

| Verdict | Test | Action |
|---|---|---|
| **Tautology** | Removing it loses nothing a reader of the next few lines would not get. | delete |
| **Stale** | It names a file, section, function, flag, behavior or person/role that no longer exists or is no longer true. Check every reference: open the file, grep the name, read the section headings. | delete |
| **Excuse** | It explains away a shortcut that is already wrong for some real input, or that has spread: "as in X", "for now", "everyone is in zone Y", "a proper fix would be...", a known race or inconsistency with only a mitigation. | delete + issue |
| **Decision Record** | A why, a constraint, a workaround for a library/platform quirk, a security reason, provenance of a magic number, or a ceiling that names its limit and its upgrade trigger and sits within today's load. | keep |

Judgment calls that come up every time:

- **Ceiling vs excuse.** A `ponytail:`/`TODO:` note that names a scale limit (rows, instances, users) the system has not reached is a Decision Record. It becomes an Excuse when the limit is already crossed for some real input, when the code beside it is inconsistent with code elsewhere, or when another comment cites it as precedent. Check the deployment config or data before deciding (instance count, which zones participants are in).
- **Grep for spread.** Before filing an Excuse, grep for the same shortcut elsewhere (the literal, the pattern, other comments saying the same). One issue covers every instance, listed by file; an issue for one site leaves the copies behind.
- **Mixed blocks.** A block can hold a record line and an excuse line. Verdict per line; delete only the lines that fail.
- **Partly stale.** If any clause is false, the comment is Stale: delete it. Rewording is not one of the actions; mention in the report when the true part carried something worth rewriting.
- **Not stale by nature:** usage headers of scripts, `.env.example` variable docs, comments in already-applied migrations (they record history, so they cannot go out of date), inline notes explaining test data or magic numbers, comments quoting an external system's quirk.
- **Unenforced constraint.** A comment says "do not remove", "keep in sync with X", "must be called before Y" or "order matters", and nothing in the code enforces it. A comment cannot be enforced, so the next agent cannot trust it; a failing check can. Offer one way to encode it, the cheapest in that codebase (a type, a test or a lint rule), and name the file it would go in. Delete the comment only after the user accepts, the check is in place, and you have seen it fail with the constraint broken. If it cannot be encoded cheaply, or the user declines, keep it as a Decision Record.
- **Unsure:** keep it and list it under "kept, borderline" in the report. A wrong deletion costs more than a surviving tautology.

## 3. Delete

Write the verified deletions to a JSON file and run:

```bash
python ~/.claude/skills/comment-audit/scripts/delete_comments.py <scratch-dir>/deletions.json
```

Entries are `{"file", "line", "expect", "inline"}`: `expect` is the start of the comment text, which is asserted before anything is written; `inline: true` cuts only the trailing comment and keeps the code. One entry per line of a multi-line block.

Then prove the diff is deletions only and nothing broke:

- `git diff --numstat` shows 0 added lines, except lines that lost an inline comment (each `+` line must be the code part of a `-` line).
- Compile or syntax-check every touched file (`python -m py_compile`, `tsc --noEmit`, `sh -n`...), and run the test suites that cover them when the environment allows; if it does not (database down), say so.

Commit on a new branch off the current one (a review PR stays clean), with a message that lists the counts per verdict and says the excuse hacks are tracked as issues.

## 4. File the issues

One issue per hack, not per comment. Body, written to a file and passed with `--body-file`:

- what the shortcut is, every place it lives (file and function), and what goes wrong for which input;
- the fix direction, and a "Done when:" line with a test that would fail today;
- that the comment excusing it was removed and this issue replaces it.

No personal data, names of people, or internal roadmap IDs in titles or bodies. File with `gh issue create --repo <owner/repo> --title ... --body-file ...` when the repo has a GitHub remote. With no remote, or when the session cannot run `gh`, save the drafts as `issues/<slug>.md` next to the report and give the user the exact commands.

## 5. Report

```
| Verdict | Count | Comments |
| Decision Record | N kept | (notable judgment calls, e.g. ceilings kept and why) |
| Tautology | N deleted | file:line - one-line reason |
| Stale | N deleted | file:line - what no longer exists |
| Excuse | N deleted, M issues | file:line -> issue link |
```

Then: what was out of scope (generated files, docstrings, directives), the checks run with their result, borderline keeps, the branch and commit, and the push/PR command if the session cannot push.
