"""Extends tools/fonts/tahoma-atlas.json with European Unicode glyphs from open-source fonts.

Sources (both verified by SHA-256 and TrueType name table before rasterizing):
1. Official Wine Tahoma (wine-10.0, GNU LGPL-2.1-or-later, Copyright (c) 2004 Larry Snyder,
   based on Bitstream Vera Sans Copyright (c) 2003 Bitstream, Inc.):
   https://gitlab.winehq.org/wine/wine/-/raw/wine-10.0/fonts/tahoma.ttf
2. Official DejaVu Sans 2.37 (Bitstream Vera License, Arev glyphs Copyright (c) 2006 Tavmjong Bah,
   DejaVu changes in public domain) used ONLY for codepoints absent from Wine Tahoma
   (Greek U+0384..U+03CE, 10 Serbian Cyrillic letters, and 35 Latin Extended-A letters incl. Latvian):
   https://github.com/dejavu-fonts/dejavu-fonts/releases/download/version_2_37/dejavu-fonts-ttf-2.37.zip

Existing glyphs in tahoma-atlas.json are never modified.

Usage:
  python -I tools/fonts/extend_wine_tahoma.py [--wine-ttf PATH] [--dejavu-ttf PATH]
"""
import argparse
import hashlib
import io
import json
import os
import tempfile
import unicodedata
import urllib.request
import zipfile

from fontTools.ttLib import TTFont
from PIL import ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ATLAS_PATH = os.path.join(HERE, 'tahoma-atlas.json')

WINE_URL = 'https://gitlab.winehq.org/wine/wine/-/raw/wine-10.0/fonts/tahoma.ttf'
WINE_SHA256 = '90f1abad4da0ce03da5d2277ee75a9600ce812d37c90eab76e0838ffa7937e55'

DEJAVU_ZIP_URL = 'https://github.com/dejavu-fonts/dejavu-fonts/releases/download/version_2_37/dejavu-fonts-ttf-2.37.zip'
DEJAVU_ZIP_SHA256 = '7576310b219e04159d35ff61dd4a4ec4cdba4f35c00e002a136f00e96a908b0a'
DEJAVU_TTF_SHA256 = '7da195a74c55bef988d0d48f9508bd5d849425c1770dba5d7bfc6ce9ed848954'

# DejaVu Sans sizes matched to Wine Tahoma cap-height, x-height, baseline, and descender:
#   atlas 10 (cap 7, x 5, desc 2) -> DejaVu Sans 10 px
#   atlas 11 (cap 8, x 6, desc 2) -> DejaVu Sans 11 px
#   atlas 13 (cap 9, x 7, desc 3) -> DejaVu Sans 12 px
DEJAVU_SIZES = {'10': 10, '11': 11, '13': 12}

PUNCT_CODEPOINTS = (
    0x2013, 0x2014,
    0x2018, 0x2019, 0x201A,
    0x201C, 0x201D, 0x201E,
    0x2022, 0x2026,
    0x2039, 0x203A,
    0x20AC, 0x2116, 0x2122,
)


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def download(url, expected_sha256):
    req = urllib.request.Request(url, headers={'User-Agent': 'reHLSW-font-tool/1.0'})
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = resp.read()
    digest = sha256_bytes(data)
    if digest != expected_sha256:
        raise RuntimeError(f'SHA-256 mismatch for {url}: got {digest}, expected {expected_sha256}')
    return data


def verify_wine_tahoma(path):
    tt = TTFont(path)
    names = {}
    for rec in tt['name'].names:
        if rec.platformID == 3 and rec.platEncID == 1:
            names[rec.nameID] = rec.toUnicode()
    c = names.get(0, '')
    lic = names.get(13, '')
    uid = names.get(3, '')
    if 'Larry Snyder' not in c or 'Wine Tahoma' not in uid or 'Lesser General Public License' not in lic:
        raise RuntimeError(f'Refusing non-Wine font at {path}: nameID0={c!r}, nameID3={uid!r}')
    return tt


def verify_dejavu_sans(path):
    tt = TTFont(path)
    names = {}
    for rec in tt['name'].names:
        if rec.platformID == 3 and rec.platEncID == 1:
            names[rec.nameID] = rec.toUnicode()
    fam = names.get(1, '')
    c = names.get(0, '')
    if fam != 'DejaVu Sans' or 'Bitstream' not in c:
        raise RuntimeError(f'Refusing unexpected fallback font at {path}: nameID1={fam!r}, nameID0={c!r}')
    return tt


def target_codepoints():
    cps = set()
    # Latin Extended-A
    cps.update(range(0x0100, 0x0180))
    # Romanian comma-below
    cps.update(range(0x0218, 0x021C))
    # Greek and Coptic monotonic range (assigned Unicode characters only)
    for cp in range(0x0384, 0x03CF):
        if unicodedata.category(chr(cp)) != 'Cn':
            cps.add(cp)
    # Basic Cyrillic plus Ukrainian ghe with upturn
    cps.update(range(0x0400, 0x0460))
    cps.update((0x0490, 0x0491))
    # Common typographic punctuation
    cps.update(PUNCT_CODEPOINTS)
    return sorted(cps)


def rasterize_glyph(font, ch):
    mask, (ox, oy) = font.getmask2(ch, mode='1', anchor='ls')
    w, h = mask.size
    rows = [''.join('#' if mask.getpixel((x, y)) else '.' for x in range(w)) for y in range(h)]
    while rows and '#' not in rows[0]:
        rows = rows[1:]
        oy += 1
    while rows and '#' not in rows[-1]:
        rows = rows[:-1]
    if not rows:
        return {'ox': 0, 'oy': 0, 'adv': max(1, round(font.getlength(ch))), 'rows': []}
    left = min(r.find('#') for r in rows if '#' in r)
    right = max(r.rfind('#') for r in rows if '#' in r)
    rows = [row[left:right + 1] for row in rows]
    ox = max(0, ox + left)
    gw = right - left + 1
    adv = max(1, round(font.getlength(ch)), ox + gw + 1)
    return {'ox': ox, 'oy': oy, 'adv': adv, 'rows': rows}


def main():
    ap = argparse.ArgumentParser(description='Extend tahoma-atlas.json from Wine Tahoma and DejaVu Sans.')
    ap.add_argument('--wine-ttf', help='Local path to official Wine wine-10.0 fonts/tahoma.ttf')
    ap.add_argument('--dejavu-ttf', help='Local path to official DejaVuSans.ttf 2.37')
    ap.add_argument('--atlas', default=ATLAS_PATH, help='Path to tahoma-atlas.json')
    args = ap.parse_args()

    with tempfile.TemporaryDirectory() as tmp:
        if args.wine_ttf:
            wine_path = args.wine_ttf
        else:
            wine_path = os.path.join(tmp, 'wine-tahoma-10.0.ttf')
            with open(wine_path, 'wb') as f:
                f.write(download(WINE_URL, WINE_SHA256))
        if sha256_bytes(open(wine_path, 'rb').read()) != WINE_SHA256:
            raise RuntimeError(f'Wine Tahoma SHA-256 mismatch at {wine_path}')

        if args.dejavu_ttf:
            dv_path = args.dejavu_ttf
        else:
            zdata = download(DEJAVU_ZIP_URL, DEJAVU_ZIP_SHA256)
            dv_path = os.path.join(tmp, 'DejaVuSans.ttf')
            with zipfile.ZipFile(io.BytesIO(zdata)) as zf:
                member = [n for n in zf.namelist() if n.endswith('/DejaVuSans.ttf')][0]
                with open(dv_path, 'wb') as f:
                    f.write(zf.read(member))
        if sha256_bytes(open(dv_path, 'rb').read()) != DEJAVU_TTF_SHA256:
            raise RuntimeError(f'DejaVu Sans SHA-256 mismatch at {dv_path}')

        wine_tt = verify_wine_tahoma(wine_path)
        dv_tt = verify_dejavu_sans(dv_path)
        wine_cmap = wine_tt.getBestCmap()
        dv_cmap = dv_tt.getBestCmap()

        with open(args.atlas, 'r', encoding='utf-8') as f:
            data = json.load(f)

        cps = target_codepoints()
        for sz_key in ('13', '11', '10'):
            glyphs = data['sizes'][sz_key]
            before = len(glyphs)
            wf = ImageFont.truetype(wine_path, int(sz_key))
            df = ImageFont.truetype(dv_path, DEJAVU_SIZES[sz_key])
            added_wine = 0
            added_dv = 0
            for cp in cps:
                ch = chr(cp)
                if ch in glyphs:
                    continue
                # Keep the full Greek monotonic block cohesive in DejaVu Sans
                # (Wine Tahoma only has math symbol pi at U+03C0).
                if cp in wine_cmap and not (0x0384 <= cp <= 0x03CE):
                    glyphs[ch] = rasterize_glyph(wf, ch)
                    added_wine += 1
                elif cp in dv_cmap:
                    glyphs[ch] = rasterize_glyph(df, ch)
                    added_dv += 1
                else:
                    raise RuntimeError(f'Missing U+{cp:04X} in both Wine Tahoma and DejaVu Sans')
            # Sort keys by codepoint while keeping every value untouched.
            data['sizes'][sz_key] = dict(sorted(glyphs.items(), key=lambda kv: ord(kv[0])))
            print(f'size {sz_key}: {before} -> {len(glyphs)} glyphs (+{added_wine} Wine Tahoma, +{added_dv} DejaVu Sans)')

        with open(args.atlas, 'w', encoding='utf-8') as f:
            json.dump(data, f, ensure_ascii=False, separators=(',', ':'))


if __name__ == '__main__':
    main()
