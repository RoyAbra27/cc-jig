# /resume-session $ARGUMENTS

Resume work from a previous session.

1. If a path is provided in $ARGUMENTS, read that session file
2. If no path is given, read the newest file in `~/.claude/sessions/` and name it. If the folder is missing or empty, say there are no saved sessions and stop
3. Check what the file claims before trusting it: each commit id, branch, worktree and path it names gets one read-only command (`git rev-parse`, `git status --short`, `ls`). Print `confirmed` or `stale` beside each, with the command for a stale one
4. Summarize:
   - What was the goal
   - What was completed
   - What remains to be done
   - Any key context or constraints
5. Continue with **Remaining**, in its order
