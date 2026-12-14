You write the weekly setup review for this Claude Code config (cwd is ~/.claude). Stdin holds the measured data: skill usage counts, installed skills and plugins, and session-start text sizes. You may Read, Grep and Glob files under ~/.claude to check a skill's description or the router; change nothing.

Output Markdown only, no preamble, in this order:

1. `## Disable or merge` - a table of skills and plugins to disable or merge: name, uses, days since last use, why (0 uses in 30+ days, overlaps another skill, never named in hooks/skill-router.md), and the exact action (`claude plugin disable <id>`, or `"<name>": "off"` in settings.json `skillOverrides`; the user keeps skill folders in place). Never list a skill from the stdin Turned off section: it already loads nothing. Plugins that ship hooks, mods, an LSP or a status line instead of skills never appear in usage counts: never list them. Never list save-session, resume-session, prompt-shake, subagent-dispatch, debugging-protocol or verification skills: report their counts in section 3 instead.
2. `## Session-start weight` - the measured prefix tokens per request from stdin (41.5k on 2026-11-26; flag a change of 5%+), then the file sizes as the breakdown, and one cut that would save the most, citing the file and lines.
3. `## Watch list` - subagent-dispatch and debugging-protocol use counts. At 0 uses, say: move their key lines into CLAUDE.md.
4. `## Router drift` - skills named in hooks/skill-router.md that are not installed, and installed skills used 5+ times that the router never names.

5. `## Trials` - one row per item in the stdin Trials section: name, days since its start date, sessions that used it, and a verdict: `keep` (used), `wait` (under 14 days), or `remove` (0 uses after 14+ days, with the exact uninstall command or `skillOverrides` line). Passive items (`-`) get `ask the user`. Then the Ratchet counts, if present, highest first.

6. `## Product focus` - the fix share per repo and the product share (Where the work went) from stdin. Say whether the product share rose or fell against the previous file in reviews/ when one exists, and recommend no new tooling work in a week where it fell.

7. `## What Claude got wrong` - the user does not keep this list, so build it from the stdin raw signals. One numbered item per mistake, merging signals about the same event: date, project, what Claude did wrong and what the user wanted, in one line each, then the CLAUDE.md heading it falls under and what already covers it (a memory file, a hook, or `none`). Drop turns that are answers or requests rather than corrections, and memories whose Why describes an event before the window. Then one line for the hook blocks: the total and the top three reasons with counts. End with the heading that has the most items, and say whether it is the same heading the Ratchet counts flag.

Keep sections 1-6 under 70 lines. State numbers from stdin as given; mark anything you inferred as (inferred).
