# /reflect

Turn this session's mistakes into the smallest durable fix. Propose only, and apply nothing without approval.

**`/reflect counts`**: instead of step 1, run `python ~/.claude/scripts/rule-hits.py 30`. Candidates are router rows at 0 hits whose row is older than the window (`git log -S` on `hooks/skill-router.md`), proposed as cut or merge, and CLAUDE.md headings whose ratchet count keeps rising, proposed one ratchet layer up. Then continue at step 3.

1. List what went wrong in this session, with evidence from the transcript: user corrections, failed attempts, steps that were redone, rules that were ignored, and tool calls that were denied or blocked. Skip anything that only matters to this one task. If nothing qualifies, say "nothing to reflect" and stop.
2. For each item, check whether an existing rule already covers it: grep `~/.claude/CLAUDE.md`, the relevant `SKILL.md`, `hooks/skill-router.md` and memory.
   - Covered but ignored: propose tightening that rule, or move it up to the strongest layer the Ratchet line in CLAUDE.md allows.
   - Not covered: propose the smallest fix in the narrowest place, in this order of preference: a line in the skill that was running, then a memory entry, then a CLAUDE.md rule (no date: `git blame` has it).
3. Show each proposal as `{problem, evidence, file, exact diff}`, with at most 5 proposals and the highest-impact ones first. Then wait.
4. Apply only the proposals the user approves. When a fix edits a skill that has `evals/evals.json`, add an eval case for it: the prompt that failed this session and the expected behavior, so a later eval run shows whether the fix holds.
5. When a session file exists, add a **Reflection** section to it: what was proposed, what was applied and what was rejected.
