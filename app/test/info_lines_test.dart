import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart' show trValue;
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/servers/info_window_2003.dart';

Future<void> _faces() async {
  for (final (fam, file) in const <(String, String)>[('Px Tahoma 11', 'px-tahoma-11.ttf'), ('Px Tahoma 13', 'px-tahoma-13.ttf')]) {
    final loader = FontLoader(fam)..addFont(Future<ByteData>.value(ByteData.sublistView(File('fonts/$file').readAsBytesSync())));
    await loader.load();
  }
}

/// The lines as cut by trying every shorter prefix, longest first.
List<(String, String)> _reference(List<(String, String)> items, double room) {
  final out = <(String, String)>[];
  final split = RegExp(r'(?<=, )|(?<= )');
  for (final (k, v0) in items) {
    final v = trValue(v0);
    var cur = '';
    var first = true;
    void put(String t) {
      out.add((first ? k : '', t));
      first = false;
    }

    for (final w in v.split(split)) {
      if (cur.isNotEmpty && Px.measure(cur + w, size: 11, raw: true) > room) {
        put(cur.trimRight());
        cur = '';
      }
      var piece = w;
      while (Px.measure(piece, size: 11, raw: true) > room && piece.length > 4) {
        var n = piece.length - 1;
        while (n > 1 && Px.measure(piece.substring(0, n), size: 11, raw: true) > room) {
          n--;
        }
        put(piece.substring(0, n));
        piece = piece.substring(n);
      }
      cur += piece;
    }
    put(cur.trimRight());
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_faces);

  test('06 S0a detail lines are cut as before for usual values', () {
    final items = <(String, String)>[
      ('Limits', 'a'),
      ('Mods', 'cstrike, dod, tfc, valve, gearbox, ricochet, dmc, czero, czeror, bshift, ns, ts, svencoop, ag, firearms'),
      ('Url', 'http://example.org/${'abcdefghij' * 12}/index.html'),
      ('Word', 'x' * 90),
      ('AddOns', ''),
    ];
    for (final room in <double>[60, 155, 340]) {
      expect(infoLines2003(items, room), _reference(items, room), reason: 'room $room');
    }
  });

  test('06 S0a a 2000 character word wraps without trying every prefix', () {
    final word = List.generate(2000, (i) => String.fromCharCode(97 + i % 26)).join();
    final sw = Stopwatch()..start();
    final lines = infoLines2003(<(String, String)>[('Rules', word)], 155);
    sw.stop();
    expect(lines.map((l) => l.$2).join(), word);
    for (final l in lines) {
      expect(Px.measure(l.$2, size: 11, raw: true), lessThanOrEqualTo(155));
    }
    expect(sw.elapsedMilliseconds, lessThan(3000));
  });
}
