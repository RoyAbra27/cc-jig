# cc-jig

**A Claude Code harness that turns your corrections into enforced rules.**

A repeated correction moves from chat to a `CLAUDE.md` rule to a hook that blocks it. It lives in `~/.claude` on Windows (Git Bash), macOS and Linux: rules, hooks that enforce them, skills, agents, mods and a status line.

## Install

Needs git and Claude Code 2.1.341+ ([install it](https://code.claude.com/docs/en/setup) first). On Windows, run this in Git Bash. The third-party skills need Node 22.20+ (Linux distro packages are older); with an older Node they are skipped with a note, and `bash ~/.claude/scripts/install-skills.sh` adds them after you upgrade.

```bash
curl -fsSL https://raw.githubusercontent.com/RoyAbra27/cc-jig/main/install.sh | bash
claude   # log in if asked
```

The installer puts cc-jig in `~/.claude` and runs `bootstrap.sh`, which installs the CLI tools and plugins, then asks which skills, mods and components you want and your editor. Enter keeps the defaults. It starts in auto mode; set `defaultMode` in `settings.json` if you want permission prompts.

Already use Claude Code? Your login, history, projects and plugins stay. Only the files cc-jig also ships move to `~/.claude.bak-<time>`; your `settings.json` is merged in (where both set a value, yours is kept) and your `CLAUDE.md` becomes `personal.md`. Restart sessions that were open.

- See what would move first: `curl -fsSL https://raw.githubusercontent.com/RoyAbra27/cc-jig/main/install.sh | bash -s -- --dry-run`
- Bootstrap flags go the same way: `... | bash -s -- --skills none --mods proof,ready` (see the header of `bootstrap.sh`)
- Read the script before it runs: `curl -fsSLO https://raw.githubusercontent.com/RoyAbra27/cc-jig/main/install.sh`, then `bash install.sh`

### Or let your agent take care of it

Paste this into Claude Code:

```text
Install cc-jig (https://github.com/RoyAbra27/cc-jig) into ~/.claude.
1. Ask me bootstrap.sh's questions first (skills, mods, style checks, components to skip, editor;
   see the usage header of https://raw.githubusercontent.com/RoyAbra27/cc-jig/main/bootstrap.sh).
2. Run: curl -fsSL https://raw.githubusercontent.com/RoyAbra27/cc-jig/main/install.sh | bash -s -- <my answers as flags>
3. Tell me what it moved aside, what it installed, what failed, and to restart Claude Code.
```

## What you get

| Part | What it does |
|---|---|
| Hooks | `guard.sh` blocks destructive commands, secret leaks and risky edits; `plan-redteam-gate.sh` makes plans survive an attack; `costly_loop.py` stops blind retry loops; `lint-on-save.sh` runs your project's linters; `compaction.py` keeps a handoff file that survives compaction; `no-questions.sh` turns question dialogs off until you say "you can ask" or "grill"; `session-context.sh` loads the skill router and the repo's working state at session start (inside the Orca app, `skill-router.orca.md` takes the place of the router's web page row) |
| Skills | `plan-redteam`, `consult`, `debugging-protocol`, `branch-audit`, `buy-vs-build`, `testing-workflow` and more; `hooks/skill-router.md` says when each fires |
| Agents | `builder`, `explore-cheap`, research, critic and consult agents |
| Commands | `/save-session`, `/resume-session`, `/reflect` |
| Mods | `/ready`, `/shot`, `/ratchet`, `proof` |
| Scripts | `weekly-review.sh` and `corrections.py` read your transcripts for corrections, Esc stops and guard blocks, so you know which rule or hook to add next |
| Status line | ccline, silent if not installed |

## Make it yours

- Update: `bash ~/.claude/update.sh`. Your commits are rebased and your uncommitted edits carried over; `settings.json` is merged key by key, and where you and cc-jig changed the same value, yours is kept. Files cc-jig does not ship (`personal.md`, memories, sessions, your own skills, hooks and agents) are not touched. It then updates plugins and third-party skills (one you edited is kept as it is), runs the hook tests and lists what changed; restart Claude Code after it. If your edits conflict with the update, or it would add a file you already have, it stops and changes nothing.
- Your bootstrap answers live in `local/choices` and are replayed on every update; rerun `bootstrap.sh` with a flag to change one.
- Style checks (on by default): the guard blocks em-dashes, `Co-Authored-By` trailers, commit subjects that are not conventional commits, and edits that grow `CLAUDE.md` past its byte ceiling (`CLAUDE_MD_MAX` in `hooks/guard.sh`). Turn them off with `bootstrap.sh --style-checks drop`.
- Machine-specific rules go in the untracked `personal.md` (see `personal.example.md`).
- To remove the guard, delete its entries in `settings.json`, never the file: a missing `guard.sh` blocks every tool call.
- Forks: point `extraKnownMarketplaces.local-mods` in `settings.json` at your fork.

## Uninstall

`bash ~/.claude/install.sh --uninstall` moves cc-jig, with your edits to it and `personal.md`, to `~/.claude.uninstalled-<time>` and puts back what the installer moved aside; it says where your `settings.json` and `personal.md` went. Login, history, projects, memories and your own files stay, and so does a Claude Code install in `~/.claude/local`. It then lists what bootstrap added that it leaves: the npm packages `agent-browser` and `@cometix/ccline`, the ccline program in `~/.claude/ccline` (your status line may run it), the uv tool `markitdown`, the `mobile` MCP server, plugins and `~/.claude-mods-data`.

## Contributing

Issues and small PRs welcome. Run the hook tests in `hooks/*.test.sh` with `HOME` pointed at a throwaway folder. Changing a guard rule? `python scripts/guard-replay.py <old guard.sh>` replays the commands from your own transcripts through both versions and lists every verdict that changed.

## Credits

Third-party skills are installed from upstream by `scripts/install-skills.sh`, not bundled:

| Skill | Upstream | License |
|---|---|---|
| archify | [tt-a1i/archify](https://github.com/tt-a1i/archify) | Apache-2.0 |
| impeccable (+ its agents) | [pbakaus/impeccable](https://github.com/pbakaus/impeccable) | Apache-2.0 |
| unslop | [heydamir/unslop](https://github.com/heydamir/unslop) by Damir Sokolovsky | CC-BY-4.0 |
| security-audit | [cloudflare/security-audit-skill](https://github.com/cloudflare/security-audit-skill) | MIT |
| codebase-design, improve-codebase-architecture, grilling, domain-modeling, to-tickets, wizard | [mattpocock/skills](https://github.com/mattpocock/skills) | MIT |
| android-material3-design-system, android-viewsystem-foundations | [krutikJain/android-agent-skills](https://github.com/krutikJain/android-agent-skills) | MIT |
| brainstorming, writing-plans, subagent-driven-development | [obra/superpowers](https://github.com/obra/superpowers) | MIT |
| copywriting | [coreyhaines31/marketingskills](https://github.com/coreyhaines31/marketingskills) | MIT |

Plugins: [ponytail](https://github.com/DietrichGebert/ponytail), [hyperframes](https://github.com/heygen-com/hyperframes), [merman](https://github.com/iamrohithrnair/merman), [agent-standup](https://github.com/Atoll92/agent-standup) and the official Claude plugins. The git guardrails in `guard.sh` are adapted from mattpocock/skills.

## License

MIT for this repo; third-party skills keep their own licenses.
