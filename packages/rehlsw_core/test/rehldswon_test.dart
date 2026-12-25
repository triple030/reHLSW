// Unit and wire tests for reHLDSWON A2S_RULES parsing (sv_rehldswon, sv_won_protocols, sv_won_clients),
// display formatting, filtering, crossplay client compatibility, and +setinfo _gd launch arguments.
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock;
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, ff4;

final List<int> _infoReq = [...ff4, 0x54, ...latin1.encode('Source Engine Query'), 0];

List<int> _a2sInfo(String name, String map, int players, int max, {int bots = 0, String type = 'd', int proto = 48}) =>
    [...ff4, 0x49, proto, ...utf8.encode('$name\x00$map\x00cstrike\x00Counter-Strike\x00'), 10, 0, players, max, bots, type.codeUnitAt(0), 0x6C, 0, 0];

List<int> _a2sPlayers(List<(String, int, double)> l) {
  final b = BytesBuilder()..add([...ff4, 0x44, l.length]);
  for (var i = 0; i < l.length; i++) {
    final (n, score, t) = l[i];
    final bd = ByteData(8)
      ..setInt32(0, score, Endian.little)
      ..setFloat32(4, t, Endian.little);
    b
      ..add([i])
      ..add(utf8.encode('$n\x00'))
      ..add(bd.buffer.asUint8List());
  }
  return b.takeBytes();
}

class _FakeStore implements ProtectedStore {
  final Map<String, String> _m = {};
  @override
  String? read(String name) => _m[name];
  @override
  bool write(String name, String value) {
    _m[name] = value;
    return true;
  }
  @override
  void remove(String name) => _m.remove(name);
}

class _CapLauncher implements ProcessLauncher {
  final List<LaunchSpec> started = [];
  final List<String> opened = [];
  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return null;
  }
  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return null;
  }
}

class _StubUi implements JoinUi {
  final List<String> asks = [];
  final List<(String, List<JoinEntry?>)> choices = [];
  String reply = 'Cancel';
  (JoinEntry, bool)? Function(String game, List<JoinEntry?> rows)? onChoose;
  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    asks.add('$title: $text');
    return reply;
  }
  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    choices.add((game, List<JoinEntry?>.of(rows)));
    return onChoose?.call(game, rows);
  }
  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async {
    asks.add('$title: ${lines.join(' ')}');
    return null;
  }
  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    asks.add('$title: $text');
    return (reply, false);
  }
  @override
  void clipboard(String text) {}
}

void main() {
  test('parses sv_rehldswon, sv_won_protocols, sv_won_clients with trimming, dedupe, and fallback', () {
    // Full CS 1.5 crossplay example
    final cs15 = RehldsWonInfo.fromRuleLookup((k) => {
      'sv_rehldswon': ' 1.0 ',
      'sv_won_protocols': '48, 46, 45, 43, , 42, 41, 40, 39, 38, 36, 35, 31, 46, bad, 0',
      'sv_won_clients': ' CS16, cs15, , cs14, cs13, cs11, cs10, b71, b70, b61, b52, cs15 ',
    }[k]);
    expect(cs15, isNotNull);
    expect(cs15!.engineVersion, '1.0');
    expect(cs15.protocols, [48, 46, 45, 43, 42, 41, 40, 39, 38, 36, 35, 31]);
    expect(cs15.clients, ['cs16', 'cs15', 'cs14', 'cs13', 'cs11', 'cs10', 'b71', 'b70', 'b61', 'b52']);
    expect(cs15.isCrossplay, isTrue);

    // JSON roundtrip
    expect(RehldsWonInfo.fromJson(cs15.toJson()), cs15);

    // HL 1.1.x.x -won (not crossplay)
    final hl11 = RehldsWonInfo.fromRuleLookup((k) => {
      'sv_rehldswon': '1.0',
      'sv_won_protocols': '46,45,43,42,41',
      'sv_won_clients': '1.1.1.0,1.1.0.9,1.1.0.8,1.1.0.6,1.1.0.4,1.1.0.1,1.1.0.0',
    }[k]);
    expect(hl11!.isCrossplay, isFalse);
    expect(formatWonProtocols(hl11.protocols), 'P41-46');

    // CS Beta 6.1 -crossplay
    final b61 = RehldsWonInfo.fromRuleLookup((k) => {
      'sv_rehldswon': '1.0',
      'sv_won_protocols': '48,40',
      'sv_won_clients': 'cs16,b61',
    }[k]);
    expect(b61!.isCrossplay, isTrue);
    expect(formatWonProtocols(b61.protocols), 'P48, P40');
    expect(formatWonClients(b61.clients), 'CS 1.6, Beta 6.1');
    expect(formatWonClientsFull(b61.clients), 'CS 1.6, Beta 6.1');

    // Fallback: vanilla server without any reHLDSWON rules
    final none = RehldsWonInfo.fromRuleLookup((k) => {'mp_timelimit': '20'}[k]);
    expect(none, isNull);
  });

  test('formats compact client cells, tooltips, and Server info detailLines', () {
    final r = Rig();
    final wonDef = r.game('Half-Life (WON)');

    final cs16Cross = RehldsWonInfo(
      engineVersion: '1.0 (v1.0.0)',
      protocols: const [48, 46, 45, 43, 42, 41],
      clients: const ['cs16', 'cs15', 'b71', 'b70'],
    );
    expect(cleanRehldsWonEngine('1.0 (v1.0.0)'), '1.0');
    expect(cleanRehldsWonEngine('1.0 (unknown)'), '1.0');
    expect(cleanRehldsWonEngine('1.0 (UNKNOWN)'), '1.0');
    expect(cleanRehldsWonEngine('1.1 (143e6ae)'), '1.1 (143e6ae)');
    expect(formatWonClients(cs16Cross.clients), 'CS 1.5-1.6, Beta 7.0-7.1');
    expect(formatWonClients(const ['cs16', 'cs15', 'cs14', 'cs13', 'cs11', 'cs10', 'b71', 'b70', 'b61', 'b52']), 'CS 1.0-1.6, Beta 7.0-7.1, 6.1, 5.2');
    expect(formatWonClients(const ['b71', 'b70', 'b66', 'b65', 'b61', 'b60', 'b52', 'b50', 'b40', 'b31']), 'Beta 3.1-7.1');
    expect(formatWonClients(const ['cs16', 'cs13']), 'CS 1.6, CS 1.3');
    expect(rehldsWonTooltip(cs16Cross), contains('reHLDSWON 1.0'));
    expect(rehldsWonTooltip(cs16Cross), contains('Mode: WON/Steam'));
    expect(rehldsWonTooltip(cs16Cross), contains('Clients: CS 1.6, CS 1.5, Beta 7.1, Beta 7.0'));
    expect(rehldsWonTooltip(cs16Cross), contains('Protocols: P41-48'));

    final hldm = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: const [48, 46, 45, 43, 42, 41, 40, 39, 38, 36, 35],
      clients: const ['steam', '1.1.1.0', '1.1.0.9', '1.1.0.8', '1.1.0.6', '1.1.0.4', '1.1.0.1', '1.1.0.0', '1.0.1.6', '1.0.1.3', '1.0.0.9', '1.0.0.8', '1.0.0.5'],
    );
    expect(formatWonClients(hldm.clients), 'Steam, HL 1.0.0.5-1.1.1.0');

    final live = LiveResult()
      ..info = ServerRecord(
        name: 'Berlin CS 1.5 Crossplay',
        game: wonDef.name,
        players: 4,
        max: 20,
        map: 'de_dust2',
        pingMs: 25,
        host: '198.51.100.10',
        port: 27020,
        folder: 'cstrike',
        proto: 46,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: const RehldsWonInfo(
          engineVersion: '1.0 (v1.0.0)',
          protocols: [48, 46, 45, 43, 42, 41, 40, 39, 38, 36, 35, 31],
          clients: ['cs16', 'cs15', 'b71', 'b70', 'b61', 'b52'],
        ),
      )
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..protocol = 46
      ..rehldsWon = const RehldsWonInfo(
        engineVersion: '1.0 (v1.0.0)',
        protocols: [48, 46, 45, 43, 42, 41, 40, 39, 38, 36, 35, 31],
        clients: ['cs16', 'cs15', 'b71', 'b70', 'b61', 'b52'],
      );
    final lines = detailLines(r.env.catalog, wonDef, live);
    expect(lines.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.0, 1.1.1.0 (Linux, WON/Steam)');
    expect(lines.firstWhere((x) => x.$1 == 'Clients').$2, 'CS 1.5-1.6, Beta 7.0-7.1, 6.1, 5.2');
    expect(lines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');

    // Unrelated GoldSrc mods (Day of Defeat, CS Beta 2.0, HL 1.0.1.6 on a CS 1.6/1.3 server) must NOT match
    const cs13Server = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: [48, 46, 45, 43, 42, 41, 40, 39, 38, 36, 35, 31],
      clients: ['cs16', 'cs13'],
    );
    const eDod = JoinEntry(
      id: 'dod',
      title: 'Day of Defeat (Steam)',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'dod_13',
    );
    const eBeta20 = JoinEntry(
      id: 'beta20',
      title: 'Counter-Strike Beta 2.0',
      note: 'WON 1.0.1.6',
      exe: r'C:\Games\CSBeta20\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
    );
    const eHl1016 = JoinEntry(
      id: 'hl1016',
      title: 'Half-Life 1.0.1.6',
      exe: r'C:\Games\HL1016\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
    );
    const eCs13 = JoinEntry(
      id: 'cs13',
      title: 'Counter-Strike 1.3',
      exe: r'C:\Games\CS13\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game cstrk13',
    );
    expect(entryCompatibleWithRehldsWon(r.env.catalog, eDod, rehldsWon: cs13Server), isFalse);
    expect(entryCompatibleWithRehldsWon(r.env.catalog, eBeta20, rehldsWon: cs13Server), isFalse);
    expect(entryCompatibleWithRehldsWon(r.env.catalog, eHl1016, rehldsWon: cs13Server), isFalse);
    expect(entryCompatibleWithRehldsWon(r.env.catalog, eCs13, rehldsWon: cs13Server), isTrue);
  });

  test('ServerFilter matches Client: <label> and protocol ranges', () {
    final r = Rig();
    final cat = r.env.catalog;
    final crossRow = ServerRow(
      name: 'Crossplay CS 1.5',
      game: 'Half-Life (WON)',
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
      rehldsWon: const RehldsWonInfo(
        engineVersion: '1.0',
        protocols: [48, 46, 40],
        clients: ['cs16', 'cs15', 'b61'],
      ),
    );
    final vanillaRow = ServerRow(
      name: 'Vanilla CS 1.5',
      game: 'Half-Life (WON)',
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (P46)',
    );

    final fBeta61 = ServerFilter()..version = 'Client: Beta 6.1';
    expect(fBeta61.match(crossRow, cat), isTrue);
    expect(fBeta61.match(vanillaRow, cat), isFalse);

    final fCs15 = ServerFilter()..version = 'Client: CS 1.5';
    expect(fCs15.match(crossRow, cat), isTrue);
    expect(fCs15.match(vanillaRow, cat), isTrue);

    final fP40 = ServerFilter()..version = '1.0.1.6 (P40)';
    expect(fP40.match(crossRow, cat), isTrue);
    expect(fP40.match(vanillaRow, cat), isFalse);
  });

  test('CS Beta joining cstrike server passes +setinfo _gd cstrkXX and preserves beta -game', () async {
    final r = Rig();
    final cat = r.env.catalog;
    final wonDef = r.game('Half-Life (WON)');

    const eSteam = JoinEntry(
      id: 'steam16',
      title: 'Counter-Strike 1.6',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'counterstrike16',
      launchOptions: '-game cstrike',
    );
    const eWon15 = JoinEntry(
      id: 'won15',
      title: 'Counter-Strike 1.5',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game cstrike',
    );
    const eWon13Multi = JoinEntry(
      id: 'won13',
      title: 'Counter-Strike 1.3',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.0.8',
      launchOptions: '-game cstrk13',
    );
    const eBeta61 = JoinEntry(
      id: 'beta61',
      title: 'Counter-Strike Beta 6.1',
      exe: r'C:\Games\HL1016\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
      launchOptions: '-game cstrk61',
    );
    const eBeta71Standalone = JoinEntry(
      id: 'beta71',
      title: 'CS Beta 7.1',
      exe: r'C:\Games\CSBeta71\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
    );
    const eBeta52 = JoinEntry(
      id: 'beta52',
      title: 'CS Beta 5.2',
      exe: r'C:\Games\HL1005\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.0.5',
      launchOptions: '-game cstrk52',
    );

    expect(csBetaGameDirForEntry(eBeta61), 'cstrk61');
    expect(csBetaGameDirForEntry(eBeta71Standalone), 'cstrk71');
    expect(csBetaGameDirForEntry(eBeta52), 'cstrk52');
    expect(csBetaGameDirForEntry(eSteam), isEmpty);
    expect(csBetaGameDirForEntry(eWon15), isEmpty);

    const cs15Cross = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: [48, 46, 45, 43, 42, 41, 40],
      clients: ['cs16', 'cs15', 'cs13', 'b71', 'b61'],
    );
    expect(entryCompatibleWithRehldsWon(cat, eSteam, rehldsWon: cs15Cross), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eWon15, rehldsWon: cs15Cross), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eWon13Multi, rehldsWon: cs15Cross), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eBeta61, rehldsWon: cs15Cross), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eBeta71Standalone, rehldsWon: cs15Cross), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eBeta52, rehldsWon: cs15Cross), isFalse);

    final launcher = _CapLauncher();
    final ui = _StubUi();
    final flow = JoinFlow(
      catalog: cat,
      clock: FakeClock(),
      ui: ui,
      launcher: launcher,
      passwords: SavedPasswords(_FakeStore()),
      settings: {},
      history: History(),
      log: JoinLog(),
      entries: const [eSteam, eWon15, eWon13Multi, eBeta61, eBeta71Standalone, eBeta52],
    );

    final rowCstrike = JoinRow(
      host: '198.51.100.10',
      port: 27020,
      game: wonDef.name,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
      rehldsWon: cs15Cross,
    );

    // 1. Beta 6.1 joining cstrike crossplay server: keeps -game cstrk61 and injects +setinfo _gd cstrk61 before +connect
    final outB61 = await flow.connect(rowCstrike, asked: true, chosen: eBeta61.id);
    expect(outB61.kind, 'started');
    expect(launcher.started.last.args, ['-game', 'cstrk61', '+setinfo', '_gd', 'cstrk61', '+connect', '198.51.100.10:27020']);

    // 2. Standalone Beta 7.1 (no -game in launchOptions) joining cstrike without dirExists:
    // cannot verify whether disk has cstrk71 or cstrike, so never mixes -game cstrike with speculative +setinfo _gd cstrk71.
    final outB71 = await flow.connect(rowCstrike, asked: true, chosen: eBeta71Standalone.id);
    expect(outB71.kind, 'started');
    expect(launcher.started.last.args, ['-game', 'cstrike', '+connect', '198.51.100.10:27020']);

    // 3. Multi-mod CS 1.3 joining cstrike crossplay server: preserves -game cstrk13 and passes +setinfo _gd cstrk13
    final outCs13 = await flow.connect(rowCstrike, asked: true, chosen: eWon13Multi.id);
    expect(outCs13.kind, 'started');
    expect(launcher.started.last.args, ['-game', 'cstrk13', '+setinfo', '_gd', 'cstrk13', '+connect', '198.51.100.10:27020']);

    // 4. Steam CS 1.6 joining WON CS 1.5 crossplay server: allowed directly via hl.exe with +setinfo _gd cstrike
    final outSteam = await flow.connect(rowCstrike, asked: true, chosen: eSteam.id);
    expect(outSteam.kind, 'started');
    expect(launcher.started.last.args, ['-game', 'cstrike', '+setinfo', '_gd', 'cstrike', '+connect', '198.51.100.10:27020']);

    // 5. Steam CS 1.6 joining CS Beta 6.1 crossplay server (gamedir = cstrk61): switches -game cstrk61 -> -game cstrike and passes +setinfo _gd cstrike
    final rowBeta61 = JoinRow(
      host: '198.51.100.10',
      port: 27014,
      game: wonDef.name,
      folder: 'cstrk61',
      proto: 40,
      version: '1.0.1.6 (reHLDSWON) (P40)',
      rehldsWon: const RehldsWonInfo(engineVersion: '1.0', protocols: [48, 40], clients: ['cs16', 'b61']),
    );
    final outSteamToBeta = await flow.connect(rowBeta61, asked: true, chosen: eSteam.id);
    expect(outSteamToBeta.kind, 'started');
    expect(launcher.started.last.args, ['-game', 'cstrike', '+setinfo', '_gd', 'cstrike', '+connect', '198.51.100.10:27014']);

    // 6. Incompatible client (Beta 5.2) asks Version not supported instead of silently launching
    ui.asks.clear();
    final outBad = await flow.connect(rowCstrike, asked: true, chosen: eBeta52.id);
    expect(outBad.kind, 'cancel');
    expect(ui.asks.single, contains(versionTitle));
  });

  test('wire: legacy rules and Steam A2S_RULES populate ServerRecord.rehldsWon and LiveResult.rehldsWon', () async {
    List<int> wonDetails(String name, String map, String folder, String desc, int proto) => [
      ...ff4,
      0x6D,
      ...utf8.encode('127.0.0.1:27015\x00$name\x00$map\x00$folder\x00$desc\x00'),
      2, 16, proto, 0x64, 0x6C, 0, 0,
    ];
    List<int> rulesPkt(Map<String, String> kv) {
      final out = <int>[...ff4, 0x45, kv.length & 0xFF, (kv.length >> 8) & 0xFF];
      kv.forEach((k, v) {
        out.addAll(utf8.encode('$k\x00$v\x00'));
      });
      return out;
    }

    final r = Rig();
    final wonDef = r.game('Half-Life (WON)');
    final steamDef = r.game('Half-Life (Steam)');

    // 1. Default sv_won_gamedesc ("reHLDSWON 1.0") on WON: listFollowUps still fetches sv_won_protocols & sv_won_clients
    const epWon = Endpoint('9.9.11.1', 27015);
    const epVanilla = Endpoint('9.9.11.2', 27015);
    r.fake.udpServer(epWon.host, epWon.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('CS 1.5 Crossplay', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [
        rulesPkt({
          'sv_rehldswon': '1.0',
          'sv_won_protocols': '48,46,45,40',
          'sv_won_clients': 'cs16,cs15,b61',
        }),
      ]);
    r.fake.udpServer(epVanilla.host, epVanilla.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Old HLDS', 'cs_italy', 'cstrike', 'CounterStrike', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [rulesPkt({'mp_timelimit': '30'})]);

    final rows = await r.clock.run(() async {
      final eps = [epWon, epVanilla];
      return listFollowUps(r.q, wonDef, await probeList(r.q, wonDef, eps), eps.length, r.env.mirrors);
    });
    final gotWon = rows.firstWhere((x) => x.host == epWon.host);
    final gotVanilla = rows.firstWhere((x) => x.host == epVanilla.host);
    expect(gotWon.rehldsWon?.engineVersion, '1.0');
    expect(gotWon.rehldsWon?.protocols, [48, 46, 45, 40]);
    expect(gotWon.rehldsWon?.clients, ['cs16', 'cs15', 'b61']);
    expect(gotVanilla.rehldsWon, isNull);

    // 2. Steam A2S_RULES (challenged 0x56) populates rehldsWon + wonProto without needing a legacy details packet
    const epSteam = Endpoint('9.9.11.3', 27015);
    const chal = [1, 2, 3, 4];
    r.fake.udpServer(epSteam.host, epSteam.port)
      ..on(_infoReq, [_a2sInfo('Steam Crossplay', 'de_nuke', 6, 20)])
      ..on([...ff4, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], [[...ff4, 0x41, ...chal]])
      ..on([...ff4, 0x55, ...chal], [_a2sPlayers([('Alice', 5, 120.0)])])
      ..on([...ff4, 0x56, ...chal], [
        rulesPkt({
          'sv_rehldswon': '1.0',
          'sv_won_protocols': '48,40',
          'sv_won_clients': 'cs16,b61',
        }),
      ]);
    final live = await r.clock.run(() => r.q.live(steamDef, epSteam.host, epSteam.port));
    expect(live.rehldsWon?.protocols, [48, 40]);
    expect(live.rehldsWon?.clients, ['cs16', 'b61']);
    expect(live.wonProto, 40);
    expect(live.info?.rehldsWon, live.rehldsWon);
    final lines = detailLines(r.env.catalog, steamDef, live);
    expect(lines.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.0 (Linux, WON/Steam)');
    expect(lines.firstWhere((x) => x.$1 == 'Clients').$2, 'CS 1.6, Beta 6.1');
    expect(lines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');
  });

  test('FastDL-WON appears in AddOns with version when fastdl_won_version is present, falls back to sv_won_downloadurl, and stays hidden when empty', () {
    final r = Rig();
    final wonDef = r.game('Half-Life (WON)');
    final withVersion = LiveResult()
      ..rules = const [
        ('metamod_version', '1.21p38'),
        ('fastdl_won_version', '1.1.0'),
        ('sv_won_downloadurl', 'http://192.168.0.101:27980/cstrike/'),
      ];
    expect(addOnsOf(r.env.catalog, wonDef, withVersion)['Plugin'], containsAll(['MetaMod v1.21p38', 'FastDL-WON v1.1.0']));

    final withUrlOnly = LiveResult()
      ..rules = const [
        ('metamod_version', '1.21p38'),
        ('sv_won_downloadurl', 'http://192.168.0.101:27980/cstrike/'),
      ];
    expect(addOnsOf(r.env.catalog, wonDef, withUrlOnly)['Plugin'], containsAll(['MetaMod v1.21p38', 'FastDL-WON']));

    final withoutFastDl = LiveResult()
      ..rules = const [
        ('metamod_version', '1.21p38'),
        ('sv_won_downloadurl', ''),
      ];
    expect(addOnsOf(r.env.catalog, wonDef, withoutFastDl)['Plugin'], isNot(contains('FastDL-WON')));
  });

  test('sv_won_baseversion parsing, normalization, listVersionLabel, tooltip, JSON, and detailLines WON/Steam', () {
    final cases = <(String, String, String, String, String)>[
      ('Counter-Strike Beta 3.1', 'Counter-Strike Beta 3.1', '1.0 (abc1234)', '40,36,35', 'reHLDSWON 1.0 (WON)'),
      ('Counterstrike Beta 6.1', 'Counter-Strike Beta 6.1', '1.0', '48,40', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Counter-Strike Beta 7.1', 'Counter-Strike Beta 7.1', '1.0', '48,42', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Counter-Strike 1.3', 'Counter-Strike 1.3', '1.1 (143e6ae)', '48,45', 'reHLDSWON 1.1 (WON/Steam)'),
      ('Counter-Strike 1.5', 'Counter-Strike 1.5', '1.0', '46', 'reHLDSWON 1.0 (WON)'),
      ('Counter-Strike 1.6', 'Counter-Strike 1.6', '1.0', '48', 'reHLDSWON 1.0 (Steam)'),
      ('Half-Life (HL 1.0.x.x)', 'Half-Life (HL 1.0.x.x)', '1.0', '40,38', 'reHLDSWON 1.0 (WON)'),
      ('Half-Life (HL 1.0.x.x)', 'Half-Life (HL 1.0.x.x)', '1.0', '48,40,38', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Half-Life (HL 1.1.1.0)', 'Half-Life (HL 1.1.1.0)', '1.0', '48,46', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Half-Life (Steam)', 'Half-Life (Steam)', '1.0', '48', 'reHLDSWON 1.0 (Steam)'),
      ('Half-Life (Steam)', 'Half-Life (Steam)', '1.0', '48,46', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Day of Defeat 3.1', 'Day of Defeat 3.1', '1.0', '48,46', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Day of Defeat 1.0', 'Day of Defeat 1.0', '1.0', '48,46', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Sven Co-op 4.8', 'Sven Co-op 4.8', '1.0', '48,46', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Ricochet 1', 'Ricochet', '1.0', '48,46', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Deathmatch Classic 1', 'Deathmatch Classic', '1.0', '48,46', 'reHLDSWON 1.0 (WON/Steam)'),
      ('Opposing Force 1', 'Opposing Force', '1.0', '48,46', 'reHLDSWON 1.0 (WON/Steam)'),
    ];

    for (final (raw, norm, eng, protos, listVer) in cases) {
      final info = RehldsWonInfo.fromRuleLookup((k) => switch (k) {
        'sv_rehldswon' => eng,
        'sv_won_protocols' => protos,
        'sv_won_clients' => 'cs16,cs13',
        'sv_won_baseversion' => raw,
        _ => null,
      })!;
      expect(info.baseVersion, raw);
      expect(info.baseVersionNormalized, norm);
      expect(info.listVersionLabel, listVer);
      expect(RehldsWonInfo.fromJson(info.toJson()), info);
      expect(rehldsWonTooltip(info), contains('Base: $norm'));
    }

    // Never emit the two-part forms of the HL, Half-Life or WON versions even if an external server sends one.
    expect(normalizeWonBaseVersion('Half-Life (HL 1.0)'), 'Half-Life (HL 1.0.x.x)');
    expect(normalizeWonBaseVersion('Half-Life (HL 1.1)'), 'Half-Life (HL 1.1.x.x)');
    expect(formatWonBaseVersion('Half-Life (HL 1.0)'), 'Half-Life 1.0.x.x');
    expect(formatWonBaseVersion('Half-Life (HL 1.1)'), 'Half-Life 1.1.x.x');

    // Bare trailing " 1" / " v1" on classic single-entry Valve mods is stripped; dotted or other versions stay intact.
    expect(normalizeWonBaseVersion('Ricochet 1'), 'Ricochet');
    expect(normalizeWonBaseVersion('Deathmatch Classic 1'), 'Deathmatch Classic');
    expect(normalizeWonBaseVersion('Opposing Force 1'), 'Opposing Force');
    expect(normalizeWonBaseVersion('Opposing Force v1'), 'Opposing Force');
    expect(formatWonBaseVersion('Ricochet 1'), 'Ricochet');
    expect(normalizeWonBaseVersion('Ricochet 1.0'), 'Ricochet 1.0');
    expect(normalizeWonBaseVersion('Team Fortress Classic 1.5'), 'Team Fortress Classic 1.5');

    // detailLines shows server engine version in Version (not baseVersion), Clients via sv_won_clients, and never lists reHLDSWON in AddOns.
    final r = Rig();
    final steamDef = r.game('Half-Life (Steam)');
    final crossLive = LiveResult()
      ..os = 'Linux'
      ..protocol = 48
      ..rules = const [
        ('sv_rehldswon', '1.0 (abc1234)'),
        ('sv_version', '1.1.2.2/Stdio,48,4632'),
        ('sv_won_protocols', '48,45'),
        ('sv_won_clients', 'cs16,cs13'),
        ('sv_won_baseversion', 'Counter-Strike 1.3'),
      ];
    final crossLines = detailLines(r.env.catalog, steamDef, crossLive);
    expect(crossLines.where((x) => x.$1 == 'Base'), isEmpty);
    expect(crossLines.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.0 (abc1234), 1.1.2.2/Stdio (Linux, WON/Steam)');
    expect(crossLines.firstWhere((x) => x.$1 == 'Clients').$2, 'CS 1.6, CS 1.3');
    expect(crossLines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');

    // When rehlds_version is exposed alongside sv_rehldswon, show both in Version.
    final rehldsCrossLive = LiveResult()
      ..os = 'Linux'
      ..protocol = 48
      ..rules = const [
        ('sv_rehldswon', '1.0 (862a988)'),
        ('rehlds_version', '3.14.0.857'),
        ('sv_version', '1.1.2.7/Stdio,48,4632'),
        ('sv_won_protocols', '48,46'),
        ('sv_won_clients', 'cs16,cs15'),
        ('sv_won_baseversion', 'Counter-Strike 1.6'),
      ];
    final rehldsCrossLines = detailLines(r.env.catalog, steamDef, rehldsCrossLive);
    expect(rehldsCrossLines.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.0 (862a988) / ReHLDS 3.14.0.857 (Linux, WON/Steam)');
    expect(rehldsCrossLines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');

    // Non-reHLDSWON ReHLDS server with rehlds_version includes ReHLDS in Version.
    final plainRehlds = LiveResult()
      ..info = ServerRecord(
        name: 'ReHLDS CS 1.6',
        game: steamDef.name,
        players: 0,
        max: 16,
        map: 'de_dust2',
        pingMs: 10,
        host: '198.51.100.1',
        port: 27015,
        proto: 48,
        version: '1.1.2.7/Stdio (P48)',
      )
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..protocol = 48
      ..rules = const [
        ('rehlds_version', '3.14.0.857'),
        ('sv_version', '1.1.2.7/Stdio,48,4632'),
      ];
    final plainRehldsLines = detailLines(r.env.catalog, steamDef, plainRehlds);
    expect(plainRehldsLines.firstWhere((x) => x.$1 == 'Version').$2, 'ReHLDS 3.14.0.857, 1.1.2.7/Stdio (Linux, Dedicated, Protocol 48)');
    expect(plainRehldsLines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');

    final wonOnlyLive = LiveResult()
      ..os = 'Linux'
      ..protocol = 46
      ..rules = const [
        ('sv_rehldswon', '1.0 (abc1234)'),
        ('sv_won_protocols', '46,45'),
        ('sv_won_clients', 'cs15,cs13'),
        ('sv_won_baseversion', 'Counter-Strike 1.5'),
      ];
    final wonLines = detailLines(r.env.catalog, steamDef, wonOnlyLive);
    expect(wonLines.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.0 (abc1234) (Linux, WON)');
    expect(wonLines.firstWhere((x) => x.$1 == 'Clients').$2, 'CS 1.5, CS 1.3');
    expect(wonLines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');

    final hlLive = LiveResult()
      ..os = 'Linux'
      ..protocol = 48
      ..rules = const [
        ('sv_rehldswon', '1.0 (0f14294)'),
        ('sv_version', '1.1.2.2/Stdio,48,4631'),
        ('sv_won_protocols', '48,46'),
        ('sv_won_clients', 'steam,1.1.1.0'),
        ('sv_won_baseversion', 'Half-Life (HL 1.1.1.0)'),
      ];
    final hlLines = detailLines(r.env.catalog, steamDef, hlLive);
    expect(hlLines.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.0 (0f14294), 1.1.2.2/Stdio (Linux, WON/Steam)');
    expect(hlLines.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');
  });

  test('infers crossplay [48, 46] from sv_rehldswon + sv_version when sv_won_protocols is absent', () async {
    List<int> wonDetails(String name, String map, String folder, String desc, int proto) => [
      ...ff4,
      0x6D,
      ...utf8.encode('198.51.100.10:27020\x00$name\x00$map\x00$folder\x00$desc\x00'),
      2, 20, proto, 0x64, 0x6C, 0, 0,
    ];
    List<int> rulesPkt(Map<String, String> kv) {
      final out = <int>[...ff4, 0x45, kv.length & 0xFF, (kv.length >> 8) & 0xFF];
      kv.forEach((k, v) {
        out.addAll(utf8.encode('$k\x00$v\x00'));
      });
      return out;
    }

    final r = Rig();
    final wonDef = r.game('Half-Life (WON)');
    final steamDef = r.game('Half-Life (Steam)');

    // 1. WON proto 46 server with sv_rehldswon and sv_version containing ,48, (no sv_won_protocols)
    const epWon = Endpoint('198.51.100.10', 27020);
    const epOther = Endpoint('128.140.39.235', 27020);
    r.fake.udpServer(epWon.host, epWon.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Berlin CS 1.5 Crossplay', 'de_dust2', 'cstrike', 'CounterStrike', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [
        rulesPkt({
          'sv_rehldswon': '1.0',
          'sv_version': '1.1.2.7/Stdio,48,4522,secure',
        }),
      ]);
    r.fake.udpServer(epOther.host, epOther.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Vanilla CS 1.5', 'cs_italy', 'cstrike', 'CounterStrike', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [rulesPkt({'mp_timelimit': '20'})]);

    final rows = await r.clock.run(() async {
      final eps = [epWon, epOther];
      return listFollowUps(r.q, wonDef, await probeList(r.q, wonDef, eps), eps.length, r.env.mirrors);
    });
    final got = rows.firstWhere((x) => x.host == epWon.host);
    expect(got.rehldsWon, isNotNull);
    expect(got.rehldsWon!.protocols, [48, 46]);
    expect(got.rehldsWon!.isCrossplay, isTrue);
    expect(got.rehldsWon!.listVersionLabel, 'reHLDSWON 1.0 (WON/Steam)');

    final liveWon = await r.clock.run(() => r.q.live(wonDef, epWon.host, epWon.port));
    expect(liveWon.rehldsWon?.protocols, [48, 46]);
    expect(liveWon.rehldsWon?.isCrossplay, isTrue);
    expect(liveWon.info?.rehldsWon?.protocols, [48, 46]);
    final wonLines2 = detailLines(r.env.catalog, wonDef, liveWon);
    expect(wonLines2.firstWhere((x) => x.$1 == 'Version').$2, 'reHLDSWON 1.0, 1.1.2.7/Stdio (Linux, Dedicated, WON/Steam P46 + P48)');
    expect(wonLines2.firstWhere((x) => x.$1 == 'AddOns').$2, 'None');

    // 2. Steam proto 48 server with sv_rehldswon (no sv_won_protocols) answering details with proto 46
    const epSteam = Endpoint('128.140.39.236', 27020);
    r.fake.udpServer(epSteam.host, epSteam.port)
      ..on(_infoReq, [_a2sInfo('Steam Crossplay', 'de_dust2', 4, 20)])
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Steam Crossplay', 'de_dust2', 'cstrike', 'reHLDSWON 1.0', 46)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [rulesPkt({'sv_rehldswon': '1.0', 'sv_version': '1.1.2.7/Stdio,48,4522'})]);
    final liveSteam = await r.clock.run(() => r.q.live(steamDef, epSteam.host, epSteam.port));
    expect(liveSteam.wonProto, 46);
    expect(liveSteam.rehldsWon?.protocols, [48, 46]);
    expect(liveSteam.rehldsWon?.isCrossplay, isTrue);
    expect(liveSteam.info?.rehldsWon?.protocols, [48, 46]);
  });

  test('halflife_steam maps to steam token and empty sv_won_clients rejects unrelated mods', () {
    final r = Rig();
    final cat = r.env.catalog;

    const eHlSteam = JoinEntry(
      id: 'hlsteam',
      title: 'Half-Life (Steam)',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      steamAppId: 70,
    );
    const eHlWon = JoinEntry(
      id: 'hlwon',
      title: 'Half-Life 1.1.1.0',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
    );
    const eCs16Stub = JoinEntry(
      id: 'cs16stub',
      title: 'Counter-Strike 1.6',
      exe: '',
      gameKey: 'counterstrike16',
      steamAppId: 10,
      useSteam: true,
    );
    const eCs15 = JoinEntry(
      id: 'cs15',
      title: 'Counter-Strike 1.5',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game cstrike',
    );
    const eDod = JoinEntry(
      id: 'dod',
      title: 'Day of Defeat',
      exe: '',
      gameKey: 'dod_13',
      steamAppId: 30,
    );
    const eTfc = JoinEntry(
      id: 'tfc',
      title: 'Team Fortress Classic',
      exe: '',
      gameKey: 'tfc',
      steamAppId: 20,
    );
    const eCz = JoinEntry(
      id: 'cz',
      title: 'Counter-Strike: Condition Zero',
      exe: '',
      gameKey: 'cs_cz',
      steamAppId: 80,
    );
    const eOtherMod = JoinEntry(
      id: 'firearms',
      title: 'Firearms',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game firearms',
    );

    expect(isGenericHalfLifeEntry(eHlSteam), isTrue);
    expect(wonClientTokenForEntry(cat, eHlSteam), 'steam');

    // HLDM crossplay server advertising steam + 1.1.1.0
    const hldmCross = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: [48, 46],
      clients: ['steam', '1.1.1.0'],
    );
    expect(entryCompatibleWithRehldsWon(cat, eHlSteam, rehldsWon: hldmCross, serverFolder: 'valve'), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eHlWon, rehldsWon: hldmCross, serverFolder: 'valve'), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eCs16Stub, rehldsWon: hldmCross, serverFolder: 'valve'), isFalse);

    // CS crossplay server without sv_won_clients (inferred protocols [48, 46])
    const inferredCsCross = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46]);
    expect(entryCompatibleWithRehldsWon(cat, eCs15, rehldsWon: inferredCsCross, serverFolder: 'cstrike'), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eCs16Stub, rehldsWon: inferredCsCross, serverFolder: 'cstrike'), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eHlSteam, rehldsWon: inferredCsCross, serverFolder: 'cstrike'), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eHlWon, rehldsWon: inferredCsCross, serverFolder: 'cstrike'), isTrue);
    expect(entryCompatibleWithRehldsWon(cat, eDod, rehldsWon: inferredCsCross, serverFolder: 'cstrike'), isFalse);
    expect(entryCompatibleWithRehldsWon(cat, eTfc, rehldsWon: inferredCsCross, serverFolder: 'cstrike'), isFalse);
    expect(entryCompatibleWithRehldsWon(cat, eCz, rehldsWon: inferredCsCross, serverFolder: 'cstrike'), isFalse);
    expect(entryCompatibleWithRehldsWon(cat, eOtherMod, rehldsWon: inferredCsCross, serverFolder: 'cstrike'), isFalse);

    // Steam CS 1.6 stub is rejected on a WON-only [46] server
    const wonOnly = RehldsWonInfo(engineVersion: '1.0', protocols: [46]);
    expect(entryCompatibleWithRehldsWon(cat, eCs16Stub, rehldsWon: wonOnly, serverFolder: 'cstrike'), isFalse);
    expect(entryCompatibleWithRehldsWon(cat, eCs15, rehldsWon: wonOnly, serverFolder: 'cstrike'), isTrue);
  });

  test('JoinFlow offers Choose a version on crossplay Connect, honors dedicated remember key, and preserves non-crossplay behavior', () async {
    final r = Rig();
    final cat = r.env.catalog;
    final wonDef = r.game('Half-Life (WON)');

    const eWon15 = JoinEntry(
      id: 'won15',
      title: 'Counter-Strike 1.5',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game cstrike',
    );
    const eCs16Stub = JoinEntry(
      id: 'cs16stub',
      title: 'Counter-Strike 1.6',
      exe: '',
      gameKey: 'counterstrike16',
      steamAppId: 10,
      useSteam: true,
    );
    const eDod = JoinEntry(
      id: 'dod',
      title: 'Day of Defeat',
      exe: '',
      gameKey: 'dod_13',
      steamAppId: 30,
    );

    final settings = <String, String>{
      // Pre-existing non-crossplay WON pick must NOT bypass the crossplay picker.
      'join.pick.${wonDef.name}': eWon15.id,
    };
    final launcher = _CapLauncher();
    final ui = _StubUi();
    final flow = JoinFlow(
      catalog: cat,
      clock: FakeClock(),
      ui: ui,
      launcher: launcher,
      passwords: SavedPasswords(_FakeStore()),
      settings: settings,
      history: History(),
      log: JoinLog(),
      entries: const [eWon15, eCs16Stub, eDod],
    );

    final crossRow = JoinRow(
      host: '198.51.100.10',
      port: 27020,
      game: wonDef.name,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
      rehldsWon: const RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46]),
    );

    // 1. Crossplay Connect opens Choose a version with WON CS 1.5 and Steam CS 1.6 (excluding DoD).
    // Picking exe-less Steam CS 1.6 stub without Steam hl.exe installed falls back cleanly to steam://run/10//.../.
    ui.onChoose = (game, rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.id == eCs16Stub.id), true);
    final out1 = await flow.connect(crossRow, asked: true);
    expect(out1.kind, 'steam');
    expect(ui.choices.length, 1);
    final offeredIds = ui.choices.single.$2.whereType<JoinEntry>().map((e) => e.id).toList();
    expect(offeredIds, [eWon15.id, eCs16Stub.id]);
    expect(launcher.opened.single, startsWith('steam://run/10//'));
    expect(Uri.decodeComponent(launcher.opened.single), contains('+setinfo _gd cstrike +connect 198.51.100.10:27020'));
    expect(settings['join.pick.crossplay.cstrike'], eCs16Stub.id);
    // Non-crossplay setting untouched
    expect(settings['join.pick.${wonDef.name}'], eWon15.id);

    // 2. Subsequent crossplay Connect honors remembered crossplay choice without asking again.
    ui.choices.clear();
    launcher.opened.clear();
    final out2 = await flow.connect(crossRow, asked: true);
    expect(out2.kind, 'steam');
    expect(ui.choices, isEmpty);
    expect(launcher.opened.single, startsWith('steam://run/10//'));

    // 3. Non-crossplay WON server still connects directly with WON CS 1.5 (no Steam prompt).
    final vanillaRow = JoinRow(
      host: '198.51.100.10',
      port: 27015,
      game: wonDef.name,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (P46)',
    );
    ui.choices.clear();
    launcher.started.clear();
    final out3 = await flow.connect(vanillaRow, asked: true);
    expect(out3.kind, 'started');
    expect(ui.choices, isEmpty);
    expect(launcher.started.single.file, eWon15.exe);
    expect(launcher.started.single.args, ['-game', 'cstrike', '+connect', '198.51.100.10:27015']);
  });

  test('withRehldsWonArgs resolves real on-disk GoldSrc mod folders for CS Betas and other mods', () {
    final r = Rig();
    final wonDef = r.game('Half-Life (WON)');
    const rwB61 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 40], clients: ['cs16', 'b61']);
    const rwB71 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'b71']);
    const rwDod = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['steam', '1.1.1.0']);

    // 1. CS Beta 6.1 standalone (empty launchOptions), disk has only cstrike\ (not cstrk61\), joining cstrk61.
    const beta61Standalone = JoinEntry(
      id: 'b61-standalone',
      title: 'Half-Life (WON 1.0.1.6)',
      exe: r'C:\Games\cs-beta-6.1\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
    );
    bool onlyCstrike61(String p) => p.toLowerCase() == r'c:\games\cs-beta-6.1\cstrike';
    final out1 = withRehldsWonArgs(
      wonDef,
      beta61Standalone,
      const ['-game', 'cstrk61', '+connect', '192.168.1.10:27015'],
      serverFolder: 'cstrk61',
      rehldsWon: rwB61,
      dirExists: onlyCstrike61,
    );
    expect(out1, ['-game', 'cstrike', '+setinfo', '_gd', 'cstrike', '+connect', '192.168.1.10:27015']);

    // Same for CS Beta 7.1 standalone with only cstrike\ on disk joining cstrk71.
    const beta71Standalone = JoinEntry(
      id: 'b71-standalone',
      title: 'CS Beta 7.1',
      exe: r'C:\Games\cs-beta-7.1\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
    );
    bool onlyCstrike71(String p) => p.toLowerCase() == r'c:\games\cs-beta-7.1\cstrike';
    final outB71Cstrike = withRehldsWonArgs(
      wonDef,
      beta71Standalone,
      const ['-game', 'cstrk71', '+connect', '192.168.1.10:27016'],
      serverFolder: 'cstrk71',
      rehldsWon: rwB71,
      dirExists: onlyCstrike71,
    );
    expect(outB71Cstrike, ['-game', 'cstrike', '+setinfo', '_gd', 'cstrike', '+connect', '192.168.1.10:27016']);

    // 2. SIERRA multi-mod layout (empty launchOptions), disk has cstrk61\ (even if cstrike\ also exists),
    // joining cstrk61 OR cstrike -> produces -game cstrk61 and +setinfo _gd cstrk61.
    const sierraB61 = JoinEntry(
      id: 'sierra-b61',
      title: 'CS Beta 6.1',
      exe: r'C:\Games\SIERRA\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
    );
    bool sierraDirs(String p) {
      final low = p.toLowerCase();
      return low == r'c:\games\sierra\cstrk61' || low == r'c:\games\sierra\cstrike';
    }
    final out2a = withRehldsWonArgs(
      wonDef,
      sierraB61,
      const ['-game', 'cstrk61', '+connect', '192.168.1.10:27015'],
      serverFolder: 'cstrk61',
      rehldsWon: rwB61,
      dirExists: sierraDirs,
    );
    expect(out2a, ['-game', 'cstrk61', '+setinfo', '_gd', 'cstrk61', '+connect', '192.168.1.10:27015']);
    final out2b = withRehldsWonArgs(
      wonDef,
      sierraB61,
      const ['-game', 'cstrike', '+connect', '192.168.1.10:27020'],
      serverFolder: 'cstrike',
      rehldsWon: rwB61,
      dirExists: sierraDirs,
    );
    expect(out2b, ['-game', 'cstrk61', '+setinfo', '_gd', 'cstrk61', '+connect', '192.168.1.10:27020']);

    // 3. CS Beta 6.1 entry with explicit -game cstrike in launchOptions joining cstrk61 ->
    // server -game cstrk61 is stripped and +setinfo _gd cstrike is injected.
    const beta61Explicit = JoinEntry(
      id: 'b61-explicit',
      title: 'Counter-Strike Beta 6.1',
      exe: r'C:\Games\cs-beta-6.1\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
      launchOptions: '-game cstrike -console',
    );
    final out3 = withRehldsWonArgs(
      wonDef,
      beta61Explicit,
      const ['-game', 'cstrk61', '+connect', '192.168.1.10:27015'],
      serverFolder: 'cstrk61',
      rehldsWon: rwB61,
      dirExists: onlyCstrike61,
    );
    expect(out3, ['+setinfo', '_gd', 'cstrike', '+connect', '192.168.1.10:27015']);
    final spec3 = launchSpec(beta61Explicit, out3, windows: true);
    expect(spec3.args, ['-game', 'cstrike', '-console', '+setinfo', '_gd', 'cstrike', '+connect', '192.168.1.10:27015']);

    // 4. Non-CS GoldSrc mods: DoD Beta 1.3b (-game dod_beta13b) joining reHLDSWON dod server,
    // and bare HL with only dod\ joining dod_beta13b server, plus Sven Co-op 4.8 joining svencoop.
    const dodBeta = JoinEntry(
      id: 'dod-beta',
      title: 'Day of Defeat Beta 1.3b',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game dod_beta13b -console',
    );
    bool hlDodBetaDirs(String p) => p.toLowerCase() == r'c:\games\hl1110\dod_beta13b';
    final outDodBeta = withRehldsWonArgs(
      wonDef,
      dodBeta,
      const ['-game', 'dod', '+connect', '192.168.1.10:27030'],
      serverFolder: 'dod',
      rehldsWon: rwDod,
      dirExists: hlDodBetaDirs,
    );
    expect(outDodBeta, ['+setinfo', '_gd', 'dod_beta13b', '+connect', '192.168.1.10:27030']);
    expect(
      launchSpec(dodBeta, outDodBeta, windows: true).args,
      ['-game', 'dod_beta13b', '-console', '+setinfo', '_gd', 'dod_beta13b', '+connect', '192.168.1.10:27030'],
    );

    const bareHl = JoinEntry(
      id: 'hl-bare',
      title: 'Half-Life (WON 1.1.1.0)',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
    );
    bool hlDodOnlyDirs(String p) => p.toLowerCase() == r'c:\games\hl1110\dod';
    final outDodFallback = withRehldsWonArgs(
      wonDef,
      bareHl,
      const ['-game', 'dod_beta13b', '+connect', '192.168.1.10:27031'],
      serverFolder: 'dod_beta13b',
      rehldsWon: rwDod,
      dirExists: hlDodOnlyDirs,
    );
    expect(outDodFallback, ['-game', 'dod', '+setinfo', '_gd', 'dod', '+connect', '192.168.1.10:27031']);

    // Missing folder on disk omits speculative +setinfo _gd.
    final outMissing = withRehldsWonArgs(
      wonDef,
      bareHl,
      const ['-game', 'dod', '+connect', '192.168.1.10:27032'],
      serverFolder: 'dod',
      rehldsWon: rwDod,
      dirExists: (_) => false,
    );
    expect(outMissing, ['-game', 'dod', '+connect', '192.168.1.10:27032']);
  });

  test('withRehldsWonArgs invariant: any injected +setinfo _gd X strictly matches effective launched -game X', () {
    final r = Rig();
    final wonDef = r.game('Half-Life (WON)');
    const rw = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46, 40], clients: ['cs16', 'cs15', 'b71', 'b61', 'steam', '1.1.1.0']);

    final entries = <JoinEntry>[
      const JoinEntry(id: 'b61-bare', title: 'Half-Life', exe: r'C:\Games\cs-beta-6.1\hl.exe', gameKey: 'halflife_won'),
      const JoinEntry(id: 'b61-cs', title: 'CS Beta 6.1', exe: r'C:\Games\cs-beta-6.1\hl.exe', gameKey: 'halflife_won', launchOptions: '-game cstrike'),
      const JoinEntry(id: 'b61-bad', title: 'CS Beta 6.1', exe: r'C:\Games\cs-beta-6.1\hl.exe', gameKey: 'halflife_won', launchOptions: '-game cstrk61'),
      const JoinEntry(id: 'sierra-b71', title: 'CS Beta 7.1', exe: r'C:\Games\SIERRA\hl.exe', gameKey: 'halflife_won'),
      const JoinEntry(id: 'steam-hl', title: 'Half-Life (Steam)', exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe', gameKey: 'halflife_steam'),
      const JoinEntry(id: 'dod-beta', title: 'DoD Beta 1.3b', exe: r'C:\Games\HL\hl.exe', gameKey: 'halflife_won', launchOptions: '-game dod_beta13b'),
      const JoinEntry(id: 'sven48', title: 'Sven Co-op 4.8', exe: r'C:\Games\HL\hl.exe', gameKey: 'halflife_won', launchOptions: '-game svencoop_48'),
      const JoinEntry(id: 'valve-hl', title: 'Half-Life', exe: r'C:\Games\HL\hl.exe', gameKey: 'halflife_won', launchOptions: '-game valve'),
    ];
    final dirCheckers = <bool Function(String)? >[
      null,
      (_) => false,
      (p) => p.toLowerCase().endsWith(r'\cstrike') || p.toLowerCase().endsWith(r'\valve'),
      (p) => p.toLowerCase().endsWith(r'\cstrk61') || p.toLowerCase().endsWith(r'\cstrk71') || p.toLowerCase().endsWith(r'\dod_beta13b') || p.toLowerCase().endsWith(r'\svencoop_48'),
      (p) => p.toLowerCase().endsWith(r'\dod') || p.toLowerCase().endsWith(r'\svencoop'),
    ];
    const folders = <String>['cstrk61', 'cstrk71', 'cstrike', 'dod', 'dod_beta13b', 'svencoop', 'valve'];

    for (final e in entries) {
      for (final sf in folders) {
        for (final check in dirCheckers) {
          final baseArgs = sf == 'valve'
              ? const ['+connect', '192.168.1.10:27015']
              : ['-game', sf, '+connect', '192.168.1.10:27015'];
          final out = withRehldsWonArgs(
            wonDef,
            e,
            baseArgs,
            serverFolder: sf,
            rehldsWon: rw,
            dirExists: check,
          );
          final gdIdx = out.indexWhere((t) => t.toLowerCase() == '_gd');
          if (gdIdx >= 0 && gdIdx + 1 < out.length) {
            final gd = out[gdIdx + 1].toLowerCase();
            final launched = launchSpec(e, out, windows: true).args;
            final launchedMod = modOfArgs(launched).toLowerCase();
            final effective = launchedMod.isEmpty ? 'valve' : launchedMod;
            expect(
              effective,
              gd,
              reason: 'entry=${e.id} sf=$sf gd=$gd launched=$launched',
            );
          }
        }
      }
    }
  });

  test('explicit -game <mod> entries rank ahead of bare hl.exe for CS Beta and other GoldSrc mod servers', () {
    final r = Rig();
    final cat = r.env.catalog;
    final wonDef = r.game('Half-Life (WON)');
    final steamDef = r.game('Half-Life (Steam)');

    // CS Beta 6.1 server (cstrk61): entry with -game cstrike beats bare hl.exe in the same cs-beta-6.1 folder.
    const bareBeta61 = JoinEntry(
      id: 'bare-b61',
      title: 'Half-Life (Steam)',
      exe: r'E:\reHLDSWON\re\versions\cs-beta-6.1\hl.exe',
      gameKey: 'halflife_steam',
      goldVersion: '1.0.1.6',
      launchOptions: '-console',
    );
    const explicitBeta61 = JoinEntry(
      id: 'cstrike-b61',
      title: 'Counter-Strike 1.6 (Steam)',
      exe: r'E:\reHLDSWON\re\versions\cs-beta-6.1\hl.exe',
      gameKey: 'halflife_steam',
      goldVersion: '1.0.1.6',
      launchOptions: '-game cstrike -console',
    );
    const rwB61 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 40], clients: ['cs16', 'b61']);
    final b61Choices = halfLifeClientChoices(
      const [bareBeta61, explicitBeta61],
      wonDef,
      folder: 'cstrk61',
      catalog: cat,
      rehldsWon: rwB61,
      serverProto: 40,
    );
    expect(b61Choices.first.id, explicitBeta61.id);
    expect(preferredEntry(cat, const [bareBeta61, explicitBeta61], folder: 'cstrk61', proto: 40)?.id, explicitBeta61.id);
    expect(fittingForChoose(const [bareBeta61, explicitBeta61], folder: 'cstrk61').map((e) => e.id), [explicitBeta61.id]);

    // Non-CS GoldSrc mod: Day of Defeat Beta 1.3b (-game dod_beta13b) beats bare hl.exe on a dod server.
    const bareHl = JoinEntry(
      id: 'hl-bare',
      title: 'Half-Life (Steam)',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      launchOptions: '-console',
    );
    const dodBeta = JoinEntry(
      id: 'dod-beta13b',
      title: 'Day of Defeat Beta 1.3b',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      launchOptions: '-game dod_beta13b -console',
    );
    final dodChoices = halfLifeClientChoices(
      const [bareHl, dodBeta],
      steamDef,
      folder: 'dod',
      catalog: cat,
      serverProto: 48,
    );
    expect(dodChoices.first.id, dodBeta.id);
    expect(preferredEntry(cat, const [bareHl, dodBeta], folder: 'dod', proto: 48)?.id, dodBeta.id);
    expect(fittingForChoose(const [bareHl, dodBeta], folder: 'dod').map((e) => e.id), [dodBeta.id]);
  });

  test('CS Beta 6.5/6.6 require HL 1.1.x.x protocols (41..46) and Beta 3.0 uses HL 1.0.x.x protocols', () {
    expect(wonClientSpecs['b65']!.protocols, const {41, 42, 43, 45, 46});
    expect(wonClientSpecs['b66']!.protocols, const {41, 42, 43, 45, 46});
    expect(wonClientSpecs['b30']!.label, 'Beta 3.0');
    expect(wonClientSpecs['b30']!.joinLabel, 'CS Beta 3.0');
    expect(wonClientSpecs['b30']!.betaGameDir, 'cstrk30');
    expect(wonClientSpecs['b30']!.protocols, const {31, 35, 36, 38, 39, 40});

    expect(
      formatWonClients(const ['b71', 'b70', 'b66', 'b65', 'b61', 'b60', 'b52', 'b50', 'b40', 'b31', 'b30']),
      'Beta 3.0-7.1',
    );
    expect(
      csBetaGameDirForEntry(const JoinEntry(id: 'b30', title: 'Counter-Strike Beta 3.0', exe: r'C:\Games\HL\hl.exe')),
      'cstrk30',
    );
    expect(
      serverAcceptsWonClient(token: 'b65', proto: 46, folder: 'cstrk65'),
      isTrue,
    );
    expect(
      serverAcceptsWonClient(token: 'b65', proto: 40, folder: 'cstrk65'),
      isFalse,
    );
    expect(
      serverAcceptsWonClient(token: 'b66', proto: 43, folder: 'cstrk66'),
      isTrue,
    );
    expect(
      serverAcceptsWonClient(token: 'b66', proto: 40, folder: 'cstrk66'),
      isFalse,
    );
  });

  test('recoverRehldsWonProto and listFollowUps upgrade proto=0 / P0 from sv_version and sv_won_protocols', () async {
    expect(
      recoverRehldsWonProto(
        const RehldsWonInfo(protocols: [46, 45]),
        const {'sv_version': '1.1.2.7/Stdio,48,4635'},
      ),
      48,
    );
    expect(
      recoverRehldsWonProto(
        const RehldsWonInfo(protocols: [46, 45]),
        const {'SV_VERSION': '1.1.1.0,46,2056'},
      ),
      46,
    );
    expect(
      recoverRehldsWonProto(
        const RehldsWonInfo(protocols: [45, 48, 40]),
        const {'sv_version': 'bad,99,0'},
      ),
      48,
    );
    expect(
      recoverRehldsWonProto(const RehldsWonInfo(protocols: [46, 45, 40])),
      46,
    );
    expect(recoverRehldsWonProto(null, const {}), 0);

    List<int> wonDetails(String name, String map, String folder, String desc, int proto) => [
          ...ff4,
          0x6D,
          ...utf8.encode('127.0.0.1:27101\x00$name\x00$map\x00$folder\x00$desc\x00'),
          2, 16, proto, 0x64, 0x6C, 0, 0,
        ];
    List<int> rulesPkt(Map<String, String> kv) {
      final out = <int>[...ff4, 0x45, kv.length & 0xFF, (kv.length >> 8) & 0xFF];
      kv.forEach((k, v) {
        out.addAll(utf8.encode('$k\x00$v\x00'));
      });
      return out;
    }

    final r = Rig();
    final csDef = r.game('Counter-Strike 1.6');
    const ep1 = Endpoint('10.20.30.1', 27101);
    const ep2 = Endpoint('10.20.30.2', 27102);

    r.fake.udpServer(ep1.host, ep1.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Crossplay P0', 'de_dust2', 'cstrike', 'Counter-Strike', 0)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [
        rulesPkt({
          'sv_rehldswon': '1.0',
          'sv_version': '1.1.2.7/Stdio,48,4635',
          'sv_won_protocols': '48,46,45',
          'sv_won_clients': 'cs16,cs15',
        }),
      ]);
    r.fake.udpServer(ep2.host, ep2.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Old Build P0', 'de_inferno', 'cstrike', 'reHLDSWON 1.0', 0)])
      ..on([...ff4, ...utf8.encode('rules\x00')], [
        rulesPkt({
          'sv_rehldswon': '1.0',
          'sv_version': '1.1.2.7/Stdio,48,4635',
        }),
      ]);

    final rows = await r.clock.run(() async {
      final initial = [
        ServerRecord(
          name: 'Crossplay P0',
          game: csDef.name,
          players: 2,
          max: 16,
          map: 'de_dust2',
          pingMs: 1,
          host: ep1.host,
          port: ep1.port,
          folder: 'cstrike',
          proto: 0,
          version: 'P0',
          desc: 'Counter-Strike',
        ),
        ServerRecord(
          name: 'Old Build P0',
          game: csDef.name,
          players: 2,
          max: 16,
          map: 'de_inferno',
          pingMs: 1,
          host: ep2.host,
          port: ep2.port,
          folder: 'cstrike',
          proto: 0,
          version: 'P0 (reHLDSWON)',
          desc: 'reHLDSWON 1.0',
        ),
      ];
      return listFollowUps(r.q, csDef, initial, 2, r.env.mirrors);
    });

    final got1 = rows.firstWhere((x) => x.host == ep1.host);
    expect(got1.proto, 48);
    expect(got1.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(got1.rehldsWon?.isCrossplay, isTrue);

    final got2 = rows.firstWhere((x) => x.host == ep2.host);
    expect(got2.proto, 48);
    expect(got2.version, '1.1.2.x (reHLDSWON) (P48)');

    // live() also upgrades proto=0 from sv_won_protocols when sv_version is absent
    const ep3 = Endpoint('10.20.30.3', 27103);
    r.fake.udpServer(ep3.host, ep3.port)
      ..on([...ff4, ...utf8.encode('details\x00')], [wonDetails('Protocols Only', 'de_nuke', 'cstrike', 'reHLDSWON 1.0', 0)])
      ..on([...ff4, ...utf8.encode('players\x00')], [_a2sPlayers([('Alice', 1, 10.0)])])
      ..on([...ff4, ...utf8.encode('rules\x00')], [
        rulesPkt({
          'sv_rehldswon': '1.0',
          'sv_won_protocols': '46,45,40',
          'sv_won_clients': 'cs15,b61',
        }),
      ]);
    final live3 = await r.clock.run(() => r.q.live(csDef, ep3.host, ep3.port));
    expect(live3.protocol, 46);
    expect(live3.info?.proto, 46);
    expect(live3.info?.version, '1.1.1.0 (reHLDSWON) (P46)');
  });
}
