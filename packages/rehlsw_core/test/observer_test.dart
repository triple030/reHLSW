/// Observer clock-pair and frozen-clock regression tests.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 27, 12, 0, 0);

  group('obsClockPair and obsClockProof frozen-clock handling', () {
    test('catches frozen-clock proxy farm when o.seconds >= 60 and countGap >= 5', () {
      Seen snap(int step) => Seen(
        '198.51.100.80',
        27015,
        const ObsInfo('NMRiH Proxy Farm', 'nmo_broadway', 24, 32, 0, 'd', 17),
        t0.add(Duration(seconds: 60 * step)),
        [
          for (var i = 0; i < 8; i++) PlayerEntry('Survivor$i', 10 + i, 300 + i * 17),
        ],
      );

      final s0 = snap(0);
      final s1 = snap(1);
      final s2 = snap(2);

      final (shared, bad, ex) = obsClockPair(s0, s1);
      expect(shared, 8);
      expect(bad, 8);
      expect(ex, contains('300 s'));

      final proof = obsClockProof([s0, s1, s2]);
      expect(proof, isNotNull);
      expect(proof, contains('8 of 8'));
    });

    test('paused match server with frozen clocks and zero countGap stays 0% FP', () {
      Seen snap(int step) => Seen(
        '198.51.100.81',
        27015,
        const ObsInfo('Paused Match Server', 'de_dust2', 8, 12, 0, 'd', 48),
        t0.add(Duration(seconds: 60 * step)),
        [
          for (var i = 0; i < 8; i++) PlayerEntry('MatchPlayer$i', i, 600 + i * 11),
        ],
      );

      expect(obsClockProof([snap(0), snap(1), snap(2)]), isNull);
    });

    test('exempts freshly connected frozen clocks when o.seconds < 60', () {
      final a = Seen(
        '198.51.100.82',
        27015,
        const ObsInfo('Fresh Map', 'nmo_cabin', 20, 32, 0, 'd', 17),
        t0,
        [for (var i = 0; i < 6; i++) PlayerEntry('Fresh$i', 0, 40 + i)],
      );
      final b = Seen(
        '198.51.100.82',
        27015,
        const ObsInfo('Fresh Map', 'nmo_cabin', 20, 32, 0, 'd', 17),
        t0.add(const Duration(seconds: 25)),
        [for (var i = 0; i < 6; i++) PlayerEntry('Fresh$i', 0, 40 + i)],
      );
      final (shared, bad, _) = obsClockPair(a, b);
      expect(shared, 6);
      expect(bad, 0);
    });

    test('still exempts real servers during local clock jumps', () {
      final a = Seen(
        '198.51.100.83',
        27015,
        const ObsInfo('Real Server', 'de_inferno', 30, 32, 0, 'd', 48),
        t0,
        [for (var i = 0; i < 8; i++) PlayerEntry('Real$i', i, 500 + i * 23)],
      );
      // Local clock jumped +60 s (apparent gap 120 s while real server clocks advanced 60 s).
      final b = Seen(
        '198.51.100.83',
        27015,
        const ObsInfo('Real Server', 'de_inferno', 30, 32, 0, 'd', 48),
        t0.add(const Duration(seconds: 120)),
        [for (var i = 0; i < 8; i++) PlayerEntry('Real$i', i, 560 + i * 23)],
      );
      final (shared, bad, _) = obsClockPair(a, b);
      expect(shared, 8);
      expect(bad, 0);
    });

    test('catches CS2 farm with >= 10 named players and zero countGap on unchanged map', () {
      Seen snap(int step) => Seen(
        '198.51.100.162',
        10000,
        const ObsInfo('FB-CS.RU MIRAGE', 'de_mirage', 12, 64, 0, 'd', 17),
        t0.add(Duration(seconds: 60 * step)),
        [
          for (var i = 0; i < 12; i++) PlayerEntry('FakeNick_$i', i, 8700 + i * 19),
        ],
      );

      final proof = obsClockProof([snap(0), snap(1), snap(2)], steamPlayers: 12);
      expect(proof, isNotNull);
      expect(proof, contains('12 of 12'));
    });

    test('rejects zero-countGap proof on map change, bots > 0, or Valve Max Players privacy sentinel', () {
      Seen snap(int step, {String map = 'de_mirage', int bots = 0}) => Seen(
        '198.51.100.180',
        10002,
        ObsInfo('Server', map, 12, 64, bots, 'd', 17),
        t0.add(Duration(seconds: 60 * step)),
        [
          for (var i = 0; i < 12; i++) PlayerEntry('PlayerNick_$i', i, 8700 + i * 19),
        ],
      );

      // Map changed on probe 2 -> must not ban.
      expect(obsClockProof([snap(0, map: 'de_mirage'), snap(1, map: 'de_mirage'), snap(2, map: 'de_dust2')]), isNull);
      // Bots present -> must not ban on zero-countGap path.
      expect(obsClockProof([snap(0, bots: 2), snap(1, bots: 2), snap(2, bots: 2)]), isNull);

      // Valve CS:GO/CS2 host_players_show 1 "Max Players" privacy sentinel.
      final sentinel = [const PlayerEntry('Max Players', 20, 3692)];
      expect(obsIsPrivacySentinel(sentinel), isTrue);
      Seen privacySnap(int step) => Seen(
        '94.26.255.106',
        27055,
        const ObsInfo('FEAR PROJECT', 'de_mirage', 12, 20, 0, 'd', 17),
        t0.add(Duration(seconds: 60 * step)),
        sentinel,
      );
      expect(obsClockPair(privacySnap(0), privacySnap(1)), (0, 0, ''));
      expect(obsClockProof([privacySnap(0), privacySnap(1), privacySnap(2)]), isNull);
    });
  });
}
