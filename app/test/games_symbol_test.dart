// 13 S98o: the Games symbol (the late 90s PC) reHLSW line icon.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/generated/icons.g.dart';

void main() {
  test('13 S98o reHLSW: RehlswIcon.games is the PC line icon (tower, monitor, screen, side, stand, keyboard)', () {
    final parts = iconParts(RehlswIcon.games);
    expect(parts, hasLength(7));
    expect(parts.where((p) => p.fill), isEmpty, reason: 'line icon: every part stroked');
    var r = parts.first.path.getBounds();
    for (final p in parts.skip(1)) {
      r = r.expandToInclude(p.path.getBounds());
    }
    expect(r.left, closeTo(1.5, 0.01));
    expect(r.top, closeTo(2, 0.01));
    expect(r.right, closeTo(14.75, 0.01));
    expect(r.bottom, closeTo(14.5, 0.01));
    final tower = parts.first.path.getBounds();
    expect(
      <double>[tower.left, tower.top, tower.right, tower.bottom],
      pairwiseCompare(<double>[1.5, 2, 5.75, 14], (double a, double b) => (a - b).abs() < 0.01, 'within 0.01'),
      reason: 'the tower at the left, full height',
    );
  });
}
