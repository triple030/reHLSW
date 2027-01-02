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

      // Clean record boundary with parsed >= 128 still < header count -> playersTruncated == true.
      final over128Short = await runWithPlayers(
        _a2sPlayerPacket(129, [for (var i = 0; i < 128; i++) ('P$i', i, 120.0 + i)]),
      );
      expect(over128Short.playersReceived, isTrue);
      expect(over128Short.players.length, 128);
      expect(over128Short.playersTruncated, isTrue);
    });
  });

  group('FakePlayerFilter Algorithm A (GoldSrc / A2S)', () {
    test('proves rotating ghost server on 2 swaps with returningCount >= 4 and hides only ghosts', () {
      final filter = FakePlayerFilter();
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
      final filter = FakePlayerFilter();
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
      final filter = FakePlayerFilter();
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
      final filter = FakePlayerFilter();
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
      final filter = FakePlayerFilter();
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

      // claimed > 32 && listed < claimed - 2 guard on an A2S-eligible 64-slot game.
      filter.reset();
      filter.apply(_a2sTick(wave('A', 400), max: 64, claimed: 50), family: 'goldsrc', gameKey: 'cs_source', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(wave('B', 800), max: 64, claimed: 50), family: 'goldsrc', gameKey: 'cs_source', nowMs: 3000, tv: false, commit: true);
      expect(
        filter.apply(_a2sTick(wave('A', 1200), max: 64, claimed: 50), family: 'goldsrc', gameKey: 'cs_source', nowMs: 5000, tv: false, commit: true).hidden,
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

      // 1-tick map flicker bouncing back to original map never learns spoof evidence on mismatched-map ticks
      // (blocks alternating A -> B -> A cached snapshots from proving a clean server).
      filter.reset();
      filter.apply(_a2sTick(wave('A', 400), map: 'aim_map'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      filter.apply(_a2sTick(wave('B', 800), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      final bounced = filter.apply(
        _a2sTick(wave('A', 1200), map: 'aim_map'),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(bounced.filtering, isFalse);
      expect(bounced.hidden, 0);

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

  group('FakePlayerFilter Algorithm B (Quake 3)', () {
    test('proves randomized Q3 fake scores, preserves real/exempt/bot rows, and handles duplicate groups', () {
      final filter = FakePlayerFilter();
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

      // Tick 1 (dt=2s): FakeOne 15->11 (-4 unambig), FakeTwo 14->18 (rose), FakeThree 16->12 (-4 unambig), FakeFour 12->15 (rose).
      final v1 = filter.apply(
        _q3Tick(tick(11, 18, 12, 15, 7, 15, [15, 18, 25])),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      expect(v1.filtering, isFalse);
      expect(v1.hidden, 0);

      // Tick 2 (dt=2s): FakeOne 11->16 (rose), FakeTwo 18->11 (-7 unambig), FakeThree 12->19 (rose), FakeFour 15->11 (-4 unambig).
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
      final filter = FakePlayerFilter();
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
      final filter = FakePlayerFilter();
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
        final filter = FakePlayerFilter();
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
            gameKey: maxSlots > 32 ? 'cs_source' : 'counterstrike16',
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
        final filter = FakePlayerFilter();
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
      final filter = FakePlayerFilter();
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
      expect(filter.trackedExemptCount, lessThanOrEqualTo(FakePlayerFilter.maxTrackedNames));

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
      final filter = FakePlayerFilter();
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
      expect(filter.trackedGhostCount, lessThanOrEqualTo(FakePlayerFilter.maxTrackedNames));
      expect(filter.trackedVanishedCount, lessThanOrEqualTo(FakePlayerFilter.maxTrackedNames));
    });
  });

  group('FakePlayerFilter v2 precision, eligibility, split-clock, fast Q3, and adversarial suite', () {
    test('wire float32 duration plumbing preserves valid floats, fails closed on invalid floats, and omits JSON', () async {
      final infoPkt = BytesBuilder()
        ..add([0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48])
        ..add('Float Wire Server\x00de_dust2\x00cstrike\x00Counter-Strike\x00'.codeUnits)
        ..add([10, 0, 5, 32, 0, 0x64, 0x6C, 0, 1])
        ..add('1.1.2.7\x00'.codeUnits);
      final plPkt = _a2sPlayerPacket(5, [
        ('Valid', 4, 123.75),
        ('NanPlayer', 1, double.nan),
        ('InfPlayer', 1, double.infinity),
        ('NegPlayer', 1, -5.0),
        ('HugePlayer', 1, 2e9),
      ]);

      final r = Rig();
      final def = r.env.catalog.byKey('counterstrike16')!;
      const ep = Endpoint('198.51.100.77', 27015);
      r.fake.udpServer(ep.host, ep.port)
        ..onPrefix([...ff4, 0x54], [infoPkt.toBytes()])
        ..onPrefix([...ff4, 0x55], [plPkt])
        ..onPrefix([...ff4, 0x56], [[...ff4, 0x45, 0, 0]]);
      final res = await r.clock.run(() => r.q.live(def, ep.host, ep.port));
      expect(res.players.length, 5);
      expect(res.players[0].durationSec, closeTo(123.75, 0.01));
      expect(res.players[1].durationSec!.isNaN, isTrue);
      expect(res.players[2].durationSec!.isNaN, isTrue);
      expect(res.players[3].durationSec!.isNaN, isTrue);
      expect(res.players[4].durationSec!.isNaN, isTrue);

      // copyWith and LiveResult.clean preserve durationSec; toJson omits it.
      final copied = res.players[0].copyWith(score: 9);
      expect(copied.durationSec, closeTo(123.75, 0.01));
      expect(copied.toJson().containsKey('durationSec'), isFalse);
      res.clean();
      expect(res.players[0].durationSec, closeTo(123.75, 0.01));
      expect(res.players[2].durationSec!.isNaN, isTrue);

      // T5: invalid wire floats fail closed in FakePlayerFilter (never trigger impossible arrivals).
      final filter = FakePlayerFilter();
      for (var step = 0; step < 5; step++) {
        final badPlayers = <PlayerInfo>[
          for (var i = 0; i < 8; i++)
            PlayerInfo('Bad_${step}_$i', i, '16666666:40:00', durationSec: double.nan),
        ];
        final v = filter.apply(
          _a2sTick(badPlayers),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: 1000 + step * 2000,
          tv: false,
          commit: true,
        );
        expect(v.hidden, 0);
        expect(filter.trackedGhostCount, 0);
      }
    });

    test('supportsA2s and supports use positive game capability allowlist defaulting unknown games to limitsOnly', () {
      const excluded = <String>[
        'rust',
        'killingfloor2',
        'spaceengineers',
        'dayz',
        '7daystodie',
        'barotrauma',
        'valheim',
        'halflife_won',
        'projectzomboid',
        'arma3',
        'hellletloose',
        'unturned',
        'vrising',
        'quakelive',
        'unknown_new_game',
      ];
      const eligible = <String>[
        'counterstrike16',
        'cs_cz',
        'halflife_steam',
        'dod_13',
        'tfc',
        'svencoop',
        'counterstrike2',
        'cs_source',
        'teamfortress2',
        'left4dead2',
        'garrysmod',
        'insurgency',
        'nmrih',
      ];

      for (final key in excluded) {
        expect(FakePlayerFilter.supportsA2s('goldsrc', key), isFalse, reason: key);
        expect(FakePlayerFilter.supportsA2s('source', ' ${key.toUpperCase()} '), isFalse, reason: key);
        expect(FakePlayerFilter.supports('goldsrc', key), isFalse, reason: key);
      }
      for (final key in eligible) {
        expect(FakePlayerFilter.supportsA2s('goldsrc', key), isTrue, reason: key);
        expect(FakePlayerFilter.supportsA2s('source', key), isTrue, reason: key);
        expect(FakePlayerFilter.supports('goldsrc', key), isTrue, reason: key);
      }
      expect(FakePlayerFilter.supports('q3', 'callofduty4'), isTrue);
      expect(FakePlayerFilter.supports('q3', 'quake3'), isTrue);
      expect(FakePlayerFilter.supports('q3', 'unknown_q3_mod'), isFalse);
      expect(FakePlayerFilter.supports('gs1', 'ut99'), isFalse);

      // Excluded games never filter even under bulk rotating arrivals.
      List<PlayerInfo> wave(String w, int base) => [
            for (var i = 0; i < 8; i++) PlayerInfo('${w}_$i', i, _fmtTime(base + i * 31)),
          ];
      for (final key in excluded) {
        final filter = FakePlayerFilter();
        filter.apply(_a2sTick(wave('A', 400)), family: 'goldsrc', gameKey: key, nowMs: 1000, tv: false, commit: true);
        filter.apply(_a2sTick(wave('B', 900)), family: 'goldsrc', gameKey: key, nowMs: 3000, tv: false, commit: true);
        final v = filter.apply(_a2sTick(wave('A', 1400)), family: 'goldsrc', gameKey: key, nowMs: 5000, tv: false, commit: true);
        expect(v.filtering, isFalse, reason: key);
        expect(v.hidden, 0, reason: key);
      }

      // Flat server-uptime player arrivals on killingfloor2 and spaceengineers hide 0 players (0% FP).
      for (final key in const <String>['killingfloor2', 'spaceengineers']) {
        final filter = FakePlayerFilter();
        List<PlayerInfo> flatUptimeRoster(List<String> names, double uptimeSec) => [
              for (var i = 0; i < names.length; i++)
                PlayerInfo(names[i], i, _fmtTime(uptimeSec.floor()), durationSec: uptimeSec),
            ];

        var nowMs = 1000;
        var uptime = 3600.0;
        final waves = <List<String>>[
          ['P1', 'P2', 'P3', 'P4', 'P5', 'P6'],
          ['P1', 'P2', 'JoinA1', 'JoinA2', 'JoinA3', 'JoinA4'],
          ['P1', 'P2', 'JoinB1', 'JoinB2', 'JoinB3', 'JoinB4'],
          ['P1', 'P2', 'JoinA1', 'JoinA2', 'JoinA3', 'JoinA4'],
        ];
        for (final roster in waves) {
          final v = filter.apply(
            _a2sTick(flatUptimeRoster(roster, uptime)),
            family: 'goldsrc',
            gameKey: key,
            nowMs: nowMs,
            tv: false,
            commit: true,
          );
          expect(v.filtering, isFalse, reason: '$key at $nowMs');
          expect(v.hidden, 0, reason: '$key at $nowMs');
          expect(v.visible.length, roster.length, reason: '$key at $nowMs');
          nowMs += 2000;
          uptime += 2.0;
        }
      }
    });

    test('A2S split-clock propagation locks 100% of proxy suffix at both 1.05s and 2.0s polling with 0 real FP', () {
      for (final stepMs in const <int>[1050, 2000]) {
        final filter = FakePlayerFilter();
        final realNames = [for (var i = 0; i < 8; i++) 'Real_$i'];
        final proxyPool = [for (var i = 0; i < 24; i++) 'Proxy_$i'];
        final realBase = [for (var i = 0; i < 8; i++) 400.0 + i * 37.5];
        final proxyBase = [for (var i = 0; i < 24; i++) 800.0 + i * 19.25];

        var nowMs = 1000;
        var lastHidden = 0;
        var lastVisibleNames = <String>[];
        for (var tick = 0; tick < 15; tick++) {
          final elapsed = (nowMs - 1000) / 1000.0;
          // Real players advance smoothly; proxy suffix steps on 4s epochs and drops/regrows 4 ghosts periodically.
          final proxyEpoch = (elapsed / 4.0).floor() * 4.0;
          final activeProxyCount = (tick % 4 == 1) ? 18 : 24;
          final players = <PlayerInfo>[
            for (var i = 0; i < realNames.length; i++)
              PlayerInfo(
                realNames[i],
                10 + i,
                _fmtTime((realBase[i] + elapsed).floor()),
                durationSec: realBase[i] + elapsed,
              ),
            for (var i = 0; i < activeProxyCount; i++)
              PlayerInfo(
                proxyPool[i],
                i,
                _fmtTime((proxyBase[i] + proxyEpoch).floor()),
                durationSec: proxyBase[i] + proxyEpoch,
              ),
          ];
          final v = filter.apply(
            _a2sTick(players),
            family: 'goldsrc',
            gameKey: 'counterstrike16',
            nowMs: nowMs,
            tv: false,
            commit: true,
          );
          for (final real in realNames) {
            expect(v.visible.any((p) => p.name == real), isTrue, reason: 'stepMs=$stepMs tick=$tick hid $real');
          }
          lastHidden = v.hidden;
          lastVisibleNames = v.visible.map((p) => p.name).toList();
          nowMs += stepMs;
        }
        expect(lastHidden, 24, reason: 'stepMs=$stepMs should lock all 24 proxy ghosts');
        expect(lastVisibleNames, realNames);

        // Hard 180s expiry without new arrival/return events expires proof even if split-clock continues.
        for (var q = 0; q < 20; q++) {
          nowMs += 10000;
          final elapsed = (nowMs - 1000) / 1000.0;
          final proxyEpoch = (elapsed / 4.0).floor() * 4.0;
          final players = <PlayerInfo>[
            for (var i = 0; i < realNames.length; i++)
              PlayerInfo(
                realNames[i],
                10 + i,
                _fmtTime((realBase[i] + elapsed).floor()),
                durationSec: realBase[i] + elapsed,
              ),
            for (var i = 0; i < proxyPool.length; i++)
              PlayerInfo(
                proxyPool[i],
                i,
                _fmtTime((proxyBase[i] + proxyEpoch).floor()),
                durationSec: proxyBase[i] + proxyEpoch,
              ),
          ];
          final v = filter.apply(
            _a2sTick(players),
            family: 'goldsrc',
            gameKey: 'counterstrike16',
            nowMs: nowMs,
            tv: false,
            commit: true,
          );
          if (q == 19) {
            expect(v.filtering, isFalse);
            expect(v.hidden, 0);
          }
        }
      }
    });

    test('A2S adversarial clean controls T1 short-list, T2 stale-cache bounce, and T3 duplicate/blank resolution', () {
      // T1: Clean short-list 20 -> 5 -> 20 with claimed=20 and continuous clocks.
      final f1 = FakePlayerFilter();
      List<PlayerInfo> mkClean(int count, double dt) => [
            for (var i = 0; i < count; i++)
              PlayerInfo('Clean_$i', i, _fmtTime((600 + i * 25 + dt).floor()), durationSec: 600.0 + i * 25 + dt),
          ];
      expect(f1.apply(_a2sTick(mkClean(20, 0), claimed: 20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true).hidden, 0);
      expect(f1.apply(_a2sTick(mkClean(5, 2), claimed: 20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true).hidden, 0);
      expect(f1.apply(_a2sTick(mkClean(20, 4), claimed: 20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true).hidden, 0);
      expect(f1.apply(_a2sTick(mkClean(5, 6), claimed: 20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true).hidden, 0);
      final t1Final = f1.apply(_a2sTick(mkClean(20, 8), claimed: 20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 9000, tv: false, commit: true);
      expect(t1Final.hidden, 0);
      expect(t1Final.filtering, isFalse);

      // T2: Uniform -13.98s stale-cache bounce + fresh recovery.
      final f2 = FakePlayerFilter();
      List<PlayerInfo> mkBounce(double offset) => [
            for (var i = 0; i < 8; i++)
              PlayerInfo('Coop_$i', i, _fmtTime((500 + i * 40 + offset).floor()), durationSec: 500.0 + i * 40 + offset),
          ];
      expect(f2.apply(_a2sTick(mkBounce(0)), family: 'goldsrc', gameKey: 'svencoop', nowMs: 1000, tv: false, commit: true).hidden, 0);
      expect(f2.apply(_a2sTick(mkBounce(-13.98)), family: 'goldsrc', gameKey: 'svencoop', nowMs: 3000, tv: false, commit: true).hidden, 0);
      expect(f2.apply(_a2sTick(mkBounce(4.0)), family: 'goldsrc', gameKey: 'svencoop', nowMs: 5000, tv: false, commit: true).hidden, 0);
      expect(f2.apply(_a2sTick(mkBounce(-13.98 + 4.0)), family: 'goldsrc', gameKey: 'svencoop', nowMs: 7000, tv: false, commit: true).hidden, 0);
      final t2Final = f2.apply(_a2sTick(mkBounce(8.0)), family: 'goldsrc', gameKey: 'svencoop', nowMs: 9000, tv: false, commit: true);
      expect(t2Final.hidden, 0);
      expect(f2.trackedGhostCount, 0);

      // T3: Duplicate "Player" x2 -> x1 (3600s) + blank "" -> "Named" (1800s) cancelled via prevAllDurs.
      final f3 = FakePlayerFilter();
      final t3a = <PlayerInfo>[
        const PlayerInfo('Player', 5, '1:00:00', durationSec: 3600.0),
        const PlayerInfo('Player', 2, '1:01:00', durationSec: 3660.0),
        const PlayerInfo('', 0, '30:00', durationSec: 1800.0),
        const PlayerInfo('', 0, '31:00', durationSec: 1860.0),
        const PlayerInfo('Regular', 8, '15:00', durationSec: 900.0),
      ];
      final t3b = <PlayerInfo>[
        const PlayerInfo('Player', 5, '1:00:02', durationSec: 3602.0),
        const PlayerInfo('NamedA', 0, '30:02', durationSec: 1802.0),
        const PlayerInfo('NamedB', 0, '31:02', durationSec: 1862.0),
        const PlayerInfo('Regular', 8, '15:02', durationSec: 902.0),
      ];
      f3.apply(_a2sTick(t3a), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      final t3Res = f3.apply(_a2sTick(t3b), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(t3Res.hidden, 0);
      expect(f3.trackedGhostCount, 0);
    });

    test('Q3 v2 fast convergence, T6 mixed-human guards (zero-drop, 2x -1, dup loopholes), and 8-tick self-heal', () {
      final filter = FakePlayerFilter();
      List<PlayerInfo> mk({
        required List<int> bots,
        required int zeroHuman,
        required int suicideHuman,
        required int healHuman,
        required List<int> dupUnit,
        required List<int> dupLeave,
      }) =>
          [
            for (var i = 0; i < bots.length; i++) PlayerInfo('Bot_$i', bots[i], '40'),
            PlayerInfo('ZeroHuman', zeroHuman, '25'),
            PlayerInfo('SuicideHuman', suicideHuman, '28'),
            PlayerInfo('HealHuman', healHuman, '22'),
            for (final s in dupUnit) PlayerInfo('DupUnit', s, '35'),
            for (final s in dupLeave) PlayerInfo('DupLeave', s, '36'),
          ];

      // Tick 0: baseline.
      filter.apply(
        _q3Tick(mk(bots: [15, 14, 16, 12, 10], zeroHuman: 8, suicideHuman: 6, healHuman: 10, dupUnit: [4, 8], dupLeave: [3, 8])),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      // Tick 1: bots drop unambiguously; mixed humans suffer 8->0, -1, accidental -4 (10->6), dup [4,8]->[3,7], dup [3,8]->[0,3].
      filter.apply(
        _q3Tick(mk(bots: [11, 18, 12, 15, 8], zeroHuman: 0, suicideHuman: 5, healHuman: 6, dupUnit: [3, 7], dupLeave: [0, 3])),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      // Tick 2: proves server; SuicideHuman takes 2nd -1 (5->4); Bot_4 had only a single -2 drop so stays visible until corroborated.
      final v2 = filter.apply(
        _q3Tick(mk(bots: [17, 11, 18, 11, 9], zeroHuman: 1, suicideHuman: 4, healHuman: 7, dupUnit: [3, 7], dupLeave: [0, 3])),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(v2.filtering, isTrue);
      for (var i = 0; i < 4; i++) {
        expect(v2.visible.any((p) => p.name == 'Bot_$i'), isFalse);
      }
      expect(v2.visible.any((p) => p.name == 'Bot_4'), isTrue, reason: 'single -2 drop alone must not hide a player');
      // Mixed humans (single 8->0, 2x -1, dup [4,8]->[3,7], dup [3,8]->[0,3]) remain visible!
      expect(v2.visible.any((p) => p.name == 'ZeroHuman'), isTrue);
      expect(v2.visible.any((p) => p.name == 'SuicideHuman'), isTrue);
      expect(v2.visible.where((p) => p.name == 'DupUnit').length, 2);
      expect(v2.visible.where((p) => p.name == 'DupLeave').length, 2);
      // HealHuman had accidental -4 drop on tick 1 -> temporarily hidden at tick 2.
      expect(v2.visible.any((p) => p.name == 'HealHuman'), isFalse);

      // Tick 3: Bot_4 takes a 2nd small drop (9->7) -> corroborated and now hidden!
      final v3 = filter.apply(
        _q3Tick(mk(bots: [10, 17, 11, 18, 7], zeroHuman: 2, suicideHuman: 5, healHuman: 8, dupUnit: [4, 8], dupLeave: [1, 4])),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 7000,
        tv: false,
        commit: true,
      );
      expect(v3.visible.any((p) => p.name == 'Bot_4'), isFalse);

      // 8 subsequent reroll ticks without HealHuman dropping -> HealHuman self-heals back to visible!
      var nowMs = 7000;
      late FilteredPlayers healed;
      for (var step = 0; step < 8; step++) {
        nowMs += 2000;
        final b = step.isEven ? [16, 10, 17, 11, 12] : [10, 17, 11, 18, 7];
        healed = filter.apply(
          _q3Tick(mk(bots: b, zeroHuman: 3 + step, suicideHuman: 6 + step, healHuman: 9 + step, dupUnit: [4, 8], dupLeave: [1, 4])),
          family: 'q3',
          gameKey: 'callofduty4',
          nowMs: nowMs,
          tv: false,
          commit: true,
        );
      }
      expect(healed.filtering, isTrue);
      expect(healed.visible.any((p) => p.name == 'HealHuman'), isTrue);

      // Clean 3-player server with single 2-point or 3-point score penalties never proves or hides players.
      final fPen = FakePlayerFilter();
      fPen.apply(
        _q3Tick(const [PlayerInfo('Alice', 8, '30'), PlayerInfo('Bob', 8, '30'), PlayerInfo('Carol', 8, '30')]),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      fPen.apply(
        _q3Tick(const [PlayerInfo('Alice', 5, '30'), PlayerInfo('Bob', 9, '30'), PlayerInfo('Carol', 9, '30')]),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      final penRes = fPen.apply(
        _q3Tick(const [PlayerInfo('Alice', 6, '30'), PlayerInfo('Bob', 6, '30'), PlayerInfo('Carol', 7, '30')]),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(penRes.filtering, isFalse);
      expect(penRes.hidden, 0);
    });

    test('Q3 rapid map+score reroller catches high-score rerollers, expires after 90s, and ignores T7 A->B->A->B replays', () {
      // Rapid map+score reroller (surviving non-zero humans >= 5 across map & maxSlots changes).
      final filter = FakePlayerFilter();
      List<PlayerInfo> mkRapid(List<int> scores) => [
            for (var i = 0; i < scores.length; i++) PlayerInfo('Rapid_$i', scores[i], '45'),
          ];
      filter.apply(_q3Tick(mkRapid([120, 95, 84, 73, 62, 51]), map: 'mp_map1', max: 24), family: 'q3', gameKey: 'cod2', nowMs: 1000, tv: false, commit: true);
      filter.apply(_q3Tick(mkRapid([40, 28, 35, 19, 44, 31]), map: 'mp_map2', max: 28), family: 'q3', gameKey: 'cod2', nowMs: 4000, tv: false, commit: true);
      final proven = filter.apply(_q3Tick(mkRapid([90, 12, 18, 80, 21, 11]), map: 'mp_map3', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 7000, tv: false, commit: true);
      expect(proven.filtering, isTrue);
      expect(filter.rapidMapMode, isTrue);
      expect(proven.hidden, greaterThanOrEqualTo(4));

      // Read-only projection on another map with >= 5 matching names keeps hiding without flashing.
      final ro = filter.apply(_q3Tick(mkRapid([90, 12, 18, 80, 21, 11]), map: 'mp_map4', max: 30), family: 'q3', gameKey: 'cod2', nowMs: 8000, tv: false, commit: false);
      expect(ro.hidden, greaterThanOrEqualTo(4));

      // Quiet ticks for > 90s expire rapid-map proof cleanly.
      var nowMs = 7000;
      late FilteredPlayers expired;
      for (var i = 0; i < 11; i++) {
        nowMs += 9500;
        expired = filter.apply(_q3Tick(mkRapid([90, 12, 18, 80, 21, 11]), map: 'mp_map3', max: 32), family: 'q3', gameKey: 'cod2', nowMs: nowMs, tv: false, commit: true);
      }
      expect(expired.filtering, isFalse);
      expect(expired.hidden, 0);

      // T7: Cached alternating A -> B -> A -> B snapshot replay never proves rapid-map mode.
      final replayFilter = FakePlayerFilter();
      final snapA = _q3Tick(mkRapid([120, 95, 84, 73, 62, 51]), map: 'mp_a', max: 24);
      final snapB = _q3Tick(mkRapid([40, 28, 35, 19, 44, 31]), map: 'mp_b', max: 24);
      for (var step = 0; step < 6; step++) {
        final v = replayFilter.apply(
          step.isEven ? snapA : snapB,
          family: 'q3',
          gameKey: 'cod2',
          nowMs: 1000 + step * 3000,
          tv: false,
          commit: true,
        );
        expect(v.hidden, 0);
        expect(replayFilter.rapidMapMode, isFalse);
      }

      // Rapid-map proof must NOT self-renew on non-qualifying score rises within the 45s window.
      final noRenew = FakePlayerFilter();
      noRenew.apply(_q3Tick(mkRapid([120, 95, 84, 73, 62, 51]), map: 'mp_1', max: 24), family: 'q3', gameKey: 'cod2', nowMs: 1000, tv: false, commit: true);
      noRenew.apply(_q3Tick(mkRapid([40, 28, 35, 19, 44, 31]), map: 'mp_2', max: 24), family: 'q3', gameKey: 'cod2', nowMs: 4000, tv: false, commit: true);
      final p0 = noRenew.apply(_q3Tick(mkRapid([90, 12, 18, 80, 21, 11]), map: 'mp_3', max: 24), family: 'q3', gameKey: 'cod2', nowMs: 7000, tv: false, commit: true);
      expect(p0.filtering, isTrue);
      // Distinct non-qualifying rising scores every 5s must expire at >90s from t=7000 (not extend to 135s).
      var t = 7000;
      late FilteredPlayers after95s;
      for (var step = 1; step <= 20; step++) {
        t += 5000;
        after95s = noRenew.apply(
          _q3Tick(mkRapid([90 + step, 12 + step, 18 + step, 80 + step, 21 + step, 11 + step]), map: 'mp_3', max: 24),
          family: 'q3',
          gameKey: 'cod2',
          nowMs: t,
          tv: false,
          commit: true,
        );
      }
      expect(after95s.filtering, isFalse);
      expect(after95s.hidden, 0);
    });

    test('Q3 rapid-map low-overlap preservation, arrival/rolling drops, 3-map & dt<=10s guards, handover reset, and mixed-human safety', () {
      // 1. Proven rapid-map server stays locked through 2..4 survivor draws, 35% aggregate drops,
      //    and single-overlap zero rolls, while hiding returning/impossible-arrival fake pool members.
      final filter = FakePlayerFilter();
      List<PlayerInfo> mk(Map<String, int> scores, {List<PlayerInfo> extra = const <PlayerInfo>[]}) => [
            for (final e in scores.entries) PlayerInfo(e.key, e.value, '45'),
            ...extra,
          ];

      // t0..t2: prove rapid-map across 3 distinct maps with >= 5 nonzero survivors and >= 3 hi-drops.
      filter.apply(
        _q3Tick(mk({'P1': 72, 'P2': 65, 'P3': 76, 'P4': 24, 'P5': 54, 'P6': 45, 'P7': 68, 'P8': 62}), map: 'mp_farmhouse', max: 32),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      filter.apply(
        _q3Tick(mk({'P1': 47, 'P2': 37, 'P3': 60, 'P4': 9, 'P5': 34, 'P9': 61, 'P10': 53, 'P11': 69}), map: 'mp_burgundy', max: 32),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 4000,
        tv: false,
        commit: true,
      );
      final proven = filter.apply(
        _q3Tick(mk({'P1': 22, 'P2': 19, 'P3': 31, 'P9': 18, 'P10': 41, 'P12': 74, 'P13': 79}), map: 'mp_matmata', max: 32),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 7000,
        tv: false,
        commit: true,
      );
      expect(proven.filtering, isTrue);
      expect(filter.rapidMapMode, isTrue);
      expect(proven.hidden, greaterThanOrEqualTo(5));

      // Read-only projection on a 2-survivor map change with >= 5 known 60s positives keeps hiding without mutating state.
      final roLowOverlap = _q3Tick(
        mk({'P12': 28, 'P13': 21, 'P4': 55, 'P5': 40, 'P6': 30, 'P7': 50, 'P8': 44, 'P14': 75}),
        map: 'mp_brecourt',
        max: 32,
      );
      final roView = filter.apply(roLowOverlap, family: 'q3', gameKey: 'cod2', nowMs: 8000, tv: false, commit: false);
      expect(roView.filtering, isTrue);
      expect(roView.hidden, 2);

      // t3: only 2 consecutive survivors (P12, P13) + 35% aggregate collapse + 6 returning pool names + brand-new P14:75!
      final t3 = filter.apply(roLowOverlap, family: 'q3', gameKey: 'cod2', nowMs: 10000, tv: false, commit: true);
      expect(t3.filtering, isTrue);
      expect(filter.rapidMapMode, isTrue);
      expect(t3.hidden, greaterThanOrEqualTo(6));

      // t4: 1 overlapping survivor rolls 0 (P12 -> 0) while >= 5 known positives remain -> stays locked;
      // P12 had 2 hits in 60s so even at score 0 it stays hidden, while fresh zero-score human stays visible.
      final t4 = filter.apply(
        _q3Tick(
          mk({
            'P12': 0,
            'P1': 30,
            'P2': 25,
            'P3': 45,
            'P9': 40,
            'P10': 55,
            'FreshHuman': 0,
            'LowHuman': 6,
          }),
          map: 'mp_dawnville',
          max: 64,
        ),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 13000,
        tv: false,
        commit: true,
      );
      expect(t4.filtering, isTrue);
      expect(filter.rapidMapMode, isTrue);
      expect(t4.visible.any((p) => p.name == 'FreshHuman'), isTrue);
      expect(t4.visible.any((p) => p.name == 'LowHuman'), isTrue);
      expect(t4.visible.any((p) => p.name == 'P12'), isFalse);

      // Genuine map change with all-zero scores resets cleanly.
      final zeroReset = filter.apply(
        _q3Tick(mk({'P1': 0, 'P2': 0, 'P3': 0, 'P4': 0, 'P5': 0}), map: 'mp_carentan', max: 32),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 16000,
        tv: false,
        commit: true,
      );
      expect(zeroReset.filtering, isFalse);
      expect(filter.rapidMapMode, isFalse);
      expect(zeroReset.hidden, 0);

      // 2. Proven rapid-map server handing over to a brand-new real roster (0 known names) resets and hides nobody.
      final fHandover = FakePlayerFilter();
      fHandover.apply(_q3Tick(mk({'F1': 80, 'F2': 75, 'F3': 70, 'F4': 65, 'F5': 60}), map: 'mp_a', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 1000, tv: false, commit: true);
      fHandover.apply(_q3Tick(mk({'F1': 40, 'F2': 35, 'F3': 82, 'F4': 25, 'F5': 74}), map: 'mp_b', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 4000, tv: false, commit: true);
      expect(
        fHandover.apply(_q3Tick(mk({'F1': 72, 'F2': 12, 'F3': 28, 'F4': 68, 'F5': 19}), map: 'mp_c', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 7000, tv: false, commit: true).filtering,
        isTrue,
      );
      final handover = fHandover.apply(
        _q3Tick(mk({'Real1': 42, 'Real2': 38, 'Real3': 29, 'Real4': 18, 'Real5': 15}), map: 'mp_d', max: 32),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 10000,
        tv: false,
        commit: true,
      );
      expect(handover.filtering, isFalse);
      expect(fHandover.rapidMapMode, isFalse);
      expect(handover.hidden, 0);

      // 3. Stale cache mp_a + live-scoring mp_b (only 2 distinct maps) NEVER proves rapid-map mode.
      final fStale = FakePlayerFilter();
      final snapA = _q3Tick(mk({'A1': 60, 'A2': 50, 'A3': 45, 'A4': 40, 'A5': 35}), map: 'mp_a', max: 32);
      fStale.apply(snapA, family: 'q3', gameKey: 'cod2', nowMs: 1000, tv: false, commit: true);
      fStale.apply(_q3Tick(mk({'A1': 30, 'A2': 25, 'A3': 20, 'A4': 18, 'A5': 15}), map: 'mp_b', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 4000, tv: false, commit: true);
      fStale.apply(snapA, family: 'q3', gameKey: 'cod2', nowMs: 7000, tv: false, commit: true);
      final staleRes = fStale.apply(_q3Tick(mk({'A1': 31, 'A2': 26, 'A3': 21, 'A4': 19, 'A5': 16}), map: 'mp_b', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 10000, tv: false, commit: true);
      expect(staleRes.filtering, isFalse);
      expect(fStale.rapidMapMode, isFalse);
      expect(staleRes.hidden, 0);

      // 4. Map changes separated by > 10s (12s polling gap) never count as rapid transitions.
      final fGap = FakePlayerFilter();
      fGap.apply(_q3Tick(mk({'G1': 90, 'G2': 80, 'G3': 70, 'G4': 60, 'G5': 50}), map: 'mp_1', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 1000, tv: false, commit: true);
      fGap.apply(_q3Tick(mk({'G1': 40, 'G2': 35, 'G3': 30, 'G4': 25, 'G5': 20}), map: 'mp_2', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 13000, tv: false, commit: true);
      final gapRes = fGap.apply(_q3Tick(mk({'G1': 15, 'G2': 12, 'G3': 10, 'G4': 8, 'G5': 5}), map: 'mp_3', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 25000, tv: false, commit: true);
      expect(gapRes.filtering, isFalse);
      expect(fGap.rapidMapMode, isFalse);

      // 5. Mixed real humans stay visible through steady scoring, rename, bot->human flip, clipped 1-tick absence, and duplicate names.
      final fMixed = FakePlayerFilter();
      fMixed.apply(
        _q3Tick(
          mk(
            {'B1': 80, 'B2': 75, 'B3': 70, 'B4': 65, 'B5': 60, 'Alice': 14, 'Clipped': 20},
            extra: const [PlayerInfo('FlipHuman', 25, '0', kind: PlayerKind.bot), PlayerInfo('DupGuy', 40, '35'), PlayerInfo('DupGuy', 45, '35')],
          ),
          map: 'mp_1',
          max: 32,
        ),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      fMixed.apply(
        _q3Tick(
          mk(
            {'B1': 40, 'B2': 35, 'B3': 82, 'B4': 25, 'B5': 74, 'Alice': 15, 'FlipHuman': 25},
            extra: const [PlayerInfo('DupGuy', 12, '35'), PlayerInfo('DupGuy', 15, '35')],
          ),
          map: 'mp_2',
          max: 32,
        ),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 4000,
        tv: false,
        commit: true,
      );
      // On t2: Alice renames to AliceNew (15 -> 16), Clipped returns after 1-tick absence (20 -> 22), FlipHuman stays at 26, DupGuy stays duplicated.
      final mixedRes = fMixed.apply(
        _q3Tick(
          mk(
            {'B1': 72, 'B2': 12, 'B3': 28, 'B4': 68, 'B5': 19, 'AliceNew': 16, 'Clipped': 22, 'FlipHuman': 26},
            extra: const [PlayerInfo('DupGuy', 50, '35'), PlayerInfo('DupGuy', 55, '35')],
          ),
          map: 'mp_3',
          max: 32,
        ),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 7000,
        tv: false,
        commit: true,
      );
      expect(mixedRes.filtering, isTrue);
      expect(mixedRes.visible.any((p) => p.name == 'AliceNew'), isTrue);
      expect(mixedRes.visible.any((p) => p.name == 'Clipped'), isTrue);
      expect(mixedRes.visible.any((p) => p.name == 'FlipHuman'), isTrue);
      expect(mixedRes.visible.where((p) => p.name == 'DupGuy').length, 2);
      expect(mixedRes.visible.any((p) => p.name == 'B1'), isFalse);

      // 6. Brand-new unseen human arriving with score 25 on a single rapid-map transition is NOT hidden on 1 hit.
      final oneShotHuman = fMixed.apply(
        _q3Tick(
          mk({'B1': 60, 'B2': 50, 'B3': 14, 'B4': 22, 'B5': 65, 'Newcomer': 25}),
          map: 'mp_4',
          max: 32,
        ),
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 10000,
        tv: false,
        commit: true,
      );
      expect(oneShotHuman.filtering, isTrue);
      expect(oneShotHuman.visible.any((p) => p.name == 'Newcomer'), isTrue);

      // 7. Slot-only change with global score collapse (199 -> 5) clears rapid proof on commit,
      //    never hides on commit: false read-only projection, and also resets across a >10s polling gap.
      final fSlotReset = FakePlayerFilter();
      fSlotReset.apply(_q3Tick(mk({'F1': 80, 'F2': 75, 'F3': 70, 'F4': 65, 'F5': 60}), map: 'mp_a', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 1000, tv: false, commit: true);
      fSlotReset.apply(_q3Tick(mk({'F1': 40, 'F2': 35, 'F3': 82, 'F4': 25, 'F5': 74}), map: 'mp_b', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 4000, tv: false, commit: true);
      expect(
        fSlotReset.apply(_q3Tick(mk({'F1': 72, 'F2': 12, 'F3': 28, 'F4': 68, 'F5': 19}), map: 'mp_c', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 7000, tv: false, commit: true).filtering,
        isTrue,
      );
      final collapseTick = _q3Tick(mk({'F1': 1, 'F2': 1, 'F3': 1, 'F4': 1, 'F5': 1}), map: 'mp_c', max: 64);
      expect(
        fSlotReset.apply(collapseTick, family: 'q3', gameKey: 'cod2', nowMs: 8000, tv: false, commit: false).hidden,
        0,
      );
      // Read-only map-change reset across >10s gap (even with 3 scores >= 11) must also fail closed (hidden == 0).
      expect(
        fSlotReset
            .apply(
              _q3Tick(mk({'F1': 11, 'F2': 12, 'F3': 13, 'F4': 1, 'F5': 1}), map: 'mp_d', max: 32),
              family: 'q3',
              gameKey: 'cod2',
              nowMs: 20000,
              tv: false,
              commit: false,
            )
            .hidden,
        0,
      );
      // Even after a >10s polling gap, the slot-only collapse resets cleanly instead of preserving stale proof.
      final slotCollapsed = fSlotReset.apply(
        collapseTick,
        family: 'q3',
        gameKey: 'cod2',
        nowMs: 20000,
        tv: false,
        commit: true,
      );
      expect(slotCollapsed.filtering, isFalse);
      expect(fSlotReset.rapidMapMode, isFalse);
      expect(slotCollapsed.hidden, 0);

      // 8. Settled same-map server with distinct non-replay qualifying drops past 45s does NOT renew rapid proof indefinitely.
      final fSettle = FakePlayerFilter();
      fSettle.apply(_q3Tick(mk({'S1': 80, 'S2': 75, 'S3': 70, 'S4': 65, 'S5': 60}), map: 'mp_a', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 1000, tv: false, commit: true);
      fSettle.apply(_q3Tick(mk({'S1': 40, 'S2': 35, 'S3': 82, 'S4': 25, 'S5': 74}), map: 'mp_b', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 4000, tv: false, commit: true);
      expect(
        fSettle.apply(_q3Tick(mk({'S1': 72, 'S2': 12, 'S3': 28, 'S4': 68, 'S5': 19}), map: 'mp_c', max: 32), family: 'q3', gameKey: 'cod2', nowMs: 7000, tv: false, commit: true).filtering,
        isTrue,
      );
      // Stay on mp_c for 180s with unique, non-replayed qualifying drops every 9s: after >45s without map transitions,
      // drops stop renewing rapid proof, so rapid mode expires cleanly within 90s of last corroborated renewal.
      var ts = 7000;
      late FilteredPlayers settledEnd;
      for (var step = 1; step <= 20; step++) {
        ts += 9000;
        final scores = step.isOdd
            ? {'S1': 45 + step, 'S2': 38 + step, 'S3': 62 + step, 'S4': 51 + step, 'S5': 44 + step}
            : {'S1': 72 + step, 'S2': 22 + step, 'S3': 35 + step, 'S4': 68 + step, 'S5': 20 + step};
        settledEnd = fSettle.apply(_q3Tick(mk(scores), map: 'mp_c', max: 32), family: 'q3', gameKey: 'cod2', nowMs: ts, tv: false, commit: true);
      }
      expect(fSettle.rapidMapMode, isFalse);
      expect(settledEnd.filtering, isFalse);
      expect(settledEnd.hidden, 0);
    });

    test('clean-control hardening: mixed NaN A2S, <3-survivor bounce, Q3 cross-map isolation, zero-drop isolation, and dup [3,9]->[0,3]', () {
      // 1. A2S mixed valid/NaN wire durations never manufacture vanished/returning ghosts.
      final fNan = FakePlayerFilter();
      for (var tick = 0; tick < 6; tick++) {
        final badNow = tick.isOdd;
        final dt = tick * 2.0;
        final players = <PlayerInfo>[
          for (var i = 0; i < 5; i++)
            PlayerInfo('Stable_$i', i, _fmtTime((600 + i * 30 + dt).floor()), durationSec: 600.0 + i * 30 + dt),
          for (var i = 0; i < 3; i++)
            PlayerInfo(
              'Flaky_$i',
              i,
              badNow ? '0:00' : _fmtTime((900 + i * 40 + dt).floor()),
              durationSec: badNow ? double.nan : (900.0 + i * 40 + dt),
            ),
        ];
        final v = fNan.apply(_a2sTick(players), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000 + tick * 2000, tv: false, commit: true);
        expect(v.hidden, 0);
        expect(fNan.trackedGhostCount, 0);
      }

      // 2. A2S stale-cache bounce with only 2 survivors + 3 returning leavers never proves in 1 event.
      final fSmallBounce = FakePlayerFilter();
      fSmallBounce.apply(
        _a2sTick([
          for (var i = 0; i < 5; i++) PlayerInfo('P_$i', i, _fmtTime(600 + i * 20), durationSec: 600.0 + i * 20),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      fSmallBounce.apply(
        _a2sTick([
          for (var i = 0; i < 2; i++) PlayerInfo('P_$i', i, _fmtTime(602 + i * 20), durationSec: 602.0 + i * 20),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      final smallBounceRes = fSmallBounce.apply(
        _a2sTick([
          for (var i = 0; i < 5; i++) PlayerInfo('P_$i', i, _fmtTime(588 + i * 20), durationSec: 588.0 + i * 20),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(smallBounceRes.filtering, isFalse);
      expect(smallBounceRes.hidden, 0);

      // 3. Q3 cross-map transition with >= 5 non-zero survivors never contaminates ordinary 0..20 proof.
      final fCrossMap = FakePlayerFilter();
      List<PlayerInfo> q3Players(List<int> s) => [for (var i = 0; i < s.length; i++) PlayerInfo('H_$i', s[i], '30')];
      fCrossMap.apply(_q3Tick(q3Players([10, 11, 12, 15, 16]), map: 'mp_a'), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      fCrossMap.apply(_q3Tick(q3Players([7, 8, 12, 15, 16]), map: 'mp_b'), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      final cmRes = fCrossMap.apply(_q3Tick(q3Players([8, 9, 9, 15, 16]), map: 'mp_b'), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      expect(cmRes.filtering, isFalse);
      expect(cmRes.hidden, 0);

      // 4. Q3 zero-drops never satisfy the ordinary 0..20 server proof gate.
      final fZero = FakePlayerFilter();
      fZero.apply(_q3Tick(q3Players([10, 11, 12, 20])), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      fZero.apply(_q3Tick(q3Players([7, 8, 12, 20])), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      final zeroRes = fZero.apply(_q3Tick(q3Players([0, 0, 9, 20])), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      expect(zeroRes.filtering, isFalse);
      expect(zeroRes.hidden, 0);

      // 5. Q3 duplicate leave/join [3, 9] -> [0, 3] never hides humans on an already-proven server.
      final fDup = FakePlayerFilter();
      List<PlayerInfo> mkDup(List<int> bots, List<int> dup) => [
            for (var i = 0; i < bots.length; i++) PlayerInfo('B_$i', bots[i], '40'),
            for (final s in dup) PlayerInfo('SameName', s, '25'),
          ];
      fDup.apply(_q3Tick(mkDup([15, 14, 16, 12], [3, 9])), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      fDup.apply(_q3Tick(mkDup([11, 18, 12, 15], [3, 9])), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      final dupRes = fDup.apply(_q3Tick(mkDup([17, 11, 18, 11], [0, 3])), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      expect(dupRes.filtering, isTrue);
      expect(dupRes.visible.where((p) => p.name == 'SameName').length, 2);

      // 6. Q3 duplicate group [5, 9] -> [5, 7] (single -2 drop) on a proven server must NOT hide both players.
      final fDup2 = FakePlayerFilter();
      fDup2.apply(_q3Tick(mkDup([15, 14, 16, 12], [5, 9])), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      fDup2.apply(_q3Tick(mkDup([11, 18, 12, 15], [5, 9])), family: 'q3', gameKey: 'callofduty4', nowMs: 3000, tv: false, commit: true);
      final dupSmall = fDup2.apply(_q3Tick(mkDup([17, 11, 18, 11], [5, 7])), family: 'q3', gameKey: 'callofduty4', nowMs: 5000, tv: false, commit: true);
      expect(dupSmall.filtering, isTrue);
      expect(dupSmall.visible.where((p) => p.name == 'SameName').length, 2);
    });

    test('A2S continuous-roster decoy map shield, 3-tick real changelevel, <15s split/provisional hold, in-tick reconnect, and Phase P2 suffix-tail filter', () {
      // 1. Variable-tail split-clock replay with 1-tick and 2-consecutive-tick decoy maps + cold-start recovery.
      final f = FakePlayerFilter();
      final realNames = <String>['Real1', 'Real2', 'Real3', 'Real4', 'Real5', 'Real6'];
      final fakePool = <String>[for (var i = 0; i < 26; i++) 'TailBot_$i'];

      LiveResult buildSplitTick(
        String map,
        int fakeCount,
        double realStepSec,
        double fakeElapsedSec, {
        List<PlayerInfo> extraReal = const <PlayerInfo>[],
        List<PlayerInfo> extraFake = const <PlayerInfo>[],
      }) {
        final list = <PlayerInfo>[
          for (var i = 0; i < realNames.length; i++)
            PlayerInfo(realNames[i], 20 - i, _fmtTime((300 + realStepSec + i * 15).round()), durationSec: 300.0 + realStepSec + i * 15),
          ...extraReal,
          for (var i = 0; i < fakeCount; i++)
            PlayerInfo(fakePool[i], i, _fmtTime((400 + fakeElapsedSec + i * 23).round()), durationSec: 400.0 + fakeElapsedSec + i * 23),
          ...extraFake,
        ];
        return LiveResult()
          ..info = ServerRecord(
            name: 'Split Cluster Test',
            game: 'Counter-Strike 1.6',
            players: list.length,
            max: 32,
            map: map,
            pingMs: 25,
            host: '198.51.100.150',
            port: 27021,
            proto: 48,
            appId: 10,
          )
          ..protocol = 48
          ..playersReceived = true
          ..players = list;
      }

      // Cold start on decoy map de_dust2, then 2 ticks on real map aim_qpad_2007 -> adopts aim_qpad_2007 silently!
      final counts = <int>[17, 21, 9, 26, 18, 25, 17, 24, 20, 18];
      final maps = <String>[
        'de_dust2',
        'aim_qpad_2007',
        'aim_qpad_2007',
        'fy_snow',
        'aim_qpad_2007',
        'awp_india',
        'awp_india',
        'de_dust2',
        'aim_qpad_2007',
        'aim_qpad_2007',
      ];
      var now = 1000;
      late FilteredPlayers lastRes;
      for (var t = 0; t < counts.length; t++) {
        final realStep = ((t * 1600) ~/ 5000) * 5.0;
        final fakeElapsed = t * 1.6;
        lastRes = f.apply(
          buildSplitTick(maps[t], counts[t], realStep, fakeElapsed),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: now,
          tv: false,
          commit: true,
        );
        // Never hide any real player on any tick!
        for (final rn in realNames) {
          expect(lastRes.visible.any((p) => p.name == rn), isTrue, reason: 'real $rn hidden at tick $t');
        }
        now += 1600;
      }
      expect(f.acceptedDisplayMap, 'aim_qpad_2007');
      expect(f.a2sSplitClockActive, isTrue);
      expect(f.lastCommitResetReason, FakeFilterResetReason.none);
      expect(lastRes.visible.map((p) => p.name).toList(), realNames);

      // 2. Fresh <15s continuous fake (hidden within 2 ticks via freshSplitHits + provisional hold),
      //    vs fresh <15s real stepped player (promotes cleanly after 2 ticks -> 0% FP),
      //    vs flickering 1-tick <15s ghost (never flickers visible count!).
      for (var step = 0; step < 4; step++) {
        final realStep = (((counts.length + step) * 1600) ~/ 5000) * 5.0;
        final fakeElapsed = (counts.length + step) * 1.6;
        final realNewDur = 10.8 + (realStep - 15.0);
        final fakeNewDur = 7.0 + step * 1.6;
        final extraFake = <PlayerInfo>[
          PlayerInfo('FreshFakeCont', 0, _fmtTime(fakeNewDur.round()), durationSec: fakeNewDur),
          if (step == 0 || step == 2)
            PlayerInfo('FlickerMort', 0, '0:09', durationSec: 9.0 + step * 1.6),
        ];
        lastRes = f.apply(
          buildSplitTick(
            'aim_qpad_2007',
            18,
            realStep,
            fakeElapsed,
            extraReal: <PlayerInfo>[
              PlayerInfo('FreshRealStepped', 1, _fmtTime(realNewDur.round()), durationSec: realNewDur),
            ],
            extraFake: extraFake,
          ),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: now,
          tv: false,
          commit: true,
        );
        expect(lastRes.visible.any((p) => p.name == 'FlickerMort'), isFalse, reason: '1-tick <15s flicker must stay held');
        if (step >= 2) {
          expect(lastRes.visible.any((p) => p.name == 'FreshFakeCont'), isFalse, reason: 'continuous <15s fake hidden before 15s');
          expect(lastRes.visible.any((p) => p.name == 'FreshRealStepped'), isTrue, reason: 'real stepped newcomer promotes after 2 ticks');
        }
        now += 1600;
      }

      // 3. Phase P2 conservative derived suffix-tail filter: 1-2 unmatched arrivals (dur >= dt+60s)
      //    and returning 15s..60s tail ghost caught as derived-only without breaking real players.
      final tailStep = (((counts.length + 4) * 1600) ~/ 5000) * 5.0;
      final tailElapsed = (counts.length + 4) * 1.6;
      final p2Res = f.apply(
        buildSplitTick(
          'aim_qpad_2007',
          18,
          tailStep,
          tailElapsed,
          extraFake: const <PlayerInfo>[
            PlayerInfo('LateTailGhost1', 5, '5:20', durationSec: 320.0),
            PlayerInfo('LateTailGhost2', 3, '4:10', durationSec: 250.0),
          ],
        ),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: now,
        tv: false,
        commit: true,
      );
      expect(p2Res.visible.any((p) => p.name == 'LateTailGhost1'), isFalse);
      expect(p2Res.visible.any((p) => p.name == 'LateTailGhost2'), isFalse);
      expect(p2Res.visible.length, realNames.length);
      now += 1600;

      // 4. Genuine persistent-duration changelevel (3 consecutive matching ticks) confirms reset cleanly!
      for (var mTick = 0; mTick < 3; mTick++) {
        final realStep = (((counts.length + 5 + mTick) * 1600) ~/ 5000) * 5.0;
        final fakeElapsed = (counts.length + 5 + mTick) * 1.6;
        f.apply(
          buildSplitTick('de_nuke', 18, realStep, fakeElapsed),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: now,
          tv: false,
          commit: true,
        );
        if (mTick < 2) {
          expect(f.lastCommitResetReason, FakeFilterResetReason.none);
        } else {
          expect(f.lastCommitResetReason, FakeFilterResetReason.mapChange);
          expect(f.acceptedDisplayMap, 'de_nuke');
        }
        now += 1600;
      }

      // 5. In-tick same-name reconnect (prev >= 30s -> cur < 15s without observed absence) clears ghost identity immediately!
      final fRecon = FakePlayerFilter();
      List<PlayerInfo> waveWith(String w, String nm, double dur) => <PlayerInfo>[
            PlayerInfo(nm, 5, _fmtTime(dur.round()), durationSec: dur),
            for (var i = 0; i < 8; i++) PlayerInfo('${w}_$i', i, _fmtTime(500 + i * 29), durationSec: 500.0 + i * 29),
          ];
      fRecon.apply(_a2sTick(waveWith('A', 'Steady', 200)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      fRecon.apply(_a2sTick(waveWith('B', 'ReconnectGuy', 400)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      fRecon.apply(_a2sTick(waveWith('A', 'ReconnectGuy', 402)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      // Same-tick reconnect: ReconnectGuy drops from 402s to 2s without an absent tick -> ghost label cleared!
      fRecon.apply(_a2sTick(waveWith('B', 'ReconnectGuy', 2)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      final afterRecon = fRecon.apply(_a2sTick(waveWith('A', 'ReconnectGuy', 18)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 10000, tv: false, commit: true);
      expect(afterRecon.visible.any((p) => p.name == 'ReconnectGuy'), isTrue, reason: 'in-tick reconnect must clear prior ghost label');

      // 6. Single-clock persistent anchor zero-FP test (Mix-like server): rotating bots hidden, 2 persistent anchors NOT blindly purged, phase == inconclusive.
      final fMix = FakePlayerFilter();
      final mixMaps = <String>['aim_map_even', 'awp_india', 'fy_snow', 'de_dust2', 'aim_map_even', 'aim_map2', 'aim_map_even', 'aim_map_even'];
      late FilteredPlayers mixRes;
      var mt = 1000;
      for (var i = 0; i < mixMaps.length; i++) {
        final w = i.isEven ? 'MixA' : 'MixB';
        mixRes = fMix.apply(
          LiveResult()
            ..info = ServerRecord(
              name: 'Single Clock Mix',
              game: 'Counter-Strike 1.6',
              players: 10,
              max: 32,
              map: mixMaps[i],
              pingMs: 25,
              host: '198.51.100.151',
              port: 27019,
              proto: 48,
              appId: 10,
            )
            ..protocol = 48
            ..playersReceived = true
            ..players = <PlayerInfo>[
              PlayerInfo('AnchorOne', 234, _fmtTime(900 + i * 2), durationSec: 900.0 + i * 2),
              PlayerInfo('AnchorTwo', 70, _fmtTime(800 + i * 2), durationSec: 800.0 + i * 2),
              for (var k = 0; k < 8; k++)
                PlayerInfo('${w}_$k', k, _fmtTime((i.isEven ? 500 : 1100) + i * 2 + k * 25), durationSec: (i.isEven ? 500.0 : 1100.0) + i * 2 + k * 25),
            ],
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: mt,
          tv: false,
          commit: true,
        );
        mt += 2000;
      }
      expect(mixRes.hidden, 8);
      expect(mixRes.visible.map((p) => p.name).toList(), <String>['AnchorOne', 'AnchorTwo']);
      expect(mixRes.phase, VerificationPhase.inconclusive);
    });

    test('A2S stepped-clock 3-rename 0% FP, mid-session 3-tick changelevel reset, pending-map reconnect cleanup, and pre-proof knownGhostNames', () {
      // H1: Clean 8-player server on 5s stepped clock polled at 2.5s with 3 synchronized clan-tag renames -> 0% FP.
      final fCleanStep = FakePlayerFilter();
      List<PlayerInfo> cleanStepList(List<String> names, double stepOffset) => <PlayerInfo>[
            for (var i = 0; i < names.length; i++)
              PlayerInfo(names[i], 10 + i, _fmtTime((600 + i * 30 + stepOffset).round()), durationSec: 600.0 + i * 30 + stepOffset),
          ];
      final baseNames = <String>['P0', 'P1', 'P2', 'P3', 'P4', 'P5', 'P6', 'P7'];
      final clanNames = <String>['[TAG]P0', '[TAG]P1', '[TAG]P2', 'P3', 'P4', 'P5', 'P6', 'P7'];
      var t = 1000;
      fCleanStep.apply(_a2sTick(cleanStepList(baseNames, 0.0)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      t += 2500;
      // 3 players rename simultaneously during a stepped-clock jump (survivors shifted uniformly by +5.0s, spread 0s).
      final afterRename = fCleanStep.apply(_a2sTick(cleanStepList(clanNames, 5.0)), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      expect(afterRename.hidden, 0);
      expect(fCleanStep.knownGhostNames, isEmpty, reason: 'uniform stepped-clock rename must be cancelled and never populate knownGhostNames');
      // 3 more clean ticks: still 0 hidden.
      for (var k = 0; k < 3; k++) {
        t += 2500;
        final res = fCleanStep.apply(
          _a2sTick(cleanStepList(clanNames, k.isOdd ? 10.0 : 5.0)),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: t,
          tv: false,
          commit: true,
        );
        expect(res.hidden, 0);
      }

      // H1b: Closely spaced stepped-clock counterexample (prev [100, 103, 130, 133, 160, 163] -> cur +5.0s at 2.5s poll)
      // across 3 consecutive rename waves -> 0 hidden (uniform stepped-clock pass beats greedy dtSec mis-pairing).
      final fCloseStep = FakePlayerFilter();
      final closeDurs = <double>[100, 103, 130, 133, 160, 163];
      var ct = 1000;
      for (var wave = 0; wave < 4; wave++) {
        final step = wave * 5.0;
        final res = fCloseStep.apply(
          _a2sTick(<PlayerInfo>[
            for (var s = 0; s < 3; s++)
              PlayerInfo('Keep_$s', 20 + s, _fmtTime((500 + s * 20 + step).round()), durationSec: 500.0 + s * 20 + step),
            for (var r = 0; r < closeDurs.length; r++)
              PlayerInfo(
                'Ren_${wave}_$r',
                r,
                _fmtTime((closeDurs[r] + step).round()),
                durationSec: closeDurs[r] + step,
              ),
          ]),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: ct,
          tv: false,
          commit: true,
        );
        expect(res.hidden, 0, reason: 'closely spaced stepped-clock rename wave $wave must hide 0 players');
        expect(fCloseStep.knownGhostNames, isEmpty);
        ct += 2500;
      }

      // M2: Unproven single swap event must NOT leak names into knownGhostNames before server proof.
      final fPreProof = FakePlayerFilter();
      fPreProof.apply(
        _a2sTick([
          for (var i = 0; i < 6; i++) PlayerInfo('Real_$i', i, _fmtTime(300 + i * 20), durationSec: 300.0 + i * 20),
          PlayerInfo('OddA', 1, '10:00', durationSec: 600.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      fPreProof.apply(
        _a2sTick([
          for (var i = 0; i < 6; i++) PlayerInfo('Real_$i', i, _fmtTime(302 + i * 20), durationSec: 302.0 + i * 20),
          PlayerInfo('OddB', 1, '15:00', durationSec: 900.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      expect(fPreProof.knownGhostNames, isEmpty, reason: 'knownGhostNames must stay empty before server is proven');

      // H4: Mid-session A A A A B C D E F G G G must confirm mapChange reset on 3rd G (no mid-session cold-start hijack).
      final fMidChange = FakePlayerFilter();
      LiveResult mkMapTick(String map, String wave, int elapsedSec) => LiveResult()
        ..info = ServerRecord(
          name: 'Mid Change Server',
          game: 'Counter-Strike 1.6',
          players: 10,
          max: 32,
          map: map,
          pingMs: 25,
          host: '198.51.100.152',
          port: 27015,
          proto: 48,
          appId: 10,
        )
        ..protocol = 48
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 0; i < 4; i++) PlayerInfo('Real_$i', 10 + i, _fmtTime(400 + i * 20 + elapsedSec), durationSec: 400.0 + i * 20 + elapsedSec),
          for (var i = 0; i < 6; i++)
            PlayerInfo(
              '${wave}_$i',
              i,
              _fmtTime((wave == 'W1' ? 500 : 1100) + i * 30 + elapsedSec),
              durationSec: (wave == 'W1' ? 500.0 : 1100.0) + i * 30 + elapsedSec,
            ),
        ];
      final seq = <String>['de_dust2', 'de_dust2', 'de_dust2', 'de_dust2', 'de_b', 'de_c', 'de_d', 'de_e', 'de_f', 'de_g', 'de_g', 'de_g'];
      var mt = 1000;
      for (var i = 0; i < seq.length; i++) {
        final wave = i.isEven ? 'W1' : 'W2';
        final r = fMidChange.apply(mkMapTick(seq[i], wave, i * 2), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: mt, tv: false, commit: true);
        if (i == 3) {
          expect(r.filtering, isTrue);
        }
        if (i == seq.length - 1) {
          expect(fMidChange.lastCommitResetReason, FakeFilterResetReason.mapChange);
          expect(fMidChange.acceptedDisplayMap, 'de_g');
        } else {
          expect(fMidChange.lastCommitResetReason, FakeFilterResetReason.none);
        }
        mt += 2000;
      }

      // M1: Reconnect of a formerly ghost-labeled name on a pending-map tick clears ghost identity cleanly.
      final fPendRecon = FakePlayerFilter();
      LiveResult reconTick(String map, String wave, double reconDur, double baseElapsed) => LiveResult()
        ..info = ServerRecord(
          name: 'Pending Reconnect',
          game: 'Counter-Strike 1.6',
          players: 10,
          max: 32,
          map: map,
          pingMs: 25,
          host: '198.51.100.153',
          port: 27015,
          proto: 48,
          appId: 10,
        )
        ..protocol = 48
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 0; i < 3; i++) PlayerInfo('Human_$i', 15, _fmtTime((500 + baseElapsed).round()), durationSec: 500.0 + baseElapsed),
          PlayerInfo('ReturningReal', 5, _fmtTime(reconDur.round()), durationSec: reconDur),
          for (var i = 0; i < 6; i++) PlayerInfo('${wave}_$i', i, _fmtTime((700 + i * 25 + baseElapsed).round()), durationSec: 700.0 + i * 25 + baseElapsed),
        ];
      // Prove server with ReturningReal initially tagged as ghost at 400s.
      fPendRecon.apply(reconTick('de_dust2', 'GA', 120.0, 0.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      fPendRecon.apply(reconTick('de_dust2', 'GB', 400.0, 2.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      fPendRecon.apply(reconTick('de_dust2', 'GA', 402.0, 4.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      // Pending decoy map B arrives on the exact tick ReturningReal reconnects (402s -> 11s).
      fPendRecon.apply(reconTick('de_decoy', 'GB', 11.0, 6.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      // Back on de_dust2 at 13.5s, then 16.0s -> ReturningReal must be visible!
      fPendRecon.apply(reconTick('de_dust2', 'GA', 13.5, 8.5), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 9500, tv: false, commit: true);
      final finalRes = fPendRecon.apply(reconTick('de_dust2', 'GB', 16.0, 11.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 12000, tv: false, commit: true);
      expect(finalRes.visible.any((p) => p.name == 'ReturningReal'), isTrue, reason: 'reconnect cleanup must run on pending-map ticks');
    });

    test('A2S Tick-3 fast lock (~2.1s on float32 split-clock) with 0% FP on clean servers and 2-player edge cases', () {
      // 1. Exact 3-tick Loki-style float32 split-clock replay:
      // Tick 1 (t=1000): 10 real + 17 fakes
      // Tick 2 (t=2040): 10 real (+0s) + 8 surviving fakes (+1.04s), 9 vanished -> checking=true
      // Tick 3 (t=3080): 10 real (+0s) + 8 surviving fakes (+2.08s) + 8 returning fakes (+2.08s) -> PROVEN ON TICK 3!
      final f = FakePlayerFilter();
      final reals = <String>[for (var i = 0; i < 10; i++) 'Real_$i'];
      final survFakes = <String>[for (var i = 0; i < 8; i++) 'SurvFake_$i'];
      final rotFakes = <String>[for (var i = 0; i < 9; i++) 'RotFake_$i'];

      LiveResult mkTick(double realOffset, double fakeOffset, List<String> fakes) => _a2sTick(
            <PlayerInfo>[
              for (var i = 0; i < reals.length; i++)
                PlayerInfo(reals[i], 20 - i, _fmtTime((600 + i * 30 + realOffset).round()), durationSec: 600.0 + i * 30 + realOffset),
              for (var i = 0; i < fakes.length; i++)
                PlayerInfo(fakes[i], i, _fmtTime((900 + i * 47 + fakeOffset).round()), durationSec: 900.0 + i * 47 + fakeOffset),
            ],
            map: 'fy_inferno',
          );

      final t1 = f.apply(mkTick(0.0, 0.0, [...survFakes, ...rotFakes]), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      expect(t1.hidden, 0);
      expect(t1.phase, VerificationPhase.idle);

      final t2 = f.apply(mkTick(0.0, 1.04, survFakes), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 2040, tv: false, commit: true);
      expect(t2.hidden, 0);
      expect(t2.checking, isTrue);

      final t3 = f.apply(
        mkTick(0.0, 2.08, [...survFakes, ...rotFakes.take(8)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3080,
        tv: false,
        commit: true,
      );
      expect(t3.filtering, isTrue, reason: 'strong float32 split-clock + 8 returning impossible fakes must lock on Tick 3');
      expect(t3.hidden, 16);
      expect(t3.visible.map((p) => p.name).toList(), reals);

      // 2. Zero-FP guard: only 2 returning impossible names (directCount == 2 < 3) must NOT prove on a single tick.
      final fTwo = FakePlayerFilter();
      fTwo.apply(mkTick(0.0, 0.0, [...survFakes.take(4), ...rotFakes.take(2)]), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      fTwo.apply(mkTick(0.0, 1.04, survFakes.take(4).toList()), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 2040, tv: false, commit: true);
      final twoRes = fTwo.apply(
        mkTick(0.0, 2.08, [...survFakes.take(4), ...rotFakes.take(2)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3080,
        tv: false,
        commit: true,
      );
      expect(twoRes.hidden, 0, reason: 'directCount < 3 / returningImp < 3 must wait for multi-tick proof');
    });

    test('A2S 2-tick arrival buffer and 1-tick projection-only departure grace run only on proven fake servers (0-tick delay on clean)', () {
      // 1. Clean server: arrivals (both <15s and >=15s) are visible immediately and departures drop immediately.
      final fClean = FakePlayerFilter();
      final baseClean = <PlayerInfo>[
        for (var i = 0; i < 4; i++) PlayerInfo('Clean_$i', 10 - i, _fmtTime(300 + i * 20), durationSec: 300.0 + i * 20),
      ];
      for (var k = 0; k < 4; k++) {
        final r = fClean.apply(
          _a2sTick([for (var i = 0; i < 4; i++) PlayerInfo('Clean_$i', 10 - i, _fmtTime(300 + i * 20 + k * 2), durationSec: 300.0 + i * 20 + k * 2)]),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: 1000 + k * 2000,
          tv: false,
          commit: true,
        );
        expect(r.visible.length, baseClean.length);
      }
      // New arrival + 1 departure on clean server take effect in 0 extra ticks.
      final cleanJoinDrop = fClean.apply(
        _a2sTick([
          for (var i = 0; i < 3; i++) PlayerInfo('Clean_$i', 10 - i, _fmtTime(308 + i * 20), durationSec: 308.0 + i * 20),
          const PlayerInfo('CleanNew', 0, '0:04', durationSec: 4.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 9000,
        tv: false,
        commit: true,
      );
      expect(cleanJoinDrop.visible.map((p) => p.name).toList(), <String>['Clean_0', 'Clean_1', 'Clean_2', 'CleanNew']);
      expect(cleanJoinDrop.provisionalHidden, 0);

      // 2. Proven fake server: 2-tick arrival buffer holds interleaved >=15s fake arrivals & promotes genuine newcomers on tick 3.
      final f = FakePlayerFilter();
      final reals = <String>['Real_0', 'Real_1', 'Real_2', 'Real_3'];
      LiveResult mkProven(
        String wave,
        int baseSec,
        double realStep, {
        List<PlayerInfo> prefixExtra = const <PlayerInfo>[],
        Set<String> omitReal = const <String>{},
      }) =>
          _a2sTick(<PlayerInfo>[
            ...prefixExtra,
            for (var i = 0; i < reals.length; i++)
              if (!omitReal.contains(reals[i]))
                PlayerInfo(reals[i], 20 - i, _fmtTime((500 + i * 20 + realStep).round()), durationSec: 500.0 + i * 20 + realStep),
            for (var i = 0; i < 8; i++)
              PlayerInfo('${wave}_$i', i, _fmtTime(baseSec + i * 31), durationSec: (baseSec + i * 31).toDouble()),
          ]);

      var now = 1000;
      f.apply(mkProven('WA', 400, 0.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: now, tv: false, commit: true);
      now += 2000;
      f.apply(mkProven('WB', 900, 2.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: now, tv: false, commit: true);
      now += 2000;
      final proven = f.apply(mkProven('WA', 1400, 4.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: now, tv: false, commit: true);
      expect(proven.hidden, 8);
      expect(proven.visible.map((p) => p.name).toList(), reals);

      // Build steady streak >= 3 on all 4 reals (proven tick was streak 1; add 2 more steady ticks -> streak 3).
      now += 2000;
      f.apply(mkProven('WA', 1402, 6.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: now, tv: false, commit: true);
      now += 2000;
      f.apply(mkProven('WA', 1404, 8.0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: now, tv: false, commit: true);

      // Interleaved >=15s fake (at index 0 ahead of reals, bypassing Phase P2!) + genuine newcomer:
      // Tick 1: BOTH held provisionally (neither leaks into visible!).
      now += 2000;
      final arr1 = f.apply(
        mkProven(
          'WA',
          1406,
          10.0,
          prefixExtra: const <PlayerInfo>[
            PlayerInfo('InterleavedFake', 99, '48:06', durationSec: 2886.0),
            PlayerInfo('GenuineNew', 1, '0:18', durationSec: 18.0),
          ],
        ),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: now,
        tv: false,
        commit: true,
      );
      expect(arr1.visible.any((p) => p.name == 'InterleavedFake'), isFalse);
      expect(arr1.visible.any((p) => p.name == 'GenuineNew'), isFalse);
      expect(arr1.provisionalHidden, 2);

      // Tick 2: InterleavedFake vanishes (never flashed once!), GenuineNew still held (tick 2 of 2).
      now += 2000;
      final arr2 = f.apply(
        mkProven(
          'WA',
          1408,
          12.0,
          prefixExtra: const <PlayerInfo>[PlayerInfo('GenuineNew', 2, '0:20', durationSec: 20.0)],
        ),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: now,
        tv: false,
        commit: true,
      );
      expect(arr2.visible.any((p) => p.name == 'InterleavedFake'), isFalse);
      expect(arr2.visible.any((p) => p.name == 'GenuineNew'), isFalse);
      expect(arr2.provisionalHidden, 1);

      // Tick 3: GenuineNew promotes cleanly into visible!
      now += 2000;
      final arr3 = f.apply(
        mkProven(
          'WA',
          1410,
          14.0,
          prefixExtra: const <PlayerInfo>[PlayerInfo('GenuineNew', 3, '0:22', durationSec: 22.0)],
        ),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: now,
        tv: false,
        commit: true,
      );
      expect(arr3.visible.any((p) => p.name == 'GenuineNew'), isTrue);
      expect(arr3.provisionalHidden, 0);

      // 3. 1-tick departure grace on proven fake server:
      // Clip Real_3 for 1 tick -> stays visible via projection grace (no 4->3->4 dip).
      now += 2000;
      final clip1 = f.apply(
        mkProven('WA', 1412, 16.0, omitReal: const <String>{'Real_3'}),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: now,
        tv: false,
        commit: true,
      );
      expect(clip1.visible.any((p) => p.name == 'Real_3'), isTrue, reason: 'steady real player gets 1 grace tick');

      // Real_3 returns on next tick -> seamlessly visible without triggering 2-tick newcomer hold!
      now += 2000;
      final clipReturn = f.apply(
        mkProven('WA', 1414, 18.0),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: now,
        tv: false,
        commit: true,
      );
      expect(clipReturn.visible.any((p) => p.name == 'Real_3'), isTrue, reason: 'returning graced real player must not be held as newcomer');
      expect(clipReturn.provisionalHidden, 0);

      // Genuine departure: Real_2 absent for 2 consecutive ticks -> graced on tick 1, dropped cleanly on tick 2!
      now += 2000;
      final leave1 = f.apply(
        mkProven('WA', 1416, 20.0, omitReal: const <String>{'Real_2'}),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: now,
        tv: false,
        commit: true,
      );
      expect(leave1.visible.any((p) => p.name == 'Real_2'), isTrue);

      now += 2000;
      final leave2 = f.apply(
        mkProven('WA', 1418, 22.0, omitReal: const <String>{'Real_2'}),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: now,
        tv: false,
        commit: true,
      );
      expect(leave2.visible.any((p) => p.name == 'Real_2'), isFalse, reason: '2nd consecutive absent tick must drop player cleanly');
    });

    test('A2S zero-flicker map shield and mapSpoofing detection (20s 3-maps, bounce-back, expiry, 0% FP on real changelevel) + Q3 rapidMapMode', () {
      List<PlayerInfo> steadyRoster(int count, int elapsedSec) => <PlayerInfo>[
            for (var i = 0; i < count; i++)
              PlayerInfo('P_$i', 10 + i, _fmtTime(400 + i * 25 + elapsedSec), durationSec: (400 + i * 25 + elapsedSec).toDouble()),
          ];

      // 1. Low-population (2-player) 1-tick decoy map holds acceptedDisplayMap (lastCommitMapPending == true),
      //    single standalone A->B->A bounce does NOT trigger mapSpoofing (0% FP), 2nd bounce within 60s DOES!
      final fStandalone = FakePlayerFilter();
      var t = 1000;
      fStandalone.apply(_a2sTick(steadyRoster(2, 0), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      t += 2000;
      final decoy1 = fStandalone.apply(_a2sTick(steadyRoster(2, 2), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      expect(fStandalone.lastCommitMapPending, isTrue);
      expect(fStandalone.acceptedDisplayMap, 'fy_inferno');
      expect(decoy1.mapSpoofing, isFalse);

      t += 2000;
      final bounce1 = fStandalone.apply(_a2sTick(steadyRoster(2, 4), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      expect(bounce1.mapSpoofing, isFalse, reason: 'standalone 1st A->B->A bounce must stay 0% FP');

      t += 2000;
      fStandalone.apply(_a2sTick(steadyRoster(2, 6), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      t += 2000;
      final bounce2 = fStandalone.apply(_a2sTick(steadyRoster(2, 8), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      expect(bounce2.mapSpoofing, isTrue, reason: '2nd continuous A->B->A bounce in 60s proves standalone mapSpoofing');

      // Standalone fake-map-only server settles checking=false after initial ticks so standalone footer displays.
      for (var k = 0; k < 3; k++) {
        t += 2000;
        final settled = fStandalone.apply(_a2sTick(steadyRoster(2, 10 + k * 2), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
        if (k == 2) {
          expect(settled.mapSpoofing, isTrue);
          expect(settled.checking, isFalse, reason: 'standalone fake-map server must settle checking=false so footer is visible');
        }
      }

      // 60s without spoofed maps expires mapSpoofing cleanly, and a subsequent real changelevel must NOT revive it.
      for (var k = 1; k <= 7; k++) {
        t += 10000;
        final quiet = fStandalone.apply(_a2sTick(steadyRoster(2, 16 + k * 10), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
        if (k == 7) {
          expect(quiet.mapSpoofing, isFalse, reason: 'mapSpoofing must expire after 60s quiet');
        }
      }
      t += 2000;
      final realMove1 = fStandalone.apply(_a2sTick(steadyRoster(2, 88), map: 'de_nuke'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      expect(realMove1.mapSpoofing, isFalse);
      t += 2000;
      final realMove2 = fStandalone.apply(_a2sTick(steadyRoster(2, 90), map: 'de_nuke'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: t, tv: false, commit: true);
      expect(realMove2.mapSpoofing, isFalse);
      expect(fStandalone.acceptedDisplayMap, 'de_nuke');

      // 2. Proven fake server: single continuous A->B->A bounce triggers mapSpoofing immediately!
      final fProvenBounce = FakePlayerFilter();
      List<PlayerInfo> waveList(String w, int baseSec, int elapsed) => <PlayerInfo>[
            PlayerInfo('RealA', 15, _fmtTime(500 + elapsed), durationSec: 500.0 + elapsed),
            PlayerInfo('RealB', 10, _fmtTime(450 + elapsed), durationSec: 450.0 + elapsed),
            for (var i = 0; i < 8; i++) PlayerInfo('${w}_$i', i, _fmtTime(baseSec + i * 29), durationSec: (baseSec + i * 29).toDouble()),
          ];
      fProvenBounce.apply(_a2sTick(waveList('A', 300, 0), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      fProvenBounce.apply(_a2sTick(waveList('B', 900, 2), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      final p3 = fProvenBounce.apply(_a2sTick(waveList('A', 1400, 4), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      expect(p3.hidden, 8);
      expect(p3.mapSpoofing, isFalse);
      // 1-tick spoofed de_dust2 -> back to fy_inferno:
      fProvenBounce.apply(_a2sTick(waveList('A', 1402, 6), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      expect(fProvenBounce.lastCommitMapPending, isTrue);
      expect(fProvenBounce.acceptedDisplayMap, 'fy_inferno');
      final pBack = fProvenBounce.apply(_a2sTick(waveList('A', 1404, 8), map: 'fy_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 9000, tv: false, commit: true);
      expect(pBack.mapSpoofing, isTrue, reason: 'proven fake server + single continuous A->B->A bounce proves mapSpoofing');

      // 3. Real changelevel (A -> B -> B, or restarted durations): NEVER triggers mapSpoofing, resets on tick 2!
      final fChange = FakePlayerFilter();
      fChange.apply(_a2sTick(steadyRoster(6, 0), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      fChange.apply(_a2sTick(steadyRoster(6, 2), map: 'de_nuke'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      final c2 = fChange.apply(_a2sTick(steadyRoster(6, 4), map: 'de_nuke'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      expect(c2.mapSpoofing, isFalse);
      expect(fChange.acceptedDisplayMap, 'de_nuke');

      // 4. dtMs > 15s clears map window so stale maps across a polling pause never trigger mapSpoofing.
      final fGap = FakePlayerFilter();
      fGap.apply(_a2sTick(steadyRoster(4, 0), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      fGap.apply(_a2sTick(steadyRoster(4, 2), map: 'de_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      final afterGap = fGap.apply(_a2sTick(steadyRoster(4, 22), map: 'de_nuke'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 23000, tv: false, commit: true);
      expect(afterGap.mapSpoofing, isFalse);

      // 5. Q3 rapidMapMode sets FilteredPlayers.mapSpoofing == true.
      final fQ3 = FakePlayerFilter();
      LiveResult q3Rapid(String map, List<int> scores) => _q3Tick(
            <PlayerInfo>[for (var i = 0; i < scores.length; i++) PlayerInfo('Q3Bot_$i', scores[i], '40')],
            map: map,
          );
      fQ3.apply(q3Rapid('mp_a', const <int>[120, 95, 84, 73, 62, 51]), family: 'q3', gameKey: 'callofduty4', nowMs: 1000, tv: false, commit: true);
      fQ3.apply(q3Rapid('mp_b', const <int>[40, 28, 35, 19, 44, 31]), family: 'q3', gameKey: 'callofduty4', nowMs: 4000, tv: false, commit: true);
      final q3Proven = fQ3.apply(q3Rapid('mp_c', const <int>[90, 12, 18, 80, 21, 11]), family: 'q3', gameKey: 'callofduty4', nowMs: 7000, tv: false, commit: true);
      expect(fQ3.rapidMapMode, isTrue);
      expect(q3Proven.mapSpoofing, isTrue);
      expect(q3Proven.rotatingMaps, isTrue);
      expect(q3Proven.variableFakeCount, isFalse);
    });

    test('A2S shifting-claim Loki phase-drift locks fast, non-blinking checking latch, clean omitted returns 0% FP, persistent proven mapSpoofing, and variableFakeCount hysteresis', () {
      LiveResult mkClaimedTick(
        int claimed,
        List<PlayerInfo> players, {
        String map = 'aim_map2',
      }) =>
          LiveResult()
            ..info = ServerRecord(
              name: 'Phase Drift Test',
              game: 'Counter-Strike 1.6',
              players: claimed,
              max: 32,
              map: map,
              pingMs: 25,
              host: '198.51.100.160',
              port: 27015,
              proto: 48,
              appId: 10,
            )
            ..protocol = 48
            ..playersReceived = true
            ..players = players;

      // 1. Clean 20->5->20 (constant claimed) and 20->5->21 (changing claimed with continuous omitted returns + 1 new real player): 0% FP!
      final fCleanShift = FakePlayerFilter();
      final clean20 = <PlayerInfo>[
        for (var i = 0; i < 20; i++)
          PlayerInfo('CleanP_$i', i, _fmtTime(400 + i * 20), durationSec: (400 + i * 20).toDouble()),
      ];
      fCleanShift.apply(mkClaimedTick(20, clean20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      // Tick 2: short list (claimed=20, listed=5) -> 15 players vanished with omittedGap=true, lastSeenMs=1000.
      final short5 = <PlayerInfo>[
        for (var i = 0; i < 5; i++)
          PlayerInfo('CleanP_$i', i, _fmtTime(402 + i * 20), durationSec: (402 + i * 20).toDouble()),
      ];
      fCleanShift.apply(mkClaimedTick(20, short5), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      // Tick 3: claimed shifts 20 -> 21 as all 15 omitted players return continuously (+4s since t=1000) + 1 fresh join (dur=2s).
      final recover21 = <PlayerInfo>[
        for (var i = 0; i < 20; i++)
          PlayerInfo('CleanP_$i', i, _fmtTime(404 + i * 20), durationSec: (404 + i * 20).toDouble()),
        const PlayerInfo('BrandNewReal', 0, '0:02', durationSec: 2.0),
      ];
      final recRes = fCleanShift.apply(mkClaimedTick(21, recover21), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      expect(recRes.hidden, 0, reason: 'continuous omitted returns with shifting claimed must stay 0% FP');
      expect(fCleanShift.knownGhostNames, isEmpty);

      // 2. Initial incomplete packet on Tick 1 (no prior omission history) -> Tick 2 recovery stays 0% FP.
      final fInitIncomplete = FakePlayerFilter();
      fInitIncomplete.apply(mkClaimedTick(20, short5), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      final initRec = fInitIncomplete.apply(mkClaimedTick(21, recover21), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(initRec.hidden, 0, reason: 'tick-2 recovery after incomplete initial packet must stay 0% FP');

      // 2b. Clean progressive short-list refill while claimed shifts (20/5 -> 20/5 -> 21/9 -> 22/13 -> 23/17): 0% FP!
      final fProg = FakePlayerFilter();
      List<PlayerInfo> progSlice(int count, int stepSec) => <PlayerInfo>[
            for (var i = 0; i < count; i++)
              PlayerInfo('ProgReal_$i', i, _fmtTime(400 + i * 23 + stepSec), durationSec: (400 + i * 23 + stepSec).toDouble()),
          ];
      final progSeq = const <(int, int)>[(20, 5), (20, 5), (21, 9), (22, 13), (23, 17)];
      for (var k = 0; k < progSeq.length; k++) {
        final r = fProg.apply(
          mkClaimedTick(progSeq[k].$1, progSlice(progSeq[k].$2, k)),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: 1000 + k * 1000,
          tv: false,
          commit: true,
        );
        expect(r.hidden, 0, reason: 'progressive short-list refill tick $k must hide 0 real players');
      }
      expect(fProg.knownGhostNames, isEmpty);

      // 2c. Clean dip with 1 real departure on the dip tick (20/20 -> 19/5 -> 20/20 repeated 3x): 0% FP!
      final fDipLeave = FakePlayerFilter();
      var td = 1000;
      for (var cycle = 0; cycle < 3; cycle++) {
        final baseOff = cycle * 6;
        final full20 = <PlayerInfo>[
          for (var i = 0; i < 20; i++)
            PlayerInfo('DipReal_$i', i, _fmtTime(500 + i * 21 + baseOff), durationSec: (500 + i * 21 + baseOff).toDouble()),
        ];
        final dip5 = <PlayerInfo>[
          for (var i = 0; i < 5; i++)
            PlayerInfo('DipReal_$i', i, _fmtTime(500 + i * 21 + baseOff + 2), durationSec: (500 + i * 21 + baseOff + 2).toDouble()),
        ];
        final full20Back = <PlayerInfo>[
          for (var i = 0; i < 20; i++)
            PlayerInfo('DipReal_$i', i, _fmtTime(500 + i * 21 + baseOff + 4), durationSec: (500 + i * 21 + baseOff + 4).toDouble()),
        ];
        fDipLeave.apply(mkClaimedTick(20, full20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: td, tv: false, commit: true);
        td += 2000;
        fDipLeave.apply(mkClaimedTick(19, dip5), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: td, tv: false, commit: true);
        td += 2000;
        final back = fDipLeave.apply(mkClaimedTick(20, full20Back), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: td, tv: false, commit: true);
        expect(back.hidden, 0, reason: 'clean 20/20->19/5->20/20 cycle $cycle must stay 0% FP');
        td += 2000;
      }

      // 3. Mixed tick: 1 continuous omitted return + 4 impossible fakes -> fakes caught, omitted return NEVER labeled ghost!
      final fMixed = FakePlayerFilter();
      final baseMixed = <PlayerInfo>[
        for (var i = 0; i < 6; i++)
          PlayerInfo('RealM_$i', 10 + i, _fmtTime(500 + i * 25), durationSec: (500 + i * 25).toDouble()),
        for (var i = 0; i < 6; i++)
          PlayerInfo('FakeM1_$i', i, _fmtTime(900 + i * 31), durationSec: (900 + i * 31).toDouble()),
      ];
      fMixed.apply(mkClaimedTick(12, baseMixed), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      // Tick 2: RealM_5 omitted (claimed=12, listed=11 -> deficit=1, vanished=1 -> omittedGap=true, lastSeenMs=1000).
      final tick2Mixed = <PlayerInfo>[
        for (var i = 0; i < 5; i++)
          PlayerInfo('RealM_$i', 10 + i, _fmtTime(502 + i * 25), durationSec: (502 + i * 25).toDouble()),
        for (var i = 0; i < 6; i++)
          PlayerInfo('FakeM1_$i', i, _fmtTime(902 + i * 31), durationSec: (902 + i * 31).toDouble()),
      ];
      fMixed.apply(mkClaimedTick(12, tick2Mixed), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      // Tick 3: claimed shifts 12 -> 15; RealM_5 returns continuously (+4s since t=1000 = 629s) + 4 impossible fakes arrive!
      final tick3Mixed = <PlayerInfo>[
        for (var i = 0; i < 6; i++)
          PlayerInfo('RealM_$i', 10 + i, _fmtTime(504 + i * 25), durationSec: (504 + i * 25).toDouble()),
        for (var i = 0; i < 6; i++)
          PlayerInfo('FakeM1_$i', i, _fmtTime(904 + i * 31), durationSec: (904 + i * 31).toDouble()),
        for (var i = 0; i < 4; i++)
          PlayerInfo('FakeM2_$i', i, _fmtTime(1400 + i * 43), durationSec: (1400 + i * 43).toDouble()),
      ];
      fMixed.apply(mkClaimedTick(15, tick3Mixed), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      // Tick 4: second wave (event 2), Tick 5: third wave proves server; verify RealM_5 stays visible and never became a ghost!
      final tick4Mixed = <PlayerInfo>[
        for (var i = 0; i < 6; i++)
          PlayerInfo('RealM_$i', 10 + i, _fmtTime(506 + i * 25), durationSec: (506 + i * 25).toDouble()),
        for (var i = 0; i < 4; i++)
          PlayerInfo('FakeM3_$i', i, _fmtTime(1900 + i * 47), durationSec: (1900 + i * 47).toDouble()),
        for (var i = 0; i < 4; i++)
          PlayerInfo('FakeM2_$i', i, _fmtTime(1402 + i * 43), durationSec: (1402 + i * 43).toDouble()),
      ];
      fMixed.apply(mkClaimedTick(14, tick4Mixed), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      final tick5Mixed = <PlayerInfo>[
        for (var i = 0; i < 6; i++)
          PlayerInfo('RealM_$i', 10 + i, _fmtTime(508 + i * 25), durationSec: (508 + i * 25).toDouble()),
        for (var i = 0; i < 4; i++)
          PlayerInfo('FakeM4_$i', i, _fmtTime(2300 + i * 53), durationSec: (2300 + i * 53).toDouble()),
        for (var i = 0; i < 4; i++)
          PlayerInfo('FakeM3_$i', i, _fmtTime(1902 + i * 47), durationSec: (1902 + i * 47).toDouble()),
      ];
      final mixedProven = fMixed.apply(mkClaimedTick(14, tick5Mixed), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 9000, tv: false, commit: true);
      expect(mixedProven.visible.any((p) => p.name == 'RealM_5'), isTrue, reason: 'continuous omitted return must never be mislabeled ghost on mixed tick');
      expect(mixedProven.hidden, greaterThanOrEqualTo(4));

      // 4. Loki Aim phase-drift replay (29/29 -> 29/26 -> 26/27 -> 27/23 -> 23/23):
      // Locks in <= 4 ticks (~3s instead of 9s) and Checking players never blinks off on claimed != listed!
      final fAim = FakePlayerFilter();
      List<PlayerInfo> aimPlayers(double realOff, double fakeOff, List<(String, double)> fakes) => <PlayerInfo>[
            for (var i = 0; i < 6; i++)
              PlayerInfo('AimReal_$i', 20 - i, _fmtTime((600 + i * 30 + realOff).round()), durationSec: 600.0 + i * 30 + realOff),
            for (var i = 0; i < fakes.length; i++)
              PlayerInfo(fakes[i].$1, i, _fmtTime((fakes[i].$2 + fakeOff).round()), durationSec: fakes[i].$2 + fakeOff),
          ];
      final surv = <(String, double)>[for (var i = 0; i < 12; i++) ('AimSurv_$i', 1000.0 + i * 37)];
      final rotA = <(String, double)>[for (var i = 0; i < 11; i++) ('AimRotA_$i', 1600.0 + i * 41)];
      final rotB = <(String, double)>[for (var i = 0; i < 9; i++) ('AimRotB_$i', 2400.0 + i * 53)];

      // Tick 1 (t=1000): 29/29
      fAim.apply(mkClaimedTick(29, aimPlayers(0.0, 0.0, [...surv, ...rotA])), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      // Tick 2 (t=2000): 29/26 (3 vanished, 0 arrived; phase drift deficit=3)
      fAim.apply(mkClaimedTick(29, aimPlayers(0.0, 1.0, [...surv, ...rotA.take(8)])), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 2000, tv: false, commit: true);
      // Tick 3 (t=3000): 26/27 (claimed shifts 29->26, 4 impossible AimRotB arrive + 3 rotA vanish -> NOT blocked by shortListRecovery!)
      final aimT3 = fAim.apply(
        mkClaimedTick(26, aimPlayers(0.0, 2.0, [...surv, ...rotA.take(5), ...rotB.take(4)])),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      expect(aimT3.checking || aimT3.filtering, isTrue, reason: 'Checking players must turn on by Tick 3 despite claimed != listed');
      // Tick 4 (t=4000): 27/23 (claimed shifts 26->27, listed drops to 23 as rotA[5..7] return from Tick 3 + rotB[4..5] arrive -> PROVEN on Tick 4!)
      final aimT4 = fAim.apply(
        mkClaimedTick(27, aimPlayers(0.0, 3.0, [...surv, ...rotA.sublist(5, 8), ...rotB.sublist(4, 6)])),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 4000,
        tv: false,
        commit: true,
      );
      expect(aimT4.filtering, isTrue, reason: 'Loki phase-drift Aim replay must lock by Tick 4 (~3s)');
      expect(aimT4.visible.map((p) => p.name).toList(), <String>[for (var i = 0; i < 6; i++) 'AimReal_$i']);

      // 5. Variable hidden count tracking + 8-tick hysteresis back to exact count:
      // Tick 4 had 17 hidden ghosts; Tick 5 drops 2 fakes -> 15 hidden -> variableFakeCount=true!
      final aimT5 = fAim.apply(
        mkClaimedTick(21, aimPlayers(0.0, 4.0, [...surv, ...rotA.sublist(5, 8)])),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(aimT5.hidden, lessThan(aimT4.hidden));
      expect(aimT5.variableFakeCount, isTrue);
      expect((aimT5.hiddenMin, aimT5.hiddenMax), (aimT5.hidden, aimT4.hidden));
      // 7 more consecutive ticks with identical hidden count (8 total consecutive) -> returns to exact count!
      final targetHidden = aimT5.hidden;
      FilteredPlayers lastSteady = aimT5;
      for (var k = 1; k <= 7; k++) {
        lastSteady = fAim.apply(
          mkClaimedTick(21, aimPlayers(5.0 + k, 4.0 + k, [...surv, ...rotA.sublist(5, 8)])),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: 5000 + k * 1000,
          tv: false,
          commit: true,
        );
      }
      expect(lastSteady.hidden, targetHidden);
      expect(lastSteady.variableFakeCount, isFalse, reason: '8 consecutive identical hidden counts return to exact count');

      // 5b. Rebaseline tick (>15s gap) still records hidden-count change!
      final afterGapVar = fAim.apply(
        mkClaimedTick(18, aimPlayers(30.0, 28.0, [...surv])),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 28000,
        tv: false,
        commit: true,
      );
      expect(afterGapVar.hidden, targetHidden - 3);
      expect(afterGapVar.variableFakeCount, isTrue, reason: 'accepted >15s rebaseline tick must update hidden-count variance');

      // 6. Active proven session retains mapSpoofing + rotatingMaps past 60s quiet gap (75s),
      // while genuine 3-tick map change still resets cleanly!
      var tMap = 30000;
      fAim.apply(mkClaimedTick(18, aimPlayers(32.0, 30.0, surv), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: tMap, tv: false, commit: true);
      tMap += 2000;
      fAim.apply(mkClaimedTick(18, aimPlayers(34.0, 32.0, surv), map: 'fy_snow'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: tMap, tv: false, commit: true);
      tMap += 2000;
      final rotNow = fAim.apply(mkClaimedTick(18, aimPlayers(36.0, 34.0, surv), map: 'aim_map2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: tMap, tv: false, commit: true);
      expect(rotNow.mapSpoofing, isTrue);
      expect(rotNow.rotatingMaps, isTrue);

      // Advance 75s with quiet aim_map2 while periodic ghost events keep _aServerProven active!
      FilteredPlayers afterQuiet = rotNow;
      for (var k = 1; k <= 15; k++) {
        tMap += 5000;
        final wave = k.isEven ? [...surv, ...rotA.take(6)] : [...surv, ...rotB.take(6)];
        afterQuiet = fAim.apply(
          mkClaimedTick(6 + wave.length, aimPlayers(36.0 + k * 5.0, 34.0 + k * 5.0, wave), map: 'aim_map2'),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: tMap,
          tv: false,
          commit: true,
        );
      }
      expect(afterQuiet.filtering, isTrue);
      expect(afterQuiet.mapSpoofing, isTrue, reason: 'proven session must retain mapSpoofing across >60s quiet gap');
      expect(afterQuiet.rotatingMaps, isTrue, reason: 'proven session must retain rotatingMaps across >60s quiet gap');

      // Genuine 3-tick map change still confirms and resets cleanly!
      for (var k = 1; k <= 3; k++) {
        tMap += 2000;
        final chg = fAim.apply(
          mkClaimedTick(18, aimPlayers(115.0 + k * 2.0, 113.0 + k * 2.0, surv), map: 'de_train'),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: tMap,
          tv: false,
          commit: true,
        );
        if (k == 3) {
          expect(fAim.lastCommitResetReason, FakeFilterResetReason.mapChange);
          expect(fAim.acceptedDisplayMap, 'de_train');
          expect(chg.mapSpoofing, isFalse);
          expect(chg.rotatingMaps, isFalse);
        }
      }
    });

    test('RC1/RC3/RC5: early two-clock suspicion, slow-drip candidate witness bootstrap, delayed strong split proof, and stable zero-hidden ticks', () {
      PlayerInfo flt(String name, int score, double sec) =>
          PlayerInfo(name, score, _fmtTime(sec.floor()), durationSec: sec);

      // 1. RC1: Clean float32 two-clock separation triggers checking & suspicion immediately,
      //    NEVER hides on its own (0% FP on clean servers).
      final fSusp = FakePlayerFilter();
      final p0 = <PlayerInfo>[
        flt('RealA', 12, 300.0),
        flt('RealB', 10, 420.0),
        flt('GhostA', 8, 900.0),
        flt('GhostB', 7, 1100.0),
      ];
      final p1 = <PlayerInfo>[
        flt('RealA', 12, 302.0),
        flt('RealB', 10, 422.0),
        flt('GhostA', 8, 900.0),
        flt('GhostB', 7, 1100.0),
      ];
      fSusp.apply(_a2sTick(p0), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      final suspView = fSusp.apply(_a2sTick(p1), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(fSusp.a2sTwoClockSuspected, isTrue);
      expect(fSusp.hasStrongPreProofEvidence, isTrue);
      expect(fSusp.hasPreProofChurnEvidence, isTrue);
      expect(suspView.checking, isTrue);
      expect(suspView.filtering, isFalse);
      expect(suspView.hidden, 0, reason: 'two-clock suspicion alone must never hide players');

      // 2. RC1: Slow-drip singleton impossible arrivals (1 per tick across 2 independent ticks within 15s)
      //    exclusively in the ghost clock class bootstrap proof on split corroboration.
      final fSlow = FakePlayerFilter();
      // Tick 1 (t=1000): 2 reals + 2 ghosts
      fSlow.apply(
        _a2sTick([flt('R1', 10, 200.0), flt('R2', 9, 300.0), flt('G1', 5, 800.0), flt('G2', 4, 900.0)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      // Tick 2 (t=2000): 1 isolated impossible long arrival W1 (dur=1200 >= dt+60) -> candidate witness #1 (tick 2000)
      final s2 = fSlow.apply(
        _a2sTick([
          flt('R1', 10, 201.0),
          flt('R2', 9, 301.0),
          flt('G1', 5, 800.0),
          flt('G2', 4, 900.0),
          flt('W1', 3, 1200.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 2000,
        tv: false,
        commit: true,
      );
      expect(s2.filtering, isFalse);
      // Tick 3 (t=3000): 1 isolated impossible long arrival W2 (dur=1350 >= dt+60) -> candidate witness #2 (tick 3000)
      final s3 = fSlow.apply(
        _a2sTick([
          flt('R1', 10, 202.0),
          flt('R2', 9, 302.0),
          flt('G1', 5, 800.0),
          flt('G2', 4, 900.0),
          flt('W1', 3, 1200.0),
          flt('W2', 2, 1350.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      expect(s3.filtering, isFalse);
      // Tick 4 (t=5000, 2.0s after anchor t=3000): both W1 and W2 sit exclusively in frozen ghost clock class -> LOCKS!
      final s4 = fSlow.apply(
        _a2sTick([
          flt('R1', 10, 204.0),
          flt('R2', 9, 304.0),
          flt('G1', 5, 800.0),
          flt('G2', 4, 900.0),
          flt('W1', 3, 1200.0),
          flt('W2', 2, 1350.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(s4.filtering, isTrue, reason: 'slow-drip candidate witnesses across 2 ticks must bootstrap split-clock proof');
      expect(s4.hidden, 4);
      expect(s4.visible.map((p) => p.name).toList(), <String>['R1', 'R2']);

      // Same-tick pair (2 candidates on 1 tick only) must NOT bootstrap proof without a second independent tick.
      final fSameTick = FakePlayerFilter();
      fSameTick.apply(
        _a2sTick([flt('R1', 10, 200.0), flt('R2', 9, 300.0), flt('G1', 5, 800.0), flt('G2', 4, 900.0)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      fSameTick.apply(
        _a2sTick([
          flt('R1', 10, 201.0),
          flt('R2', 9, 301.0),
          flt('G1', 5, 800.0),
          flt('G2', 4, 900.0),
          flt('Same1', 3, 1200.0),
          flt('Same2', 2, 1350.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 2000,
        tv: false,
        commit: true,
      );
      final sameTickAfter = fSameTick.apply(
        _a2sTick([
          flt('R1', 10, 203.0),
          flt('R2', 9, 303.0),
          flt('G1', 5, 800.0),
          flt('G2', 4, 900.0),
          flt('Same1', 3, 1200.0),
          flt('Same2', 2, 1350.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 4000,
        tv: false,
        commit: true,
      );
      expect(sameTickAfter.filtering, isFalse);
      expect(sameTickAfter.hidden, 0);

      // Fresh <15s reconnect clears stale candidate witness (cannot poison real class later).
      final fReconn = FakePlayerFilter();
      fReconn.apply(
        _a2sTick([flt('R1', 10, 200.0), flt('R2', 9, 300.0), flt('G1', 5, 800.0), flt('G2', 4, 900.0)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      fReconn.apply(
        _a2sTick([
          flt('R1', 10, 201.0),
          flt('R2', 9, 301.0),
          flt('G1', 5, 800.0),
          flt('G2', 4, 900.0),
          flt('ReconnW', 3, 1200.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 2000,
        tv: false,
        commit: true,
      );
      // ReconnW reconnects fresh (<15s) while W2 arrives on another tick -> only 1 valid witness remains -> no proof!
      fReconn.apply(
        _a2sTick([
          flt('R1', 10, 202.0),
          flt('R2', 9, 302.0),
          flt('G1', 5, 800.0),
          flt('G2', 4, 900.0),
          flt('ReconnW', 0, 5.0),
          flt('W2', 2, 1350.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      final reconnAfter = fReconn.apply(
        _a2sTick([
          flt('R1', 10, 204.0),
          flt('R2', 9, 304.0),
          flt('G1', 5, 800.0),
          flt('G2', 4, 900.0),
          flt('ReconnW', 0, 5.0),
          flt('W2', 2, 1350.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 5000,
        tv: false,
        commit: true,
      );
      expect(reconnAfter.filtering, isFalse);

      // 3. RC3: Delayed strong split-clock proof outside `if (isGhostEvent)` locks on tick 4 (~3.7s)
      //    when backed by tick 2's >=3 direct long arrivals and 0 opposite-class evidence.
      final fRc3 = FakePlayerFilter();
      fRc3.apply(
        _a2sTick([flt('R1', 15, 200.0), flt('R2', 12, 350.0), flt('OldG1', 5, 800.0)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      // Tick 2 (t=2000): 4 direct long arrivals (isAsyncImp == true, _aEventTimes = [2000], no anchor yet for them).
      final r2 = fRc3.apply(
        _a2sTick([
          flt('R1', 15, 201.0),
          flt('R2', 12, 351.0),
          flt('OldG1', 5, 800.0),
          flt('D1', 4, 900.0),
          flt('D2', 3, 1020.0),
          flt('D3', 2, 1140.0),
          flt('D4', 1, 1260.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 2000,
        tv: false,
        commit: true,
      );
      expect(r2.filtering, isFalse);
      // Tick 3 (t=3000): anchor t=2000 is only 1000ms old (<1700ms) -> still checking.
      fRc3.apply(
        _a2sTick([
          flt('R1', 15, 202.0),
          flt('R2', 12, 352.0),
          flt('OldG1', 5, 800.0),
          flt('D1', 4, 900.0),
          flt('D2', 3, 1020.0),
          flt('D3', 2, 1140.0),
          flt('D4', 1, 1260.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 3000,
        tv: false,
        commit: true,
      );
      // Tick 4 (t=4000, 2.0s after tick 2, isGhostEvent == false!): delayed strong split proof locks immediately!
      final r4 = fRc3.apply(
        _a2sTick([
          flt('R1', 15, 203.0),
          flt('R2', 12, 353.0),
          flt('OldG1', 5, 800.0),
          flt('D1', 4, 900.0),
          flt('D2', 3, 1020.0),
          flt('D3', 2, 1140.0),
          flt('D4', 1, 1260.0),
        ]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 4000,
        tv: false,
        commit: true,
      );
      expect(r4.filtering, isTrue, reason: 'RC3 must lock on first corroborated float32 split after qualifying >=3 direct event');
      expect(r4.hidden, 5);
      expect(r4.visible.map((p) => p.name).toList(), <String>['R1', 'R2']);

      // 4. RC5: Proven A2S session stays stable (checking == false, phase == stable) across temporary
      //    zero-hidden variable-tail ticks while numerical deduction stays 0.
      final zeroHidden = fRc3.apply(
        _a2sTick([flt('R1', 15, 205.0), flt('R2', 12, 355.0)]),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 6000,
        tv: false,
        commit: true,
      );
      expect(zeroHidden.filtering, isTrue);
      expect(zeroHidden.hidden, 0);
      expect(zeroHidden.checking, isFalse, reason: 'RC5 must not flicker Checking players spinner on zero-hidden tick');
      expect(zeroHidden.phase, VerificationPhase.stable);
    });

    test('VerificationPhase.clean requires >=6 advancing complete ticks over >=15s for A2S and Q3', () {
      PlayerInfo flt(String name, int score, double sec) =>
          PlayerInfo(name, score, _fmtTime(sec.floor()), durationSec: sec);

      // A2S clean server: 6 ticks over 15s (every 3s) with 1:1 advancing durations and listed == claimed.
      final fClean = FakePlayerFilter();
      late FilteredPlayers lastA2s;
      for (var i = 0; i < 6; i++) {
        final t = 1000 + i * 3000;
        final off = i * 3.0;
        lastA2s = fClean.apply(
          _a2sTick([
            flt('Alice', 10 + i, 300.0 + off),
            flt('Bob', 8 + i, 500.0 + off),
            flt('Carol', 6, 700.0 + off),
          ]),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: t,
          tv: false,
          commit: true,
        );
        if (i < 5) {
          expect(lastA2s.phase, VerificationPhase.idle, reason: 'must not emit clean before 6 ticks / 15s (tick $i)');
        }
      }
      expect(lastA2s.phase, VerificationPhase.clean);
      expect(lastA2s.filtering, isFalse);
      expect(lastA2s.hidden, 0);

      // A2S truncated/masked server (claimed=10, listed=3) NEVER emits VerificationPhase.clean.
      final fMasked = FakePlayerFilter();
      late FilteredPlayers lastMasked;
      for (var i = 0; i < 8; i++) {
        final t = 1000 + i * 3000;
        final off = i * 3.0;
        lastMasked = fMasked.apply(
          _a2sTick([flt('Alice', 10, 300.0 + off), flt('Bob', 8, 500.0 + off)], claimed: 10),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: t,
          tv: false,
          commit: true,
        );
      }
      expect(lastMasked.phase, isNot(VerificationPhase.clean));

      // Q3 clean server: 6 ticks over 15s with monotonic non-dropping scores -> VerificationPhase.clean.
      final fQ3 = FakePlayerFilter();
      late FilteredPlayers lastQ3;
      for (var i = 0; i < 6; i++) {
        final t = 1000 + i * 3000;
        lastQ3 = fQ3.apply(
          _q3Tick([
            PlayerInfo('QReal1', 25 + i, '35'),
            PlayerInfo('QReal2', 18 + i, '42'),
            PlayerInfo('QReal3', 12 + i, '50'),
          ]),
          family: 'q3',
          gameKey: 'callofduty4',
          nowMs: t,
          tv: false,
          commit: true,
        );
      }
      expect(lastQ3.phase, VerificationPhase.clean);
      expect(lastQ3.filtering, isFalse);
      expect(lastQ3.hidden, 0);
    });

    test('explicit lastCommitHadBaselineReset fires on clean real map change and stays false on normal ticks and spoofed map flickers', () {
      PlayerInfo flt(String name, int score, double sec) =>
          PlayerInfo(name, score, _fmtTime(sec.round()), durationSec: sec);

      List<PlayerInfo> cleanRoster(double offsetSec, {int count = 6}) => <PlayerInfo>[
            for (var i = 0; i < count; i++) flt('Clean_$i', 10 + i, 300.0 + i * 25.0 + offsetSec),
          ];

      // 1. Normal clean ticks: lastCommitHadBaselineReset stays false.
      final fPlayReset = FakePlayerFilter();
      fPlayReset.apply(_a2sTick(cleanRoster(0.0), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      expect(fPlayReset.lastCommitHadBaselineReset, isFalse);
      expect(fPlayReset.lastCommitBaselineResetReason, FakeFilterResetReason.none);
      expect(fPlayReset.lastCommitResetReason, FakeFilterResetReason.none);

      fPlayReset.apply(_a2sTick(cleanRoster(1.65), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 2650, tv: false, commit: true);
      expect(fPlayReset.lastCommitHadBaselineReset, isFalse);

      // Clean HLDS changelevel resets durations to ~1s on new map -> fires playTimeRestart even when unproven!
      final afterChangelevel = fPlayReset.apply(
        _a2sTick(
          <PlayerInfo>[for (var i = 0; i < 6; i++) flt('Clean_$i', 0, 1.2 + i * 0.1)],
          map: 'de_inferno',
        ),
        family: 'goldsrc',
        gameKey: 'counterstrike16',
        nowMs: 4300,
        tv: false,
        commit: true,
      );
      expect(fPlayReset.lastCommitHadBaselineReset, isTrue);
      expect(fPlayReset.lastCommitBaselineResetReason, FakeFilterResetReason.playTimeRestart);
      expect(fPlayReset.lastCommitResetReason, FakeFilterResetReason.none, reason: 'legacy lastCommitResetReason stays none when unproven');
      expect(afterChangelevel.hidden, 0);
      expect(afterChangelevel.detected, 0);

      // Remaining young ticks right after changelevel (1.2s -> 2.85s -> 4.5s -> 6.15s -> 7.8s -> 9.45s -> 11.1s)
      // advance monotonically -> MUST stay lastCommitHadBaselineReset == false with 0 positives!
      for (var k = 1; k <= 6; k++) {
        final durBase = 1.2 + k * 1.65;
        final r = fPlayReset.apply(
          _a2sTick(
            <PlayerInfo>[for (var i = 0; i < 6; i++) flt('Clean_$i', i, durBase + i * 0.1)],
            map: 'de_inferno',
          ),
          family: 'goldsrc',
          gameKey: 'counterstrike16',
          nowMs: 4300 + k * 1650,
          tv: false,
          commit: true,
        );
        expect(fPlayReset.lastCommitHadBaselineReset, isFalse, reason: 'young increasing durations must not re-fire playTimeRestart (k=$k)');
        expect(fPlayReset.lastCommitBaselineResetReason, FakeFilterResetReason.none);
        expect(r.hidden, 0);
        expect(r.detected, 0);
      }

      // 2. Clean 2-tick map change (after 2 ticks on de_dust2) fires mapChange on tick 2 of de_nuke even when unproven!
      final fMapChange = FakePlayerFilter();
      fMapChange.apply(_a2sTick(cleanRoster(0.0), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      fMapChange.apply(_a2sTick(cleanRoster(2.0), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      // Tick 1 of de_nuke: pending, not yet reset.
      fMapChange.apply(_a2sTick(cleanRoster(4.0), map: 'de_nuke'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      expect(fMapChange.lastCommitHadBaselineReset, isFalse);
      expect(fMapChange.lastCommitMapPending, isTrue);
      // Tick 2 of de_nuke: confirmed real map change -> fires baseline reset!
      fMapChange.apply(_a2sTick(cleanRoster(6.0), map: 'de_nuke'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      expect(fMapChange.lastCommitHadBaselineReset, isTrue);
      expect(fMapChange.lastCommitBaselineResetReason, FakeFilterResetReason.mapChange);
      expect(fMapChange.lastCommitResetReason, FakeFilterResetReason.none);

      // 3. 1-2 tick spoofed map flickers on continuous roster MUST keep lastCommitHadBaselineReset == false!
      final fFlicker = FakePlayerFilter();
      fFlicker.apply(_a2sTick(cleanRoster(0.0), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      fFlicker.apply(_a2sTick(cleanRoster(2.0), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      // Flicker A -> B -> A:
      fFlicker.apply(_a2sTick(cleanRoster(4.0), map: 'de_inferno'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      expect(fFlicker.lastCommitHadBaselineReset, isFalse);
      fFlicker.apply(_a2sTick(cleanRoster(6.0), map: 'de_dust2'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      expect(fFlicker.lastCommitHadBaselineReset, isFalse);
      // Rotating A -> B -> C -> D (different map each tick):
      fFlicker.apply(_a2sTick(cleanRoster(8.0), map: 'de_train'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 9000, tv: false, commit: true);
      expect(fFlicker.lastCommitHadBaselineReset, isFalse);
      fFlicker.apply(_a2sTick(cleanRoster(10.0), map: 'de_mirage'), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 11000, tv: false, commit: true);
      expect(fFlicker.lastCommitHadBaselineReset, isFalse);

      // 4. Mid-session maxSlots change and 2nd consecutive empty tick set lastCommitHadBaselineReset == true.
      final fMisc = FakePlayerFilter();
      fMisc.apply(_a2sTick(cleanRoster(0.0), map: 'de_dust2', max: 32), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 1000, tv: false, commit: true);
      expect(fMisc.lastCommitHadBaselineReset, isFalse);
      fMisc.apply(_a2sTick(cleanRoster(2.0), map: 'de_dust2', max: 20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 3000, tv: false, commit: true);
      expect(fMisc.lastCommitHadBaselineReset, isTrue);
      // 1st empty tick uses grace -> false; 2nd consecutive empty tick resets -> true.
      fMisc.apply(_a2sTick(const <PlayerInfo>[], map: 'de_dust2', max: 20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 5000, tv: false, commit: true);
      expect(fMisc.lastCommitHadBaselineReset, isFalse);
      fMisc.apply(_a2sTick(const <PlayerInfo>[], map: 'de_dust2', max: 20), family: 'goldsrc', gameKey: 'counterstrike16', nowMs: 7000, tv: false, commit: true);
      expect(fMisc.lastCommitHadBaselineReset, isTrue);

      // 5. Q3 zero-score ticks (0 -> 0) stay false, positive -> 0 fires playTimeRestart once, and map change fires mapChange.
      final fQ3Reset = FakePlayerFilter();
      fQ3Reset.apply(
        _q3Tick(const <PlayerInfo>[PlayerInfo('Z1', 0, '30'), PlayerInfo('Z2', 0, '35'), PlayerInfo('Z3', 0, '40')], map: 'mp_crash'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 1000,
        tv: false,
        commit: true,
      );
      expect(fQ3Reset.lastCommitHadBaselineReset, isFalse);
      fQ3Reset.apply(
        _q3Tick(const <PlayerInfo>[PlayerInfo('Z1', 0, '30'), PlayerInfo('Z2', 0, '35'), PlayerInfo('Z3', 0, '40')], map: 'mp_crash'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 4000,
        tv: false,
        commit: true,
      );
      expect(fQ3Reset.lastCommitHadBaselineReset, isFalse, reason: 'unchanged Q3 0->0 warmup ticks must not emit restart');
      fQ3Reset.apply(
        _q3Tick(const <PlayerInfo>[PlayerInfo('Z1', 15, '30'), PlayerInfo('Z2', 12, '35'), PlayerInfo('Z3', 8, '40')], map: 'mp_crash'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 7000,
        tv: false,
        commit: true,
      );
      expect(fQ3Reset.lastCommitHadBaselineReset, isFalse);
      // Score collapse positive -> 0 fires playTimeRestart once:
      fQ3Reset.apply(
        _q3Tick(const <PlayerInfo>[PlayerInfo('Z1', 0, '30'), PlayerInfo('Z2', 0, '35'), PlayerInfo('Z3', 0, '40')], map: 'mp_crash'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 10000,
        tv: false,
        commit: true,
      );
      expect(fQ3Reset.lastCommitHadBaselineReset, isTrue);
      expect(fQ3Reset.lastCommitBaselineResetReason, FakeFilterResetReason.playTimeRestart);
      // Subsequent 0 -> 0 tick clears back to false:
      fQ3Reset.apply(
        _q3Tick(const <PlayerInfo>[PlayerInfo('Z1', 0, '30'), PlayerInfo('Z2', 0, '35'), PlayerInfo('Z3', 0, '40')], map: 'mp_crash'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 13000,
        tv: false,
        commit: true,
      );
      expect(fQ3Reset.lastCommitHadBaselineReset, isFalse);
      // Ordinary map change mp_crash -> mp_strike fires mapChange:
      fQ3Reset.apply(
        _q3Tick(const <PlayerInfo>[PlayerInfo('Z1', 0, '30'), PlayerInfo('Z2', 0, '35'), PlayerInfo('Z3', 0, '40')], map: 'mp_strike'),
        family: 'q3',
        gameKey: 'callofduty4',
        nowMs: 16000,
        tv: false,
        commit: true,
      );
      expect(fQ3Reset.lastCommitHadBaselineReset, isTrue);
      expect(fQ3Reset.lastCommitBaselineResetReason, FakeFilterResetReason.mapChange);
    });

    test('quake3 spectator follow-cam score switches never trigger false fake-player proof', () {
      final f = FakePlayerFilter();
      final ticks = <List<PlayerInfo>>[
        // Three real players (Alice 18, Bob 12, Carol 4) and three spectators copying their scores.
        const <PlayerInfo>[
          PlayerInfo('Alice', 18, '35'),
          PlayerInfo('Bob', 12, '42'),
          PlayerInfo('Carol', 4, '50'),
          PlayerInfo('Spec1', 18, '60'),
          PlayerInfo('Spec2', 18, '55'),
          PlayerInfo('Spec3', 12, '48'),
        ],
        // Spectators switch targets (18->12, 18->4, 12->0) while real players stay monotonic.
        const <PlayerInfo>[
          PlayerInfo('Alice', 18, '36'),
          PlayerInfo('Bob', 12, '41'),
          PlayerInfo('Carol', 4, '51'),
          PlayerInfo('Spec1', 12, '60'),
          PlayerInfo('Spec2', 4, '55'),
          PlayerInfo('Spec3', 0, '48'),
        ],
        // Spectators switch back to higher-score players.
        const <PlayerInfo>[
          PlayerInfo('Alice', 19, '35'),
          PlayerInfo('Bob', 13, '42'),
          PlayerInfo('Carol', 5, '50'),
          PlayerInfo('Spec1', 19, '61'),
          PlayerInfo('Spec2', 13, '54'),
          PlayerInfo('Spec3', 19, '49'),
        ],
        // Second round of follow-cam target switches downward.
        const <PlayerInfo>[
          PlayerInfo('Alice', 19, '35'),
          PlayerInfo('Bob', 13, '42'),
          PlayerInfo('Carol', 5, '50'),
          PlayerInfo('Spec1', 5, '61'),
          PlayerInfo('Spec2', 5, '54'),
          PlayerInfo('Spec3', 0, '49'),
        ],
      ];
      FilteredPlayers? last;
      for (var i = 0; i < ticks.length; i++) {
        last = f.apply(
          _q3Tick(ticks[i], map: 'q3dm17'),
          family: 'q3',
          gameKey: 'quake3',
          nowMs: 1000 + i * 3000,
          tv: false,
          commit: true,
        );
      }
      expect(last!.filtering, isFalse);
      expect(last.hidden, 0);
      expect(last.visible.length, 6);
    });
  });
}
