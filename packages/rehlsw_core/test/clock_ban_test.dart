// A wrong or jumping clock never makes a real server fake and never keeps a ban
// past its 30 days (04 F18a, F18b, I2).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 2, 12);

  test('P6: a clock jump between the three queries of a real server proves nothing (I2)', () {
    // a real server: 10 players, their times grow with the real 60 s between queries; query and list counts differ
    Seen seen(int k, int jump) => Seen(
      '203.0.113.20',
      27015,
      const ObsInfo('Real CS', 'de_dust2', 30, 32, 0, 'd', 48),
      t0.add(Duration(seconds: 60 * k + jump)),
      [for (var i = 0; i < 10; i++) PlayerEntry('player$i', i, 300 + 97 * i + 60 * k)],
    );
    for (var j1 = -200; j1 <= 200; j1 += 9) {
      for (final j2 in const [-120, -30, 0, 25, 90, 150]) {
        final proof = obsClockProof([seen(0, 0), seen(1, j1), seen(2, j1 + j2)]);
        expect(proof, isNull, reason: 'jumps $j1 s and ${j1 + j2} s made a real server fake: $proof');
      }
    }
  });

  test('a clock ban proven while the clock ran ahead ends 30 days after the clock is right (F18b, I2)', () {
    var clock = DateTime.utc(2038, 1, 19);
    final bans = BanList(MemoryTextStore(), now: () => clock);
    const ip = '203.0.113.21';
    bans.record(const Look(ip, 27015, clockBan, 'evidence', false, 3, 1, 1), clock);
    expect(bans.isBanned(ip, 27015), isTrue);
    clock = t0;
    // the server is real now: a clean look does not lift a clock ban (F18), so only the 30 days end it
    bans.record(const Look(ip, 27015, null, '', true, 3, 1, 1), clock);
    bans.prune(clock);
    expect(bans.isBanned(ip, 27015), isTrue);
    clock = t0.add(const Duration(days: 31));
    bans.prune(clock);
    expect(bans.isBanned(ip, 27015), isFalse, reason: 'a proof dated 2038 kept the ban for 11 years');
  });

  test('a ban file with proofs after now: kept 30 days from now, not until the date in the file (F18b)', () {
    final store = MemoryTextStore()
      ..files['banlist.tsv'] = '$banListVersion\n203.0.113.22\t27015\t$cloneBan\t2030-01-01T00:00:00.000Z\t2030-01-01T00:00:00.000Z\tx\n';
    var clock = t0;
    final bans = BanList(store, now: () => clock);
    bans.prune(clock);
    expect(bans.isBanned('203.0.113.22', 27015), isTrue);
    clock = t0.add(const Duration(days: 31));
    bans.prune(clock);
    expect(bans.isBanned('203.0.113.22', 27015), isFalse);
  });

  test('a clock jump never adds a ban by itself: nothing is banned without a look that proves it', () {
    var clock = t0;
    final bans = BanList(MemoryTextStore(), now: () => clock);
    bans.record(const Look('203.0.113.23', 27015, null, '', true, 3, 1, 1), clock);
    for (final c in [DateTime.utc(2038, 1, 19), DateTime.utc(1999, 1, 1), t0]) {
      clock = c;
      bans.prune(c);
      expect(bans.isBanned('203.0.113.23', 27015), isFalse);
      expect(bans.count, 0);
    }
  });
}
