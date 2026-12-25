// 12 R17b: the old looks' console wraps a long line in linear time and breaks normal text as before.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/classic/px_paint.dart' show PxPaint;
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

// the wrap as it was written first: one more character off the cut until the piece fits
List<String> _first(String look, String line, double width) {
  final out = <String>[];
  var cur = '';
  for (final word in line.replaceAll('\t', ' ').split(' ')) {
    final next = cur.isEmpty ? word : '$cur $word';
    if (PxPaint.width(look, Q3Text.strip(next), size: 11, raw: true) <= width || cur.isEmpty && PxPaint.width(look, Q3Text.strip(word), size: 11, raw: true) <= width) {
      cur = next;
      continue;
    }
    if (cur.isNotEmpty) {
      out.add(cur);
    }
    cur = word;
    while (PxPaint.width(look, Q3Text.strip(cur), size: 11, raw: true) > width && cur.length > 1) {
      var cut = cur.length - 1;
      while (cut > 1 && PxPaint.width(look, Q3Text.strip(cur.substring(0, cut)), size: 11, raw: true) > width) {
        cut--;
      }
      out.add(cur.substring(0, cut));
      cur = cur.substring(cut);
    }
  }
  out.add(cur);
  return out;
}

void main() {
  const samples = <String>[
    '',
    'hello',
    'status',
    'map: q3dm17 (The Longest Yard) with a rather long description of the map that has to wrap',
    '  leading and   multiple    spaces  between words  ',
    'tab\tseparated\tvalues and a verylongwordwithoutanyspacesthatisfarlongerthanthelineitselfandmustbecut then more',
    '^1red ^2green ^3yellow text with colours and some more words to reach the end of the line',
    'x',
    'a b c d e f g h i j k l m n o p q r s t u v w x y z a b c d e f g h i j k l m n o p q r s t u v w x y z',
    'hostname "Some Server" sv_maxclients 32 g_gametype 0 timelimit 20 fraglimit 30 capturelimit 8',
  ];

  test('12 R17b normal lines break as they did', () {
    for (final w in <double>[40, 90, 200, 333, 640]) {
      for (final s in samples) {
        expect(wrapOldConsoleLine('2003', s, w), _first('2003', s, w), reason: '"$s" at $w');
      }
    }
  });

  test('12 R17b a long line without spaces wraps fast and in whole', () {
    final line = List.filled(20000, 'x').join();
    final t = Stopwatch()..start();
    final pieces = wrapOldConsoleLine('2003', line, 300);
    t.stop();
    expect(pieces.join(), line);
    expect(pieces.length, greaterThan(10));
    expect(t.elapsedMilliseconds, lessThan(1500));
  });

  test('12 R17b a thousand long lines wrap fast', () {
    final line = 'word ' * 4000;
    final t = Stopwatch()..start();
    for (var i = 0; i < 40; i++) {
      wrapOldConsoleLine('2003', line, 300);
    }
    t.stop();
    expect(t.elapsedMilliseconds, lessThan(3000));
  });
}
