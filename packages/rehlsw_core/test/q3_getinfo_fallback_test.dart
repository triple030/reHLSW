// 02 rules 5a and 9: a Quake 3 server silent to getstatus is asked getinfo (the single probe and the bulk pass).
// The answer is a real one (a Call of Duty 4 X server that answers getinfo only).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
final info = [
  ...ff4,
  ...latin1.encode('infoResponse\n'
      r'\hw\1\ki\1\pswrd\0\shortversion\1.8\pure\1\gametype\koth\sv_maxclients\60\clients\33\mapname\mp_carentan'
      r'\hostname\CoD4X Downgradeserver\protocol\7\challenge\xxx'),
];

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  final cod4 = cat.byKey('callofduty4')!;

  test('single probe: getstatus twice, then getinfo; the info answer is the row', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('198.51.100.40', 28960)..onPrefix([...ff4, ...latin1.encode('getinfo')], [info]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final f = await clock.run(() => Queries(env).probeServer(cod4, '198.51.100.40', 28960));
    expect(s.requests(), [
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
      hexOf([...ff4, ...latin1.encode('getinfo xxx')]),
    ]);
    expect(f?.name, 'CoD4X Downgradeserver');
    expect(f?.players, 33);
    expect(f?.max, 60);
  });

  test('a silent server costs one getinfo more, then no row', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('198.51.100.41', 28960);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final f = await clock.run(() => Queries(env).probeServer(cod4, '198.51.100.41', 28960));
    expect(f, isNull);
    expect(s.requests().length, 3);
  });

  test('bulk pass: a third round sends getinfo to the still silent ones', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final status = [...ff4, ...latin1.encode('statusResponse\n\\gamename\\Call of Duty 4\\sv_hostname\\s\\protocol\\6\\sv_maxclients\\16\n')];
    final eps = <Endpoint>[];
    for (var i = 0; i < 70; i++) {
      final host = '198.51.100.${100 + i}';
      final s = net.udpServer(host, 28960);
      if (i < 3) {
        s.onPrefix([...ff4, ...latin1.encode('getinfo')], [info]);
      } else {
        s.onPrefix([...ff4, ...latin1.encode('getstatus')], [status]);
      }
      eps.add(Endpoint(host, 28960));
    }
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final rows = await clock.run(() => probeList(Queries(env), cod4, eps));
    expect(rows.length, 70);
    expect(rows.where((f) => f.name == 'CoD4X Downgradeserver').length, 3);
  });

  test('a51_page empty continuation statusResponse returns null in parse and retries getstatus once in live', () async {
    final q3 = cat.byKey('quake3')!;
    final page1 = [
      ...ff4,
      ...latin1.encode('statusResponse\n\\a51_page\\1 1 h 1\\a51x\\Fy7UZ4W\n'),
    ];
    final page0 = [
      ...ff4,
      ...latin1.encode(
        'statusResponse\n\\a51_page\\0 1 h\\sv_hostname\\*A51* FFA\\mapname\\q3dm8\\sv_maxclients\\64\\protocol\\68\\version\\Q3 1.32e\n'
        '14 25 "Alpha"\n10 30 "Bravo"\n',
      ),
    ];
    final spoofedInfo = [
      ...ff4,
      ...latin1.encode('infoResponse\n\\hostname\\A51|FFA\\mapname\\q3dm8\\clients\\63\\sv_maxclients\\64\\protocol\\68'),
    ];

    final fam = Families().of(q3)!;
    expect(fam.parse(q3, Uint8List.fromList(page1), const Endpoint('172.104.253.108', 20000), 25), isNull);

    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final srv = net.udpServer('172.104.253.108', 20000)
      ..onTurns([...ff4, ...latin1.encode('getstatus')], [page1, page0])
      ..onPrefix([...ff4, ...latin1.encode('getinfo')], [spoofedInfo]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final live = await clock.run(() => Queries(env).live(q3, '172.104.253.108', 20000));

    expect(srv.requests(), [
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
    ]);
    expect(live.info?.name, '*A51* FFA');
    expect(live.info?.map, 'q3dm8');
    expect(live.info?.max, 64);
    expect(live.info?.players, 2);
    expect(live.players.length, 2);

    // If the retry is also an empty continuation, do not accept empty metadata or fall back to spoofed getinfo.
    final clock2 = FakeClock();
    final net2 = FakeNetwork(clock2);
    final srv2 = net2.udpServer('172.104.253.108', 20001)
      ..onTurns([...ff4, ...latin1.encode('getstatus')], [page1, page1])
      ..onPrefix([...ff4, ...latin1.encode('getinfo')], [spoofedInfo]);
    final env2 = QueryEnv(catalog: cat, net: net2, clock: clock2);
    final live2 = await clock2.run(() => Queries(env2).live(q3, '172.104.253.108', 20001));

    expect(srv2.requests(), [
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
      hexOf([...ff4, ...latin1.encode('getstatus\n')]),
    ]);
    expect(live2.info, isNull);
  });

  test('live getstatus to getinfo fallback reports true getinfo RTT instead of initial timeout', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 30);
    net.udpServer('198.51.100.42', 28960).onPrefix([...ff4, ...latin1.encode('getinfo')], [info]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final live = await clock.run(() => Queries(env).live(cod4, '198.51.100.42', 28960));
    expect(live.info?.name, 'CoD4X Downgradeserver');
    expect(live.info?.pingMs, 30);
  });
}
