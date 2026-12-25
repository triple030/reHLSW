// Deep link gate and master target edges the goldens left open (mutation checks: these mutations survived).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  test('16 X74, 07 J11: at most 6 links a minute; the 7th within the minute is dropped, after the minute one passes again', () async {
    var now = 0;
    final gate = DeepLinkGate(shippedCatalog(), () => now, resolve: (h) async => h);
    for (var i = 0; i < deepLinksPerMinute; i++) {
      final d = await gate.handle('rehlsw://join/203.0.113.${i + 1}:27015');
      expect(d.kind, isNot('dropped'), reason: 'link $i');
      gate.answered();
      now += 1000;
    }
    now = 30000;
    expect((await gate.handle('rehlsw://join/203.0.113.50:27015')).kind, 'dropped', reason: '30 s after the first: still the same minute');
    now = 61000;
    expect((await gate.handle('rehlsw://join/203.0.113.51:27015')).kind, isNot('dropped'));
  });

  test('16 X74: a link with a percent escape is refused (no decoding tricks)', () {
    expect(DeepLink.parse('rehlsw://join/203.0.113.1:27015'), isNotNull);
    expect(DeepLink.parse('rehlsw://join/203.0.113.1%3A27015'), isNull);
    expect(DeepLink.parse('rehlsw://join/%32%30%33.0.113.1:27015'), isNull);
  });

  test('03 rule 56: private ranges end exactly where they end (172.16/12, 100.64/10)', () {
    expect(targetOk('172.31.255.254', 27015), isFalse);
    expect(targetOk('172.32.0.1', 27015), isTrue);
    expect(targetOk('172.15.255.254', 27015), isTrue);
    expect(targetOk('100.127.255.254', 27015), isFalse);
    expect(targetOk('100.128.0.1', 27015), isTrue);
    expect(targetOk('100.63.255.254', 27015), isTrue);
    expect(targetOk('172.31.255.254', 27015, publicOnly: false), isTrue, reason: 'a LAN master may name them');
  });

  test('InternetLists deduplicates resolved (ip, port, arg) for won2 and dp masters before MasterGate', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final cat = shippedCatalog();

    // Two distinct dp hostnames resolving to the exact same IP:port and protocol arg.
    net.names['alias1.example.org'] = '198.51.100.90';
    net.names['alias2.example.org'] = '198.51.100.90';
    final dpResp = concatBytes([
      const [0xFF, 0xFF, 0xFF, 0xFF],
      latin1.encode(r'getserversResponse\'),
      const [9, 9, 9, 10, 0x6D, 0x38],
      latin1.encode(r'\EOT'),
      const [0, 0, 0],
    ]);
    final dpSrv = net.udpServer('198.51.100.90', 27950)..onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF], [dpResp]);
    net.udpServer('9.9.9.10', 27960).onPrefix(
      const [0xFF, 0xFF, 0xFF, 0xFF],
      [Uint8List.fromList([...const [0xFF, 0xFF, 0xFF, 0xFF], ...latin1.encode('statusResponse\n\\sv_hostname\\Q3 Box\\mapname\\q3dm17\\sv_maxclients\\16\\protocol\\68\n')])],
    );

    final q3 = cat.byKey('quake3')!.copyWith(onlineSource: 'dp:alias1.example.org/27950/68,alias2.example.org/27950/68');
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final t0 = clock.nowMs();
    final res = await clock.run(() => InternetLists(env).list(q3));
    expect(dpSrv.got.length, 1, reason: 'duplicate IP:port+proto alias must be deduplicated before MasterGate');
    expect(clock.nowMs() - t0, lessThan(4000), reason: 'no 5-second MasterGate stall for duplicate DNS alias');
    expect(res.rows.map((r) => r.name), ['Q3 Box'], reason: 'note=${res.note} sources=${res.sources}');
  });
}
