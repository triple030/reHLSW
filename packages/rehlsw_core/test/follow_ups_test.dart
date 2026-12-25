// 02 rule 11, 04 F7 (recheck) and F9 (player lists): the follow ups of a list pass, on the wire with fakes.
import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock;
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, ff4;
import 'uncovered_paths_test.dart' as up;

/// An A2S_INFO answer with a version and the game port (extra data): never rechecked.
List<int> infoEdf(String name, String map, int players, int max) =>
    [...up.a2sInfo(name, map, players, max), ...utf8.encode('1.1.2.7\x00'), 0x80, 0x87, 0x69];

List<int> _playerReq(List<int> c) => [...ff4, 0x55, ...c];

/// A GoldSrc server: [infos] in turn (one per query), a player list of [listed] entries behind one challenge.
void server(Rig r, Endpoint e, List<List<int>> infos, {int listed = -1}) {
  final s = r.fake.udpServer(e.host, e.port)..onTurns([...ff4, 0x54], infos);
  if (listed >= 0) {
    s
      ..on(_playerReq(ff4), [
        [...ff4, 0x41, 9, 8, 7, 6]
      ])
      ..on(_playerReq([9, 8, 7, 6]), [up.players([for (var i = 0; i < listed; i++) ('p$i', i, 60.0)])]);
  }
}

List<int> _page(List<Endpoint> eps) => [
      ...ff4, 0x66, 0x0A,
      for (final e in eps) ...[...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF],
      0, 0, 0, 0, 0, 0,
    ];

int _infos(Rig r, Endpoint e) => r.wire.to(e).where((p) => p.bytes.length > 4 && p.bytes[4] == 0x54).length;
int _plays(Rig r, Endpoint e) => r.wire.to(e).where((p) => p.bytes.length > 4 && p.bytes[4] == 0x55).length;

/// A pass over [eps] and its follow ups, as a list pass runs them.
Future<List<ServerRecord>> pass(Rig r, GameDef d, List<Endpoint> eps) async =>
    listFollowUps(r.q, d, await probeList(r.q, d, eps), eps.length, r.env.mirrors);

void main() {
  const mirror = Endpoint('9.9.4.1', 27015), real = Endpoint('9.9.4.2', 27015), edf = Endpoint('9.9.4.3', 27015);
  const busy = Endpoint('9.9.4.5', 27015), padded = Endpoint('9.9.4.6', 27015);
  const few = Endpoint('9.9.4.7', 27015), silent = Endpoint('9.9.4.8', 27015);
  const timer = Endpoint('9.9.4.9', 27015);

  Rig world() {
    final r = Rig();
    server(r, mirror, [up.a2sInfo('Pro Public', 'de_dust2', 3, 20), up.a2sInfo('Zombie Land', 'cs_italy', 5, 20), up.a2sInfo('Surf City', 'surf_ski', 4, 20)]);
    // a real server with the time left in its name: its map changed after the pass answer (live respawn.romanii.ro)
    server(r, timer, [up.a2sInfo('(0:01) respawn', 'de_shortinferno', 3, 32), up.a2sInfo('(4:59) respawn', 'de_shortdust', 3, 32), up.a2sInfo('(4:58) respawn', 'de_shortdust', 3, 32)]);
    server(r, real, [up.a2sInfo('Old Build', 'de_nuke', 2, 20)]);
    server(r, edf, [infoEdf('New Build', 'de_inferno', 2, 20), infoEdf('Other', 'de_train', 2, 20)]);
    server(r, busy, [infoEdf('Busy Real', 'de_dust2', 18, 20)], listed: 16);
    server(r, padded, [infoEdf('Padded', 'de_dust2', 30, 32)], listed: 3);
    server(r, few, [infoEdf('Seven', 'de_dust2', 7, 20)], listed: 7);
    server(r, silent, [infoEdf('No List', 'de_dust2', 12, 20)]);
    return r;
  }

  final all = [mirror, real, edf, busy, padded, few, silent, timer];

  test('04 F7: a recheck 1.1 s after the pass marks the server that answers as others a mirror; a real old build stays (I2)', () async {
    final r = world();
    final d = r.game('Half-Life (Steam)');
    final rows = await r.clock.run(() => pass(r, d, all));
    expect(rows.length, all.length);
    expect(r.env.mirrors.mirrors(mirror.host, mirror.port), isTrue);
    expect(r.env.mirrors.mirrors(real.host, real.port), isFalse, reason: 'same name and map twice: real');
    expect(r.env.mirrors.mirrors(edf.host, edf.port), isFalse, reason: 'extra data: never rechecked');
    expect(r.env.mirrors.mirrors(timer.host, timer.port), isFalse, reason: 'F7b: one change after a whole pass proves nothing (I2)');
    // the packet budget: one more info query per server without extra data, a second only after a change
    expect(_infos(r, mirror), 3);
    expect(_infos(r, timer), 3);
    expect(_infos(r, real), 2);
    expect(_infos(r, edf), 1);
    final first = r.wire.to(real).first.at, second = r.wire.to(real).where((p) => p.bytes[4] == 0x54).last.at;
    expect(second - first, greaterThanOrEqualTo(1100));
    // the judge sees it with the notes of the session
    final items = [for (final f in rows) fakeItemOf(f)];
    final why = judgeFakes(items, mirrors: r.env.mirrors);
    expect([for (var i = 0; i < rows.length; i++) if (why[i] != null) rows[i].host], [mirror.host]);
    final t3 = r.wire.to(timer).where((p) => p.bytes[4] == 0x54).map((p) => p.at).toList();
    expect(t3[2] - t3[1], greaterThanOrEqualTo(1100), reason: 'the second recheck 1.1 s after the first');
    expect(why.whereType<String>().single, mirrorReason);
  });

  test('04 F9: claims of 8 or more get one player list; the count is kept, no server is hidden (I2); budget 2 packets each', () async {
    final r = world();
    final d = r.game('Half-Life (Steam)');
    final rows = await r.clock.run(() => pass(r, d, all));
    ServerRecord of(Endpoint e) => rows.firstWhere((f) => f.host == e.host);
    expect(of(busy).listed, 16);
    expect(of(padded).listed, 3);
    expect(playersNotBelievable(of(padded).players, of(padded).listed), isTrue);
    expect(playersNotBelievable(of(busy).players, of(busy).listed), isFalse);
    expect(of(few).listed, -1, reason: '7 players: not asked');
    expect(of(silent).listed, -1, reason: 'no list: nothing proven');
    expect(_plays(r, busy), 2, reason: 'challenge, then the list');
    expect(_plays(r, padded), 2);
    expect(_plays(r, few), 0);
    expect(_plays(r, silent), lessThanOrEqualTo(1), reason: 'a silent server is not asked again');
    expect(_plays(r, real), 0);
    // F9 is evidence only: the judge leaves every row of this list in
    final why = judgeFakes([for (final f in rows) fakeItemOf(f)]);
    expect(why.whereType<String>(), isEmpty);
  });

  test('02 rule 11: no follow up for a single server, and no player list outside GoldSrc and Source', () async {
    final r = world();
    final d = r.game('Half-Life (Steam)');
    await r.clock.run(() => pass(r, d, [mirror]));
    expect(_infos(r, mirror), 1);
    await r.clock.run(() => pass(r, d, [padded]));
    expect(_plays(r, padded), 0);
    final rows = [
      ServerRecord(name: 'Q', game: 'Quake 3 Arena', players: 20, max: 20, map: 'q3dm6', pingMs: 9, host: '9.9.5.1', port: 27960, noExtra: true),
      ServerRecord(name: 'Q2', game: 'Quake 3 Arena', players: 20, max: 20, map: 'q3dm7', pingMs: 9, host: '9.9.5.2', port: 27960),
    ];
    expect(playerClaims(r.q, r.game('Quake 3 Arena'), rows, 2), isEmpty);
    expect(recheckSet(rows, 1), isEmpty);
    expect(recheckSet([rows[0].copyWith(proto: 46), rows[0].copyWith(proto: 47)], 2).map((f) => f.proto), [47], reason: 'I8: WON answers are never rechecked');
    expect(playerClaims(r.q, d, [rows[0].copyWith(proto: 5)], 2), isEmpty, reason: 'protocol 1 to 6: not asked');
    expect(playerClaims(r.q, d, [rows[0].copyWith(proto: 48)], 2), [0]);
    // CS2, DayZ, and CS:Source share the A2S family but must NEVER trigger GoldSrc F9 A2S_PLAYER follow-ups.
    final cs2Row = const ServerRecord(name: 'CS2 Pub', game: 'Counter-Strike 2', players: 24, max: 32, map: 'de_mirage', pingMs: 20, host: '9.9.5.3', port: 27015, proto: 17, appId: 730);
    final dayzRow = const ServerRecord(name: 'DayZ Pub', game: 'DayZ', players: 60, max: 100, map: 'chernarusplus', pingMs: 25, host: '9.9.5.4', port: 2302, proto: 17, appId: 221100);
    final cssRow = const ServerRecord(name: 'CS:S Pub', game: 'Counter-Strike: Source', players: 20, max: 32, map: 'de_dust2', pingMs: 22, host: '9.9.5.5', port: 27015, proto: 17, appId: 240);
    expect(playerClaims(r.q, r.game('Counter-Strike 2'), [cs2Row, cs2Row.copyWith(proto: 0)], 2), isEmpty);
    expect(playerClaims(r.q, r.game('DayZ'), [dayzRow, dayzRow.copyWith(proto: 0)], 2), isEmpty);
    expect(playerClaims(r.q, r.game('Counter-Strike: Source'), [cssRow, cssRow.copyWith(proto: 0)], 2), isEmpty);
    final cs16Row = const ServerRecord(name: 'CS 1.6', game: 'Counter-Strike 1.6', players: 20, max: 32, map: 'de_dust2', pingMs: 18, host: '9.9.5.6', port: 27015, proto: 48, appId: 10);
    expect(playerClaims(r.q, r.game('Counter-Strike 1.6'), [cs16Row], 2), [0]);
  });

  test('02 rule 11: an Internet list (a community master) runs the follow ups over its answers', () async {
    final r = world();
    const m1 = Endpoint('198.51.100.1', 27010);
    for (final n in ['ms.cs16.net', 'master1.cs16.net', 'ms.gs4u.net']) {
      r.fake.names[n] = m1.host;
    }
    final s1 = r.fake.udpServer(m1.host, m1.port);
    for (final fl in valveFilters('valve:goldsrc')) {
      s1.on([0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00$fl\x00')], [_page(fl == r'\gamedir\cstrike' ? all : const [])]);
    }
    final d = r.game('Half-Life (Steam)');
    final res = await r.clock.run(() => InternetLists(r.env).list(d));
    expect(res.rows.length, all.length);
    // the pass ends before its follow ups: no recheck yet, the rows without list counts
    expect(r.env.mirrors.mirrors(mirror.host, mirror.port), isFalse);
    expect(_infos(r, mirror), 1);
    expect(res.rows.firstWhere((f) => f.host == padded.host).listed, -1);
    final later = await r.clock.run(() => res.later!);
    expect(later.length, all.length);
    expect(r.env.mirrors.mirrors(mirror.host, mirror.port), isTrue);
    expect(r.env.mirrors.mirrors(real.host, real.port), isFalse);
    expect(later.firstWhere((f) => f.host == padded.host).listed, 3);
    expect(_infos(r, edf), 1);
  });

  test('02 rule 11: a Quick refresh runs no follow ups (the old app asked each server alone there)', () async {
    final r = world();
    final d = r.game('Half-Life (Steam)');
    final rows = await r.clock.run(() => InternetLists(r.env).requery(d, all));
    expect(rows.length, all.length);
    await r.clock.run(() => r.clock.delay(5000));
    expect(_infos(r, mirror), 1);
    expect(_plays(r, padded), 0);
    expect(r.env.mirrors.mirrors(mirror.host, mirror.port), isFalse);
  });

  test('04 F7: the recheck asks at most 500 servers', () {
    final rows = [
      for (var i = 0; i < 700; i++)
        ServerRecord(name: 'S$i', game: 'Half-Life (Steam)', players: 0, max: 20, map: 'm', pingMs: 9, host: '9.9.6.${i % 250}', port: 27015 + i ~/ 250, noExtra: true, proto: 48),
    ];
    expect(recheckSet(rows, 700).length, recheckMax);
  });

  test('04 F7a: two changes must be in a row; an answer without a change or 3 minutes later counts from 0 (I2)', () async {
    final clock = FakeClock();
    final n = MirrorNotes(clock);
    // a timer in the name: each refresh changes the name, the map only at a map change
    n.note('9.9.8.1', 27015, '(1:00) Timer', 'de_a');
    await clock.run(() => clock.delay(60000));
    n.note('9.9.8.1', 27015, '(4:00) Timer', 'de_b');
    await clock.run(() => clock.delay(60000));
    n.note('9.9.8.1', 27015, '(3:00) Timer', 'de_b');
    await clock.run(() => clock.delay(60000));
    n.note('9.9.8.1', 27015, '(4:30) Timer', 'de_c');
    expect(n.mirrors('9.9.8.1', 27015), isFalse, reason: 'two map changes with a calm answer between: real');
    // two changes far apart
    n.note('9.9.8.2', 27015, 'A', 'm1');
    await clock.run(() => clock.delay(60000));
    n.note('9.9.8.2', 27015, 'B', 'm2');
    await clock.run(() => clock.delay(200000));
    n.note('9.9.8.2', 27015, 'C', 'm3');
    expect(n.mirrors('9.9.8.2', 27015), isFalse, reason: 'the second change came after 3 minutes');
    // a faker: every answer another server
    for (final (a, b) in [('X', 'x1'), ('Y', 'y1'), ('Z', 'z1')]) {
      n.note('9.9.8.3', 27015, a, b);
      await clock.run(() => clock.delay(1000));
    }
    expect(n.mirrors('9.9.8.3', 27015), isTrue);
  });

  test('reHLDSWON detection via details description, sv_rehldswon rules follow-up (per-IP paced), and Server info', () async {
    List<int> wonDetails(String name, String map, String folder, String desc, int proto) => [
          ...ff4,
          0x6D,
          ...utf8.encode('127.0.0.1:27015\x00$name\x00$map\x00$folder\x00$desc\x00'),
          2, 16, proto, 0x64, 0x6C, 0, 0,
        ];
    List<int> rulesPkt(Map<String, String> kv) {
      final out = <int>[...ff4, 0x45, kv.length & 0xFF, (kv.length >> 8) & 0xFF];
      kv.forEach((k, v) {
        out.addAll(utf8.encode('$k\x00$v\x00'));
      });
      return out;
    }

    final r = Rig();
    final d = r.game('Half-Life (WON)');
    const epDesc = Endpoint('9.9.10.1', 27015);
    const epRule1 = Endpoint('9.9.10.2', 27015);
    const epRule2 = Endpoint('9.9.10.2', 27016);
    const epPlain = Endpoint('9.9.10.3', 27015);

    r.fake.udpServer(epDesc.host, epDesc.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Default reHLDSWON', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 46)]);
    r.fake.udpServer(epRule1.host, epRule1.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Custom Desc WON 1', 'awp_dust', 'cstrike', 'CounterStrike', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [rulesPkt({'sv_rehldswon': '1.1 (143e6ae)', 'mp_timelimit': '20'})]);
    r.fake.udpServer(epRule2.host, epRule2.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Custom Desc Beta', 'gg_deagle5', 'cstrk61', 'CounterStrike', 40)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [rulesPkt({'sv_rehldswon': '1.1 (143e6ae)'})]);
    r.fake.udpServer(epPlain.host, epPlain.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Vanilla HLDS', 'cs_italy', 'cstrike', 'CounterStrike', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [rulesPkt({'mp_timelimit': '30'})]);

    final eps = [epDesc, epRule1, epRule2, epPlain];
    final rows = await r.clock.run(() => pass(r, d, eps));
    ServerRecord of(Endpoint e) => rows.firstWhere((f) => f.host == e.host && f.port == e.port);

    // 1. Default sv_won_gamedesc detected immediately, not leaked into Mode
    expect(of(epDesc).version, '1.1.1.0 (reHLDSWON) (P46)');
    expect(of(epDesc).mode, isEmpty);
    // 2. Custom sv_won_gamedesc detected via sv_rehldswon rules follow-up
    expect(of(epRule1).version, '1.1.1.0 (reHLDSWON) (P46)');
    expect(of(epRule2).version, '1.0.1.6 (reHLDSWON) (P40)');
    // 3. Vanilla HLDS stays plain
    expect(of(epPlain).version, '1.1.1.0 (P46)');
    // 4. Per-IP pacing on 9.9.10.2 respected (>= 400ms between rules probes on same IP)
    final r1At = r.wire.to(epRule1).where((p) => utf8.decode(p.bytes.sublist(4), allowMalformed: true).startsWith('rules')).single.at;
    final r2At = r.wire.to(epRule2).where((p) => utf8.decode(p.bytes.sublist(4), allowMalformed: true).startsWith('rules')).single.at;
    expect((r2At - r1At).abs(), greaterThanOrEqualTo(rehldsWonPerIpGapMs));
    // 5. Server info detailLines shows reHLDSWON server engine in Version and not in AddOns
    final live = await r.clock.run(() => r.q.live(d, epRule1.host, epRule1.port));
    final liveLines = detailLines(r.env.catalog, d, live);
    expect(liveLines.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.1 (143e6ae), 1.1.1.0 (Linux, Dedicated, Protocol 46)');
    expect(liveLines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');
    // 6. Crossplay server (A2S_INFO P48 + details P46 + sv_rehldswon): shows server engine + WON/Steam P48 + P46 in Server info
    final steamDef = r.game('Half-Life (Steam)');
    const epCross = Endpoint('9.9.10.4', 27015);
    r.fake.udpServer(epCross.host, epCross.port)
      ..on(up.infoReq, [up.a2sInfo('Crossplay CS', 'de_dust2', 4, 20)])
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Crossplay CS', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [rulesPkt({'sv_rehldswon': '1.1 (143e6ae)', 'sv_version': '1.1.2.7/Stdio,48,4623'})]);
    final crossLive = await r.clock.run(() => r.q.live(steamDef, epCross.host, epCross.port));
    expect(crossLive.info?.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(crossLive.wonProto, 46);
    final crossLines = detailLines(r.env.catalog, steamDef, crossLive);
    expect(crossLines.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.1 (143e6ae), 1.1.2.7/Stdio (Linux, Dedicated, WON/Steam P48 + P46)');
    expect(crossLines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');
  });
}
