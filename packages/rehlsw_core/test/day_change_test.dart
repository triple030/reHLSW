import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

// 05 L22b, L30e: "yesterday" and "N days ago" count calendar days, also across a daylight saving change.
void main() {
  // Central Europe: 2026-03-29 has 23 hours, 2026-10-25 has 25 (local midnights).
  final springDay = DateTime(2026, 3, 30).difference(DateTime(2026, 3, 29)).inHours;
  final fallDay = DateTime(2026, 10, 26).difference(DateTime(2026, 10, 25)).inHours;
  final skip = springDay == 23 && fallDay == 25 ? false : 'this machine has no daylight saving change on 2026-03-29';

  test('sinceText after the 23 hour day', () {
    expect(sinceText(DateTime(2026, 3, 29, 8), DateTime(2026, 3, 30, 10)), 'yesterday');
    expect(sinceText(DateTime(2026, 3, 28, 20), DateTime(2026, 3, 30, 10)), '2 days ago');
    expect(sinceText(DateTime(2026, 3, 22, 20), DateTime(2026, 3, 30, 10)), '8 days ago');
  }, skip: skip);

  test('sinceText after the 25 hour day', () {
    expect(sinceText(DateTime(2026, 10, 25, 8), DateTime(2026, 10, 26, 10)), 'yesterday');
    expect(sinceText(DateTime(2026, 10, 24, 23), DateTime(2026, 10, 26, 0, 30)), '2 days ago');
  }, skip: skip);

  test('historyWhen says Yesterday on the day after either change', () {
    expect(historyWhen(DateTime(2026, 3, 29, 21, 5), 1, DateTime(2026, 3, 30, 9)), 'Yesterday 21:05');
    expect(historyWhen(DateTime(2026, 10, 25, 21, 5), 1, DateTime(2026, 10, 26, 9)), 'Yesterday 21:05');
    expect(historyWhen(DateTime(2026, 3, 28, 21, 5), 1, DateTime(2026, 3, 30, 9)), '28.03. 21:05');
  }, skip: skip);

  test('plain days stay as they were', () {
    expect(sinceText(DateTime(2026, 6, 1, 23), DateTime(2026, 6, 2, 0, 30)), 'yesterday');
    expect(sinceText(DateTime(2026, 6, 2, 9), DateTime(2026, 6, 2, 11)), '2 hours ago');
    expect(historyWhen(DateTime(2026, 1, 1, 0, 0), 2, DateTime(2026, 1, 2, 0, 0)), 'Yesterday 00:00 (2x)');
    expect(historyWhen(DateTime(2025, 12, 31, 23, 59), 1, DateTime(2026, 1, 1, 0, 1)), 'Yesterday 23:59');
  });
}
