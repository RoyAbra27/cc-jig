"""Tile slide screenshots into 3x3 contact sheets, and zoom into one spot of one shot.

usage: python sheet.py <root>                         -> <root>/sheet1.png, sheet2.png, ...
       python sheet.py <root> --zoom <id> x0 y0 x1 y1 [k]  -> <root>/zoom-<id>.png
         (pixel box on the full-size shot, enlarged k times, default 2: read small labels and
          mixed-direction lines there, a contact sheet is too small for that)
"""
import sys
from pathlib import Path

from PIL import Image

d = Path(sys.argv[1])
if "--zoom" in sys.argv:
    i = sys.argv.index("--zoom")
    sid, box = sys.argv[i + 1], tuple(map(int, sys.argv[i + 2:i + 6]))
    k = int(sys.argv[i + 6]) if len(sys.argv) > i + 6 else 2
    im = Image.open(d / "shots" / f"{sid}.png").crop(box)
    im.resize((im.width * k, im.height * k), Image.LANCZOS).save(d / f"zoom-{sid}.png")
    print(d / f"zoom-{sid}.png")
    sys.exit()
order = [s for s in (d / "preview" / "order.txt").read_text(encoding="utf-8").split() if (d / "shots" / f"{s}.png").exists()]
for n in range(0, len(order), 9):
    chunk = order[n:n + 9]
    sheet = Image.new("RGB", (1920, 1080), (120, 120, 120))
    for i, sid in enumerate(chunk):
        im = Image.open(d / "shots" / f"{sid}.png").convert("RGB")
        im.thumbnail((636, 356))
        sheet.paste(im, ((i % 3) * 640 + 2, (i // 3) * 360 + 2))
    out = d / f"sheet{n // 9 + 1}.png"
    sheet.save(out)
    print(out, f"slides {n + 1}-{n + len(chunk)}:", " ".join(chunk))
