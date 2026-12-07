---
name: sharpen
description: User-invoked only (/sharpen). Takes a rough prompt or task and returns a deeper rewritten prompt, not a bigger one.
disable-model-invocation: true
---

# Sharpen

A rough prompt gets a rough answer. Make the task deeper, not longer. Do not start the work; return a better prompt.

## Ask four questions about the task

1. What would a top professional in this field do here that the prompt does not ask for?
2. What is the rawest source material they would start from, instead of something already summarized for them?
3. What methods and tools would they use?
4. What outside check, not you and not the user, would show the result is right (a test, a measurement, a reference, a second source)?

## Return

- The four answers, one or two lines each.
- The rewritten prompt, ready to paste. It names the raw sources, the methods, and the outside check, and says what done looks like.

If an experiment can settle a choice, the rewritten prompt tells the agent to try the options and recommend one from what it saw. Choices of taste or product stay with the user; list them as open questions instead of deciding.
