// Faster paths of the list rows (docs/perf) give the same results as the patterns they stand in for.
import 'dart:convert';
import 'dart:math';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/unicode_drop.dart';
import 'package:test/test.dart';

final RegExp _slotsRx = RegExp(r'^\s*(-?\d+)(?:\s*\((\d+)\))?\s*/\s*(\d+)');

(int, int) refSlots(String players) {
  final m = _slotsRx.firstMatch(players);
  if (m == null) return (0, 0);
  return (tryInt(m.group(2) ?? m.group(1)) ?? 0, tryInt(m.group(3)) ?? 0);
}

int refHumans(String players, bool bots) {
  if (!bots) return refSlots(players).$1;
  final m = _slotsRx.firstMatch(players);
  return m == null ? 0 : tryInt(m.group(1)) ?? 0;
}

bool _surrogate(int c) => c >= 0xD800 && c <= 0xDFFF;

String refStrip(String t) {
  // 02 rule 37b: a surrogate after the caret is no code
  bool code(int i) => t[i] == '^' && i + 1 < t.length && t[i + 1] != '^' && t.codeUnitAt(i + 1) > 0x20 && !_surrogate(t.codeUnitAt(i + 1));
  if (!t.contains('^')) return t;
  final sb = StringBuffer();
  for (var i = 0; i < t.length; i++) {
    if (code(i)) {
      i++;
      continue;
    }
    sb.write(t[i]);
  }
  return sb.toString();
}

bool refHas(String t) {
  for (var i = 0; i < t.length; i++) {
    if (t[i] == '^' && i + 1 < t.length && t[i + 1] != '^' && t.codeUnitAt(i + 1) > 0x20 && !_surrogate(t.codeUnitAt(i + 1))) return true;
  }
  return false;
}

int refIp(String host, int port) {
  final p = host.split('.');
  if (p.length != 4) return ipKeyNoIPv4;
  final b = <int>[];
  for (final x in p) {
    final n = RegExp(r'^\d{1,3}$').hasMatch(x) ? int.parse(x) : 256;
    if (n > 255) return ipKeyNoIPv4;
    b.add(n);
  }
  return (b[0] << 40) | (b[1] << 32) | (b[2] << 24) | (b[3] << 16) | port.clamp(0, 65535);
}

String refOneVersion(String v, Catalog c) {
  final m = RegExp(r'^[\d.]{1,20} - [\d.]{1,20} \(P(\d{1,3})\)$').firstMatch(v);
  return m == null ? v : c.goldVersion(int.parse(m.group(1)!));
}

String randomText(Random r, String alphabet, int max) => String.fromCharCodes([
      for (var i = r.nextInt(max + 1); i > 0; i--) alphabet.codeUnitAt(r.nextInt(alphabet.length)),
    ]);

void main() {
  final r = Random(11);

  test('players slots and humans match the pattern', () {
    final samples = <String>[
      '12 / 16', '10 (12) / 16', '0 / 0', '?', '', ' 3 / 4', '3/4', '3 /4', '-1 / 4', '1 (2) / 3x', '1 (2)/ 3', '12 / 16 ',
      '123456789 / 987654321', '1234567890 / 1', '1 / 12345678901', '1 (1234567890) / 2', '\u0663 / 4', '3 / \u0664', '3\t/ 4', '1 ( 2) / 3',
      '1 (2 ) / 3', '7 (8) / 9 / 10', '00012 / 0016', '5 () / 6',
    ];
    for (var i = 0; i < 20000; i++) {
      samples.add(randomText(r, '0123456789 ()/-a\t', 14));
    }
    for (final s in samples) {
      final row = ServerRow(name: 'x', game: 'g', players: s);
      final bots = ServerRow(name: 'x', game: 'g', players: s, botsByServer: true);
      expect(row.slots, refSlots(s), reason: s);
      expect(row.humans, refHumans(s, false), reason: s);
      expect(bots.humans, refHumans(s, true), reason: s);
    }
    for (var i = 0; i < 2000; i++) {
      final f = ServerRecord(name: 'n', game: 'g', players: r.nextInt(70), max: r.nextInt(70), bots: r.nextInt(70), host: 'h', port: 1, map: '', pingMs: 0);
      final s = playersText(f);
      expect(ServerRow(name: 'x', game: 'g', players: s).slots, refSlots(s), reason: s);
    }
  });

  test('colour codes strip and has as before', () {
    final samples = <String>['', '^', '^^', '^^1a', '^1Red^7 Rail', 'a^', 'a^ b', '^\u{1F600}x', '\u{1F600}^1\u{1F600}', '^^^^1', 'no codes'];
    for (var i = 0; i < 20000; i++) {
      samples.add(randomText(r, '^^^17a \u0001\u00e9', 12));
    }
    for (final s in samples) {
      expect(Q3Text.strip(s), refStrip(s), reason: s);
      expect(Q3Text.has(s), refHas(s), reason: s);
    }
  });

  test('ip sort key as before', () {
    final samples = <String>['1.2.3.4', '255.255.255.255', '256.1.1.1', '1.2.3', '1.2.3.4.5', '01.002.3.4', '1..3.4', 'a.b.c.d', '::1', '1.2.3.\u0664', '1234.1.1.1'];
    for (var i = 0; i < 20000; i++) {
      samples.add(randomText(r, '0123456789.a', 16));
    }
    for (final s in samples) {
      final port = r.nextInt(70000) - 1000;
      expect(ipKey(ServerRow(name: 'x', game: 'g', host: s, port: port)), refIp(s, port), reason: s);
    }
  });

  test('JSON from bytes as from the decoded text', () {
    final samples = <List<int>>[
      utf8.encode('{"a":[1,2,{"b":"x\\"y"}],"c":"\u00e9"}'),
      utf8.encode('[[[[[[[[[1]]]]]]]]]'),
      [0x7B, 0x22, 0x61, 0x22, 0x3A, 0x22, 0xC3, 0x22, 0x7D],
      [0x5B, 0x22, 0x5C, 0xC3, 0x22, 0x5D],
      [0x5B, 0x22, 0xFF, 0xFE, 0x22, 0x5D],
      utf8.encode('{"x": "\\u0000", "y": [true, false, null, -1.5e3]}'),
      <int>[],
    ];
    for (var i = 0; i < 20000; i++) {
      final t = randomText(r, '{}[]",:\\ab1-', 18);
      samples.add(utf8.encode(t));
      samples.add([for (final c in utf8.encode(t)) if (r.nextInt(8) == 0) 0x80 + r.nextInt(0x80) else c]);
    }
    for (final b in samples) {
      final want = boundedJson(utf8.decode(b, allowMalformed: true), maxChars: 64, maxDepth: 4);
      expect(boundedJsonBytes(b, maxBytes: 64, maxDepth: 4), want, reason: '$b');
    }
  });

  test('printable ASCII is in no drop range of the text cleaner', () {
    for (var i = 0; i + 1 < dropRanges.length; i += 2) {
      expect(dropRanges[i + 1] < 0x20 || dropRanges[i] >= 0x7F, isTrue, reason: '${dropRanges[i]}..${dropRanges[i + 1]}');
    }
    expect(TextSafe.clean('a\u0000b\u0001c\u007Fd e~', 100), 'abcd e~');
  });

  test('sort by game with the caller kept Game column as without it', () {
    final c = Catalog.build(DirCatalogFiles('../../data'));
    final rows = [
      for (var i = 0; i < 300; i++)
        ServerRow(
          name: i % 7 == 0 ? 'CS 1.3 server $i' : 'server $i',
          game: i % 3 == 0 ? 'Quake 3 Arena' : 'Half-Life (Steam)',
          folder: ['cstrike', 'valve', 'dod', 'cstrike13', ''][i % 5],
          proto: 45 + i % 4,
          version: i % 2 == 0 ? '1.1.0.8' : '',
          no: 300 - i,
        ),
    ];
    final memo = <ServerRow, String>{};
    for (final asc in [true, false]) {
      expect(sortRows(rows, 'game', asc, c, gameOf: (r) => memo[r] ??= gameCell(r, c)), sortRows(rows, 'game', asc, c));
    }
  });

  test('IPv4 bytes and backend list addresses as before', () {
    List<int>? refV4(String s) {
      final p = s.split('.');
      if (p.length != 4) return null;
      final b = <int>[];
      for (final x in p) {
        if (!RegExp(r'^\d{1,3}$').hasMatch(x)) return null;
        // a part with a leading zero is no address part (audit S-11)
        if (x.length > 1 && x.startsWith('0')) return null;
        final n = int.parse(x);
        if (n > 255) return null;
        b.add(n);
      }
      return b;
    }

    final samples = <String>['1.2.3.4', '255.255.255.255', '256.1.1.1', '01.2.3.4', '1.2.3', '1.2.3.4.5', '', '1..2.3', ' 1.2.3.4', '1.2.3.4:27015', '9.9.9.9:65535', '9.9.9.9:65536', '9.9.9.9:0', '[::1]:27015', '1.2.3.4:00027'];
    for (var i = 0; i < 20000; i++) {
      samples.add(randomText(r, '0123456789.:a[]', 22));
    }
    for (final s in samples) {
      expect(v4Bytes(s), refV4(s), reason: s);
      final i = s.lastIndexOf(':');
      Endpoint? ref;
      if (s.length >= 9 && s.length <= 64 && i > 0) {
        final ps = s.substring(i + 1);
        final port = RegExp(r'^\d{1,5}$').hasMatch(ps) ? int.parse(ps) : -1;
        final h = s.substring(0, i);
        if (port >= 1 && port <= 65535 && !h.startsWith('[')) ref = refV4(h) == null ? null : Endpoint(h, port);
      }
      if (!s.contains('[')) expect(serviceAddr(s), ref, reason: s);
    }
  });

  test('fake rules judge as before', () {
    final tv = RegExp(r'HLTV|\bAGTV\b|SourceTV|\bGOTV\b', caseSensitive: false);
    final dummy = RegExp(r'^\s*this is a dummy\b.{0,40}\bserver\b', caseSensitive: false);
    bool betterSameName(FakeItem a, FakeItem b) {
      if ((a.players > 0) != (b.players > 0)) return a.players > 0;
      if (a.answered != b.answered) return a.answered;
      if (a.infoOnly != b.infoOnly) return !a.infoOnly;
      if ((a.port == 27015) != (b.port == 27015)) return a.port == 27015;
      if ((a.port == 27960) != (b.port == 27960)) return a.port == 27960;
      return a.port < b.port;
    }

    List<String?> ref(List<FakeItem> items, bool farm) {
      final res = List<String?>.filled(items.length, null);
      final groups = <String, List<int>>{};
      final perIp = <String, (int, int)>{};
      final over32 = <String, int>{};
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        final h = it.host.toLowerCase();
        final nm = Q3Text.plain(it.name).trim().toLowerCase();
        if (nm.isNotEmpty) (groups['$h|$nm'] ??= []).add(i);
        if (it.goldSrc && it.max > fakeGoldSrcSlots && !tv.hasMatch(it.name)) over32[h] = (over32[h] ?? 0) + 1;
        final c = perIp[h] ?? (0, 0);
        final human = it.players - it.bots;
        perIp[h] = (c.$1 + 1, c.$2 + (human < 0 ? 0 : human));
      }
      final isFarmHost = <String, bool>{};
      if (farm) {
        perIp.forEach((h, v) {
          if (v.$1 > fakeFarmSize || (v.$1 > fakeBusySize && v.$2 >= fakeBusyAverage * v.$1)) {
            isFarmHost[h] = true;
          }
        });
      }
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        final h = it.host.toLowerCase();
        final (n, players) = perIp[h]!;
        final isFarm = isFarmHost[h] ?? false;
        final t = tv.hasMatch(it.name);
        final o = over32[h] ?? 0;
        final manyOver32 = n >= fakeCloneFlood && o >= fakeGoldSrcOver32Min && o * 2 >= n;
        if (dummy.hasMatch(it.name)) {
          res[i] = 'calls itself a dummy server';
        } else if (isFarm && n > fakeFarmSize) {
          res[i] = 'farm: $n servers on one address';
        } else if (isFarm && n > fakeBusySize && players >= fakeBusyAverage * n) {
          res[i] = 'farm: $n servers with $players players on one address';
        } else if (it.goldSrc &&
            (it.players > fakeGoldSrcSlots ||
                (it.max > fakeGoldSrcSlots &&
                    (it.max > fakeGoldSrcVisibleSlotsMax || manyOver32 || isFarm))) &&
            !t) {
          res[i] = it.max > fakeGoldSrcSlots
              ? '${it.max} slots (more than GoldSrc can have)'
              : '${it.players} players (more than GoldSrc can have)';
        } else if (it.goldSrc && it.max <= 0 && it.players > 0 && !t) {
          res[i] = '${it.players} players on 0 slots';
        } else if (it.max > 0 && it.players > it.max + fakeOverSlots && !t) {
          res[i] = '${it.players} players on ${it.max} slots';
        }
      }
      if (farm) {
        for (final g in groups.values) {
          if (g.length < fakeSameName || g.where((x) => items[x].players == 0).length * 2 < g.length) continue;
          final eligible = [for (final i in g) if (res[i] == null) i];
          if (eligible.isEmpty) continue;
          final h = items[eligible.first].host.toLowerCase();
          var keep = -1;
          if (!(isFarmHost[h] ?? false)) {
            keep = eligible.first;
            for (final i in eligible.skip(1)) {
              if (betterSameName(items[i], items[keep])) keep = i;
            }
          }
          for (final i in eligible) {
            if (i != keep) res[i] = 'same name ${g.length} times on one address, mostly empty';
          }
        }
      }
      return res;
    }

    // the edges: same name 20 times with half empty, farms of 60 and 61, busy 31 with 20 players each
    final edges = <List<FakeItem>>[
      [for (var i = 0; i < 20; i++) FakeItem('203.0.113.1', 27015 + i, 'Twin', i < 10 ? 0 : 3, 16, 0, false, false)],
      [for (var i = 0; i < 20; i++) FakeItem('203.0.113.1', 27015 + i, 'Twin', i < 9 ? 0 : 3, 16, 0, false, false)],
      [for (var i = 0; i < 60; i++) FakeItem('203.0.113.2', 27015 + i, 'F$i', 1, 16, 0, false, false)],
      [for (var i = 0; i < 61; i++) FakeItem('203.0.113.2', 27015 + i, 'F$i', 1, 16, 0, false, false)],
      [for (var i = 0; i < 31; i++) FakeItem('203.0.113.3', 27015 + i, 'B$i', 20, 32, 0, true, false)],
      [FakeItem('203.0.113.4', 27015, 'HLTV', 0, 128, 0, true, false), FakeItem('203.0.113.4', 27016, 'big', 0, 128, 0, true, false)],
    ];
    // F1a: every address counts as sampled a farm here (the count rules themselves are compared)
    FarmNotes all(List<FakeItem> items) {
      final f = FarmNotes();
      for (final it in items) {
        f.set(it.host, 'sample: test');
      }
      return f;
    }

    for (final items in edges) {
      expect(judgeFakes(items, farms: all(items)), ref(items, true));
    }
    expect(judgeFakes(edges[0]).first, startsWith('same name 20'));
    expect(judgeFakes(edges[1]).first, isNull);
    const names = ['Same', 'same', 'HLTV relay', 'This is a dummy test server', 'x SourceTV', 'Other', 'GOTV'];
    for (var round = 0; round < 200; round++) {
      final hosts = 1 + r.nextInt(6);
      final items = [
        for (var i = 0, n = r.nextInt(150); i < n; i++)
          FakeItem(['198.51.100.', '198.51.100.', 'A.example', 'a.example'][r.nextInt(4)] + '${r.nextInt(hosts)}', 27015 + i, names[r.nextInt(names.length)],
              r.nextInt(3) == 0 ? 0 : r.nextInt(70), [0, 16, 32, 33, 64][r.nextInt(5)], r.nextInt(4), r.nextBool(), false),
      ];
      for (final farm in [true, false]) {
        expect(judgeFakes(items, farm: farm, farms: all(items)), ref(items, farm));
      }
    }
  });

  test('one version as before', () {
    final c = Catalog.build(DirCatalogFiles('../../data'));
    final samples = <String>['1.1.1.0 - 1.1.2.2 (P46)', '1.1.1.0 - 1.1.2.2 (P48)', '1.32c', '', 'x - y (P1)', '1.0 - 2.0 (P1234)', '1.0 - 2.0 (P47) '];
    for (var i = 0; i < 5000; i++) {
      samples.add(randomText(r, '0123456789. -()P', 24));
    }
    for (final s in samples) {
      expect(oneVersion(s, c), refOneVersion(s, c), reason: s);
    }
  });

  test('sortByRows counting/bucket paths and reverseSortedByRows match compareRows across ties and edge values', () {
    final c = Catalog.build(DirCatalogFiles('../../data'));
    final rng = Random(42);
    const names = ['^1Alpha', 'alpha', 'Beta', 'Delta', 'Omega', ''];
    final rows = <ServerRow>[
      for (var i = 0; i < 800; i++)
        ServerRow(
          name: '${names[rng.nextInt(names.length)]} ${rng.nextInt(6)}',
          game: ['Quake 3 Arena', 'Half-Life (Steam)', 'Unreal Tournament'][rng.nextInt(3)],
          players: ['${rng.nextInt(17)} / 16', '${rng.nextInt(400)} / 500', '?', '3 (5) / 16'][rng.nextInt(4)],
          map: i < 400 ? 'q3dm${rng.nextInt(12)}' : 'custom_map_$i',
          latency: ['', '${rng.nextInt(250)}', '${2048 + rng.nextInt(4000)}', '0'][rng.nextInt(4)],
          online: rng.nextBool(),
          host: i % 9 == 0 ? '::1' : '10.0.${rng.nextInt(4)}.${rng.nextInt(250)}',
          port: 27960 + rng.nextInt(4),
          mode: ['FFA', 'CTF', 'ctf', 'Duel', ''][rng.nextInt(5)],
          version: ['1.32c', '1.32C', '1.36', ''][rng.nextInt(4)],
          folder: ['', 'cstrike', 'valve'][rng.nextInt(3)],
          no: (i * 13) % 800,
        ),
    ];
    for (final col in const ['servers', 'game', 'mode', 'players', 'map', 'latency', 'version', 'ip']) {
      final asc = sortRows(rows, col, true, c);
      final desc = sortRows(rows, col, false, c);
      final refAsc = List<ServerRow>.of(rows)..sort((a, b) => compareRows(a, b, col, true, c));
      final refDesc = List<ServerRow>.of(rows)..sort((a, b) => compareRows(a, b, col, false, c));
      expect([for (final x in asc) x.no], [for (final x in refAsc) x.no], reason: '$col asc');
      expect([for (final x in desc) x.no], [for (final x in refDesc) x.no], reason: '$col desc');
      final flipToDesc = reverseSortedByRows<ServerRow>(asc, (x) => x, col, c);
      final flipToAsc = reverseSortedByRows<ServerRow>(desc, (x) => x, col, c);
      expect([for (final x in flipToDesc) x.no], [for (final x in desc) x.no], reason: '$col flip asc->desc');
      expect([for (final x in flipToAsc) x.no], [for (final x in asc) x.no], reason: '$col flip desc->asc');
    }
  });
}
