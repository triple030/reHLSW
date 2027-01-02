// Edge-case tests for reHLDSWON crossplay parsing/filtering/remembering and EAC/launcher-only game joins.
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show parseSourceInfo;
import 'package:rehlsw_core/testing.dart' show FakeClock;
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, ff4;
import 'uncovered_paths_test.dart' as up;

class _MemStore implements ProtectedStore {
  final Map<String, String> data = <String, String>{};
  @override
  String? read(String name) => data[name];
  @override
  bool write(String name, String value) {
    data[name] = value;
    return true;
  }

  @override
  void remove(String name) => data.remove(name);
}

class _CapLauncher implements ProcessLauncher {
  final List<LaunchSpec> started = <LaunchSpec>[];
  final List<String> opened = <String>[];
  String? openError;
  String? startError;

  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return startError;
  }

  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return openError;
  }
}

class _ScriptUi implements JoinUi {
  final List<(String, String, List<String>)> asks = <(String, String, List<String>)>[];
  final List<(String, List<String>, String?)> notes = <(String, List<String>, String?)>[];
  final List<(String, List<JoinEntry?>)> choices = <(String, List<JoinEntry?>)>[];
  final List<String> clipboards = <String>[];
  final List<String> askQueue = <String>[];
  String askDefault = 'Cancel';
  String? noteReply;
  PasswordReply? passwordReply;
  int passwordPrompts = 0;
  (JoinEntry, bool)? Function(String game, List<JoinEntry?> rows)? onChoose;

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    asks.add((title, text, List<String>.of(buttons)));
    return askQueue.isNotEmpty ? askQueue.removeAt(0) : askDefault;
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async {
    passwordPrompts++;
    return passwordReply;
  }

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    choices.add((game, List<JoinEntry?>.of(rows)));
    return onChoose?.call(game, rows);
  }

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async {
    notes.add((title, List<String>.of(lines), button));
    return noteReply;
  }

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    asks.add((title, text, List<String>.of(buttons)));
    return (askQueue.isNotEmpty ? askQueue.removeAt(0) : askDefault, false);
  }

  @override
  void clipboard(String text) => clipboards.add(text);
}

List<int> _wonDetails(String name, String map, String folder, String desc, int proto) => <int>[
      ...ff4,
      0x6D,
      ...utf8.encode('127.0.0.1:27015\x00$name\x00$map\x00$folder\x00$desc\x00'),
      2,
      16,
      proto,
      0x64,
      0x6C,
      0,
      0,
    ];

List<int> _rulesPkt(Map<String, String> kv) {
  final out = <int>[...ff4, 0x45, kv.length & 0xFF, (kv.length >> 8) & 0xFF];
  kv.forEach((k, v) {
    out.addAll(utf8.encode('$k\x00$v\x00'));
  });
  return out;
}

void main() {
  group('RehldsWonInfo malformed and boundary inputs', () {
    test('parseWonProtocols handles empty, non-numeric, out-of-range, duplicates, reversed order, and huge strings', () {
      expect(parseWonProtocols(null), isEmpty);
      expect(parseWonProtocols(''), isEmpty);
      expect(parseWonProtocols('   , , \t , '), isEmpty);
      expect(parseWonProtocols('abc, -5, 0, 100, 99999999999999999999999, 48.5, 48x, +, 0x30, 0X2E'), isEmpty);
      expect(parseWonProtocols('0x30'), isEmpty);
      expect(parseWonProtocols('0x30, 48, 0X2E'), [48]);

      // Deduplicates while preserving input order and filtering bad tokens.
      expect(parseWonProtocols('46, abc, 48, 46, 0, 40, 100, 48, -1'), [46, 48, 40]);

      // Reversed ascending order still detects crossplay and formats min-max range.
      final reversed = parseWonProtocols('31, 40, 46, 48');
      expect(reversed, [31, 40, 46, 48]);
      final info = RehldsWonInfo(engineVersion: '1.0', protocols: reversed);
      expect(info.isCrossplay, isTrue);
      expect(info.isWonOnly, isFalse);
      expect(info.isSteamOnly, isFalse);
      expect(info.modeLabel, 'WON/Steam');
      expect(formatWonProtocols(reversed), 'P31-48');

      // Huge list of valid numbers is capped at 32 unique protocols.
      final many = [for (var i = 1; i <= 99; i++) '$i'].join(',');
      final parsedMany = parseWonProtocols(many);
      expect(parsedMany.length, 32);
      expect(parsedMany.first, 1);
      expect(parsedMany.last, 32);

      // Huge garbage string parses cleanly without throwing.
      final hugeGarbage = List<String>.filled(2000, 'not_a_proto!@#').join(',');
      expect(parseWonProtocols(hugeGarbage), isEmpty);
    });

    test('parseWonClients handles empty, duplicates, control chars, long tokens, and cap at 48', () {
      expect(parseWonClients(null), isEmpty);
      expect(parseWonClients(''), isEmpty);
      expect(parseWonClients(' , , \t '), isEmpty);

      expect(parseWonClients('CS16, cs16, B61,  b61 , \x00\x07 , CS15'), ['cs16', 'b61', 'cs15']);

      // Overlong token is truncated to 24 chars and lower-cased.
      final longTok = 'CUSTOM_TOKEN_${'X' * 100}';
      final parsedLong = parseWonClients('$longTok, cs16');
      expect(parsedLong.length, 2);
      expect(parsedLong.first.length, lessThanOrEqualTo(24));
      expect(parsedLong.last, 'cs16');

      // More than 48 unique tokens are capped at 48.
      final manyClients = [for (var i = 0; i < 80; i++) 'tok$i'].join(',');
      final parsedMany = parseWonClients(manyClients);
      expect(parsedMany.length, 48);
      expect(parsedMany.first, 'tok0');
      expect(parsedMany.last, 'tok47');

      // Unknown tokens remain readable in formatWonClients and formatWonClientsFull.
      expect(formatWonClients(const ['cs16', 'custom_mod']), 'CS 1.6, custom_mod');
      expect(formatWonClientsFull(const ['cs16', 'custom_mod']), 'CS 1.6, custom_mod');
    });

    test('fromRuleLookup returns null when every rule is blank or malformed, and fromJson ignores invalid shapes', () {
      final allBad = RehldsWonInfo.fromRuleLookup((k) => const {
            'sv_rehldswon': '   ',
            'sv_won_protocols': 'foo,0,100,-2',
            'sv_won_clients': ' , , ',
            'sv_won_baseversion': '  ',
          }[k]);
      expect(allBad, isNull);

      // Engine-only rule produces non-empty info with empty modeLabel and engine listVersionLabel.
      final engineOnly = RehldsWonInfo.fromRuleLookup((k) => k == 'sv_rehldswon' ? '1.1 (abc1234)' : null)!;
      expect(engineOnly.isCrossplay, isFalse);
      expect(engineOnly.isWonOnly, isFalse);
      expect(engineOnly.isSteamOnly, isFalse);
      expect(engineOnly.modeLabel, '');
      expect(engineOnly.listVersionLabel, 'reHLDSWON 1.1');

      // fromJson guards against non-Map, wrong element types, duplicates, and out-of-range protocols.
      expect(RehldsWonInfo.fromJson(null), isNull);
      expect(RehldsWonInfo.fromJson('bad'), isNull);
      expect(RehldsWonInfo.fromJson(const <String, Object?>{}), isNull);
      final j = RehldsWonInfo.fromJson(<String, Object?>{
        'engine': ' 1.0 ',
        'protocols': <Object?>[48, '46', 0, 100, -3, 46, 48],
        'clients': <Object?>['CS16', 123, '', 'cs16', 'b61'],
        'base': ' Counterstrike 1.5 ',
      })!;
      expect(j.engineVersion, '1.0');
      expect(j.protocols, [48, 46]);
      expect(j.clients, ['cs16', 'b61']);
      expect(j.baseVersionNormalized, 'Counter-Strike 1.5');
    });
  });

  group('Crossplay protocol inference vs explicit sv_won_protocols', () {
    test('infers [48, proto] when sv_won_protocols is absent, and respects explicit sv_won_protocols when present', () async {
      final r = Rig();
      final wonDef = r.game('Half-Life (WON)');
      final steamDef = r.game('Half-Life (Steam)');

      // 1. WON proto 45 with sv_version containing ,48, and no sv_won_protocols -> infers [48, 45] in both listFollowUps and live.
      const epInferWon = Endpoint('10.20.30.1', 27015);
      const epWonOnlyOld = Endpoint('10.20.30.2', 27015);
      const epExplicit = Endpoint('10.20.30.3', 27015);
      r.fake.udpServer(epInferWon.host, epInferWon.port)
        ..on([...ff4, ...utf8.encode('details\x00')], [_wonDetails('CS 1.3 Cross', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 45)])
        ..on([...ff4, ...utf8.encode('rules\x00')], [
          _rulesPkt({'sv_rehldswon': '1.0', 'sv_version': '1.1.2.7/Stdio,48,4522,secure'}),
        ]);

      // 2. WON proto 46 WITHOUT ,48, in sv_version and no sv_won_protocols -> no crossplay inferred.
      r.fake.udpServer(epWonOnlyOld.host, epWonOnlyOld.port)
        ..on([...ff4, ...utf8.encode('details\x00')], [_wonDetails('CS 1.5 WON', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 46)])
        ..on([...ff4, ...utf8.encode('rules\x00')], [
          _rulesPkt({'sv_rehldswon': '1.0', 'sv_version': '1.1.1.0/Stdio,46,2056'}),
        ]);

      // 3. Explicit sv_won_protocols: "46" overrides sv_version containing ,48, (never inferred to crossplay).
      r.fake.udpServer(epExplicit.host, epExplicit.port)
        ..on([...ff4, ...utf8.encode('details\x00')], [_wonDetails('CS 1.5 Explicit', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 46)])
        ..on([...ff4, ...utf8.encode('rules\x00')], [
          _rulesPkt({
            'sv_rehldswon': '1.0',
            'sv_won_protocols': '46',
            'sv_version': '1.1.2.7/Stdio,48,4522,secure',
          }),
        ]);

      final rows = await r.clock.run(() async {
        final eps = [epInferWon, epWonOnlyOld, epExplicit];
        return listFollowUps(r.q, wonDef, await probeList(r.q, wonDef, eps), eps.length, r.env.mirrors);
      });

      final gotInfer = rows.firstWhere((x) => x.host == epInferWon.host);
      expect(gotInfer.rehldsWon, isNotNull);
      expect(gotInfer.rehldsWon!.protocols, [48, 45]);
      expect(gotInfer.rehldsWon!.isCrossplay, isTrue);

      final gotNoInfer = rows.firstWhere((x) => x.host == epWonOnlyOld.host);
      expect(gotNoInfer.rehldsWon, isNotNull);
      expect(gotNoInfer.rehldsWon!.protocols, isEmpty);
      expect(gotNoInfer.rehldsWon!.isCrossplay, isFalse);

      final gotExplicit = rows.firstWhere((x) => x.host == epExplicit.host);
      expect(gotExplicit.rehldsWon, isNotNull);
      expect(gotExplicit.rehldsWon!.protocols, [46]);
      expect(gotExplicit.rehldsWon!.isWonOnly, isTrue);
      expect(gotExplicit.rehldsWon!.isCrossplay, isFalse);

      // Verify live() matches listFollowUps for explicit sv_won_protocols vs inferred [48, 45].
      final liveInfer = await r.clock.run(() => r.q.live(wonDef, epInferWon.host, epInferWon.port));
      expect(liveInfer.rehldsWon?.protocols, [48, 45]);
      expect(liveInfer.rehldsWon?.isCrossplay, isTrue);

      final liveExplicit = await r.clock.run(() => r.q.live(wonDef, epExplicit.host, epExplicit.port));
      expect(liveExplicit.rehldsWon?.protocols, [46]);
      expect(liveExplicit.rehldsWon?.isWonOnly, isTrue);
      expect(liveExplicit.rehldsWon?.isCrossplay, isFalse);

      // 4. Steam proto 48 without sv_won_protocols probes details -> proto 40 infers [48, 40].
      const epSteamInfer = Endpoint('10.20.30.4', 27015);
      r.fake.udpServer(epSteamInfer.host, epSteamInfer.port)
        ..on(up.infoReq, [up.a2sInfo('Beta 6.1 Cross', 'cs_militia', 3, 16)])
        ..on([...ff4, ...utf8.encode('rules\x00')], [_rulesPkt({'sv_rehldswon': '1.0'})])
        ..on([...ff4, ...utf8.encode('details\x00')], [_wonDetails('Beta 6.1 Cross', 'cs_militia', 'cstrk61', 'reHLDSWON 1.0', 40)]);
      final liveSteam = await r.clock.run(() => r.q.live(steamDef, epSteamInfer.host, epSteamInfer.port));
      expect(liveSteam.rehldsWon, isNotNull);
      expect(liveSteam.rehldsWon!.protocols, [48, 40]);
      expect(liveSteam.rehldsWon!.isCrossplay, isTrue);
      expect(liveSteam.wonProto, 40);

      // 5. Steam proto 48 without sv_won_protocols and truncated details packet does not throw.
      const epSteamTrunc = Endpoint('10.20.30.5', 27015);
      r.fake.udpServer(epSteamTrunc.host, epSteamTrunc.port)
        ..on(up.infoReq, [up.a2sInfo('Truncated Cross', 'de_dust2', 1, 16)])
        ..on([...ff4, ...utf8.encode('rules\x00')], [_rulesPkt({'sv_rehldswon': '1.0'})])
        ..on([...ff4, ...utf8.encode('details\x00')], [
          [...ff4, 0x6D, 0x31, 0x32, 0x37, 0x00, 0x41],
        ]);
      final liveTrunc = await r.clock.run(() => r.q.live(steamDef, epSteamTrunc.host, epSteamTrunc.port));
      expect(liveTrunc.rehldsWon, isNotNull);
      expect(liveTrunc.rehldsWon!.protocols, isEmpty);
      expect(liveTrunc.rehldsWon!.isCrossplay, isFalse);
    });
  });

  group('entryCompatibleWithRehldsWon mod-folder filtering', () {
    final r = Rig();
    final cat = r.env.catalog;

    const eHlSteam = JoinEntry(
      id: 'hl_steam',
      title: 'Half-Life (Steam)',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      steamAppId: 70,
    );
    const eHlWon46 = JoinEntry(
      id: 'hl_won46',
      title: 'Half-Life 1.1.1.0',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
    );
    const eHlWon40 = JoinEntry(
      id: 'hl_won40',
      title: 'Half-Life 1.0.1.6',
      exe: r'C:\Games\HL1016\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
    );
    const eCs16 = JoinEntry(
      id: 'cs16',
      title: 'Counter-Strike 1.6',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'counterstrike16',
      steamAppId: 10,
      launchOptions: '-game cstrike',
    );
    const eCs15Retail = JoinEntry(
      id: 'cs15_retail',
      title: 'Counter-Strike 1.5 Retail',
      exe: r'C:\Games\CSRetail\cstrike.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
    );
    const eDodSteam = JoinEntry(
      id: 'dod_steam',
      title: 'Day of Defeat',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'dod_13',
      steamAppId: 30,
      launchOptions: '-game dod',
    );
    const eDodWon = JoinEntry(
      id: 'dod_won',
      title: 'Day of Defeat 1.0',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game dod',
    );
    const eUnknownHl = JoinEntry(
      id: 'hl_unknown',
      title: 'Half-Life Custom',
      exe: r'C:\Games\CustomHL\hl.exe',
      gameKey: 'halflife_won',
    );

    test('filters cstrike vs valve vs dod when sv_won_clients is absent', () {
      const cross4846 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46]);
      const won46Only = RehldsWonInfo(engineVersion: '1.0', protocols: [46]);
      const steam48Only = RehldsWonInfo(engineVersion: '1.0', protocols: [48]);

      // cstrike server: accepts CS entries and generic HL (matching protocol), rejects DoD and wrong protocol.
      expect(entryCompatibleWithRehldsWon(cat, eCs16, rehldsWon: cross4846, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eCs15Retail, rehldsWon: cross4846, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eHlSteam, rehldsWon: cross4846, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eHlWon46, rehldsWon: cross4846, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eHlWon40, rehldsWon: cross4846, serverFolder: 'cstrike'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eDodSteam, rehldsWon: cross4846, serverFolder: 'cstrike'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eDodWon, rehldsWon: cross4846, serverFolder: 'cstrike'), isFalse);

      // cstrk61 server folder also matches CS entries when protocols match.
      expect(entryCompatibleWithRehldsWon(cat, eCs16, rehldsWon: const RehldsWonInfo(protocols: [48, 40]), serverFolder: 'cstrk61'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eDodSteam, rehldsWon: const RehldsWonInfo(protocols: [48, 40]), serverFolder: 'cstrk61'), isFalse);

      // valve (HLDM) server: accepts generic HL entries, rejects CS and DoD mod-locked entries.
      expect(entryCompatibleWithRehldsWon(cat, eHlSteam, rehldsWon: cross4846, serverFolder: 'valve'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eHlWon46, rehldsWon: cross4846, serverFolder: 'valve'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eCs16, rehldsWon: cross4846, serverFolder: 'valve'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eCs15Retail, rehldsWon: cross4846, serverFolder: 'valve'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eDodSteam, rehldsWon: cross4846, serverFolder: 'valve'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eDodWon, rehldsWon: cross4846, serverFolder: 'valve'), isFalse);

      // dod server: accepts DoD entries and generic HL, rejects CS entries.
      expect(entryCompatibleWithRehldsWon(cat, eDodSteam, rehldsWon: cross4846, serverFolder: 'dod'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eDodWon, rehldsWon: cross4846, serverFolder: 'dod'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eHlSteam, rehldsWon: cross4846, serverFolder: 'dod'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eHlWon46, rehldsWon: cross4846, serverFolder: 'dod'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eCs16, rehldsWon: cross4846, serverFolder: 'dod'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eCs15Retail, rehldsWon: cross4846, serverFolder: 'dod'), isFalse);

      // WON-only vs Steam-only protocol enforcement.
      expect(entryCompatibleWithRehldsWon(cat, eHlSteam, rehldsWon: won46Only, serverFolder: 'valve'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eHlWon46, rehldsWon: won46Only, serverFolder: 'valve'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eHlWon46, rehldsWon: steam48Only, serverFolder: 'valve'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eHlSteam, rehldsWon: steam48Only, serverFolder: 'valve'), isTrue);

      // Generic entry with unknown protocol is allowed when sv_won_clients is absent.
      expect(entryCompatibleWithRehldsWon(cat, eUnknownHl, rehldsWon: cross4846, serverFolder: 'valve'), isTrue);
    });

    test('enforces strict matching when sv_won_clients is explicitly advertised', () {
      const explicitCs = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'cs15']);
      expect(entryCompatibleWithRehldsWon(cat, eCs16, rehldsWon: explicitCs, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eCs15Retail, rehldsWon: explicitCs, serverFolder: 'cstrike'), isTrue);
      // Generic HL entries with matching protocols (48 and 46) can launch cstrike.
      expect(entryCompatibleWithRehldsWon(cat, eHlSteam, rehldsWon: explicitCs, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, eHlWon46, rehldsWon: explicitCs, serverFolder: 'cstrike'), isTrue);
      // Generic HL with wrong protocol (40) or unknown protocol (0) is rejected.
      expect(entryCompatibleWithRehldsWon(cat, eHlWon40, rehldsWon: explicitCs, serverFolder: 'cstrike'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eUnknownHl, rehldsWon: explicitCs, serverFolder: 'cstrike'), isFalse);
      // Unrelated mods are rejected even with matching protocol.
      expect(entryCompatibleWithRehldsWon(cat, eDodSteam, rehldsWon: explicitCs, serverFolder: 'cstrike'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, eDodWon, rehldsWon: explicitCs, serverFolder: 'cstrike'), isFalse);
    });
  });

  group('JoinFlow crossplay remember key isolation and missing compatible client', () {
    test('crossplayPickKey isolates by folder and falls back to game name when folder is empty', () {
      final r = Rig();
      final wonDef = r.game('Half-Life (WON)');
      expect(JoinFlow.crossplayPickKey(wonDef, 'cstrike'), 'join.pick.crossplay.cstrike');
      expect(JoinFlow.crossplayPickKey(wonDef, '  VALVE  '), 'join.pick.crossplay.valve');
      expect(JoinFlow.crossplayPickKey(wonDef, ''), 'join.pick.crossplay.${wonDef.name}');
    });

    test('dedicated crossplay remember keys isolate folders, non-crossplay picks, unchecked picks, and stale IDs', () async {
      final r = Rig();
      final cat = r.env.catalog;
      final wonDef = r.game('Half-Life (WON)');

      const eHlSteam = JoinEntry(
        id: 'hl_steam',
        title: 'Half-Life (Steam)',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        steamAppId: 70,
      );
      const eHlWon = JoinEntry(
        id: 'hl_won',
        title: 'Half-Life 1.1.1.0',
        exe: r'C:\Games\HL1110\hl.exe',
        gameKey: 'halflife_won',
        goldVersion: '1.1.1.0',
      );
      const eCs16 = JoinEntry(
        id: 'cs16',
        title: 'Counter-Strike 1.6',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'counterstrike16',
        steamAppId: 10,
        launchOptions: '-game cstrike',
      );
      const eCs15 = JoinEntry(
        id: 'cs15',
        title: 'Counter-Strike 1.5',
        exe: r'C:\Games\HL1110\hl.exe',
        gameKey: 'halflife_won',
        goldVersion: '1.1.1.0',
        launchOptions: '-game cstrike',
      );

      final settings = <String, String>{
        'join.pick.${wonDef.name}': eHlWon.id,
        // Stale ID on valve crossplay must not crash or bypass chooser.
        'join.pick.crossplay.valve': 'deleted-entry-id',
      };
      final launcher = _CapLauncher();
      final ui = _ScriptUi();
      final flow = JoinFlow(
        catalog: cat,
        clock: FakeClock(),
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(_MemStore()),
        settings: settings,
        history: History(),
        log: JoinLog(),
        entries: const [eHlSteam, eHlWon, eCs16, eCs15],
      );

      final valveCross = JoinRow(
        host: '198.51.100.1',
        port: 27015,
        game: wonDef.name,
        folder: 'valve',
        proto: 46,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: const RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['steam', '1.1.1.0']),
      );
      final cstrikeCross = JoinRow(
        host: '198.51.100.2',
        port: 27015,
        game: wonDef.name,
        folder: 'cstrike',
        proto: 46,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: const RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'cs15']),
      );
      final noFolderCross = JoinRow(
        host: '198.51.100.3',
        port: 27015,
        game: wonDef.name,
        folder: '',
        proto: 46,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: const RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['steam', '1.1.1.0']),
      );

      // 1. Stale crossplay.valve pick falls back to chooser; picking without remember leaves setting unchanged.
      ui.onChoose = (_, rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.id == eHlSteam.id), false);
      final out1 = await flow.connect(valveCross, asked: true);
      expect(out1.kind, 'started');
      expect(ui.choices.length, 1);
      expect(settings['join.pick.crossplay.valve'], 'deleted-entry-id');

      // 2. Picking with remember on valve writes join.pick.crossplay.valve only.
      ui.choices.clear();
      ui.onChoose = (_, rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.id == eHlSteam.id), true);
      final out2 = await flow.connect(valveCross, asked: true);
      expect(out2.kind, 'started');
      expect(settings['join.pick.crossplay.valve'], eHlSteam.id);
      expect(settings.containsKey('join.pick.crossplay.cstrike'), isFalse);
      expect(settings['join.pick.${wonDef.name}'], eHlWon.id);

      // 3. cstrike crossplay is isolated from valve remember key and still opens chooser.
      ui.choices.clear();
      ui.onChoose = (_, rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.id == eCs15.id), true);
      final out3 = await flow.connect(cstrikeCross, asked: true);
      expect(out3.kind, 'started');
      expect(ui.choices.length, 1);
      expect(settings['join.pick.crossplay.cstrike'], eCs15.id);
      expect(settings['join.pick.crossplay.valve'], eHlSteam.id);

      // 4. Empty-folder crossplay uses join.pick.crossplay.<gameName> key.
      ui.choices.clear();
      ui.onChoose = (_, rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.id == eHlWon.id), true);
      final out4 = await flow.connect(noFolderCross, asked: true);
      expect(out4.kind, 'started');
      expect(settings['join.pick.crossplay.${wonDef.name}'], eHlWon.id);
    });

    test('missing local compatible client shows protocol mismatch, supports Choose executable with saved password, and honors anywayKey', () async {
      final r = Rig();
      final cat = r.env.catalog;
      final wonDef = r.game('Half-Life (WON)');

      const eIncompatible = JoinEntry(
        id: 'hl_won40',
        title: 'Half-Life 1.0.1.6',
        exe: r'C:\Games\HL1016\hl.exe',
        gameKey: 'halflife_won',
        goldVersion: '1.0.1.6',
      );
      const ePickedExe = JoinEntry(
        id: 'picked_hl',
        title: 'Half-Life 1.1.1.0',
        exe: r'C:\Games\HL1110\hl.exe',
        gameKey: 'halflife_won',
        goldVersion: '1.1.1.0',
      );

      final crossRow = JoinRow(
        host: '198.51.100.40',
        port: 27015,
        game: wonDef.name,
        folder: 'cstrike',
        proto: 46,
        locked: true,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: const RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'cs15']),
      );

      // 1. Empty library on WON crossplay returns missing directly.
      {
        final ui = _ScriptUi()..passwordReply = const PasswordReply('secretpw', false);
        final launcher = _CapLauncher();
        final flow = JoinFlow(
          catalog: cat,
          clock: FakeClock(),
          ui: ui,
          launcher: launcher,
          passwords: SavedPasswords(_MemStore()),
          settings: <String, String>{},
          history: History(),
          log: JoinLog(),
          entries: const [],
        );
        final out = await flow.connect(crossRow, asked: true);
        expect(out.kind, 'missing');
        expect(launcher.started, isEmpty);
        expect(flow.history.all, isEmpty);
      }

      // 2. Incompatible local client shows mismatch note -> Cancel returns cancel; Choose executable preserves password on follow-up pick.
      {
        final ui = _ScriptUi()
          ..passwordReply = const PasswordReply('secretpw', false)
          ..noteReply = null;
        final launcher = _CapLauncher();
        final settings = <String, String>{};
        final history = History();
        final flow = JoinFlow(
          catalog: cat,
          clock: FakeClock(),
          ui: ui,
          launcher: launcher,
          passwords: SavedPasswords(_MemStore()),
          settings: settings,
          history: history,
          log: JoinLog(),
          entries: <JoinEntry>[eIncompatible],
        );

        final cancelled = await flow.connect(crossRow, asked: true);
        expect(cancelled.kind, 'cancel');
        expect(ui.notes.length, 1);
        expect(ui.notes.single.$3, chooseExecutable);
        expect(history.all, isEmpty);

        // Now user clicks Choose executable...
        ui.notes.clear();
        ui.noteReply = chooseExecutable;
        final pickReq = await flow.connect(crossRow, asked: true);
        expect(pickReq.kind, 'missing');
        expect(pickReq.detail, 'pickExe');

        // Follow-up connect with pick starts immediately and reuses the previously entered password.
        flow.entries = <JoinEntry>[eIncompatible, ePickedExe];
        ui.passwordReply = null;
        final started = await flow.connect(crossRow, pick: ePickedExe.id);
        expect(started.kind, 'started');
        expect(launcher.started.single.file, ePickedExe.exe);
        expect(launcher.started.single.args, containsAllInOrder(<String>['+password', 'secretpw']));
        expect(history.all.length, 1);

        // 3. Remembered anywayKey bypasses mismatch note even when no client is compatible.
        flow.entries = <JoinEntry>[eIncompatible];
        settings[JoinFlow.anywayKey(wonDef.name, 46)] = eIncompatible.id;
        ui.notes.clear();
        launcher.started.clear();
        final anywayOut = await flow.connect(crossRow, asked: true, password: '');
        expect(anywayOut.kind, 'started');
        expect(ui.notes, isEmpty);
        expect(launcher.started.single.file, eIncompatible.exe);
      }
    });
  });

  group('EAC direct Steam games (hellletloose, risingstorm2)', () {
    final r = Rig();
    final cat = r.env.catalog;
    const eacGames = <String, (int, int)>{
      'hellletloose': (686810, 7777),
      'risingstorm2': (418460, 7777),
    };

    test('catalog metadata, anti-cheat Steam routing, noConnect steamUrl, and planStart behavior', () {
      for (final entry in eacGames.entries) {
        final key = entry.key;
        final (expectedApp, gamePort) = entry.value;
        final def = cat.byKey(key)!;

        expect(isLauncherGame(def), isFalse, reason: key);
        expect(def.steamApp, expectedApp, reason: key);
        expect(def.steamRun, isTrue, reason: key);
        expect(def.antiCheat, isTrue, reason: key);
        expect(def.passwordMode, 'none', reason: key);
        expect(steamUrl(def, def.name, '198.51.100.10', gamePort), isNull, reason: key);

        final steamInstall = JoinEntry(
          id: 'steam_$key',
          title: def.name,
          exe: 'C:\\Steam\\steamapps\\common\\$key\\game.exe',
          gameKey: key,
          steamAppId: expectedApp,
          direct: true,
        );
        final joinArgs = gameJoinArgs(def, '198.51.100.10', gamePort);
        expect(joinArgs, ['+connect', '198.51.100.10:$gamePort'], reason: key);

        // Steam install with anti-cheat routes via steam.exe -applaunch, never bare exe.
        final appLaunchPlan = planStart(
          steamInstall,
          def: def,
          join: JoinTarget(joinArgs, ipv4: '198.51.100.10', port: gamePort, game: def.name),
          windows: true,
          steamClientExe: r'C:\Steam\steam.exe',
        );
        expect(appLaunchPlan.kind, StartKind.steam, reason: key);
        expect(appLaunchPlan.spec!.file, r'C:\Steam\steam.exe', reason: key);
        expect(appLaunchPlan.spec!.args, ['-applaunch', '$expectedApp', '+connect', '198.51.100.10:$gamePort'], reason: key);

        // Without steamClientExe, Steam install falls back to steam://run/<appId>//.../ (never steam://connect or bare exe).
        final urlPlan = planStart(
          steamInstall,
          def: def,
          join: JoinTarget(joinArgs, ipv4: '198.51.100.10', port: gamePort, game: def.name),
          windows: true,
        );
        expect(urlPlan.kind, StartKind.steam, reason: key);
        expect(urlPlan.spec, isNull, reason: key);
        expect(urlPlan.url, startsWith('steam://run/$expectedApp//'), reason: key);

        // Exe-less Steam stub also routes via steam://run.
        final stub = JoinEntry(
          id: 'stub_$key',
          title: def.name,
          gameKey: key,
          steamAppId: expectedApp,
          useSteam: true,
        );
        final stubPlan = planStart(
          stub,
          def: def,
          join: JoinTarget(joinArgs, ipv4: '198.51.100.10', port: gamePort, game: def.name),
          windows: true,
        );
        expect(stubPlan.kind, StartKind.steam, reason: key);
        expect(stubPlan.url, startsWith('steam://run/$expectedApp//'), reason: key);

        // Incomplete entry cannot start.
        final badPlan = planStart(
          JoinEntry(id: steamInstall.id, title: steamInstall.title, exe: steamInstall.exe, gameKey: key, incomplete: true),
          def: def,
          join: JoinTarget(joinArgs, ipv4: '198.51.100.10', port: gamePort, game: def.name),
          windows: true,
        );
        expect(badPlan.kind, StartKind.none, reason: key);
        expect(badPlan.reason, incompleteText, reason: key);
      }
    });

    test('JoinFlow joins EAC games directly via Steam without launcher prompt and skips password prompt on locked servers', () async {
      for (final entry in eacGames.entries) {
        final key = entry.key;
        final (expectedApp, gamePort) = entry.value;
        final def = cat.byKey(key)!;
        final row = JoinRow(host: '198.51.100.50', port: gamePort, qport: 27015, game: def.name, locked: true);
        final steamEntry = JoinEntry(
          id: 'e_$key',
          title: def.name,
          exe: 'C:\\Steam\\steamapps\\common\\$key\\game.exe',
          gameKey: key,
          steamAppId: expectedApp,
          useSteam: true,
        );

        // 1. Installed Steam entry with steam.exe: starts -applaunch <app> +connect <ip>:<gamePort>, no launcher or password prompt.
        {
          final ui = _ScriptUi();
          final launcher = _CapLauncher();
          final history = History();
          final flow = JoinFlow(
            catalog: cat,
            clock: FakeClock(),
            ui: ui,
            launcher: launcher,
            passwords: SavedPasswords(_MemStore()),
            settings: <String, String>{},
            history: history,
            log: JoinLog(),
            entries: <JoinEntry>[steamEntry],
            findSteamExe: () => r'C:\Steam\steam.exe',
          );
          final out = await flow.connect(row, asked: true);
          expect(out.kind, 'steam', reason: key);
          expect(ui.asks, isEmpty, reason: key);
          expect(ui.passwordPrompts, 0, reason: key);
          expect(launcher.opened, isEmpty, reason: key);
          expect(launcher.started.single.file, r'C:\Steam\steam.exe', reason: key);
          expect(launcher.started.single.args, ['-applaunch', '$expectedApp', '+connect', '198.51.100.50:$gamePort'], reason: key);
          expect(history.all.length, 1, reason: key);
        }

        // 2. Absent library entry when not installed in Steam prompts Not installed.
        {
          final ui = _ScriptUi()..askDefault = 'Cancel';
          final launcher = _CapLauncher();
          final history = History();
          final flow = JoinFlow(
            catalog: cat,
            clock: FakeClock(),
            ui: ui,
            launcher: launcher,
            passwords: SavedPasswords(_MemStore()),
            settings: <String, String>{},
            history: history,
            log: JoinLog(),
            entries: const [],
            steamInstalled: (_) => false,
          );
          final out = await flow.connect(row, asked: true);
          expect(out.kind, 'cancel', reason: key);
          expect(ui.asks.single.$1, 'Not installed', reason: key);
          ui.asks.clear();
          ui.askDefault = 'Steam Store';
          final storeOut = await flow.connect(row, asked: true);
          expect(storeOut.kind, 'steam', reason: key);
          expect(storeOut.detail, 'store', reason: key);
          expect(launcher.opened.single, 'https://store.steampowered.com/app/$expectedApp/', reason: key);
          expect(history.all, isEmpty, reason: key);
          ui.askDefault = chooseExecutable;
          final pickOut = await flow.connect(row, asked: true);
          expect(pickOut.kind, 'missing', reason: key);
          expect(pickOut.detail, 'pickExe', reason: key);
        }

        // 2b. Absent library entry when Steam client is present offers Open in Steam (steam://store/<app>).
        {
          final ui = _ScriptUi()..askDefault = 'Open in Steam';
          final launcher = _CapLauncher();
          final history = History();
          final flow = JoinFlow(
            catalog: cat,
            clock: FakeClock(),
            ui: ui,
            launcher: launcher,
            passwords: SavedPasswords(_MemStore()),
            settings: <String, String>{},
            history: history,
            log: JoinLog(),
            entries: const [],
            steamInstalled: (_) => false,
            hasSteamClient: () => true,
          );
          final storeOut = await flow.connect(row, asked: true);
          expect(storeOut.kind, 'steam', reason: key);
          expect(storeOut.detail, 'steam_store', reason: key);
          expect(launcher.opened.single, 'steam://store/$expectedApp', reason: key);
          expect(history.all, isEmpty, reason: key);
        }

        // 3. Absent library entry when installed in Steam uses steam://run (never steam://connect).
        {
          final ui = _ScriptUi()..askDefault = 'Steam';
          final launcher = _CapLauncher();
          final history = History();
          final flow = JoinFlow(
            catalog: cat,
            clock: FakeClock(),
            ui: ui,
            launcher: launcher,
            passwords: SavedPasswords(_MemStore()),
            settings: <String, String>{},
            history: history,
            log: JoinLog(),
            entries: const [],
            steamInstalled: (_) => true,
          );
          final out = await flow.connect(row, asked: true);
          expect(out.kind, 'steam', reason: key);
          expect(out.detail, startsWith('steam://run/$expectedApp//'), reason: key);
          expect(out.detail, isNot(startsWith('steam://connect/')), reason: key);
          expect(launcher.opened.single, startsWith('steam://run/$expectedApp//'), reason: key);
          expect(history.all.length, 1, reason: key);
        }
      }
    });

    test('Arma 3 and BF1942 launcher modes skip password prompt and copy game port', () async {
      final arma = cat.byKey('arma3')!;
      final bf = cat.byKey('battlefield1942')!;

      // Pre-set launcher mode on locked Arma 3 server: hands off -connect=/-port= without password prompt, copies game port (not qport).
      {
        final ui = _ScriptUi()..passwordReply = const PasswordReply('armaPw', false);
        final launcher = _CapLauncher();
        final flow = JoinFlow(
          catalog: cat,
          clock: FakeClock(),
          ui: ui,
          launcher: launcher,
          passwords: SavedPasswords(_MemStore()),
          settings: <String, String>{'join.mode.arma3': 'launcher'},
          history: History(),
          log: JoinLog(),
          entries: const [],
        );
        final out = await flow.connect(
          JoinRow(host: '198.51.100.50', port: 2302, qport: 2303, game: arma.name, locked: true),
          asked: true,
        );
        expect(out.kind, 'launcher');
        expect(ui.asks, isEmpty);
        expect(ui.passwordPrompts, 0);
        expect(launcher.opened.single, contains('-connect%3D198.51.100.50'));
        expect(launcher.opened.single, contains('-port%3D2302'));
        expect(launcher.opened.single, isNot(contains('-password')));
        expect(ui.clipboards, ['198.51.100.50:2302']);
      }

      // Unset mode on locked BF1942 server -> user chooses Launcher: no password prompt.
      {
        final ui = _ScriptUi()..askDefault = 'Launcher';
        final launcher = _CapLauncher();
        final flow = JoinFlow(
          catalog: cat,
          clock: FakeClock(),
          ui: ui,
          launcher: launcher,
          passwords: SavedPasswords(_MemStore()),
          settings: <String, String>{},
          history: History(),
          log: JoinLog(),
          entries: const [],
        );
        final out = await flow.connect(
          JoinRow(host: '198.51.100.50', port: 14567, qport: 23000, game: bf.name, locked: true),
          asked: true,
        );
        expect(out.kind, 'launcher');
        expect(ui.asks.single.$1, 'How to start ${bf.name}?');
        expect(ui.passwordPrompts, 0);
        expect(ui.clipboards, ['198.51.100.50:14567']);
      }

      // Unset mode on locked BF1942 server -> user chooses Cancel: no password prompt.
      {
        final ui = _ScriptUi()..askDefault = 'Cancel';
        final launcher = _CapLauncher();
        final flow = JoinFlow(
          catalog: cat,
          clock: FakeClock(),
          ui: ui,
          launcher: launcher,
          passwords: SavedPasswords(_MemStore()),
          settings: <String, String>{},
          history: History(),
          log: JoinLog(),
          entries: const [],
        );
        final out = await flow.connect(
          JoinRow(host: '198.51.100.50', port: 14567, game: bf.name, locked: true),
          asked: true,
        );
        expect(out.kind, 'cancel');
        expect(ui.passwordPrompts, 0);
      }
    });

    test('A2S_INFO visibility = 1 marks Source servers as password-locked', () {
      Uint8List a2sInfo({
        required int headerAppId,
        required int vis,
        int? gameId,
        String name = 'Locked Server',
      }) {
        final b = BytesBuilder(copy: false)
          ..add(ff4)
          ..addByte(0x49)
          ..addByte(17)
          ..add(utf8.encode('$name\x00de_dust2\x00csgo\x00CS2\x00'))
          ..addByte(headerAppId & 0xFF)
          ..addByte((headerAppId >> 8) & 0xFF)
          ..addByte(4)
          ..addByte(16)
          ..addByte(0)
          ..addByte(0x64)
          ..addByte(0x77)
          ..addByte(vis)
          ..addByte(0)
          ..add(utf8.encode('1.0.0.0\x00'));
        if (gameId != null) {
          b.addByte(0x01); // EDF GameID
          final gidBytes = Uint8List(8);
          ByteData.sublistView(gidBytes).setUint64(0, gameId, Endian.little);
          b.add(gidBytes);
        }
        return b.takeBytes();
      }

      final hlDef = cat.byKey('halflife_steam')!;
      final hllDef = cat.byKey('hellletloose')!;
      const ep = Endpoint('198.51.100.50', 27015);

      final cs2Rec = parseSourceInfo(hlDef, a2sInfo(headerAppId: 730, vis: 1, name: 'Locked CS2'), ep, 20)!;
      expect(cs2Rec.appId, 730);
      expect(cs2Rec.password, isTrue);

      final hllRec = parseSourceInfo(hllDef, a2sInfo(headerAppId: 0, vis: 1, gameId: 686810, name: 'Locked HLL'), ep, 20)!;
      expect(hllRec.appId, 686810);
      expect(hllRec.password, isTrue);
    });
  });
}
