// 02 rule 37, 37a: server and player names per family shown clean. Live names of 14 games:
// every Quake 3 colour code gone in the plain text, ezQuake and DarkPlaces `^xRGB` codes too, no control
// bytes; Unreal Engine 2 colour codes (0x1B and 3 colour bytes) gone in the names of the UT2004 master too.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show parseDetails, parseSourceInfo;
import 'package:rehlsw_core/src/query/ut2004.dart' show cleanUtName;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

Uint8List _utStr(List<int> s) => concatBytes([[s.length + 1], s, [0]]);
Uint8List _utPk(List<int> body) => concatBytes([le32(body.length), body]);

void main() {
  test('live names: the plain text has no colour code and no control byte', () {
    final lines = File('${Directory.current.path}/test/fixtures/assign/names-2026-12-02.jsonl').readAsLinesSync();
    expect(lines.length, greaterThan(150));
    final bad = <String>[];
    for (final l in lines) {
      final j = jsonDecode(l) as Map<String, Object?>;
      final raw = j['name']! as String;
      final plain = TextSafe.clean(Q3Text.plain(raw), 200);
      if (Q3Text.has(plain) || RegExp(r'\^x[0-9a-fA-F]{3}').hasMatch(raw) && plain.contains(RegExp(r'[0-9A-Fa-f]{3}[A-Z]'))) {
        bad.add('${j['game']}: ${jsonEncode(plain)}');
      }
      if (plain.runes.any((c) => c < 0x20 || c == 0x7F)) bad.add('${j['game']} control: ${jsonEncode(plain)}');
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('ezQuake and DarkPlaces codes: ^x and 3 hex digits, ^x and 6; plain Quake 3 codes as before', () {
    expect(Q3Text.strip(r'^2Yr^4ti^7sh - ^xF80Kadingir ^1Prairie'), 'Yrtish - Kadingir Prairie');
    expect(Q3Text.strip(r'.D Y M ^4EU ^xFF8000OSP ^7FFA'), '.D Y M EU OSP FFA');
    expect(Q3Text.strip(r'^xmas'), 'mas');
    // the old app's one pass stays (golden q3-colour-codes); what is shown cleans a doubled code first
    expect(Q3Text.strip(r'a^^1b'), 'a^b');
    expect(Q3Text.plain(r'  ^^77AW FFA'), '  AW FFA');
    expect(Q3Text.plain(r'^^22[LcF<<>^^77Excessive]'), '[LcF<<>Excessive]');
    expect(Q3Text.plain(r'^1Red^7White'), 'RedWhite');
    expect(Q3Text.has(r'^xF80'), isTrue);
  });

  test('Quake 4 codes: ^c and 3 digits (live names of master.quakehub.net, 2026-12-02)', () {
    expect(Q3Text.plain(r'^3W^5w^3W ^c999Quake^c9024^c999.net ^c179Europe ^c999[beta]'), 'WwW Quake4.net Europe [beta]');
    expect(Q3Text.plain(r'^3W^5w^3W ^c999Quake^c9024^c999.net ^c049N^c999orthern ^c960EU ^c999[beta]'), 'WwW Quake4.net Northern EU [beta]');
    expect(Q3Text.plain(r'^c070WwW.Quake4^c900Moskow.ru   ^c070CTF  ^c129(Base)'), 'WwW.Quake4Moskow.ru   CTF  (Base)');
    expect(Q3Text.plain(r'^3W^5w^3W ^c999Quake^c9024^c999.net ^c902New ^c999Jer^c249sey'), 'WwW Quake4.net New Jersey');
    expect(Q3Text.plain(r'^2Q4 ^c779High Table ^1U^7S^4A ^2Base'), 'Q4 High Table USA Base');
    // fewer than 3 digits: the Quake 3 code of two characters
    expect(Q3Text.plain(r'^c12x'), '12x');
  });

  test('hostile names (review 2026-12-02): a caret never cuts a surrogate pair, only codes are left out', () {
    bool wellFormed(String s) => !RegExp(r'[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]').hasMatch(s);
    for (final n in ['^\u{1F600}smile', '^^\u{1F600}', 'a^\u{10348}^7b', '^\u{1F600}^\u{1F600}']) {
      expect(wellFormed(Q3Text.plain(n)), isTrue, reason: n);
      expect(wellFormed(Q3Text.strip(n)), isTrue, reason: n);
      expect(Q3Text.has(n.replaceAll('^7', '')), isFalse, reason: n);
    }
    expect(Q3Text.plain('^\u{1F600}smile'), '^\u{1F600}smile');
    expect(Q3Text.plain('^1^2^3^7'), '');
    expect(Q3Text.plain('^' * 65536).length, 65536);
  });

  test('UT2004 master names: the colour code with its three bytes is gone (live: "Team Rockstar Gamers.nl")', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var step = 0;
    final name = [0x1B, 0xFF, 0x01, 0x01, ...'Team'.codeUnits, 0x1B, 0xFF, 0xFF, 0xFF, ...' Rockstar'.codeUnits];
    final rec = concatBytes([v4Bytes('198.51.100.60')!, le16(7777), le16(7778), _utStr(name), _utStr('DM-Rankin'.codeUnits), _utStr('xDeathMatch'.codeUnits), [2, 16], le32(0)]);
    net.tcpServer(
      '198.51.100.20',
      28902,
      FakeTcpServer(
        greeting: _utPk(_utStr('CHALLENGE'.codeUnits)),
        answer: (_) => switch (++step) {
          1 => _utPk(_utStr('APPROVED'.codeUnits)),
          2 => _utPk(_utStr('VERIFIED'.codeUnits)),
          3 => concatBytes([_utPk(le32(1)), _utPk(rec)]),
          _ => null,
        },
      ),
    );
    final env = QueryEnv(catalog: Catalog.build(MapCatalogFiles({'games/index.yml': 'files: []\n'})), net: net, clock: clock);
    final l = await clock.run(() => ut2004List(env, '198.51.100.20', 28902));
    expect(l.single.name, 'Team Rockstar');
  });

  test('C0 control chars like SOH (0x01) are stripped and leading space trimmed in display and sorting', () {
    const ugcRaw = '\x01\x01\x01\x01\x01 UGC.GS | Zombie Plague';
    const napasRaw = '\x01 Public | Napas Project';

    expect(TextSafe.clean(ugcRaw), ' UGC.GS | Zombie Plague');
    expect(TextSafe.cleanName(ugcRaw), 'UGC.GS | Zombie Plague');
    expect(TextSafe.stripControls(ugcRaw), 'UGC.GS | Zombie Plague');
    expect(Q3Text.plain(ugcRaw), 'UGC.GS | Zombie Plague');

    expect(TextSafe.cleanName(napasRaw), 'Public | Napas Project');
    expect(TextSafe.stripControls(napasRaw), 'Public | Napas Project');
    expect(Q3Text.plain(napasRaw), 'Public | Napas Project');

    // Also verified through A2S_INFO (0x49), legacy details (0x6D), and static feed decoding.
    final cat = Catalog.build(MapCatalogFiles({'games/index.yml': 'files: []\n'}));
    const csDef = GameDef(key: 'counterstrike16', name: 'Counter-Strike 1.6', family: 'goldsrc', steamApp: 10);
    const ep = Endpoint('198.51.100.10', 27015);
    final a2sPkt = concatBytes([
      [0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48],
      utf8.encode(ugcRaw), [0],
      utf8.encode('zm_dust2'), [0],
      utf8.encode('cstrike'), [0],
      utf8.encode('Counter-Strike'), [0],
      [10, 0, 12, 32, 0, 0x64, 0x6C, 0, 1],
      utf8.encode('1.1.2.7'), [0],
    ]);
    final a2sRec = parseSourceInfo(csDef, a2sPkt, ep, 25)!;
    expect(a2sRec.name, 'UGC.GS | Zombie Plague');
    expect(a2sRec.cleaned().name, 'UGC.GS | Zombie Plague');

    final detailsPkt = concatBytes([
      [0xFF, 0xFF, 0xFF, 0xFF, 0x6D],
      utf8.encode('198.51.100.10:27015'), [0],
      utf8.encode(napasRaw), [0],
      utf8.encode('de_dust2'), [0],
      utf8.encode('cstrike'), [0],
      utf8.encode('Counter-Strike'), [0],
      [8, 32, 48, 0x64, 0x6C, 0, 0, 1, 0],
    ]);
    final detRec = parseDetails(csDef, detailsPkt, ep, 25)!;
    expect(detRec.name, 'Public | Napas Project');

    final feedRec = decodeFeedRow(csDef, {'a': '8.8.8.10:27015', 'n': ugcRaw, 'm': 'zm_dust2', 'p': 10, 'x': 32})!;
    expect(feedRec.name, 'UGC.GS | Zombie Plague');

    // Alphabetical sorting places UGC under U and Public under P, never before ! or A.
    final rows = [
      ServerRow(name: ugcRaw, game: csDef.name, host: '198.51.100.1', port: 27015, no: 1),
      ServerRow(name: napasRaw, game: csDef.name, host: '198.51.100.2', port: 27015, no: 2),
      ServerRow(name: '! Top Clan', game: csDef.name, host: '198.51.100.3', port: 27015, no: 3),
      ServerRow(name: 'Alpha Server', game: csDef.name, host: '198.51.100.4', port: 27015, no: 4),
      ServerRow(name: 'Zebra Server', game: csDef.name, host: '198.51.100.5', port: 27015, no: 5),
    ];
    final sorted = sortRows(rows, 'servers', true, cat);
    expect([for (final r in sorted) r.plain], [
      '! Top Clan',
      'Alpha Server',
      'Public | Napas Project',
      'UGC.GS | Zombie Plague',
      'Zebra Server',
    ]);
    for (final r in sorted) {
      expect(r.plain.codeUnits.any((c) => c < 0x20 || c == 0x7F), isFalse);
      expect(r.plainFold.codeUnits.any((c) => c < 0x20 || c == 0x7F), isFalse);
    }

    // Real colour codes and international UTF-8 remain intact.
    expect(TextSafe.cleanName('^1Red ^7Server'), '^1Red ^7Server');
    expect(Q3Text.plain('^1Red ^7Server'), 'Red Server');
    expect(TextSafe.cleanName('\x01 ^1Red ^7Server'), '^1Red ^7Server');
    expect(Q3Text.plain('\x01 ^1Red ^7Server'), 'Red Server');
    expect(cleanUtName('\x1B\xFF\x01\x01Team\x1B\xFF\xFF\xFF Rockstar'), 'Team Rockstar');
    expect(TextSafe.cleanName('España CLÁSSICO Сервер 日本語'), 'España CLÁSSICO Сервер 日本語');
    expect(Q3Text.plain('España CLÁSSICO Сервер 日本語'), 'España CLÁSSICO Сервер 日本語');
    expect(sortFold('España CLÁSSICO'), 'espana classico');
  });
}
