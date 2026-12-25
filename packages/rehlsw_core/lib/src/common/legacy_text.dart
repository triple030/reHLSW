import 'dart:convert';
import 'dart:typed_data';

import 'int_math.dart';
import 'legacy_tables.g.dart';

/// How a field of a Latin-1 protocol is read (02-queries rule 94b).
enum RawText {
  /// GameSpy, Tribes, NWN, UT2004, Doom ports: rule 94, Latin-1 last.
  latin1,

  /// Quake 3 engines: as [latin1], a pair never ends in `^` (colour codes).
  q3,

  /// QuakeWorld, Quake 2: bytes 0x80..0xFF are Quake charset glyphs unless the text is clearly UTF-8 or CJK.
  quake,
}

/// Longest input read; the rest is dropped (rule 94).
const int legacyMaxBytes = 4096;

/// Text of bytes that are no valid UTF-8 (rule 94): old game servers send names in the code page of their country.
String legacyText(List<int> b) => _legacy(b, null);

/// A field of a Latin-1 protocol, one byte per character in [s] (rule 94b); [s] itself when it has no byte above 0x7F
/// or a character above 0xFF (read already).
String rawText(String s, RawText how) {
  var high = false;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c > 0xFF) return s;
    if (c >= 0x80) high = true;
  }
  if (!high) return s;
  final b = s.length > legacyMaxBytes ? s.substring(0, legacyMaxBytes).codeUnits : s.codeUnits;
  if (_utf8Ok(b, how == RawText.quake)) {
    try {
      return utf8.decode(b);
    } on FormatException {
      // not reached: _utf8Ok checks what the decoder checks
    }
  }
  return _legacy(b, how);
}

/// Valid UTF-8 with at least one sequence; for the Quake charset two characters at U+0800 or above and no C1 control.
bool _utf8Ok(List<int> b, bool quake) {
  var wide = 0;
  for (var i = 0; i < b.length;) {
    final x = b[i];
    if (x < 0x80) {
      i++;
      continue;
    }
    int n, c;
    if (x >= 0xC2 && x <= 0xDF) {
      n = 1;
      c = x & 0x1F;
    } else if (x >= 0xE0 && x <= 0xEF) {
      n = 2;
      c = x & 0x0F;
    } else if (x >= 0xF0 && x <= 0xF4) {
      n = 3;
      c = x & 0x07;
    } else {
      return false;
    }
    if (i + n >= b.length) return false;
    for (var k = 1; k <= n; k++) {
      final y = b[i + k];
      if (y < 0x80 || y > 0xBF) return false;
      c = (c << 6) | (y & 0x3F);
    }
    if ((n == 2 && c < 0x800) || (n == 3 && (c < 0x10000 || c > 0x10FFFF)) || (c >= 0xD800 && c <= 0xDFFF)) return false;
    if (c >= 0x800) wide++;
    if (quake && c >= 0x80 && c <= 0x9F) return false;
    i += n + 1;
  }
  return !quake || wide >= 2;
}

/// FNV-1a of every page's cells, to check the unpacked tables against the tool.
Map<String, int> legacyTableHashes() => {for (final p in _pages) p.name: p.hash()};

class _Page {
  _Page(this.name, this.l0, this.l1, this.t0, this.t1, this.cells, this.packed, this.top, this.often, this.common);
  final String name, packed, top, often;
  final int l0, l1, t0, t1, cells;

  /// The common part of the page's standard (rule 94 b), asked for a pair with a high second byte.
  final bool Function(int x, int y) common;
  Uint16List? _units;
  Uint8List? _top, _often;

  int get width => t1 - t0 + 1;

  /// The cell of a pair, -1 outside the page.
  int cell(int x, int y) => x < l0 || x > l1 || y < t0 || y > t1 ? -1 : (x - l0) * width + (y - t0);

  Uint16List get units => _units ??= _unpack(base64.decode(packed), cells);

  static bool _bit(Uint8List set, int c) => set[c >> 3] & (1 << (c & 7)) != 0;

  /// Points of the character in cell [c] (rule 94 b): 3 most frequent, 2 frequent, 1 common, else 0.
  int points(int c, int x, int y) {
    if (_bit(_top ??= _cellSet(base64.decode(top), cells), c)) return 3;
    if (_bit(_often ??= _cellSet(base64.decode(often), cells), c)) return 2;
    return y >= 0x80 && common(x, y) ? 1 : 0;
  }

  bool _kana(int x) => identical(this, _cp932) && x >= 0xA1 && x <= 0xDF;

  /// Every high byte of [b] in a pair this page maps (half width katakana alone, 0 points); null when one is not.
  _Score? score(List<int> b, bool caret) {
    // ranges first: no table is unpacked for bytes that cannot be this page
    for (var i = 0; i < b.length; i++) {
      final x = b[i];
      if (x < 0x80 || _kana(x)) continue;
      if (i + 1 >= b.length || cell(x, b[i + 1]) < 0 || (caret && b[i + 1] == 0x5E)) return null;
      i++;
    }
    final u = units;
    final s = _Score(this);
    for (var i = 0; i < b.length; i++) {
      final x = b[i];
      if (x < 0x80) continue;
      s.chars++;
      if (_kana(x)) continue;
      final y = b[i + 1], c = cell(x, y);
      if (u[c] == 0) return null;
      s.pairs++;
      var p = points(c, x, y);
      // an ASCII second byte with a letter after it: a Latin word going on
      if (y < 0x80 && i + 2 < b.length && _letter(b[i + 2])) p = 0;
      if (p >= 2) s.frequent++;
      s.points += p;
      i++;
    }
    return s;
  }

  /// The text of [b], checked by [score] before.
  String decode(List<int> b) {
    final u = units, out = StringBuffer();
    for (var i = 0; i < b.length; i++) {
      final x = b[i];
      if (x < 0x80) {
        out.writeCharCode(x);
      } else if (_kana(x)) {
        out.writeCharCode(0xFF61 + x - 0xA1);
      } else if (i + 1 < b.length) {
        final c = cell(x, b[i + 1]);
        out.writeCharCode(c < 0 || u[c] == 0 ? 0xFFFD : u[c]);
        i++;
      }
    }
    return out.toString();
  }

  int hash() {
    var h = 0x811C9DC5;
    for (final u in units) {
      h = fnv32(h, u & 0xFF);
      h = fnv32(h, u >> 8);
    }
    return h;
  }
}

class _Score {
  _Score(this.page);
  final _Page page;
  int chars = 0, pairs = 0, frequent = 0, points = 0;

  /// At least 1 point per character on average.
  bool get counts => pairs > 0 && points >= chars;

  /// At least 2 points per character on average and three quarters of the characters frequent.
  bool get strong => points >= 2 * chars && frequent * 4 >= chars * 3;
}

bool _letter(int x) => (x >= 0x41 && x <= 0x5A) || (x >= 0x61 && x <= 0x7A);

/// A bit per cell from sorted cell numbers written as gaps (7 bits per byte, high bit = more); bounded by [n].
Uint8List _cellSet(Uint8List b, int n) {
  final out = Uint8List((n + 7) >> 3);
  var prev = -1, p = 0;
  while (p < b.length) {
    var g = 0, shift = 0;
    while (p < b.length && shift < 28) {
      final x = b[p++];
      g |= (x & 0x7F) << shift;
      shift += 7;
      if (x < 0x80) break;
    }
    prev += g + 1;
    if (prev >= n) break;
    out[prev >> 3] |= 1 << (prev & 7);
  }
  return out;
}

/// Tokens of tools/core/legacy_tables.py; stops at the end of either side, never reads past the bytes.
Uint16List _unpack(Uint8List b, int n) {
  final out = Uint16List(n);
  var prev = 0, p = 0, i = 0;
  while (p < b.length && i < n) {
    final x = b[p++];
    if (x < 0x40) {
      i += x + 1;
    } else if (x < 0x80) {
      for (var k = x - 0x3F; k > 0 && i < n; k--) {
        prev = (prev + 1) & 0xFFFF;
        out[i++] = prev;
      }
    } else if (x < 0xC0) {
      prev = (prev + x - 0x80 - 32) & 0xFFFF;
      out[i++] = prev;
    } else if (x < 0xE0) {
      if (p >= b.length) break;
      prev = (prev + (((x - 0xC0) << 8) | b[p++]) - 4096) & 0xFFFF;
      out[i++] = prev;
    } else {
      if (p + 1 >= b.length) break;
      prev = (b[p] << 8) | b[p + 1];
      p += 2;
      out[i++] = prev;
    }
  }
  return out;
}

final _Page _gbk = _Page('gbk', 0x81, 0xFE, 0x40, 0xFE, gbkCells, gbkPacked, gbkTop, gbkOften,
    (x, y) => (x >= 0xB0 && x <= 0xD7) || (x >= 0xA1 && x <= 0xA9));
final _Page _cp949 = _Page('cp949', 0x81, 0xFE, 0x41, 0xFE, cp949Cells, cp949Packed, cp949Top, cp949Often,
    (x, y) => (x >= 0xB0 && x <= 0xC8) || (x >= 0xA1 && x <= 0xA9));
final _Page _cp932 = _Page('cp932', 0x81, 0xFC, 0x40, 0xFC, cp932Cells, cp932Packed, cp932Top, cp932Often,
    (x, y) => (x >= 0x81 && x <= 0x84) || (x >= 0x88 && x <= 0x97) || (x == 0x98 && y <= 0x72));
final _Page _cp950 = _Page('cp950', 0x81, 0xFE, 0x40, 0xFE, cp950Cells, cp950Packed, cp950Top, cp950Often,
    (x, y) => (x >= 0xA1 && x <= 0xA3) || (x >= 0xA4 && x <= 0xC5) || (x == 0xC6 && y <= 0x7E));
final List<_Page> _pages = [_gbk, _cp949, _cp932, _cp950];

/// Rule 94 (how == null) and 94b.
String _legacy(List<int> b, RawText? how) {
  if (b.length > legacyMaxBytes) b = b.sublist(0, legacyMaxBytes);
  var high = 0;
  for (final x in b) {
    if (x >= 0x80) high++;
  }
  if (high == 0) return String.fromCharCodes(b);
  final caret = how == RawText.q3 || how == RawText.quake;
  _Score? best;
  for (final p in _pages) {
    final s = p.score(b, caret);
    if (s != null && s.counts && (best == null || s.points > best.points)) best = s;
  }
  if (how == RawText.quake) {
    // Quake charset: a clear page only; red letters, digits and blanks only with the most frequent characters
    if (best != null && best.strong && best.frequent >= 2 && (!_redOnly(b) || best.points >= 3 * best.chars)) {
      return best.page.decode(b);
    }
    return String.fromCharCodes(b);
  }
  final cyr = _cyrillic(b);
  if (best != null) return cyr && !best.strong && _wordShaped(b) ? _single(b, cp1251High) : best.page.decode(b);
  final g = _oldGbk(b, caret);
  if (g != null) return cyr && _wordShaped(b) ? _single(b, cp1251High) : g;
  // word shape too: a German letter pair (o umlaut and sharp s) reads as a small Cyrillic letter before a capital
  if (cyr && _wordShaped(b)) return _single(b, cp1251High);
  return how == null ? _single(b, cp1252High) : String.fromCharCodes(b);
}

/// Every high byte a coloured ASCII letter, digit or blank of the Quake charset.
bool _redOnly(List<int> b) {
  for (final x in b) {
    if (x < 0x80 || x == 0xA0) continue;
    final a = x & 0x7F;
    if (!_letter(a) && !(a >= 0x30 && a <= 0x39)) return false;
  }
  return true;
}

/// Every high byte a Windows-1251 letter and no capital after a small letter inside a word.
bool _wordShaped(List<int> b) {
  var prev = 0; // 0 none, 1 capital, 2 small
  for (final x in b) {
    if (x < 0x80) {
      prev = 0;
      continue;
    }
    if (x < 0xC0 && x != 0xA8 && x != 0xB8) return false;
    final up = (x >= 0xC0 && x <= 0xDF) || x == 0xA8;
    if (up && prev == 2) return false;
    prev = up ? 1 : 2;
  }
  return true;
}

/// GBK when every high byte is part of a valid pair and at least half of the pairs are common characters (leads
/// 0xB0..0xD7, the first level of GB 2312) or signs (0xA1..0xA9) (rule 94 d).
String? _oldGbk(List<int> b, bool caret) {
  // Check byte ranges before unpacking the 48 KB GBK table so Latin-1/Cyrillic inputs never unpack it.
  var pairs = 0, common = 0;
  for (var i = 0; i < b.length; i++) {
    final x = b[i];
    if (x < 0x80) continue;
    if (i + 1 >= b.length) return null;
    final y = b[++i];
    if (_gbk.cell(x, y) < 0 || (caret && y == 0x5E)) return null;
    pairs++;
    if ((x >= 0xB0 && x <= 0xD7 && y >= 0xA1) || (x >= 0xA1 && x <= 0xA9 && y >= 0xA1)) common++;
  }
  if (pairs == 0 || common * 2 < pairs) return null;
  final t = _gbk.units;
  final out = StringBuffer();
  for (var i = 0; i < b.length; i++) {
    final x = b[i];
    if (x < 0x80) {
      out.writeCharCode(x);
      continue;
    }
    final y = b[++i];
    final c = _gbk.cell(x, y);
    if (c < 0 || t[c] == 0) return null;
    out.writeCharCode(t[c]);
  }
  return out.toString();
}

/// Cyrillic when most high bytes are letters of Windows-1251 (0xC0..0xFF, 0xA8, 0xB8) and at least two of them stand
/// side by side (a Western name has single accented letters between plain ones), and 0xDF seldom follows a small letter
/// (rule 94e: a German sharp s, "Gr" 0xF6 0xDF "e", reads as a capital Cyrillic Ya after a small letter; Russian names
/// mix Latin look-alike letters into their words, so a Latin neighbour alone tells nothing).
bool _cyrillic(List<int> b) {
  var high = 0, letters = 0, runs = 0, szAfterSmall = 0, spaced = 0;
  bool hiLetter(int x) => x >= 0xC0 || x == 0xA8 || x == 0xB8;
  for (var i = 0; i < b.length; i++) {
    final x = b[i];
    if (x < 0x80) continue;
    high++;
    final letter = hiLetter(x);
    if (letter) letters++;
    if (letter && i + 1 < b.length && b[i + 1] >= 0xC0) runs++;
    // rule 94f: a word spelled out letter by letter ("S K I L L", "B - E - L"): letters one to three blanks or dashes apart
    if (letter) {
      var j = i + 1;
      while (j < b.length && j - i <= 3 && (b[j] == 0x20 || b[j] == 0x2D)) {
        j++;
      }
      if (j > i + 1 && j < b.length && hiLetter(b[j])) spaced++;
    }
    if (x == 0xDF && i > 0) {
      final p = b[i - 1];
      if ((p >= 0x61 && p <= 0x7A) || p >= 0xE0 || p == 0xB8) szAfterSmall++;
    }
  }
  return (runs > 0 || spaced >= 3) && letters * 4 >= high * 3 && szAfterSmall * 4 < letters;
}

String _single(List<int> b, List<int> highTable) {
  final out = StringBuffer();
  for (final x in b) {
    out.writeCharCode(x < 0x80 ? x : highTable[(x & 0xFF) - 0x80]);
  }
  return out.toString();
}
