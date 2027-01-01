import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show a2sInfoRequest;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

List<int> _cstr(String s) => [...latin1.encode(s), 0];
List<int> _i32le(int v) => [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff];
List<int> _f32le(double v) => (ByteData(4)..setFloat32(0, v, Endian.little)).buffer.asUint8List();

List<int> _a2sInfo(String name, String map, int players, int max, {int proto = 48, int bots = 0}) => [
      0xff, 0xff, 0xff, 0xff, 0x49, proto,
      ..._cstr(name),
      ..._cstr(map),
      ..._cstr('cstrike'),
      ..._cstr('Counter-Strike'),
      10, 0,
      players, max, bots,
      0x64, 0x6c, 0, 1,
      ..._cstr('1.1.2.7/Stdio'),
    ];

List<int> _a2sPlayers(List<(String, int, double)> entries) => [
      0xff, 0xff, 0xff, 0xff, 0x44, entries.length,
      for (var i = 0; i < entries.length; i++) ...[
        i,
        ..._cstr(entries[i].$1),
        ..._i32le(entries[i].$2),
        ..._f32le(entries[i].$3),
      ],
    ];

List<int> _a2sRules(Map<String, String> kv) => [
      0xff, 0xff, 0xff, 0xff, 0x45, kv.length & 0xff, (kv.length >> 8) & 0xff,
      for (final e in kv.entries) ...[..._cstr(e.key), ..._cstr(e.value)],
    ];

final List<int> _playerReq = [0xff, 0xff, 0xff, 0xff, 0x55, 0xff, 0xff, 0xff, 0xff];
final List<int> _rulesReq = [0xff, 0xff, 0xff, 0xff, 0x56, 0xff, 0xff, 0xff, 0xff];

void main() {
  test('Pass A (P5): bans cross-IP roster clones with 0 extra packets and respects allowlist', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final store = MemoryTextStore()..files['banlist-allow.txt'] = '203.0.113.30:27015 whitelisted\n';
    final now = DateTime.utc(2026, 12, 14, 20, 0);
    final bans = BanList(store, now: () => now);
    final obs = ClientObserver(env, bans, wallNow: () => now);

    final roster = [
      for (var i = 0; i < 12; i++) PlayerEntry('RealNick_$i', 4 + i, 300 + i * 30),
    ];
    final info = const ObsInfo('Community Server', 'de_mirage', 12, 16, 0, 'd', 17);
    final snaps = [
      Seen('203.0.113.10', 27015, info, now, roster),
      Seen('203.0.113.20', 27015, info, now.add(const Duration(seconds: 2)), roster),
      Seen('203.0.113.30', 27015, info, now.add(const Duration(seconds: 3)), roster),
    ];

    var updated = 0;
    final res = await clock.run(() => obs.run(const [], playerSnaps: snaps, onUpdated: () => updated++));

    expect(net.sentTo, isEmpty, reason: 'P5 must reuse follow-up snapshots with zero extra packets');
    expect(res.clonesBanned, 1);
    expect(updated, 1);
    expect(bans.isBanned('203.0.113.10', 27015), isFalse, reason: 'Lowest address anchor is kept');
    expect(bans.isBanned('203.0.113.20', 27015), isTrue);
    expect(bans.why('203.0.113.20', 27015), cloneBan);
    expect(bans.isBanned('203.0.113.30', 27015), isFalse, reason: 'Allowlist entry must never be banned');
    expect(store.files['banlist.tsv'], contains('203.0.113.20\t27015'));
  });

  test('Pass B (P4): detects spoofed full farm ports scoped by game without whole-IP escalation', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final store = MemoryTextStore();
    final now = DateTime.utc(2026, 12, 14, 20, 0);
    final bans = BanList(store, now: () => now);
    final obs = ClientObserver(env, bans, wallNow: () => now, maxFarmPortsPerIp: 4);

    const ip = '198.51.100.5';
    final fakeRoster = [for (var i = 0; i < 12; i++) ('FakePlayer_$i', 15 + i, 900.0 + i * 20)];
    final rows = <ServerRecord>[];
    final steamPlayers = <String, int>{};

    for (var i = 0; i < 7; i++) {
      final port = 27015 + i;
      rows.add(ServerRecord(
        name: 'Farm #$i', game: 'Counter-Strike 1.6', players: 26, max: 32, map: 'de_dust2',
        pingMs: 25, host: ip, port: port, proto: 48,
      ));
      steamPlayers['$ip:$port'] = 0;
      net.udpServer(ip, port)
        ..on(a2sInfoRequest, [_a2sInfo('Farm #$i', 'de_dust2', 26, 32)])
        ..on(_playerReq, [_a2sPlayers(fakeRoster)]);
      // Rules intentionally unanswered (hidden rules + high-score/high-time fake roster -> P4 proof).
    }

    final res = await clock.run(() => obs.run(rows, game: 'counterstrike16', steamPlayers: steamPlayers));

    expect(res.farmPortsBanned, 4);
    expect(bans.isBanned(ip, 27015, game: 'counterstrike16'), isTrue);
    expect(bans.isBanned(ip, 27015, game: 'counterstrike2'), isFalse, reason: 'local bans stay scoped by game');
    expect(bans.isBanned(ip, 27099, game: 'counterstrike16'), isFalse,
        reason: 'farmBan must not auto-escalate into a whole-IP ban');
  });

  test('Pass C (P2/P3): proves rotating mirror and spares legitimate 32/32 server', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final store = MemoryTextStore();
    final now = DateTime.utc(2026, 12, 14, 20, 0);
    final bans = BanList(store, now: () => now);
    final obs = ClientObserver(env, bans, wallNow: () => now);

    const mirrorIp = '198.51.100.50';
    net.udpServer(mirrorIp, 27015).onTurns(a2sInfoRequest, [
      _a2sInfo('Rotated #1', 'de_map1', 31, 32),
      _a2sInfo('Rotated #2', 'de_map2', 31, 32),
      _a2sInfo('Rotated #3', 'de_map3', 31, 32),
    ]);

    const realIp = '198.51.100.60';
    net.udpServer(realIp, 27015)
      ..on(a2sInfoRequest, [_a2sInfo('Real Classic Dust2', 'de_dust2', 32, 32)])
      ..on(_rulesReq, [_a2sRules({'mp_timelimit': '25', 'sv_gravity': '800'})])
      ..on(_playerReq, [_a2sPlayers([('kestrel', 12, 420.0), ('mako', 8, 190.0)])]);

    final rows = [
      const ServerRecord(name: 'Rotated #0', game: 'Counter-Strike 1.6', players: 31, max: 32, map: 'de_dust2', pingMs: 20, host: mirrorIp, port: 27015, proto: 48),
      const ServerRecord(name: 'Real Classic Dust2', game: 'Counter-Strike 1.6', players: 32, max: 32, map: 'de_dust2', pingMs: 18, host: realIp, port: 27015, proto: 48),
    ];

    final res = await clock.run(() => obs.run(rows));

    expect(res.suspectsBanned, 1);
    expect(bans.isBanned(mirrorIp, 27015), isTrue);
    expect(bans.why(mirrorIp, 27015), mirrorBan);
    expect(bans.isBanned(realIp, 27015), isFalse);
  });

  test('Pass D (P6): proves jumping player clocks on mismatch server and supports prompt cancellation', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final store = MemoryTextStore();
    final wall = DateTime.utc(2026, 12, 14, 20, 0);
    DateTime wallNow() => wall.add(Duration(milliseconds: clock.nowMs()));
    final bans = BanList(store, now: wallNow);
    final obs = ClientObserver(env, bans, wallNow: wallNow, clockWaitMs: 25000);

    const ip = '198.51.100.77';
    final t0 = [
      const PlayerEntry('kestrel', 14, 1200),
      const PlayerEntry('mako', 12, 900),
      const PlayerEntry('velvet', 10, 600),
      const PlayerEntry('roamer', 8, 500),
      const PlayerEntry('flint', 6, 400),
      const PlayerEntry('sable', 4, 300),
    ];
    net.udpServer(ip, 27015)
      ..on(a2sInfoRequest, [_a2sInfo('Clock Faker', 'de_dust2', 28, 32)])
      ..onTurns(_playerReq, [
        _a2sPlayers([('kestrel', 14, 500.0), ('mako', 12, 2200.0), ('velvet', 10, 120.0), ('roamer', 8, 1900.0), ('flint', 6, 80.0), ('sable', 4, 1500.0)]),
        _a2sPlayers([('kestrel', 14, 1800.0), ('mako', 12, 300.0), ('velvet', 10, 2400.0), ('roamer', 8, 150.0), ('flint', 6, 1700.0), ('sable', 4, 90.0)]),
      ]);

    final snap0 = Seen(ip, 27015, const ObsInfo('Clock Faker', 'de_dust2', 28, 32, 0, 'd', 48), wallNow(), t0);
    final rows = [
      const ServerRecord(name: 'Clock Faker', game: 'Counter-Strike 1.6', players: 28, max: 32, map: 'de_dust2', pingMs: 22, host: ip, port: 27015, proto: 48),
    ];

    final res = await clock.run(() => obs.run(rows, playerSnaps: [snap0]));

    expect(res.clocksBanned, 1);
    expect(bans.isBanned(ip, 27015), isTrue);
    expect(bans.why(ip, 27015), clockBan);
  });

  test('Pass D (P6): seeds bounded clock checks for CS2 farm suspects without countGap and ignores Max Players sentinel', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final store = MemoryTextStore();
    final wall = DateTime.utc(2026, 12, 28, 3, 0);
    DateTime wallNow() => wall.add(Duration(milliseconds: clock.nowMs()));
    final bans = BanList(store, now: wallNow);
    final obs = ClientObserver(env, bans, wallNow: wallNow, clockWaitMs: 25000, maxClockChecks: 4);

    const farmIp = '198.51.100.162';
    const privacyIp = '198.51.100.190';
    final frozenRoster = [for (var i = 0; i < 12; i++) ('stoRM_$i', i, 8700.0 + i * 17)];
    final rows = <ServerRecord>[];
    for (var i = 0; i < 55; i++) {
      final p1 = 10000 + i;
      rows.add(ServerRecord(
        name: 'FB-CS.RU #$i',
        game: 'Counter-Strike 2',
        players: 12,
        max: 64,
        map: 'de_mirage',
        pingMs: i == 0 ? 25 : 0,
        host: farmIp,
        port: p1,
        proto: 17,
      ));
      final p2 = 20000 + i;
      rows.add(ServerRecord(
        name: 'Privacy Host #$i',
        game: 'Counter-Strike 2',
        players: 12,
        max: 20,
        map: 'de_mirage',
        pingMs: i == 0 ? 25 : 0,
        host: privacyIp,
        port: p2,
        proto: 17,
      ));
    }
    net.udpServer(farmIp, 10000)
      ..on(a2sInfoRequest, [_a2sInfo('FB-CS.RU #0', 'de_mirage', 12, 64, proto: 17)])
      ..on(_playerReq, [_a2sPlayers(frozenRoster)]);
    net.udpServer(privacyIp, 20000)
      ..on(a2sInfoRequest, [_a2sInfo('Privacy Host #0', 'de_mirage', 12, 20, proto: 17)])
      ..on(_playerReq, [_a2sPlayers([('Max Players', 20, 3692.0)])]);

    final res = await clock.run(() => obs.run(rows, game: 'counterstrike2'));
    expect(res.clocksBanned, 1);
    expect(bans.isBanned(farmIp, 10000, game: 'counterstrike2'), isTrue);
    expect(bans.isBanned(farmIp, 10000, game: 'counterstrike16'), isFalse);
    expect(bans.isBanned(privacyIp, 20000, game: 'counterstrike2'), isFalse,
        reason: 'Valve Max Players privacy sentinel must never be banned');
  });

  test('listFollowUps captures full Seen player entries for P5 without extra packets', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final q = Queries(env);
    final d = cat.byKey('counterstrike16')!;

    const ip = '198.51.100.91';
    net.udpServer(ip, 27015).on(_playerReq, [_a2sPlayers([('kestrel', 18, 840.0), ('mako', 11, 420.0)])]);

    final rows = [
      const ServerRecord(name: 'Server A', game: 'Counter-Strike 1.6', players: 12, max: 16, map: 'de_dust2', pingMs: 15, host: ip, port: 27015, proto: 48),
    ];
    final snaps = <Seen>[];
    final out = await clock.run(() => listFollowUps(q, d, rows, 5, env.mirrors, onPlayers: snaps.add));

    expect(out.single.listed, 2);
    expect(snaps, hasLength(1));
    expect(snaps.single.players.map((e) => e.name), ['kestrel', 'mako']);
    expect(net.sentTo.where((e) => e == const Endpoint(ip, 27015)), hasLength(1));
  });

  test('obsCloneGroups selects kept server canonically: lowest IP port density -> port 27015 -> lowest ping', () {
    final now = DateTime.utc(2026, 12, 23, 20, 0);
    final roster = [for (var i = 0; i < 12; i++) PlayerEntry('RealNick_$i', 4 + i, 300 + i * 30)];
    final info = const ObsInfo('Community Server', 'de_dust2', 12, 32, 0, 'd', 48);

    // Proxy farm on 5.1.1.1 (lower IP string, 2 ports on IP) mirrors real server on 185.1.1.1 (1 port on IP):
    // real 185.1.1.1 MUST be kept, not the alphabetically smaller 5.1.1.1 proxy!
    final densityGroups = obsCloneGroups([
      Seen('5.1.1.1', 27015, info, now, roster, pingMs: 10),
      Seen('5.1.1.1', 27016, info, now, const [], pingMs: 10),
      Seen('185.1.1.1', 27020, info, now, roster, pingMs: 40),
    ]);
    expect(densityGroups, hasLength(1));
    expect('${densityGroups.single.$1.host}:${densityGroups.single.$1.port}', '185.1.1.1:27020');
    expect(densityGroups.single.$2.map((s) => '${s.host}:${s.port}'), ['5.1.1.1:27015']);

    // Equal density (1 each): port 27015 wins over non-27015 even with higher IP string.
    final portGroups = obsCloneGroups([
      Seen('10.0.0.1', 27099, info, now, roster, pingMs: 12),
      Seen('200.0.0.1', 27015, info, now, roster, pingMs: 35),
    ]);
    expect('${portGroups.single.$1.host}:${portGroups.single.$1.port}', '200.0.0.1:27015');

    // Equal density + both port 27015: lowest positive ping wins over lower IP string.
    final pingGroups = obsCloneGroups([
      Seen('10.0.0.1', 27015, info, now, roster, pingMs: 120),
      Seen('200.0.0.1', 27015, info, now, roster, pingMs: 18),
    ]);
    expect('${pingGroups.single.$1.host}:${pingGroups.single.$1.port}', '200.0.0.1:27015');
  });
}
