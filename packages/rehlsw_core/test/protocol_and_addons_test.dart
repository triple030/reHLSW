import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/d3.dart';
import 'package:rehlsw_core/src/query/fake_net.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart';
import 'package:rehlsw_core/src/query/gs3.dart';
import 'package:rehlsw_core/src/query/q3.dart';
import 'package:test/test.dart';

Uint8List _cstr(String s) => Uint8List.fromList([...s.codeUnits, 0]);
Uint8List _u16le(int v) => Uint8List.fromList([v & 0xFF, (v >> 8) & 0xFF]);
Uint8List _u32le(int v) => Uint8List.fromList([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);

void main() {
  late Catalog catalog;

  setUpAll(() {
    catalog = Catalog.build(DirCatalogFiles('../../data'));
  });

  test('AddOns: ActiveRule matches True/true/non-zero and ParamFormat omits v prefix', () {
    final ut2004 = catalog.byKey('ut2004')!;
    final live = LiveResult()
      ..info = const ServerRecord(
        name: 'Freon',
        game: 'Unreal Tournament 2004',
        players: 0,
        max: 20,
        map: 'DM-FST-Sacrifice][',
        pingMs: 80,
        host: '1.2.3.4',
        port: 7777,
        mode: 'Freon',
      )
      ..rules = [
        ('GameSpeed', '1.08'),
        ('GameStats', 'True'),
        ('Mutator', 'MutWeaponConfigV5'),
      ];
    final found = addOnsOf(catalog, ut2004, live);
    expect(found['Plugin'], containsAll(<String>['GameSpeed 1.08', 'MutWeaponConfigV5']));
    expect(found['Plugin'], isNot(contains('GameSpeed v1.08')));
    expect(found['Ranking'], equals(<String>['Unreal Tournament 2004 Game Stats']));
    expect(rankingOf(catalog, ut2004, live), equals('Unreal Tournament 2004 Game Stats'));

    live.rules = [('GameStats', 'False')];
    expect(rankingOf(catalog, ut2004, live), isEmpty);
  });

  test('AddOns: GoldSrc games map metamod_version to MetaMod, Source games map it to MetaMod:Source', () {
    for (final key in const [
      'counterstrike16',
      'cs_cz',
      'dod_13',
      'tfc',
      'svencoop',
      'halflife_steam',
      'halflife_won',
      'halflife_xash3d',
    ]) {
      final def = catalog.byKey(key)!;
      final live = LiveResult()
        ..rules = const [
          ('metamod_version', '1.21p38'),
          ('amxmodx_version', '1.9.0.5294'),
        ];
      final plugins = addOnsOf(catalog, def, live)['Plugin'] ?? const <String>[];
      expect(plugins, contains('MetaMod v1.21p38'), reason: '$key should use GoldSrc MetaMod');
      expect(plugins, contains('AMXMODX v1.9.0.5294'), reason: '$key should use HL addon rules');
      expect(plugins, isNot(contains('MetaMod:Source v1.21p38')), reason: '$key must not report MetaMod:Source');
    }

    // Custom GoldSrc server detected by live protocol / appId even without _games entry
    const customGoldSrc = GameDef(
      key: 'custom_cs16',
      name: 'Custom CS 1.6',
      family: 'goldsrc',
      onlineSource: 'valve:appid=10',
    );
    final customLive = LiveResult()
      ..protocol = 48
      ..rules = const [('metamod_version', '1.21-am')];
    expect(addOnsOf(catalog, customGoldSrc, customLive)['Plugin'], equals(<String>['MetaMod v1.21-am']));

    // Source games (appid and valve:mod) keep MetaMod:Source and SourceMod
    for (final key in const [
      'cs_source',
      'teamfortress2',
      'dod_source',
      'halflife2dm',
      'ageofchivalry',
    ]) {
      final def = catalog.byKey(key)!;
      final live = LiveResult()
        ..protocol = 17
        ..rules = const [
          ('metamod_version', '1.11.0-dev+1148'),
          ('sourcemod_version', '1.11.0.6968'),
        ];
      final plugins = addOnsOf(catalog, def, live)['Plugin'] ?? const <String>[];
      expect(plugins, containsAll(<String>['MetaMod:Source v1.11.0-dev+1148', 'SourceMod v1.11.0.6968']),
          reason: '$key should use Source addon rules');
      expect(plugins, isNot(contains('MetaMod v1.11.0-dev+1148')), reason: '$key must report MetaMod:Source');
    }
  });

  test('GS1 live parses playername_N/score_N, orders queryid fragments, strips per-player cvars', () async {
    final bf = catalog.byKey('battlefield1942')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock)..names['10.0.0.1'] = '10.0.0.1';
    final srv = net.udpServer('10.0.0.1', 23000);
    // Send fragment 2 before fragment 1, using playername_N and score_N.
    srv.onPrefix(latin1Bytes(r'\basic\'), [
      latin1Bytes(r'\playername_0\Alice\score_0\42\ping_0\33\deaths_0\5\queryid\1.2\final\'),
      latin1Bytes(r'\hostname\BF1942 Server\mapname\El Alamein\numplayers\1\maxplayers\32\gameId\desertcombat\queryid\1.1\'),
    ]);
    final q = Queries(QueryEnv(catalog: catalog, net: net, clock: clock));
    final live = await clock.run(() => q.live(bf, '10.0.0.1', 14567, queryPort: 23000));
    expect(live.info?.name, 'BF1942 Server');
    expect(live.info?.folder, 'desertcombat');
    expect(live.players.length, 1);
    expect(live.players.first.name, 'Alice');
    expect(live.players.first.score, 42);
    expect(live.players.first.ping, '33');
    expect(live.rules.any((kv) => kv.$1.contains('playername_') || kv.$1.contains('deaths_')), isFalse);
  });

  test('GS3 live handles 0x09 challenge handshake and gamevariant mod', () async {
    final bf2 = catalog.byKey('battlefield2')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock)..names['10.0.0.2'] = '10.0.0.2';
    final srv = net.udpServer('10.0.0.2', 29900);
    // Direct detail returns nothing; challenge request returns 0x09 + id + "-12345\0".
    srv.onPrefix(Uint8List.fromList([0xFE, 0xFD, 0x09]), [
      Uint8List.fromList([0x09, 0x10, 0x20, 0x30, 0x40, ...'-12345'.codeUnits, 0]),
    ]);
    final expectedFollowup = gs3ChallengeFollowup(
      Uint8List.fromList([0x09, 0x10, 0x20, 0x30, 0x40, ...'-12345'.codeUnits, 0]),
    )!;
    srv.onPrefix(expectedFollowup, [
      concatBytes([
        [0x00, 0x10, 0x20, 0x30, 0x40],
        _cstr('hostname'), _cstr('PR BF2'),
        _cstr('mapname'), _cstr('Muttrah'),
        _cstr('gametype'), _cstr('gpm_aas'),
        _cstr('gamevariant'), _cstr('pr'),
        _cstr('numplayers'), _cstr('1'),
        _cstr('maxplayers'), _cstr('64'),
        [0x00, 0x01],
        _cstr('playername_'), _cstr('frags_'), _cstr('ping_'), [0x00],
        _cstr('Bob'), _cstr('19'), _cstr('40'),
      ]),
    ]);
    final q = Queries(QueryEnv(catalog: catalog, net: net, clock: clock));
    final live = await clock.run(() => q.live(bf2, '10.0.0.2', 16567, queryPort: 29900));
    expect(live.info?.name, 'PR BF2');
    expect(live.info?.folder, 'pr');
    expect(live.players.length, 1);
    expect(live.players.first.name, 'Bob');
    expect(live.players.first.score, 19);
    final lines = detailLines(catalog, bf2, live);
    expect(lines.where((x) => x.$1 == 'Mod').map((x) => x.$2), contains('Project Reality'));
  });

  test('Quake 4 player parser consumes clan string so all players decode cleanly', () {
    final q4 = catalog.byKey('quake4')!;
    final pkt = concatBytes([
      [0xFF, 0xFF], _cstr('infoResponse'),
      [1, 2, 3, 4], _u16le(86), _u16le(2),
      _cstr('si_name'), _cstr('Q4 Arena'),
      _cstr('si_map'), _cstr('mp/q4dm7'),
      _cstr('si_maxPlayers'), _cstr('8'),
      _cstr('si_version'), _cstr('Quake4  V1.4.2 linux-x86'),
      [0, 0],
      // Player 0: pid=0, ping=22, rate=25000, name="Alpha", clan="[A]"
      [0], _u16le(22), _u32le(25000), _cstr('Alpha'), _cstr('[A]'),
      // Player 1: pid=1, ping=45, rate=25000, name="Beta", clan=""
      [1], _u16le(45), _u32le(25000), _cstr('Beta'), _cstr(''),
      [32],
    ]);
    final rec = IdTech4Family().parse(q4, pkt, const Endpoint('1.2.3.4', 28004), 15);
    expect(rec, isNotNull);
    expect(rec!.players, 2);
  });

  test('ETQW infoExResponse parses rules and players', () {
    final etqw = catalog.byKey('quakewars')!;
    final pkt = concatBytes([
      [0xFF, 0xFF], _cstr('infoExResponse'),
      [1, 2, 3, 4], _u32le(100), _u32le(0xFFFFFFFF), _u16le(12), _u16le(10),
      _cstr('si_name'), _cstr('ETQW Server'),
      _cstr('si_map'), _cstr('maps/valley.entities'),
      _cstr('si_maxPlayers'), _cstr('24'),
      _cstr('si_version'), _cstr('ETQW 1.5.12642'),
      [0, 0],
      // Player 0: pid=0, ping=31, name="Strogg", clanPos=0, clan="TAG", bot=0
      [0], _u16le(31), _cstr('Strogg'), [0], _cstr('TAG'), [0],
      [32],
    ]);
    final rec = IdTech4Family().parse(etqw, pkt, const Endpoint('1.2.3.4', 27733), 20);
    expect(rec, isNotNull);
    expect(rec!.name, 'ETQW Server');
    expect(rec.players, 1);
    expect(rec.version, '1.5.12642 (P10.12)');
  });

  test('Q3 player line parser handles 2-, 3-, and 4-token lines', () {
    expect(parseQ3PlayerLine('15 42 "Alice"'), ('Alice', 15, '42'));
    expect(parseQ3PlayerLine('10 25 1 "Bob"'), ('Bob', 10, '25'));
    expect(parseQ3PlayerLine('55 "Spectator"'), ('Spectator', 0, '55'));
  });

  test('GoldSrc A2S_INFO skips The Ship extra 3 bytes and details handles >255 slot tail', () {
    final hl = catalog.byKey('halflife_steam')!;
    final shipPkt = concatBytes([
      [0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17],
      _cstr('The Ship Server'), _cstr('batavier'), _cstr('ship'), _cstr('The Ship'),
      _u16le(2400),
      [4, 16, 0, 0x64, 0x6C, 0, 1],
      [1, 2, 3], // The Ship extra 3 bytes
      _cstr('1.0.0.1'),
    ]);
    final rec = parseSourceInfo(hl, shipPkt, const Endpoint('1.2.3.4', 27015), 25);
    expect(rec, isNotNull);
    expect(rec!.appId, 2400);
    expect(rec.raw?['version'], '1.0.0.1');

    final bigPkt = concatBytes([
      [0xFF, 0xFF, 0xFF, 0xFF, 0x6D],
      _cstr('1.2.3.4:27015'), _cstr('Mega'), _cstr('crossfire'), _cstr('valve'), _cstr('Half-Life'),
      [255, 255, 48, 0x64, 0x6C, 0, 0],
      [1, 0], // vac, bots
      _u16le(310), [0, 0], _u16le(512), [0, 0],
    ]);
    final rec2 = parseDetails(hl, bigPkt, const Endpoint('1.2.3.4', 27015), 18);
    expect(rec2, isNotNull);
    expect(rec2!.players, 310);
    expect(rec2.max, 512);
    expect(rec2.raw?['vac'], '1');
  });

  test('GoldSrc 0x6D details parses vac/secure byte into raw and detailLines Anticheat', () {
    final won = catalog.byKey('halflife_won')!;
    Uint8List makeDetails({required int secure, required int bots, bool mod = true}) => concatBytes([
      [0xFF, 0xFF, 0xFF, 0xFF, 0x6D],
      _cstr('198.51.100.10:27020'),
      _cstr('reHLDSWON CS 1.5'),
      _cstr('de_dust2'),
      _cstr('cstrike'),
      _cstr('reHLDSWON 1.0'),
      [4, 24, 46, 0x64, 0x6C, 0, mod ? 1 : 0],
      if (mod) ...[
        _cstr('http://example.invalid'),
        _cstr(''),
        [0],
        _u32le(1),
        _u32le(0),
        [1, 0],
      ],
      [secure, bots],
    ]);

    final vacOn = parseDetails(won, makeDetails(secure: 1, bots: 3), const Endpoint('198.51.100.10', 27020), 22);
    expect(vacOn, isNotNull);
    expect(vacOn!.raw?['vac'], '1');
    expect(vacOn.bots, 3);
    expect(vacOn.botsByServer, isTrue);
    final linesOn = detailLines(catalog, won, LiveResult()..info = vacOn);
    expect(linesOn.firstWhere((x) => x.$1 == 'Anticheat').$2, 'Valve Anti-Cheat');

    final vacOff = parseDetails(won, makeDetails(secure: 0, bots: 2, mod: false), const Endpoint('198.51.100.10', 27020), 22);
    expect(vacOff, isNotNull);
    expect(vacOff!.raw?['vac'], '0');
    expect(vacOff.bots, 2);
    expect(vacOff.botsByServer, isTrue);
    final linesOff = detailLines(catalog, won, LiveResult()..info = vacOff);
    expect(linesOff.firstWhere((x) => x.$1 == 'Anticheat').$2, 'None');
  });
}
