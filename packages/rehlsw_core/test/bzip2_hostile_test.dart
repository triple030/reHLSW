// 02 rule 27a: the bzip2 reader of compressed A2S answers against hostile streams. Every outcome is
// the bytes or a PacketError, every call under [maxMs], the block table never beyond the size the caller allows.
// Vectors from Python bz2 (fixtures/bzip2_hostile.json); FUZZ_N sets the random streams (default 20000).
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' show PacketError;
import 'package:rehlsw_core/src/common/bzip2.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show GoldsrcFamily, reassemble;
import 'package:test/test.dart';

final int n = int.tryParse(Platform.environment['FUZZ_N'] ?? '') ?? 20000;
const int maxMs = 250;

Uint8List hex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

/// Bits most significant first, as bzip2 writes them.
class _W {
  final List<int> out = [];
  int _acc = 0, _n = 0;
  void put(int v, int bits) {
    for (var i = bits - 1; i >= 0; i--) {
      _acc = (_acc << 1) | ((v >> i) & 1);
      if (++_n == 8) {
        out.add(_acc);
        _acc = 0;
        _n = 0;
      }
    }
  }

  Uint8List bytes() {
    final b = [...out];
    if (_n > 0) b.add(_acc << (8 - _n));
    return Uint8List.fromList(b);
  }
}

/// A block head up to the selectors: magic, CRC, not randomised, origin, the symbols a..p in use.
_W head({int level = 9, int groups = 2, int selectors = 1}) {
  final w = _W()
    ..put(0x425A68, 24)
    ..put(0x30 + level, 8)
    ..put(0x314159, 24)
    ..put(0x265359, 24)
    ..put(0, 32)
    ..put(0, 1)
    ..put(0, 24)
    ..put(0x4000, 16) // range 0x60..0x6F
    ..put(0x7FFF, 16)
    ..put(groups, 3)
    ..put(selectors, 15);
  return w;
}

/// One call, timed: the bytes or null (refused); anything else fails the test.
Uint8List? run(List<int> b, {int maxOut = 262144}) {
  final sw = Stopwatch()..start();
  try {
    return bunzip2(b, maxOut: maxOut);
  } on PacketError {
    return null;
  } finally {
    if (sw.elapsedMilliseconds > maxMs) fail('bunzip2 took ${sw.elapsedMilliseconds} ms (${b.length} bytes in)');
  }
}

String why(List<int> b, {int maxOut = 262144}) {
  try {
    bunzip2(b, maxOut: maxOut);
    return 'ok';
  } on PacketError catch (e) {
    return e.what;
  }
}

/// The split packets of a compressed Source answer: number 0 holds size and CRC before the bzip2 data.
List<Uint8List> packets(List<int> bz, int size, int crc, {int per = 1200, int id = -2147483000}) {
  final parts = <List<int>>[];
  final first = [...Uint8List(4)..buffer.asByteData().setInt32(0, size, Endian.little), ...Uint8List(4)..buffer.asByteData().setUint32(0, crc, Endian.little)];
  final body = [...first, ...bz];
  for (var i = 0; i < body.length; i += per) {
    parts.add(body.sublist(i, min(i + per, body.length)));
  }
  final idb = Uint8List(4)..buffer.asByteData().setInt32(0, id, Endian.little);
  return [
    for (var i = 0; i < parts.length; i++) Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, ...idb, parts.length, i, 0xE0, 0x04, ...parts[i]]),
  ];
}

void main() {
  final fx = jsonDecode(File('test/fixtures/bzip2_hostile.json').readAsStringSync()) as Map<String, dynamic>;
  final plain = [for (final p in fx['plain'] as List) p as Map<String, dynamic>];

  test('plain streams of Python bz2: every length, runs around the four byte border, two level 1 blocks', () {
    for (final p in plain) {
      final out = run(hex(p['in'] as String))!;
      expect(out.length, p['len']);
      expect(out.take(16).toList(), hex(p['outhead'] as String));
      expect(out.fold<int>(0, (a, b) => a + b) & 0xFFFFFFFF, p['outsum']);
    }
  });

  test('cut at every byte: refused, never a wrong length', () {
    for (final p in plain.take(5)) {
      final b = hex(p['in'] as String);
      for (var i = 0; i < b.length - 1; i += b.length > 3000 ? 13 : 1) {
        final out = run(Uint8List.sublistView(b, 0, i));
        // the end marker and stream CRC are not read: a cut inside them may still give the whole bytes
        if (out != null) expect(out.length, p['len'], reason: 'cut at $i of ${b.length}');
      }
    }
  });

  test('bombs: 900,000 zeros in one level 9 block stop at maxOut, fast', () {
    final bomb = hex(fx['bomb900k'] as String);
    expect(bomb.length, lessThan(64));
    expect(why(bomb), 'bzip2 too big');
    expect(why(bomb, maxOut: 100), isNot('ok'));
    expect(run(hex(fx['zeros262144'] as String))!.length, 262144);
    expect(why(hex(fx['zeros262145'] as String)), 'bzip2 too big');
  });

  test('the block table is cut by maxOut, not by the level (memory per answer)', () {
    final b = hex(fx['norun2000'] as String);
    expect(run(b)!.length, 2000);
    // 2,000 bytes without runs need 2,000 table entries; maxOut 1000 allows 1258
    expect(why(b, maxOut: 1000), 'bzip2 block size');
    expect(why(b, maxOut: 1999), 'bzip2 too big');
  });

  test('a declared level the block does not keep to is refused', () {
    // 150,000 bytes at level 1 are two blocks; a header that says level 1 for a level 9 block of 300 runs is too big
    final p = plain.firstWhere((p) => p['len'] == 20000);
    final b = Uint8List.fromList(hex(p['in'] as String));
    expect(run(b)!.length, 20000);
    b[3] = 0x30; // level 0
    expect(why(b), 'bzip2 level');
    b[3] = 0x3A;
    expect(why(b), 'bzip2 level');
  });

  test('a second stream after the end marker is not read', () {
    expect(utf8.decode(run(hex(fx['two'] as String))!), 'first');
  });

  test('selectors: a run of ones past the group count, 18,002 selectors of ones, a count of 0 or over 18,002', () {
    final w = head(groups: 6, selectors: 18002);
    for (var i = 0; i < 2000; i++) {
      w.put(0xFFFF, 16);
    }
    expect(why(w.bytes()), 'bzip2 selector');
    expect(why((head(selectors: 0)..put(0, 32)).bytes()), 'bzip2 selectors');
    expect(why((head(selectors: 32767)..put(0, 32)).bytes()), 'bzip2 selectors');
    expect(why((head(groups: 1)..put(0, 32)).bytes()), 'bzip2 groups');
    expect(why((head(groups: 7)..put(0, 32)).bytes()), 'bzip2 groups');
  });

  test('code lengths: up and down forever until the data ends, over 20, under 1', () {
    // 357 KB of "+1 -1" pairs: the most an A2S answer of 255 packets can carry
    final w = head(selectors: 1)
      ..put(0, 1)
      ..put(5, 5);
    for (var i = 0; i < 357000; i++) {
      w.put(0xBB, 8); // 10 11 10 11
    }
    expect(why(w.bytes()), 'bzip2 end');
    final up = head(selectors: 1)
      ..put(0, 1)
      ..put(20, 5)
      ..put(2, 2); // 10: one up
    expect(why((up..put(0, 32)).bytes()), 'bzip2 code length');
    final zero = head(selectors: 1)
      ..put(0, 1)
      ..put(0, 5);
    expect(why((zero..put(0, 32)).bytes()), 'bzip2 code length');
  });

  test('Huffman tables that are no prefix code (all length 1, all length 20) give no symbol beyond the alphabet', () {
    for (final len in [1, 2, 20]) {
      final w = head(selectors: 3)..put(0, 3); // selectors 0 0 0
      for (var g = 0; g < 2; g++) {
        w.put(len, 5);
        for (var s = 0; s < 18; s++) {
          w.put(0, 1);
        }
      }
      for (var i = 0; i < 400; i++) {
        w.put(0x5A, 8);
      }
      final r = why(w.bytes());
      expect(r, isNot('ok'));
    }
  });

  test('the slowest stream an answer can carry: a full block table of random symbols (330 KB in), refused fast', () {
    // every byte in use; symbols 0..253 8 bits, 254..257 9 bits (a whole prefix code); random MTF symbols, no end
    final w = _W()
      ..put(0x425A68, 24)
      ..put(0x39, 8)
      ..put(0x314159, 24)
      ..put(0x265359, 24)
      ..put(0, 32)
      ..put(0, 1)
      ..put(0, 24)
      ..put(0xFFFF, 16);
    for (var i = 0; i < 16; i++) {
      w.put(0xFFFF, 16);
    }
    w
      ..put(2, 3)
      ..put(6600, 15);
    for (var i = 0; i < 6600; i++) {
      w.put(0, 1);
    }
    for (var g = 0; g < 2; g++) {
      w.put(8, 5);
      for (var s = 0; s < 258; s++) {
        if (s >= 254) w.put(2, 2);
        w.put(0, 1);
      }
    }
    final rnd = Random(9);
    for (var i = 0; i < 330000; i++) {
      w.put(2 + rnd.nextInt(252), 8);
    }
    final b = w.bytes();
    expect(b.length, lessThan(255 * 1400));
    for (var k = 0; k < 3; k++) {
      final sw = Stopwatch()..start();
      expect(why(b), 'bzip2 block size');
      expect(sw.elapsedMilliseconds, lessThan(maxMs));
    }
  });

  test('changed bytes and bits of every vector: bytes or refused, never slow', () {
    final rnd = Random(5);
    for (final p in plain.take(5)) {
      final b = hex(p['in'] as String);
      for (var i = 4; i < b.length; i += b.length > 3000 ? 11 : 1) {
        for (final bit in [0x01, 0x10, 0x80]) {
          final c = Uint8List.fromList(b)..[i] ^= bit;
          final out = run(c, maxOut: 1 + rnd.nextInt(262144));
          if (out != null) expect(out.length, lessThanOrEqualTo(262144));
        }
      }
    }
  });

  test('random streams (FUZZ_N): bytes or refused, never another error, never slow', () {
    final rnd = Random(27);
    final seeds = [for (final p in plain) hex(p['in'] as String), hex(fx['bomb900k'] as String), hex(fx['norun2000'] as String)];
    var worst = 0;
    for (var i = 0; i < n; i++) {
      final s = seeds[rnd.nextInt(seeds.length)];
      final Uint8List b;
      switch (rnd.nextInt(4)) {
        case 0:
          b = Uint8List.fromList([0x42, 0x5A, 0x68, 0x31 + rnd.nextInt(9), ...List.generate(rnd.nextInt(3000), (_) => rnd.nextInt(256))]);
        case 1:
          b = Uint8List.fromList(s.sublist(0, min(s.length, 10 + rnd.nextInt(60))) + List.generate(rnd.nextInt(2000), (_) => rnd.nextInt(256)));
        case 2:
          b = Uint8List.fromList(s);
          for (var k = 0; k < 1 + rnd.nextInt(6); k++) {
            b[4 + rnd.nextInt(b.length - 4)] = rnd.nextInt(256);
          }
        default:
          b = Uint8List.fromList([...s.take(4 + rnd.nextInt(s.length - 3)), ...seeds[rnd.nextInt(seeds.length)].skip(4)]);
      }
      final sw = Stopwatch()..start();
      final out = run(b, maxOut: 1 + rnd.nextInt(262144));
      if (sw.elapsedMilliseconds > worst) worst = sw.elapsedMilliseconds;
      if (out != null) expect(out.length, lessThanOrEqualTo(262144));
    }
    print('bunzip2: $n streams, slowest $worst ms');
  });

  group('the compressed answer (reassemble)', () {
    final p = plain.firstWhere((p) => p['len'] == 4000);
    final bz = hex(p['in'] as String);
    final body = bunzip2(bz);
    final crc = crc32(body);

    test('right size and CRC: one answer', () {
      final r = reassemble(packets(bz, body.length, crc, per: 300));
      expect(r.single, body);
    });

    test('declared size against the real size, CRC lies, a missing or doubled part, an over big size: dropped', () {
      expect(reassemble(packets(bz, body.length - 1, crc)), isEmpty);
      expect(reassemble(packets(bz, body.length + 1, crc)), isEmpty);
      expect(reassemble(packets(bz, body.length, crc ^ 1)), isEmpty);
      expect(reassemble(packets(bz, 262145, crc)), isEmpty);
      expect(reassemble(packets(bz, 4, crc)), isEmpty);
      final ps = packets(bz, body.length, crc, per: 300);
      expect(reassemble(ps.sublist(1)), isEmpty);
      expect(reassemble([...ps.sublist(0, ps.length - 1), ps.first]), isEmpty);
    });

    test('a bomb in an answer that declares 262,144 bytes: refused at the size, fast', () {
      final bomb = hex(fx['bomb900k'] as String);
      final sw = Stopwatch()..start();
      expect(reassemble(packets(bomb, 262144, 0)), isEmpty);
      expect(sw.elapsedMilliseconds, lessThan(maxMs));
      final z = hex(fx['zeros262144'] as String);
      expect(reassemble(packets(z, 262144, crc32(Uint8List(262144)))).single.length, 262144);
    });

    test('255 parts of random bytes behind a bzip2 head: dropped, fast', () {
      final rnd = Random(3);
      final junk = [0x42, 0x5A, 0x68, 0x39, ...List.generate(255 * 1200 - 12, (_) => rnd.nextInt(256))];
      final ps = packets(junk, 262144, 0);
      expect(ps.length, 255);
      final sw = Stopwatch()..start();
      expect(reassemble(ps), isEmpty);
      expect(sw.elapsedMilliseconds, lessThan(maxMs));
    });

    test('cut packets of every length: dropped or the right answer', () {
      final ps = packets(bz, body.length, crc, per: 300);
      for (var k = 0; k < ps.length; k++) {
        for (var cut = 0; cut < ps[k].length; cut += 3) {
          final l = [...ps]..[k] = Uint8List.sublistView(ps[k], 0, cut);
          // a part cut under 10 bytes is no split part: it goes on as a plain packet
          for (final x in reassemble(l)) {
            if (x.length >= 10) expect(x, body);
          }
        }
      }
    });

    test('crc32 lookup table matches bitwise IEEE CRC-32 across test vectors and random buffers', () {
      int bitwiseCrc32(List<int> data) {
        var c = 0xFFFFFFFF;
        for (final x in data) {
          c ^= x;
          for (var k = 0; k < 8; k++) {
            c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
          }
        }
        return c ^ 0xFFFFFFFF;
      }

      expect(crc32(const <int>[]), 0x00000000);
      expect(crc32(utf8.encode('123456789')), 0xCBF43926);
      final rnd = Random(42);
      for (final len in const [1, 7, 64, 513, 4096]) {
        final buf = Uint8List.fromList(List<int>.generate(len, (_) => rnd.nextInt(256)));
        expect(crc32(buf), bitwiseCrc32(buf), reason: 'len=$len');
      }
    });

    test('bunzip2 enforces decode step budget on crafted inputs', () {
      final w = head(selectors: 1)
        ..put(0, 1)
        ..put(5, 5);
      for (var i = 0; i < 4000; i++) {
        w.put(0xBB, 8);
      }
      expect(() => bunzip2(w.bytes(), maxSteps: 1000), throwsA(isA<PacketError>().having((e) => e.what, 'what', 'bzip2 step limit')));
    });

    test('GoldsrcFamily.challengeFor rejects split-packet FE FF FF FF headers with byte 4 == 0x41', () {
      final fam = GoldsrcFamily();
      // Split packet whose split-ID low byte happens to be 0x41 must NOT trigger challenge retry.
      final splitPkt = Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, 0x41, 0x01, 0x02, 0x03, 0x02, 0x00, 0x00, 0x00]);
      expect(fam.challengeFor(splitPkt), isNull);
      // Real challenge packet (FF FF FF FF 41 <4-byte challenge>) still works.
      final realChal = Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, 0x41, 0x11, 0x22, 0x33, 0x44]);
      final req = fam.challengeFor(realChal);
      expect(req, isNotNull);
      expect(req!.sublist(req.length - 4), [0x11, 0x22, 0x33, 0x44]);
    });

    test('reassemble ignores duplicate fragment indices and out-of-range fragment indices', () {
      // GoldSrc uncompressed 2-part split packet: b[8] = (numb << 4) | total.
      final p0First = Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, 1, 0, 0, 0, 0x02, ...utf8.encode('FIRST')]);
      final p0Spoof = Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, 1, 0, 0, 0, 0x02, ...utf8.encode('SPOOF')]);
      final p1 = Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, 1, 0, 0, 0, 0x12, ...utf8.encode('SECOND')]);
      final outOfRange = Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, 1, 0, 0, 0, 0x22, ...utf8.encode('EXTRA')]);

      final joined = reassemble([p0First, p0Spoof, outOfRange, p1]);
      expect(joined, hasLength(1));
      expect(utf8.decode(joined.single), 'FIRSTSECOND');

      // Two duplicate numb=0 fragments without numb=1 must never complete.
      expect(reassemble([p0First, p0Spoof]), isEmpty);
    });
  });
}
