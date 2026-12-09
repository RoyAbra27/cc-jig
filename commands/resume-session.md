# /resume-session $ARGUMENTS

Resume work from a previous session.

1. If a path is provided in $ARGUMENTS, read that session file
2. If no path is given, run `python "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/hooks/compaction.py" newest "$PWD"` (use `python3` where `python` is missing). It prints the kind and path of the newest saved session for this repo. `curated` is written by `/save-session`. `auto` is the handoff the compaction hooks have the model keep; its first line is `auto handoff, unverified`. Read that file and name it and its kind. If nothing prints, say there are no saved sessions and stop
3. Check what the file claims before trusting it: each commit id, branch, worktree and path it names gets one read-only command (`git rev-parse`, `git status --short`, `ls`). Print `confirmed` or `stale` beside each, with the command for a stale one
4. Summarize:
   - What was the goal
   - What was completed
   - What remains to be done
   - Any key context or constraints
5. Continue with **Remaining**, in its order
