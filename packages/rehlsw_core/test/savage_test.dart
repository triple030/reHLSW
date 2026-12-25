/// Hand cases of 02 rule 60a the golden data does not reach: the catalog entry and the bounds of the Savage reader.
library;

import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List answer(List<(String, String)> items, {bool nul = true}) => Uint8List.fromList([
      0x9E, 0x4C, 0x23, 0x00, 0x00, 0xCF, 0x0C, 1, 2, 3, 4, //
      for (final (k, v) in items) ...[0xFF, ...k.codeUnits, 0xFE, ...v.codeUnits],
      if (nul) 0,
    ]);

void main() {
  final cat = shippedCatalog();
  final d = cat.byKey('savage')!;
  const from = Endpoint('203.0.113.10', 11235);

  test('the catalog entry: family, LAN port, join template and icon', () {
    expect(d.name, 'Savage: The Battle for Newerth');
    expect(d.family, 'savage');
    expect(d.lanPorts, [11235]);
    expect(Queries(QueryEnv(catalog: cat, net: FakeNetwork(FakeClock()), clock: FakeClock())).probes(d).map(hexOf), ['9e4c230000ce01020304']);
  });

  test('bounds: 64 items, long keys skipped, values cut, players cut to max, packets over 2048 bytes refused', () {
    final fam = Families().of(d)!;
    final many = answer([('name', 'x'), for (var i = 0; i < 100; i++) ('k$i', 'v'), ('cnum', '9')]);
    final r = parseSafe(fam, d, many, from, 1)!;
    expect(r.raw!.length, 63);
    expect(r.players, 0);
    final odd = parseSafe(fam, d, answer([('name', '^yA ^900B'), ('${'k' * 33}', 'v'), ('notes', 'n' * 1500), ('cnum', '9'), ('cmax', '4')]), from, 1)!;
    expect(odd.name, 'A B');
    expect(odd.raw!.containsKey('k' * 33), isFalse);
    expect(odd.raw!['notes']!.length, lessThanOrEqualTo(300));
    expect(odd.players, 4);
    expect(parseSafe(fam, d, answer([('name', 'x'), ('notes', 'n' * 2100)]), from, 1), isNull);
    expect(parseSafe(fam, d, answer([('name', 'x')], nul: false), from, 1), isNull);
    expect(parseSafe(fam, d, Uint8List.fromList([0x9E, 0x4C, 0x23, 0, 0, 0xC9, 0x0C, 1, 2, 3, 4, 0]), from, 1), isNull);
  });
}
