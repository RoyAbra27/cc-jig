---
name: test-audit
description: Audit every test in a repo, folder or PR by asking which bug each one catches, then prove it by planting that bug in the source and running the test. Sorts tests into Guard, Mirror, Zombie and Blindfold, deletes or fixes the weak ones, files one issue per hidden bug, and finds untested code (gap check). Use whenever the user asks to audit, review, prune or clean up tests, asks "are these tests any good", "do our tests actually test anything", "which tests are useless", "what's untested in this PR", worries about flaky, skipped, xfail or over-mocked tests, or wants test debt turned into issues, even if they only name one folder. Not for writing tests for a new feature (testing-workflow) or for coverage percentages.
---

# Test audit

A test earns its place only when it fails for a bug someone could plausibly write. Everything else costs run time and gives false confidence. The dangerous kind is the Blindfold: a test that looks like protection while a skip, a sleep or a loosened assert hides a real bug, so the next reader trusts code that is broken. Removing the blindfold alone turns the suite red or hides the bug again, so the bug goes to an issue.

Comments are judged by reading; tests are judged by breaking. Every verdict except Guard rests on evidence from step 3, not on how the test looks.

The output is: a commit on its own branch, one issue per hidden bug, and a report.

## 1. Freeze the list

From the repo root:

```bash
python ~/.claude/skills/test-audit/scripts/extract_tests.py <scratch-dir>/tests [--only admin/ pipeline/]
```

It writes `tests.jsonl` (ids T0001...) and one `suite-<dir>.md` per top-level folder with each test's full source and flags (`skip`, `xfail`, `sleep`, `retry`, `broad-raises`, `swallow`, `loose-assert`, `mock`, `no-assert`, `only`). Flags are where to look first, never verdicts. It also lists conftest/setup files with suite-level skip logic: read those first, because a suite that skips when the database is down looks all green.

Sanity-check the count against a rough grep (`def test_`, `it(`). The list is frozen from here: every id gets exactly one verdict.

Then get the suites running before judging anything: databases, object stores, env vars, whatever the project's docs say. Run each suite once and record pass/skip/fail counts. A suite that cannot run (no DB, no credentials) can be classified by reading only, and every verdict in it is marked unproven in the report.

## 2. Name the bug

For each test, write one line: the bug it catches, as a concrete wrong edit to the source ("`end_assignment` stops setting `ended_at`", "the role check accepts `dev` for `/staff`"). Read the code under test, not only the test. A test with no nameable bug is a Mirror or Zombie candidate; a test whose bug is only "the mock was called" is a Mirror candidate.

Up to a few hundred tests, do this yourself. Above that, split by suite across subagents, each returning one row per test (`id | bug | candidate verdict | mutation find/replace | test node id`), and verify every non-Guard row yourself.

## 3. Prove it

Turn each named bug into a mutation and run it:

```bash
python ~/.claude/skills/test-audit/scripts/mutate_check.py <scratch-dir>/mutations.json --out <scratch-dir>/results.jsonl
```

Entries are `{"id", "file", "find", "replace", "cwd", "cmd", "runner"}`, with `cmd` running only the test(s) under judgment (a pytest node id, a vitest file plus `-t name`). It runs each command unmutated first, plants the bug, runs, and always restores the file (a dirty file is refused). Results: `caught`, `missed`, `crashed`, `no-run`, `baseline`. On Windows run `node node_modules/vitest/vitest.mjs`, not `npx`: npx.cmd goes through cmd.exe, which mangles `| & % ^` in the pattern.

- `crashed` (only setup errors, e.g. a mutated migration that no longer applies), `no-run` and `baseline` are not evidence.
- A sleep that orders two actors (a request and a lock holder) is a Blindfold when the late case still passes: the test then checks nothing on a slow run. Prove it by planting the race bug once with the sleep shortened to 0; replace the sleep with a wait on the observable state (`pg_stat_activity.wait_event_type = 'Lock'`, a log line, a callback). A test that skipped did not pass. Fix the environment or mark the verdict unproven; never count a skip as a pass.
- Prove every Mirror, Zombie and Blindfold candidate. For Guards, mutate a sample (every test with a `mock` or `loose-assert` flag, plus a few per file); a clean read of the rest is enough.
- A `missed` is about the mutation before it is about the test. Find the layer that actually enforces the behavior (a view wrapper, a setting, a constraint) and plant the bug there before calling the test weak; defence in depth often blocks a mutation one layer down.
- Make the mutation the realistic bug, not a crash: flip a comparison, drop a filter, return early, skip a write. A mutation that raises at import proves nothing about the test.

## 4. Classify

| Verdict | Evidence | Action |
|---|---|---|
| **Guard** | its named bug is `caught` | keep |
| **Mirror** | `missed` because it checks the implementation against itself: mocks the unit under test, asserts a mock was called, copies the SQL/format/constant into the expected value, asserts what the fixture just set up | delete, unless step 6 needs a real test there; then rewrite it |
| **Zombie** | name or docstring promises a check the body does not make (the promised bug is `missed`), or the behavior it covers no longer exists | rename to what it checks, or delete if nothing is left |
| **Blindfold** | a real bug is hidden: removing the skip/xfail/sleep/retry or tightening the assert makes it fail on today's code, or a broad `raises(Exception)` / swallowed exception passes for the wrong error | remove the blindfold only if the test then passes on today's code; otherwise keep the test as is and file the issue |

Judgment calls that come up every time:

- **Skip with a reason.** `skipif` on a missing optional service, platform or opt-in env var is a Decision, not a Blindfold. It is a Blindfold when nothing in the default run ever enables it, when the reason is "flaky"/"broken"/"later", or when it hides a known failure.
- **Mocks at the boundary are fine.** Mocking SMTP, HTTP or the clock is how a test stays a unit test. It is a Mirror when the mock replaces the thing being tested, or when the assertions only describe calls to it.
- **Duplicates.** Two tests that catch exactly the same mutation set: keep the clearer one, delete the other as Mirror, name the survivor in the report.
- **Grep for spread.** A Blindfold pattern (same sleep, same broad raises) usually lives in several tests. One issue lists every instance.
- **Unsure:** keep it and list it under "kept, borderline". A wrongly deleted Guard costs more than a surviving Mirror.

## 5. Gap check

Find code no test protects. This is the expensive step; say how many runs it needs before starting.

- **PR mode** (auditing a branch): for each non-test hunk in `git diff <base>...HEAD`, add a mutate_check entry with `find` = the new text and `replace` = the old text, running the tests that import the touched module. `missed` means the change is untested.
- **Repo mode**: per module, list its main behaviors (what callers rely on, what the docs promise), mutate each once, and run the module's tests. Prioritize personal data, auth, money, deletion and anything a cron runs unattended.

For each gap, write the smallest test that fails on the mutation and passes on today's code, following the project's test conventions and fixtures. Rerun mutate_check to show it is now `caught`.

## 6. Commit

On a new branch off the current one (a review PR stays clean): deletions, renames, removed blindfolds and gap tests. Run every touched suite in full and confirm the pass count drops only by the deleted tests and nothing new skips. Commit message lists counts per verdict and says the hidden bugs are tracked as issues.

## 7. File the issues

One issue per hidden bug (Blindfold) or per untested risky behavior you chose not to test now. Body, written to a file and passed with `--body-file`:

- the bug, every place the blindfold lives (file and test), and what goes wrong for which input;
- the mutation or input that shows it, and a "Done when:" line naming the test that must pass without the blindfold;
- that the blindfold was kept or removed, and why.

No personal data, names of people, or internal roadmap IDs. File with `gh issue create --repo <owner/repo> --title ... --body-file ...` when there is a GitHub remote; otherwise save drafts as `issues/<slug>.md` next to the report and give the commands.

## 8. Report

```
| Verdict | Count | Tests |
| Guard | N kept (M proven by mutation) | notable judgment calls |
| Mirror | N deleted / rewritten | file::test - what it mirrored |
| Zombie | N renamed / deleted | file::test - promised vs checked |
| Blindfold | N fixed, M issues | file::test -> issue link |
| Gaps | N found, M tests added | module.behavior - mutation that was missed |
```

Then: suites that could not run (verdicts there unproven), the suite pass/skip counts before and after, borderline keeps, the branch and commit, and the push/PR command if the session cannot push.
