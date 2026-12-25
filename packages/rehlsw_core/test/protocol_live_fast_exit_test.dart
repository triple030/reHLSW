import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

const List<int> _ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
List<int> _l1(String s) => latin1.encode(s);

Uint8List _d3Reply(String cmd, Map<String, String> kv, {bool ex = false}) {
  final out = BytesBuilder();
  out.add([0xFF, 0xFF]);
  out.add(_l1('$cmd\x00'));
  if (ex) {
    out.add(List<int>.filled(8, 0));
  }
  // 4-byte challenge + 2-byte minor + 2-byte major
  out.add([0, 0, 0, 0, 1, 0, 3, 0]);
  kv.forEach((k, v) {
    out.add(_l1('$k\x00$v\x00'));
  });
  out.add([0, 0]);
  return out.takeBytes();
}

Uint8List _zanReply({required String name, required String map, required List<(String, int, int)> players}) {
  final out = BytesBuilder();
  out.addByte(0xFF); // uncoded
  out.add(le32(5660023));
  out.add(le32(1234)); // echoed time
  out.add(_l1('3.1 on Linux\x00'));
  // flags: name(0x1) | map(0x8) | maxclients(0x10) | pwads(0x40) | gametype(0x80) | iwad(0x200) | numplayers(0x80000) | playerdata(0x100000)
  out.add(le32(0x1 | 0x8 | 0x10 | 0x40 | 0x80 | 0x200 | 0x80000 | 0x100000));
  out.add(_l1('$name\x00'));
  out.add(_l1('$map\x00'));
  out.addByte(16);
  out.addByte(1); // 1 pwad
  out.add(_l1('skulltag_actors.pk3\x00'));
  out.add([3, 0, 0]); // Deathmatch (non-team)
  out.add(_l1('doom2.wad\x00'));
  out.addByte(players.length);
  for (final (pname, score, ping) in players) {
    out.add(_l1('$pname\x00'));
    out.add([score & 0xFF, (score >> 8) & 0xFF]);
    out.add([ping & 0xFF, (ping >> 8) & 0xFF]);
    out.add([0, 0, 5]); // spec=0, bot=0, minutes=5
  }
  return out.takeBytes();
}

void main() {
  test('q3 live exits immediately on statusResponse and getinfo infoResponse', () async {
    final r = Rig(replyDelayMs: 20);
    final d = r.game('Quake 3 Arena');

    const ep1 = Endpoint('198.51.100.51', 27960);
    r.fake.udpServer(ep1.host, ep1.port).onPrefix(
      [..._ff4, ..._l1('getstatus')],
      [
        [..._ff4, ..._l1('statusResponse\n\\sv_hostname\\Fast Q3\\mapname\\q3dm17\\sv_maxclients\\16\\protocol\\68\n10 25 "Alice"\n')],
      ],
    );
    final t0 = r.clock.nowMs();
    final res1 = await r.clock.run(() => r.q.live(d, ep1.host, ep1.port));
    expect(r.clock.nowMs() - t0, lessThan(100));
    expect(res1.info?.name, 'Fast Q3');
    expect(res1.players.map((p) => p.name), ['Alice']);

    const ep2 = Endpoint('198.51.100.52', 27960);
    final dInfo = d.copyWith(probe: 'getinfo');
    r.fake.udpServer(ep2.host, ep2.port).onPrefix(
      [..._ff4, ..._l1('getinfo')],
      [
        [..._ff4, ..._l1('infoResponse\n\\hostname\\Info Q3\\mapname\\q3dm6\\clients\\1\\sv_maxclients\\12\\protocol\\68')],
      ],
    );
    final t1 = r.clock.nowMs();
    final res2 = await r.clock.run(() => r.q.live(dInfo, ep2.host, ep2.port));
    expect(r.clock.nowMs() - t1, lessThan(100));
    expect(res2.info?.name, 'Info Q3');
  });

  test('q2 and qw live exit immediately without 400-500 ms quiet wait', () async {
    final r = Rig(replyDelayMs: 20);

    const q2Ep = Endpoint('198.51.100.53', 27910);
    r.fake.udpServer(q2Ep.host, q2Ep.port).onPrefix(
      [..._ff4, ..._l1('status')],
      [
        [..._ff4, ..._l1('print\n\\hostname\\Fast Q2\\mapname\\q2dm1\\maxclients\\16\\gamedir\\baseq2\n5 30 "Bob"\n')],
      ],
    );
    final t0 = r.clock.nowMs();
    final q2Res = await r.clock.run(() => r.q.live(r.game('Quake 2'), q2Ep.host, q2Ep.port));
    expect(r.clock.nowMs() - t0, lessThan(100));
    expect(q2Res.info?.name, 'Fast Q2');
    expect(q2Res.players.map((p) => p.name), ['Bob']);

    const qwEp = Endpoint('198.51.100.54', 27500);
    r.fake.udpServer(qwEp.host, qwEp.port).onPrefix(
      [..._ff4, ..._l1('status 23')],
      [
        [..._ff4, 0x6E, ..._l1('\\hostname\\Fast QW\\map\\dm4\\maxclients\\8\\*gamedir\\qw\n1 12 4 22 "Cara" "" 0 0\n')],
      ],
    );
    final t1 = r.clock.nowMs();
    final qwRes = await r.clock.run(() => r.q.live(r.game('QuakeWorld'), qwEp.host, qwEp.port));
    expect(r.clock.nowMs() - t1, lessThan(100));
    expect(qwRes.info?.name, 'Fast QW');
    expect(qwRes.players.map((p) => p.name), ['Cara']);
  });

  test('d3 exits immediately on infoResponse and quakewars waits for infoExResponse', () async {
    final r = Rig(replyDelayMs: 20);

    const d3Ep = Endpoint('198.51.100.55', 27666);
    r.fake.udpServer(d3Ep.host, d3Ep.port).onPrefix(
      [0xFF, 0xFF, ..._l1('getInfo\x00')],
      [_d3Reply('infoResponse', {'si_name': 'Fast D3', 'si_map': 'd3dm1', 'si_maxPlayers': '8', 'si_version': 'DOOM 1.3.1'})],
    );
    final t0 = r.clock.nowMs();
    final d3Res = await r.clock.run(() => r.q.live(r.game('Doom 3'), d3Ep.host, d3Ep.port));
    expect(r.clock.nowMs() - t0, lessThan(100));
    expect(d3Res.info?.name, 'Fast D3');

    const qwEp = Endpoint('198.51.100.56', 27733);
    r.fake.udpServer(qwEp.host, qwEp.port)
      ..onPrefix(
        [0xFF, 0xFF, ..._l1('getInfo\x00')],
        [_d3Reply('infoResponse', {'si_name': 'Basic QW', 'si_map': 'valley', 'si_maxPlayers': '16', 'si_version': 'ETQW 1.5'})],
      )
      ..onPrefix(
        [0xFF, 0xFF, ..._l1('getInfoEx\x00')],
        [_d3Reply('infoExResponse', {'si_name': 'Extended QW', 'si_map': 'valley', 'si_maxPlayers': '24', 'si_version': 'ETQW 1.5'}, ex: true)],
      );
    final t1 = r.clock.nowMs();
    final qwRes = await r.clock.run(() => r.q.live(Rig.catalog.byKey('quakewars')!, qwEp.host, qwEp.port));
    expect(r.clock.nowMs() - t1, lessThan(100));
    expect(qwRes.info?.name, 'Extended QW');
    expect(qwRes.info?.max, 24);
  });

  test('gs1 exits fast on \\final\\ without truncating multi-packet out-of-order info and players', () async {
    final r = Rig(replyDelayMs: 20);
    final d = r.game('Unreal Tournament');
    const ep = Endpoint('198.51.100.57', 7778);

    // Out-of-order multi-packet responses: fragment 2 with \final\ arrives before fragment 1,
    // and players arrive in 3 fragments out of order (3\final\, 1, 2).
    r.fake.udpServer(ep.host, ep.port)
      ..onPrefix(
        _l1('\\basic\\\\info'),
        [
          _l1(r'\timelimit\20\fraglimit\30\queryid\1.2\final\'),
          _l1(r'\hostname\Fast UT99\hostport\7777\mapname\DM-Deck16][\numplayers\3\maxplayers\16\gametype\DeathMatchPlus\gamever\469\queryid\1.1'),
        ],
      )
      ..onPrefix(
        _l1('\\players\\'),
        [
          _l1(r'\player_2\Cara\frags_2\5\ping_2\50\queryid\2.3\final\'),
          _l1(r'\player_0\Alice\frags_0\12\ping_0\20\queryid\2.1'),
          _l1(r'\player_1\Bob\frags_1\8\ping_1\35\queryid\2.2'),
        ],
      );

    final t0 = r.clock.nowMs();
    final res = await r.clock.run(() => r.q.live(d, ep.host, 7777, queryPort: ep.port));
    final elapsed = r.clock.nowMs() - t0;

    expect(elapsed, lessThan(120), reason: 'should exit as soon as both multi-packet \\final\\ answers complete');
    expect(res.info?.name, 'Fast UT99');
    expect(res.rule('timelimit'), '20');
    expect(res.rule('fraglimit'), '30');
    expect(res.players.map((p) => p.name), ['Alice', 'Bob', 'Cara']);
  });

  test('zandronum exits immediately on valid decoded reply', () async {
    final r = Rig(replyDelayMs: 20);
    final d = r.game('Zandronum');
    const ep = Endpoint('198.51.100.58', 10666);

    r.fake.udpServer(ep.host, ep.port).onPrefix(
      [0xFF, 0xC7, 0x00, 0x00, 0x00],
      [_zanReply(name: 'Fast Zan', map: 'MAP01', players: [('Doomguy', 15, 28)])],
    );

    final t0 = r.clock.nowMs();
    final res = await r.clock.run(() => r.q.live(d, ep.host, ep.port));
    expect(r.clock.nowMs() - t0, lessThan(100));
    expect(res.info?.name, 'Fast Zan');
    expect(res.players.map((p) => p.name), ['Doomguy']);
    expect(res.rule('pwads'), 'skulltag_actors.pk3');
  });

  test('gs3 challenge live exits fast on 0x09, reports true RTT ping, and honors CancelToken', () async {
    final r = Rig(replyDelayMs: 25);
    final d = Rig.catalog.byKey('battlefield2')!;
    const ep = Endpoint('198.51.100.59', 29900);
    final fam = Families().of(d)!;
    final chReply = <int>[0x09, 0x10, 0x20, 0x30, 0x40, ..._l1('123456\x00')];
    final followup = fam.challengeFor(Uint8List.fromList(chReply))!;
    final infoReply = <int>[
      0x00, 0x10, 0x20, 0x30, 0x40,
      ..._l1('hostname\x00BF2 Challenge Box\x00mapname\x00strike_at_karkand\x00numplayers\x004\x00maxplayers\x0064\x00\x00'),
    ];
    r.fake.udpServer(ep.host, ep.port)
      ..on(fam.lastProbes(d).first, [chReply])
      ..on(followup, [infoReply]);

    final t0 = r.clock.nowMs();
    final res = await r.clock.run(() => r.q.live(d, ep.host, 16567, queryPort: ep.port));
    final elapsed = r.clock.nowMs() - t0;

    expect(res.info?.name, 'BF2 Challenge Box');
    expect(res.info?.pingMs, 25, reason: 'ping must reflect challenged request RTT, not timeout + challenge delay');
    expect(elapsed, lessThan(2600), reason: 'challenge collect exits immediately on 0x09 instead of waiting 450 ms quiet');

    // Cancellation stops before sending gs3Challenge.
    final cancel = CancelToken();
    const ep2 = Endpoint('198.51.100.60', 29900);
    final silent = r.fake.udpServer(ep2.host, ep2.port);
    final t1 = r.clock.nowMs();
    final fut = r.q.live(d, ep2.host, 16567, queryPort: ep2.port, cancel: cancel);
    final cancelledRes = await r.clock.run(() async {
      await r.clock.delay(100);
      cancel.cancel();
      return fut;
    });
    expect(cancelledRes.info, isNull);
    expect(silent.requests().length, 1, reason: 'cancelled live query must not send follow-up challenge');
    expect(r.clock.nowMs() - t1, lessThan(2000));
  });
}
