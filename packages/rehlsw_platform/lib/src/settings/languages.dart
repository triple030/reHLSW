import 'dart:convert';

import '../common/fs.dart';
import '../security/paths.dart' show isDeviceName;

/// Translations (spec 13, languages): shipped files plus user files in data/lang.
class Languages {
  Languages({required this.fs, required this.userDir, required this.shipped});

  final Fs fs;

  /// data/lang of the data folder.
  final String userDir;

  /// The shipped files by key (German, ..., _template), text as shipped.
  final Map<String, String> shipped;

  /// Shipped language keys in their order (S60).
  static const List<String> builtIn = [
    'German',
    'Spanish',
    'Russian',
    'French',
    'Italian',
    'Portuguese',
    'Turkish',
    'Ukrainian',
    'Bulgarian',
    'Croatian',
    'Czech',
    'Danish',
    'Dutch',
    'Estonian',
    'Finnish',
    'Greek',
    'Hungarian',
    'Latvian',
    'Lithuanian',
    'Norwegian',
    'Polish',
    'Romanian',
    'Serbian',
    'Slovak',
    'Slovenian',
    'Swedish',
    'zh_cn',
    'zh_tw',
  ];
  static const int maxFiles = 200, maxFileBytes = 1000000, maxKey = 300, maxText = 600, maxName = 60, maxKeyName = 64;

  /// A text of a language file as it is shown: no control character, no line or paragraph
  /// separator, no direction embedding, override or isolate (the marks U+200E and U+200F stay: right to left languages).
  static String _shown(String s) {
    StringBuffer? sb;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      final drop = c < 0x20 || (c >= 0x7F && c <= 0x9F) || c == 0x2028 || c == 0x2029 || (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069);
      if (drop) {
        sb ??= StringBuffer(s.substring(0, i));
      } else {
        sb?.writeCharCode(c);
      }
    }
    return sb?.toString() ?? s;
  }

  /// `@version = N` of a file (missing = 0).
  static int versionOf(String text) {
    for (final line in text.split('\n')) {
      final t = line.trim();
      final e = t.indexOf('=');
      if (t.startsWith('@version') && e > 0) {
        final v = int.tryParse(t.substring(e + 1).trim());
        if (v != null) return v;
      }
    }
    return 0;
  }

  /// `@name = Display name` in the first 12 lines; null = none.
  static String? nameOf(Iterable<String> lines) {
    for (final l in lines.take(12)) {
      final e = l.indexOf('=');
      if (l.startsWith('@name') && e > 0) {
        final n = _shown(l.substring(e + 1)).trim();
        return n.length > maxName ? n.substring(0, maxName) : n;
      }
    }
    return null;
  }

  /// Entries of the lines (S61): `English => translation` (`=>` without spaces too), `#` comments, `@` headers, `\n` breaks,
  /// empty translation = no entry, key under 300 and text under 600 characters, the last entry wins.
  static Map<String, String> parse(Iterable<String> lines) {
    final d = <String, String>{};
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line[0] == '#' || line[0] == '@') continue;
      var i = line.indexOf(' => ');
      var skip = 4;
      if (i <= 0) {
        i = line.indexOf('=>');
        skip = 2;
        if (i <= 0) continue;
      }
      final key = line.substring(0, i).trim().replaceAll(r'\n', '\n');
      final val = _shown(line.substring(i + skip)).trim().replaceAll(r'\n', '\n');
      if (key.isNotEmpty && val.isNotEmpty && key.length < maxKey && val.length < maxText) d[key] = val;
    }
    return d;
  }

  /// A language key names a file `KEY.txt`: no path, no dot, at most 64 characters, no device name
  /// (for example `Language: con` would open the Windows console).
  static bool _keyOk(String k) =>
      k.isNotEmpty && k.length <= maxKeyName && !k.contains('/') && !k.contains(r'\') && !k.contains('.') && !k.contains(':') && !isDeviceName(k);

  /// The placeholders `{name}` of a text (S61a), in order.
  static List<String> placeholdersOf(String s) => [for (final m in Placeholders._name.allMatches(s)) m[1]!];

  List<String> _userLines(String key) {
    if (!_keyOk(key)) return const [];
    final b = fs.read(joinPath(userDir, '$key.txt'), max: maxFileBytes - 1);
    return b == null ? const [] : const LineSplitter().convert(utf8.decode(b, allowMalformed: true));
  }

  /// The shipped lines first, the own file last (its entries win, S62).
  List<String> lines(String key) => [
        if (shipped[key] != null) ...const LineSplitter().convert(shipped[key]!),
        ..._userLines(key),
      ];

  Map<String, String> entries(String key) => parse(lines(key));

  String displayName(String key) => nameOf(lines(key)) ?? key;

  /// English, the shipped languages in order, then own ones by display name, numbers in order (S63); `_` files are not listed.
  List<({String key, String name})> available() {
    final out = <({String key, String name})>[(key: 'English', name: 'English')];
    final seen = <String>{'english'};
    for (final b in builtIn) {
      seen.add(b.toLowerCase());
      out.add((key: b, name: displayName(b)));
    }
    final own = <({String key, String name})>[];
    for (final f in fs.list(userDir).where((n) => n.toLowerCase().endsWith('.txt')).take(maxFiles)) {
      final k = f.substring(0, f.length - 4);
      if (k.startsWith('_') || !_keyOk(k) || !seen.add(k.toLowerCase())) continue;
      own.add((key: k, name: displayName(k)));
    }
    own.sort((a, b) => naturalCompare(a.name, b.name));
    return [...out, ...own];
  }

  /// At start: shipped files copied into data/lang when missing, or when the shipped @version is higher (the old copy as `.old`, S64).
  /// Returns per key: copied, kept, replaced.
  Map<String, String> ensureUserFiles() {
    final res = <String, String>{};
    fs.mkdirs(userDir);
    for (final k in [...builtIn, '_template']) {
      final text = shipped[k];
      if (text == null) continue;
      final dest = joinPath(userDir, '$k.txt');
      final have = fs.read(dest, max: maxFileBytes);
      if (fs.exists(dest)) {
        if (have != null && versionOf(text) <= versionOf(utf8.decode(have, allowMalformed: true))) {
          res[k] = 'kept';
          continue;
        }
        if (have != null) {
          fs.writeAtomic('$dest.old', have);
        } else {
          fs.copy(dest, '$dest.old');
        }
        fs.writeAtomic(dest, utf8.encode(text));
        res[k] = 'replaced';
      } else {
        fs.writeAtomic(dest, utf8.encode(text));
        res[k] = 'copied';
      }
    }
    return res;
  }
}

/// Case-insensitive order with numbers by value (Test2 before Test10).
int naturalCompare(String a, String b) {
  final x = a.toLowerCase(), y = b.toLowerCase();
  var i = 0, j = 0;
  while (i < x.length && j < y.length) {
    final cx = x.codeUnitAt(i), cy = y.codeUnitAt(j);
    final dx = cx >= 48 && cx <= 57, dy = cy >= 48 && cy <= 57;
    if (dx && dy) {
      var ei = i, ej = j;
      while (ei < x.length && x.codeUnitAt(ei) >= 48 && x.codeUnitAt(ei) <= 57) {
        ei++;
      }
      while (ej < y.length && y.codeUnitAt(ej) >= 48 && y.codeUnitAt(ej) <= 57) {
        ej++;
      }
      final nx = BigInt.parse(x.substring(i, ei)), ny = BigInt.parse(y.substring(j, ej));
      final c = nx.compareTo(ny);
      if (c != 0) return c;
      i = ei;
      j = ej;
      continue;
    }
    if (cx != cy) return cx.compareTo(cy);
    i++;
    j++;
  }
  return (x.length - i).compareTo(y.length - j);
}

/// Entries with placeholders (13 S61a): `{n} servers => {n} Server`. A built text matches when it reads as the English
/// with any text in each placeholder's place; the parts found go into the translation as they are (never translated).
class Placeholders {
  /// Keeps the placeholder entries of [entries]: the translation uses exactly the placeholders of the English, the
  /// English has a fixed letter; at most [maxEntries], the first ones.
  Placeholders(Map<String, String> entries) {
    for (final e in entries.entries) {
      if (_list.length >= maxEntries) break;
      if (!e.key.contains('{')) continue;
      final names = Languages.placeholdersOf(e.key);
      if (names.isEmpty || names.toSet().length != Languages.placeholdersOf(e.value).toSet().length) continue;
      // at most 4 placeholders, 3 of them for any text, and fixed text between two of them, since an entry of 90
      // placeholders in a row would make a pattern that never ends on a text it does not fit
      if (names.length > maxPlaces || names.where((n) => !_number.hasMatch(n)).length > maxTextPlaces || _sideBySide.hasMatch(e.key)) continue;
      if (!Languages.placeholdersOf(e.value).toSet().containsAll(names)) continue;
      final fixed = e.key.replaceAll(_name, '');
      if (!_letter.hasMatch(fixed)) continue;
      final re = StringBuffer('^');
      var at = 0;
      for (final m in _name.allMatches(e.key)) {
        re
          ..write(RegExp.escape(e.key.substring(at, m.start)))
          // {n}, {n2}: a number; any other name: any text
          ..write(_number.hasMatch(m[1]!) ? r'(\d[\d.,]*)' : '(.*?)');
        at = m.end;
      }
      re
        ..write(RegExp.escape(e.key.substring(at)))
        ..write(r'$');
      _list.add(_Entry(RegExp(re.toString(), dotAll: true), names, e.value, fixed.length, _list.length, e.key.split(_name)));
    }
    // more fixed characters first, then the earlier line
    _list.sort((a, b) => a.fixed != b.fixed ? b.fixed.compareTo(a.fixed) : a.order.compareTo(b.order));
  }

  static const int maxEntries = 500, maxPlaces = 4, maxTextPlaces = 3, maxBuilt = 400;
  static final RegExp _sideBySide = RegExp(r'\}\{');
  static final RegExp _name = RegExp(r'\{([A-Za-z0-9_]+)\}');
  static final RegExp _letter = RegExp(r'\p{L}', unicode: true);
  static final RegExp _number = RegExp(r'^n\d*$');
  final List<_Entry> _list = <_Entry>[];

  bool get isEmpty => _list.isEmpty;

  /// The translation of the built text [s], or null when no entry matches. Spaces around the text stay as they are.
  String? translate(String s) {
    if (_list.isEmpty) return null;
    final t = s.trim();
    if (t.isEmpty) return null;
    // a built text is short; a long one is foreign text that is never translated
    if (t.length > maxBuilt) return null;
    for (final e in _list) {
      // the fixed parts first, without a pattern: the first at the start, the last at the end, the others in order between
      if (!e.fits(t)) continue;
      final m = e.re.firstMatch(t);
      if (m == null) continue;
      final values = <String, String>{};
      for (var i = 0; i < e.names.length; i++) {
        values.putIfAbsent(e.names[i], () => m[i + 1]!);
      }
      // one pass: a value that holds braces is never read as a placeholder
      final out = e.translation.replaceAllMapped(_name, (x) => values[x[1]!] ?? x[0]!);
      final lead = s.substring(0, s.indexOf(t));
      return '$lead$out${s.substring(lead.length + t.length)}';
    }
    return null;
  }
}

class _Entry {
  _Entry(this.re, this.names, this.translation, this.fixed, this.order, this.parts);

  /// The fixed texts around the placeholders, in order.
  final List<String> parts;

  bool fits(String t) {
    if (t.length < fixed || !t.startsWith(parts.first) || !t.endsWith(parts.last)) return false;
    var at = parts.first.length;
    final end = t.length - parts.last.length;
    for (var i = 1; i < parts.length - 1; i++) {
      final k = t.indexOf(parts[i], at);
      if (k < 0 || k + parts[i].length > end) return false;
      at = k + parts[i].length;
    }
    return true;
  }

  final RegExp re;
  final List<String> names;
  final String translation;
  final int fixed;
  final int order;
}
