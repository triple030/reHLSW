// Masters: follow ups of a stopped scan, the cache's time limit, the Web API row bound, the 333networks pings.
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, ff4;
import 'follow_ups_test.dart' show server;
import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'uncovered_paths_test.dart' as up;

List<int> _page(List<Endpoint> eps) => [
      ...ff4, 0x66, 0x0A,
      for (final e in eps) ...[...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF],
      0, 0, 0, 0, 0, 0,
    ];

void main() {
  final cat = shippedCatalog();

  test('02 rule 11: the follow ups of a stopped scan send nothing', () async {
    final r = Rig();
    const a = Endpoint('9.9.4.1', 27015), b = Endpoint('9.9.4.2', 27015);
    // answers without extra data: both would be rechecked 1.1 s after the pass
    server(r, a, [up.a2sInfo('Pro Public', 'de_dust2', 3, 20), up.a2sInfo('Zombie Land', 'cs_italy', 5, 20)]);
    server(r, b, [up.a2sInfo('Old Build', 'de_nuke', 2, 20)]);
    const m1 = Endpoint('198.51.100.1', 27010);
    for (final n in ['ms.cs16.net', 'master1.cs16.net', 'ms.gs4u.net']) {
      r.fake.names[n] = m1.host;
    }
    final s1 = r.fake.udpServer(m1.host, m1.port);
    for (final fl in valveFilters('valve:goldsrc')) {
      s1.on([0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00$fl\x00')], [_page(fl == r'\gamedir\cstrike' ? [a, b] : const [])]);
    }
    final d = r.game('Half-Life (Steam)');
    var stop = false;
    final res = await r.clock.run(() => InternetLists(r.env).list(d, cancelled: () => stop));
    expect(res.rows.length, 2);
    expect(res.later, isNotNull);
    stop = true;
    final before = r.wire.sent.length;
    final later = await r.clock.run(() => res.later!);
    expect(later.length, 2);
    expect(r.wire.sent.length, before, reason: 'the scan was stopped: no recheck goes out');
  });

  test('03 rule 55: a master answer leaves no 30 minute timer behind', () async {
    final clock = FakeClock();
    final cache = MasterCache(clock);
    final got = await clock.run(() => cache.list<int>('dp:master.example.org', () async => [1, 2]));
    expect(got, [1, 2]);
    expect(clock.pending, 0);
  });

  test('03 rule 46: a Web API fetch that reaches its row bound ends as a full list, no control request, no brake', () async {
    final clock = FakeClock();
    var calls = 0;
    final net = FakeNetwork(clock)
      ..webAll = (url, _) {
        final c = calls++;
        final rows = [
          for (var i = 0; i < 100; i++)
            '{"addr":"${11 + c}.1.${i >> 8}.${i & 255}:27015","gameport":27015,"name":"r","appid":730,"gamedir":"csgo","map":"m","players":1,"max_players":10}'
        ];
        return HttpAnswer(200, Uint8List.fromList(utf8.encode('{"response":{"servers":[${rows.join(',')}]}}')));
      };
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, maxRows: 50);
    final d = cat.byKey('counterstrike2')!;
    final got = await clock.run(() => api.fetch('0123456789abcdef0123456789abcdef', r'\appid\730', steamMaker(d)), limitMs: 24 * 3600000);
    expect(got, isNotNull);
    expect(got!.length, 50);
    expect(net.asked.where((u) => u.contains('&limit=1&')), isEmpty, reason: 'no control request');
    expect(api.brakeOn, isFalse);
    expect(api.lastStop, '');
    expect(clock.nowMs(), lessThan(30000), reason: 'no throttling pauses');
  });

  test('03 rule 27: the 333networks pings stop when the scan stops', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var stop = false;
    final list = [
      [
        for (var i = 1; i <= 3; i++) {'ip': '9.9.7.$i', 'hostport': 7777, 'queryport': 7778, 'hostname': 'S$i', 'mapname': 'DM-Deck16'},
      ],
      {'total': 3},
    ];
    net.webAll = (url, _) {
      stop = true;
      return HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode(list))));
    };
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final d = cat.games.firstWhere((g) => g.family == 'gs1');
    final rows = await clock.run(() => json333(env, d, 'ut', MasterRun(cancelled: () => stop)));
    expect(rows.length, 3);
    expect(net.sentTo, isEmpty, reason: 'no ping after the stop');
  });
}
