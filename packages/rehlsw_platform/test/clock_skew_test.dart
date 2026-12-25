/// A wrong clock on the program's computer: signed files carry times, the checks use versions; a last look
/// stored while the clock ran ahead must not stop the automatic update look for as long as the clock was wrong (14 U37).
library;

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  bool look(String last, DateTime now) =>
      UpdateFlow.autoLook(updateAuto: '', lastCheck: last, now: now, gameRunning: false, canReplace: true, looking: false);

  test('a last look in the future (the clock ran ahead, then was set right) counts as due', () {
    final now = DateTime.utc(2026, 12, 2, 12);
    expect(look(DateTime.utc(2031, 1, 1).toIso8601String(), now), isTrue);
    expect(look(now.add(const Duration(minutes: 5)).toIso8601String(), now), isTrue);
  });

  test('a look 2 hours ago is not due, 20 hours ago is', () {
    final now = DateTime.utc(2026, 12, 2, 12);
    expect(look(now.subtract(const Duration(hours: 2)).toIso8601String(), now), isFalse);
    expect(look(now.subtract(const Duration(hours: 20)).toIso8601String(), now), isTrue);
  });
}
