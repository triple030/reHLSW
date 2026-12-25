"""Windows skins (13 S100b): a Servers window shot (window at 40, 28) against the old Classic picture (window at 0, 0),
band by band. usage: python -I tools/app/win_diff.py NEW.png OLD_APP/dist/classic/classic-main.png [DIFF.png]
The shot: `--size=1056x1010`, data `srv.info=1 srv.rcon=1 srv.filters=0 ui.toolbar.icons=icons` (the old picture's
tools have no words, 13 S100p)."""
import sys
from PIL import Image, ImageChops

new = Image.open(sys.argv[1]).convert('RGB')
old = Image.open(sys.argv[2]).convert('RGB')
W, H = old.size
new = new.crop((40, 28, 40 + W, 28 + H))
# bands in window coordinates of the old picture (client from 4, 22)
bands = [
    ('frame+caption (title, icon masked)', (0, 0, W, 22), [(4, 4, 600, 22)]),
    ('caption buttons', (W - 60, 4, W - 4, 22), []),
    ('menu bar', (4, 22, W - 4, 43), []),
    ('row Server list', (4, 43, 67, 74), []),
    ('row IP/Port label', (4, 74, 67, 101), []),
    ('IP/Port box + spin', (67, 74, W - 4, 101), [(70, 77, W - 50, 96)]),
    ('tool bar (buttons, left band)', (4, 101, 451, 126), []),
    ('tool bar (password band)', (451, 101, W - 4, 126), []),
    ('list edge left/top', (4, 126, W - 4, 128), []),
    ('status bar', (4, H - 22, W - 4, H - 4), [(4, H - 22, 600, H - 4)]),
    ('frame left/right/bottom', (0, 22, 4, H), []),
]


def cnt(box, masks):
    x0, y0, x1, y1 = box
    n = d = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if any(a <= x < c and b <= y < e for a, b, c, e in masks):
                continue
            n += 1
            if new.getpixel((x, y)) != old.getpixel((x, y)):
                d += 1
    return d, n


for name, box, masks in bands:
    d, n = cnt(box, masks)
    print(f'{name:40s} {d:6d} of {n:7d}  {100.0 * d / max(1, n):6.2f} %')
if len(sys.argv) > 3:
    diff = ImageChops.difference(new, old).point(lambda v: 255 if v else 0)
    diff.save(sys.argv[3])
