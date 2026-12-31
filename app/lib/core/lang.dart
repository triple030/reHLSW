import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import 'lang_loader_io.dart' if (dart.library.js_interop) 'lang_loader_web.dart';

/// UI translation (13 S60 to S67): the English text is the key, a text without an entry
/// stays English. Every shared text widget and painter asks [tr], so every skin gets it.
abstract final class Lang {
  static Map<String, String> _map = const {};

  /// The entries with placeholders of [_map] (S61a) and the texts already looked up there (bounded).
  static plat.Placeholders? _ph;
  static final Map<String, String> _built = <String, String>{};
  static const int _builtMax = 4000;
  static String _key = 'English';

  /// Counts the changes of the texts in use (the tray menu of the runner follows it, S45c).
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// The language in use (a file key, English = none).
  static String get key => _key;

  /// Test hook: every text asked (proof that foreign texts never reach the table).
  static List<String>? debugAsked;

  /// Test hook: the distinct texts asked (the language file check, `REHLSW_TEST_ASKED`).
  static Set<String>? debugSeen;

  /// The entry of exactly [s] (no built text, S61a); null without one.
  static String? exact(String s) => _map[s];

  /// The translation of [s], else [s].
  static String tr(String s) {
    debugAsked?.add(s);
    debugSeen?.add(s);
    if (_map.isEmpty || s.length < 2) {
      return s;
    }
    final hit = _map[s];
    if (hit != null) {
      return hit;
    }
    // S61a: a built text (counts, names) through its placeholder entry
    final ph = _ph;
    if (ph == null || ph.isEmpty || s.trim().isEmpty) {
      return s;
    }
    final known = _built[s];
    if (known != null) {
      return known;
    }
    if (_built.length >= _builtMax) {
      _built.clear();
    }
    return _built[s] = ph.translate(s) ?? s;
  }

  /// Uses [map] for [key]; a change redraws every open window at once (S65), keeping their state.
  static void use(String key, Map<String, String> map) {
    final changed = key != _key || !identical(map, _map);
    _key = key;
    _map = key == 'English' ? const {} : map;
    _ph = _map.isEmpty ? null : plat.Placeholders(_map);
    _built.clear();
    if (changed) {
      changes.value++;
      redraw();
    }
  }

  /// Builds and paints every open window again, keeping their state (other texts, other faces).
  static void redraw() {
    final b = WidgetsBinding.instance;
    if (b.rootElement != null) {
      void mark(Element e) {
        e.markNeedsBuild();
        e.visitChildren(mark);
      }

      b.rootElement!.visitChildren(mark);
      b.renderViews.forEach(_repaint);
    }
  }

  static void _repaint(RenderObject r) {
    r.markNeedsPaint();
    r.markNeedsLayout();
    r.visitChildren(_repaint);
  }

  /// The language files: shipped ones of `<shipped>/lang`, own ones in `<user>/lang` (S62).
  /// Shipped file bodies are read lazily on demand when a language is activated.
  static plat.Languages files(plat.Fs fs, String shippedDir, String userDir) {
    final shipped = _LazyShippedMap(fs, shippedDir.isEmpty ? '' : plat.joinPath(shippedDir, 'lang'));
    return _LazyLanguages(fs: fs, userDir: plat.joinPath(userDir, 'lang'), shipped: shipped);
  }

  /// Loads [key] from [l] and uses it. A browser fetches the file first: the texts change when it is there.
  static void load(plat.Languages l, String key) => unawaited(loadNow(l, key));

  /// [load]; ends when the texts are in use.
  static Future<void> loadNow(plat.Languages l, String key, {bool Function()? stillWanted}) {
    final load = ++_loads;
    final k = fetchesLanguages ? remoteKeyOf(key) : key;
    if (fetchesLanguages && k != 'English' && k.isNotEmpty && l.shipped[k] == null) {
      return _fetch(l, k, load, stillWanted: stillWanted);
    }
    if (stillWanted == null || stillWanted()) {
      use(k, k == 'English' || k.isEmpty ? const {} : l.entries(k));
    }
    return Future<void>.value();
  }

  /// [key] as the site writes it (`german` is `German`): its file names know upper and lower case.
  static String remoteKeyOf(String key) {
    final lower = key.toLowerCase();
    if (lower == 'english') {
      return 'English';
    }
    return remoteNames.keys.where((k) => k.toLowerCase() == lower).firstOrNull ?? key;
  }

  /// Counts [load]: a fetch that ends after another language was chosen changes nothing.
  static int _loads = 0;

  /// The texts fetched so far, by key: every opening of Settings has language files of its own.
  static final Map<String, String> _fetched = <String, String>{};

  static Future<void> _fetch(plat.Languages l, String key, int load, {bool Function()? stillWanted}) async {
    final text = _fetched[key] ?? await fetchLanguage(key);
    if (text != null) {
      _fetched[key] = text;
      l.shipped[key] = text;
      if (l is _LazyLanguages) {
        l.forget(key);
      }
    }
    if (load == _loads && (stillWanted == null || stillWanted())) {
      // without the file of the site the user's own entries still count
      use(key, l.entries(key));
    }
  }

  /// Default cold-start wait cap before rendering in English while a remote language finishes loading.
  static const Duration startupFetchBudget = Duration(seconds: 3);

  /// Loads remote language names and activates [requested] within [budget], falling back without
  /// throwing so the UI can render immediately and update reactively if the fetch completes later.
  static Future<void> loadStartupRemote(
    plat.Languages l, {
    required String requested,
    required String Function() currentLanguage,
    Duration budget = startupFetchBudget,
    Future<void> Function()? fetchNames,
    Future<void> Function(plat.Languages l, String key, {bool Function()? stillWanted})? loadLanguage,
  }) async {
    final target = requested.trim();
    if (target.isEmpty || target.toLowerCase() == 'english') {
      return;
    }
    final startChanges = changes.value;
    bool wanted() =>
        changes.value == startChanges &&
        _key == 'English' &&
        currentLanguage().trim().toLowerCase() == target.toLowerCase();
    final run = () async {
      await (fetchNames ?? loadRemoteNames)();
      if (wanted()) {
        await (loadLanguage ?? loadNow)(l, currentLanguage(), stillWanted: wanted);
      }
    }()
        .catchError((Object _) {});
    await run.timeout(budget, onTimeout: () {});
  }

  /// Display names of the languages a browser can fetch, by key; empty on the desktop.
  static Map<String, String> remoteNames = const <String, String>{};

  /// Reads [remoteNames] once at the start.
  static Future<void> loadRemoteNames() async => remoteNames = await fetchLanguageNames();
}

class _LazyShippedMap extends MapBase<String, String> {
  _LazyShippedMap(this._fs, this._dir);

  final plat.Fs _fs;
  final String _dir;
  Map<String, String>? _files;
  final Map<String, String?> _loaded = <String, String?>{};
  final Set<String> _removed = <String>{};

  Map<String, String> get _fileMap {
    final cached = _files;
    if (cached != null) {
      return cached;
    }
    final map = <String, String>{};
    if (_dir.isNotEmpty) {
      for (final f in _fs.list(_dir).where((n) => n.toLowerCase().endsWith('.txt')).take(plat.Languages.maxFiles)) {
        map[f.substring(0, f.length - 4)] = f;
      }
    }
    return _files = map;
  }

  /// Path to the shipped file for [key], or null when absent (never reads the file body).
  String? pathOf(String key) {
    if (_dir.isEmpty || _removed.contains(key)) {
      return null;
    }
    final f = _fileMap[key];
    return f == null ? null : plat.joinPath(_dir, f);
  }

  /// Already-loaded body for [key], or null if not yet loaded.
  String? loadedValue(String key) => _removed.contains(key) ? null : _loaded[key];

  @override
  String? operator [](Object? key) {
    if (key is! String || _removed.contains(key)) {
      return null;
    }
    if (_loaded.containsKey(key)) {
      return _loaded[key];
    }
    final p = pathOf(key);
    if (p == null) {
      return null;
    }
    final raw = _fs.read(p, max: plat.Languages.maxFileBytes - 1);
    final text = raw == null ? null : utf8.decode(raw, allowMalformed: true);
    _loaded[key] = text;
    return text;
  }

  @override
  void operator []=(String key, String value) {
    _removed.remove(key);
    _loaded[key] = value;
  }

  @override
  void clear() {
    _files = <String, String>{};
    _loaded.clear();
    _removed.clear();
  }

  @override
  Iterable<String> get keys {
    final out = <String>{};
    for (final k in _fileMap.keys) {
      if (!_removed.contains(k) && (!_loaded.containsKey(k) || _loaded[k] != null)) {
        out.add(k);
      }
    }
    for (final e in _loaded.entries) {
      if (!_removed.contains(e.key) && e.value != null) {
        out.add(e.key);
      }
    }
    return out;
  }

  @override
  String? remove(Object? key) {
    if (key is! String) {
      return null;
    }
    final prev = this[key];
    _removed.add(key);
    _loaded.remove(key);
    return prev;
  }
}

class _LazyLanguages extends plat.Languages {
  _LazyLanguages({required super.fs, required super.userDir, required _LazyShippedMap super.shipped})
      : _shippedMap = shipped;

  static const int _headerBytes = 4096;

  final _LazyShippedMap _shippedMap;
  final Map<String, Map<String, String>> _shippedEntries = <String, Map<String, String>>{};
  final Map<String, ({Uint8List? userBytes, Map<String, String> map})> _entriesCache =
      <String, ({Uint8List? userBytes, Map<String, String> map})>{};

  /// The text of [key] came after its entries were read once: they are read anew.
  void forget(String key) {
    _shippedEntries.remove(key);
    _entriesCache.remove(key);
  }

  static bool _keyOk(String k) =>
      k.isNotEmpty &&
      k.length <= plat.Languages.maxKeyName &&
      !k.contains('/') &&
      !k.contains(r'\') &&
      !k.contains('.') &&
      !k.contains(':') &&
      !plat.isDeviceName(k);

  static bool _bytesEqual(Uint8List? a, Uint8List? b) {
    if (identical(a, b)) {
      return true;
    }
    if (a == null || b == null || a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  (String, bool)? _readHeader(String path, {required int maxFileBytes}) {
    if (readsFileHeads(fs)) {
      final got = readFileHead(path, max: maxFileBytes, head: _headerBytes);
      return got == null ? null : (utf8.decode(got.$1, allowMalformed: true), got.$2 > _headerBytes);
    }
    final raw = fs.read(path, max: maxFileBytes);
    if (raw == null) {
      return null;
    }
    final truncated = raw.length > _headerBytes;
    final slice = truncated ? Uint8List.sublistView(raw, 0, _headerBytes) : raw;
    return (utf8.decode(slice, allowMalformed: true), truncated);
  }

  static List<String> _firstLines(String text, int maxLines, {bool truncated = false}) {
    final out = <String>[];
    var start = 0;
    final n = text.length;
    while (start < n && out.length < maxLines) {
      var i = start;
      while (i < n) {
        final c = text.codeUnitAt(i);
        if (c == 0x0A || c == 0x0D) {
          break;
        }
        i++;
      }
      if (i == n && truncated) {
        break;
      }
      out.add(text.substring(start, i));
      if (i < n) {
        if (text.codeUnitAt(i) == 0x0D && i + 1 < n && text.codeUnitAt(i + 1) == 0x0A) {
          start = i + 2;
        } else {
          start = i + 1;
        }
      } else {
        start = n;
      }
    }
    return out;
  }

  static int? _headerVersion(String text, bool truncated) {
    final end = truncated ? text.lastIndexOf('\n') : text.length;
    if (end <= 0) {
      return truncated ? null : 0;
    }
    final slice = end == text.length ? text : text.substring(0, end);
    for (final line in const LineSplitter().convert(slice)) {
      final t = line.trim();
      final e = t.indexOf('=');
      if (t.startsWith('@version') && e > 0) {
        final v = int.tryParse(t.substring(e + 1).trim());
        if (v != null) {
          return v;
        }
      }
    }
    return truncated ? null : 0;
  }

  @override
  String displayName(String key) {
    final remote = Lang.remoteNames[key];
    if (remote != null) {
      return remote;
    }
    var shippedLines = const <String>[];
    final loaded = _shippedMap.loadedValue(key);
    if (loaded != null) {
      shippedLines = _firstLines(loaded, 12);
    } else {
      final p = _shippedMap.pathOf(key);
      if (p != null) {
        final hdr = _readHeader(p, maxFileBytes: plat.Languages.maxFileBytes - 1);
        if (hdr != null) {
          shippedLines = _firstLines(hdr.$1, 12, truncated: hdr.$2);
          final found = plat.Languages.nameOf(shippedLines);
          if (found != null) {
            return found;
          }
          if (hdr.$2 && shippedLines.length < 12) {
            final full = shipped[key];
            shippedLines = full == null ? const <String>[] : _firstLines(full, 12);
          }
        }
      }
    }
    final fromShipped = plat.Languages.nameOf(shippedLines);
    if (fromShipped != null) {
      return fromShipped;
    }
    if (shippedLines.length >= 12 || !_keyOk(key)) {
      return key;
    }
    final need = 12 - shippedLines.length;
    final userPath = plat.joinPath(userDir, '$key.txt');
    final userHdr = _readHeader(userPath, maxFileBytes: plat.Languages.maxFileBytes - 1);
    if (userHdr == null) {
      return key;
    }
    var userLines = _firstLines(userHdr.$1, need, truncated: userHdr.$2);
    final found = plat.Languages.nameOf(<String>[...shippedLines, ...userLines]);
    if (found != null) {
      return found;
    }
    if (userHdr.$2 && userLines.length < need) {
      final fullBytes = fs.read(userPath, max: plat.Languages.maxFileBytes - 1);
      if (fullBytes != null) {
        userLines = _firstLines(utf8.decode(fullBytes, allowMalformed: true), need);
      }
    }
    return plat.Languages.nameOf(<String>[...shippedLines, ...userLines]) ?? key;
  }

  @override
  Map<String, String> entries(String key) {
    final userBytes = _keyOk(key) ? fs.read(plat.joinPath(userDir, '$key.txt'), max: plat.Languages.maxFileBytes - 1) : null;
    final cached = _entriesCache[key];
    if (cached != null && _bytesEqual(cached.userBytes, userBytes)) {
      return cached.map;
    }
    final base = _shippedEntries.putIfAbsent(key, () {
      final text = shipped[key];
      return text == null ? const <String, String>{} : plat.Languages.parse(const LineSplitter().convert(text));
    });
    final Map<String, String> merged;
    if (userBytes == null) {
      merged = base;
    } else {
      final userMap = plat.Languages.parse(const LineSplitter().convert(utf8.decode(userBytes, allowMalformed: true)));
      merged = base.isEmpty ? userMap : <String, String>{...base, ...userMap};
    }
    _entriesCache[key] = (userBytes: userBytes, map: merged);
    return merged;
  }

  @override
  Map<String, String> ensureUserFiles() {
    final res = <String, String>{};
    fs.mkdirs(userDir);
    for (final k in <String>[...plat.Languages.builtIn, '_template']) {
      final loaded = _shippedMap.loadedValue(k);
      final shippedPath = loaded == null ? _shippedMap.pathOf(k) : null;
      if (loaded == null && shippedPath == null) {
        continue;
      }
      final dest = plat.joinPath(userDir, '$k.txt');
      if (readsFileHeads(fs) && fs.exists(dest)) {
        final shippedVer = loaded != null
            ? plat.Languages.versionOf(loaded)
            : _shippedHeaderVersion(shippedPath!);
        final destHdr = _readHeader(dest, maxFileBytes: plat.Languages.maxFileBytes);
        final destVer = destHdr == null ? null : _headerVersion(destHdr.$1, destHdr.$2);
        if (shippedVer != null && destVer != null && shippedVer <= destVer) {
          res[k] = 'kept';
          continue;
        }
      }
      final text = shipped[k];
      if (text == null) {
        continue;
      }
      final have = fs.read(dest, max: plat.Languages.maxFileBytes);
      if (fs.exists(dest)) {
        if (have != null && plat.Languages.versionOf(text) <= plat.Languages.versionOf(utf8.decode(have, allowMalformed: true))) {
          res[k] = 'kept';
          continue;
        }
        fs.move(dest, '$dest.old', overwrite: true);
        fs.write(dest, utf8.encode(text));
        res[k] = 'replaced';
      } else {
        fs.write(dest, utf8.encode(text));
        res[k] = 'copied';
      }
    }
    return res;
  }

  int? _shippedHeaderVersion(String path) {
    final hdr = _readHeader(path, maxFileBytes: plat.Languages.maxFileBytes - 1);
    return hdr == null ? null : _headerVersion(hdr.$1, hdr.$2);
  }
}

/// Short form of [Lang.tr].
String tr(String s) => Lang.tr(s);

final RegExp _marked = RegExp(r'^(.*?)\[\[(.+?)\]\](.*)$', dotAll: true);

/// [s] in the chosen language, cut at its `[[marked]]` part (the words of a link). A text without one is all `before`.
({String before, String marked, String after}) trMarked(String s) {
  String plain(String v) => v.replaceAll('[[', '').replaceAll(']]', '');
  final t = Lang.tr(s);
  final m = _marked.firstMatch(t);
  return m == null ? (before: plain(t), marked: '', after: '') : (before: plain(m[1]!), marked: plain(m[2]!), after: plain(m[3]!));
}

/// [s] in the chosen language without its `[[ ]]` marks (a painter draws no link).
String trUnmarked(String s) {
  final t = trMarked(s);
  return '${t.before}${t.marked}${t.after}';
}

final RegExp _limitMinLeftParenRx = RegExp(r'^(\d+(?:\.\d+)?)\s+min\s+\((\d+(?::\d{2}){0,2})\s+left\)$');
final RegExp _limitUnitRx = RegExp(
  r'^(\d+(?:\.\d+)?)\s+(min left|min/round|min|rounds/map|round/map|rounds|round|frags|frag|wins|win|caps|cap|captures|capture|team score)$',
);
final RegExp _limitClockRx = RegExp(r'^\d+:\d{2}(?::\d{2})?$');

const Map<String, String> _limitUnitTemplates = <String, String>{
  'min': '{n} min',
  'min left': '{n} min left',
  'min/round': '{n} min/round',
  'round': '1 round',
  'rounds': '{n} rounds',
  'round/map': '1 round/map',
  'rounds/map': '{n} rounds/map',
  'frag': '1 frag',
  'frags': '{n} frags',
  'win': '1 win',
  'wins': '{n} wins',
  'cap': '1 cap',
  'caps': '{n} caps',
  'capture': '1 capture',
  'captures': '{n} captures',
  'team score': '{n} team score',
};

const String _limitLeftTemplate = '({time} left)';

String _trLimitTemplate(String tpl, {String? n, String? time}) {
  var out = Lang.exact(tpl) ?? tpl;
  if (n != null) {
    out = out.replaceAll('{n}', n);
  }
  if (time != null) {
    out = out.replaceAll('{time}', time);
  }
  return out;
}

/// Translates only known fixed server Limits unit patterns (`60 min (32:26 left)`, `1 round`, `30 frags`, etc.).
/// Leaves arbitrary or unrecognized strings untouched so foreign server text is never translated.
String trLimits(String limits) {
  if (limits.isEmpty) {
    return limits;
  }
  if (limits == 'None') {
    return Lang.tr('None');
  }
  if (Lang._map.isEmpty) {
    return limits;
  }
  final parts = limits.split(', ');
  final out = <String>[];
  var matchedAny = false;
  for (final rawPart in parts) {
    final part = rawPart.trim();
    if (part.isEmpty) {
      return limits;
    }
    final mParen = _limitMinLeftParenRx.firstMatch(part);
    if (mParen != null) {
      final n = mParen.group(1)!;
      final t = mParen.group(2)!.trim();
      final minPart = _trLimitTemplate('{n} min', n: n);
      final leftPart = _trLimitTemplate(_limitLeftTemplate, time: t);
      out.add('$minPart $leftPart');
      matchedAny = true;
      continue;
    }
    final mUnit = _limitUnitRx.firstMatch(part);
    if (mUnit != null) {
      final n = mUnit.group(1)!;
      final unit = mUnit.group(2)!;
      final tpl = _limitUnitTemplates[unit];
      if (tpl == null) {
        return limits;
      }
      if (!tpl.contains('{n}')) {
        if (n != '1') {
          return limits;
        }
        out.add(_trLimitTemplate(tpl));
      } else {
        out.add(_trLimitTemplate(tpl, n: n));
      }
      matchedAny = true;
      continue;
    }
    if (_limitClockRx.hasMatch(part)) {
      out.add(part);
      continue;
    }
    return limits;
  }
  return matchedAny ? out.join(', ') : limits;
}

/// A server info value (06): only our own fixed words and Limits units are translated, everything else is the server's.
String trValue(String v) {
  if (const <String>{
    'None',
    'Yes',
    'No',
    'Not set',
    'Easy',
    'Normal',
    'Advanced',
    'Expert',
    'Official Valve server (may be lobby-reserved)',
  }.contains(v)) {
    return Lang.tr(v);
  }
  return trLimits(v);
}
