# Writes packages/rehlsw_core/lib/src/common/legacy_tables.g.dart: the tables of the old code pages server and player names
# come in (02-queries rule 94). Characters from Python's codecs (gbk, cp949, cp932, cp950, cp1251, cp1252); character
# frequency ranks from the tables of chardet 5.1.0 as vendored by pip (Mozilla's universal charset detector data, LGPL 2.1+).
# usage: python -I tools/core/legacy_tables.py
import base64, os

from pip._vendor.chardet.big5freq import BIG5_CHAR_TO_FREQ_ORDER
from pip._vendor.chardet.euckrfreq import EUCKR_CHAR_TO_FREQ_ORDER
from pip._vendor.chardet.gb2312freq import GB2312_CHAR_TO_FREQ_ORDER
from pip._vendor.chardet.jisfreq import JIS_CHAR_TO_FREQ_ORDER
from pip._vendor.chardet.version import __version__ as CHARDET_VERSION

assert CHARDET_VERSION == '5.1.0', CHARDET_VERSION
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', '..', 'packages', 'rehlsw_core', 'lib', 'src', 'common', 'legacy_tables.g.dart')

TOP = 256  # 3 points
# name, codec, leads, trails, frequent (2 points), private use kept (GBK only)
PAGES = [
    ('gbk', 'gbk', (0x81, 0xFE), (0x40, 0xFE), 1024, True),
    ('cp949', 'cp949', (0x81, 0xFE), (0x41, 0xFE), 512, False),
    ('cp932', 'cp932', (0x81, 0xFC), (0x40, 0xFC), 1024, False),
    ('cp950', 'cp950', (0x81, 0xFE), (0x40, 0xFE), 1024, False),
]


def rank(name, l, t):
    """Frequency rank of the character of a pair in its language (smaller = more frequent), None = not ranked."""
    if name in ('gbk', 'cp949'):
        if l < 0xB0 or t < 0xA1:
            return None
        o, tab = 94 * (l - 0xB0) + t - 0xA1, GB2312_CHAR_TO_FREQ_ORDER if name == 'gbk' else EUCKR_CHAR_TO_FREQ_ORDER
    elif name == 'cp950':
        if l < 0xA4 or not (0x40 <= t <= 0x7E or t >= 0xA1):
            return None
        o, tab = 157 * (l - 0xA4) + (t - 0xA1 + 63 if t >= 0xA1 else t - 0x40), BIG5_CHAR_TO_FREQ_ORDER
    else:
        if 0x81 <= l <= 0x9F:
            row = l - 0x81
        elif 0xE0 <= l <= 0xEF:
            row = l - 0xE0 + 31
        else:
            return None
        if t == 0x7F:
            return None
        # rows of 188 trails (0x40..0xFC without 0x7F), as the original detector counts them
        o, tab = 188 * row + t - 0x40 - (1 if t > 0x7F else 0), JIS_CHAR_TO_FREQ_ORDER
    return tab[o] if 0 <= o < len(tab) else None


def grid(codec, leads, trails, keep_pua):
    units = []
    for l in range(leads[0], leads[1] + 1):
        for t in range(trails[0], trails[1] + 1):
            try:
                s = bytes([l, t]).decode(codec)
                u = ord(s) if len(s) == 1 and ord(s) < 0x10000 else 0
            except UnicodeDecodeError:
                u = 0
            if (not keep_pua and 0xE000 <= u <= 0xF8FF) or u == 0xFFFD:
                u = 0
            units.append(u)
    return units


def pack(units):
    """Tokens: 00-3F n+1 empty cells; 40-7F n+1 cells, each the previous + 1; 80-BF one cell, previous + n - 32;
    C0-DF and 1 byte: one cell, previous + 13 bits - 4096; E0 and 2 bytes: one cell (big endian)."""
    out, prev, i, n = bytearray(), 0, 0, len(units)
    while i < n:
        u = units[i]
        if u == 0:
            k = 1
            while i + k < n and units[i + k] == 0 and k < 64:
                k += 1
            out.append(k - 1)
            i += k
            continue
        if u == prev + 1:
            k = 1
            while i + k < n and units[i + k] == u + k and k < 64:
                k += 1
            out.append(0x40 + k - 1)
            prev = u + k - 1
            i += k
            continue
        d = u - prev
        if -32 <= d <= 31:
            out.append(0x80 + d + 32)
        elif -4096 <= d <= 4095:
            v = d + 4096
            out += bytes([0xC0 + (v >> 8), v & 0xFF])
        else:
            out += bytes([0xE0, u >> 8, u & 0xFF])
        prev = u
        i += 1
    return bytes(out)


def unpack(b, n):
    units, prev, p = [], 0, 0
    while p < len(b):
        x = b[p]
        p += 1
        if x < 0x40:
            units += [0] * (x + 1)
        elif x < 0x80:
            for _ in range(x - 0x3F):
                prev += 1
                units.append(prev)
        elif x < 0xC0:
            prev += x - 0x80 - 32
            units.append(prev)
        elif x < 0xE0:
            prev += ((x - 0xC0) << 8 | b[p]) - 4096
            p += 1
            units.append(prev)
        else:
            prev = b[p] << 8 | b[p + 1]
            p += 2
            units.append(prev)
    assert len(units) == n
    return units


def gaps(cells):
    """Sorted cell numbers as gaps, 7 bits per byte, high bit = more."""
    out, prev = bytearray(), -1
    for c in sorted(cells):
        g = c - prev - 1
        prev = c
        while g >= 0x80:
            out.append(0x80 | (g & 0x7F))
            g >>= 7
        out.append(g)
    return bytes(out)


def fnv(units):
    h = 0x811C9DC5
    for u in units:
        for x in (u & 0xFF, u >> 8):
            h = ((h ^ x) * 0x01000193) & 0xFFFFFFFF
    return h


def b64lines(name, data):
    s = base64.b64encode(data).decode()
    lines = ['const String %s =' % name]
    for i in range(0, len(s), 120):
        lines.append("    '%s'" % s[i:i + 120])
    lines[-1] += ';'
    return lines


def single(cp):
    out = []
    for b in range(0x80, 0x100):
        try:
            out.append(ord(bytes([b]).decode(cp)))
        except UnicodeDecodeError:
            out.append(0xFFFD)
    return out


lines = ['// Generated by tools/core/legacy_tables.py (Python codecs gbk, cp949, cp932, cp950, cp1251, cp1252; frequency',
         '// ranks of chardet %s as vendored by pip, LGPL 2.1+). Do not edit.' % CHARDET_VERSION, '']
total = 0
for name, codec, leads, trails, freq, keep_pua in PAGES:
    units = grid(codec, leads, trails, keep_pua)
    packed = pack(units)
    assert unpack(packed, len(units)) == units
    w = trails[1] - trails[0] + 1
    top, often = [], []
    for i, u in enumerate(units):
        if u == 0:
            continue
        r = rank(name, leads[0] + i // w, trails[0] + i % w)
        if r is not None and r < TOP:
            top.append(i)
        elif r is not None and r < freq:
            often.append(i)
    tv, ov = gaps(top), gaps(often)
    total += len(packed) + len(tv) + len(ov)
    valid = sum(1 for u in units if u)
    lines += ['/// %s: leads 0x%02X..0x%02X, trails 0x%02X..0x%02X, %d characters in %d cells, packed in %d bytes; the cells'
              % (name.upper(), leads[0], leads[1], trails[0], trails[1], valid, len(units), len(packed)),
              '/// of the %d most frequent (%d) and of the next up to %d (%d) as gaps; hash: FNV-1a of the cells (UTF-16 LE).'
              % (TOP, len(top), freq, len(often)),
              'const int %sCells = %d, %sHash = 0x%08X;' % (name, len(units), name, fnv(units))]
    lines += b64lines('%sPacked' % name, packed)
    lines += b64lines('%sTop' % name, tv)
    lines += b64lines('%sOften' % name, ov)
    lines.append('')
    print('%-6s %5d chars, packed %6d bytes, top %4d (%d bytes), often %4d (%d bytes)'
          % (name, valid, len(packed), len(top), len(tv), len(often), len(ov)))
for name, cp in (('cp1251High', 'cp1251'), ('cp1252High', 'cp1252')):
    lines += ['/// %s: the characters of the bytes 0x80..0xFF; 0xFFFD = none.' % cp,
              'const List<int> %s = <int>[' % name]
    t = single(cp)
    for i in range(0, 128, 16):
        lines.append('  ' + ', '.join('0x%04X' % x for x in t[i:i + 16]) + ',')
    lines += ['];', '']
open(OUT, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines).rstrip('\n') + '\n')
print('written', OUT, total, 'bytes of tables')
