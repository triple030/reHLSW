"""Design and live crop side by side at the same scale.

Usage: python -I side.py DESIGN.png X Y W H LIVE.png X Y OUT.png
Prints the mean absolute difference of the two crops.
"""
import sys

from PIL import Image, ImageChops


def main():
    d, dx, dy, w, h, l, lx, ly, out = sys.argv[1:10]
    dx, dy, w, h, lx, ly = map(int, (dx, dy, w, h, lx, ly))
    da = Image.open(d).convert('RGB')
    if da.size == (w, h):
        # a design drawn without the window's shadow margins (extras)
        dx = dy = 0
    a = da.crop((dx, dy, dx + w, dy + h))
    b = Image.open(l).convert('RGB').crop((lx, ly, lx + w, ly + h))
    side = Image.new('RGB', (w * 2 + 8, h), (128, 128, 128))
    side.paste(a, (0, 0))
    side.paste(b, (w + 8, 0))
    side.save(out)
    g = ImageChops.difference(a, b).convert('L')
    px = g.tobytes()
    print('mean %.2f  pixels off >24: %.1f%%' % (sum(px) / len(px), sum(1 for p in px if p > 24) / len(px) * 100))


if __name__ == '__main__':
    main()
