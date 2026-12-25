// Names in old code pages (Chinese, Korean,
// Japanese, Traditional Chinese, Latin-1 protocols). Valid UTF-8 stays as it is; other bytes are read by structure and
// scores (02-queries rules 94, 94b). A guess, never a throw.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/legacy_tables.g.dart';
import 'package:rehlsw_core/src/common/legacy_text.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

// bytes as the servers send them (made with Python: 'text'.encode('gbk') and so on)
const List<int> gbkServer = [0xD6, 0xD0, 0xB9, 0xFA, 0xB7, 0xFE, 0xCE, 0xF1, 0xC6, 0xF7, 0x20, 0x43, 0x53, 0x31, 0x2E, 0x35];
const String gbkServerText = '\u4e2d\u56fd\u670d\u52a1\u5668 CS1.5';
const List<int> cp1251Hello = [0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, 0x20, 0xEC, 0xE8, 0xF0];
const String cp1251HelloText = '\u041f\u0440\u0438\u0432\u0435\u0442 \u043c\u0438\u0440';
const List<int> cp1252Cafe = [0x43, 0x61, 0x66, 0xE9, 0x20, 0x53, 0x65, 0xF1, 0x6F, 0x72];
const String cp1252CafeText = 'Caf\u00e9 Se\u00f1or';
const List<int> cp1252Umlaut = [0x4D, 0xFC, 0x6C, 0x6C, 0x65, 0x72, 0x73, 0x20, 0x4B, 0x6E, 0x65, 0x69, 0x70, 0x65];
const String cp1252UmlautText = 'M\u00fcllers Kneipe';

const List<int> kor = [0x5B, 0x4B, 0x4F, 0x52, 0x5D, 0x20, 0xC4, 0xAB, 0xBD, 0xBA, 0x20, 0x31, 0x2E, 0x36, 0x20, 0xBC, 0xAD, 0xB9, 0xF6];
const String korText = '[KOR] \uce74\uc2a4 1.6 \uc11c\ubc84';
const List<int> korZombie = [0xC1, 0xBB, 0xBA, 0xF1, 0x20, 0xB8, 0xF0, 0xB5, 0xE5, 0x20, 0xC3, 0xCA, 0xBA, 0xB8, 0x20, 0xC8, 0xAF, 0xBF, 0xB5];
const String korZombieText = '\uc880\ube44 \ubaa8\ub4dc \ucd08\ubcf4 \ud658\uc601';
const List<int> korShort = [0xC7, 0xD1, 0xB1, 0xB9];
const String korShortText = '\ud55c\uad6d';
const List<int> jpServer = [0x93, 0xFA, 0x96, 0x7B, 0x8C, 0xEA, 0x83, 0x54, 0x81, 0x5B, 0x83, 0x6F, 0x81, 0x5B];
const String jpServerText = '\u65e5\u672c\u8a9e\u30b5\u30fc\u30d0\u30fc';
const List<int> jpWelcome = [0x8F, 0x89, 0x90, 0x53, 0x8E, 0xD2, 0x8A, 0xBD, 0x8C, 0x7D, 0x20, 0x43, 0x53, 0x31, 0x2E, 0x36];
const String jpWelcomeText = '\u521d\u5fc3\u8005\u6b53\u8fce CS1.6';
const List<int> jpShort = [0x93, 0xFA, 0x96, 0x7B];
const String jpShortText = '\u65e5\u672c';
const List<int> twServer = [0xA5, 0x78, 0xC6, 0x57, 0xA6, 0xF8, 0xAA, 0x41, 0xBE, 0xB9];
const String twServerText = '\u53f0\u7063\u4f3a\u670d\u5668';
const List<int> twWelcome = [0xC5, 0x77, 0xAA, 0xEF, 0xA5, 0xFA, 0xC1, 0x7B, 0x20, 0xED, 0x4C, 0xAB, 0xCD, 0xBC, 0xD2, 0xA6, 0xA1];
const String twWelcomeText = '\u6b61\u8fce\u5149\u81e8 \u6bad\u5c4d\u6a21\u5f0f';
const List<int> cnShort = [0xD6, 0xD0, 0xB9, 0xFA];
const String cnShortText = '\u4e2d\u56fd';
const List<int> cnCaret = [0x5E, 0x31, 0xD6, 0xD0, 0xB9, 0xFA, 0x5E, 0x37, 0xB7, 0xFE, 0xCE, 0xF1, 0xC6, 0xF7];
const String cnCaretText = '^1\u4e2d\u56fd^7\u670d\u52a1\u5668';

const Map<String, List<int>> cyrillic = {
  '\u0418\u0432\u0430\u043d': [0xC8, 0xE2, 0xE0, 0xED],
  '\u0412\u0410\u0421\u042f': [0xC2, 0xC0, 0xD1, 0xDF],
  '\u041a\u043b\u0430\u043d': [0xCA, 0xEB, 0xE0, 0xED],
  '\u0414\u0438\u043c\u0430': [0xC4, 0xE8, 0xEC, 0xE0],
  '\u0421\u0415\u0420\u0412\u0415\u0420': [0xD1, 0xC5, 0xD0, 0xC2, 0xC5, 0xD0],
};
const Map<String, List<int>> western = {
  '\u00c1rvore S\u00e3o Jo\u00e3o': [0xC1, 0x72, 0x76, 0x6F, 0x72, 0x65, 0x20, 0x53, 0xE3, 0x6F, 0x20, 0x4A, 0x6F, 0xE3, 0x6F],
  '\u00c5se \u00c5RHUS': [0xC5, 0x73, 0x65, 0x20, 0xC5, 0x52, 0x48, 0x55, 0x53],
  'CAF\u00c9 \u00c9COLE': [0x43, 0x41, 0x46, 0xC9, 0x20, 0xC9, 0x43, 0x4F, 0x4C, 0x45],
  cp1252CafeText: cp1252Cafe,
  cp1252UmlautText: cp1252Umlaut,
  // German letter pairs (a real Battlefield 1942 server): ö and ß side by side are no Cyrillic
  'QA BF42 Größe ü #1': [0x51, 0x41, 0x20, 0x42, 0x46, 0x34, 0x32, 0x20, 0x47, 0x72, 0xF6, 0xDF, 0x65, 0x20, 0xFC, 0x20, 0x23, 0x31],
  'Grüße aus Köln': [0x47, 0x72, 0xFC, 0xDF, 0x65, 0x20, 0x61, 0x75, 0x73, 0x20, 0x4B, 0xF6, 0x6C, 0x6E],
  'süß': [0x73, 0xFC, 0xDF],
};

/// Red "PLAYER", gold [QW], red "frag", red "GG", gold digits, red "B2": Quake charset, no code page.
const List<List<int>> quakeCharset = [
  [0xD0, 0xCC, 0xC1, 0xD9, 0xC5, 0xD2],
  [0x90, 0xD1, 0xD7, 0x91, 0x20, 0x73, 0x65, 0x72, 0x76, 0x65, 0x72],
  [0xE6, 0xF2, 0xE1, 0xE7],
  [0xC7, 0xC7],
  [0x92, 0x93, 0x9A, 0x9B],
  [0xC2, 0xB2],
];

bool _cjk(String s) => s.runes.any((c) => c >= 0x2E80);
String _raw(List<int> b, RawText how) => rawText(String.fromCharCodes(b), how);

void main() {
  test('valid UTF-8 is never touched', () {
    for (final s in ['Frag Fest #1', gbkServerText, korText, jpServerText, cp1251HelloText, 'Caf\u00e9', '']) {
      expect(utf8Of(utf8.encode(s)), s);
    }
  });

  test('GBK, Windows-1251 and Windows-1252 names read as their text', () {
    expect(utf8Of(gbkServer), gbkServerText);
    expect(utf8Of(cp1251Hello), cp1251HelloText);
    expect(utf8Of(cp1252Cafe), cp1252CafeText);
    expect(utf8Of(cp1252Umlaut), cp1252UmlautText);
  });

  test('Korean, Japanese and Traditional Chinese server names read as their text', () {
    expect(utf8Of(kor), korText);
    expect(utf8Of(korZombie), korZombieText);
    expect(utf8Of(korShort), korShortText);
    expect(utf8Of(jpServer), jpServerText);
    expect(utf8Of(jpWelcome), jpWelcomeText);
    expect(utf8Of(jpShort), jpShortText);
    expect(utf8Of(twServer), twServerText);
    expect(utf8Of(twWelcome), twWelcomeText);
    expect(utf8Of(cnShort), cnShortText);
  });

  test('short Cyrillic names stay Cyrillic, Latin-1 names never turn into CJK', () {
    cyrillic.forEach((text, b) => expect(utf8Of(b), text, reason: text));
    western.forEach((text, b) => expect(utf8Of(b), text, reason: text));
    western.forEach((text, b) => expect(_raw(b, RawText.latin1), text, reason: text));
  });

  test('a range of a packet, and bytes that fit nothing: no throw, same length bound', () {
    expect(utf8Of([0x00, ...gbkServer, 0x00], 1, 1 + gbkServer.length), gbkServerText);
    final r = Random(7);
    for (var i = 0; i < 20000; i++) {
      final b = [for (var k = 0; k < r.nextInt(40); k++) r.nextInt(256)];
      expect(utf8Of(b).length, lessThanOrEqualTo(b.length));
      for (final how in RawText.values) {
        expect(_raw(b, how).length, lessThanOrEqualTo(b.length));
      }
    }
    expect(() => utf8Of([1, 2], 0, 9), throwsA(isA<PacketError>()));
  });

  test('input is cut to 4096 bytes', () {
    final long = [for (var i = 0; i < 3000; i++) ...cnShort];
    expect(legacyText(long).length, legacyMaxBytes ~/ 2);
  });

  // German names with two umlauts or sharp s side by side must not read as Cyrillic (LAN server "Gr\u00f6\u00dfe" for
  // BF1942, MoHAA and CoD2 read "Gr\u0446\u042fe"); a high letter inside a Latin word is Western.
  test('German, French and Nordic names with high letters side by side stay Western; Cyrillic words stay Cyrillic', () {
    for (final t in ['Gr\u00f6\u00dfe \u00fc #1', 'Gr\u00fc\u00dfe aus K\u00f6ln', 's\u00fc\u00df', 'Spa\u00df & Fu\u00dfball', 'gr\u00f6\u00dfte Halle',
        'Champs-\u00c9lys\u00e9es \u00e0 l\u00e9t\u00e9', 'B\u00e6r\u00f8y \u00c6r\u00f8']) {
      final b = latin1.encode(t);
      expect(utf8Of(b), t, reason: t);
      expect(_raw(b, RawText.latin1), t, reason: t);
      expect(_raw(b, RawText.q3), t, reason: t);
    }
    // Cyrillic words, also beside Latin ones
    const ru = '\u0421\u0435\u0440\u0432\u0435\u0440 CS 1.6 [\u041c\u043e\u0441\u043a\u0432\u0430]';
    final b = [for (final c in ru.runes) c < 0x80 ? c : (c == 0x0421 ? 0xD1 : c >= 0x0430 ? c - 0x0430 + 0xE0 : c - 0x0410 + 0xC0)];
    expect(utf8Of(b), ru);
    expect(_raw(b, RawText.latin1), ru);
  });

  // 02 rule 94f: Cyrillic names spelled out letter by letter (Windows-1251, no two letters side by side)
  test('spaced Cyrillic letters read as Cyrillic; spaced Western letters stay Western', () {
    for (final t in ['\u0421 \u041a \u0418 \u041b \u041b \u041e \u0412 \u041e \u0419  \u041c \u0418 \u041a \u0421', '\u0411 - \u0415 - \u041b - \u0410 - \u0420 - \u0423 - \u0421 - \u042c', '\u0422 \u0401 \u041f \u041b \u042b \u0419 CEPBEP', '[UA] \u041f - \u0410 - \u041b - \u042f - \u041d - \u0418 - \u0426 - \u042f']) {
      final b = [for (final c in t.runes) c < 0x80 ? c : cp1251High.indexOf(c) + 0x80];
      expect(utf8Of(b), t, reason: t);
      expect(_raw(b, RawText.latin1), t, reason: t);
    }
    for (final t in ['Caf\u00e9 \u00e0 la carte', '\u00c0 \u00c9 \u00ce cours']) {
      expect(_raw(latin1.encode(t), RawText.latin1), t, reason: t);
    }
  });

  test('Latin-1 protocol fields: same reading, Latin-1 last, nothing above 0xFF read again', () {
    expect(_raw(kor, RawText.latin1), korText);
    expect(_raw(twServer, RawText.q3), twServerText);
    expect(_raw(utf8.encode(jpServerText), RawText.q3), jpServerText);
    expect(_raw([0x80, 0x41], RawText.latin1), '\u0080A');
    expect(_raw(cp1251Hello, RawText.q3), cp1251HelloText);
    expect(rawText(korText, RawText.latin1), korText);
    expect(rawText('plain', RawText.quake), 'plain');
  });

  test('Quake 3 colour codes are never part of a pair', () {
    expect(_raw(cnCaret, RawText.q3), cnCaretText);
    // a lone high byte before a code: the code stays
    expect(_raw([0xB1, 0x5E, 0x31, 0x61, 0x62, 0x63], RawText.q3), contains('^1abc'));
    expect(_raw([0xB1, 0x5E, 0x31, 0x61, 0x62, 0x63], RawText.quake), contains('^1abc'));
  });

  test('Quake charset glyphs stay as before, clear CJK and UTF-8 are read', () {
    for (final b in quakeCharset) {
      expect(_raw(b, RawText.quake), String.fromCharCodes(b), reason: '$b');
    }
    expect(_raw(gbkServer, RawText.quake), gbkServerText);
    expect(_raw(jpServer, RawText.quake), jpServerText);
    expect(_raw(utf8.encode(korText), RawText.quake), korText);
    // two byte UTF-8 is red text as often as it is a word: kept
    expect(_raw([0xC2, 0xB2, 0x20, 0xD2, 0xB1], RawText.quake), String.fromCharCodes([0xC2, 0xB2, 0x20, 0xD2, 0xB1]));
    // no Cyrillic guess in the Quake charset
    expect(_raw(cp1251Hello, RawText.quake), String.fromCharCodes(cp1251Hello));
  });

  test('random red Quake text almost never reads as CJK', () {
    final r = Random(11);
    final al = [for (final c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 '.codeUnits) c | 0x80];
    var hits = 0;
    for (var i = 0; i < 4000; i++) {
      final b = [for (var k = 0; k < 2 + r.nextInt(7); k++) al[r.nextInt(al.length)]];
      if (_cjk(_raw(b, RawText.quake))) hits++;
    }
    expect(hits, lessThan(20));
  });

  test('the packed tables give the cells the tool wrote', () {
    expect(legacyTableHashes(), {'gbk': gbkHash, 'cp949': cp949Hash, 'cp932': cp932Hash, 'cp950': cp950Hash});
  });

  group('families', () {
    final cat = shippedCatalog();
    GameDef game(String family) => cat.games.firstWhere((g) => g.family == family);
    const from = Endpoint('203.0.113.10', 27960);
    final clock = FakeClock();
    final q = Queries(QueryEnv(catalog: cat, net: FakeNetwork(clock), clock: clock));

    test('q3: Korean host and player names, colour codes kept', () {
      final b = Uint8List.fromList([
        ...latin1Bytes('\xFF\xFF\xFF\xFFstatusResponse\n\\sv_hostname\\^1'), ...kor,
        ...latin1Bytes('\\mapname\\q3dm17\\sv_maxclients\\16\n0 50 "'), ...korShort, ...latin1Bytes('"\n'),
      ]);
      final r = q.parse(game('q3'), b, from, 1)!;
      expect(r.name, '^1$korText');
      expect(r.raw!['sv_hostname'], '^1$korText');
    });

    test('qw: red names stay, a clear Chinese name is read', () {
      final red = Uint8List.fromList([...latin1Bytes('\xFF\xFF\xFF\xFFn\\hostname\\'), ...quakeCharset[0], ...latin1Bytes('\\map\\dm4\\maxclients\\8\n')]);
      expect(q.parse(game('qw'), red, from, 1)!.name, String.fromCharCodes(quakeCharset[0]));
      final cn = Uint8List.fromList([...latin1Bytes('\xFF\xFF\xFF\xFFn\\hostname\\'), ...gbkServer, ...latin1Bytes('\\map\\dm4\\maxclients\\8\n')]);
      expect(q.parse(game('qw'), cn, from, 1)!.name, gbkServerText);
    });
  });
}
