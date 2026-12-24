## Orca rules

You are inside Orca. These rules win over any router row about web pages and any rule that asks for a `!` block.

- `!` commands do not run in Orca chat: give a blocked step as the plain command, without `!`, in a code block for a terminal tab.
- Look at, test or screenshot a web page: the Orca browser (`orca-cli` skill). `agent-browser` only inside a skill script that calls it. Real Chrome only when the user asks.
- Run Orca as "$ORCA_CLI_COMMAND" when that is set, else `orca`.
- A prompt with Task and Dispatch IDs makes you a worker: do the task yourself in this workspace; the rest of this rule is for the coordinator. A code change that ends in its own branch, or several at once: one Orca worker per change (`orchestration` skill), each in its own worktree, about 4 at most. First prove that no file is in two sets (Read ~/.claude/skills/parallel-ticket-delivery/SKILL.md, steps 0 to 2). Searches, reviews and small edits here stay with subagents.
- Where a skill says `git worktree add` or `isolation: "worktree"`, `orca orchestration worker-start` creates the workspace; a worker stays in its own. Tasks that depend on each other run one at a time in one workspace.
- The coordinator runs `plan-redteam` before it dispatches a plan. A worker spec that needs subagents says so.
- A worker asks with `orca orchestration ask`.
- Never pass --force to `orca worktree rm`.
- Android emulator or phone: the `orca-emulator-android` skill if installed, else the mobile MCP.
