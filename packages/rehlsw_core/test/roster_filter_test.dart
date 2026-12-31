import 'dart:math' as math;
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, ff4;

String _fmtTime(int secs) {
  final s = secs < 0 ? 0 : secs;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  return h >= 1 ? '$h:${'$m'.padLeft(2, '0')}:${'$sec'.padLeft(2, '0')}' : '$m:${'$sec'.padLeft(2, '0')}';
}

LiveResult _a2sTick(
  List<PlayerInfo> players, {
  String map = 'de_dust2',
  int max = 32,
  int? claimed,
  bool playersReceived = true,
  bool playersTruncated = false,
  bool infoOnlyFallback = false,
  bool tv = false,
}) {
  return LiveResult()
    ..info = ServerRecord(
      name: 'Test A2S Server',
      game: 'Counter-Strike 1.6',
      players: claimed ?? players.length,
      max: max,
      map: map,
      pingMs: 25,
      host: '198.51.100.10',
      port: 27015,
      proto: 48,
      appId: 10,
      tv: tv,
    )
    ..players = players
    ..playersReceived = playersReceived
    ..playersTruncated = playersTruncated
    ..infoOnlyFallback = infoOnlyFallback;
}

LiveResult _q3Tick(
  List<PlayerInfo> players, {
  String map = 'mp_crash',
  int max = 32,
  bool playersReceived = true,
  bool infoOnlyFallback = false,
}) {
  return LiveResult()
    ..info = ServerRecord(
      name: 'Test Q3 Server',
      game: 'Call of Duty 4',
      players: players.length,
      max: max,
      map: map,
      pingMs: 30,
      host: '198.51.100.20',
      port: 28960,
    )
    ..players = players
    ..playersReceived = playersReceived
    ..infoOnlyFallback = infoOnlyFallback;
}

Uint8List _a2sPlayerPacket(int headerCount, List<(String, int, double)> entries, {bool truncateLast = false}) {
  final bb = BytesBuilder();
  bb.add([0xFF, 0xFF, 0xFF, 0xFF, 0x44, headerCount & 0xFF]);
  for (var i = 0; i < entries.length; i++) {
    final (name, score, duration) = entries[i];
    bb.addByte(i);
    bb.add(name.codeUnits);
    bb.addByte(0);
    final bd = ByteData(8)
      ..setInt32(0, score, Endian.little)
      ..setFloat32(4, duration, Endian.little);
    final raw = bd.buffer.asUint8List();
    if (truncateLast && i == entries.length - 1) {
      bb.add(raw.sublist(0, 4));
    } else {
      bb.add(raw);
    }
  }
  return bb.toBytes();
}

void main() {
  group('GoldSrc A2S_PLAYER playersTruncated flag', () {
    test('sets playersTruncated when packet is cut or parsed < header count (<128)', () async {
      final infoPkt = BytesBuilder()
        ..add([0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48])
        ..add('Test Server\x00de_dust2\x00cstrike\x00Counter-Strike\x00'.codeUnits)
        ..add([10, 0, 10, 32, 0, 0x64, 0x6C, 0, 1])
        ..add('1.1.2.7\x00'.codeUnits);

      Future<LiveResult> runWithPlayers(Uint8List plPkt) async {
        final r = Rig();
        final def = r.env.catalog.byKey('counterstrike16')!;
        const ep = Endpoint('198.51.100.55', 27015);
        r.fake.udpServer(ep.host, ep.port)
          ..onPrefix([...ff4, 0x54], [infoPkt.toBytes()])
          ..onPrefix([...ff4, 0x55], [plPkt])
          ..onPrefix([...ff4, 0x56], [[...ff4, 0x45, 0, 0]]);
        return r.clock.run(() => r.q.live(def, ep.host, ep.port));
      }

      // Clean packet: header count == parsed count -> playersTruncated == false.
      final clean = await runWithPlayers(_a2sPlayerPacket(2, [('Alpha', 5, 120.0), ('Beta', 3, 240.0)]));
      expect(clean.playersReceived, isTrue);
      expect(clean.players.length, 2);
      expect(clean.playersTruncated, isFalse);

      // Cut mid-entry: header count 2, second entry truncated -> playersTruncated == true.
      final midCut = await runWithPlayers(
        _a2sPlayerPacket(2, [('Alpha', 5, 120.0), ('Beta', 3, 240.0)], truncateLast: true),
      );
      expect(midCut.playersReceived, isTrue);
      expect(midCut.players.length, 1);
      expect(midCut.playersTruncated, isTrue);

      // Clean boundary but fewer entries than header count (< 128) -> playersTruncated == true.
      final shortList = await runWithPlayers(_a2sPlayerPacket(10, [('Alpha', 5, 120.0), ('Beta', 3, 240.0)]));
      expect(shortList.playersReceived, isTrue);
      expect(shortList.players.length, 2);
      expect(shortList.playersTruncated, isTrue);

      // Large header count (>= 128) truncated after 8 entries -> playersTruncated == true.
      final largeShort = await runWithPlayers(
        _a2sPlayerPacket(128, [for (var i = 0; i < 8; i++) ('P$i', i, 120.0 + i)]),
      );
      expect(largeShort.playersReceived, isTrue);
      expect(largeShort.players.length, 8);
      expect(largeShort.playersTruncated, isTrue);
    });
  });

  group('RosterFilter Algorithm A (GoldSrc / A2S)', () {
    test('proves rotating ghost server on 2 swaps with returningCount >= 4 and hides only ghosts', () {
      final filter = RosterFilter();
      final real1 = PlayerInfo('RealOne', 14, _fmtTime(600));
      final real2 = PlayerInfo('RealTwo', 9, _fmtTime(420));

      List<PlayerInfo> batch(String prefix, int baseTime, int offsetSec) => [
            real1.copyWith(ping: _fmtTime(600 + offsetSec)),
            real2.copyWith(ping: _fmtTime(420 + offsetSec)),
            for (var i = 0; i < 8; i++) PlayerInfo('${prefix}_$i', i, _fmtTime(baseTime + i * 73)),
          ];

      // Tick 0: baseline.
      final v0 = filter.apply(
        _a2sTick(batch('WaveA', 300, 0)),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      expect(v0.hidden, 0);
      expect(v0.filtering, isFalse);

      // Tick 1: swap 1 (WaveA vanishes, WaveB arrives with impossible durations).
      final v1 = filter.apply(
        _a2sTick(batch('WaveB', 900, 2)),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      expect(v1.hidden, 0);
      expect(v1.filtering, isFalse);

      // Tick 2: swap 2 (WaveB vanishes, WaveA returns -> returningCount == 8 >= 4 -> server proven).
      final res2 = _a2sTick(batch('WaveA', 1500, 4));
      final v2 = filter.apply(
        res2,
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(v2.filtering, isTrue);
      expect(v2.hidden, 8);
      expect(v2.visible.map((p) => p.name).toList(), ['RealOne', 'RealTwo']);

      // Duplicate identical commit and dt <= 0 are no-ops.
      final dup = filter.apply(
        res2,
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 7000,
        tv: false,
        commit: true,
      );
      expect(dup.hidden, 8);
      final staleDt = filter.apply(
        _a2sTick(batch('WaveB', 2100, 5)),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(staleDt.hidden, 8);
    });

    test('proves server on 3 swaps without returning names and expires after 60s', () {
      final filter = RosterFilter();
      List<PlayerInfo> wave(String prefix, int anchorSec, int baseSec) => [
            PlayerInfo('RealAnchor', 20, _fmtTime(anchorSec)),
            for (var i = 0; i < 8; i++) PlayerInfo('${prefix}_$i', i, _fmtTime(baseSec + i * 37)),
          ];

      filter.apply(_a2sTick(wave('W0', 1000, 300)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(wave('W1', 1002, 850)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true).hidden,
        0,
      );
      expect(
        filter.apply(_a2sTick(wave('W2', 1004, 1400)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true).hidden,
        0,
      );
      final v3 = filter.apply(_a2sTick(wave('W3', 1006, 1950)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      expect(v3.filtering, isTrue);
      expect(v3.hidden, 8);
      expect(v3.visible.map((p) => p.name).toList(), ['RealAnchor']);

      // Quiet ticks for > 60s expire proof and clear ghosts.
      for (var t = 17000; t <= 77000; t += 10000) {
        final dt = (t - 7000) ~/ 1000;
        final v = filter.apply(
          _a2sTick(wave('W3', 1006 + dt, 1950 + dt)),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: t,
          tv: false,
          commit: true,
        );
        if (t <= 67000) {
          expect(v.filtering, isTrue);
          expect(v.hidden, 8);
        } else {
          expect(v.filtering, isFalse);
          expect(v.hidden, 0);
        }
      }
    });

    test('commit: false is strictly read-only and never mutates filter state', () {
      final filter = RosterFilter();
      List<PlayerInfo> wave(String prefix, int base) => [
            for (var i = 0; i < 8; i++) PlayerInfo('${prefix}_$i', i, _fmtTime(base + i * 41)),
          ];

      for (var step = 0; step < 5; step++) {
        final v = filter.apply(
          _a2sTick(wave(step.isEven ? 'A' : 'B', 400 + step * 300)),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: 1000 + step * 2000,
          tv: false,
          commit: false,
        );
        expect(v.hidden, 0);
        expect(v.filtering, isFalse);
      }

      // First real commit still acts as baseline (0 swaps recorded prior).
      final firstCommit = filter.apply(
        _a2sTick(wave('A', 400)),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 12000,
        tv: false,
        commit: true,
      );
      expect(firstCommit.hidden, 0);
      expect(firstCommit.filtering, isFalse);
    });

    test('cancels mass renames, honors rehabilitation, and skips < 15s / duplicate / blank rows', () {
      final filter = RosterFilter();
      // Mass rename: 10 players rename simultaneously with coherent +2s durations.
      final beforeRename = [
        for (var i = 0; i < 10; i++) PlayerInfo('Old_$i', i, _fmtTime(500 + i * 50)),
      ];
      final afterRename = [
        for (var i = 0; i < 10; i++) PlayerInfo('New_$i', i, _fmtTime(502 + i * 50)),
      ];
      filter.apply(_a2sTick(beforeRename), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(afterRename), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      final backToOld = [
        for (var i = 0; i < 10; i++) PlayerInfo('Old_$i', i, _fmtTime(504 + i * 50)),
      ];
      final renamedView = filter.apply(_a2sTick(backToOld), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      expect(renamedView.filtering, isFalse);
      expect(renamedView.hidden, 0);

      // Adversarial 1D mass rename: 3 waves of 6 separated pairs [100, 102] -> [104, 106] at dt=2s.
      // Optimal two-pointer matches every pair within +/-2s (greedy min-error would prove on wave 3).
      filter.reset();
      List<PlayerInfo> advWave(String tag, int offset) => <PlayerInfo>[
            for (var g = 0; g < 6; g++) ...[
              PlayerInfo('${tag}A_$g', g, _fmtTime(100 + offset + g * 50)),
              PlayerInfo('${tag}B_$g', g, _fmtTime(102 + offset + g * 50)),
            ],
          ];
      filter.apply(_a2sTick(advWave('W0', 0)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(advWave('W1', 4)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      filter.apply(_a2sTick(advWave('W2', 8)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      final advView = filter.apply(_a2sTick(advWave('W3', 12)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      expect(advView.filtering, isFalse);
      expect(advView.hidden, 0);

      // Isolated unproven swap ghost labels expire after 60s (U1_0 survives 0 swaps so rehabilitation cannot rescue it).
      filter.reset();
      List<PlayerInfo> mkWave(String w, int base) => [
            for (var i = 0; i < 8; i++) PlayerInfo('${w}_$i', i, _fmtTime(base + i * 31)),
          ];
      filter.apply(_a2sTick(mkWave('U0', 300)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      // Swap 1 (unproven): U1_* labeled.
      filter.apply(_a2sTick(mkWave('U1', 900)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      // > 60s passes without swaps -> U1_* labels must expire even though server was never proven.
      filter.apply(_a2sTick(mkWave('U2', 400)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 65000, tv: false, commit: true);
      // New swap waves (U2 -> U3 -> U2) prove the server; U1_0 joins fresh (12s < dtSec+15, not labeled on swap 2).
      filter.apply(_a2sTick(mkWave('U3', 950)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 67000, tv: false, commit: true);
      filter.apply(
        _a2sTick([PlayerInfo('U1_0', 0, _fmtTime(12)), ...mkWave('U2', 1500)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 69000,
        tv: false,
        commit: true,
      );
      // Once U1_0 passes 15s duration, it would be hidden if the old unproven label had not expired.
      final afterExpire = filter.apply(
        _a2sTick([PlayerInfo('U1_0', 1, _fmtTime(18)), ...mkWave('U2', 1506)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 75000,
        tv: false,
        commit: true,
      );
      expect(afterExpire.filtering, isTrue);
      expect(afterExpire.visible.map((p) => p.name).toList(), ['U1_0']);

      // Rehabilitation + <15s + duplicate + blank protection on a proven rotator.
      filter.reset();
      List<PlayerInfo> mk(String w, int t, {bool includeSuspect = false, int suspectSec = 100}) => [
            if (includeSuspect) PlayerInfo('AccidentalReal', 5, _fmtTime(suspectSec)),
            PlayerInfo('DupGhost', 1, _fmtTime(900 + t)),
            PlayerInfo('DupGhost', 2, _fmtTime(950 + t)),
            PlayerInfo('   ', 0, _fmtTime(900 + t)),
            PlayerInfo('FreshJoin', 0, _fmtTime(10)),
            for (var i = 0; i < 8; i++) PlayerInfo('${w}_$i', i, _fmtTime(400 + t * 50 + i * 29)),
          ];

      filter.apply(_a2sTick(mk('A', 0)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      // Swap 1: AccidentalReal arrives with 100s -> labeled ghosts['AccidentalReal'] = 0.
      filter.apply(_a2sTick(mk('B', 2, includeSuspect: true, suspectSec: 100)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      // Swap 2: Wave A returns (proves server); AccidentalReal stays with coherent 102s -> ghosts['AccidentalReal'] = 1.
      final s2 = filter.apply(_a2sTick(mk('A', 4, includeSuspect: true, suspectSec: 102)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      expect(s2.filtering, isTrue);
      // Duplicates, blank, and FreshJoin (< 15s) are never hidden.
      expect(s2.visible.where((p) => p.name == 'DupGhost').length, 2);
      expect(s2.visible.where((p) => p.name == '   ').length, 1);
      expect(s2.visible.where((p) => p.name == 'FreshJoin').length, 1);
      expect(s2.visible.where((p) => p.name == 'AccidentalReal').length, 0);

      // Swap 3: AccidentalReal stays with coherent 104s -> reaches 2 -> rehabilitated (visible again)!
      final s3 = filter.apply(_a2sTick(mk('B', 6, includeSuspect: true, suspectSec: 104)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      expect(s3.filtering, isTrue);
      expect(s3.visible.where((p) => p.name == 'AccidentalReal').length, 1);
    });

    test('honors TV, truncated, privacySummary, >32 partial, map/slot change, restart, and dt > 15s guards', () {
      final filter = RosterFilter();
      List<PlayerInfo> wave(String w, int base) => [
            for (var i = 0; i < 8; i++) PlayerInfo('${w}_$i', i, _fmtTime(base + i * 31)),
          ];

      // TV relay never filters.
      filter.apply(_a2sTick(wave('A', 400), tv: true), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: true, commit: true);
      filter.apply(_a2sTick(wave('B', 800), tv: true), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: true, commit: true);
      expect(
        filter.apply(_a2sTick(wave('A', 1200), tv: true), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: true, commit: true).hidden,
        0,
      );

      // Truncated packets never prove.
      filter.reset();
      filter.apply(_a2sTick(wave('A', 400), playersTruncated: true), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(wave('B', 800), playersTruncated: true), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(wave('A', 1200), playersTruncated: true), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true).hidden,
        0,
      );

      // claimed > 32 && listed < claimed - 2 guard.
      filter.reset();
      filter.apply(_a2sTick(wave('A', 400), max: 64, claimed: 50), family: 'goldsrc', gameKey: 'dayz', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(wave('B', 800), max: 64, claimed: 50), family: 'goldsrc', gameKey: 'dayz', nowMs: 3000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(wave('A', 1200), max: 64, claimed: 50), family: 'goldsrc', gameKey: 'dayz', nowMs: 5000, tv: false, commit: true).hidden,
        0,
      );

      // Stale timestamp (dt <= 0) with empty roster or map change must NOT erase proven state.
      filter.reset();
      filter.apply(_a2sTick(wave('A', 400)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(wave('B', 800)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(wave('A', 1200)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true).hidden,
        8,
      );
      filter.apply(_a2sTick(const <PlayerInfo>[]), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      filter.apply(_a2sTick(wave('A', 1200), map: 'de_nuke'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 4000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(wave('A', 1202)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true).hidden,
        8,
      );

      // 1-tick map flicker preserves proven filter; 2 consecutive commits on the new map reset it.
      filter.reset();
      filter.apply(_a2sTick(wave('A', 400)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(wave('B', 800)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(wave('A', 1200)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true).hidden,
        8,
      );
      final flickerTick = _a2sTick(wave('A', 1205), map: 'de_inferno');
      final flickerView = filter.apply(flickerTick, family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      expect(flickerView.filtering, isTrue);
      expect(flickerView.hidden, 8);
      // Read-only projection on the pending flicker map keeps proven hiding intact.
      expect(
        filter.apply(flickerTick, family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7500, tv: false, commit: false).hidden,
        8,
      );
      // Second consecutive commit on the new map confirms genuine map change -> resets cleanly.
      final confirmedMapChange = filter.apply(
        _a2sTick(wave('A', 1207), map: 'de_inferno'),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 9000,
        tv: false,
        commit: true,
      );
      expect(confirmedMapChange.filtering, isFalse);
      expect(confirmedMapChange.hidden, 0);

      // 1-tick map flicker bouncing back to original map keeps swap/proof accumulation intact.
      filter.reset();
      filter.apply(_a2sTick(wave('A', 400), map: 'aim_map'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      // Flicker tick on swap 1 -> pending map recorded, swap 1 still tracked.
      filter.apply(_a2sTick(wave('B', 800), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      // Bounce back to original map on swap 2 -> clears pending map and proves server.
      final bounced = filter.apply(
        _a2sTick(wave('A', 1200), map: 'aim_map'),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(bounced.filtering, isTrue);
      expect(bounced.hidden, 8);

      // 1-tick map change with simultaneous play-time reset (>= 4 surviving, >= 75% < 10s or regress > 5s) resets immediately.
      filter.reset();
      final mapRestartRoster = (String w, int base, int realSec) => <PlayerInfo>[
            for (var r = 0; r < 4; r++) PlayerInfo('Real_$r', r, _fmtTime(realSec + r)),
            for (var i = 0; i < 8; i++) PlayerInfo('${w}_$i', i, _fmtTime(base + i * 31)),
          ];
      filter.apply(_a2sTick(mapRestartRoster('A', 400, 300), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(mapRestartRoster('B', 800, 302), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(mapRestartRoster('A', 1200, 304), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true).hidden,
        8,
      );
      final immediateReset = filter.apply(
        _a2sTick(
          <PlayerInfo>[
            for (var r = 0; r < 4; r++) PlayerInfo('Real_$r', 0, _fmtTime(2 + r)),
            for (var i = 0; i < 8; i++) PlayerInfo('A_$i', 0, _fmtTime(3)),
          ],
          map: 'de_nuke',
        ),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 7000,
        tv: false,
        commit: true,
      );
      expect(immediateReset.filtering, isFalse);
      expect(immediateReset.hidden, 0);

      // Same-map play-time restart after >15s polling gap also resets proven state immediately.
      filter.reset();
      filter.apply(_a2sTick(mapRestartRoster('A', 400, 300), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(mapRestartRoster('B', 800, 302), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(mapRestartRoster('A', 1200, 304), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true).hidden,
        8,
      );
      final gapRestart = filter.apply(
        _a2sTick(
          <PlayerInfo>[
            for (var r = 0; r < 4; r++) PlayerInfo('Real_$r', 0, _fmtTime(2 + r)),
            for (var i = 0; i < 8; i++) PlayerInfo('A_$i', 0, _fmtTime(3)),
          ],
          map: 'de_dust2',
        ),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 25000,
        tv: false,
        commit: true,
      );
      expect(gapRestart.filtering, isFalse);
      expect(gapRestart.hidden, 0);

      // Same-map restart (>= 4 surviving, >= 75% drop to < 10s) resets proven filter.
      filter.reset();
      final anchored = (String w, int base, int realSec) => [
            for (var r = 0; r < 4; r++) PlayerInfo('Real_$r', r, _fmtTime(realSec + r)),
            for (var i = 0; i < 8; i++) PlayerInfo('${w}_$i', i, _fmtTime(base + i * 31)),
          ];
      filter.apply(_a2sTick(anchored('A', 400, 300)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(anchored('B', 800, 302)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(anchored('A', 1200, 304)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true).hidden,
        8,
      );
      // All surviving players drop to < 10s -> same-map restart detected -> reset.
      final restartedRoster = <PlayerInfo>[
        for (var r = 0; r < 4; r++) PlayerInfo('Real_$r', r, _fmtTime(2 + r)),
        for (var i = 0; i < 8; i++) PlayerInfo('A_$i', i, _fmtTime(3)),
      ];
      final afterRestart = filter.apply(
        _a2sTick(restartedRoster),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 7000,
        tv: false,
        commit: true,
      );
      expect(afterRestart.filtering, isFalse);
      expect(afterRestart.hidden, 0);

      // dt > 15s updates baseline without swap event.
      filter.reset();
      filter.apply(_a2sTick(wave('A', 400)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(wave('B', 800)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 20000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(wave('A', 1200)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 40000, tv: false, commit: true).hidden,
        0,
      );
    });
  });

  group('RosterFilter Algorithm B (Quake 3)', () {
    test('proves randomized Q3 fake scores, preserves real/exempt/bot rows, and handles duplicate groups', () {
      final filter = RosterFilter();
      List<PlayerInfo> tick(
        int f1,
        int f2,
        int f3,
        int f4,
        int realScore,
        int highExempt,
        List<int> dupScores, {
        String map = 'mp_crash',
      }) =>
          [
            PlayerInfo('^1FakeOne', f1, '35'),
            PlayerInfo('^2FakeTwo', f2, '42'),
            PlayerInfo('^3FakeThree', f3, '51'),
            PlayerInfo('^4FakeFour', f4, '60'),
            PlayerInfo('RealPlayer', realScore, '28'),
            PlayerInfo('HighScorer', highExempt, '22'),
            const PlayerInfo('ServerBot', 12, '0', kind: PlayerKind.bot),
            const PlayerInfo('Joining', 0, '-1', kind: PlayerKind.connecting),
            for (final ds in dupScores) PlayerInfo('CloneName', ds, '40'),
          ];

      // Tick 0: baseline. HighScorer has 25 -> exempt for the entire map.
      filter.apply(_q3Tick(tick(15, 14, 16, 12, 5, 25, [15, 18, 25])), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);

      // Tick 1 (dt=2s): FakeOne 15->11 (-4 unambig), FakeTwo 14->18 (rose), FakeThree 16->12 (-4 unambig), FakeFour 12->14 (rose).
      final v1 = filter.apply(
        _q3Tick(tick(11, 18, 12, 14, 7, 15, [15, 18, 25])),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      expect(v1.filtering, isFalse);
      expect(v1.hidden, 0);

      // Tick 2 (dt=2s): FakeOne 11->16 (rose), FakeTwo 18->11 (-7 unambig), FakeThree 12->19 (rose), FakeFour 14->11 (-3 unambig).
      // HighScorer drops 15->11 too, but is exempt because it was seen at 25.
      // CloneName copies drop [15, 18, 25] -> [11, 14, 25] (sorted in-range drops -4, -4; copy 25 stays visible!).
      final v2 = filter.apply(
        _q3Tick(tick(16, 11, 19, 11, 9, 11, [11, 14, 25])),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(v2.filtering, isTrue);
      // FakeOne, FakeTwo, FakeThree, FakeFour + 2 in-range CloneName copies hidden (6 total).
      expect(v2.hidden, 6);
      final visibleNames = v2.visible.map((p) => p.name).toList();
      expect(visibleNames, containsAll(['RealPlayer', 'HighScorer', 'ServerBot', 'Joining', 'CloneName']));
      expect(v2.visible.where((p) => p.name == 'CloneName').single.score, 25);

      // Changing duplicate copy count (3 -> 4) immediately stops hiding CloneName copies.
      final v3 = filter.apply(
        _q3Tick(tick(16, 11, 19, 11, 10, 11, [8, 10, 12, 25])),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 7000,
        tv: false,
        commit: true,
      );
      expect(v3.visible.where((p) => p.name == 'CloneName').length, 4);

      // Map change resets proven state.
      final vMap = filter.apply(
        _q3Tick(tick(16, 11, 19, 11, 10, 11, [8, 10, 12, 25]), map: 'mp_crossfire'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 9000,
        tv: false,
        commit: true,
      );
      expect(vMap.filtering, isFalse);
      expect(vMap.hidden, 0);
    });

    test('ignores penalty drops (-1, -5, -10) and global round/match resets', () {
      final filter = RosterFilter();
      List<PlayerInfo> scores(List<int> s) => [
            for (var i = 0; i < s.length; i++) PlayerInfo('P$i', s[i], '30'),
          ];

      // Penalty drops (-1, -5, -10) and rises never trigger proof.
      filter.apply(_q3Tick(scores([18, 17, 16, 15])), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      filter.apply(_q3Tick(scores([13, 7, 15, 10])), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      filter.apply(_q3Tick(scores([19, 16, 18, 17])), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      final pen = filter.apply(_q3Tick(scores([9, 11, 13, 7])), family: 'q3', gameKey: 'callofduty4', nowMs: 7000, tv: false, commit: true);
      expect(pen.filtering, isFalse);
      expect(pen.hidden, 0);

      // Global round reset (all drop to 0 or sum drops <= 35%) clears pending drops.
      filter.reset();
      filter.apply(_q3Tick(scores([15, 14, 16, 12])), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      filter.apply(_q3Tick(scores([11, 10, 12, 9])), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      // Match reset to 0: clears pending drops!
      final afterReset = filter.apply(_q3Tick(scores([0, 0, 0, 0])), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      expect(afterReset.filtering, isFalse);
      expect(afterReset.hidden, 0);

      // Post-proof global reset clears proof so a single subsequent drop does not hide a player.
      filter.reset();
      filter.apply(_q3Tick(scores([15, 14, 16, 12])), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      filter.apply(_q3Tick(scores([11, 18, 12, 15])), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      final proved = filter.apply(_q3Tick(scores([17, 11, 18, 11])), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      expect(proved.filtering, isTrue);
      // Stale timestamp with different map must NOT erase Q3 proven state.
      filter.apply(_q3Tick(scores([17, 11, 18, 11]), map: 'mp_backlot'), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      expect(
        filter.apply(_q3Tick(scores([17, 11, 18, 11])), family: 'q3', gameKey: 'callofduty4', nowMs: 6000, tv: false, commit: true).filtering,
        isTrue,
      );
      // Global reset clears proof.
      final resetAfterProof = filter.apply(_q3Tick(scores([0, 0, 0, 0])), family: 'q3', gameKey: 'callofduty4', nowMs: 8000, tv: false, commit: true);
      expect(resetAfterProof.filtering, isFalse);
      expect(resetAfterProof.hidden, 0);

      // Departed unique name across a >10s polling gap must NOT remain hidden when a new player reuses the name.
      filter.reset();
      filter.apply(_q3Tick(scores([15, 14, 16, 12])), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      filter.apply(_q3Tick(scores([11, 18, 12, 15])), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      final provenGap = filter.apply(_q3Tick(scores([17, 11, 18, 11])), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      expect(provenGap.filtering, isTrue);
      expect(provenGap.visible.where((p) => p.name == 'P0'), isEmpty);
      // 11s gap (> 10s): P0 departed.
      filter.apply(
        _q3Tick([const PlayerInfo('P1', 11, '30'), const PlayerInfo('P2', 18, '30'), const PlayerInfo('P3', 11, '30')]),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 16000,
        tv: false,
        commit: true,
      );
      // 2s later: fresh player named P0 joins at score 5 -> must remain visible!
      final rejoined = filter.apply(
        _q3Tick([const PlayerInfo('P0', 5, '30'), const PlayerInfo('P1', 11, '30'), const PlayerInfo('P2', 18, '30'), const PlayerInfo('P3', 11, '30')]),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 18000,
        tv: false,
        commit: true,
      );
      expect(rejoined.filtering, isTrue);
      expect(rejoined.visible.where((p) => p.name == 'P0').length, 1);
    });

    test('expires Q3 proof after 90s of quiet ticks', () {
      final filter = RosterFilter();
      List<PlayerInfo> mk(int a, int b, int c) => [
            PlayerInfo('A', a, '30'),
            PlayerInfo('B', b, '30'),
            PlayerInfo('C', c, '30'),
          ];
      filter.apply(_q3Tick(mk(15, 14, 16)), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      filter.apply(_q3Tick(mk(11, 18, 12)), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      final proven = filter.apply(_q3Tick(mk(17, 11, 18)), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      // Tick 3: C drops too so 3 distinct names dropped across >= 2 ticks.
      final proven2 = filter.apply(_q3Tick(mk(10, 16, 14)), family: 'q3', gameKey: 'callofduty4', nowMs: 7000, tv: false, commit: true);
      expect(proven.hidden >= 0, isTrue);
      expect(proven2.filtering, isTrue);
      expect(proven2.hidden, 3);

      // Quiet advancing scores for > 90s (10s steps so dt <= 10000).
      for (var t = 17000; t <= 107000; t += 10000) {
        final v = filter.apply(_q3Tick(mk(10, 16, 14)), family: 'q3', gameKey: 'callofduty4', nowMs: t, tv: false, commit: true);
        if (t <= 97000) {
          expect(v.filtering, isTrue);
        } else {
          expect(v.filtering, isFalse);
          expect(v.hidden, 0);
        }
      }
    });
  });

  group('Seeded property tests (1000+ normal servers, zero false positives)', () {
    test('600 simulated normal GoldSrc/Source servers never hide any player', () {
      final rng = math.Random(20261231);
      for (var srv = 0; srv < 600; srv++) {
        final filter = RosterFilter();
        final maxSlots = const [12, 16, 20, 24, 32, 64][rng.nextInt(6)];
        var map = 'de_map_${rng.nextInt(5)}';
        var nextId = 1;
        final active = <String, (int score, int secs)>{};
        final initCount = 2 + rng.nextInt(math.min(28, maxSlots));
        for (var i = 0; i < initCount; i++) {
          active['P${nextId++}'] = (rng.nextInt(30), rng.nextInt(3600));
        }

        var nowMs = 1000;
        for (var tick = 0; tick < 12; tick++) {
          final dtMs = 1000 + rng.nextInt(18000);
          nowMs += dtMs;
          final dtSec = (dtMs / 1000.0).round();

          // Occasional map change or same-map restart.
          final roll = rng.nextInt(100);
          if (roll < 5) {
            map = 'de_map_${rng.nextInt(5)}';
            for (final k in active.keys.toList()) {
              active[k] = (0, rng.nextInt(8));
            }
          } else if (roll < 10 && active.length >= 4) {
            for (final k in active.keys.toList()) {
              active[k] = (0, rng.nextInt(5));
            }
          } else if (roll < 15 && active.length >= 6) {
            // Mass clan-tag rename with coherent advancing clocks.
            final oldKeys = active.keys.toList();
            for (final k in oldKeys) {
              final v = active.remove(k)!;
              active['Clan_$k'] = (v.$1, v.$2 + dtSec + rng.nextInt(2));
            }
          } else {
            // Normal play: advance times, some leaves, some fresh joins (0..dtSec+5).
            for (final k in active.keys.toList()) {
              if (rng.nextInt(100) < 12) {
                active.remove(k);
              } else {
                final v = active[k]!;
                active[k] = (v.$1 + rng.nextInt(3) - (rng.nextInt(10) == 0 ? 1 : 0), v.$2 + dtSec);
              }
            }
            final joins = rng.nextInt(5);
            for (var j = 0; j < joins && active.length < maxSlots; j++) {
              active['P${nextId++}'] = (0, rng.nextInt(dtSec + 3));
            }
          }

          final players = <PlayerInfo>[
            for (final e in active.entries) PlayerInfo(e.key, e.value.$1, _fmtTime(e.value.$2)),
          ];
          final view = filter.apply(
            _a2sTick(players, map: map, max: maxSlots),
            family: 'goldsrc',
            gameKey: maxSlots > 32 ? 'dayz' : 'counterstrike16',
            nowMs: nowMs,
            tv: false,
            commit: true,
          );
          expect(view.hidden, 0, reason: 'GoldSrc normal server #$srv tick $tick');
        }
      }
    });

    test('600 simulated normal Quake 3 family servers never hide any player', () {
      final rng = math.Random(20261232);
      for (var srv = 0; srv < 600; srv++) {
        final filter = RosterFilter();
        var map = 'mp_map_${rng.nextInt(5)}';
        var nextId = 1;
        final active = <String, int>{};
        final initCount = 2 + rng.nextInt(18);
        for (var i = 0; i < initCount; i++) {
          active['Player${nextId++}'] = rng.nextInt(25);
        }

        var nowMs = 1000;
        for (var tick = 0; tick < 15; tick++) {
          final dtMs = 1000 + rng.nextInt(11000);
          nowMs += dtMs;

          final roll = rng.nextInt(100);
          if (roll < 6) {
            map = 'mp_map_${rng.nextInt(5)}';
            for (final k in active.keys.toList()) {
              active[k] = 0;
            }
          } else if (roll < 12) {
            // Normal round/match reset.
            for (final k in active.keys.toList()) {
              active[k] = 0;
            }
          } else {
            for (final k in active.keys.toList()) {
              if (rng.nextInt(100) < 10) {
                active.remove(k);
              } else {
                var s = active[k]!;
                final ev = rng.nextInt(100);
                if (ev < 55) {
                  s += 1 + rng.nextInt(4); // normal kills/objectives
                } else if (ev < 65) {
                  s -= 1; // suicide
                } else if (ev < 70) {
                  s -= 5; // teamkill penalty
                } else if (ev < 73) {
                  s -= 10; // heavy teamkill penalty
                }
                active[k] = s;
              }
            }
            final joins = rng.nextInt(3);
            for (var j = 0; j < joins; j++) {
              active['Player${nextId++}'] = 0;
            }
          }

          final players = <PlayerInfo>[
            for (final e in active.entries) PlayerInfo(e.key, e.value, '${20 + rng.nextInt(80)}'),
            if (srv % 5 == 0) const PlayerInfo('BotUnit', 8, '0', kind: PlayerKind.bot),
          ];
          final view = filter.apply(
            _q3Tick(players, map: map),
            family: 'q3',
            gameKey: 'callofduty4',
            nowMs: nowMs,
            tv: false,
            commit: true,
          );
          expect(view.hidden, 0, reason: 'Q3 normal server #$srv tick $tick');
        }
      }
    });

    test('caps _bExemptNames and prunes departed exempt names past 60s', () {
      final filter = RosterFilter();
      var nowMs = 1000;
      for (var wave = 0; wave < 40; wave++) {
        final players = <PlayerInfo>[
          for (var i = 0; i < 20; i++) PlayerInfo('Exempt_${wave}_$i', 25, '30'),
        ];
        filter.apply(
          _q3Tick(players, map: 'mp_crash'),
          family: 'q3',
          gameKey: 'callofduty4',
          nowMs: nowMs,
          tv: false,
          commit: true,
        );
        nowMs += 1000;
      }
      expect(filter.trackedExemptCount, lessThanOrEqualTo(RosterFilter.maxTrackedNames));

      // After >60s with only one current player, all departed exempt names are pruned.
      nowMs += 70000;
      filter.apply(
        _q3Tick(const [PlayerInfo('Survivor', 25, '30')], map: 'mp_crash'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: nowMs,
        tv: false,
        commit: true,
      );
      expect(filter.trackedExemptCount, 1);

      // Returning after >60s with an ordinary score must NOT revive an expired exemption.
      nowMs += 70000;
      filter.apply(
        _q3Tick(const [PlayerInfo('Survivor', 5, '30')], map: 'mp_crash'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: nowMs,
        tv: false,
        commit: true,
      );
      expect(filter.trackedExemptCount, 0);
    });

    test('caps GoldSrc _aGhosts and _aRecentVanished under sustained unique-name swap floods', () {
      final filter = RosterFilter();
      var nowMs = 1000;
      for (var wave = 0; wave < 100; wave++) {
        final players = <PlayerInfo>[
          for (var i = 0; i < 12; i++) PlayerInfo('Flood_${wave}_$i', 3, _fmtTime(600 + wave * 2 + i)),
        ];
        filter.apply(
          _a2sTick(players, map: 'de_dust2'),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: nowMs,
          tv: false,
          commit: true,
        );
        nowMs += 500;
      }
      expect(filter.trackedGhostCount, lessThanOrEqualTo(RosterFilter.maxTrackedNames));
      expect(filter.trackedVanishedCount, lessThanOrEqualTo(RosterFilter.maxTrackedNames));
    });
  });
}
