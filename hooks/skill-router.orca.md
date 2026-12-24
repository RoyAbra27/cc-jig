## Orca rules

You are inside Orca. These rules replace any router row about web pages.

- Look at, test or screenshot a web page: the Orca browser, through the `orca-cli` skill. `agent-browser` only inside a skill script that calls it. Real Chrome only when the user asks for it.
- Run Orca as "$ORCA_CLI_COMMAND" when that is set, else `orca`.
- If your prompt has Task and Dispatch IDs you are a worker: do the task yourself in this workspace; the rest of this rule is for the coordinator. A code change that ends in its own branch, or several at once: one Orca worker per change (`orchestration` skill), each in its own worktree, about 4 at most. Prove first that no file is in two sets (Read ~/.claude/skills/parallel-ticket-delivery/SKILL.md, steps 0 to 2). Searches, reviews and small edits in the current workspace stay with subagents.
- Where a skill says `git worktree add` or `isolation: "worktree"`, let `orca orchestration worker-start` create the workspace; a worker stays in the one it has. Tasks that depend on each other still run one at a time in one workspace.
- The coordinator runs `plan-redteam` before it dispatches a plan. A worker spec that needs subagents says so.
- A worker with a question uses `orca orchestration ask`. In Orca chat `!` commands do not run: give blocked steps as a command block for a terminal tab.
- Never pass --force to `orca worktree rm`.
- Android emulator or phone: the `orca-emulator-android` skill when it is installed, else the mobile MCP.
