/// Tests for text sanitization, rich-text/SA-MP/caret color stripping, Quake conchars decoding,
/// mode normalization, Doom 3/OpenRA map display, and neutral A2S secure flags.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/legacy_text.dart' show decodeQuakeCharset;
import 'package:rehlsw_core/src/query/ase.dart' show parseAse;
import 'package:rehlsw_core/src/query/nwn.dart' show buildNwn;
import 'package:rehlsw_core/src/query/d3.dart' show IdTech4Family;
import 'package:rehlsw_core/src/query/desc_mode.dart' show descMode, sanitizeMode;
import 'package:rehlsw_core/src/query/goldsrc.dart' show ff4, parseDetails, parseSourceInfo;
import 'package:rehlsw_core/src/query/gs1.dart' show Gamespy1Family;
import 'package:rehlsw_core/src/query/q2.dart' show Quake2Family;
import 'package:rehlsw_core/src/query/q3.dart' show Quake3Family, q3ModeFor, usesCaretColorCodes;
import 'package:rehlsw_core/src/query/qw.dart' show QuakeWorldFamily;
import 'package:rehlsw_core/src/query/teeworlds.dart' show parseTeeworldsFull, teeToken;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _a2sInfo({
  required String name,
  required String map,
  required String folder,
  required String desc,
  int proto = 17,
  int appId = 10,
  int players = 4,
  int max = 16,
  int bots = 0,
  int vac = 1,
  String version = '1.0.0.0',
}) {
  final b = BytesBuilder(copy: false)
    ..add(ff4)
    ..addByte(0x49)
    ..addByte(proto)
    ..add(utf8.encode('$name\x00$map\x00$folder\x00$desc\x00'))
    ..addByte(appId & 0xFF)
    ..addByte((appId >> 8) & 0xFF)
    ..addByte(players)
    ..addByte(max)
    ..addByte(bots)
    ..addByte(0x64)
    ..addByte(0x6C)
    ..addByte(0)
    ..addByte(vac)
    ..add(utf8.encode('$version\x00'));
  return b.takeBytes();
}

Uint8List _sampStr32Bytes(List<int> b) => Uint8List.fromList([
      b.length & 0xFF,
      (b.length >> 8) & 0xFF,
      (b.length >> 16) & 0xFF,
      (b.length >> 24) & 0xFF,
      ...b,
    ]);

Uint8List _aseStr(String s) {
  final b = utf8.encode(s);
  return Uint8List.fromList([b.length + 1, ...b]);
}

void main() {
  final cat = shippedCatalog();
  const ep = Endpoint('198.51.100.42', 27015);

  group('stripRichTextTags and stripSampColorTags', () {
    test('strips Unity TMP and TF2 hex tags while preserving clan tags', () {
      expect(stripRichTextTags('<#20B2AA>Scout'), 'Scout');
      expect(stripRichTextTags('<#FF7744AA>Medic'), 'Medic');
      expect(stripRichTextTags('<#F00>R<#F90>O<#FF0>Y<#0F0>G'), 'ROYG');
      expect(stripRichTextTags('<#F00F>Alpha'), 'Alpha');
      expect(stripRichTextTags('<#12345>Keep5'), '<#12345>Keep5');
      expect(stripRichTextTags('<#1234567>Keep7'), '<#1234567>Keep7');
      expect(stripRichTextTags('<BR>IMPERADOR<br/>GAMES<br />EU', unityBare: true), 'IMPERADORGAMESEU');
      expect(stripRichTextTags('<BR>KeepOutsideUnity'), '<BR>KeepOutsideUnity');
      expect(stripRichTextTags('GnomeLand</color', unityBare: true), 'GnomeLand');
      expect(stripRichTextTags('Bandoheim</color', unityBare: true), 'Bandoheim');
      expect(stripRichTextTags(' A <color=li', unityBare: true), ' A ');
      expect(stripRichTextTags('<#F00>B<#F90>I<#FF0>C<#0F0>H<#0'), 'BICH');
      expect(stripRichTextTags('a < b', unityBare: true), 'a < b');
      expect(stripRichTextTags('I <3 Valheim', unityBare: true), 'I <3 Valheim');
      expect(stripRichTextTags('foo</', unityBare: true), 'foo</');
      expect(stripRichTextTags('[RU] Test/color>', unityBare: true), '[RU] Test/color>');
      expect(
        stripRichTextTags('<mark=#FF7744><color=#FFFFFF><b>PvP Arena</b></color></mark>', unityBare: true),
        'PvP Arena',
      );
      expect(
        stripRichTextTags('<i><color=#6a9f53>Mountains of Miskatonic', unityBare: true),
        'Mountains of Miskatonic',
      );
      expect(
        stripRichTextTags('<color=PURPLE>Sneaky Booty Toots</color>', unityBare: true),
        'Sneaky Booty Toots',
      );
      expect(stripRichTextTags('<b>Paired Bold</b>'), 'Paired Bold');
      expect(stripRichTextTags('<i>Solo Tag'), '<i>Solo Tag');
      expect(stripRichTextTags('<i>Solo Tag', unityBare: true), 'Solo Tag');

      // Clan tags and non-hex braces must survive untouched.
      expect(stripRichTextTags('<BAD>Server #2'), '<BAD>Server #2');
      expect(stripRichTextTags('<BAD>Server #2', unityBare: true), '<BAD>Server #2');
      expect(stripRichTextTags('{Judgement_Day}<Multi><USA>'), '{Judgement_Day}<Multi><USA>');
      expect(stripRichTextTags('{Judgement_Day}<Multi><USA>', unityBare: true), '{Judgement_Day}<Multi><USA>');
      expect(stripRichTextTags('#2 <Bhop>'), '#2 <Bhop>');
      expect(stripRichTextTags('#2 <Bhop>', unityBare: true), '#2 <Bhop>');
      expect(stripSampColorTags('{Judgement_Day}<Multi><USA>'), '{Judgement_Day}<Multi><USA>');
      expect(stripSampColorTags('{d6410f}Lumo {faf4f2}Online'), 'Lumo Online');
    });

    test('parseSourceInfo strips Unity tags before truncation and keeps clan tags and emoticons', () {
      final valheim = cat.byKey('valheim')!;
      final longValheim = '<color=#6a9f53><i>${'V' * 115}</color></i>';
      final vRec = parseSourceInfo(
        valheim,
        _a2sInfo(name: longValheim, map: '<color=PURPLE>Midgard</color>', folder: 'valheim', desc: 'Valheim', appId: 892970),
        ep,
        20,
      )!;
      expect(vRec.name, 'V' * 115);
      expect(vRec.map, 'Midgard');

      final cs = cat.byKey('counterstrike16')!;
      final csRec = parseSourceInfo(
        cs,
        _a2sInfo(name: '<BAD>Server #2 ^_^', map: 'de_dust2', folder: 'cstrike', desc: '^_^ Fun', proto: 48, appId: 10),
        ep,
        25,
      )!;
      expect(csRec.name, '<BAD>Server #2 ^_^');
      expect(csRec.desc, '^_^ Fun');
      expect(descMode(cat, cs, csRec), '^_^ Fun');

      final css = cat.byKey('cs_source')!;
      final cssRec = parseSourceInfo(
        css,
        _a2sInfo(name: '#2 <Bhop>', map: 'bhop_badges', folder: 'cstrike', desc: 'Bhop', appId: 240),
        ep,
        25,
      )!;
      expect(cssRec.name, '#2 <Bhop>');
    });

    test('A2S_PLAYER strips TF2 hex color tags while keeping clan tags', () async {
      final tf2 = cat.byKey('teamfortress2')!;
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 10);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final info = _a2sInfo(name: 'TF2 Pub', map: 'cp_badlands', folder: 'tf', desc: 'Team Fortress', appId: 440, players: 2);
      final players = (BytesBuilder(copy: false)
            ..add(ff4)
            ..addByte(0x44)
            ..addByte(2)
            ..addByte(0)
            ..add(utf8.encode('<#20B2AA>Scout\x00'))
            ..add([10, 0, 0, 0, 0, 0, 0, 0])
            ..addByte(1)
            ..add(utf8.encode('#2 <Bhop>\x00'))
            ..add([5, 0, 0, 0, 0, 0, 0, 0]))
          .takeBytes();
      net.udpServer(ep.host, ep.port)
        ..on(concatBytes([ff4, [0x54], latin1Bytes('Source Engine Query\x00')]), [info])
        ..on(concatBytes([ff4, [0x55, 0xFF, 0xFF, 0xFF, 0xFF]]), [players]);
      final live = await clock.run(() => Queries(env).track(tf2, ep.host, ep.port, rules: false));
      expect(live.players.map((p) => p.name).toList(), ['Scout', '#2 <Bhop>']);
    });

    test('goldsrc parseSourceInfo and parseDetails store neutral raw secure flag alongside eac/vac', () {
      final cs = cat.byKey('counterstrike16')!;
      final hll = cat.byKey('hellletloose')!;
      final csOn = parseSourceInfo(cs, _a2sInfo(name: 'CS', map: 'de_dust2', folder: 'cstrike', desc: 'CS', proto: 48, appId: 10, vac: 1), ep, 10)!;
      expect(csOn.raw?['secure'], '1');
      expect(csOn.raw?['vac'], '1');

      final csOff = parseSourceInfo(cs, _a2sInfo(name: 'CS', map: 'de_dust2', folder: 'cstrike', desc: 'CS', proto: 48, appId: 10, vac: 0), ep, 10)!;
      expect(csOff.raw?['secure'], '0');
      expect(csOff.raw?['vac'], '0');

      final hllOn = parseSourceInfo(hll, _a2sInfo(name: 'HLL', map: 'carentan', folder: 'hll', desc: 'Warfare', appId: 686810, vac: 1), ep, 10)!;
      expect(hllOn.raw?['secure'], '1');
      expect(hllOn.raw?['eac'], '1');
      expect(hllOn.raw?['vac'], isNull);

      final det = Uint8List.fromList([
        ...ff4,
        0x6D,
        ...utf8.encode('198.51.100.42:27015\x00WON\x00de_dust2\x00cstrike\x00CS\x00'),
        2, 16, 46, 0x64, 0x6C, 0, 0, 1, 0,
      ]);
      final detRec = parseDetails(cat.byKey('halflife_won')!, det, ep, 10)!;
      expect(detRec.raw?['secure'], '1');
      expect(detRec.raw?['vac'], '1');
    });
  });

  group('QuakeWorld and Quake 2 conchars decoding', () {
    test('decodeQuakeCharset decodes high-bit letters, brackets, digits, dots and arrows', () {
      // C\u00ECo\u00F5d -> Cloud
      expect(decodeQuakeCharset('C\u00ECo\u00F5d'), 'Cloud');
      // \u0090QW\u0091 with high-bit Q,W -> [QW]
      expect(decodeQuakeCharset(String.fromCharCodes([0x90, 0xD1, 0xD7, 0x91])), '[QW]');
      // Gold digits 0x92..0x9B -> 0..9
      expect(decodeQuakeCharset(String.fromCharCodes([0x92, 0x93, 0x9A, 0x9B])), '0189');
      // Dot separator 0x85 and arrows 0x8D, 0x9D, 0x9E, 0x9F
      expect(decodeQuakeCharset(String.fromCharCodes([0x85, 0x8D, 0x9D, 0x9E, 0x9F])), '.><=>');
      // Already decoded Unicode (CJK) stays untouched
      expect(decodeQuakeCharset('\u4e2d\u56fd\u670d\u52a1\u5668'), '\u4e2d\u56fd\u670d\u52a1\u5668');
    });

    test('QuakeWorld and Quake 2 parsers decode conchars and filter Q2 gamename mode', () {
      final qw = cat.byKey('quakeworld')!;
      final qwPkt = Uint8List.fromList([
        ...ff4,
        0x6E,
        ...latin1Bytes(r'\hostname\'),
        0x43, 0xEC, 0x6F, 0xF5, 0x64, // Cloud
        ...latin1Bytes('\\map\\dm4\\maxclients\\8\n1 10 5 25 "'),
        0x43, 0xEC, 0x6F, 0xF5, 0x64,
        ...latin1Bytes('"\n'),
      ]);
      final qwRec = QuakeWorldFamily().parse(qw, qwPkt, ep, 20)!;
      expect(qwRec.name, 'Cloud');

      final q2 = cat.byKey('quake2')!;
      final q2Dup = Uint8List.fromList([
        ...ff4,
        ...latin1Bytes('print\n\\hostname\\'),
        0x43, 0xEC, 0x6F, 0xF5, 0x64,
        ...latin1Bytes('\\mapname\\q2dm1\\gamedir\\opentdm\\gamename\\OpenTDM\\maxclients\\16\n'),
      ]);
      final q2RecDup = Quake2Family().parse(q2, q2Dup, ep, 20)!;
      expect(q2RecDup.name, 'Cloud');
      expect(q2RecDup.mode, '');

      final q2Ver = Uint8List.fromList([
        ...ff4,
        ...latin1Bytes('print\n\\hostname\\Q2\\mapname\\q2dm1\\gamedir\\baseq2\\gamename\\v2.210\\maxclients\\16\n'),
      ]);
      expect(Quake2Family().parse(q2, q2Ver, ep, 20)!.mode, '');

      final q2Real = Uint8List.fromList([
        ...ff4,
        ...latin1Bytes('print\n\\hostname\\Q2\\mapname\\q2dm1\\gamedir\\ctf\\gamename\\3Wave CTF\\maxclients\\16\n'),
      ]);
      expect(Quake2Family().parse(q2, q2Real, ep, 20)!.mode, '3Wave CTF');
    });
  });

  group('SA-MP CP1251 and {RRGGBB} tags', () {
    test('parseSampInfo decodes CP1251 and strips {RRGGBB} before truncation', () {
      final samp = cat.byKey('samp')!;
      // "{d6410f}Lumo {faf4f2}Online / " + CP1251 Cyrillic "Server" + ": 01"
      final hostBytes = <int>[
        ...latin1.encode('{d6410f}Lumo {faf4f2}Online / '),
        0xD1, 0xE5, 0xF0, 0xE2, 0xE5, 0xF0,
        ...latin1.encode(': 01'),
      ];
      final modeBytes = latin1.encode('{00FF00}Freeroam');
      final langBytes = latin1.encode('RU');
      final pkt = (BytesBuilder(copy: false)
            ..add(sampPacket('198.51.100.71', 7777, 0x69))
            ..addByte(0)
            ..add([12, 0])
            ..add([100, 0])
            ..add(_sampStr32Bytes(hostBytes))
            ..add(_sampStr32Bytes(modeBytes))
            ..add(_sampStr32Bytes(langBytes)))
          .takeBytes();
      final rec = parseSampInfo(samp, pkt, const Endpoint('198.51.100.71', 7777), 30)!;
      expect(rec.name, 'Lumo Online / \u0421\u0435\u0440\u0432\u0435\u0440: 01');
      expect(rec.mode, 'Freeroam');
      expect(rec.map, isEmpty);
    });
  });

  group('usesCaretColorCodes, CoD2 mode, and JKA trailing caret', () {
    test('usesCaretColorCodes matches Q3/D3/QW/Q2/QuakeLive/Xash3D only', () {
      expect(usesCaretColorCodes(null), isFalse);
      expect(usesCaretColorCodes(cat.byKey('quake3')), isTrue);
      expect(usesCaretColorCodes(cat.byKey('doom3')), isTrue);
      expect(usesCaretColorCodes(cat.byKey('quakeworld')), isTrue);
      expect(usesCaretColorCodes(cat.byKey('quake2')), isTrue);
      expect(usesCaretColorCodes(cat.byKey('quakelive')), isTrue);
      expect(usesCaretColorCodes(cat.byKey('halflife_xash3d')), isTrue);
      expect(usesCaretColorCodes(cat.byKey('counterstrike16')), isFalse);
      expect(usesCaretColorCodes(cat.byKey('teamfortress2')), isFalse);
      expect(usesCaretColorCodes(cat.byKey('garrysmod')), isFalse);
    });

    test('strips caret codes on Xash3D/QuakeLive map/desc/mode and CoD2 ^7 mode', () {
      final ql = cat.byKey('quakelive')!;
      final qlRec = parseSourceInfo(
        ql,
        _a2sInfo(name: '^5*^4WRAITH^5*', map: '^2q3dm17^7', folder: 'baseq3', desc: '^3Clan Arena^7', appId: 282440),
        ep,
        20,
      )!;
      expect(qlRec.map, 'q3dm17');
      expect(qlRec.desc, 'Clan Arena');
      expect(descMode(cat, ql, qlRec), 'Clan Arena');

      final xash = cat.byKey('halflife_xash3d')!;
      final xRec = parseSourceInfo(
        xash,
        _a2sInfo(name: '^2[Lemita]', map: '^1crossfire', folder: 'valve', desc: '^3TeamPlay^7', proto: 49, appId: 0),
        ep,
        20,
      )!;
      expect(xRec.map, 'crossfire');
      expect(xRec.desc, 'TeamPlay');
      expect(descMode(cat, xash, xRec), 'TeamPlay');

      final cod2 = cat.byKey('callofduty2')!;
      expect(q3ModeFor(cod2, {'g_gametype': '^7'}), '');
      expect(q3ModeFor(cod2, {'g_gametype': '^2TDM^7'}), isNotEmpty);
    });

    test('Q3Text.strip drops lone trailing caret while keeping ^^ and standalone ^', () {
      expect(Q3Text.strip('[AFK]{JoF}Erudition{^'), '[AFK]{JoF}Erudition{');
      expect(Q3Text.plain('[AFK]{JoF}Erudition{^'), '[AFK]{JoF}Erudition{');
      expect(Q3Text.strip('^1Red^7^'), 'Red');
      expect(Q3Text.strip('^'), '^');
      expect(Q3Text.strip('^^'), '^^');
      expect(Q3Text.strip('a^^'), 'a^^');
      expect(Q3Text.isCode('abc^', 3), isFalse);
    });
  });

  group('sanitizeMode, YAML modes tables, Doom 3 and OpenRA displayMap', () {
    test('V Rising UUID, Arma 3 %20, DayZ allowlist, MTA block-art, and Teeworlds digits', () {
      final vrising = cat.byKey('vrising')!;
      expect(sanitizeMode(vrising, '55860c17-3acd-4040-ae0b-4e82c12b97b2'), '');
      expect(sanitizeMode(vrising, 'PvP'), 'PvP');
      expect(sanitizeMode(vrising, 'Random Promo Text'), '');

      final arma3 = cat.byKey('arma3')!;
      expect(
        sanitizeMode(arma3, 'CTI%2034%20KP%20Liberation%20v0%2e96%2e7a%20Ruha'),
        'CTI 34 KP Liberation v0.96.7a Ruha',
      );
      expect(sanitizeMode(arma3, '100%20Pure%'), '100 Pure%');

      final dayz = cat.byKey('dayz')!;
      expect(sanitizeMode(dayz, 'Vanilla'), 'Vanilla');
      expect(sanitizeMode(dayz, 'discord.gg/dayzpromo'), '');
      expect(sanitizeMode(dayz, 'Fresh Wipe 10x Loot High FPS'), '');

      final unturned = cat.byKey('unturned')!;
      expect(sanitizeMode(unturned, '<mark=#FF7744><color=#FFFFFF><b>PvP Kits'), '');
      expect(sanitizeMode(unturned, '<mark=#FF7744><color=#FFFFFF><b>PvP'), 'PvP');
      expect(sanitizeMode(unturned, 'pve'), 'PvE');
      expect(sanitizeMode(unturned, 'A' * 45), '');
      expect(sanitizeMode(unturned, 'www.BASEMOD.net'), '');
      expect(sanitizeMode(unturned, '198.51.100.1:27015'), '');

      // MTA via ASE parser
      final mta = cat.byKey('multitheftauto')!;
      final asePkt = (BytesBuilder(copy: false)
            ..add(latin1Bytes('EYE1'))
            ..add(_aseStr('mta'))
            ..add(_aseStr('22003'))
            ..add(_aseStr('MTA Server'))
            ..add(_aseStr('\u2588\u2588\u2588 EVENTO 2X EXP \u2588\u2588\u2588'))
            ..add(_aseStr('San Andreas'))
            ..add(_aseStr('1.6'))
            ..add(_aseStr('0'))
            ..add(_aseStr('5'))
            ..add(_aseStr('50')))
          .takeBytes();
      final aseRec = parseAse(mta, asePkt, const Endpoint('198.51.100.80', 22126), 15)!;
      expect(aseRec.mode, '');

      // MTA literal "None" map and generic "MTA:SA" mode suppressed; real map/mode preserved.
      final mtaPlaceholder = (BytesBuilder(copy: false)
            ..add(latin1Bytes('EYE1'))
            ..add(_aseStr('mta'))
            ..add(_aseStr('22003'))
            ..add(_aseStr('MTA Placeholder'))
            ..add(_aseStr('MTA:SA'))
            ..add(_aseStr('None'))
            ..add(_aseStr('1.6'))
            ..add(_aseStr('0'))
            ..add(_aseStr('10'))
            ..add(_aseStr('100')))
          .takeBytes();
      final mtaRec = parseAse(mta, mtaPlaceholder, const Endpoint('198.51.100.82', 22126), 15)!;
      expect(mtaRec.map, '');
      expect(mtaRec.mode, '');

      // NWN EE multi-line description replaces line breaks with spaces so words stay separated.
      final nwn = cat.byKey('neverwinter_ee')!;
      final bnxi = Uint8List.fromList([
        ...latin1Bytes('BNXR'),
        0, 0, 0, 0, 1, 40, 2, 32, 0, 1, 1, 0, 1, 0, 3,
        5, ...latin1Bytes('Sigil'),
        ...latin1Bytes('8193.36.12'),
      ]);
      List<int> nwnStr(String s) {
        final b = latin1Bytes(s);
        return [b.length & 0xFF, (b.length >> 8) & 0xFF, (b.length >> 16) & 0xFF, (b.length >> 24) & 0xFF, ...b];
      }
      final bndr = Uint8List.fromList([
        ...latin1Bytes('BNDR'),
        0, 0,
        ...nwnStr(''),
        ...nwnStr('Heartlands\r\nType: Roleplay\nForum: https://example.org'),
        ...nwnStr('8193.36.12'),
        3, 0,
      ]);
      final nwnAns = buildNwn(nwn, [bnxi, null, bndr], const Endpoint('198.51.100.83', 5121), 20)!;
      expect(nwnAns.info?.raw?['description'], 'Heartlands Type: Roleplay Forum: https://example.org');

      // Teeworlds pure digit mode
      final tw = cat.byKey('teeworlds')!;
      final twPkt = Uint8List.fromList([
        ...List<int>.filled(10, 0xFF),
        ...latin1Bytes('inf3'),
        ...utf8.encode('$teeToken\x000.6.4\x00TW Server\x00dm1\x002026\x000\x000\x0016\x000\x0016\x00'),
      ]);
      final twRec = parseTeeworldsFull(tw, twPkt, const Endpoint('198.51.100.81', 8303), 15)!.$1;
      expect(twRec.mode, '');
    });

    test('UT99, UT2004, Unreal, Doom 3, Xonotic, and Warfork YAML modes tables map cleanly', () {
      final gs1 = Gamespy1Family();
      final ut99 = cat.byKey('ut99')!;
      final ut99Rec = gs1.parse(
        ut99,
        latin1Bytes(r'\hostname\UT99\hostport\7777\mapname\CTF-Face\gametype\CTFGame\numplayers\2\maxplayers\16\final\'),
        ep,
        15,
      )!;
      expect(ut99Rec.mode, 'Capture The Flag');

      final ut2004 = cat.byKey('ut2004')!;
      final ut2k4Rec = gs1.parse(
        ut2004,
        latin1Bytes(r'\hostname\UT2K4\hostport\7777\mapname\CTF-BridgeOfFate\gametype\xCTFGame\numplayers\2\maxplayers\16\final\'),
        ep,
        15,
      )!;
      expect(ut2k4Rec.mode, 'Capture the Flag');

      final unreal = cat.byKey('unreal')!;
      final unrealRec = gs1.parse(
        unreal,
        latin1Bytes(r'\hostname\Unreal\hostport\7777\mapname\DmAriza\gametype\DeathMatchGame\numplayers\1\maxplayers\16\final\'),
        ep,
        15,
      )!;
      expect(unrealRec.mode, 'Deathmatch');

      final doom3 = cat.byKey('doom3')!;
      final d3Pkt = (BytesBuilder(copy: false)
            ..add([0xFF, 0xFF])
            ..add(latin1Bytes('infoResponse\x00'))
            ..add([0, 0, 0, 0, 40, 0, 1, 0])
            ..add(latin1Bytes('si_name\x00Doom Server\x00si_map\x00game/mp/d3dm3\x00si_gameType\x00deathmatch\x00si_maxPlayers\x008\x00si_version\x00DOOM 1.3.1\x00\x00')))
          .takeBytes();
      final d3Rec = IdTech4Family().parse(doom3, d3Pkt, ep, 20)!;
      expect(d3Rec.mode, 'Deathmatch');
      expect(d3Rec.map, 'game/mp/d3dm3', reason: 'raw ServerRecord.map stays intact for joins');

      final q3 = Quake3Family();
      final xonotic = cat.byKey('xonotic')!;
      final xPkt = latin1Bytes('\xFF\xFF\xFF\xFFstatusResponse\n\\hostname\\Xon\\mapname\\boil\\sv_maxclients\\16\\qcstatus\\coop:0.8.6:P0:S16\n');
      expect(q3.parse(xonotic, xPkt, ep, 10)!.mode, 'Co-op');
      expect(q3ModeFor(xonotic, {'g_gametype': 'BR'}), 'Battle Royale');

      final warfork = cat.byKey('warfork')!;
      expect(q3ModeFor(warfork, {'g_gametype': 'JCA'}), 'Instagib Clan Arena');
      expect(q3ModeFor(warfork, {'g_gametype': 'rdm'}), 'Rocket DM');
      expect(q3ModeFor(warfork, {'g_gametype': 'we_duel'}), 'Duel');
      expect(q3ModeFor(warfork, {'g_gametype': 'we_da'}), 'Duel Arena');
      expect(q3ModeFor(warfork, {'g_gametype': 'vampca'}), 'Vampire Clan Arena');
    });

    test('ServerRow displayMap strips Doom 3 game/mp/ prefix and hides OpenRA SHA-1 hex hashes', () {
      final d3Row1 = ServerRow(name: 'Doom', game: 'Doom 3', map: 'game/mp/d3dm3');
      expect(d3Row1.displayMap, 'd3dm3');
      expect(d3Row1.map, 'game/mp/d3dm3');

      final d3Row2 = ServerRow(name: 'Doom', game: 'Doom 3', map: 'maps/game/mp/d3ctf1');
      expect(d3Row2.displayMap, 'd3ctf1');

      final oraHash = ServerRow(name: 'RA', game: 'OpenRA Red Alert', map: '493da97e');
      expect(oraHash.displayMap, '');
      expect(oraHash.map, '493da97e');

      final oraFullHash = ServerRow(
        name: 'HV',
        game: 'OpenHV',
        map: '493da97e1234567890abcdef1234567890abcdef',
      );
      expect(oraFullHash.displayMap, '');

      final oraNamed = ServerRow(name: 'RA', game: 'OpenRA Red Alert', map: 'Ore Lord');
      expect(oraNamed.displayMap, 'Ore Lord');
    });
  });

  group('keyVals and keyValPairs backslash delimiter handling', () {
    test('skips empty keys from stray double backslashes while preserving valid empty values', () {
      // Stray double backslash after a value (empty key) must not invert subsequent pairs.
      final stray = keyVals(r'\queryid\1.1\\hostport\7777\hostname\My Server\mapname\DM-Face\final\');
      expect(stray['queryid'], '1.1');
      expect(stray['hostport'], '7777');
      expect(stray['hostname'], 'My Server');
      expect(stray['mapname'], 'DM-Face');
      expect(stray.containsKey('final'), isTrue);
      expect(stray.containsKey(''), isFalse);

      // Valid empty value followed by another key stays intact.
      final emptyVal = keyVals(r'\password\\mapname\dm1\hostname\Open');
      expect(emptyVal['password'], '');
      expect(emptyVal['mapname'], 'dm1');
      expect(emptyVal['hostname'], 'Open');

      // Consecutive empty values and empty value followed by extra stray backslash.
      expect(keyVals(r'\a\\b\\c\3'), {'a': '', 'b': '', 'c': '3'});
      expect(keyVals(r'\password\\\mapname\dm1'), {'password': '', 'mapname': 'dm1'});

      // Leading double backslash, triple backslash, and GameSpy \final\\queryid\ / \final\\eof\.
      expect(keyVals(r'\\hostname\Lead\mapname\dm2'), {'hostname': 'Lead', 'mapname': 'dm2'});
      expect(keyVals(r'\a\1\\\b\2'), {'a': '1', 'b': '2'});
      expect(keyVals(r'\hostname\Srv\final\\queryid\1.3'), {'hostname': 'Srv', 'final': '', 'queryid': '1.3'});
      expect(keyVals(r'\hostname\Srv\final\\eof\'), {'hostname': 'Srv', 'final': '', 'eof': ''});

      // Degenerate inputs and keyValPairs order preservation with duplicate keys.
      expect(keyVals(r'\'), isEmpty);
      expect(keyVals(r'\\'), isEmpty);
      expect(keyVals(r'\dangling'), isEmpty);
      expect(
        keyValPairs(r'\mutator\InstaGib\queryid\1.1\\mutator\ZeroPing\password\\mapname\DM-Face'),
        [('mutator', 'InstaGib'), ('queryid', '1.1'), ('mutator', 'ZeroPing'), ('password', ''), ('mapname', 'DM-Face')],
      );
    });
  });
}
