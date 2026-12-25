// 03 rules 12 to 13b: odd and hostile dpmaster answers (endless, duplicates, EOT in addresses, IPv6 entries).
import 'dart:math';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
final head = [...ff4, ...'getserversResponse'.codeUnits];
List<int> v4(int a, int b, int c, int d, int port) => [0x5C, a, b, c, d, port >> 8, port & 0xFF];
List<int> v6(List<int> ip16, int port) => [0x2F, ...ip16, port >> 8, port & 0xFF];
final eot = [0x5C, ...'EOT'.codeUnits];
final eof = [0x5C, ...'EOF'.codeUnits];

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));

  Future<(List<Endpoint>, int)> run(List<List<int>> replies, {int gapMs = 5}) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, gapMs: gapMs);
    net.udpServer('198.51.100.70', 27950).onPrefix([...ff4, ...'getservers'.codeUnits], replies);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final t0 = clock.nowMs();
    final l = await clock.run(() => dpmasterList(env, '198.51.100.70:27950', '68'));
    return (l, clock.nowMs() - t0);
  }

  test('a master that never ends: the entry cap ends the read', () async {
    final r = Random(3);
    final pk = [
      for (var i = 0; i < 40; i++)
        [...head, for (var k = 0; k < 1000; k++) ...v4(1 + r.nextInt(200), r.nextInt(256), r.nextInt(256), 1 + r.nextInt(250), 27960), ...eot]
    ];
    final (l, _) = await run(pk);
    expect(l.length, udpMasterCap);
  });

  test('a master that drips a packet every 2 s: the 15 s total ends the read', () async {
    final pk = [for (var i = 0; i < 30; i++) [...head, ...v4(1, 2, 3, 4 + i, 27960), ...eot]];
    final (l, ms) = await run(pk, gapMs: 2000);
    expect(ms, lessThanOrEqualTo(udpTotalMs + 100));
    expect(l.length, inInclusiveRange(6, 8));
  });

  test('one packet with a bare EOT: done after the quiet gap, not later', () async {
    final (l, ms) = await run([
      [...head, ...v4(1, 2, 3, 4, 27960), ...eot]
    ]);
    expect(l.length, 1);
    expect(ms, lessThanOrEqualTo(udpQuietMs + 100));
  });

  test('packets out of order and twice: every server once in the list the program asks', () async {
    final a = [...head, ...v4(1, 2, 3, 4, 27960), ...v4(1, 2, 3, 5, 27960), ...eot];
    final b = [...head, ...v4(1, 2, 3, 6, 27960), ...eot];
    final (l, _) = await run([b, a, b, a]);
    expect(targets(l).map((e) => '$e').toSet(), {'1.2.3.4:27960', '1.2.3.5:27960', '1.2.3.6:27960'});
    expect(targets(l).length, 3);
  });

  test('an address starting E O T before a bare EOT is a server, the next packet is still read', () async {
    final (l, _) = await run([
      [...head, ...v4(69, 79, 84, 1, 27960), ...eot],
      [...head, ...v4(69, 79, 84, 2, 27961), ...eof],
    ]);
    expect(l.map((e) => '$e'), ['69.79.84.1:27960', '69.79.84.2:27961']);
  });

  test('EOT with three zero bytes in the first packet ends the list (dpmaster)', () async {
    final (l, ms) = await run([
      [...head, ...v4(1, 2, 3, 4, 27960), ...eot, 0, 0, 0],
      [...head, ...v4(1, 2, 3, 5, 27960), ...eot, 0, 0, 0],
    ]);
    expect(l.map((e) => '$e'), ['1.2.3.4:27960']);
    expect(ms, lessThan(100));
  });

  test('hex entries (Elite Force masters) across packets with a bare EOT', () async {
    String hx(String ip, int port) => [...ip.split('.').map(int.parse), port >> 8, port & 0xFF].map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    final (l, _) = await run([
      [...head, 0x5C, ...hx('1.2.3.4', 27960).codeUnits, ...eot],
      [...head, 0x5C, ...hx('1.2.3.5', 27961).codeUnits, ...eot],
    ]);
    expect(l.map((e) => '$e'), ['1.2.3.4:27960', '1.2.3.5:27961']);
  });

  test('an IPv6 entry (getserversExt style) is skipped whole: no address out of its bytes, the next entry intact', () {
    // the IPv6 bytes hold a backslash: read byte by byte it would give a made up IPv4 server
    final ip6 = [0x20, 0x01, 0x0D, 0xB8, 0x5C, 0x08, 0x08, 0x08, 0x08, 0x6D, 0x38, 0, 0, 0, 0, 1];
    final d = [...head, ...v6(ip6, 27960), ...v4(1, 2, 3, 4, 27960), ...eot, 0, 0, 0];
    final res = <Endpoint>[];
    expect(dpmasterTake(d, res), isFalse);
    expect(res.map((e) => '$e'), ['1.2.3.4:27960']);
  });

  test('random answers: entries never past the packet, at most one per 7 bytes', () {
    final r = Random(9);
    for (var i = 0; i < 20000; i++) {
      final body = [for (var k = 0; k < r.nextInt(200); k++) r.nextBool() ? 0x5C : r.nextInt(256)];
      final d = [...head, ...body];
      final res = <Endpoint>[];
      dpmasterTake(d, res);
      expect(res.length, lessThanOrEqualTo(body.length ~/ 7 + 1));
      for (final e in res) {
        expect(e.port, inInclusiveRange(0, 65535));
      }
    }
  });
}
