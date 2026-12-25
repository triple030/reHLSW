// 04 F7 (recheck) and F9 (player lists) through the app: the Servers model on CoreNet over a counting fake network.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'budget_test.dart' show BindingClock, run;
import 'support.dart';

const List<int> ff4 = [0xFF, 0xFF, 0xFF, 0xFF];

List<int> info(String name, String map, int players, int max, {bool extra = false}) => [
      ...ff4, 0x49, 48, ...utf8.encode('$name\x00$map\x00cstrike\x00Counter-Strike\x00'), 10, 0, players, max, 0, 0x64, 0x6C, 0, 0,
      if (extra) ...[...utf8.encode('1.1.2.7\x00'), 0x80, 0x87, 0x69],
    ];

List<int> playerList(int n) => [
      ...ff4, 0x44, n,
      for (var i = 0; i < n; i++) ...[i, ...utf8.encode('p$i\x00'), 0, 0, 0, 0, 0, 0, 0x70, 0x42],
    ];

void server(FakeNetwork net, Endpoint e, List<List<int>> infos, {int listed = -1}) {
  final s = net.udpServer(e.host, e.port)..onTurns([...ff4, 0x54], infos);
  if (listed >= 0) {
    s
      ..on([...ff4, 0x55, ...ff4], [
        [...ff4, 0x41, 9, 8, 7, 6]
      ])
      ..on([...ff4, 0x55, 9, 8, 7, 6], [playerList(listed)]);
  }
}

/// CoreNet whose master lists fixed addresses; the pass and its follow ups run as in InternetLists.list.
class ListNet extends CoreNet {
  ListNet(super.env, this.eps);
  final List<Endpoint> eps;
  @override
  Future<InternetResult> scan(GameDef d,
      {void Function(String)? status,
      ProbeProgress? progress,
      Set<String> off = const {},
      bool dropFakes = true,
      ListSink? listed,
      RowSink? found,
      SourcesSink? sources,
      bool Function()? cancelled}) async {
    listed?.call(pendingRows(d, eps));
    final rows = await probeList(queries, d, eps, progress: progress, found: found, cancelled: cancelled);
    // the follow ups start when the pass ends; the pass does not wait for them (02 rule 11)
    return InternetResult(rows, later: listFollowUps(queries, d, rows, eps.length, env.mirrors));
  }
}

const String hl = 'Half-Life (Steam)';
const Endpoint mirror = Endpoint('9.9.7.1', 27015), real = Endpoint('9.9.7.2', 27015), padded = Endpoint('9.9.7.3', 27015);
const Endpoint busy = Endpoint('9.9.7.4', 27015);

(ServersModel, CountingNetwork) rig(WidgetTester t) {
  final clock = BindingClock(t);
  final fake = FakeNetwork(clock);
  final wire = CountingNetwork(fake, clock);
  final env = QueryEnv(catalog: catalog, net: wire, clock: clock);
  server(fake, mirror, [
    for (final (n, m) in [('Pro Public', 'de_dust2'), ('Zombie Land', 'cs_italy'), ('Surf City', 'surf_ski'), ('Jail Break', 'jb_max')]) info(n, m, 3, 20),
  ]);
  server(fake, real, [info('Old Build', 'de_nuke', 2, 20)]);
  server(fake, padded, [info('Padded', 'de_dust2', 30, 32, extra: true)], listed: 3);
  server(fake, busy, [info('Busy Real', 'de_dust2', 18, 20, extra: true)], listed: 16);
  final m = ServersModel(
      catalog: catalog,
      net: ListNet(env, [mirror, real, padded, busy]),
      settings: plat.Settings()
        ..setBool('srv.hideDead', false)
        ..setBool('srv.hideFake', true),
      fs: plat.MemFs(),
      userDir: '/user',
      now: () => t.binding.clock.now());
  return (m, wire);
}

void main() {
  testWidgets('04 F7: a server that answers as others is hidden as a mirror after the scan; the real old build stays (I2)', (t) async {
    final (m, wire) = rig(t);
    m.chooseGame(hl);
    await run(t, 12);
    final g = m.internetList!;
    String? why(Endpoint e) => g.rows.firstWhere((r) => r.rec.host == e.host).fake;
    expect(why(mirror), mirrorReason);
    expect(why(padded), 'claims 30 players, player list has 3');
    expect(why(real), isNull);
    expect(why(busy), isNull);
    expect([for (final r in m.view) r.rec.host], isNot(contains(mirror.host)));
    expect([for (final r in m.view) r.rec.host], isNot(contains(padded.host)));
    expect([for (final r in m.view) r.rec.host], containsAll([real.host, busy.host]));
    expect(m.counts.$2, 2, reason: '"(2 fakes hidden)"');
    // budget: the recheck is one more info query for the two without extra data only
    int infos(Endpoint e) => wire.to(e).where((p) => p.bytes.length > 4 && p.bytes[4] == 0x54).length;
    expect(infos(real), 2);
    expect(infos(padded), 1);
  });

  testWidgets('02 rule 11: Scanning ends before the follow ups; the mirror goes when they end', (t) async {
    final (m, wire) = rig(t);
    m.chooseGame(hl);
    // the pass: 4 answers within the first second; the recheck waits 1.1 s after it
    for (var i = 0; i < 40 && (m.internetList?.scanning ?? true); i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    final g = m.internetList!;
    expect(g.scanning, isFalse);
    int infos(Endpoint e) => wire.to(e).where((p) => p.bytes.length > 4 && p.bytes[4] == 0x54).length;
    expect(infos(real), 1, reason: 'no recheck yet');
    expect(g.rows.firstWhere((r) => r.rec.host == mirror.host).fake, isNull);
    await run(t, 12);
    expect(infos(real), 2);
    expect(g.rows.firstWhere((r) => r.rec.host == mirror.host).fake, mirrorReason);
    expect(g.rows.firstWhere((r) => r.rec.host == padded.host).rec.listed, 3);
  });

  testWidgets('04 F9: the player list count reaches the row after a scan; padded servers are hidden; a Quick refresh asks no list', (t) async {
    final (m, wire) = rig(t);
    m.chooseGame(hl);
    await run(t, 12);
    ListRow row(Endpoint e) => m.internetList!.rows.firstWhere((r) => r.rec.host == e.host);
    expect(row(padded).rec.listed, 3);
    expect(row(busy).rec.listed, 16);
    expect(row(padded).fake, 'claims 30 players, player list has 3');
    expect(row(busy).fake, isNull);
    expect([for (final r in m.view) r.rec.host], isNot(contains(padded.host)));
    expect([for (final r in m.view) r.rec.host], contains(busy.host));
    expect(row(real).rec.listed, -1, reason: '2 players: not asked');
    int lists(Endpoint e) => wire.to(e).where((p) => p.bytes.length > 4 && p.bytes[4] == 0x55).length;
    expect(lists(padded), 2);
    expect(lists(real), 0);
    unawaited(m.quickRefresh());
    await run(t, 12);
    expect(row(padded).rec.listed, 3, reason: 'high-claim server keeps its prior player list count across Quick refresh');
    expect(lists(padded), 2, reason: 'Quick refresh: no follow ups (old app: each server alone)');
    expect([for (final r in m.view) r.rec.host], isNot(contains(padded.host)));
  });

  test('ClientObserver is skipped when R2 static feed delivered the list and runs on direct/fallback scans', () async {
    final rows = [
      rec('CS A', '198.51.100.1', 27015, game: 'Counter-Strike 1.6'),
      rec('CS B', '198.51.100.2', 27015, game: 'Counter-Strike 1.6'),
    ];
    final netWithFeed = FakeNet(internet: {'Counter-Strike 1.6': rows}, feedUsed: true);
    final mWithFeed = model(net: netWithFeed)..hasFeedUrl = () => true;
    mWithFeed.chooseGame('Counter-Strike 1.6');
    await pumpEventQueue();
    expect(netWithFeed.observeCalls, 0, reason: 'ClientObserver must be skipped on R2-backed scans');
    mWithFeed.dispose();

    final netFallback = FakeNet(internet: {'Counter-Strike 1.6': rows}, feedUsed: false);
    final mFallback = model(net: netFallback)..hasFeedUrl = () => true;
    mFallback.chooseGame('Counter-Strike 1.6');
    await pumpEventQueue();
    expect(netFallback.observeCalls, 1, reason: 'ClientObserver runs when feed fell back to direct master');
    mFallback.dispose();

    final netNoFeed = FakeNet(internet: {'Counter-Strike 1.6': rows});
    final mNoFeed = model(net: netNoFeed)..hasFeedUrl = () => false;
    mNoFeed.chooseGame('Counter-Strike 1.6');
    await pumpEventQueue();
    expect(netNoFeed.observeCalls, 1, reason: 'ClientObserver runs when static feed is disabled');
    mNoFeed.dispose();
  });

  test('Hide fake servers toggles instantaneously in memory without rescanning, and cache hydration applies cross-game bans', () async {
    final bans = BanList(null, now: () => DateTime.utc(2026, 12, 23))
      ..loadRemoteText('$banListV3Version\n'
          'counterstrike16\t8.8.4.99\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
    expect(bans.remoteCount, 1);
    final hlRows = [
      const ServerRecord(name: 'Legit HL', game: 'Half-Life (Steam)', players: 6, max: 32, map: 'crossfire', pingMs: 20, host: '8.8.4.10', port: 27015, folder: 'valve', appId: 70),
      const ServerRecord(name: 'Banned CS in HL', game: 'Half-Life (Steam)', players: 28, max: 32, map: 'de_dust2', pingMs: 25, host: '8.8.4.99', port: 27015, folder: 'cstrike', appId: 10),
    ];
    final net = _BannedFakeNet(bans, internet: {'Half-Life (Steam)': hlRows});
    final fs = plat.MemFs();
    final settings = plat.Settings()..setBool('srv.hideFake', true);
    final m = ServersModel(catalog: catalog, net: net, settings: settings, fs: fs, userDir: '/user');
    m.chooseGame('Half-Life (Steam)');
    await pumpEventQueue();

    // Fake row is hidden in view while hideFake is true, and toggling hideFake false shows it immediately with 0 extra scans!
    expect(net.scans, 1);
    expect(m.view.length, 1);
    expect(m.internetList!.rows.length, 2);
    m.internetList!.leftOut = 10; // Even if leftOut > 0 from an old cache, unticking must NOT trigger a surprise rescan.
    m.setFilters(fake: false);
    await pumpEventQueue();
    expect(net.scans, 1, reason: 'unticking Hide fake servers must never trigger a surprise rescan');
    expect(m.view.length, 2, reason: 'instant 0-ms in-memory toggle reveals banned row');
    m.setFilters(fake: true);
    expect(m.view.length, 1);

    // Flush cache and hydrate a fresh model: cross-game cstrike->counterstrike16 ban must apply on cache load!
    m.saveCache();
    m.flushCache();
    m.dispose();

    final m2 = ServersModel(catalog: catalog, net: net, settings: settings, fs: fs, userDir: '/user');
    m2.chooseGame('Half-Life (Steam)');
    await pumpEventQueue();
    final bannedRow = m2.internetList!.rows.firstWhere((r) => r.rec.host == '8.8.4.99');
    expect(bannedRow.fake, isNotNull, reason: 'cache hydration must apply cross-game bans');
    expect(m2.view.map((r) => r.rec.host).toList(), ['8.8.4.10']);
    m2.dispose();
  });
}

class _BannedFakeNet extends FakeNet {
  _BannedFakeNet(this._bans, {super.internet});
  final BanList _bans;
  @override
  BanList? get bans => _bans;
}
