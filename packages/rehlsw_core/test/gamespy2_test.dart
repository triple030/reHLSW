// 03 rule 27h: GameSpy 2 lists (enctypeX), Halo PC and Halo Custom Edition on hosthpc.com.
// Fixtures: real answers (the 8 validate characters, then the answer as the master sent it).
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  (List<int>, Uint8List) fixture(String name) {
    final b = File('test/fixtures/masters/$name').readAsBytesSync();
    return (b.sublist(0, 8), Uint8List.sublistView(b, 8));
  }

  test('request bytes', () {
    expect(hexOf(gs2Request('halom', 'qaRehls1'.codeUnits)),
        '002300010300000000' '68616c6f6d00' '68616c6f6d00' '71615265686c7331' '000000000000');
  });

  test('Halo Custom Edition: 205 servers, Halo PC: 81', () {
    for (final (file, n, first) in [('gs2-halom.bin', 205, '102.129.137.87:2302'), ('gs2-halor.bin', 81, '77.177.187.221:2302')]) {
      final (v, raw) = fixture(file);
      final l = parseGs2List(enctypexDecode('e4Rd9J', v, raw)!)!;
      expect(l.length, n, reason: file);
      expect(l.toSet().length, n);
      expect('${l.first}', first);
    }
  });

  test('a wrong key or validate gives garbage, not a crash; cut and random answers are bounded', () {
    final (v, raw) = fixture('gs2-halom.bin');
    final bad = enctypexDecode('xxxxxx', v, raw);
    expect(() => parseGs2List(bad ?? Uint8List(0)), returnsNormally);
    final r = Random(5);
    for (var i = 0; i < 2000; i++) {
      final b = Uint8List.fromList(List.generate(r.nextInt(400), (_) => r.nextInt(256)));
      expect(() => parseGs2List(enctypexDecode('e4Rd9J', v, b) ?? b), returnsNormally);
    }
    for (var n = 0; n < raw.length; n += 37) {
      expect(() => parseGs2List(enctypexDecode('e4Rd9J', v, Uint8List.sublistView(raw, 0, n)) ?? Uint8List(0)), returnsNormally);
    }
  });

  test('the reader over TCP', () async {
    final (v, raw) = fixture('gs2-halor.bin');
    final clock = FakeClock();
    final net = FakeNetwork(clock)..names['hosthpc.com'] = '198.51.100.80';
    final s = FakeTcpServer(answer: (_) => raw);
    net.tcpServer('198.51.100.80', 28910, s);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final r = await clock.run(() => gamespy2Query(env, 'hosthpc.com', 28910, 'halor', 'e4Rd9J', validate: v));
    expect(r.answered, isTrue);
    expect(r.servers.length, 81);
    expect(hexOf(s.got.first), hexOf(gs2Request('halor', v)));
  });

  test('Halo and Halo Custom Edition list through gs2', () {
    expect(cat.byKey('halo')!.onlineSource, 'gs2:halor:e4Rd9J');
    expect(cat.byKey('haloce')!.onlineSource, 'gs2:halom:e4Rd9J');
    expect(cat.masterLists['gamespy2'], ['hosthpc.com/28910']);
  });
}
