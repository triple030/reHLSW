// Clock jumps (back one day, forward one year, a run in 2038 then back): times stored in the
// future of the current clock never stop a ban from being looked at again (04 F18a, I2), and History times never read
// as a negative count (05 L30d).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 2, 12);

  test('History times after now read 0 minutes ago, never a negative count (L30d)', () {
    for (final at in [now.add(const Duration(minutes: 5)), now.add(const Duration(days: 1)), DateTime.utc(2038, 1, 19), DateTime.utc(2027, 12, 2)]) {
      final t = sinceText(at, now);
      expect(t, isNot(contains('-')), reason: '$at: $t');
      expect(t, '0 minutes ago');
    }
    // the normal cases stay
    expect(sinceText(now.subtract(const Duration(minutes: 7)), now), '7 minutes ago');
    expect(sinceText(now.subtract(const Duration(days: 1)), now), 'yesterday');
    expect(recentRows([('A', DateTime.utc(2038, 1, 19)), ('B', now.subtract(const Duration(days: 3)))], now), ['A  0 minutes ago', 'B  3 days ago']);
  });

  test('a ban proven while the clock ran ahead (2038) is looked at again once the clock is right (F18a, I2)', () {
    var clock = DateTime.utc(2038, 1, 19);
    final bans = BanList(MemoryTextStore(), now: () => clock);
    const ip = '203.0.113.9';
    bans.record(const Look(ip, 27015, 'fake players', 'evidence', false, 3, 1, 1), clock);
    expect(bans.isBanned(ip, 27015), isTrue);
    // the clock is set right: the look and the proof lie 11 years ahead
    clock = now;
    expect(bans.due(ip, 27015), isTrue, reason: 'a ban whose proof lies in the future must be looked at again');
    // a clean look lifts it as usual
    bans.record(const Look(ip, 27015, null, '', true, 3, 1, 1), clock);
    expect(bans.isBanned(ip, 27015), isFalse);
  });

  test('a look one day ahead (clock set back one day) does not hold the next look for a day (F18a)', () {
    var clock = now.add(const Duration(days: 1));
    final bans = BanList(MemoryTextStore(), now: () => clock);
    bans.seen('203.0.113.10', 27960, clock);
    clock = now;
    expect(bans.due('203.0.113.10', 27960), isTrue);
    // a look a minute ago still waits its 6 hours
    bans.seen('203.0.113.10', 27960, now.subtract(const Duration(minutes: 1)));
    expect(bans.due('203.0.113.10', 27960), isFalse);
  });
}
