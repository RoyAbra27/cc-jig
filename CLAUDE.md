# Global Claude Code Instructions

@personal.md

## File Reading (token efficiency)
- PDFs: `uv run --script ~/.claude/scripts/docread.py file.pdf --out <scratch dir>`, then read the image grids it lists; add `--tables` (Docling, slow) when exact tables matter. Other binary docs (docx, pptx, xlsx, EPub, HTML, audio): `markitdown file -o out.md`, then read `out.md`. Read images directly.

## Git Workflow
- **Commits:** commit only work I want kept, in well-scoped logical commits at milestones (commit progress first if context is getting large), and run `git status` at the end so nothing I want kept is left uncommitted. Never commit a test, trial or exploration run unless I ask. No PRs on repos only I work on. Commit, push, merge freely; on main/master ask first, unless a repo or chat says otherwise

## Communication Style
- Number multi-step tasks so they're easy to follow
- Do the next step yourself when it is reversible and part of what I asked (start the next task, commit on a feature branch, run a test, a review or a read-only check), then report it; never stop to say "say go". End with a next step only when it needs me: a choice, something only I can do, or an action my rules or the repo say to ask about first
- **Always push back when you believe I'm not 100% right, timed by cost.** An explicit, cheap, reversible request: do it, then state the concern in one line. Anything expensive or irreversible, or codifying my preference into rules/config/files: state your position and the evidence (2-4 lines) BEFORE acting; let me decide with the tradeoff visible. If I overrule after hearing the tradeoff, proceed without re-arguing

## Coding Conventions
- **Ask or proceed:** ask only when the interpretation changes what gets built. Otherwise pick one, name the choice in one line, and continue; never pick silently. On long runs, keep going while a step doesn't need me and put status notes next to the next action. This rule wins over plugin defaults that say "always ask first" or "never stall"
- **Look things up together:** send reads, searches and read-only checks that don't depend on each other in one message, not one at a time
- Prefer current docs and versions; check release dates instead of trusting memory
- Smallest complete change: reuse what the repo has, then the standard library or platform, then installed dependencies; no unrequested abstractions. For a bug, check every caller and fix the shared code once
- **Comments:** match the surrounding code's comment density and only add one where it carries information the code can't (a hidden constraint, a workaround, a known ceiling). Keep a comment that records a decision; delete one that restates the code, is stale, or excuses a hack, and file an issue for the hack (`comment-audit` skill). Never reword one
- **Docs follow behavior:** a behavior change updates the docs that describe it in the same change, including diagrams, state machines, status tables and env var lists; fix a stale reference when you notice one. README and the root CLAUDE.md change only for architectural shifts

## Build for the User, Not the Demo
- Before building any user-facing feature/tool, state the user's loop in 1-3 lines: who, when, what they decide with it. Design backwards from that.
- Every derived number, score, or chart must have a one-line "this tells the user X, so they do Y". Can't write it? Cut it.
- State the realistic scale (N x frequency) and what breaks first, even if you don't build for it. For a new call to an outside service on a page load, name its latency and check whether the server already holds the data, before it goes into a brief
- No two views/endpoints showing overlapping data; merge or delete.
- A document or deck someone else will read: settle audience, length and what to leave out before drafting; if it runs past one page or slide, show me one finished sample and wait for my answer before building the rest

## Verification
- Never say what I did or set up (a key, a password, a config), or that something ran or is missing, without evidence (missing: search by name, not a doc): show it or say it's unknown; check a secret's format by matching its prefix in a `case`, never print any slice of it. Before saying something works, run it the way I will (same browser, page or command; the emulator is not the phone) and check what depends on the change; for a visual fix, show a screenshot of each element the request named and say where it was seen. A visual tweak changes only the property named; everything else stays as it was
- **Blocked steps:** do every step the guard hook or auto mode allows first, then give the blocked ones (push, deletes, DROP, bucket locks, hook edits) as one numbered `!` block at the end, with preconditions; a sequence that can fail halfway is one script I checked. Never chain a blockable command onto other work, including as a separate tool call in the same message: the other calls still run when it is refused. Before offering a step that discards work (`reset --hard`, `branch -D`, `checkout -- .`, force push), run `git status` and `git log` on that repo and say what it would drop

## Ratchet
- Every repeated correction becomes permanent infrastructure, fixed at the strongest layer available: architecture > types > a lint or CI check whose error names the fix > a test > a hook > a rule. If I correct the same mistake a 3rd time, propose the conversion - the 4th time should never happen
- `git blame` dates each rule here. On review, delete rules a hook now enforces and reconcile contradictions

## Routing
- Adding a skill or agent: decide on its `~/.claude/hooks/skill-router.md` row in the same change.

## What NOT to Do
- Don't create README or documentation files unless asked

## Session Management
- Use /save-session only for work that continues in a later session, at the point you stop
