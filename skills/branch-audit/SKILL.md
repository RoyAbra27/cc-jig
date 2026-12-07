---
name: branch-audit
description: Full multi-lane audit of a whole feature branch before merge or first deploy - parallel Opus reviewers for the API surface, the data path, deploy and supply chain, the client contract, privacy, and omissions (what nobody thought to build), then one consolidator that checks spec conformance and produces a verified list with user decisions and a single fix wave. Use when a large branch (roughly 15+ commits, or anything touching auth, personal data, payments, infra or a public API) is about to merge or ship, at the end of subagent-driven-development instead of a single final reviewer when the user wants depth, and whenever the user says "full audit", "massive review", "review everything", "audit the branch", "multiple reviewers", "what did we miss", or "don't be hesitant about tokens". Not for a small diff (use /code-review or ponytail-review) and not for a plan before execution (use plan-redteam).
---

# Branch audit

One reviewer reviewing a big branch finds what its prompt points at and misses the rest: multi-lane audits typically surface things like a missing `Cache-Control: no-store` on token responses, a data store with no backup, or a crash in a client integration guide, none of which a correctness review asks about. But lanes overlap badly when each rediscovers the same open items. So: fewer, sharper lanes; every lane gets the list of already-known open items; one consolidator merges; the controller verifies before the user sees anything.

Cost: about 130-230k tokens per lane on Opus, ~1-1.5M per audit. Say so before dispatching unless the user already waived it.

## Workflow

### 1. Package the branch
- `MERGE_BASE=$(git merge-base <base-branch> HEAD)`. Write one file with the commit list, `--stat`, and `-U10` diff, excluding lockfiles and generated files (`':!*.lock' ':!**/package-lock.json' ':!**/openapi.json' ':!**/*.d.ts'` and the like). Put it and every later audit file in one workspace that survives a `/clear`: `.superpowers/audit-<date>/` when the repo git-ignores `.superpowers/`, otherwise the session scratchpad. Never a tracked path.
- Collect the **known-open list**: binding user rulings not yet implemented, parked or deferred findings, must-fix items from earlier reviews (from the SDD ledger if there is one). Lanes report the *status* of these, they do not rediscover them.

### 2. Freeze the shared brief
Fill `references/brief-template.md` into a file next to the package. It carries the system summary, inputs, hard rules (read-only, no tests that reset shared DBs, no secrets or real data printed, no subagents) and the fixed finding format. Every lane reads it first; the lane prompt adds only scope.

### 3. Pick lanes and dispatch in one message
Lanes and their scopes are in `references/lanes.md`. Always: `api-surface`, `data-path`, `deploy`, `omissions`. Conditional: `client-contract` (the branch ships a contract or guide for another team's client), `privacy` (personal, health or financial data). Run the saved workflow: `Workflow({name: "branch-audit", args: {brief, workspace, repo, branch, head, rulings, lanes: [{name, scope}]}})`, each `scope` adapted from `references/lanes.md`. It runs every lane on Opus, then the step 4 consolidator, and returns their replies. When the backend framework has a file in `~/.claude/skills/backend-api/references/` (e.g. `nestjs.md`), say in the `api-surface` scope to read it. Each lane writes `audit-<lane>.md` and replies with counts and Important+ titles only.

If the workflow is missing, dispatch the lanes yourself in ONE message, background, `model: opus`, general-purpose, relay each completion in two or three lines (counts, Important titles in plain words), then run step 4 by hand.

### 4. Consolidate
The workflow runs this step. By hand: when all lanes are back, dispatch one Opus consolidator with `references/consolidator.md`. It merges duplicates, re-verifies every Important+ and every code fix against HEAD, buckets items (FIX-CODE, USER-DECISION, FIX-DOCS, DEFER, DROP), drafts the fix-wave units, writes lane statistics, and does the conformance pass.

Where a run is possible, only findings a run proves (a command and its output) stay in FIX-CODE; mark the rest `argued only`.

### 5. Decide with the user
- Put every USER-DECISION to the user as text: the options, your recommendation first, the cost of each in one line. An undecided item stays out of the fix wave.
- Record each answer as a ruling (ledger or session file).

### 6. One fix wave, one re-review
- Write a fix brief: scope = FIX-CODE + FIX-DOCS + decided items; explicitly out of scope = DEFER, DROP, undecided. One implementer (Opus), tests first, commit per work unit, data-loss units first.
- If you changed code yourself after the consolidation, re-check each unit's conflicts and Done-when against HEAD before dispatching it.
- Guard-hook changes go out as two patches: tighten-only, which you apply, and loosening, which the user runs. Auto mode refuses a patch that loosens the guard, even inside a combined one.
- Before the push, run every new or changed CI step locally as CI runs it: `bash -e -o pipefail`, with `BASE=$(git rev-parse origin/main)`. Checks that compare against a base break on files the base lacks.
- Then one scoped re-review of the fix range against the item list. Residuals get adjudicated, not a second wave.

### 7. Feed the skill
Append the lane statistics (raw, duplicates, unique verified, unique Important+) to `references/lane-history.md`. A lane that produces no unique Important+ across three audits gets merged or cut. Write entries with the codenames in that file and finding classes only: never product names, branch names, SHAs, ticket IDs or bug specifics.

## Notes
- If the user asks "is there any reviewer we didn't dispatch?", answer from `references/lanes.md` "Candidates not in the default set" before inventing one.
- Check `git status` after the lanes return: lanes never edit the repo.
