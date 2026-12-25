/// Server info numbers and rcon player lines against hostile text (06 S7, 12 R37, 16 X5a).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  test('06 S7 a rule value too large to round gives no number', () {
    expect(detailNum('1e307'), isNull);
    expect(detailNum('1.7e308'), isNull);
    expect(detailNum('12.5'), '12.5');
  });

  test('12 R37 X5a lines of one letter and many blanks are read in linear time', () {
    for (final line in ['a${' ' * 2040}', '1 1 1 ${' ' * 2040}', '1 1 1 x${' ' * 2000}', '1 1.2.3.4:5 1 ${' ' * 2000}', '1 -1 1 1.2.3.4:5 ${' ' * 2000}']) {
      final text = '$line\n' * 400;
      final sw = Stopwatch()..start();
      parseRconPlayers(text);
      expect(sw.elapsedMilliseconds, lessThan(1500), reason: 'line starting ${line.substring(0, 7)}');
    }
  });

  test('05 L20 a title that starts with a formula sign survives the .csv export and import', () {
    final cat = shippedCatalog();
    final src = [
      ListEntry(host: '1.2.3.4', port: 27015, game: 'Half-Life', title: '-=[ CLAN ]=- Server'),
      ListEntry(host: '1.2.3.5', port: 27016, game: '@x', title: 'plain'),
    ];
    final (text, _) = exportList('L', src, '.csv', cat);
    expect(text, contains(";'-=[ CLAN ]=- Server"));
    final back = importList('L.csv', Uint8List.fromList(utf8.encode(text)), cat).items;
    expect(back.map((e) => e.title).toList(), ['-=[ CLAN ]=- Server', 'plain']);
    expect(back.map((e) => e.game).toList(), ['Half-Life', '@x']);
  });
}
