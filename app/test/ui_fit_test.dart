// 13 S22: a text cut with "..." to a width gives the same cut as before and costs a few measures, however long it is.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/classic/fit_prefix.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/classic/px_paint.dart';

String _oldFit(String look, String s, double width) {
  if (s.isEmpty || PxPaint.width(look, s, raw: true) <= width) {
    return s;
  }
  var t = s;
  while (t.length > 1 && PxPaint.width(look, '$t...', raw: true) > width) {
    t = t.substring(0, t.length - 1);
  }
  return '${t.trimRight()}...';
}

void main() {
  test('13 S22 fitPrefix finds the longest prefix that fits, else 1', () {
    for (var max = 1; max < 40; max++) {
      for (var limit = 0; limit <= max + 1; limit++) {
        final want = limit < 1 ? 1 : (limit > max ? max : limit);
        expect(fitPrefix(max, (n) => n <= limit), want, reason: 'max $max limit $limit');
      }
    }
  });

  test('13 S22 PxPaint.fit cuts as the one character loop did', () {
    final texts = <String>['', 'a', 'ab', 'Quake III Arena server of the clan', '   spaced   out   text   ', 'x' * 300, '^1red ^2green name with a long tail of letters'];
    for (final w in <double>[5, 20, 60, 140, 400]) {
      for (final t in texts) {
        expect(PxPaint.fit('2003', t, w, raw: true), _oldFit('2003', t, w), reason: '"$t" at $w');
      }
    }
  });

  test('13 S22 a 100000 character text is cut in a blink', () {
    final long = 'w' * 100000;
    final t = Stopwatch()..start();
    final a = PxPaint.fit('2003', long, 120, raw: true);
    final b = Px.fit(long, 120, raw: true);
    t.stop();
    expect(a.endsWith('...'), isTrue);
    expect(b.endsWith('...'), isTrue);
    expect(a.length, lessThan(100));
    expect(t.elapsedMilliseconds, lessThan(1500));
  });

  test('13 S22 a cut never ends inside a surrogate pair', () {
    final text = '\u{1F600}' * 200;
    for (final w in <double>[20, 33, 47, 64, 101, 160]) {
      for (final cut in <String>[PxPaint.fit('2003', text, w, raw: true), Px.fit(text, w, raw: true)]) {
        final units = cut.substring(0, cut.length - 3).codeUnits;
        for (var i = 0; i < units.length; i++) {
          final hi = (units[i] & 0xFC00) == 0xD800, lo = (units[i] & 0xFC00) == 0xDC00;
          if (hi) {
            expect(i + 1 < units.length && (units[i + 1] & 0xFC00) == 0xDC00, isTrue, reason: 'lone high surrogate at $i, width $w');
          }
          if (lo) {
            expect(i > 0 && (units[i - 1] & 0xFC00) == 0xD800, isTrue, reason: 'lone low surrogate at $i, width $w');
          }
        }
      }
    }
  });
}
