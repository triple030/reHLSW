// 03 rule 20d: the IWAD a Doom server names decides Doom or Doom II; a server on another IWAD stays, its mod folder the
// IWAD, shown under its name. 274 live answers of the Zandronum and Odamex masters.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/doom_wads.dart';
import 'package:rehlsw_core/src/query/odamex.dart';
import 'package:rehlsw_core/src/query/zandronum.dart';
import 'package:test/test.dart';

void main() {
  final c = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  const from = Endpoint('203.0.113.10', 10666);

  ServerRecord? parse(String kind, Uint8List b) =>
      kind == 'zandronum' ? parseZan(c.byKey('zandronum')!, b, from, 20) : buildOdamex(c.byKey('odamex')!, [b], from, 20)?.info;

  test('every live answer: Doom or Doom II by its IWAD, another IWAD as a mod folder under the map rule game', () {
    final lines = File('${Directory.current.path}/test/fixtures/assign/doom-2026-12-02.jsonl').readAsLinesSync();
    expect(lines.length, greaterThan(250));
    final bad = <String>[];
    final doom = c.byKey('doom')!, doom2 = c.byKey('doom2')!;
    for (final l in lines) {
      final j = jsonDecode(l) as Map<String, Object?>;
      final f = parse(j['kind']! as String, base64Decode(j['packet']! as String));
      if (f == null) {
        bad.add('${j['kind']}: no record');
        continue;
      }
      final shown = shownGameName(c, f.game, f.map, iwad: f.raw?['iwad'] ?? '');
      if (shown != j['game'] || f.folder != j['folder']) {
        bad.add('${j['kind']} ${f.map} ${f.raw?['iwad']}: $shown "${f.folder}", want ${j['game']} "${j['folder']}"');
      }
      // the Internet lists of Doom and Doom II keep exactly their rows
      final inDoom = doomShape(doom, j['kind']! as String, [f]).length == 1;
      final inDoom2 = doomShape(doom2, j['kind']! as String, [f]).length == 1;
      if (inDoom != (j['game'] == 'Doom') || inDoom2 != (j['game'] == 'Doom II')) {
        bad.add('${f.map} ${f.raw?['iwad']}: Doom list $inDoom, Doom II list $inDoom2');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('a total conversion folder shows its name under Doom and Doom II', () {
    final t = JoinTemplates(c);
    for (final g in ['doom', 'doom2']) {
      final d = c.byKey(g);
      expect(t.modNameFor(d, 'megagame'), 'Mega Man 8-bit Deathmatch');
      expect(t.modNameFor(d, 'heretic'), 'Heretic');
      expect(t.modNameFor(d, 'hexen'), 'Hexen');
      expect(t.modNameFor(d, 'chex'), 'Chex Quest');
      expect(t.modNameFor(d, 'strife1'), 'Strife');
    }
  });

  test('an IWAD of another file type (live: chex3gzd-rc5.ipk3) counts by its name without the type', () {
    expect(doomKeyOfIwad('DOOM2.IPK3'), 'doom2');
    expect(doomKeyOfIwad('doom.iwad'), 'doom');
    expect(doomKeyOfIwad(r'C:\wads\freedoom2.pk3'), 'doom2');
    expect(doomConversionOf('chex3gzd-rc5.ipk3'), 'chex3gzd-rc5');
    expect(doomConversionOf('heretic.WAD'), 'heretic');
    expect(doomConversionOf('my.mod.pk7'), 'mymod');
    expect(doomConversionOf('doom2.ipk3'), '');
  });

  test('no IWAD told: the map rule', () {
    expect(shownGameName(c, 'Zandronum', 'E1M1'), 'Doom');
    expect(shownGameName(c, 'Zandronum', 'MAP01'), 'Doom II');
    expect(shownGameName(c, 'Odamex', 'E2M3', iwad: 'DOOM2.WAD'), 'Doom II');
    expect(shownGameName(c, 'Odamex', 'MAP01', iwad: 'doom.wad'), 'Doom');
    expect(shownGameName(c, 'Quake 3 Arena', 'MAP01', iwad: 'doom.wad'), 'Quake 3 Arena');
  });
}
