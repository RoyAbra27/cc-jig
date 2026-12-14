---
name: deck-workflow
description: Plan, build, check and publish a slide deck as a Slides artifact (the hosted deck type). Covers the talk's order and a facts ledger before any slide, a copy review for non-English decks, and headless checks that catch overflow, text spilling out of cards, fonts that did not load and right-to-left (Hebrew/Arabic) bidi traps. It publishes without overwriting someone else's edits. Use whenever the user asks for a deck, slides, a presentation, talk or pitch without naming a file format, asks to fix, translate, restyle, shorten or QA an existing deck, or mentions Hebrew, Arabic or RTL slides, even if they only say "make slides about X" or "check my deck". Not for an editable .pptx file (anthropic-skills:pptx) or a motion-heavy deck presented from a local HyperFrames server (hyperframes:slideshow).
---

# Deck workflow

A deck fails in front of a room in three ways: a claim that isn't true, a slide the audience can't follow without the glossary, and a slide that looks broken (text cut off, out of its card, in a fallback font, Latin and Hebrew in the wrong order). The person can only check these by clicking through every slide. This skill moves those checks before they see it. The Slides type's own instructions decide the format; this skill adds the planning, the checks and the publishing safety around them.

Scripts (in this skill's `scripts/`; Python 3, the `agent-browser` CLI, and pillow for `sheet.py` via `uv run --no-project --with pillow python -I`). All take `<root>`, a working folder whose `project/` mirrors the artifact's files (`project/deck.json`, `project/deck.css`, `project/slides/<id>.html`):
- `lint.py <root> [--ban ban.txt]`: the type's static rules (one `<aside>`, last; text 24px or more; box and nesting limits; CSS Slides drops), `dir`/`lang` on RTL slides, the bidi trap, banned words, files not in `order`. Prints `problems: N`.
- `preview.py <root> [--blobs map.json]`: one page per slide built the way the type's `viewer.md` describes, into `<root>/preview/`.
- `shoot.sh <root> [id ...]`: screenshots into `<root>/shots/` and one verdict line per slide: `fonts ok; fits` or the problems.
- `sheet.py <root>`: 3x3 contact sheets; `sheet.py <root> --zoom <id> x0 y0 x1 y1 [k]` enlarges one spot of one shot.
- `deck_text.py <root> <out.txt>`: every slide's text and notes in order, for a copy review.

## 0. Pick the engine

| The person needs | Use |
|---|---|
| A deck to present or share by link (the default) | This skill, on the Slides artifact type |
| A .pptx file they will edit in PowerPoint or Keynote | `anthropic-skills:pptx`; its QA renders through LibreOffice, which swaps fonts, so check RTL text by eye |
| Animation, video and branching, presented from their own machine | `hyperframes:slideshow`; it runs a local `hyperframes present` server and gives no hosted link |

## 1. Before any slide: the room, the order, the facts

- **The room.** Write down who is listening, what they will decide or do after the talk, and how many minutes it runs (about one to two minutes a slide). Their level sets the depth: engineers get the real component names and no basics, a general audience gets the idea before the name.
- **Teaching order.** One claim per slide, in the order the audience needs it. Define each term on the first slide that uses it, so no slide depends on the glossary; a glossary at the end is a backup. Before writing, read the outline as a stranger and mark every term used before it is explained.
- **Facts ledger.** Every number, name and claim that goes on a slide gets a line in `<root>/facts.md` with its source: a file and line, a query, a measurement you ran. If a number has no source, it stays off the slide. A comparison is measured against the alternative the audience would really pick (a compressed copy, not the raw one); a claim that is only true against a strawman is the kind of thing an expert in the room will catch. Invented example data is labelled as invented on the slide itself.
- **Personal data.** Aggregates and pseudonymous IDs only; no names, contact details or raw rows on a slide or in its notes.

## 2. Build on the Slides type

Call `guide` with intent `slides` for the type, and read the type's `SKILL.md`, `artifact-type/reference/format.md` and `layout.md` (`read_file` on the artifact) before the first slide. They change between versions, so read them rather than relying on memory or on this file. Then:
- Keep `<root>/base/` as a copy of the artifact's files exactly as you last read or published them, with the version id in `<root>/base/VERSION`. That copy is what tells you later which differences are someone else's edits.
- Edit slides with the Edit tool, or the type's narrow `sed` form for one identical change across slides, never a patch script: the type requires it, and a targeted edit leaves the person's hand edits on the same slide alone.
- Right-to-left slides get `dir="rtl"` and `lang` on every `<section>`. A Latin word followed by punctuation and a number (`ה-API: 3`) renders in the wrong order in RTL; wrap the Latin word in `<span dir="ltr">`. Lint finds these; a renderer never reports them.
- Speaker notes go in the slide's `<aside>`: what to say, the number's source, the likely question.

## 3. Copy pass (non-English decks, and any deck heavy with jargon)

Run `deck_text.py` and give the text to a native-language reviewer (Hebrew: the `hebrew-copywriter` agent) with the medium, the audience and the facts ledger. Treat each finding as a hypothesis, not an instruction: check it against the ledger and the audience, and reject the ones that change a fact or only reword what already reads naturally. Each concept keeps one term across slides, notes and glossary. Put every retired term in `<root>/ban.txt`, one per line, so `lint.py --ban` catches it if it returns in a later edit.

## 4. Checks, before anyone sees it

```bash
python -I scripts/lint.py <root> --ban <root>/ban.txt            # expect: problems: 0
python -I scripts/preview.py <root> && bash scripts/shoot.sh <root>  # expect: every line "fonts ok; fits"
uv run --no-project --with pillow python -I scripts/sheet.py <root>  # then look at every sheet
```

What a verdict means and the usual fix:
- `SCROLL` / `BOTTOM`: content runs past the bottom margin (y 952). Cut words or a bullet; don't shrink text below 24px.
- `X` / `WIDE`: past a side margin, or one word wider than its box. Shorten it or give the box more width.
- `SPILL`: text runs out of a painted box (a card, a step, a callout) without any scroll, usually a flex child squeezed by its neighbours. Two `flex-grow` children in one column split the free space between them, so a card that should grow gets half; remove the spacer or give the card the room.
- `OVERRIDDEN <rule> 120px -> 32px`: a `deck.css` font size that loses to a more specific rule (`.card p` beats `.big`), so the text shows at the other size. Raise the rule's specificity (`.card .big`) rather than adding inline sizes.
- `FONTS MISSING <family> <weight>`: that face did not load, or the CSS names a family with no face in `deck.json`. The slide would show in a fallback font.

Then look. Open each contact sheet, and zoom (`--zoom`) into small labels, charts and every line that mixes directions. The scripts measure boxes; they can't tell whether the hierarchy reads, a slide is crowded or a chart makes its point. The preview also can't show `<x-embed>` content (blanked), transitions, or uploaded pictures unless you pass `--blobs`, and it shows fragments in their final state. Say which of these the deck uses when you report.

## 5. Publish without overwriting anyone

1. `list_files` gives the live version and each file's sha256. If the version equals `base/VERSION`, go to step 3.
2. It moved: someone edited the deck. Write the live hashes as `<sha256>  <path>` lines to `<root>/live.sha` and run `(cd <root>/base && sha256sum -c --quiet ../live.sha)`. Each line it prints is a file they changed or added; also compare the two file lists for a file they removed. Read those files into `<root>/live/`. Where only they changed a file, take theirs into `project/`. Where you both did, redo your change on their copy: their words stay unless the request overrules them, and the report names each one you changed.
3. `publish_files` with `mode: "patch"`, `base_version` = the live version, and only the files that differ from live (`as` = the path `list_files` shows). A refusal for a stale base means someone saved again: back to step 1.
4. `list_files` again and compare each sent file's sha256 with `sha256sum` of your local copy. Then refresh `base/` and `base/VERSION`.
5. Give the link, and open it in the person's browser when you can.

## 6. Report

Lead with the link, then the proof: `problems: 0`, `N/N fits`, the sheets you looked at, the hash match. Then any hand edits you changed and why, facts you could not verify (and kept off the slides), and what the preview could not show (step 4).
