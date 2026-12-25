// 01 rules 39 to 41a, cross check: every recorded answer of a Quake 3 family game (real servers, cvar line
// only) is kept by its own game's list and by no other game's list; Quake 3 keeps the answers no rule knows.
// Fixtures: test/fixtures/q3answers/GAME.bin (4 byte length, then the packet).
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

List<Uint8List> packets(File f) {
  final b = f.readAsBytesSync();
  final out = <Uint8List>[];
  for (var o = 0; o + 4 <= b.length;) {
    final n = (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
    out.add(Uint8List.sublistView(b, o + 4, o + 4 + n));
    o += 4 + n;
  }
  return out;
}

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  final q3 = [for (final g in cat.games) if (g.family == 'q3' || g.family == 'nq') g];
  final fam = Families().byName('q3')!;
  final files = Directory('test/fixtures/q3answers').listSync().whereType<File>().where((f) => f.path.endsWith('.bin')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('fixtures cover the Quake 3 family games with a list', () {
    final have = {for (final f in files) f.uri.pathSegments.last.replaceAll('.bin', '')};
    final want = {for (final g in q3) if (g.onlineSource.isNotEmpty) g.key};
    expect(want.difference(have), isEmpty);
  });

  for (final file in files) {
    final key = file.uri.pathSegments.last.replaceAll('.bin', '');
    test('$key answers belong to $key only', () {
      final own = cat.byKey(key)!;
      final pk = packets(file);
      expect(pk, isNotEmpty);
      for (final p in pk) {
        final f = fam.parse(own, p, const Endpoint('198.51.100.1', 27960), 1);
        expect(f, isNotNull);
        final keepers = {for (final g in q3) if (listKeeps(cat, g, f!)) g.key};
        // rule 41a only adds: an answer no rule knows stays in the Quake 3 list too
        final want = {key, if (cat.byRules(f!.raw) == null) 'quake3'};
        expect(keepers, want, reason: '${f.raw}');
      }
    });
  }
}
