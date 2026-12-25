// The web version ships the game files without the redistributables and the remote console data
// (tools/build_web_assets.py): the catalog has the same games and nothing to complain about.
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  const data = '../../data';
  final all = <String, String>{
    for (final f in Directory('$data/games').listSync().whereType<File>())
      if (f.path.endsWith('.yml')) 'games/${f.uri.pathSegments.last}': f.readAsStringSync(),
    'redist/redist.yml': File('$data/redist/redist.yml').readAsStringSync(),
  };
  final line = RegExp(r'^ *- _rcon\.yml\r?\n', multiLine: true);

  test('without redist.yml and _rcon.yml the games are the same and no problem shows', () {
    final full = Catalog.build(MapCatalogFiles(all));
    expect(full.problems, isEmpty);
    expect(full.games.any((g) => g.redist != null), isTrue);

    expect(all['games/index.yml'], contains(line));
    final web = Catalog.build(MapCatalogFiles({
      for (final e in all.entries)
        if (e.key != 'redist/redist.yml' && e.key != 'games/_rcon.yml') e.key: e.key == 'games/index.yml' ? e.value.replaceFirst(line, '') : e.value,
    }));
    expect(web.problems, isEmpty);
    expect([for (final g in web.games) g.key], [for (final g in full.games) g.key]);
    expect(web.games.every((g) => g.redist == null), isTrue);
    expect(rconSetFor(web, web.byKey('counterstrike16')), isNull);
  });

  test('a shipped redist.yml still checks the names', () {
    final bad = Catalog.build(MapCatalogFiles({
      ...all,
      'games/index.yml': 'files:\n  - x.yml\n',
      'games/x.yml': 'games:\n  x:\n    name: X\n    redist: nosuch\n',
    }));
    expect(bad.problems, isNotEmpty);
  });
}
