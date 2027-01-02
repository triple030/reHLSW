import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3;
import 'support.dart';

class _MegaFeedTestNet extends FakeNet {
  _MegaFeedTestNet({required this.rows, required this.unprobedKeys, super.answers});
  final List<ServerRecord> rows;
  final Set<String> unprobedKeys;

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    listed?.call(rows);
    progress?.call(rows.length - unprobedKeys.length, 0);
    return InternetResult(rows, feedUsed: true, unprobedKeys: unprobedKeys);
  }
}

class _HeldMegaScanNet extends FakeNet {
  _HeldMegaScanNet({required this.rows, required this.scanHold, required this.onProgressSink});
  final List<ServerRecord> rows;
  final Completer<void> scanHold;
  final void Function(ProbeProgress? p) onProgressSink;

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    onProgressSink(progress);
    listed?.call(rows);
    await scanHold.future;
    return InternetResult(rows, feedUsed: true);
  }
}

class _StreamingTestNet extends FakeNet {
  _StreamingTestNet({super.internet, super.answers});

  Completer<void>? requeryHold;
  RowSink? activeFound;
  List<Endpoint> lastRequeryEps = const <Endpoint>[];
  bool emitFoundImmediately = true;

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    requeries++;
    lastRequeryEps = List<Endpoint>.of(eps);
    activeFound = found;
    if (requeryHold != null) {
      await requeryHold!.future;
      if (cancelled?.call() ?? false) {
        return const <ServerRecord>[];
      }
    }
    final out = <ServerRecord>[];
    for (final e in eps) {
      final f = answers['${e.host}:${e.port}'];
      if (f != null) {
        out.add(f);
        if (emitFoundImmediately) {
          found?.call(f);
        }
      }
    }
    return out;
  }
}

class _CountingWriteFs extends plat.MemFs {
  int cacheWrites = 0;

  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) {
    if (path.endsWith('servers.cache.json')) {
      cacheWrites++;
    }
    super.writeAtomic(path, bytes, mode: mode);
  }
}

class _DoomBulkUdp implements BulkUdp {
  _DoomBulkUdp(this.onSend);
  final List<Uint8List> Function(Endpoint ep, Uint8List payload) onSend;
  final List<(Uint8List, Endpoint)> _rx = <(Uint8List, Endpoint)>[];
  bool _closed = false;

  @override
  Future<void> send(List<int> b, Endpoint to) async {
    if (_closed) return;
    for (final r in onSend(to, Uint8List.fromList(b))) {
      _rx.add((r, to));
    }
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    if (_closed || _rx.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      if (_closed || _rx.isEmpty) return null;
    }
    return _rx.removeAt(0);
  }

  @override
  void close() {
    _closed = true;
    _rx.clear();
  }
}

class _DoomUdpLink implements UdpLink {
  _DoomUdpLink(this.ep, this.onSend);
  final Endpoint ep;
  final List<Uint8List> Function(Endpoint ep, Uint8List payload) onSend;
  final List<Uint8List> _rx = <Uint8List>[];

  @override
  Future<void> send(List<int> b) async {
    _rx.addAll(onSend(ep, Uint8List.fromList(b)));
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async {
    if (_rx.isEmpty) return null;
    return _rx.removeAt(0);
  }

  @override
  void close() => _rx.clear();
}

class _DoomClock implements Clock {
  int _ms = 10000;
  @override
  int nowMs() => _ms;
  @override
  Future<void> delay(int ms) async {
    _ms += ms > 0 ? ms : 1;
    await Future<void>.delayed(Duration.zero);
  }
}

class _DoomCarrierNet implements Network {
  _DoomCarrierNet(this.onSend);
  final List<Uint8List> Function(Endpoint ep, Uint8List payload) onSend;

  @override
  Future<BulkUdp?> bulkUdp() async => _DoomBulkUdp(onSend);

  @override
  Future<UdpLink?> udp(String host, int port) async => _DoomUdpLink(Endpoint(host, port), onSend);

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async => null;

  @override
  Future<String?> resolve(String host, int timeoutMs) async => host;

  @override
  Future<HttpAnswer?> getUrl(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    Map<String, String>? headers,
  }) async => null;

  @override
  Future<HttpAnswer?> httpGet(
    String host,
    int port,
    String path, {
    required int maxBytes,
    required int timeoutMs,
  }) async => null;
}

Uint8List _zandronumReply({required String name, required String map, required String iwad, int players = 2, int max = 8}) {
  // Uncompressed Zandronum SQF reply: 0xFF (not Huffman-coded), response 5660023 (le i32), timestamp (le i32),
  // version cstr, flags (le u32): NAME(0x1) | MAP(0x8) | MAXCLIENTS(0x10) | MAXPLAYERS(0x20) | IWAD(0x200) | NUMPLAYERS(0x80000).
  const flags = 0x00000001 | 0x00000008 | 0x00000010 | 0x00000020 | 0x00000200 | 0x00080000;
  final b = BytesBuilder()..addByte(0xFF);
  void i32(int v) => b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  i32(5660023);
  i32(12345);
  b
    ..add('3.1'.codeUnits)
    ..addByte(0);
  i32(flags);
  b
    ..add(name.codeUnits)
    ..addByte(0)
    ..add(map.codeUnits)
    ..addByte(0)
    ..addByte(max)
    ..addByte(max)
    ..add(iwad.codeUnits)
    ..addByte(0)
    ..addByte(players);
  return b.takeBytes();
}

void main() {
  group('Static-only Quick refresh scoping', () {
    test('volatile filters alone (Not full, Has players, Max latency, Mode, Map, Hide unresponsive) do NOT skip rows', () async {
      final initial = <ServerRecord>[
        rec('Alpha Full', '198.51.100.1', 27960, map: 'q3dm6', players: 16, max: 16, ping: 20, mode: 'FFA'),
        rec('Beta Open', '198.51.100.2', 27960, map: 'q3dm6', players: 4, max: 16, ping: 30, mode: 'FFA'),
        rec('Gamma Empty', '198.51.100.3', 27960, map: 'q3dm17', players: 0, max: 16, ping: 180, mode: 'CTF'),
        rec('Delta Locked', '198.51.100.4', 27960, map: 'q3ctf4', players: 6, max: 16, ping: 40, mode: 'CTF', password: true),
      ];
      final answers = <String, ServerRecord>{
        for (final r in initial) '${r.host}:${r.port}': r.copyWith(players: 5, pingMs: 25),
      };
      final net = _StreamingTestNet(internet: {q3: initial}, answers: answers);
      final m = model(net: net);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();

      // Apply multiple volatile filters so view has only 1 row.
      m.setFilters(notFull: true, minPlayers: 1, latency: 50, noPassword: true, mode: 'FFA', map: 'q3dm6', dead: true);
      expect(m.view.length, 1);

      await m.quickRefresh();
      // Volatile filters MUST NOT scope Quick refresh: all 4 rows must be refreshed.
      expect(net.lastRequeryEps.length, 4);
      expect(net.lastRequeryEps.first, const Endpoint('198.51.100.2', 27960), reason: 'visible view row comes first');
    });

    test('static filter (Name + volatile Not full) scopes by static filter while still refreshing full/empty static matches', () async {
      final initial = <ServerRecord>[
        rec('EU Official #1', '198.51.100.1', 27960, players: 16, max: 16, ping: 20),
        rec('EU Official #2', '198.51.100.2', 27960, players: 4, max: 16, ping: 25),
        rec('EU Official #3', '198.51.100.3', 27960, players: 0, max: 16, ping: 30),
        rec('NA Official #1', '198.51.100.4', 27960, players: 5, max: 16, ping: 90),
        rec('NA Official #2', '198.51.100.5', 27960, players: 2, max: 16, ping: 95),
      ];
      final answers = <String, ServerRecord>{
        for (final r in initial) '${r.host}:${r.port}': r.copyWith(players: 6),
      };
      final net = _StreamingTestNet(internet: {q3: initial}, answers: answers);
      final m = model(net: net);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();

      // Static Name='EU' + volatile Not full + Min players: view shows only 1 row (EU #2),
      // yet Quick refresh must refresh ALL 3 EU rows (including full EU #1 and empty EU #3) while skipping NA rows!
      m.setFilters(name: 'EU', notFull: true, minPlayers: 1);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['EU Official #2']);

      await m.quickRefresh();
      expect(
        net.lastRequeryEps.toSet(),
        <Endpoint>{
          const Endpoint('198.51.100.1', 27960),
          const Endpoint('198.51.100.2', 27960),
          const Endpoint('198.51.100.3', 27960),
        },
      );
      expect(net.lastRequeryEps.first, const Endpoint('198.51.100.2', 27960), reason: 'visible row queried first');
    });
  });

  group('Top-to-bottom streaming Quick refresh and O(1) visible stats', () {
    test('orders Wave 0 (viewport + buffer) before Wave 1, streams and re-sorts flushed batches cleanly, and updates stats', () async {
      final initial = <ServerRecord>[
        for (var i = 0; i < 60; i++)
          rec('Srv ${i.toString().padLeft(2, '0')}', '198.51.100.${i + 1}', 27960, players: 2, max: 16, ping: 10 + i),
      ];
      final answers = <String, ServerRecord>{
        for (final r in initial) '${r.host}:${r.port}': r.copyWith(players: 9, pingMs: 5),
      };
      // Leave index 30 unanswered so it gets marked silent at pass end.
      answers.remove('198.51.100.31:27960');

      final net = _StreamingTestNet(internet: {q3: initial}, answers: answers)
        ..emitFoundImmediately = false;
      final m = model(net: net);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();

      // Default sort is Players desc + latency asc: all rows have 2 players, so rows 0..59 are ordered by ping 10..69.
      // Position viewport at row 25..34 (10 visible).
      m.setViewport(25, 10);
      final beforeView = m.view;
      final updatedRow = beforeView[25];
      expect(m.visiblePlayerCount, 120);
      expect(m.visibleLiveCount, 60);

      var ticksDuringPass = 0;
      void onTick() => ticksDuringPass++;
      m.rowsTick.addListener(onTick);

      net.requeryHold = Completer<void>();
      final run = m.quickRefresh();
      await pumpEventQueue();

      // Verify Wave 0 priority: visible 25..34 come first in lastRequeryEps.
      expect(net.lastRequeryEps.length, 60);
      expect(net.lastRequeryEps[0], const Endpoint('198.51.100.26', 27960));
      expect(net.lastRequeryEps[9], const Endpoint('198.51.100.35', 27960));
      // Status line uses fixed probe target denominator with no repeated server count.
      expect(m.internetList!.listed, 60);
      expect(m.internetList!.statusLine, 'Scanning: 0 of 60 servers');

      // Stream one answer mid-pass with a faster ping (1 ms) and more players (12).
      net.activeFound!(initial[25].copyWith(players: 12, pingMs: 1));
      await Future<void>.delayed(const Duration(milliseconds: 180));

      // Row updated in place, rowsTick fired BEFORE pass ended, visible stats updated by delta (+10),
      // and view re-sorted cleanly so the 12-player server moves to the top.
      expect(updatedRow.rec.players, 12);
      expect(updatedRow.rec.pingMs, 1);
      expect(ticksDuringPass, greaterThanOrEqualTo(1));
      expect(m.view.first, same(updatedRow), reason: 'flushed quickRefresh batch must keep sort order accurate');
      expect(m.visiblePlayerCount, 130, reason: 'incremental O(1) player count delta');

      // Finish pass.
      net.requeryHold!.complete();
      await run;
      m.rowsTick.removeListener(onTick);

      // Unanswered row 30 marked silent at pass end and sorted to the bottom.
      final row30 = m.internetList!.rows.firstWhere((r) => r.rec.host == '198.51.100.31');
      expect(row30.online, isFalse);
      expect(m.view.last, same(row30));
    });
  });

  group('Doom carrier probing and OpenTTD invite rows in Quick refresh', () {
    test('CoreNet.requery probes Doom via Zandronum carrier instead of returning empty and wiping rows', () async {
      const doomEp = Endpoint('198.51.100.70', 10666);
      final net = _DoomCarrierNet((ep, payload) {
        if (ep == doomEp && payload.length == 13 && payload[0] == 0xFF && payload[1] == 199) {
          return [_zandronumReply(name: 'Doom Classic E1M1', map: 'E1M1', iwad: 'doom.wad', players: 4, max: 16)];
        }
        return const [];
      });
      final env = QueryEnv(catalog: catalog, net: net, clock: _DoomClock());
      final coreNet = CoreNet(env);
      final doomDef = catalog.byKey('doom')!;
      expect(doomDef.family, isEmpty);

      final streamed = <ServerRecord>[];
      final res = await coreNet.requery(doomDef, [doomEp], found: streamed.add);
      expect(res.length, 1);
      expect(streamed.length, 1);
      expect(res.first.game, doomDef.name);
      expect(res.first.name, 'Doom Classic E1M1');
      expect(coreNet.carrierOf(doomEp.host, doomEp.port), 'zandronum');
    });

    test('OpenTTD invite-only rows are skipped during UDP Quick refresh and never marked silent', () async {
      final ottdDef = catalog.byKey('openttd')!;
      final udpRow = ServerRecord(
        name: 'OpenTTD Direct',
        game: ottdDef.name,
        players: 3,
        max: 16,
        map: 'Temperate',
        pingMs: 35,
        host: '198.51.100.11',
        port: 3979,
      );
      final inviteRow = ServerRecord(
        name: 'OpenTTD Invite',
        game: ottdDef.name,
        players: 5,
        max: 16,
        map: 'Arctic',
        pingMs: 0,
        host: '',
        port: 0,
        invite: '+ABC1234',
      );
      final net = _StreamingTestNet(
        internet: {ottdDef.name: [udpRow, inviteRow]},
        answers: {'198.51.100.11:3979': udpRow.copyWith(players: 7)},
      );
      final m = model(net: net);
      addTearDown(m.dispose);
      m.chooseGame(ottdDef.name);
      await pumpEventQueue();

      await m.quickRefresh();
      expect(net.lastRequeryEps, const <Endpoint>[Endpoint('198.51.100.11', 3979)]);
      final byKey = {for (final r in m.internetList!.rows) r.key: r};
      expect(byKey['198.51.100.11:3979']!.rec.players, 7);
      expect(byKey['+ABC1234']!.online, isTrue, reason: 'invite-only OpenTTD row must not be marked silent');
    });
  });

  group('Viewport refresh (+5/+15 buffer, per-IP rotating cap, cooldowns, non-UDP exclusion, debounced cache)', () {
    test('selects visible top-to-bottom, +15 below, +5 above, caps at 60 (80 if visible > 60), never sets scanning, and re-sorts on completion', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final initial = <ServerRecord>[
        for (var i = 0; i < 120; i++)
          rec('Srv ${i.toString().padLeft(3, '0')}', '198.51.${i ~/ 250}.${(i % 250) + 1}', 27960, players: 2, max: 16, ping: 10 + i),
      ];
      final answers = <String, ServerRecord>{
        for (final r in initial) '${r.host}:${r.port}': r.copyWith(players: 10, pingMs: 1),
      };
      final fs = _CountingWriteFs();
      final net = FakeNet(internet: {q3: initial}, answers: answers);
      final m = model(net: net, fs: fs, now: () => clock);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();
      final writesAfterScan = fs.cacheWrites;
      final scanAt = m.internetList!.at;

      // Immediately after scan (< 60 s), stale viewport refresh skips everything.
      m.setViewport(20, 10);
      await m.refreshViewportIfStale();
      expect(net.viewportRequeries, 0);

      // Advance 65 s -> stale viewport refresh runs: visible 20..29, below 30..44 (+15), above 15..19 (+5) = 30 rows.
      clock = clock.add(const Duration(seconds: 65));
      var scanningSeen = false;
      m.addListener(() {
        if (m.internetList?.scanning == true) scanningSeen = true;
      });
      await m.refreshViewportIfStale();

      expect(scanningSeen, isFalse, reason: 'viewport refresh must never set g.scanning = true');
      // 30 refreshed rows jumped to 10 players and must sort ahead of the remaining 2-player rows.
      expect(m.view.first.rec.players, 10, reason: 'viewport refresh re-sorts cleanly on completion');
      // Partial probe (30 of 120 rows) must NOT overwrite Last updated timestamp.
      expect(m.internetList!.at, scanAt, reason: 'partial viewport probe must not overwrite g.at');
      expect(net.viewportRequeries, 1);
      expect(net.lastViewportEndpoints.length, 30);
      // Priority: visible 20..29 first, then below 30..44, then above 15..19.
      expect(net.lastViewportEndpoints[0], const Endpoint('198.51.0.21', 27960));
      expect(net.lastViewportEndpoints[9], const Endpoint('198.51.0.30', 27960));
      expect(net.lastViewportEndpoints[10], const Endpoint('198.51.0.31', 27960));
      expect(net.lastViewportEndpoints[24], const Endpoint('198.51.0.45', 27960));
      expect(net.lastViewportEndpoints[25], const Endpoint('198.51.0.16', 27960));
      expect(net.lastViewportEndpoints[29], const Endpoint('198.51.0.20', 27960));

      // Cache save must be debounced (no immediate disk write after 65 s).
      expect(fs.cacheWrites, writesAfterScan, reason: 'viewport refresh must debounce saveCache for 5 min');

      // Advance 5 min -> cache save flushes on next viewport update, and flushCache() also flushes dirty cache.
      clock = clock.add(const Duration(minutes: 5, seconds: 10));
      await m.refreshViewportIfStale();
      expect(fs.cacheWrites, greaterThan(writesAfterScan));
    });

    test('enforces per-IP max 16 ports per tick with rotating offset and dead-row 120s backoff', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final initial = <ServerRecord>[
        for (var i = 0; i < 24; i++)
          rec('Valve $i', '198.51.100.88', 27015 + i, players: 2, max: 8, ping: 20 + i),
      ];
      final answers = <String, ServerRecord>{
        for (var i = 0; i < 24; i++)
          if (i != 0) '198.51.100.88:${27015 + i}': initial[i].copyWith(map: 'q3dm17'),
      };
      final net = FakeNet(internet: {q3: initial}, answers: answers);
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();
      m.setViewport(0, 24);
      // Previously saved < 30 values clamp to 30 s (periodic cooldown = max(10s, 30 * 0.8) = 24s).
      m.setAutoRefreshSeconds(15);
      expect(m.autoRefreshSeconds, 30);

      // Tick 1 at +30s: max 16 ports of the 24 on same IP (ports 27015..27030).
      clock = clock.add(const Duration(seconds: 30));
      await m.refreshViewport(periodic: true);
      expect(net.lastViewportEndpoints.length, 16);
      expect(net.lastViewportEndpoints.first.port, 27015);
      expect(net.lastViewportEndpoints.last.port, 27030);

      // Tick 2 at +30s: rotating offset picks the remaining 8 ports (27031..27038) plus wraps to 27015..27022.
      clock = clock.add(const Duration(seconds: 30));
      await m.refreshViewport(periodic: true);
      expect(net.lastViewportEndpoints.length, 16);
      expect(net.lastViewportEndpoints.map((e) => e.port).toSet(), containsAll([27031, 27038]));

      // Port 27015 was silent twice in a row (consecutiveSilent == 2) -> offline rows now sort below online rows,
      // and dead-row backoff >= 120s applies while it is in the viewport.
      final deadRow = m.internetList!.rows.firstWhere((r) => r.rec.port == 27015);
      expect(deadRow.consecutiveSilent, 2);
      expect(deadRow.online, isFalse);
      final deadIdx = m.view.indexOf(deadRow);
      expect(deadIdx, m.view.length - 1);

      // At +30s (< 120s): port 27015 is in the viewport but must be skipped by backoff.
      clock = clock.add(const Duration(seconds: 30));
      m.setViewport(deadIdx, 5);
      await m.refreshViewport(periodic: true);
      expect(net.lastViewportEndpoints.where((e) => e.port == 27015), isEmpty, reason: 'dead-row 120s backoff');

      // At +95s (total 125s >= 120s): port 27015 becomes eligible again.
      clock = clock.add(const Duration(seconds: 95));
      await m.refreshViewport(periodic: true);
      expect(net.lastViewportEndpoints.where((e) => e.port == 27015), isNotEmpty);
    });

    test('excludes non-UDP games (WARDOGS, Minecraft, OpenTTD, FiveM) from viewport refresh', () {
      final m = model(net: FakeNet());
      addTearDown(m.dispose);
      expect(m.supportsViewportRefresh(catalog.byKey('quake3')), isTrue);
      expect(m.supportsViewportRefresh(catalog.byKey('left4dead2')), isTrue);
      expect(m.supportsViewportRefresh(catalog.byKey('doom')), isTrue);
      expect(m.supportsViewportRefresh(catalog.byKey('wardogs')), isFalse);
      expect(m.supportsViewportRefresh(catalog.byKey('openttd')), isFalse);
      expect(m.supportsViewportRefresh(catalog.byKey('minecraft')), isFalse);
      expect(m.supportsViewportRefresh(catalog.byKey('fivem')), isFalse);
      expect(m.supportsViewportRefresh(catalog.byKey('ss14')), isFalse);
      expect(m.supportsViewportRefresh(catalog.byKey('luanti')), isFalse);
    });

    test('OS minimize pauses traffic and viewport refresh, and resume triggers stale viewport refresh', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final initial = <ServerRecord>[rec('Alpha', '198.51.100.1', 27960, players: 2, ping: 30)];
      final net = FakeNet(
        internet: {q3: initial},
        answers: {'198.51.100.1:27960': initial.first.copyWith(players: 8)},
      );
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();

      clock = clock.add(const Duration(seconds: 70));
      m.setAppLifecycle(hidden: true, inactive: false);
      expect(m.isTrafficPaused, isTrue);
      expect(m.isViewportRefreshPaused, isTrue);

      await m.refreshViewportIfStale();
      expect(net.viewportRequeries, 0, reason: 'paused while OS minimized');

      // Resuming unpauses and triggers stale-viewport refresh automatically.
      m.setAppLifecycle(hidden: false, inactive: false);
      await pumpEventQueue();
      expect(m.isTrafficPaused, isFalse);
      expect(net.viewportRequeries, 1);
      expect(m.internetList!.rows.first.rec.players, 8);
    });

    test('viewport refresh re-sorts cleanly on completion while preserving selection', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final initial = <ServerRecord>[
        rec('High', '198.51.100.1', 27960, players: 12, max: 16, ping: 20),
        rec('Mid', '198.51.100.2', 27960, players: 6, max: 16, ping: 25),
        rec('Low', '198.51.100.3', 27960, players: 1, max: 16, ping: 30),
      ];
      // Low jumps to 15 players during background viewport refresh.
      final answers = <String, ServerRecord>{
        '198.51.100.1:27960': initial[0],
        '198.51.100.2:27960': initial[1],
        '198.51.100.3:27960': initial[2].copyWith(players: 15),
      };
      final net = FakeNet(internet: {q3: initial}, answers: answers);
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();

      final beforeView = m.view;
      expect(beforeView.map((r) => r.rec.name).toList(), <String>['High', 'Mid', 'Low']);
      final picked = beforeView[0];
      m.select(picked);

      clock = clock.add(const Duration(seconds: 70));
      m.setViewport(0, 10);
      await m.refreshViewportIfStale();
      // View re-sorts cleanly even with a selected row, and selection stays bound to High.
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Low', 'High', 'Mid']);
      expect(m.selected, same(picked));

      // Clicking Players sort reverses cleanly to ascending: Mid=6, High=12, Low=15.
      m.sortBy('players');
      expect(m.sortAsc, isTrue);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Mid', 'High', 'Low']);

      // Unselected at top (viewportFirst == 0): viewport refresh re-sorts at pass end.
      m.select(null);
      net.answers['198.51.100.3:27960'] = initial[2].copyWith(players: 2);
      clock = clock.add(const Duration(seconds: 70));
      await m.refreshViewportIfStale();
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Low', 'Mid', 'High']);
    });

    test('viewportMiss keeps row online on 1st miss without 0-ping bar, then marks silent on 2nd miss', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final initial = <ServerRecord>[rec('Alpha', '198.51.100.1', 27960, players: 4, ping: 25)];
      final net = FakeNet(internet: {q3: initial}, answers: const <String, ServerRecord>{});
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();
      final r = m.internetList!.rows.single;
      expect(r.online, isTrue);
      expect(r.pings, <int>[25]);

      // 1st miss: row stays online, consecutiveSilent == 1, no 0 pushed into pings.
      clock = clock.add(const Duration(seconds: 70));
      await m.refreshViewportIfStale();
      expect(r.online, isTrue);
      expect(r.consecutiveSilent, 1);
      expect(r.pings, <int>[25]);

      // 2nd consecutive miss: row flips offline, consecutiveSilent == 2, 0 pushed into pings.
      clock = clock.add(const Duration(seconds: 70));
      await m.refreshViewportIfStale();
      expect(r.online, isFalse);
      expect(r.consecutiveSilent, 2);
      expect(r.pings, <int>[25, 0]);
    });

    test('both auto and manual quickRefresh re-sort cleanly on completion', () async {
      final initial = <ServerRecord>[
        rec('Alpha', '198.51.100.1', 27960, players: 10, max: 16, ping: 20),
        rec('Beta', '198.51.100.2', 27960, players: 2, max: 16, ping: 30),
      ];
      final answers = <String, ServerRecord>{
        '198.51.100.1:27960': initial[0].copyWith(players: 1),
        '198.51.100.2:27960': initial[1].copyWith(players: 14),
      };
      final net = _StreamingTestNet(internet: {q3: initial}, answers: answers);
      final m = model(net: net);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Alpha', 'Beta']);

      // Auto quickRefresh re-sorts cleanly instead of leaving scrambled rows.
      await m.quickRefresh(auto: true);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Beta', 'Alpha']);

      // Manual quickRefresh also re-sorts immediately at pass end.
      answers['198.51.100.1:27960'] = initial[0].copyWith(players: 16);
      await m.quickRefresh(auto: false);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Alpha', 'Beta']);
    });

    test('isTrafficPaused is focus-dependent while playing and restores timers on Alt-Tab back', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final initial = <ServerRecord>[rec('Alpha', '198.51.100.1', 27960, players: 2, ping: 30)];
      final net = FakeNet(
        internet: {q3: initial},
        answers: {'198.51.100.1:27960': initial.first.copyWith(players: 9)},
      );
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();
      m.startAutoRefresh();

      // Launching a game while reHLSW is focused does NOT pause traffic or kill refresh.
      m.setPlaying('Quake 3 Arena on 198.51.100.1:27960');
      expect(m.isTrafficPaused, isFalse);
      expect(m.isViewportRefreshPaused, isFalse);

      // Once game window takes focus (inactive: true), traffic pauses immediately.
      m.setAppLifecycle(hidden: false, inactive: true, stateName: 'inactive');
      expect(m.isTrafficPaused, isTrue);
      expect(m.isViewportRefreshPaused, isTrue);
      clock = clock.add(const Duration(seconds: 70));
      await m.refreshViewportIfStale();
      expect(net.viewportRequeries, 0);

      // Alt-Tab back to reHLSW while game still runs (resumed): unpauses and refreshes stale viewport.
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      await pumpEventQueue();
      expect(m.isTrafficPaused, isFalse);
      expect(m.isViewportRefreshPaused, isFalse);
      expect(net.viewportRequeries, 1);
      expect(m.internetList!.rows.first.rec.players, 9);
    });

    test('refreshViewport updates g.at only on non-scroll full-coverage probes, not scroll probes', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final initial = <ServerRecord>[rec('Alpha', '198.51.100.1', 27960, players: 2, ping: 30)];
      final net = FakeNet(
        internet: {q3: initial},
        answers: {'198.51.100.1:27960': initial.first.copyWith(players: 6, pingMs: 22)},
      );
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();
      final beforeAt = m.internetList!.at;
      expect(beforeAt, clock);

      // Scroll probe never overwrites Last updated.
      clock = clock.add(const Duration(seconds: 75));
      await m.refreshViewportIfStale(trigger: 'scroll');
      expect(m.internetList!.at, beforeAt);

      // Full-coverage open probe (>= 50% of list answered) updates Last updated.
      clock = clock.add(const Duration(seconds: 75));
      await m.refreshViewportIfStale(trigger: 'open');
      expect(m.internetList!.at, clock);
    });

    test('openOnly and toggleOpen do not dirty view or trigger duplicate game-switch rebuilds', () async {
      final initial = <ServerRecord>[
        rec('OA Base', '198.51.100.1', 27960, game: 'OpenArena').copyWith(folder: 'baseoa'),
        rec('OA Mod', '198.51.100.2', 27960, game: 'OpenArena').copyWith(folder: 'oax'),
      ];
      final m = model(net: FakeNet(internet: {'OpenArena': initial}));
      addTearDown(m.dispose);
      m.chooseGame('OpenArena');
      await pumpEventQueue();
      final viewBefore = m.view;

      m.openOnly('OpenArena');
      expect(identical(m.view, viewBefore), isTrue, reason: 'openOnly must not invalidate sorted view');
      m.toggleOpen('OpenArena');
      expect(identical(m.view, viewBefore), isTrue, reason: 'toggleOpen must not invalidate sorted view');
    });

    test('childrenOf hides empty/whitespace and all-fake mods when hideFake is on and countLine formats thousands', () async {
      final oa = catalog.byKey('openarena')!;
      final rows = <ServerRecord>[
        rec('OA Stock', '198.51.100.1', 27960, game: oa.name).copyWith(folder: 'baseoa'),
        rec('OA BlankFolder', '198.51.100.2', 27960, game: oa.name).copyWith(folder: '   '),
        // Fake server (players > max) in an otherwise empty mod folder.
        rec('OA FakeMod', '198.51.100.3', 27960, game: oa.name, players: 99, max: 16).copyWith(folder: 'fakemod'),
      ];
      final m = model(net: FakeNet(internet: {oa.name: rows}));
      addTearDown(m.dispose);
      m.chooseGame(oa.name);
      await pumpEventQueue();

      expect(m.hideFake, isTrue);
      expect(m.childrenOf(oa.name), isEmpty, reason: 'no chevron when only blank or fake-hidden mod folders exist');
      m.toggleOpen(oa.name);
      expect(m.isOpen(oa.name), isFalse, reason: 'toggleOpen is a no-op when childrenOf is empty');

      // Showing fakes reveals the mod folder again.
      m.setFilters(fake: false);
      expect(m.childrenOf(oa.name), hasLength(1));

      // Count line formats >= 1,000 with commas consistently.
      final many = <ServerRecord>[
        for (var i = 0; i < 1205; i++)
          rec('Srv $i', '198.51.${i ~/ 250}.${(i % 250) + 1}', 27960, players: 1, max: 16, ping: 20),
      ];
      final m2 = model(net: FakeNet(internet: {q3: many}));
      addTearDown(m2.dispose);
      m2.chooseGame(q3);
      await pumpEventQueue();
      m2.internetList!.leftOut = 1234;
      m2.touched();
      expect(m2.countLine.$1, startsWith('1,205 servers (1,234 fake hidden)   Last updated: '));
      expect(m2.countLine.$2, '1,234 fake hidden');
    });

    test('mega-feed refreshAll sets probeTarget to populated + empty cap instead of total feed rows', () async {
      final ark = catalog.byKey('ark_evolved')!;
      final hold = Completer<void>();
      final rows = <ServerRecord>[
        for (var i = 0; i < 400; i++)
          ServerRecord(
            name: 'Pop $i',
            game: ark.name,
            players: 5,
            max: 70,
            map: 'TheIsland',
            pingMs: 0,
            host: '198.51.${i ~/ 200}.${(i % 200) + 1}',
            port: 7777,
            queryPort: 27015,
          ),
        for (var i = 0; i < 9700; i++)
          ServerRecord(
            name: 'Empty $i',
            game: ark.name,
            players: 0,
            max: 70,
            map: 'TheIsland',
            pingMs: 0,
            host: '198.52.${(i ~/ 200) % 250}.${(i % 200) + 1}',
            port: 7777 + (i ~/ 50000),
            queryPort: 27015 + (i ~/ 50000),
          ),
      ];
      ProbeProgress? progressSink;
      final net = _HeldMegaScanNet(
        rows: rows,
        scanHold: hold,
        onProgressSink: (p) => progressSink = p,
      );
      final m = model(net: net);
      m.hasSteamKey = () => false;
      m.hasFeedUrl = () => true;
      addTearDown(m.dispose);
      m.chooseGame(ark.name);
      await pumpEventQueue();

      // 400 populated + 2,000 capped empty = 2,400 actual probe targets (not 10,100 listed rows).
      expect(m.internetList!.probeTarget, 2400);
      progressSink?.call(1800, 1783);
      expect(m.internetList!.statusLine, 'Scanning: 1,783 of 2,400 servers');

      hold.complete();
      await pumpEventQueue();
      expect(m.internetList!.probeTarget, 0);
    });

    test('setAppLifecycle(resumed) after a brief inactive blip does not reset active periodic viewport timer', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final initial = <ServerRecord>[rec('Alpha', '198.51.100.1', 27960, players: 2, ping: 30)];
      final net = FakeNet(
        internet: {q3: initial},
        answers: {'198.51.100.1:27960': initial.first.copyWith(players: 4, pingMs: 25)},
      );
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);
      m.chooseGame(q3);
      await pumpEventQueue();
      m.setAutoRefreshSeconds(30);
      m.startAutoRefresh();

      // Short inactive/resumed focus blip (< 15 s) while not playing must NOT restart the running 30 s timer.
      m.setAppLifecycle(hidden: false, inactive: true, stateName: 'inactive');
      expect(m.isViewportRefreshPaused, isFalse);
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      expect(m.isViewportRefreshPaused, isFalse);
      expect(net.viewportRequeries, 0);

      // Verify the timer still fires after full pause/resume cycle (when timer WAS cancelled).
      m.setAppLifecycle(hidden: true, inactive: false, stateName: 'hidden');
      expect(m.isViewportRefreshPaused, isTrue);
      clock = clock.add(const Duration(seconds: 70));
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      await pumpEventQueue();
      expect(net.viewportRequeries, 1);
    });

    test('cached non-viewport gs1 game with up to 150 rows triggers autoQuickRefresh on open', () async {
      var clock = DateTime(2026, 12, 27, 12, 0, 0);
      final ut = catalog.byKey('ut99')!;
      expect(ut.family, 'gs1');
      final initial = <ServerRecord>[
        for (var i = 0; i < 79; i++)
          ServerRecord(
            name: 'UT $i',
            game: ut.name,
            players: 2,
            max: 16,
            map: 'DM-Deck16][',
            pingMs: 30,
            host: '198.51.100.${i + 1}',
            port: 7777,
            queryPort: 7778,
          ),
      ];
      final answers = <String, ServerRecord>{
        for (final r in initial) '${r.host}:${r.queryPort}': r.copyWith(players: 4),
      };
      final net = _StreamingTestNet(internet: {ut.name: initial}, answers: answers);
      final m = model(net: net, now: () => clock);
      addTearDown(m.dispose);
      expect(m.supportsViewportRefresh(ut), isFalse);
      m.chooseGame(ut.name);
      await pumpEventQueue();
      expect(net.requeries, 0);

      // Switch away, advance > 300 s, switch back -> 79 cached gs1 rows auto-refresh (<= 150 cap).
      m.chooseGame(q3);
      await pumpEventQueue();
      clock = clock.add(const Duration(seconds: 310));
      m.chooseGame(ut.name);
      await pumpEventQueue();
      expect(net.requeries, 1);
    });

    test('unprobed mega-feed empty rows stay online and ping on scroll, while probed unanswered rows mark silent', () async {
      final ark = catalog.byKey('ark_evolved')!;
      final popDead = ServerRecord(
        name: 'Pop Dead',
        game: ark.name,
        players: 12,
        max: 70,
        map: 'TheIsland',
        pingMs: 0,
        host: '198.51.100.1',
        port: 7777,
        queryPort: 27015,
      );
      final emptyUnprobed = ServerRecord(
        name: 'Empty Unprobed',
        game: ark.name,
        players: 0,
        max: 70,
        map: 'TheIsland',
        pingMs: 0,
        host: '198.51.100.2',
        port: 7777,
        queryPort: 27015,
      );
      final net = _MegaFeedTestNet(
        rows: <ServerRecord>[popDead, emptyUnprobed],
        unprobedKeys: const <String>{'198.51.100.2:7777'},
        answers: <String, ServerRecord>{
          '198.51.100.2:27015': emptyUnprobed.copyWith(players: 3, pingMs: 42),
        },
      );
      final m = model(net: net);
      addTearDown(m.dispose);
      m.chooseGame(ark.name);
      await pumpEventQueue();

      final byKey = {for (final r in m.internetList!.rows) r.key: r};
      expect(byKey['198.51.100.1:7777']!.online, isFalse, reason: 'probed unanswered populated row marks silent');
      expect(byKey['198.51.100.2:7777']!.online, isTrue, reason: 'unprobed mega-feed empty row stays online');
      expect(byKey['198.51.100.2:7777']!.pending, isFalse);

      // Immediately scrolling to the unprobed row pings it live without waiting 60 s.
      m.setViewport(0, 10);
      await m.refreshViewportIfStale(trigger: 'scroll');
      expect(net.viewportRequeries, 1);
      expect(byKey['198.51.100.2:7777']!.rec.pingMs, 42);
      expect(byKey['198.51.100.2:7777']!.rec.players, 3);
    });
  });

  group('srv.autoRefreshSeconds setting and Settings UI', () {
    for (final skin in const <String>['reHLSW', '2003']) {
      testWidgets('Auto-refresh visible servers toggle and dropdown persist srv.autoRefreshSeconds ($skin)', (t) async {
        final s = plat.Settings();
        final ui = UiSettings(s)..setSkin(skin);
        final m = model(net: FakeNet(), settings: s);
        addTearDown(m.dispose);
        final ctl = SettingsController(
          ui: ui,
          catalog: catalog,
          fs: plat.MemFs(),
          userDir: '/user',
          servers: m,
        );
        addTearDown(ctl.dispose);
        final size = skin == '2003' ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
        await t.pumpWidget(
          RehlswHost(
            colors: ui.colors,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(ctl.autoRefreshSeconds, '60');
        expect(m.autoRefreshSeconds, 60);
        expect(find.byKey(const ValueKey<String>('settings:auto-refresh-toggle')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('settings:auto-refresh-seconds')), findsOneWidget);

        await t.tap(find.byKey(const ValueKey<String>('settings:auto-refresh-toggle')));
        await t.pumpAndSettle();
        expect(s.get('srv.autoRefreshSeconds'), '0');
        expect(m.autoRefreshSeconds, 0);

        await t.tap(find.byKey(const ValueKey<String>('settings:auto-refresh-toggle')));
        await t.pumpAndSettle();
        expect(s.get('srv.autoRefreshSeconds'), '60');
        expect(m.autoRefreshSeconds, 60);

        // Previously saved legacy '15' clamps cleanly to '30', and '300' survives Off -> On toggle.
        s.set('srv.autoRefreshSeconds', '15');
        expect(ctl.autoRefreshSeconds, '30');
        expect(m.autoRefreshSeconds, 30);
        ctl.setAutoRefreshSeconds('300');
        expect(s.get('srv.autoRefreshSeconds'), '300');
        expect(m.autoRefreshSeconds, 300);
        ctl.setAutoRefreshEnabled(false);
        expect(s.get('srv.autoRefreshSeconds'), '0');
        expect(m.autoRefreshSeconds, 0);
        ctl.setAutoRefreshEnabled(true);
        expect(s.get('srv.autoRefreshSeconds'), '300');
        expect(m.autoRefreshSeconds, 300);
      });
    }
  });

  test('refreshViewport protects unexpired variable-tail overlays from spoofed counts/maps without extending TTL', () async {
    var clock = DateTime(2026, 12, 27, 12, 0, 0);
    const cs16 = 'Counter-Strike 1.6';
    final protectedSrv = rec('Protected Tail', '198.51.100.81', 27021, game: cs16, map: 'aim_qpad_2007', players: 31, max: 32, ping: 25);
    final cleanSrv = rec('Clean CS', '198.51.100.82', 27015, game: cs16, map: 'de_dust2', players: 6, max: 32, ping: 20);
    final answers = <String, ServerRecord>{
      '198.51.100.81:27021': protectedSrv.copyWith(players: 14, map: 'fy_snow', pingMs: 28),
      '198.51.100.82:27015': cleanSrv.copyWith(players: 9, map: 'de_inferno', pingMs: 22),
    };
    final net = FakeNet(internet: {cs16: <ServerRecord>[protectedSrv, cleanSrv]}, answers: answers);
    final m = model(net: net, now: () => clock);
    addTearDown(m.dispose);
    m.chooseGame(cs16);
    await pumpEventQueue();

    final protRow = m.internetList!.rows.firstWhere((r) => r.rec.port == 27021);
    final cleanRow = m.internetList!.rows.firstWhere((r) => r.rec.port == 27015);
    final overlayMono = m.mono() + const Duration(seconds: 40);
    protRow.setLiveHiddenFakes(
      25,
      mono: overlayMono,
      map: 'aim_qpad_2007',
      maxSlots: 32,
      humansAtCommit: 6,
      declaredBotsAtCommit: 0,
      rawAtCommit: 31,
      variableTail: true,
    );
    expect((protRow.humans, protRow.row.map), (6, 'aim_qpad_2007'));

    // At +70s from scan (30s after overlay commit -> still within 60s TTL): refreshViewport returns spoofed 14/32 + fy_snow.
    clock = clock.add(const Duration(seconds: 70));
    await m.refreshViewport(trigger: 'resume');
    // Protected row keeps 6/32 and verified map aim_qpad_2007, updates ping, and does NOT extend overlayMono!
    expect((protRow.humans, protRow.row.map, protRow.rec.pingMs), (6, 'aim_qpad_2007', 28));
    expect(protRow.liveHiddenFakesMono, overlayMono);
    // Clean row updates immediately!
    expect((cleanRow.humans, cleanRow.row.map, cleanRow.rec.pingMs), (9, 'de_inferno', 22));

    // When protected server empties to 0 players, overlay clears immediately even within TTL.
    answers['198.51.100.81:27021'] = protectedSrv.copyWith(players: 0, map: 'aim_qpad_2007');
    clock = clock.add(const Duration(seconds: 15));
    protRow.askedMono = m.mono() - const Duration(seconds: 70);
    protRow.answeredMono = m.mono() - const Duration(seconds: 70);
    await m.refreshViewport(trigger: 'resume');
    expect((protRow.humans, protRow.liveHiddenFakes), (0, 0));
  });
}
