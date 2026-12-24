## Skill and agent router

When a situation below applies, use the listed skill or agent and say so in one line: "Using <name> to <purpose>". Process skills (brainstorming, debugging, consult, buy-vs-build) come before implementation. A quick question, lookup, or summary needs no skill. A skill that a row, a rule or another skill names but your skill list lacks: Read `~/.claude/skills/<name>/SKILL.md` and follow it. A row marked user-invoked is only suggested.

| Situation | Reach for |
|---|---|
| New feature, behavior change, "let's build X", "add an endpoint/module/flow" | `brainstorming` first; `buy-vs-build` the moment a known category appears; `testing-workflow` (failing-first check) before implementation |
| Bug, failing test, unexpected behavior, "it doesn't work", "why is X happening/playing/showing", or a build, render or test I ran failed or looks wrong | `debugging-protocol` first (scaled by risk); then `testing-workflow` (failing repro test) |
| A written spec or implementation plan is finished, before you ask for approval (including a plan agreed in chat that adds or changes hooks, settings or CLAUDE.md), or the user says "red team", "attack/poke holes in this plan", "team lead review" | `plan-redteam` (it dispatches `plan-redteam-lead`, then you defend each attack with evidence); `plan-redteam-gate.sh` blocks ExitPlanMode without it |
| The user says "reflect", "what went wrong", "learn from this session" | `/reflect` (the final `/save-session` runs it too) |
| "Where is X used", "how does Y work", "which files touch Z" across many files | `explore-cheap` agent when the search would pull many files into context and only the conclusion matters; search directly when a few greps answer it. Prefer it over the built-in Explore |
| Product ideas, "what would make this 10x", "dream up features", competitor or UX research for a roadmap | `product-dreamer` agent; `anthropic-skills:deep-research` instead for a broad multi-source report outside one product |
| Reviewing a diff | `ponytail-review` for over-engineering, `/simplify` to apply cleanups, `/code-review` for correctness. Pick the one the request names or implies; run several only when the user asks. Any review-and-fix loop: when a bug class is flagged, fix every instance, not just the cited line; one full pass writes its findings to a file and that list is frozen; the fix wave closes each finding with a check (grep, test, command) or a won't-fix reason; the re-check covers only that list, and anything new goes to the user as a list, not into another round (added 2026-11-11, frozen 2026-11-24) |
| A large branch (15+ commits, or auth/personal data/infra/public API) is about to merge or ship, or the user says "full audit", "massive review", "what did we miss", "multiple reviewers" | `branch-audit` (parallel Opus lanes, one consolidator, user decisions, one fix wave); add `security-audit` as the security lane when auth, personal data or a public API is touched |
| Security question, focused vuln review, "pen test", "security audit" of a codebase | suggest `/security-audit` (user-invoked; Cloudflare, token heavy); `/security-review` for just the pending diff |
| Architecture or flow diagram, ERD, sequence, or a one-page explainer to share | `archify` |
| Redesign or improve a website, landing page or web dashboard, Android app UX/UI, or a new marketing page | `frontend-flow` (chains impeccable, unslop, mobile MCP); not impeccable or unslop directly |
| Write or rewrite English marketing copy (landing page, headlines, CTAs) | `copywriting`; the project's PRODUCT.md wins over its eyebrow templates; Hebrew: `hebrew-copywriter` agent (added 2026-12-20) |
| "Improve the architecture", find refactor/deepening opportunities across a repo | `/improve-codebase-architecture` (user-invoked) |
| "Grill me", walk a design's open decisions one by one with a recommended answer each; recording domain terms or an ADR while designing | `grilling`; `domain-modeling` (both also called by improve-codebase-architecture) (added 2026-12-06) |
| Steps only the user can do (cloud console, secrets, CI setup, cutover) | `wizard` to generate a guided bash script, instead of a long prose checklist |
| New or edited skill | `skill-creator:skill-creator`, with `evals/evals.json` alongside it |
| Revising a rendered video from feedback, splicing TTS takes, or about to send a new cut | `video-iteration` (span renders, frame-diff at cuts, VO join and loudness checks); `video-critic` agent for a frames-only review of a whole cut. New video from scratch: `hyperframes:hyperframes` (added 2026-11-24) |
| A deck, slides, presentation or talk with no file format named, or checking, fixing or translating one | `deck-workflow` (Slides artifact type: facts ledger, copy pass, lint + rendered fit checks, publish over others' edits). Editable .pptx: `anthropic-skills:pptx`; motion deck from a local server: `hyperframes:slideshow` (added 2026-12-14) |
| Drive or screenshot a web page | `agent-browser` CLI via Bash for headless checks (`snapshot -i`, `close` when done); `claude-in-chrome` only when the user's logged-in Chrome is needed |
| A hard plan, or a bug that survived two fix attempts, with effort already high | suggest `/advisor` (user-invoked); never for routine work (added 2026-11-25) |
| "Keep going until the tests pass / the build is green" | suggest `/goal` with a turn cap (user-invoked) (added 2026-11-25) |
| Waiting on a stream: `adb logcat`, deploy logs, `gh run watch`, a dev server | the Monitor tool on that stream, never a sleep-and-poll loop (added 2026-11-25) |
