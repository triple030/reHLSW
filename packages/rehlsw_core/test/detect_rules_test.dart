/// Add server by address of servers that the identify rules missed (01 rules 33, 34; 02 rule 80; on
/// public servers): dhewm3 (Doom 3), FTE (QuakeWorld), excessiveplus (Quake 3), CoD4X without gamename (Call of Duty 4).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _hex(String s) => Uint8List.fromList([for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

void main() {
  final cat = shippedCatalog();
  final hints = detectTable(File('../../data/port-hints.json').readAsStringSync());
  for (final (file, port, key) in const [
    ('dhewm3', 27668, 'doom3'),
    ('fte', 27600, 'quakeworld'),
    ('excessiveplus', 27997, 'quake3'),
    ('cod4x', 30065, 'callofduty4'),
  ]) {
    test('$file answer is $key', () async {
      final l = File('test/fixtures/live/rules-public/$file.hex').readAsLinesSync();
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('203.0.113.9', port).on(_hex(l[0].trim()), [_hex(l[1].trim())]);
      final f = await clock.run(() => Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock)), portHints: hints).detect('203.0.113.9', port));
      expect(f, isNotNull);
      expect(cat.byName(f!.game)?.key, key);
    });
  }

  test('Catalog.byRules pre-sorts by descending priority with catalog-order ties, memoizes matches and null, and clears on reload', () {
    final files = MapCatalogFiles({
      'games/index.yml': 'files:\n  - test.yml\n',
      'games/test.yml': '''
games:
  low_first:
    title: Low First
    query:
      family: goldsrc
    identify:
      priority: 1
      match:
        folder: shared
  high_first:
    title: High First
    query:
      family: goldsrc
    identify:
      priority: 10
      match:
        folder: shared
  high_second:
    title: High Second
    query:
      family: goldsrc
    identify:
      priority: 10
      match:
        folder: shared
''',
    });
    final c = Catalog.build(files);
    expect(c.problems, isEmpty);
    final shared = <String, String>{'folder': 'shared'};
    final unmatched = <String, String>{'folder': 'unknown'};

    // Highest priority wins; ties preserve catalog order (high_first before high_second).
    expect(c.byRules(shared)?.key, 'high_first');
    expect(c.byRules(shared)?.key, 'high_first');
    // Cached null sentinel works for both mutable and const empty maps.
    expect(c.byRules(unmatched), isNull);
    expect(c.byRules(unmatched), isNull);
    expect(c.byRules(const <String, String>{}), isNull);
    expect(c.byRules(null), isNull);

    // Reloading invalidates the memoized Expando cache.
    final fresh = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - test.yml\n',
      'games/test.yml': '''
games:
  only_second:
    title: Only Second
    query:
      family: goldsrc
    identify:
      priority: 20
      match:
        folder: shared
''',
    }));
    expect(fresh.problems, isEmpty);
    c.reload(fresh);
    expect(c.byRules(shared)?.key, 'only_second');
  });

  test('Rules.rx caps pattern length, rejects nested quantifiers, and accepts all shipped game patterns', () {
    expect(Rules.rx('a' * (Rules.maxPatternLength + 1)), isNull);
    for (final bad in const [
      '(a+)+',
      '([a-z]+)*',
      '((a+)){2,}',
      '(a{2,})+',
      '(.*a)+',
      '(a{1,2}){2}',
    ]) {
      expect(Rules.rx(bad), isNull, reason: bad);
    }
    for (final ok in const [
      r'1\.[1-5].*',
      '(?:foo|bar)+',
      '([a-z]+)?',
      '[a+]+',
      r'\(a+\)+',
    ]) {
      expect(Rules.rx(ok), isNotNull, reason: ok);
    }

    // Verify zero shipped game patterns are rejected by Rules.rx.
    void checkRule(Object? rule, String where) {
      if (rule is List) {
        for (final item in rule) {
          checkRule(item, where);
        }
      } else if (rule is Map) {
        for (final e in rule.entries) {
          final k = e.key as String;
          if (k == 'modeFrom' || k.endsWith('Min') || k.endsWith('Max')) continue;
          final pat = e.value is String ? e.value as String : '${e.value}';
          expect(Rules.rx(pat), isNotNull, reason: '$where.$k: $pat');
        }
      }
    }

    for (final g in cat.games) {
      if (g.match != null) checkRule(g.match, '${g.key}.match');
      if (g.names is List) {
        for (final entry in g.names! as List) {
          if (entry is Map && entry.containsKey('when')) {
            checkRule(entry['when'], '${g.key}.names');
          }
        }
      }
    }
  });
}
