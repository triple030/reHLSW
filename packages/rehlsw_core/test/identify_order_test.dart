// 01 rule 39: equal priority falls to catalog order (a mutation of the tie survived the goldens).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

String _game(String key, int priority) => '''
games:
  $key:
    title: Game $key
    query:
      family: q3
    identify:
      priority: $priority
      match:
        - gamename: shared
''';

Catalog _cat(List<(String, int)> games) => Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n${[for (final (k, _) in games) '  - $k.yml'].join('\n')}\n',
      for (final (k, p) in games) 'games/$k.yml': _game(k, p),
    }));

void main() {
  test('01 rule 42: a protocol without a table version shows its newest build (mutation G09 survived: the shipped table has every one)', () {
    final c = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - hl.yml\n',
      'games/hl.yml': 'games:\n  hl:\n    title: Half-Life (Steam)\n    query:\n      family: goldsrc\n'
          '    versions:\n      46: 1.1.1.0\n    builds:\n      1.1.0.10: 44\n      1.1.0.2: 44\n      1.1.0.9: 44\n      1.1.1.0: 46\n',
    }));
    expect(c.goldVersion(44), '1.1.0.10 (P44)', reason: 'by version, not by text or file order');
    expect(c.goldVersion(46), '1.1.1.0 (P46)');
    expect(c.goldVersion(30), 'P30');
  });

  test('01 rule 39: the highest priority wins; equal priority: the first in catalog order', () {
    const facts = {'gamename': 'shared'};
    expect(_cat([('alpha', 10), ('beta', 10)]).byRules(facts)?.key, 'alpha');
    expect(_cat([('beta', 10), ('alpha', 10)]).byRules(facts)?.key, 'beta');
    expect(_cat([('alpha', 10), ('beta', 20)]).byRules(facts)?.key, 'beta');
    expect(_cat([('alpha', 10), ('beta', 20)]).byRules(const {'gamename': 'other'}), isNull);
  });
}
