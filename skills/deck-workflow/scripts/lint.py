"""Static checks for a Slides-type deck before preview or publish. Exit 1 if anything is found.

usage: python lint.py <root> [--ban words.txt]
  <root>/project/{deck.json,deck.css,slides/<id>.html}
  --ban: one string per line that must not appear in slide text (retired terms, wrong names).

Rules come from the type's format.md: one <aside> per slide and last, text >= 24px, <= 200 boxes,
<= 15 nested <div>s, no script/iframe/canvas/object outside <x-embed>, CSS that Slides drops,
dir="rtl" + lang on right-to-left slides. Plus the bidi trap below, which no renderer reports.
"""
import json
import re
import sys
from html.parser import HTMLParser
from pathlib import Path

VOID = {"br", "img", "hr", "input", "meta", "link", "source", "wbr"}
RTL = re.compile(r"[֐-׿؀-ۿ]")
DROPPED_PROPS = re.compile(
    r"(?<![\w-])(z-index|float|clip-path|mask|word-break|hyphens|text-wrap|text-overflow|"
    r"grid-template-areas|grid-area|text-indent|outline)\s*:|position\s*:\s*(fixed|sticky)")
DROPPED_SEL = re.compile(r"\[|:is\(|:where\(|:has\(|::first-line|::first-letter")
# A bare Latin word, then punctuation, then a digit, inside right-to-left text: bidi rule W7 makes
# the digit left-to-right, so "ה-DB: 24" shows as "ה-24 :DB". Fix: <span dir="ltr"> round the word.
BIDI = re.compile(r"[A-Za-z][\w.()]*[:,;]\s*\d")
ISOLATE = re.compile(r'<(span|p|h[1-3]|td|th|li)[^>]*\bdir="ltr"[^>]*>.*?</\1>', re.S)


class Slide(HTMLParser):
    def __init__(self):
        super().__init__()
        self.stack, self.count, self.depth, self.errs, self.top, self.embed = [], 0, 0, [], [], 0

    def handle_starttag(self, tag, attrs):
        self.count += 1
        if len(self.stack) == 1:
            self.top.append(tag)
        if tag == "x-embed":
            self.embed += 1
        if tag in ("script", "iframe", "canvas", "object") and not self.embed:
            self.errs.append(f"<{tag}> outside x-embed")
        if tag not in VOID:
            self.stack.append(tag)
            self.depth = max(self.depth, self.stack.count("div"))

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        if not self.stack or self.stack[-1] != tag:
            self.errs.append(f"</{tag}> closes {self.stack[-1:] or 'nothing'}")
        else:
            self.stack.pop()
            if tag == "x-embed":
                self.embed -= 1


def visible_text(src):
    src = re.sub(r"<aside>.*?</aside>", "", src, flags=re.S)
    return re.sub(r"<x-embed\b.*?</x-embed>", "", src, flags=re.S)


def main():
    sys.stdout.reconfigure(encoding="utf-8")  # Hebrew/Arabic text on a cp1252 Windows console
    root = Path(sys.argv[1]) / "project"
    ban = []
    if "--ban" in sys.argv:
        ban = [l.strip() for l in Path(sys.argv[sys.argv.index("--ban") + 1]).read_text(encoding="utf-8").splitlines() if l.strip()]
    order = json.loads((root / "deck.json").read_text(encoding="utf-8"))["order"]
    total = 0
    for sid in order:
        f = root / "slides" / f"{sid}.html"
        if not f.exists():
            print(sid, ["in order but no file"]); total += 1; continue
        src = f.read_text(encoding="utf-8")
        p = Slide(); p.feed(src)
        probs = list(p.errs)
        if p.stack:
            probs.append(f"unclosed {p.stack}")
        tag = re.match(r"\s*<section\b([^>]*)>", src)
        attrs = tag.group(1) if tag else ""
        if not tag or f'id="{sid}"' not in attrs:
            probs.append("first tag is not <section id=\"%s\">" % sid)
        if p.top.count("aside") > 1 or ("aside" in p.top and p.top[-1] != "aside"):
            probs.append("<aside> must be one, and last")
        if p.count > 200:
            probs.append(f"{p.count} elements (> 200)")
        if p.depth > 15:
            probs.append(f"{p.depth} nested divs (> 15)")
        probs += [f"font {m.group(0)}" for m in re.finditer(r"font-size:\s*(\d+(?:\.\d+)?)px", src) if float(m.group(1)) < 24]
        probs += [f"dropped CSS {m.group(0)}" for m in DROPPED_PROPS.finditer(" ".join(re.findall(r'style="([^"]*)"', src)))]
        text = visible_text(src)
        if RTL.search(re.sub(r"<[^>]+>", "", text)):
            if 'dir="rtl"' not in attrs:
                probs.append('right-to-left text but no dir="rtl" on <section>')
            if "lang=" not in attrs:
                probs.append("no lang on <section>")
            flat = re.sub(r"<[^>]+>", " ", ISOLATE.sub(" ", text))
            for line in flat.split("\n"):
                if RTL.search(line):
                    probs += [f"bidi {line[max(0, m.start() - 12):m.end() + 6].strip()!r}" for m in BIDI.finditer(line)]
        plain = re.sub(r"<[^>]+>", " ", text)
        probs += [f"banned {w!r}" for w in ban if w in plain]
        total += bool(probs)
        print(sid, "OK" if not probs else probs)

    css_file = root / "deck.css"
    css = css_file.read_text(encoding="utf-8") if css_file.exists() else ""
    css_probs = [f"font {m.group(0)}" for m in re.finditer(r"font-size:\s*(\d+(?:\.\d+)?)px", css) if float(m.group(1)) < 24]
    css_probs += [f"dropped selector {s.strip()[:40]!r}" for s in re.findall(r"([^{}]+)\{", css)
                  if not s.strip().startswith("@") and DROPPED_SEL.search(s)]
    css_probs += [f"dropped CSS {m.group(0)}" for m in DROPPED_PROPS.finditer(css)]
    print("deck.css", "OK" if not css_probs else css_probs)
    total += bool(css_probs)
    extra = sorted({p.stem for p in (root / "slides").glob("*.html")} - set(order))
    if extra:
        print("files not in order:", extra); total += 1
    print("problems:", total)
    sys.exit(1 if total else 0)


main()
