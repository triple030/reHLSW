// 07 J8, J13 over the whole catalog: what a join of a game without any install offers. GAME_REQUIRED=FILE writes the table.
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/runner.dart' show repoRoot;

class _Src implements ManifestSource {
  final String dir = '${repoRoot().path}/data/gamedownloader';
  @override
  List<String> shippedNames() => [for (final f in Directory(dir).listSync().whereType<File>()) f.uri.pathSegments.last];
  @override
  String? shipped(String name) => File('$dir/$name').readAsStringSync();
  @override
  String? own(String name) => null;
}

void main() {
  test('every listed game without an install offers Choose executable... and a way to get it, or says it has none', () {
    final c = shippedCatalog();
    final clients = loadManifests(_Src(), 'windows');
    final out = StringBuffer('game\tkey\tsteam\tsecond\turl\n');
    final none = <String>[];
    for (final d in c.games.where(isListedGame)) {
      final r = gameRequired(d.name, d, clients: clients);
      expect(r.addGame, 'Choose executable...');
      expect(r.lines.first, '${d.name} is not in your games yet.');
      if (r.second == null) none.add(d.key);
      if (r.secondUrl != null) expect(webPageRx.hasMatch(r.secondUrl!), isTrue, reason: r.secondUrl);
      out.writeln('${d.name}\t${d.key}\t${d.steamApp}\t${r.second ?? '-'}\t${r.secondUrl ?? ''}');
    }
    final f = Platform.environment['GAME_REQUIRED'];
    if (f != null && f.isNotEmpty) File(f).writeAsStringSync(out.toString());
    // games with no free client, no download page and no Steam app: only Choose executable...
    expect(none.length, lessThan(c.games.length));
  });
}
