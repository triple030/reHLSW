/// The launch parameter lists of the shipped join templates (07 J1p, R-15): one list per engine family, no switch
/// twice, every `list:` names a list. The engine of a switch is recorded from the Valve Developer Community pages
/// Command line options (GoldSrc, Source, Source 2) and `in_mouse.cpp` of the Source SDK 2013.
library;

import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Object finding(String why) => Platform.environment['QA_FINDINGS'] == '1' ? false : 'known gap: $why';

/// The engine family of the lists of Valve's engines.
const Map<String, String> _listEngine = {'HL': 'goldsrc', 'HLSteam': 'goldsrc', 'Source': 'source', 'Source2': 'source2'};

/// The engine of the Valve games that have a list.
const Map<String, String> _gameEngine = {
  'halflife_won': 'goldsrc',
  'halflife_steam': 'goldsrc',
  'svencoop': 'goldsrc',
  'teamfortress2': 'source',
  'cs_source': 'source',
  'counterstrike_go': 'source',
  'garrysmod': 'source',
  'left4dead2': 'source',
  'counterstrike2': 'source2',
};

/// Switches that belong to some of Valve's engines only (first value of a list entry).
const Map<String, Set<String>> _switchEngines = {
  '-d3d': {'goldsrc'},
  '-gl': {'goldsrc'},
  '-numericping': {'goldsrc'},
  '-zone': {'goldsrc'},
  '-noipx': {'goldsrc'},
  '-noforcemparms': {'goldsrc'},
  '-useforcedmparms': {'source'},
  '-preload': {'source'},
  '-noforcemaccel': {'goldsrc', 'source'},
  '-noforcemspd': {'goldsrc', 'source'},
  '-freq': {'goldsrc', 'source'},
  '-noreflex': {'source2'},
  '-vulkan': {'source', 'source2'},
};

void main() {
  final cat = shippedCatalog();
  final jt = JoinTemplates(cat);
  List<Map<dynamic, dynamic>> entries(String list) => [for (final e in jt.lists[list] as List) e as Map];

  test('07 J1p no list offers the same switch twice (by name or by values)', () {
    for (final list in jt.lists.keys) {
      final names = <String>{}, values = <String>{};
      for (final e in entries('$list')) {
        expect(names.add('${e['name']}'), isTrue, reason: '$list: ${e['name']} twice');
        expect(values.add((e['values'] as List).join(' ')), isTrue, reason: '$list: ${e['values']} twice');
      }
    }
  });

  test('07 J1p a list entry has a name and values; a switch and its value are two items (J1)', () {
    for (final list in jt.lists.keys) {
      for (final e in entries('$list')) {
        expect('${e['name'] ?? ''}', isNotEmpty, reason: '$list');
        final v = e['values'];
        expect(v is List && v.isNotEmpty, isTrue, reason: '$list: ${e['name']}');
        final vals = [for (final x in v as List) '$x'];
        for (var i = 0; i < vals.length; i++) {
          final x = vals[i];
          expect(x.isEmpty || x.trim() != x, isFalse, reason: '$list: ${e['name']} holds "$x"');
          final isQuotedSetValue = vals.length == 3 &&
              const {'+set', '+seta', '+setu', '+sets'}.contains(vals[0].toLowerCase()) &&
              i == 2 &&
              !x.startsWith('+') &&
              !x.startsWith('-');
          if (!isQuotedSetValue) {
            expect(x.contains(' '), isFalse, reason: '$list: ${e['name']} holds "$x"');
          }
        }
      }
    }
  });

  test('07 J1p incompatible names another entry of the same list', () {
    for (final list in jt.lists.keys) {
      final names = {for (final e in entries('$list')) '${e['name']}'};
      for (final e in entries('$list')) {
        final inc = e['incompatible'];
        if (inc == null) continue;
        final items = inc is List ? inc : [inc];
        expect(items, isNotEmpty, reason: '$list: ${e['name']} empty incompatible');
        for (final item in items) {
          expect(names.contains(item) && item != e['name'], isTrue, reason: '$list: ${e['name']} names $item');
        }
      }
    }
  });

  test('07 J1p every list: of a template names a list, every list has a template', () {
    final used = <String>{};
    for (final kv in jt.games.entries) {
      final g = kv.value;
      if (g is! Map || g['list'] == null) continue;
      final l = jt.lists[g['list']];
      expect(l is List && l.isNotEmpty, isTrue, reason: 'template ${kv.key} names the list ${g['list']}');
      used.add('${g['list']}');
    }
    expect(jt.lists.keys.map((k) => '$k').toSet().difference(used), isEmpty, reason: 'lists no template names');
    expect(jt.lists.containsKey('Steam'), isFalse, reason: 'the list shared by GoldSrc, Source and Source 2 is gone');
  });

  test('07 J1p every game resolves: its template names no list, or it gets that list', () {
    final without = <String>[];
    for (final d in cat.games) {
      final key = jt.keyFor(d).$1;
      final t = key.isEmpty ? null : jt.games[key];
      final list = t is Map ? t['list'] : null;
      if (list == null) {
        expect(jt.params(d), isEmpty, reason: d.key);
        without.add(d.key);
        continue;
      }
      expect([for (final p in jt.params(d)) p.name], [for (final e in entries('$list')) '${e['name']}'], reason: d.key);
    }
    // every game of Valve's engines that has a template gets a list
    for (final k in _gameEngine.keys) {
      expect(without.contains(k), isFalse, reason: k);
    }
  });

  test('07 J1p a list of one of Valve\'s engines holds no switch of another', () {
    for (final e in _listEngine.entries) {
      for (final p in entries(e.key)) {
        final sw = '${(p['values'] as List).first}';
        final known = _switchEngines[sw];
        if (known == null) continue;
        expect(known.contains(e.value), isTrue, reason: '${e.key} (${e.value}) offers $sw of ${known.join(', ')}');
      }
    }
    // the switches R-15 names for Counter-Strike 2
    final source = {for (final p in entries('Source')) '${(p['values'] as List).first}'};
    final source2 = {for (final p in entries('Source2')) '${(p['values'] as List).first}'};
    for (final sw in const ['-d3d', '-gl', '-noforcemparms']) {
      expect(source.contains(sw), isFalse, reason: 'Source: $sw');
    }
    for (final sw in const ['-d3d', '-gl', '-noforcemaccel', '-noforcemparms', '-noforcemspd', '-noaafonts', '-preload']) {
      expect(source2.contains(sw), isFalse, reason: 'Source 2: $sw');
    }
  });

  String listOf(String game) {
    final t = jt.games[jt.keyFor(cat.byKey(game)).$1];
    return t is Map ? '${t['list'] ?? ''}' : '';
  }

  test('07 J1p a game of one of Valve\'s engines gets the list of its engine', () {
    for (final e in _gameEngine.entries) {
      if (e.key == 'counterstrike2') continue;
      expect(_listEngine[listOf(e.key)], e.value, reason: e.key);
    }
  });

  test('07 J1p (review R-15): Counter-Strike 2 gets the Source 2 list', () {
    expect((jt.games['CS2'] as Map)['list'], 'Source2', reason: 'the data is ready');
    expect(listOf('counterstrike2'), 'Source2');
  });

  test('07 J1p Medal of Honor Airborne (Unreal Engine 3) is not offered the MoHAA cvars', () {
    expect(jt.params(cat.byKey('moh_airborne')), isEmpty);
    expect([for (final p in jt.params(cat.byKey('moh_allied'))) p.name], contains('Skip title screen'));
  });

  test('07 J1g QuakeWorld: ezQuake defaults to +set cl_onload console and offers it in the parameter list', () {
    expect([for (final p in jt.params(cat.byKey('quakeworld'))) p.values.join(' ')], contains('+set cl_onload console'));
    expect(jt.defaultOptions(cat.byKey('quakeworld')), contains('+set cl_onload console'));
  });

  test('every non-placeholder checkbox across all 21 lists has a non-empty plain-ASCII desc', () {
    expect(jt.lists.length, 21);
    for (final list in jt.lists.keys) {
      for (final e in entries('$list')) {
        final name = '${e['name'] ?? ''}';
        final vals = [for (final v in e['values'] as List) '$v'];
        final isPlaceholder = vals.any((v) => v.contains('<'));
        final desc = '${e['desc'] ?? ''}'.trim();
        if (!isPlaceholder) {
          expect(desc, isNotEmpty, reason: '$list: "$name" (${vals.join(' ')}) is missing desc');
          expect(desc.codeUnits.every((c) => c >= 0x20 && c <= 0x7E), isTrue, reason: '$list: "$name" desc must be 7-bit ASCII');
          expect(desc, isNot(contains(';')), reason: '$list: "$name" desc must not contain semicolons');
        }
        expect(name.codeUnits.every((c) => c >= 0x20 && c <= 0x7E), isTrue, reason: '$list: "$name" must be 7-bit ASCII');
      }
    }
  });
}
