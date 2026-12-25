// Startup recovery: every data file of the data folder broken in every way the program may meet it.
// Expected: no exception, no endless loop, and a file that could not be read survives (kept as NAME.bad or left in place).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show Library, MemLibFs, LibraryEntry;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const _history = '[\n {\n  "Game": "Quake 3 Arena",\n  "Host": "203.0.113.10",\n  "Port": 27960,\n  "QPort": 0,\n'
    '  "Title": "Frag Fest #1",\n  "Last": "2026-12-01T15:43:51.000Z",\n  "Count": 1\n },\n {\n  "Game": "Unreal Tournament",\n'
    '  "Host": "203.0.113.20",\n  "Port": 7777,\n  "QPort": 0,\n  "Title": "UT99",\n  "Last": "2026-11-30T15:43:51.000Z",\n  "Count": 3\n }\n]';

const _lists = '{"Lists": {"Favorites": [{"Game": "Quake 3 Arena", "Host": "203.0.113.10", "Port": 27960, "QPort": 0, "Title": "Frag"}],'
    ' "Party": [{"Game": "Unreal Tournament", "Host": "203.0.113.20", "Port": 7777, "QPort": 7778, "Title": "UT"}]}}';

const _cache = '{"Schema": 2, "Lists": [{"Game": "Quake 3 Arena", "At": "2026-12-01T17:43:51.000000Z", "LeftOut": 0, "Rows": ['
    '{"name": "Frag Fest #1", "game": "Quake 3 Arena", "players": 0, "max": 16, "map": "q3dm17", "host": "127.0.0.1", "port": 27961,'
    ' "password": false, "folder": "", "proto": 68, "mode": "FFA", "queryPort": 27961, "bots": 0, "version": "", "desc": "",'
    ' "appId": 0, "noExtra": false, "pingMs": 18, "raw": {"sv_hostname": "x"}}]}]}';

const _settings = '{"Font": "Tahoma (small)", "Text": 15, "Language": "English", "Accounts": {"irc.example:6697|nick": '
    '{"AutoJoin": ["#a"], "Favorites": [], "Status": "Away"}}, "Geometry": {"servers": "10,10,800,600"},'
    ' "Ini": {"ui.skin": "2003", "ui.density": "compact", "srv.tab": "0", "srv.game.0": "Quake 3 Arena", "srv.hideDead": "0",'
    ' "games.pinned": "quake3,ut99", "srv.mru": "Quake 3 Arena\\t1764600000", "srv.sort": "ip|1"}}';

const _ignored = '203.0.113.10:27960\n203.0.113.20:7777\n';

const _library = '[{"Id": "00000000-0000-4000-8000-000000000002", "Title": "Half-Life (WON)", "Path": "", "GameKey": "halflife_won",'
    ' "SteamAppId": 0, "ClientName": "", "ClientRelease": "", "BuildVersion": "1.1.0.9", "ExePath": "C:\\\\Games\\\\hl\\\\hl.exe",'
    ' "InstalledOn": "2026-11-27T12:00:00.0000000", "Manual": true, "Incomplete": false, "LaunchOptions": "-game cstrike"}]';

/// Every leaf of a JSON value replaced, one at a time, by each value of another type.
Iterable<Object?> _typeSwaps(Object? j) sync* {
  const others = <Object?>[null, 7, -1, 1e308, 'x', '', true, <Object?>[], <String, Object?>{}];
  Iterable<Object?> walk(Object? v, Object? Function(Object?) put) sync* {
    if (v is Map) {
      for (final k in v.keys.toList()) {
        yield* walk(v[k], (n) => put({...v, k: n}));
      }
    } else if (v is List) {
      for (var i = 0; i < v.length; i++) {
        yield* walk(v[i], (n) => put([...v]..[i] = n));
      }
    }
    for (final o in others) {
      if (o.runtimeType != v.runtimeType) {
        yield put(o);
      }
    }
  }

  yield* walk(j, (n) => n);
}

/// The texts a broken file may hold: empty, cut at every third byte, wrong types, other shapes, big, deep, future.
List<(String, Uint8List)> _variants(String sample, {bool json = true}) {
  final b = utf8.encode(sample);
  final out = <(String, Uint8List)>[
    ('empty', Uint8List(0)),
    ('nul bytes', Uint8List(64)),
    ('bom only', Uint8List.fromList([0xEF, 0xBB, 0xBF])),
    ('bom + sample', Uint8List.fromList([0xEF, 0xBB, 0xBF, ...b])),
    ('utf16', Uint8List.fromList([0xFF, 0xFE, for (final c in sample.codeUnits) ...[c & 0xFF, c >> 8]])),
    ('bad utf8', Uint8List.fromList([...b.take(b.length ~/ 2), 0xC3, 0x28, 0xFF, ...b.skip(b.length ~/ 2)])),
    for (var i = 1; i < b.length; i += 3) ('cut at $i', Uint8List.fromList(b.sublist(0, i))),
  ];
  if (json) {
    for (final t in ['null', '0', '"text"', '[]', '{}', 'true', '[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]']) {
      out.add(('shape $t', Uint8List.fromList(utf8.encode(t))));
    }
    out.add(('deep 100k', Uint8List.fromList(utf8.encode('${'[' * 100000}${']' * 100000}'))));
    final j = jsonDecode(sample);
    var n = 0;
    for (final s in _typeSwaps(j)) {
      out.add(('type swap ${n++}', Uint8List.fromList(utf8.encode(jsonEncode(s)))));
    }
    if (j is Map) {
      out.add(('future', Uint8List.fromList(utf8.encode(jsonEncode({...j, 'Schema': 99, 'Version': '9.9.9', 'NewField': {'a': [1, 2]}})))));
    }
  }
  return out;
}

/// The same file 50 MB large: a valid start, then padding.
Uint8List _huge(String sample) {
  final b = BytesBuilder(copy: false)..add(utf8.encode(sample));
  final pad = Uint8List(1 << 20)..fillRange(0, 1 << 20, 0x20);
  for (var i = 0; i < 50; i++) {
    b.add(pad);
  }
  return b.takeBytes();
}

/// A model built over [fs] the way the program builds it at start; then every save the program makes.
ServersModel _startAndSave(plat.MemFs fs, {plat.Settings? settings}) {
  final m = model(fs: fs, settings: settings ?? (plat.Settings()..set('ui.density', 'compact')));
  UiSettings(m.settings);
  m
    ..saveLists()
    ..saveHistory()
    ..saveCache()
    ..unignore(const ['192.0.2.1:1']);
  m.dispose();
  return m;
}

void main() {
  heldTests();
  final files = <String, String>{
    'history.json': _history,
    'favorites.json': _lists,
    'servers.cache.json': _cache,
  };

  for (final e in files.entries) {
    test('${e.key}: every broken form starts and keeps the old file (05 L27a)', () {
      final failures = <String>[];
      for (final (what, bytes) in [..._variants(e.value), ('50 MB', _huge(e.value))]) {
        final fs = plat.MemFs()..files['/user/${e.key}'] = bytes;
        for (final other in files.entries.where((o) => o.key != e.key)) {
          fs.files['/user/${other.key}'] = Uint8List.fromList(utf8.encode(other.value));
        }
        try {
          _startAndSave(fs);
        } on Object catch (x) {
          failures.add('$what: threw $x');
          continue;
        }
        // the file was not readable as a whole: its bytes must still be there (in place or as .bad)
        final now = fs.files['/user/${e.key}'];
        final bad = fs.files['/user/${e.key}.bad'];
        final kept = (now != null && _same(now, bytes)) || (bad != null && _same(bad, bytes));
        final cache = e.key == 'servers.cache.json';
        if (!kept && !cache && !_harmless(what)) {
          failures.add('$what: old file gone (${bytes.length} bytes)');
        }
      }
      expect(failures, isEmpty, reason: failures.take(20).join('\n'));
    });
  }

  test('settings.json: every broken form starts; a file not read is kept as .bad (13 S14)', () {
    final failures = <String>[];
    for (final (what, bytes) in [..._variants(_settings), ('50 MB', _huge(_settings))]) {
      final fs = plat.MemFs()..files['/user/settings.json'] = bytes;
      final store = plat.SettingsStore(fs: fs, dir: '/user', errorLine: (_) {});
      try {
        store.load();
        _startAndSave(plat.MemFs(), settings: store.current);
        store.saveNow();
      } on Object catch (x) {
        failures.add('$what: threw $x');
        continue;
      }
      final now = fs.files['/user/settings.json'];
      final bad = fs.files['/user/settings.json.bad'];
      final kept = (now != null && _same(now, bytes)) || (bad != null && _same(bad, bytes));
      if (!kept && !_harmless(what)) {
        failures.add('$what: old file gone');
      }
    }
    expect(failures, isEmpty, reason: failures.take(20).join('\n'));
  });

  test('ignored.txt: every broken form starts', () {
    final failures = <String>[];
    for (final (what, bytes) in [..._variants(_ignored, json: false), ('50 MB', _huge(_ignored))]) {
      final fs = plat.MemFs()..files['/user/ignored.txt'] = bytes;
      try {
        _startAndSave(fs);
      } on Object catch (x) {
        failures.add('$what: threw $x');
      }
    }
    expect(failures, isEmpty, reason: failures.take(20).join('\n'));
  });

  test('library.json: every broken form loads and the old file survives the next save (08 G1a)', () {
    final failures = <String>[];
    for (final (what, bytes) in [..._variants(_library), ('50 MB', _huge(_library))]) {
      final fs = MemLibFs()..writeAtomic('/user/library.json', bytes);
      final lib = Library(fs, '/user');
      try {
        lib.load();
        lib.listRows();
        lib.entries.add(LibraryEntry(id: 'new')..title = 'New');
        lib.save();
      } on Object catch (x) {
        failures.add('$what: threw $x');
        continue;
      }
      final bad = fs.read('/user/library.json.bad', max: 1 << 30);
      final loadedAll = lib.entries.length == 2;
      if (!loadedAll && !(bad != null && _same(bad, bytes)) && !_harmless(what)) {
        failures.add('$what: old file gone (${lib.entries.length - 1} entries read)');
      }
    }
    expect(failures, isEmpty, reason: failures.take(20).join('\n'));
  });
}

/// Forms that are read (a BOM, a broken byte inside a text, wrong types per field, a future file) or hold nothing worth
/// keeping (empty, a BOM alone, the empty shapes): the file may be written again.
bool _harmless(String what) =>
    const {'empty', 'bom only', 'bad utf8', 'shape []', 'shape {}', 'shape null', 'future', 'bom + sample'}.contains(what) || what.startsWith('type swap');

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

/// Files another program holds at the start: their size is known, reading them fails.
class _HeldFs extends plat.MemFs {
  bool holding = true;
  @override
  Uint8List? read(String path, {int max = 1 << 30}) => holding ? null : super.read(path, max: max);
}

void heldTests() {
  test('favorites.json and history.json another program holds at the start: not moved aside, not written over (05 L27b)', () {
    final fs = _HeldFs()
      ..files['/user/favorites.json'] = Uint8List.fromList(utf8.encode(_lists))
      ..files['/user/history.json'] = Uint8List.fromList(utf8.encode(_history));
    final m = model(fs: fs);
    // the start says so (13 S13b), never a silent loss of this run's changes
    expect(m.heldAny, isTrue);
    fs.holding = false;
    m
      ..newList('Late')
      ..saveLists()
      ..saveHistory();
    m.dispose();
    expect(fs.files.containsKey('/user/favorites.json.bad'), isFalse);
    expect(fs.files.containsKey('/user/history.json.bad'), isFalse);
    expect(utf8.decode(fs.files['/user/favorites.json']!), _lists);
    expect(utf8.decode(fs.files['/user/history.json']!), _history);
  });
}
