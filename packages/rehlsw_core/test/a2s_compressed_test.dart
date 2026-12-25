// 02 rule 27a: compressed A2S answers (bzip2, split id high bit). Live: 87 of 280 CS:S servers that answered
// A2S_RULES sent them (old engine "v34", no size field); the Cvars stayed empty. Packets recorded from two real servers.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/bzip2.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show reassemble, splitUnpacks;
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

Uint8List hex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

void main() {
  test('bunzip2 gives what Python bz2 packed', () {
    final v = (jsonDecode(File('test/fixtures/bzip2_vectors.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
    for (final e in v) {
      final want = hex(e['out'] as String);
      expect(bunzip2(hex(e['in'] as String), maxOut: want.length), want);
    }
  });

  test('bunzip2 stops at its bounds and on garbage', () {
    final v = (jsonDecode(File('test/fixtures/bzip2_vectors.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
    final big = hex(v[3]['in'] as String);
    expect(() => bunzip2(big, maxOut: 100), throwsA(isA<PacketError>()));
    expect(() => bunzip2(big.sublist(0, big.length ~/ 2)), throwsA(isA<PacketError>()));
    expect(() => bunzip2(Uint8List.fromList([0x42, 0x5A, 0x68, 0x39, ...List.filled(40, 0xFF)])), throwsA(isA<PacketError>()));
    for (var i = 4; i < big.length; i += 7) {
      final b = Uint8List.fromList(big)..[i] ^= 0x55;
      try {
        bunzip2(b, maxOut: 5000);
      } on PacketError {
        // refused: fine
      }
    }
  });

  final fx = (jsonDecode(File('test/fixtures/a2s_bzip2_rules.json').readAsStringSync()) as Map<String, dynamic>).cast<String, Map<String, dynamic>>();
  for (final MapEntry(key: host, value: f) in fx.entries) {
    test('recorded CS:S v34 rules of $host: joined and unpacked, every cvar', () {
      final joined = reassemble([for (final p in f['packets'] as List) hex(p as String)]);
      expect(joined.length, 1);
      final r = joined.single;
      expect(r[4], 0x45);
      final rules = <(String, String)>[];
      var p = 7;
      String cs() {
        final e = r.indexOf(0, p);
        final s = latin1.decode(r.sublist(p, e));
        p = e + 1;
        return s;
      }

      while (p < r.length) {
        rules.add((cs(), cs()));
      }
      expect(rules.length, f['rules']);
      expect([rules.first.$1, rules.first.$2], f['first']);
      expect([rules.last.$1, rules.last.$2], f['last']);
    });

    test('recorded CS:S v34 rules of $host through the detail', () async {
      final r = Rig();
      final pk = [for (final p in f['packets'] as List) hex(p as String)];
      const c = [1, 2, 3, 4];
      final ff = [0xFF, 0xFF, 0xFF, 0xFF];
      r.fake.udpServer(host, 27015)
        ..onPrefix([...ff, 0x54], [
          [...ff, 0x41, ...c]
        ])
        ..onPrefix([...ff, 0x55], [
          [...ff, 0x44, 0]
        ])
        ..onPrefix([...ff, 0x56, ...ff], [
          [...ff, 0x41, ...c]
        ])
        ..onPrefix([...ff, 0x56, ...c], pk);
      final l = await r.clock.run(() => r.q.live(Rig.catalog.byKey('cs_source')!, host, 27015));
      expect(l.rules.length, f['rules']);
      expect(l.rule('sv_password'), f['pw']);
    });
  }

  test('a compressed answer with a wrong CRC is dropped', () {
    final f = fx.values.first;
    final pk = [for (final p in f['packets'] as List) hex(p as String)];
    final bad = Uint8List.fromList(pk.first)..[14] ^= 1;
    expect(reassemble([bad, ...pk.skip(1)]), isEmpty);
  });

  test('duplicate fragments of the same compressed split id never re-run bzip2 decompression', () async {
    final f = fx.values.first;
    final pk = [for (final p in f['packets'] as List) hex(p as String)];
    // Corrupt CRC so _Joiner would keep waiting for more packets while receiving duplicates.
    final bad0 = Uint8List.fromList(pk.first)..[14] ^= 1;
    final flood = <Uint8List>[
      bad0,
      ...pk.skip(1),
      for (var i = 0; i < 40; i++) Uint8List.fromList(bad0),
    ];
    final r = Rig();
    const host = '203.0.113.77';
    r.fake.udpServer(host, 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], flood);
    final before = splitUnpacks;
    await r.clock.run(() => r.q.live(Rig.catalog.byKey('cs_source')!, host, 27015));
    // At most 1 unpack per collect pass (never 40+ per pass from duplicate fragments).
    expect(splitUnpacks - before, lessThanOrEqualTo(3));
  });
}
