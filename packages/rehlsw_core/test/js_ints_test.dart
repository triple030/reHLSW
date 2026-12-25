// Integers that must come out the same where an int has 64 bits and where it is a JS number.
// Runs on the VM with the suite, and as JavaScript with: dart test -p node test/js_ints_test.dart
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/int_math.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show parseSourceInfo;
import 'package:rehlsw_core/src/query/ut2004.dart' show utString;
import 'package:test/test.dart';

final Catalog _cat = Catalog.build(MapCatalogFiles(const {}));

ServerRow _row(String host, int port, {int no = 0}) => ServerRow(name: 'x', game: 'g', host: host, port: port, no: no);

List<String> _ipSorted(List<ServerRow> rows, bool asc) =>
    [for (final r in sortRows(rows, 'ip', asc, _cat)) '${r.host}:${r.port}#${r.no}'];

String _hex(List<int> b) => [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();

void main() {
  group('ByteReader.i64le', () {
    int read(List<int> b) => ByteReader(b).i64le();
    test('small, 32 bit and 48 bit values', () {
      expect(read([5, 0, 0, 0, 0, 0, 0, 0]), 5);
      expect(read([0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 0]), 0xFFFFFFFF);
      expect(read([0, 0, 0, 0, 1, 0, 0, 0]), 0x100000000);
      expect(read([1, 2, 3, 4, 5, 6, 0, 0]), 0x060504030201);
    });
    test('the largest exact JS number and its negative', () {
      expect(read([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x1F, 0]), 0x1FFFFFFFFFFFFF);
      expect(read([1, 0, 0, 0, 0, 0, 0xE0, 0xFF]), -0x1FFFFFFFFFFFFF);
    });
    test('negative values', () {
      expect(read(List.filled(8, 0xFF)), -1);
      expect(read([0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF]), -0x100000000);
    });
    test('moves 8 bytes and refuses a cut packet', () {
      final r = ByteReader([9, 1, 0, 0, 0, 0, 0, 0, 0, 7], 1);
      expect(r.i64le(), 1);
      expect(r.u8(), 7);
      expect(() => ByteReader(List.filled(7, 0)).i64le(), throwsA(isA<PacketError>()));
    });
    test('i64leText keeps every digit of a 64 bit id', () {
      String text(List<int> b) => ByteReader(b).i64leText();
      expect(text([1, 0, 0, 0, 1, 0, 0x10, 1]), '76561197960265729');
      expect(text(List.filled(8, 0xFF)), '-1');
      expect(text(List.filled(8, 0)), '0');
      expect(text([0, 0, 0, 0, 0, 0, 0, 0x80]), '-9223372036854775808');
    });
  });

  test('A2S info: the steamid and the app id under a 64 bit game id are exact', () {
    final p = Uint8List.fromList([
      0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17,
      ...utf8.encode('Name\x00map\x00folder\x00Desc\x00'),
      0, 0, 1, 16, 0, 0x64, 0x6C, 0, 1,
      ...utf8.encode('1.0\x00'),
      0x11, // a steamid and a game id follow
      1, 0, 0, 0, 1, 0, 0x10, 1,
      0xDB, 0x02, 0, 1, 0x7B, 0x56, 0x34, 0x12, // app 731 under a mod id
    ]);
    final d = GameDef(key: 'x', name: 'X', family: 'source');
    final raw = parseSourceInfo(d, p, const Endpoint('192.0.2.1', 27015), 5)!.raw!;
    expect(raw['steamid'], '76561197960265729');
    expect(raw['appid'], '731');
  });

  test('SteamID64 text and back', () {
    for (final (acc, id) in const [
      (0, '76561197960265728'),
      (1, '76561197960265729'),
      (246913, '76561197960512641'),
      (2039734271, '76561199999999999'),
      (2039734272, '76561200000000000'),
      (4294967295, '76561202255233023'),
    ]) {
      expect(SteamId(acc).steam64String, id);
      expect('${SteamId(acc)}', id);
      expect(SteamId(acc).profileUrl, 'https://steamcommunity.com/profiles/$id');
      expect(SteamId.tryParse(id)?.accountId, acc, reason: id);
    }
    expect(SteamId.tryParse('76561197960265727'), isNull);
    expect(SteamId.tryParse('76561202255233024'), isNull);
    expect(SteamId.tryParse('76569999999999999'), isNull);
  });

  group('IP sort key', () {
    test('keeps its numbers; names and IPv6 come after every address', () {
      expect(_row('10.0.0.2', 27015).ipSortKey, 10995116435847);
      expect(_row('255.255.255.255', 65535).ipSortKey, 0xFFFFFFFFFFFF);
      for (final h in ['example.com', '2001:db8::1', '1.2.3', '256.1.1.1']) {
        expect(_row(h, 1).ipSortKey, ipKeyNoIPv4, reason: h);
      }
      expect(ipKeyNoIPv4, greaterThan(0xFFFFFFFFFFFF));
    });

    test('sorts the address first, then the port, both ways, ties by arrival', () {
      final rows = [
        _row('200.0.0.1', 1, no: 1),
        _row('10.0.0.2', 65535, no: 2),
        _row('example.com', 5, no: 9),
        _row('10.0.0.2', 80, no: 8),
        _row('10.0.0.3', 1, no: 5),
        _row('::1', 5, no: 3),
        _row('10.0.0.2', 80, no: 6),
      ];
      expect(_ipSorted(rows, true),
          ['10.0.0.2:80#6', '10.0.0.2:80#8', '10.0.0.2:65535#2', '10.0.0.3:1#5', '200.0.0.1:1#1', '::1:5#3', 'example.com:5#9']);
      expect(_ipSorted(rows, false),
          ['::1:5#3', 'example.com:5#9', '200.0.0.1:1#1', '10.0.0.3:1#5', '10.0.0.2:65535#2', '10.0.0.2:80#6', '10.0.0.2:80#8']);
    });

    test('every fast sort agrees with its comparator, arrival numbers past 32 bit too', () {
      final rnd = Random(7);
      final rows = [
        for (var i = 0; i < 1500; i++)
          ServerRow(
            name: 'n${rnd.nextInt(40)}',
            game: 'g${rnd.nextInt(5)}',
            map: 'm${rnd.nextInt(9)}',
            host: rnd.nextInt(9) == 0 ? 'h.example' : '${rnd.nextInt(256)}.1.${rnd.nextInt(3)}.4',
            port: rnd.nextInt(65536),
            slotsCur: rnd.nextInt(64),
            slotsMax: 64,
            latency: rnd.nextInt(6) == 0 ? '' : '${rnd.nextInt(5000)}',
            online: rnd.nextBool(),
            no: (rnd.nextInt(1 << 20) - 1000) * 0x10000000 + i,
          ),
      ];
      // a player count past the counting sort takes the other path
      final wild = [...rows, ServerRow(name: 'w', game: 'g', slotsCur: 0x90000000, slotsMax: 64, pingValue: 0x90000000, no: 5)];
      for (final list in [rows, wild]) {
        for (final col in ['ip', 'latency', 'players', 'map', 'servers']) {
          for (final asc in [true, false]) {
            final want = List.of(list)..sort((a, b) => compareRows(a, b, col, asc, _cat));
            expect([for (final r in sortRows(list, col, asc, _cat)) r.no], [for (final r in want) r.no], reason: '$col $asc');
          }
        }
      }
    });
  });

  test('fnv32 is exact for every start value', () {
    final prime = BigInt.from(0x01000193), mask = BigInt.from(0xFFFFFFFF);
    final rnd = Random(3);
    for (var i = 0; i < 2000; i++) {
      final h = rnd.nextInt(0x100000000), v = rnd.nextInt(256);
      expect(fnv32(h, v), ((BigInt.from(h ^ v) * prime) & mask).toInt(), reason: '$h $v');
    }
  });

  test('a WebSocket frame past 64 KB carries its 8 byte length', () {
    final f = RconClient.wsMaskFrame(Uint8List(70000), maskSeed: 0);
    expect(f.sublist(0, 10), [0x81, 0xFF, 0, 0, 0, 0, 0, 1, 0x11, 0x70]);
  });

  test('a compact Unreal length past 32 bit is not cut to a small one', () {
    // the last length byte sits at bit 27: 0x20 there is 2^32, more than the packet holds, so the text runs to its end
    expect(utString(ByteReader([0x41, 0x80, 0x80, 0x80, 0x20, ...utf8.encode('abc')])), 'abc');
  });

  test('addBits7 keeps what goes past 32 bit', () {
    expect(addBits7(0x0FFFFFFF, 0xFF, 28), 0x7FFFFFFFF);
    expect(addBits7(1, 0x02, 7), 257);
  });

  test('a farm that claims two milliard players a server is still too busy to be real', () {
    final items = [for (var i = 0; i < 40; i++) FakeItem('8.8.4.4', 27015 + i, 'Server $i', 0x7FFFFFFF, 0x7FFFFFFF, 0, false, false)];
    final notes = FarmNotes()..set('8.8.4.4', 'sample: generated names');
    expect(judgeFakes(items, farms: notes).whereType<String>().where((r) => r.startsWith('farm: 40 servers with')), hasLength(40));
  });

  test('MD5 and SHA-256 of known texts', () {
    expect(_hex(md5(utf8.encode('abc'))), '900150983cd24fb0d6963f7d28e17f72');
    expect(sha256Hex(utf8.encode('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  });
}
