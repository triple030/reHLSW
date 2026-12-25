// Clock jumps for the automatic update look (14 U37a): a last look after now (clock set back
// one day, a run in 2038, a year ahead) never stops the next automatic look.
import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  bool look(String last, DateTime now) =>
      UpdateFlow.autoLook(updateAuto: '', lastCheck: last, now: now, gameRunning: false, canReplace: true, looking: false);

  final now = DateTime.utc(2026, 12, 2, 12);

  test('a last look in the future counts as no look (U37a)', () {
    for (final ahead in [const Duration(hours: 1), const Duration(days: 1), const Duration(days: 365)]) {
      expect(look(now.add(ahead).toIso8601String(), now), isTrue, reason: 'last look $ahead ahead');
    }
    expect(look(DateTime.utc(2038, 1, 19, 3, 14, 7).toIso8601String(), now), isTrue);
    // the normal cases stay
    expect(look(now.subtract(const Duration(hours: 2)).toIso8601String(), now), isFalse);
    expect(look(now.subtract(const Duration(hours: 21)).toIso8601String(), now), isTrue);
    expect(look('', now), isTrue);
    expect(look('not a date', now), isTrue);
  });
}
