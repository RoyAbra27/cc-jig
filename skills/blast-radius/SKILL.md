---
name: blast-radius
description: User-invoked only (/blast-radius). For a proposed change, finds the one fact it is safe because of and proves that fact by running code.
disable-model-invocation: true
---

# Blast radius

A write-up about what a change might break reads as convincing whether or not it is true. Do not hand back a write-up. Find the fact the change depends on and prove it with a run.

## Steps

1. Read the change: what it adds, alters and deletes, including what the diff does not spell out.
2. Name the one fact it is safe because of (for example "nothing else calls this", "this only drops entries that are already dead"). If it holds, most risks fall away at once.
3. Look where a plain grep stops: the pinned library's own source, timing and teardown order, JSON or DB columns read elsewhere, flags, code several hops away.
4. Prove the fact by running something: a grep of callers, a test, a query, or a short script that calls the real code and fails loudly if the fact is wrong. Reading and reasoning does not count.

## Say how far each fact got

1. Claimed. 2. Pointed at a real `file:line`. 3. Walked the failure and it does not reach. 4. Ran code that would fail if wrong. 5. Reproduced in the running app. Report the level and stop at the cheapest one that settles it.

## Report

- What the change does.
- The safety fact, its level, and the pasted output of the proof. If you could not prove it, write "unproven".
- Risks you confirmed, each with `file:line`, likelihood and cost. Checked and cleared items listed apart.
- The cheapest check to run before merging.

Never invent a caller or an API.
