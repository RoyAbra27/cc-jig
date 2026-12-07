---
name: benchmark-checklist
description: User-invoked only (/benchmark-checklist). Seven questions to answer, with evidence from a run, before reporting any measured number.
disable-model-invocation: true
---

# Benchmark checklist

Use before reporting a before/after, a speedup, a regression or a tool choice based on a measurement. Answer each question from a run, not from reading the code. Write the sentence you expect to report first; the questions test it.

1. **What exactly was measured?** Read the script: what it times, counts and ignores. Was the work inside the timed region, and did it really happen (rows written, results used)?
2. **On what?** Machine, load (check what else is running), data size, versions, build and flags. Each side runs the way production runs it, not on defaults.
3. **How many runs?** At least 5 per side. One run is a ballpark and must be labeled so.
4. **Median and range, alternating?** Run A, B, A, B so warmup and drift favor neither. A gap smaller than the spread is no difference.
5. **What was the baseline?** The code as it ships today, run the same way, with errors counted and outputs checked as correct.
6. **What else could explain the gap?** Caches, a busy machine, a load generator that saturated first, a limit hit (disk, network, one core). Name the limiter.
7. **What decision does the number change?** Compare it with the whole path a user waits on. A piece that is 1% of a request cannot make it more than 1% faster.

## Report

- Verdict first: faster, slower, no measurable difference, or inconclusive.
- Then the number with unit, run count, range and limiter, for example "p50 41 ms to 33 ms, median of 7 per side, range 32 to 35 ms".
- Say inconclusive when you cannot name the limiter or could not check errors and that the work happened.
