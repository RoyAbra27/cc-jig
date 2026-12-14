"""Build one preview page per slide of a Slides-type deck, following the type's
artifact-type/reference/viewer.md recipe, for headless screenshots (shoot.sh).

usage: python preview.py <root> [--blobs map.json]
  <root>/project/{deck.json,deck.css,slides/<id>.html}  ->  <root>/preview/<id>.html + order.txt
  --blobs: JSON {"<blob id>": "<local image path>"} so uploaded pictures (/_blob/<id>) show;
           without it they become grey boxes of the same size.
"""
import json
import pathlib
import re
import sys

# ponytail: base CSS and fixups copied from viewer.md; re-copy when the type's contract changes it.
BASE_CSS = """
* { margin: 0 }
body { font: 32px/1.2 sans-serif }
body > section { width: 1920px !important; height: 1080px !important; overflow: hidden !important; box-sizing: border-box !important; position: relative; isolation: isolate }
section[hidden], aside, noscript { display: none !important }
h1 { font-size: 96px; font-weight: 600 }
h2 { font-size: 64px; font-weight: 600 }
h3 { font-size: 44px; font-weight: 600 }
p, li, h1, h2, h3, td, th { overflow-wrap: break-word; text-wrap: pretty }
table { width: 100%; border-collapse: separate; border-spacing: 0; border: solid #0003; border-width: 2px 0 0 2px }
th, td { padding: .35em .6em; text-align: left; border: solid #0003; border-width: 0 2px 2px 0 }
x-shape, x-icon, x-embed { display: block }
x-embed { background: #8884 !important }
html, body { background: #888 }
"""
FIXUPS = """<script>
document.querySelectorAll('.fragment').forEach(e => e.classList.add('visible'));
for (const s of document.querySelectorAll('body > section')) {
  for (const c of s.children) {
    if (getComputedStyle(c).position !== 'absolute') break;
    c.style.zIndex = '-1';
  }
}
for (const el of document.querySelectorAll('section *')) {
  const p = getComputedStyle(el.parentElement);
  if (p.display.includes('flex') && p.flexDirection.startsWith('column') && parseFloat(getComputedStyle(el).flexGrow) > 0) el.style.minHeight = '0';
}
</script>"""
GREY = ("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='16' height='9'>"
        "<rect width='16' height='9' fill='%23bbb'/></svg>")

root = pathlib.Path(sys.argv[1])
blobs = {}
if "--blobs" in sys.argv:
    blobs = json.loads(pathlib.Path(sys.argv[sys.argv.index("--blobs") + 1]).read_text(encoding="utf-8"))
proj = root / "project"
out = root / "preview"
out.mkdir(exist_ok=True)
deck = json.loads((proj / "deck.json").read_text(encoding="utf-8"))
css = (proj / "deck.css").read_text(encoding="utf-8") if (proj / "deck.css").exists() else ""
if deck.get("size") == "4:3":
    BASE_CSS = BASE_CSS.replace("width: 1920px", "width: 1440px")
faces = deck.get("faces", {}).values()
head = "".join(f'<link rel="stylesheet" href="{f["href"]}">' for f in faces if f.get("href"))
head += "".join(
    f'<style>@font-face{{font-family:"{f["family"]}";src:url("{(proj / f["src"]).as_uri()}")}}</style>'
    for f in faces if f.get("src") and not f.get("href"))
fams = "|".join(f["family"] for f in faces if f.get("family"))

written = []
for sid in deck["order"]:
    body = (proj / "slides" / f"{sid}.html").read_text(encoding="utf-8")
    if re.match(r"\s*<section[^>]*\bdata-flat\b", body):
        continue
    body = re.sub(r"(<x-embed\b[^>]*>).*?(</x-embed>)", r"\1\2", body, flags=re.S)
    tag = re.match(r"\s*<section\b[^>]*>", body)
    if tag:  # a skipped (hidden) slide is still previewed
        body = re.sub(r"\s+hidden(?=[\s>])", "", tag.group(0)) + body[tag.end():]
    for m in set(re.findall(r'src="/_blob/([^"]+)"', body)):
        local = blobs.get(m)
        body = body.replace(f'src="/_blob/{m}"', f'src="{pathlib.Path(local).resolve().as_uri() if local else GREY}"')
    page = (f'<!DOCTYPE html><html><head><meta charset="utf-8">{head}<style>{BASE_CSS}</style>'
            f'<style id="deck-css">{css}</style></head><body data-fams="{fams}">{body}{FIXUPS}</body></html>')
    (out / f"{sid}.html").write_text(page, encoding="utf-8")
    written.append(sid)
(out / "order.txt").write_text("\n".join(written) + "\n", encoding="utf-8", newline="\n")
print(len(written), "preview pages in", out)
