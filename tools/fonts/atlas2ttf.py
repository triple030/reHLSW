"""Makes one TrueType font per face of the Wine Tahoma pixel atlas (tools/fonts/tahoma-atlas.json).
Every set pixel is a square of PX units. At font size = face size one square is one screen pixel (13 S22).
Usage: python -I tools/fonts/atlas2ttf.py [OUTDIR] [--only KEY]   (default app/fonts, --only builds one face)"""
import json
import os
import sys

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

PX = 64
HERE = os.path.dirname(os.path.abspath(__file__))
# atlas key: (family, pixel size, ascent, descent)
FACES = {
    '13': ('Px Tahoma 13', 13, 12, 3),
    '11': ('Px Tahoma 11', 11, 11, 2),
    '10': ('Px Tahoma 10', 10, 10, 2),
}
DOUBLED = {'13': 'Px Tahoma 13 Bold', '11': 'Px Tahoma 11 Bold', '10': 'Px Tahoma 10 Bold'}
COPYRIGHT = (
    'Wine Tahoma Copyright (c) 2004 Larry Snyder, LGPL-2.1-or-later, '
    'based on Bitstream Vera Sans Copyright (c) 2003 Bitstream, Inc. '
    'Fallback Greek, Serbian Cyrillic, and Latin Extended-A glyphs from '
    'DejaVu Sans 2.37 (Bitstream Vera License, Arev glyphs Copyright (c) 2006 '
    'Tavmjong Bah, DejaVu changes public domain). '
    'Pixel TTF derivative built for reHLSW, 2026.'
)
LICENSE_DESC = 'GNU LGPL-2.1-or-later, Bitstream Vera License, Arev License, and Public Domain (DejaVu)'
LICENSE_URL = 'https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html'


def runs(row):
    x = 0
    while x < len(row):
        if row[x] != '.':
            x0 = x
            while x < len(row) and row[x] != '.':
                x += 1
            yield x0, x
        else:
            x += 1


def bolden(g):
    rows = [''.join('#' if (x < len(r) and r[x] != '.') or (x > 0 and r[x - 1] != '.') else '.' for x in range(len(r) + 1))
            for r in g['rows']]
    return {'ox': g['ox'], 'oy': g['oy'], 'adv': g['adv'] + 1, 'rows': rows}


def build(glyphs, family, size, out, ascent=None, descent=None):
    names = ['.notdef']
    cmap = {}
    pens = {}
    adv = {}
    pen = TTGlyphPen(None)
    pens['.notdef'] = pen.glyph()
    adv['.notdef'] = (6 * PX, 0)
    top = 0
    bottom = 0
    for ch, g in sorted(glyphs.items()):
        if len(ch) != 1:
            continue
        name = 'u%04X' % ord(ch)
        pen = TTGlyphPen(None)
        xmin = None
        for r, row in enumerate(g['rows']):
            y1 = -(g['oy'] + r)  # top edge of the row, y up from the baseline
            for x0, x1 in runs(row):
                ax, bx = (g['ox'] + x0) * PX, (g['ox'] + x1) * PX
                ay, by = (y1 - 1) * PX, y1 * PX
                pen.moveTo((ax, ay))
                pen.lineTo((ax, by))
                pen.lineTo((bx, by))
                pen.lineTo((bx, ay))
                pen.closePath()
                xmin = ax if xmin is None else min(xmin, ax)
                top = max(top, y1)
                bottom = min(bottom, y1 - 1)
        names.append(name)
        cmap[ord(ch)] = name
        pens[name] = pen.glyph()
        adv[name] = (g['adv'] * PX, xmin or 0)
    if 0x20 in cmap and 0xA0 not in cmap:
        cmap[0xA0] = cmap[0x20]
    fb = FontBuilder(size * PX, isTTF=True)
    fb.setupGlyphOrder(names)
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(pens)
    fb.setupHorizontalMetrics(adv)
    if ascent is not None:
        top = ascent
    if descent is not None:
        bottom = -descent
    fb.setupHorizontalHeader(ascent=top * PX, descent=bottom * PX, lineGap=0)
    fb.setupNameTable({
        'copyright': COPYRIGHT,
        'familyName': family,
        'styleName': 'Regular',
        'licenseDescription': LICENSE_DESC,
        'licenseInfoURL': LICENSE_URL,
    })
    fb.setupOS2(sTypoAscender=top * PX, sTypoDescender=bottom * PX, sTypoLineGap=0, usWinAscent=top * PX,
                usWinDescent=-bottom * PX, version=4, fsSelection=0xC0)
    # 13 S22e: an underline is one whole pixel row with a free row above it (as GDI draws Tahoma 8 pt). Without these the
    # engine takes size / 14 px, which lands between two rows and on the text's last row
    fb.setupPost(isFixedPitch=0, underlinePosition=-PX * 5 // 2, underlineThickness=PX)
    fb.save(out)
    return top, -bottom


def main():
    args = [a for a in sys.argv[1:]]
    only = None
    if '--only' in args:
        i = args.index('--only')
        only = args[i + 1]
        del args[i:i + 2]
    outdir = args[0] if args else os.path.join(HERE, '..', '..', 'app', 'fonts')
    os.makedirs(outdir, exist_ok=True)
    sizes = json.load(open(os.path.join(HERE, 'tahoma-atlas.json'), encoding='utf-8'))['sizes']
    for key, (family, size, asc, desc) in FACES.items():
        if only is not None and key != only:
            continue
        file = family.lower().replace(' ', '-') + '.ttf'
        a, d = build(sizes[key], family, size, os.path.join(outdir, file), ascent=asc, descent=desc)
        print(f'{file}: {len(sizes[key])} glyphs, ascent {a}, descent {d}')
    for key, family in DOUBLED.items():
        if only is not None:
            break
        file = family.lower().replace(' ', '-') + '.ttf'
        _, size, asc, desc = FACES[key]
        a, d = build({c: bolden(g) for c, g in sizes[key].items()}, family, size, os.path.join(outdir, file), ascent=asc, descent=desc)
        print(f'{file}: doubled, ascent {a}, descent {d}')


main()
