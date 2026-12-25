"""Menu check sheet (tools/app/menu_check.ps1): per menu the entries in every skin and mode (must be equal), the panel
inside its window, and one picture: a row per skin; columns app dark, design dark, app bright, design bright
(the design extra of the same name, cut at the app's menu place).

Usage: python -I tools/app/menu_sheet.py OUT_DIR MENUS_TSV DESIGN_DIR
"""
import os
import re
import sys

from PIL import Image, ImageDraw

SKINS = ['rehlsw']
# the reHLSW Retro themes (13 S100) run once, as bright; they take part when menu_check.ps1 ran them
WIN = ['retrodark', 'retrobright']


# the 2003 Original look has one mode: it runs once, as dark; it takes part when menu_check.ps1 ran it
OLD = ['2003']


def themes_of(skin):
    return ('bright',) if skin in WIN else ('dark',) if skin in OLD else ('dark', 'bright')
# where the window starts in the design PNGs (shadow margins); the app shots start at 40, 28
DESIGN_AT = {'rehlsw': (60, 44)}
APP_AT = (40, 28)
PAD = 28


def shot_of(base, name):
    for pre, tag in (('settings', '-settings'),):
        if name.startswith(pre):
            return base.replace('.png', tag + '.png')
    return base


def read_menus(path):
    out = []
    if not os.path.exists(path):
        return out
    for line in open(path, encoding='utf-8'):
        p = line.rstrip('\n').split('\t')
        if len(p) < 6 or p[0] != 'menu':
            continue
        win = [int(v) for v in p[3].split(',')]
        box = [int(v) for v in p[4].split(',')]
        out.append({'tag': p[2], 'win': win, 'box': box, 'entries': p[5]})
    return out


def main():
    out, table, design = sys.argv[1], sys.argv[2], sys.argv[3]
    global SKINS
    SKINS = SKINS + [w for w in OLD + WIN if os.path.isdir(os.path.join(out, w))]
    rows = []
    for line in open(table, encoding='utf-8'):
        if line.startswith('#') or not line.strip():
            continue
        c = line.rstrip('\n').split('\t')
        # column 6: the skins that have this menu (none: every skin)
        rows.append((c[0], c[4] if len(c) > 4 else '-', c[5].split(',') if len(c) > 5 and c[5] else None))
    report = []
    bad = 0
    all_skins = SKINS
    for name, extra, own in rows:
        seen = {}
        cells = {}
        SKINS = [s for s in all_skins if own is None or s in own]
        if not SKINS:
            continue
        for skin in SKINS:
            for theme in themes_of(skin):
                base = os.path.join(out, skin, '%s-%s.png' % (name, theme))
                menus = read_menus(base + '.menus.txt')
                if not menus:
                    continue
                seen[(skin, theme)] = ' || '.join(m['entries'] for m in sorted(menus, key=lambda m: m['tag']))
                for m in menus:
                    # design rules T5: a separator never stands first, last or twice in a row
                    e = [x.strip() for x in m['entries'].split(' | ')]
                    if e and (e[0] == '-' or e[-1] == '-' or any(x == y == '-' for x, y in zip(e, e[1:]))):
                        report.append('%s %s %s: %s separator first, last or twice: %s' % (name, skin, theme, m['tag'], m['entries']))
                        bad += 1
                for m in menus:
                    wx, wy, ww, wh = m['win']
                    x, y, w, h = m['box']
                    if x < wx or y < wy or x + w > wx + ww + 0.5 or y + h > wy + wh + 0.5:
                        report.append('%s %s %s: %s panel %s outside window %s' % (name, skin, theme, m['tag'], m['box'], m['win']))
                        bad += 1
                png = shot_of(base, name)
                if os.path.exists(png):
                    xs = [m['box'][0] for m in menus] + [m['box'][0] + m['box'][2] for m in menus]
                    ys = [m['box'][1] for m in menus] + [m['box'][1] + m['box'][3] for m in menus]
                    cells[(skin, theme)] = (png, (min(xs) - PAD, min(ys) - PAD, max(xs) + PAD, max(ys) + PAD))
        missing = [(s, t) for s in SKINS for t in themes_of(s) if (s, t) not in seen]
        if missing:
            report.append('%s: no menu in %s' % (name, ', '.join('%s %s' % x for x in missing)))
            bad += 1
        values = sorted(set(seen.values()))
        # the check marks follow the state of each run (the current skin of the Skin combo); the entries must match
        labels = sorted(set(re.sub(r'\[[x ]\] ', '', v) for v in seen.values()))
        if len(values) > 1 and len(labels) == 1:
            report.append('%s: %s (checks follow each run)' % (name, labels[0]))
        elif len(values) > 1:
            report.append('%s: entries differ' % name)
            for k, v in sorted(seen.items()):
                report.append('  %s %s: %s' % (k[0], k[1], v))
            bad += 1
        elif values:
            report.append('%s: %s' % (name, values[0]))
        if not cells:
            continue
        w = max(b[2] - b[0] for _, b in cells.values())
        h = max(b[3] - b[1] for _, b in cells.values())
        sheet = Image.new('RGB', (4 * w + 5 * 8, len(SKINS) * h + (len(SKINS) + 1) * 8), (255, 0, 255))
        for r, skin in enumerate(SKINS):
            for k, theme in enumerate(themes_of(skin)):
                if (skin, theme) not in cells:
                    continue
                png, box = cells[(skin, theme)]
                y0 = 8 + r * (h + 8)
                sheet.paste(Image.open(png).convert('RGB').crop(box), (8 + 2 * k * (w + 8), y0))
                d = os.path.join(design, skin, 'png-' + theme, extra + '.png')
                if extra != '-' and os.path.exists(d):
                    dx, dy = DESIGN_AT[skin][0] - APP_AT[0], DESIGN_AT[skin][1] - APP_AT[1]
                    dbox = (box[0] + dx, box[1] + dy, box[2] + dx, box[3] + dy)
                    sheet.paste(Image.open(d).convert('RGB').crop(dbox), (8 + (2 * k + 1) * (w + 8), y0))
        ImageDraw.Draw(sheet).text((4, 0), name, fill=(255, 255, 255))
        sheet.save(os.path.join(out, 'sheet-%s.png' % name))
    with open(os.path.join(out, 'report.txt'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(report) + '\n')
    print('\n'.join(report))
    print('%d problems' % bad)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
