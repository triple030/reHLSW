/// Lists audit: lists, masters, queries and text: hostile list files, master answers and packets (fakes only).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/ut2004.dart' show utString;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

int _ms(void Function() f) {
  final w = Stopwatch()..start();
  f();
  return w.elapsedMilliseconds;
}

ServerRecord _rec(String host, int port, {String name = 'x', String game = '', int queryPort = 0}) =>
    ServerRecord(name: name, game: game, players: 0, max: 8, map: 'm', pingMs: 1, host: host, port: port, queryPort: queryPort);

void main() {
  final cat = shippedCatalog();

  test('16 X91d audit S-05 (16 X5a): an old list file made of blob runs is read or refused at once (05 L21a)', () {
    // from every 5th offset the reader would walk 65000 blobs to the end of the file: half a minute for 400 KB
    final b = BytesBuilder()..add([9, 0, 0, 0, 0]);
    for (var i = 0; i < 80000; i++) {
      b.add([1, 0, 0, 0, 0xFF]);
    }
    final d = b.takeBytes();
    expect(_ms(() => importList('x.sl09', d, cat)), lessThan(1500));
  });

  test('16 X91d audit S-06: an exported .csv starts no cell with a formula sign (05 L20)', () {
    final l = [
      ListEntry(host: '1.2.3.4', port: 27015, game: '@SUM(1)', title: '=HYPERLINK("http://x","a")'),
      ListEntry(host: '1.2.3.5', port: 27015, game: 'Quake', title: '+cmd|x'),
      ListEntry(host: '1.2.3.6', port: 27015, game: 'Quake', title: 'A plain name'),
    ];
    final lines = exportList('x', l, '.csv', cat).$1.trim().split('\n');
    for (final ln in lines) {
      for (final cell in ln.split(';').skip(1)) {
        expect('=+-@\t\r'.contains(cell.isEmpty ? ' ' : cell[0]), isFalse, reason: ln);
      }
    }
    expect(lines[2], '1.2.3.6:27015;Quake;A plain name');
  });

  test('16 X91d audit S-07: an .sslf file of 100000 lines is read in a second (05 L21)', () {
    final text = 'SSLF\n${List.filled(100000, 'Server=hl:1.2.3.4:27015').join('\n')}';
    expect(_ms(() => importList('x.sslf', Uint8List.fromList(utf8.encode(text)), cat)), lessThan(2500));
  });

  test('16 X91d audit S-08: lists.json texts are cleaned at load, a long game text does not drop the entry (05 L27)', () {
    final rlo = String.fromCharCode(0x202E);
    final text = jsonEncode({
      'Current': 'Favorites',
      'Lists': {
        'Favorites': [
          {'Host': '1.2.3.4', 'Port': 27015, 'Game': 'g' * 100, 'Title': 'abc${rlo}def', 'QPort': 99999999, 'Key': 'k' * 90},
        ]
      }
    });
    final l = NamedLists.fromText(text);
    final e = l.entries('Favorites').single;
    expect(e.title, 'abcdef');
    expect(e.game.length, lessThanOrEqualTo(80));
    expect(e.qport, 0);
    expect(e.key.length, lessThanOrEqualTo(40));
  });

  test('16 X90a audit S-09: the MTA 0.5 list names no own network address (03 rule 34)', () {
    String row(String ip) => '<tr><td>1</td><td>name</td><td>$ip:2302</td><td>mode</td><td>1/8</td></tr>';
    final got = parseMta05('${row('127.0.0.1')}${row('192.168.1.5')}${row('10.0.0.1')}${row('8.8.4.4')}');
    expect([for (final e in got) e.host], ['8.8.4.4']);
  });

  test('16 X90c audit S-10: rows of a list page: a safety net of 1024 ports of one address, a hit is logged (03 rule 59)', () {
    final lines = <String>[];
    BoundLog.reset();
    BoundLog.sink = lines.add;
    addTearDown(() => BoundLog.sink = null);
    // a big real host passes whole: 600 servers on one address (the largest recorded: 61)
    expect(masterRows([for (var p = 1000; p < 1600; p++) _rec('8.8.4.4', p, queryPort: 7777)]).length, 600);
    expect(lines, isEmpty);
    final rows = masterRows([for (var p = 1000; p < 21000; p++) _rec('8.8.4.4', p, queryPort: 7777), _rec('8.8.8.8', 27015)]);
    expect(rows.length, masterRowsPerAddress + 1);
    expect(masterRowsPerAddress, 1024);
    expect(lines, ['Bound reached: 1024 ports per address in the rows of a master: 18976 rows left out (8.8.4.4)']);
  });

  test('16 X90c: a bound says at most 20 lines a run; a sink that throws stops nothing', () {
    final lines = <String>[];
    BoundLog.reset();
    BoundLog.sink = lines.add;
    addTearDown(() => BoundLog.sink = null);
    for (var i = 0; i < 50; i++) {
      BoundLog.hit('test bound', 'cut $i');
    }
    BoundLog.hit('other bound', 'cut');
    expect(lines.length, BoundLog.maxLines + 1);
    expect(lines[BoundLog.maxLines - 1], endsWith('(line 20 of this bound, no more this run)'));
    BoundLog.sink = (_) => throw StateError('disk full');
    BoundLog.hit('third bound', 'cut');
  });

  test('16 X90a audit S-11: an address with leading zeros is no address (octal for the system, decimal for the filter)', () {
    expect(v4Bytes('012.0.0.1'), isNull);
    expect(v4Bytes('1.2.3.04'), isNull);
    expect(v4Bytes('0.0.0.0'), [0, 0, 0, 0]);
    expect(v4Bytes('10.0.0.1'), [10, 0, 0, 1]);
    expect(targetOk('012.0.0.1', 27015), isFalse);
    expect(TargetSet().add([const Endpoint('8.8.4.4', 1), const Endpoint('08.8.4.4', 1), const Endpoint('008.8.4.4', 1)]).length, 1);
  });

  test('16 X5a audit S-12: a long number text of a server is judged at once (01 rules, 02 rule 80)', () {
    final s = '${'9' * 100000}x';
    expect(_ms(() => expect(tryDouble(s), isNull)), lessThan(500));
    expect(tryDouble('48'), 48);
    expect(tryDouble(' 1.5e3 '), 1500);
    expect(tryDouble('.5'), 0.5);
    expect(tryDouble('5.'), 5);
    expect(tryDouble('+7'), 7);
    expect(tryDouble('1.2.3'), isNull);
    expect(tryDouble('e5'), isNull);
  });

  test('16 X10a audit S-13: hidden characters above U+FFFF are dropped too (tags, private use planes)', () {
    final tag = String.fromCharCodes([0xDB40, 0xDC41]); // U+E0041 TAG LATIN CAPITAL LETTER A
    final priv = String.fromCharCodes([0xDB80, 0xDC00]); // U+F0000 private use
    final smile = String.fromCharCodes([0xD83D, 0xDE00]); // U+1F600
    final cjk = String.fromCharCodes([0xD840, 0xDC00]); // U+20000
    expect(TextSafe.clean('A${tag}B${priv}C'), 'ABC');
    expect(TextSafe.clean('A$smile$cjk'), 'A$smile$cjk');
  });

  test('16 X5a audit S-14: a UT2004 string of NULs is read at once (02 rule 60)', () {
    final b = Uint8List(70000);
    b[0] = 0x7F; // 63 + more length bytes
    b[1] = 0xFF;
    b[2] = 0x07; // about 65000
    expect(_ms(() {
      try {
        utString(ByteReader(b));
      } on PacketError {
        // a refusal is fine
      }
    }), lessThan(300));
  });

  test('16 X5 audit S-15: a short first part of a packed Source answer is no answer, never a range error (02 rule 27a)', () {
    Uint8List part(int number, List<int> rest) => Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, 0, 0, 0, 0x80, 1, number, ...rest]);
    final a = part(0, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x42, 0x5A, 0x68, 0, 0, 0, 0]);
    for (var n = 0; n < 12; n++) {
      final short = part(0, List.filled(n, 0));
      Object? got;
      try {
        got = reassemble([a, short]);
      } on PacketError catch (e) {
        got = e;
      }
      expect(got, isNotNull, reason: 'an answer or a packet error, never another error (length $n)');
    }
  });

  test('16 X10a audit S-16: the game text and the port of a record are bounded like its other fields (02 rule 84)', () {
    final rlo = String.fromCharCode(0x202E);
    final r = _rec('1.2.3.4', 70000, game: 'ab$rlo${'c' * 300}').cleaned();
    expect(r.game.contains(rlo), isFalse);
    expect(r.game.length, lessThanOrEqualTo(120));
    expect(r.port, 0);
    expect(_rec('1.2.3.4', -5).cleaned().port, 0);
    expect(_rec('1.2.3.4', 27015, game: 'Quake III Arena').cleaned().game, 'Quake III Arena');
  });

  test('16 X90a audit S-17: the packet gate stays quick over a list of 60000 addresses (02 rule 88)', () async {
    final clock = FakeClock();
    final gate = WireGate(clock);
    final w = Stopwatch()..start();
    for (var i = 0; i < 60000; i++) {
      await gate.take('8.${i >> 16 & 255}.${i >> 8 & 255}.${i & 255}', 27015);
    }
    final ms = w.elapsedMilliseconds;
    expect(ms, lessThan(3000));
  });

  test('16 X90c audit S-18: LAN answers: safety nets of 16384 rows and 1024 of one computer, a hit is logged once a search (09 N51)', () {
    final lines = <String>[];
    BoundLog.reset();
    BoundLog.sink = lines.add;
    addTearDown(() => BoundLog.sink = null);
    final rows = LanRows();
    final fam = lanFamily(cat, 'goldsrc');
    expect(fam, isNotEmpty);
    final d = fam.first;
    final ms = _ms(() {
      for (var i = 0; i < 30000; i++) {
        rows.assign(cat, fam, [
          ServerRecord(
              name: 'n', game: '', players: 0, max: 8, map: 'm', pingMs: 1, host: '10.${i >> 8 & 255}.${i & 255}.7', port: 27015, folder: (d.folders ?? const <String>[]).firstOrNull ?? '')
        ]);
      }
    });
    expect(rows.rows.length, LanRows.maxRows);
    expect((LanRows.maxRows, LanRows.maxPerHost), (16384, 1024));
    expect(ms, lessThan(5000));
    expect(lines, ['Bound reached: 16384 rows of a LAN search: further answers left out']);
    // one computer: a tournament box with 300 servers shows whole; one answering from every port is cut at 1024
    lines.clear();
    final box = LanRows();
    ServerRecord on(String host, int port) =>
        ServerRecord(name: 'n', game: '', players: 0, max: 8, map: 'm', pingMs: 1, host: host, port: port, folder: (d.folders ?? const <String>[]).firstOrNull ?? '');
    for (var p = 0; p < 300; p++) {
      box.assign(cat, fam, [on('192.168.9.8', 27015 + p)]);
    }
    expect(box.rows.length, 300);
    expect(lines, isEmpty);
    for (var p = 1; p < 5000; p++) {
      box.assign(cat, fam, [on('192.168.9.9', 20000 + p)]);
    }
    expect(box.rows.where((r) => r.host == '192.168.9.9').length, LanRows.maxPerHost);
    expect(box.rows.where((r) => r.host == '192.168.9.8').length, 300);
    expect(lines, ['Bound reached: 1024 LAN rows of one computer: further answers of 192.168.9.9 left out']);
  });

  test('favorites.json and history.json write schemaVersion: 1 and read legacy files cleanly', () {
    final lists = NamedLists()..add('Favorites', [ListEntry(host: '198.51.100.1', port: 27960, game: 'Quake 3 Arena', title: 'Arena')]);
    final favJson = lists.toJson();
    expect(favJson['schemaVersion'], NamedLists.schemaVersion);
    expect(NamedLists.readable(jsonEncode(favJson)), isTrue);
    expect(NamedLists.fromText(jsonEncode(favJson)).entries('Favorites').single.host, '198.51.100.1');
    // Legacy favorites.json without schemaVersion
    final legacyFav = jsonEncode({'Current': 'Favorites', 'Lists': favJson['Lists']});
    expect(NamedLists.readable(legacyFav), isTrue);
    expect(NamedLists.fromText(legacyFav).entries('Favorites').single.title, 'Arena');

    final hist = History(now: () => DateTime.utc(2026, 12, 19))..record('Quake 3 Arena', '198.51.100.2', 27960, 0, 'DM17');
    final histJson = hist.toJson();
    expect(histJson['schemaVersion'], History.schemaVersion);
    expect(History.readable(jsonEncode(histJson)), isTrue);
    expect(History.fromText(jsonEncode(histJson)).all.single.title, 'DM17');
    // Legacy bare JSON array history.json
    final legacyHist = jsonEncode([for (final e in hist.all) e.toJson()]);
    expect(History.readable(legacyHist), isTrue);
    expect(History.fromText(legacyHist).all.single.host, '198.51.100.2');
    // Unrelated JSON object without entries is not readable
    expect(History.readable('{"other": 1}'), isFalse);
  });

  test('parseConnectText, noPortHosts, and pasteInto cap oversized clipboard text', () {
    final prefix = '198.51.100.1:27015\nexample.org\n';
    final huge = '$prefix${'a' * (4 * 1024 * 1024)}\n198.51.100.2:27015\n';
    final lists = NamedLists();
    late ({List<(String, int, int)> valid, List<String> bad, String password}) parsed;
    late List<String> noPort;
    late (int, int, List<String>) pasted;
    final ms = _ms(() {
      parsed = parseConnectText(huge);
      noPort = noPortHosts(huge);
      pasted = pasteInto(lists, 'Favorites', huge);
    });
    expect(ms, lessThan(1000));
    expect(parsed.valid.any((a) => a.$1 == '198.51.100.1' && a.$2 == 27015), isTrue);
    expect(parsed.valid.any((a) => a.$1 == '198.51.100.2'), isFalse, reason: 'tail past cap is ignored');
    expect(noPort, ['example.org']);
    expect(pasted.$1, 1);
    expect(pasted.$3, contains('example.org'));
  });
}
