import 'dart:collection';

import 'legacy_text.dart';
import 'unicode_drop.dart';

/// Display text cleaning and number reading for foreign data (16-security X10, X11).
abstract final class TextSafe {
  static const int maxIn = 4096;

  static bool _dropUnit(int c) {
    var lo = 0, hi = dropRanges.length ~/ 2 - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final a = dropRanges[mid * 2], b = dropRanges[mid * 2 + 1];
      if (c < a) {
        hi = mid - 1;
      } else if (c > b) {
        lo = mid + 1;
      } else {
        return true;
      }
    }
    return false;
  }

  /// Hidden characters above U+FFFF (16 X10a): tag characters (invisible copies of ASCII), the private use planes, the
  /// format controls of Egyptian hieroglyphs, shorthand and musical notation, and the last two code points of every plane.
  /// The variation selectors U+E0100 to U+E01EF stay (CJK variants).
  static bool _dropAstral(int cp) =>
      (cp >= 0xE0000 && cp <= 0xE00FF) ||
      (cp >= 0xE01F0 && cp <= 0x10FFFF) ||
      (cp >= 0x13430 && cp <= 0x1343F) ||
      (cp >= 0x1BCA0 && cp <= 0x1BCA3) ||
      (cp >= 0x1D173 && cp <= 0x1D17A) ||
      (cp & 0xFFFE) == 0xFFFE;

  static bool _high(int c) => c >= 0xD800 && c <= 0xDBFF;
  static bool _low(int c) => c >= 0xDC00 && c <= 0xDFFF;

  /// Input cut to 4096, hidden characters dropped (control, format, separators, private use, unassigned, lone surrogates),
  /// ZWJ and VS16 kept, then cut to [max], never inside a surrogate pair.
  static String clean(String? s, [int max = 500]) {
    if (s == null || s.isEmpty) return '';
    if (s.length > maxIn) s = s.substring(0, maxIn);
    StringBuffer? sb;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      // printable ASCII is never dropped (the table starts again at 0x7F): no table search for most letters
      if (c >= 0x20 && c < 0x7F) {
        sb?.writeCharCode(c);
        continue;
      }
      bool drop;
      if (_high(c) || _low(c)) {
        drop = !(_high(c) && i + 1 < s.length && _low(s.codeUnitAt(i + 1))) &&
            !(_low(c) && i > 0 && _high(s.codeUnitAt(i - 1)));
        // 16 X10a: hidden characters above U+FFFF go as a pair
        if (!drop && _high(c) && _dropAstral(0x10000 + ((c - 0xD800) << 10) + (s.codeUnitAt(i + 1) - 0xDC00))) {
          sb ??= StringBuffer(s.substring(0, i));
          i++;
          continue;
        }
      } else {
        drop = _dropUnit(c);
      }
      if (drop) {
        sb ??= StringBuffer(s.substring(0, i));
        continue;
      }
      sb?.writeCharCode(c);
    }
    final r = sb?.toString() ?? s;
    if (r.length <= max) return r;
    if (max > 0 && _high(r.codeUnitAt(max - 1))) return r.substring(0, max - 1);
    return r.substring(0, max);
  }

  /// Strips C0 (`0x00..0x1F`) and DEL (`0x7F`) control characters; if any control character preceded the first
  /// visible character (e.g. `\x01\x01\x01\x01\x01 UGC.GS`), trims leading spaces left behind.
  static String stripControls(String s) {
    if (s.isEmpty) return '';
    var hasCtrl = false;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c < 0x20 || c == 0x7F) {
        hasCtrl = true;
        break;
      }
    }
    if (!hasCtrl) return s;
    final sb = StringBuffer();
    var seenVisible = false;
    var hadLeadingCtrl = false;
    var leadSpaces = 0;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c < 0x20 || c == 0x7F) {
        if (!seenVisible) hadLeadingCtrl = true;
        continue;
      }
      if (!seenVisible) {
        if (c == 0x20 || c == 0xA0) {
          leadSpaces++;
          continue;
        }
        if (!hadLeadingCtrl && leadSpaces > 0) {
          for (var j = 0; j < i; j++) {
            final p = s.codeUnitAt(j);
            if (p == 0x20 || p == 0xA0) sb.writeCharCode(p);
          }
        }
        seenVisible = true;
      }
      sb.writeCharCode(c);
    }
    return sb.toString();
  }

  /// Cleans a server name like [clean] and trims leading whitespace left behind after stripping leading control bytes.
  static String cleanName(String? s, [int max = 120]) {
    if (s == null || s.isEmpty) return '';
    final cut = s.length > maxIn ? s.substring(0, maxIn) : s;
    var hasLeadingCtrl = false;
    for (var i = 0; i < cut.length; i++) {
      final c = cut.codeUnitAt(i);
      if (c < 0x20 || c == 0x7F) {
        hasLeadingCtrl = true;
        continue;
      }
      if (c == 0x20 || c == 0xA0 || _dropUnit(c)) continue;
      break;
    }
    if (!hasLeadingCtrl) return clean(cut, max);
    var start = 0;
    while (start < cut.length) {
      final c = cut.codeUnitAt(start);
      if (c <= 0x20 || c == 0x7F || c == 0xA0 || _dropUnit(c)) {
        start++;
        continue;
      }
      break;
    }
    return clean(cut.substring(start), max);
  }

  /// A number out of foreign text that never throws: optional sign and ASCII digits in 32 bit range, else 0.
  static int toInt(String? s) => strictInt(s) ?? 0;

  /// Optional sign and ASCII digits, 32 bit; null otherwise.
  static int? strictInt(String? s) {
    if (s == null || s.isEmpty || s.length > 64) return null;
    var i = 0;
    var neg = false;
    if (s[0] == '+' || s[0] == '-') {
      neg = s[0] == '-';
      i = 1;
    }
    if (i >= s.length) return null;
    var v = 0;
    for (; i < s.length; i++) {
      final d = s.codeUnitAt(i) - 48;
      if (d < 0 || d > 9) return null;
      v = v * 10 + d;
      if (v > 2147483648) return null;
    }
    v = neg ? -v : v;
    if (v > 2147483647 || v < -2147483648) return null;
    return v;
  }
}

/// Parses a 32-bit signed integer with optional surrounding whitespace, sign, and ASCII digits, or returns null.
int? tryInt(String? s) {
  if (s == null) return null;
  return TextSafe.strictInt(_trimWs(s));
}

String _trimWs(String s) {
  var a = 0, b = s.length;
  while (a < b && _ws(s.codeUnitAt(a))) {
    a++;
  }
  while (b > a && _ws(s.codeUnitAt(b - 1))) {
    b--;
  }
  return s.substring(a, b);
}

bool _ws(int c) => c == 0x20 || (c >= 0x09 && c <= 0x0D);

final RegExp _doubleRx = RegExp(r'^[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?$');

/// Parses a floating-point number in invariant format, or returns null.
double? tryDouble(String? s) {
  if (s == null) return null;
  final t = _trimWs(s);
  // `\d+\.?\d*` would share the digits between two parts and try every split of a long digit run
  if (!_doubleRx.hasMatch(t)) return null;
  return double.tryParse(t);
}

/// A map whose keys compare case-insensitively while preserving insertion order.
LinkedHashMap<String, V> ciMap<V>() => LinkedHashMap<String, V>(
    equals: (a, b) => a.toLowerCase() == b.toLowerCase(),
    hashCode: (k) => k.toLowerCase().hashCode);

/// Default cap on key/value pairs parsed from a single untrusted server info/rules packet.
const int maxKeyValPairs = 1024;

/// Splits "\k\v\k\v..." into pairs, skipping empty keys from stray "\\" delimiters while keeping empty values.
List<(String, String)> keyValPairs(String s, [String sep = r'\', int maxPairs = maxKeyValPairs]) {
  final out = <(String, String)>[];
  if (sep.isEmpty || maxPairs <= 0) return out;
  var pos = s.indexOf(sep);
  if (pos < 0) return out;
  pos += sep.length;
  while (pos <= s.length && out.length < maxPairs) {
    final kEnd = s.indexOf(sep, pos);
    if (kEnd < 0) break;
    if (kEnd == pos) {
      pos = kEnd + sep.length;
      continue;
    }
    final k = s.substring(pos, kEnd);
    final vStart = kEnd + sep.length;
    final vEnd = s.indexOf(sep, vStart);
    if (vEnd < 0) {
      out.add((k, s.substring(vStart)));
      break;
    }
    out.add((k, s.substring(vStart, vEnd)));
    pos = vEnd + sep.length;
  }
  return out;
}

/// "\k\v\k\v..." to a map (case blind keys, a later key wins), the first part before the first separator is skipped.
Map<String, String> keyVals(String s, [String sep = r'\', int maxPairs = maxKeyValPairs]) {
  final d = ciMap<String>();
  if (sep.isEmpty || maxPairs <= 0) return d;
  var pos = s.indexOf(sep);
  if (pos < 0) return d;
  pos += sep.length;
  var seen = 0;
  while (pos <= s.length && seen < maxPairs) {
    final kEnd = s.indexOf(sep, pos);
    if (kEnd < 0) break;
    if (kEnd == pos) {
      pos = kEnd + sep.length;
      continue;
    }
    final k = s.substring(pos, kEnd);
    final vStart = kEnd + sep.length;
    final vEnd = s.indexOf(sep, vStart);
    if (vEnd < 0) {
      d[k] = s.substring(vStart);
      break;
    }
    d[k] = s.substring(vStart, vEnd);
    seen++;
    pos = vEnd + sep.length;
  }
  return d;
}

/// [keyVals] of a Latin-1 protocol, every value read by rule 94b.
Map<String, String> rawKeyVals(String s, RawText how) => keyVals(s)..updateAll((_, v) => rawText(v, how));

/// The value or "".
String sOf(Map<String, String> d, String k) => d[k] ?? '';

/// The value as a whole number (trimmed) or 0.
int iOf(Map<String, String> d, String k) => tryInt(d[k]?.trim()) ?? 0;

/// Trims the given characters from both ends.
String trimChars(String s, String chars) {
  var a = 0, b = s.length;
  while (a < b && chars.contains(s[a])) {
    a++;
  }
  while (b > a && chars.contains(s[b - 1])) {
    b--;
  }
  return s.substring(a, b);
}

String trimEndChars(String s, String chars) {
  var b = s.length;
  while (b > 0 && chars.contains(s[b - 1])) {
    b--;
  }
  return s.substring(0, b);
}

/// Base letters of U+00C0 to U+017F, lower case (05 L15a).
const String _foldBase =
    'aaaaaaaceeeeiiiidnooooo*ouuuuytsaaaaaaaceeeeiiiidnooooo/ouuuuytyaaaaaaccccccccddddeeeeeeeeeegggggggghhhhiiiiiiiiiiiijjkkkllllllllllnnnnnnnnnoooooooorrrrrrssssssssttttttuuuuuuuuuuuuwwyyyzzzzzzs';

/// The sort key of a name (05 L15a): lower case, Latin letters with umlauts or accents as their base letter (U+00DF as ss),
/// so "Oedland" with U+00D6 sorts with O, other scripts as they are.
String sortFold(String s) {
  var plain = true;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 0xC0 && c < 0x180) {
      plain = false;
      break;
    }
  }
  if (plain) return s.toLowerCase();
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r == 0xDF) {
      b.write('ss');
    } else if (r >= 0xC0 && r < 0x180) {
      b.write(_foldBase[r - 0xC0]);
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString().toLowerCase();
}

int _lowerNonAscii(int c) {
  if (c >= 0xC0 && c <= 0xDE && c != 0xD7) return c + 0x20;
  if (c >= 0x0410 && c <= 0x042F) return c + 0x20;
  final s = String.fromCharCode(c).toLowerCase();
  return s.length == 1 ? s.codeUnitAt(0) : c;
}

/// Natural case-insensitive comparison: ASCII digit runs compare numerically by value without int overflow,
/// with deterministic tie-breaking on digit-run length and original string when values are equal.
int compareNatural(String a, String b) {
  if (identical(a, b)) return 0;
  final la = a.length;
  final lb = b.length;
  var ia = 0;
  var ib = 0;
  var firstLenDiff = 0;
  while (ia < la && ib < lb) {
    final ca = a.codeUnitAt(ia);
    final cb = b.codeUnitAt(ib);
    if (ca >= 0x30 && ca <= 0x39 && cb >= 0x30 && cb <= 0x39) {
      final startA = ia;
      final startB = ib;
      while (ia < la) {
        final d = a.codeUnitAt(ia);
        if (d < 0x30 || d > 0x39) break;
        ia++;
      }
      while (ib < lb) {
        final d = b.codeUnitAt(ib);
        if (d < 0x30 || d > 0x39) break;
        ib++;
      }
      var za = startA;
      while (za < ia && a.codeUnitAt(za) == 0x30) {
        za++;
      }
      var zb = startB;
      while (zb < ib && b.codeUnitAt(zb) == 0x30) {
        zb++;
      }
      final sigA = ia - za;
      final sigB = ib - zb;
      if (sigA != sigB) return sigA - sigB;
      for (var k = 0; k < sigA; k++) {
        final da = a.codeUnitAt(za + k);
        final db = b.codeUnitAt(zb + k);
        if (da != db) return da - db;
      }
      if (firstLenDiff == 0) {
        firstLenDiff = (ia - startA) - (ib - startB);
      }
      continue;
    }
    if (ca != cb) {
      final fa = ca < 0x80 ? ((ca >= 0x41 && ca <= 0x5A) ? ca + 0x20 : ca) : _lowerNonAscii(ca);
      final fb = cb < 0x80 ? ((cb >= 0x41 && cb <= 0x5A) ? cb + 0x20 : cb) : _lowerNonAscii(cb);
      if (fa != fb) return fa - fb;
    }
    ia++;
    ib++;
  }
  if (ia < la) return 1;
  if (ib < lb) return -1;
  if (firstLenDiff != 0) return firstLenDiff;
  return a.compareTo(b);
}

/// Names in sort order (05 L15a): by [sortFold], then by the plain lower case text, then as written.
int compareNames(String a, String b) {
  final f = sortFold(a).compareTo(sortFold(b));
  if (f != 0) return f;
  final l = a.toLowerCase().compareTo(b.toLowerCase());
  return l != 0 ? l : a.compareTo(b);
}

/// A count with its word, one in the singular (design rules T6, 05 L23a): "1 server", "12 servers".
String counted(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

final RegExp _swat4TagRx = RegExp(r'\[(?:[cC]=[^\]]{1,12}|[\\/]?[cCbBuUiI])\]');

/// Strips SWAT 4 / Unreal inline color and style tags (`[c=RRGGBB]`, `[\c]`, `[/c]`, `[b]`, `[u]`, `[i]`).
String stripSwat4Tags(String s) {
  if (!s.contains('[')) return s;
  return s.replaceAll(_swat4TagRx, '');
}

const Set<String> _unityRichTextKeys = {
  'unturned',
  'valheim',
  'rust',
  '7daystodie',
  'vrising',
  'barotrauma',
  'theforest',
};

const Set<int> _unityRichTextApps = {
  304930, // Unturned
  892970, // Valheim
  252490, // Rust
  251570, // 7 Days to Die
  1604030, // V Rising
  602960, // Barotrauma
  242760, // The Forest
};

/// True when [gameKey] or Steam [appId] uses Unity/TMP rich-text markup in server fields.
bool isUnityRichTextGame(String gameKey, {int appId = 0}) =>
    _unityRichTextApps.contains(appId) || _unityRichTextKeys.contains(gameKey.trim().toLowerCase());

final RegExp _hexColorTagRx = RegExp(r'<#(?:[0-9A-Fa-f]{3,4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})>');
final RegExp _unityAttrTagRx = RegExp(
  r'(?:<(?:color|mark|size|alpha|cspace|font|material|sprite|voffset|align|indent|line-height|margin|mspace|pos|rotate|scale|space|width)=[^>\r\n]{1,32}>'
  r'|</(?:color|mark|size|alpha|cspace|font|material|sprite|voffset|align|indent|line-height|margin|mspace|pos|rotate|scale|space|width)>)',
  caseSensitive: false,
);
final RegExp _unityBareTagRx = RegExp(
  r'(?:</?(?:b|i|u|s|sup|sub|noparse|nobr|lowercase|uppercase|smallcaps)>|<br[ \t]*/?>)',
  caseSensitive: false,
);
final RegExp _unityBareCloseRx = RegExp(
  r'</(b|i|u|s|sup|sub|noparse|nobr|lowercase|uppercase|smallcaps)>',
  caseSensitive: false,
);
final RegExp _unityBareNamedRx = RegExp(
  r'</?(b|i|u|s|sup|sub|noparse|nobr|lowercase|uppercase|smallcaps)>',
  caseSensitive: false,
);
final RegExp _trailingPartialUnityTagRx = RegExp(
  r'(?:</(?:color|colo|col|co|mark|mar|ma|size|siz|si|alpha|alph|alp|al|cspace|font|material|sprite|voffset|align|indent|line-height|margin|mspace|pos|rotate|scale|space|width)'
  r'|<(?:color|mark|size|alpha|cspace|font|material|sprite|voffset|align|indent|line-height|margin|mspace|pos|rotate|scale|space|width)=[^<>\r\n]{0,32}'
  r'|<#[0-9A-Fa-f]{1,8})$',
  caseSensitive: false,
);

/// Strips allowlisted TF2/Unity rich-text tags (`<#RGB>`, `<#RRGGBB>`, `<color=...>`, `<mark=...>`, `<br>`, etc.)
/// while keeping clan tags and ordinary `<` text intact.
String stripRichTextTags(String s, {bool unityBare = false}) {
  if (!s.contains('<')) return s;
  var out = s.replaceAll(_hexColorTagRx, '');
  final hadHex = out != s;
  final beforeAttr = out;
  out = out.replaceAll(_unityAttrTagRx, '');
  final hadAttr = out != beforeAttr;
  if (unityBare || hadHex || hadAttr) {
    out = out.replaceAll(_unityBareTagRx, '');
    out = out.replaceFirst(_trailingPartialUnityTagRx, '');
  } else if (out.contains('</')) {
    final closes = _unityBareCloseRx.allMatches(out);
    if (closes.isNotEmpty) {
      final paired = <String>{for (final m in closes) m.group(1)!.toLowerCase()};
      out = out.replaceAllMapped(
        _unityBareNamedRx,
        (m) => paired.contains(m.group(1)!.toLowerCase()) ? '' : m.group(0)!,
      );
    }
  }
  return out;
}

final RegExp _sampColorTagRx = RegExp(r'\{[0-9A-Fa-f]{6}\}');

/// Strips SA-MP / open.mp inline `{RRGGBB}` hex color tags while leaving non-hex braces untouched.
String stripSampColorTags(String s) {
  if (!s.contains('{')) return s;
  return s.replaceAll(_sampColorTagRx, '');
}

final RegExp _htmlEntityRx = RegExp(r'&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|([a-zA-Z]{2,8}));');

bool _validHtmlEntityCodePoint(int cp) =>
    cp >= 0x20 && cp <= 0x10FFFF && !(cp >= 0x7F && cp <= 0x9F) && !(cp >= 0xD800 && cp <= 0xDFFF);

/// Decodes common named and numeric HTML entities in a single pass without double-decoding.
String decodeHtmlEntities(String s) {
  if (!s.contains('&')) return s;
  final cut = s.length > TextSafe.maxIn ? s.substring(0, TextSafe.maxIn) : s;
  return cut.replaceAllMapped(_htmlEntityRx, (m) {
    final dec = m.group(1);
    if (dec != null) {
      final cp = int.tryParse(dec);
      if (cp != null && _validHtmlEntityCodePoint(cp)) return String.fromCharCode(cp);
      return m.group(0)!;
    }
    final hex = m.group(2);
    if (hex != null) {
      final cp = int.tryParse(hex, radix: 16);
      if (cp != null && _validHtmlEntityCodePoint(cp)) return String.fromCharCode(cp);
      return m.group(0)!;
    }
    return switch (m.group(3)!.toLowerCase()) {
      'amp' => '&',
      'lt' => '<',
      'gt' => '>',
      'quot' => '"',
      'apos' => "'",
      'nbsp' => ' ',
      _ => m.group(0)!,
    };
  });
}
