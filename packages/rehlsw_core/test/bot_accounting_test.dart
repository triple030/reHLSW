/// Unit tests for protocol bot accounting, Space Engineers/Plutonium/Steam Web API normalization, and count clamping.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show ff4, parseSourceInfo;
import 'package:rehlsw_core/src/query/moh.dart' show buildMoh;
import 'package:rehlsw_core/src/query/q3.dart' show Quake3Family, q3GetInfo, q3GetStatus;
import 'package:rehlsw_core/src/query/qw.dart' show QuakeWorldFamily, qwStatus;
import 'package:rehlsw_core/src/query/teeworlds.dart' show parseTeeworldsFull, teeToken;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _a2sPacket({
  required String name,
  required String map,
  required String folder,
  required String desc,
  required int appId,
  required int players,
  required int max,
  required int bots,
  String version = '1.0.0.0',
  String keywords = '',
}) {
  final b = BytesBuilder()
    ..add(ff4)
    ..addByte(0x49)
    ..addByte(17)
    ..add(utf8.encode('$name\x00$map\x00$folder\x00$desc\x00'))
    ..add([0, 0])
    ..add([players, max, bots])
    ..add([0x64, 0x77, 0, 1])
    ..add(utf8.encode('$version\x00'));
  var edf = 0x01;
  if (keywords.isNotEmpty) edf |= 0x20;
  b.addByte(edf);
  if (keywords.isNotEmpty) {
    b.add(utf8.encode('$keywords\x00'));
  }
  b.add([
    appId & 0xFF,
    (appId >> 8) & 0xFF,
    (appId >> 16) & 0xFF,
    0,
    0,
    0,
    0,
    0,
  ]);
  return b.takeBytes();
}

Uint8List _teeInf3({
  required int clients,
  required int maxClients,
  required List<(String name, String clan, String country, int score, String isPlayer)> roster,
}) {
  final fields = <String>[
    '$teeToken',
    '0.6.4',
    'Teeworlds Bots',
    'dm1',
    'DM',
    '0',
    '$clients',
    '$maxClients',
    '$clients',
    '$maxClients',
    for (final c in roster) ...[c.$1, c.$2, c.$3, '${c.$4}', c.$5],
  ];
  final b = BytesBuilder()
    ..add(List.filled(10, 0xFF))
    ..add(ascii.encode('inf3'));
  for (final f in fields) {
    b.add(utf8.encode(f));
    b.addByte(0);
  }
  return b.takeBytes();
}

void main() {
  final catalog = shippedCatalog();

  group('Space Engineers bots=0 normalization', () {
    final se = catalog.byKey('spaceengineers')!;

    test('parseSourceInfo zeroes bogus A2S bots byte on Space Engineers', () {
      final pkt = _a2sPacket(
        name: 'SE Cluster Hub',
        map: 'Star System',
        folder: 'Space Engineers',
        desc: 'Survival',
        appId: 244850,
        players: 33,
        max: 200,
        bots: 33,
      );
      final rec = parseSourceInfo(se, pkt, const Endpoint('108.46.12.157', 29000), 28);
      expect(rec, isNotNull);
      expect(rec!.players, 33);
      expect(rec.max, 200);
      expect(rec.bots, 0);
      expect(serverOccupancy(rec).humans, 33);
    });

    test('steamRow and decodeFeedRow zero bots on Space Engineers without overwriting players', () {
      final api = steamRow(se, {
        'addr': '108.46.12.157:29000',
        'gameport': 27016,
        'name': 'SE Nexus',
        'map': 'Star System',
        'gamedir': 'Space Engineers',
        'appid': 244850,
        'players': 13,
        'max_players': 0,
        'bots': 34,
      }, '');
      expect(api, isNotNull);
      expect(api!.players, 13);
      expect(api.max, 0);
      expect(api.bots, 0);
      expect(api.playersExcludeBots, isFalse);

      final feed = decodeFeedRow(se, {
        'a': '108.46.12.157:27016',
        'q': 29000,
        'n': 'SE Nexus',
        'm': 'Star System',
        'g': 'Space Engineers',
        'i': 244850,
        'p': 13,
        'x': 0,
        'b': 34,
      });
      expect(feed, isNotNull);
      expect(feed!.players, 13);
      expect(feed.max, 0);
      expect(feed.bots, 0);
      expect(feed.playersExcludeBots, isFalse);
    });
  });

  group('Plutonium humans + bots normalization', () {
    final bo1 = catalog.byKey('callofduty_bo')!;

    test('parsePlutoniumEntry sums humans + bots and sets botsByServer', () {
      final allBots = parsePlutoniumEntry({
        'game': 't5mp',
        'ip': '15.204.223.3',
        'port': 28990,
        'hostname': 'BO1 Bots Only',
        'map': 'mp_nuked',
        'gametype': 'tdm',
        'players': const <Object?>[],
        'maxplayers': 18,
        'bots': 12,
      }, 't5mp', bo1);
      expect(allBots, isNotNull);
      expect(allBots!.players, 12);
      expect(allBots.bots, 12);
      expect(allBots.botsByServer, isTrue);
      expect(serverOccupancy(allBots).humans, 0);
      expect(playersText(allBots), '0 (12) / 18');

      final mixed = parsePlutoniumEntry({
        'game': 't5mp',
        'ip': '15.204.223.4',
        'port': 28991,
        'hostname': 'BO1 Mixed',
        'map': 'mp_firingrange',
        'gametype': 'dom',
        'players': [
          {'username': 'Alice', 'ping': 30},
          {'username': 'Bob', 'ping': 45},
          {'username': 'Cara', 'ping': 50},
          {'username': 'Dan', 'ping': 60},
          {'username': 'Eve', 'ping': 70},
        ],
        'maxplayers': 18,
        'bots': 6,
      }, 't5mp', bo1);
      expect(mixed, isNotNull);
      expect(mixed!.players, 11);
      expect(mixed.bots, 6);
      expect(mixed.botsByServer, isTrue);
      expect(serverOccupancy(mixed).humans, 5);
      expect(playersText(mixed), '5 (11) / 18');
    });
  });

  group('Steam Web API and static feed playersExcludeBots normalization', () {
    final cs16 = catalog.byKey('counterstrike16')!;
    final q3 = catalog.byKey('quake3')!;

    test('steamRow and decodeFeedRow mark Steam human-only rows with playersExcludeBots', () {
      final api = steamRow(cs16, {
        'addr': '8.8.4.10:27015',
        'gameport': 27015,
        'name': 'CS Pub',
        'map': 'de_dust2',
        'gamedir': 'cstrike',
        'appid': 10,
        'players': 10,
        'max_players': 32,
        'bots': 4,
      }, '')!;
      expect(api.players, 10);
      expect(api.bots, 4);
      expect(api.playersExcludeBots, isTrue);
      expect(api.toJson()['playersExcludeBots'], isTrue);
      expect(api.toCacheJson()['playersExcludeBots'], isTrue);

      final apiNoBots = steamRow(cs16, {
        'addr': '8.8.4.11:27015',
        'gameport': 27015,
        'name': 'CS No Bots',
        'map': 'de_dust2',
        'gamedir': 'cstrike',
        'appid': 10,
        'players': 10,
        'max_players': 32,
        'bots': 0,
      }, '')!;
      expect(apiNoBots.playersExcludeBots, isTrue);
      expect(apiNoBots.toJson().containsKey('playersExcludeBots'), isFalse);
      expect(apiNoBots.toCacheJson().containsKey('playersExcludeBots'), isFalse);

      final feed = decodeFeedRow(cs16, {
        'a': '8.8.4.12:27015',
        'n': 'CS Feed',
        'm': 'de_dust2',
        'g': 'cstrike',
        'i': 10,
        'p': 10,
        'x': 32,
        'b': 4,
      })!;
      expect(feed.players, 10);
      expect(feed.bots, 4);
      expect(feed.playersExcludeBots, isTrue);

      final nonSteamFeed = decodeFeedRow(q3, {
        'a': '8.8.4.13:27960',
        'n': 'Q3 Feed',
        'm': 'q3dm17',
        'p': 8,
        'x': 16,
        'b': 2,
      })!;
      expect(nonSteamFeed.playersExcludeBots, isFalse);

      // DayZ feed row with equal human and bot counts (players=5, bots=5, playersExcludeBots=true)
      // must keep humanPlayers == 5 and never be flagged as a DayZ bot farm.
      final dayz = catalog.byKey('dayz')!;
      final dayzFeed = decodeFeedRow(dayz, {
        'a': '8.8.4.14:2302',
        'q': 27016,
        'n': 'DayZ Survival EU',
        'm': 'chernarusplus',
        'g': 'dayz',
        'i': 221100,
        'p': 5,
        'x': 60,
        'b': 5,
      })!;
      expect(dayzFeed.playersExcludeBots, isTrue);
      expect(serverOccupancy(dayzFeed).humans, 5);
      expect(serverOccupancy(dayzFeed).total, 10);
      expect(playersText(dayzFeed), '5 (10) / 60');
      final dayzItem = fakeItemOf(dayzFeed, family: dayz.family);
      expect(dayzItem.playersExcludeBots, isTrue);
      expect(dayzItem.humanPlayers, 5);
      expect(judgeFakes([dayzItem], gameKey: dayz.key), [isNull]);
    });
  });

  group('ServerRecord.cleaned() count clamping', () {
    test('clamps negative moh_allied max=-32 and out-of-range counts to 0..100000', () {
      final moh = catalog.byKey('moh_allied')!;
      final raw = Uint8List.fromList([
        ...ff4,
        0x01,
        ...latin1.encode('statusResponse\n\\sv_hostname\\MOH Negative Max\\mapname\\dm/mohdm1\\sv_maxclients\\-32\\g_gametype\\1\n'),
      ]);
      final built = buildMoh(moh, [raw, null], const Endpoint('198.51.100.20', 12203), 25);
      expect(built, isNotNull);
      expect(built!.info!.max, -32);
      final cleaned = built.info!.cleaned();
      expect(cleaned.max, 0);

      const extreme = ServerRecord(
        name: 'Extreme',
        game: 'Test',
        players: -5,
        max: 250000,
        bots: -9,
        extraBots: 25,
        map: 'dm1',
        pingMs: 10,
        host: '198.51.100.21',
        port: 27015,
      );
      final clamped = extreme.cleaned();
      expect((clamped.players, clamped.max, clamped.bots, clamped.extraBots), (0, 100000, 0, 0));

      const overExtra = ServerRecord(
        name: 'OverExtra',
        game: 'Test',
        players: 10,
        max: 16,
        bots: 4,
        extraBots: 9,
        map: 'dm1',
        pingMs: 10,
        host: '198.51.100.22',
        port: 27015,
      );
      final clampedExtra = overExtra.cleaned();
      expect((clampedExtra.bots, clampedExtra.extraBots), (4, 4));
    });
  });

  group('CoD, QuakeWorld, and Teeworlds bot accounting', () {
    test(r'CoD counts ping=999 + ^bot\d+$ in parse() and live() without flagging lagging humans or non-CoD', () async {
      final codUo = catalog.byKey('callofduty_uo')!;
      final q3 = catalog.byKey('quake3')!;
      final fam = Quake3Family();

      final allBotReply = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\CoD UO Bots\\mapname\\mp_carentan\\sv_maxclients\\30\\g_gametype\\tdm\n'
          '0 999 "bot645"\n'
          '166 999 "^1bot18183"\n'
          '10 999 "BOT7"\n',
        ),
      ]);
      final parsedAll = fam.parse(codUo, allBotReply, const Endpoint('89.163.161.190', 28970), 32)!;
      expect(parsedAll.players, 3);
      expect(parsedAll.bots, 3);
      expect(parsedAll.botsByServer, isTrue);
      expect(playersText(parsedAll), '0 (3) / 30');

      // Live query produces identical bot accounting.
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 20);
      net.udpServer('89.163.161.190', 28970).on(q3GetStatus, [allBotReply]);
      final live = await clock.run(() => Queries(QueryEnv(catalog: catalog, net: net, clock: clock)).live(codUo, '89.163.161.190', 28970));
      expect(live.info?.players, 3);
      expect(live.info?.bots, 3);
      expect(live.info?.botsByServer, isTrue);

      // Lagging human (ping=999, non-bot name) and human named bot123 (ping=45) are NOT counted as bots.
      final mixedReply = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\CoD Mixed\\mapname\\mp_carentan\\sv_maxclients\\30\\g_gametype\\tdm\n'
          '12 999 "bot42"\n'
          '5 999 "LaggingHuman"\n'
          '8 45 "bot99"\n',
        ),
      ]);
      final parsedMixed = fam.parse(codUo, mixedReply, const Endpoint('89.163.161.191', 28970), 32)!;
      expect(parsedMixed.players, 3);
      expect(parsedMixed.bots, 1);
      expect(parsedMixed.botsByServer, isFalse);
      expect(playersText(parsedMixed), '2 (3) / 30');

      // Non-CoD Q3 does not count ping=999 + bot1.
      final parsedQ3 = fam.parse(q3, allBotReply, const Endpoint('89.163.161.192', 27960), 32)!;
      expect(parsedQ3.players, 3);
      expect(parsedQ3.bots, 0);
      expect(parsedQ3.botsByServer, isFalse);
    });

    test('QuakeWorld shares player parsing between parse() and live() and counts ping=0 / BOT: bots', () async {
      final qw = catalog.byKey('quakeworld')!;
      final fam = QuakeWorldFamily();

      final botReply = Uint8List.fromList([
        ...ff4,
        0x6E,
        ...latin1.encode(
          '\\maxclients\\32\\map\\2fort5r\\hostname\\QW Bots\\*gamedir\\fortress\n'
          '398 -1 15 0 "BOT:Shub" "tf_scout" 13 13 "blue"\n'
          '399 4 12 0 "[BOT]Ranger" "tf_soldier" 4 4 "red"\n',
        ),
      ]);
      final parsed = fam.parse(qw, botReply, const Endpoint('68.185.73.126', 27962), 40)!;
      expect(parsed.players, 2);
      expect(parsed.bots, 2);
      expect(parsed.botsByServer, isTrue);
      expect(playersText(parsed), '0 (2) / 32');

      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 25);
      net.udpServer('68.185.73.126', 27962).on(qwStatus, [botReply]);
      final live = await clock.run(() => Queries(QueryEnv(catalog: catalog, net: net, clock: clock)).live(qw, '68.185.73.126', 27962));
      expect(live.info?.players, 2);
      expect(live.info?.bots, 2);
      expect(live.info?.botsByServer, isTrue);
      expect(live.playersReceived, isTrue);

      // Unnamed ping=0 bots on a remote host set botsByServer=true, while localhost ping=0 human does not.
      final pingZeroReply = Uint8List.fromList([
        ...ff4,
        0x6E,
        ...latin1.encode(
          '\\maxclients\\16\\map\\dm4\\hostname\\QW Zero\\*gamedir\\qw\n'
          '1 10 5 0 "Alpha" "" 0 0\n'
          '2 8 5 0 "Bravo" "" 0 0\n',
        ),
      ]);
      final remoteZero = fam.parse(qw, pingZeroReply, const Endpoint('203.0.113.55', 27500), 30)!;
      expect(remoteZero.bots, 2);
      expect(remoteZero.botsByServer, isTrue);

      final localZero = fam.parse(qw, pingZeroReply, const Endpoint('127.0.0.1', 27500), 1)!;
      expect(localZero.bots, 2);
      expect(localZero.botsByServer, isFalse);
      expect(serverOccupancy(localZero).humans, 2);
    });

    test(r'Teeworlds counts >= 2 non-spectator ^Bot_\d+$ clients with empty clan and country 0', () {
      final tw = catalog.byKey('teeworlds')!;

      final allBots = _teeInf3(
        clients: 3,
        maxClients: 16,
        roster: const [
          ('Bot_0', '', '0', 1, '1'),
          ('Bot_1', '', '0', 2, '1'),
          ('Bot_2', '', '0', 0, '1'),
        ],
      );
      final parsedAll = parseTeeworldsFull(tw, allBots, const Endpoint('155.212.130.186', 8303), 30)!;
      expect(parsedAll.$1.players, 3);
      expect(parsedAll.$1.bots, 3);
      expect(parsedAll.$1.botsByServer, isTrue);
      expect(playersText(parsedAll.$1), '0 (3) / 16');

      // Single Bot_0 is not counted.
      final singleBot = _teeInf3(
        clients: 2,
        maxClients: 16,
        roster: const [
          ('Bot_0', '', '0', 1, '1'),
          ('Alice', 'Clan', '276', 5, '1'),
        ],
      );
      final parsedSingle = parseTeeworldsFull(tw, singleBot, const Endpoint('155.212.130.187', 8303), 30)!;
      expect(parsedSingle.$1.bots, 0);
      expect(parsedSingle.$1.botsByServer, isFalse);

      // Non-empty clan, non-zero country, or spectator flag prevents bot match.
      final filteredOut = _teeInf3(
        clients: 3,
        maxClients: 16,
        roster: const [
          ('Bot_0', 'MyClan', '0', 1, '1'),
          ('Bot_1', '', '276', 1, '1'),
          ('Bot_2', '', '0', 1, '0'),
        ],
      );
      final parsedFiltered = parseTeeworldsFull(tw, filteredOut, const Endpoint('155.212.130.188', 8303), 30)!;
      expect(parsedFiltered.$1.bots, 0);
      expect(parsedFiltered.$1.botsByServer, isFalse);

      // Truncated client list (clients=5, only 2 parsed) counts bots without setting botsByServer.
      final truncated = _teeInf3(
        clients: 5,
        maxClients: 16,
        roster: const [
          ('Bot_0', '', '0', 1, '1'),
          ('Bot_1', '', '0', 1, '1'),
        ],
      );
      final parsedTrunc = parseTeeworldsFull(tw, truncated, const Endpoint('155.212.130.189', 8303), 30)!;
      expect(parsedTrunc.$1.players, 5);
      expect(parsedTrunc.$1.bots, 2);
      expect(parsedTrunc.$1.botsByServer, isFalse);
    });

    test('Q3 bot count never lets g_humanplayers erase ping=0 bots and handles CoD4 connecting ghosts', () async {
      final cod4 = catalog.byKey('callofduty4')!;
      final q3 = catalog.byKey('quake3')!;
      final fam = Quake3Family();

      // g_humanplayers over-reporting humans despite ping=0 bots must not zero out ping0Bots.
      final overReported = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\CoD4X Bots\\mapname\\mp_crash\\sv_maxclients\\32\\g_gametype\\war\\g_humanplayers\\6\n'
          '10 45 "Alice"\n'
          '5 50 "Bob"\n'
          '12 0 "BotA"\n'
          '8 0 "BotB"\n'
          '6 0 "BotC"\n'
          '4 0 "BotD"\n',
        ),
      ]);
      final parsedOver = fam.parse(cod4, overReported, const Endpoint('198.51.100.80', 28960), 30)!;
      expect(parsedOver.players, 6);
      expect(parsedOver.bots, 4);
      expect(playersText(parsedOver), '2 (6) / 32');

      // All ping=0 bots with g_humanplayers equal to total clients still report 0 humans on remote hosts.
      final allPing0Over = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\CoD4X AllBots\\mapname\\mp_crash\\sv_maxclients\\32\\g_humanplayers\\3\n'
          '1 0 "Bot1"\n'
          '2 0 "Bot2"\n'
          '3 0 "Bot3"\n',
        ),
      ]);
      final parsedAll0 = fam.parse(cod4, allPing0Over, const Endpoint('198.51.100.81', 28960), 25)!;
      expect(parsedAll0.players, 3);
      expect(parsedAll0.bots, 3);
      expect(parsedAll0.botsByServer, isTrue);
      expect(playersText(parsedAll0), '0 (3) / 32');

      // CoD4 ping=-1 && score==0 rows are classified as connecting and excluded from active humans/bots.
      final connectingReply = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\CoD4 Pub\\mapname\\mp_strike\\sv_maxclients\\24\\g_gametype\\sd\n'
          '30 42 "RealOne"\n'
          '10 0 "EngineBot"\n'
          '0 -1 "JoiningUser"\n',
        ),
      ]);
      final parsedConn = fam.parse(cod4, connectingReply, const Endpoint('198.51.100.82', 28960), 28)!;
      expect(parsedConn.players, 2);
      expect(parsedConn.bots, 1);
      expect(playersText(parsedConn), '1 (2) / 24');

      // Non-CoD4/CoD2 Q3 does not treat ping=-1 as connecting, while CoD2 matches CoD4.
      final cod2 = catalog.byKey('callofduty2')!;
      final parsedCod2Conn = fam.parse(cod2, connectingReply, const Endpoint('198.51.100.83', 28960), 28)!;
      expect(parsedCod2Conn.players, 2);
      final parsedQ3Conn = fam.parse(q3, connectingReply, const Endpoint('198.51.100.83', 27960), 28)!;
      expect(parsedQ3Conn.players, 3);

      // Localhost (127.0.0.1) listen server: ping == 0 host + ping == 25 guest stay human with bots == 0, humans == 2.
      final localListenReply = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\Local Q3\\mapname\\q3dm17\\sv_maxclients\\8\\g_gametype\\0\n'
          '15 0 "^1HostHuman"\n'
          '10 25 "^2LanGuest"\n',
        ),
      ]);
      final localParsed = fam.parse(q3, localListenReply, const Endpoint('127.0.0.1', 27960), 1)!;
      expect(localParsed.players, 2);
      expect(localParsed.bots, 0);
      expect(localParsed.botsByServer, isFalse);
      expect(serverOccupancy(localParsed).humans, 2);
      expect(playersText(localParsed), '2 / 8');

      final localClock = FakeClock();
      final localNet = FakeNetwork(localClock, replyDelayMs: 5);
      localNet.udpServer('127.0.0.1', 27960).on(q3GetStatus, [localListenReply]);
      final localLive = await localClock.run(
        () => Queries(QueryEnv(catalog: catalog, net: localNet, clock: localClock)).live(q3, '127.0.0.1', 27960),
      );
      expect(localLive.players, hasLength(2));
      expect(localLive.players.first.kind, PlayerKind.human);
      expect(localLive.players.first.name, '^1HostHuman');
      expect(localLive.players.first.ping, '0');
      expect(localLive.info?.players, 2);
      expect(localLive.info?.bots, 0);
      expect(localLive.info?.botsByServer, isFalse);
      expect(serverOccupancy(localLive.info!).humans, 2);

      // CoD4 live query merges companion getinfo g_humanplayers when statusResponse omits it,
      // and ServerTracker enforces >= 2600 ms poll spacing for callofduty4.
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 20);
      final statusNoHp = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\CoD4 Track\\mapname\\mp_crash\\sv_maxclients\\24\\g_gametype\\war\n'
          '20 35 "Human1"\n'
          '10 40 "Human2"\n'
          '0 -1 "Joining"\n',
        ),
      ]);
      final infoWithHp = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'infoResponse\n'
          '\\hostname\\CoD4 Track\\mapname\\mp_crash\\clients\\3\\g_humanplayers\\1\\sv_maxclients\\24\\protocol\\6',
        ),
      ]);
      net.udpServer('198.51.100.84', 28960)
        ..on(q3GetStatus, [statusNoHp])
        ..on(q3GetInfo, [infoWithHp]);

      final env = QueryEnv(catalog: catalog, net: net, clock: clock);
      final ticksAt = <int>[];
      final results = <LiveResult>[];
      final tracker = ServerTracker(
        Queries(env),
        cod4,
        '198.51.100.84',
        28960,
        onAnswer: (res, ok) {
          if (ok) {
            ticksAt.add(clock.nowMs());
            results.add(res);
          }
        },
      );
      await clock.run(() async {
        await tracker.start();
        await clock.delay(6500);
        tracker.stop();
      });

      expect(results.length, greaterThanOrEqualTo(2));
      expect(results.first.players.map((p) => p.kind).toList(), [
        PlayerKind.human,
        PlayerKind.human,
        PlayerKind.connecting,
      ]);
      expect(results.first.info?.players, 2);
      expect(results.first.info?.bots, 1);
      expect(results.first.info?.botsByServer, isTrue);
      expect(results[1].info?.bots, 1);
      expect(ticksAt[1] - ticksAt[0], greaterThanOrEqualTo(cod4TrackMinWaitMs));

      // connectingText subtracts bots when listed rows exclude bots, and keeps real connecting
      // counts when GoldSrc/Source A2S_PLAYER lists bots alongside humans (listed > claimed - bots).
      expect(connectingText(20, 8, 12, listedExcludesBots: true), '');
      expect(connectingText(20, 8, 10, listedExcludesBots: true), '2 more are connecting');
      expect(connectingText(20, 8, 12), '');
      expect(connectingText(20, 8, 20), '');
      expect(connectingText(20, 8, 18), '2 more are connecting');
      expect(connectingText(10, 8, 8), '2 more are connecting');
      expect(connectingText(12, 8, 12, playersExcludeBots: true), '');
      expect(connectingText(12, 8, 11, playersExcludeBots: true), '1 more is connecting');
      expect(connectingText(12, 8, 11, playersExcludeBots: true, listedExcludesBots: true), '1 more is connecting');
    });

    test('ServerTracker Q3 companion getinfo cache clears on missing g_humanplayers, TTL, now(), and roster mismatch', () async {
      final cod4 = catalog.byKey('callofduty4')!;
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 20);
      final env = QueryEnv(catalog: catalog, net: net, clock: clock);
      final tracker = ServerTracker(Queries(env), cod4, '198.51.100.85', 28960);

      LiveResult mkStatus(int count, {Map<String, String>? infoKv}) {
        final res = LiveResult()
          ..playersReceived = true
          ..q3InfoKv = infoKv
          ..players = [for (var i = 0; i < count; i++) PlayerInfo('P$i', i, '40')]
          ..info = ServerRecord(
            name: 'CoD4 Cache',
            game: cod4.name,
            players: count,
            max: 24,
            map: 'mp_crash',
            pingMs: 20,
            host: '198.51.100.85',
            port: 28960,
          );
        return res;
      }

      // Seed cache from companion getinfo with g_humanplayers=1, clients=3.
      final t1 = mkStatus(3, infoKv: {'clients': '3', 'g_humanplayers': '1', 'mapname': 'mp_crash'});
      tracker.applyQ3StatusInfo(t1, resolvedHost: '198.51.100.85', rulesRequested: true, atMs: 1000);
      expect(t1.info!.bots, 2);

      // Reused within TTL on matching roster.
      final t2 = mkStatus(3);
      tracker.applyQ3StatusInfo(t2, resolvedHost: '198.51.100.85', rulesRequested: false, atMs: 20000);
      expect(t2.info!.bots, 2);

      // Roster-size mismatch clears cache and schedules rate-limited companion requery.
      final t3 = mkStatus(5);
      tracker.last = t3;
      tracker.applyQ3StatusInfo(t3, resolvedHost: '198.51.100.85', rulesRequested: false, atMs: 21000);
      expect(t3.info!.bots, 0);
      expect(tracker.cod4RulesDue(1000, 21000), isTrue);

      // Re-seed then verify missing g_humanplayers in fresh infoKv clears cache immediately.
      final t4 = mkStatus(3, infoKv: {'clients': '3', 'g_humanplayers': '1', 'mapname': 'mp_crash'});
      tracker.applyQ3StatusInfo(t4, resolvedHost: '198.51.100.85', rulesRequested: true, atMs: 25000);
      expect(t4.info!.bots, 2);

      final t5 = mkStatus(3, infoKv: {'clients': '3', 'mapname': 'mp_crash'});
      tracker.applyQ3StatusInfo(t5, resolvedHost: '198.51.100.85', rulesRequested: true, atMs: 30000);
      expect(t5.info!.bots, 0);

      // Re-seed then verify 60 s TTL expiry clears cache.
      final t6 = mkStatus(3, infoKv: {'clients': '3', 'g_humanplayers': '1', 'mapname': 'mp_crash'});
      tracker.applyQ3StatusInfo(t6, resolvedHost: '198.51.100.85', rulesRequested: true, atMs: 40000);
      expect(t6.info!.bots, 2);

      final t7 = mkStatus(3);
      tracker.applyQ3StatusInfo(t7, resolvedHost: '198.51.100.85', rulesRequested: false, atMs: 40000 + ServerTracker.q3InfoTtlMs);
      expect(t7.info!.bots, 0);

      // Re-seed then verify now() resets cache.
      final t8 = mkStatus(3, infoKv: {'clients': '3', 'g_humanplayers': '1', 'mapname': 'mp_crash'});
      tracker.applyQ3StatusInfo(t8, resolvedHost: '198.51.100.85', rulesRequested: true, atMs: 110000);
      expect(t8.info!.bots, 2);

      tracker.now();
      final t9 = mkStatus(3);
      tracker.applyQ3StatusInfo(t9, resolvedHost: '198.51.100.85', rulesRequested: false, atMs: 111000);
      expect(t9.info!.bots, 0);
    });

    test('Quake 3 live companion getinfo derives g_humanplayers bots and rejects bogus inflated values', () async {
      final q3 = catalog.byKey('quake3')!;
      final q3Status16 = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\WarServeR CTF\\mapname\\q3ctf4\\sv_maxclients\\64\\g_gametype\\4\\bot_minplayers\\3\n'
          '${List.generate(16, (i) => '${10 + i} ${30 + i} "Player$i"').join('\n')}\n',
        ),
      ]);

      // Valid companion g_humanplayers=10 on 16 active players -> 6 fake-ping bots, 10 humans.
      final validInfo = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'infoResponse\n'
          '\\hostname\\WarServeR CTF\\mapname\\q3ctf4\\clients\\16\\g_humanplayers\\10\\sv_maxclients\\64\\protocol\\68',
        ),
      ]);
      final clock1 = FakeClock();
      final net1 = FakeNetwork(clock1, replyDelayMs: 20);
      net1.udpServer('150.136.62.83', 27960)
        ..on(q3GetStatus, [q3Status16])
        ..on(q3GetInfo, [validInfo]);
      final liveValid = await clock1.run(
        () => Queries(QueryEnv(catalog: catalog, net: net1, clock: clock1)).live(q3, '150.136.62.83', 27960),
      );
      expect(liveValid.info, isNotNull);
      expect(liveValid.info!.players, 16);
      expect(liveValid.info!.bots, 6);
      expect(liveValid.info!.botsByServer, isTrue);
      expect(serverOccupancy(liveValid.info!).humans, 10);
      expect(playersText(liveValid.info!), '10 (16) / 64');
      expect(liveValid.players.every((p) => p.kind == PlayerKind.human), isTrue);

      // Bogus inflated g_humanplayers=21 > 16 active players (e.g. 135.125.234.220:27960) is ignored cleanly.
      final bogusInfo = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'infoResponse\n'
          '\\hostname\\Inflated Q3\\mapname\\q3ctf4\\clients\\16\\g_humanplayers\\21\\sv_maxclients\\64\\protocol\\68',
        ),
      ]);
      final clock2 = FakeClock();
      final net2 = FakeNetwork(clock2, replyDelayMs: 20);
      net2.udpServer('135.125.234.220', 27960)
        ..on(q3GetStatus, [q3Status16])
        ..on(q3GetInfo, [bogusInfo]);
      final liveBogus = await clock2.run(
        () => Queries(QueryEnv(catalog: catalog, net: net2, clock: clock2)).live(q3, '135.125.234.220', 27960),
      );
      expect(liveBogus.info, isNotNull);
      expect(liveBogus.info!.players, 16);
      expect(liveBogus.info!.bots, 0);
      expect(liveBogus.info!.botsByServer, isFalse);
      expect(serverOccupancy(liveBogus.info!).humans, 16);
      expect(playersText(liveBogus.info!), '16 / 64');

      // Map mismatch, clients mismatch, malformed clients, and hp > nonBotRows preserve observed ping=0 bots only.
      final q3Mixed = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\Q3 Mixed\\mapname\\q3dm17\\sv_maxclients\\16\\g_gametype\\0\\bot_minplayers\\2\n'
          '10 0 "BotA"\n'
          '8 0 "BotB"\n'
          '12 40 "Human1"\n'
          '9 55 "Human2"\n',
        ),
      ]);
      for (final badInfo in [
        'infoResponse\n\\mapname\\q3dm6\\clients\\4\\g_humanplayers\\1\\protocol\\68',
        'infoResponse\n\\mapname\\q3dm17\\clients\\3\\g_humanplayers\\1\\protocol\\68',
        'infoResponse\n\\mapname\\q3dm17\\clients\\abc\\g_humanplayers\\1\\protocol\\68',
        'infoResponse\n\\mapname\\q3dm17\\clients\\4\\g_humanplayers\\3\\protocol\\68',
        'infoResponse\n\\mapname\\q3dm17\\clients\\4\\g_humanplayers\\-1\\protocol\\68',
      ]) {
        final ck = FakeClock();
        final nt = FakeNetwork(ck, replyDelayMs: 15);
        nt.udpServer('198.51.100.90', 27960)
          ..on(q3GetStatus, [q3Mixed])
          ..on(q3GetInfo, [Uint8List.fromList([...ff4, ...latin1.encode(badInfo)])]);
        final res = await ck.run(
          () => Queries(QueryEnv(catalog: catalog, net: nt, clock: ck)).live(q3, '198.51.100.90', 27960),
        );
        expect(res.info!.players, 4);
        expect(res.info!.bots, 2);
        expect(res.info!.botsByServer, isFalse);
      }

      // Clean Q3 server without bot cvars sends only getstatus (zero companion getinfo overhead).
      final q3NoBotCvars = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\Clean Q3 OSP\\mapname\\q3dm6\\sv_maxclients\\16\\g_gametype\\0\n'
          '12 40 "Human1"\n'
          '9 55 "Human2"\n',
        ),
      ]);
      final clockClean = FakeClock();
      final netClean = FakeNetwork(clockClean, replyDelayMs: 15);
      final cleanSrv = netClean.udpServer('198.51.100.94', 27960)
        ..on(q3GetStatus, [q3NoBotCvars])
        ..on(q3GetInfo, [validInfo]);
      final liveClean = await clockClean.run(
        () => Queries(QueryEnv(catalog: catalog, net: netClean, clock: clockClean)).live(q3, '198.51.100.94', 27960),
      );
      expect(liveClean.info!.players, 2);
      expect(liveClean.info!.bots, 0);
      expect(cleanSrv.requests(), ['ffffffff6765747374617475730a']);

      // Silent getinfo retains statusResponse, ping, and observed ping=0 bots.
      final clockSilent = FakeClock();
      final netSilent = FakeNetwork(clockSilent, replyDelayMs: 18);
      netSilent.udpServer('198.51.100.91', 27960).on(q3GetStatus, [q3Mixed]);
      final liveSilent = await clockSilent.run(
        () => Queries(QueryEnv(catalog: catalog, net: netSilent, clock: clockSilent)).live(q3, '198.51.100.91', 27960),
      );
      expect(liveSilent.info!.players, 4);
      expect(liveSilent.info!.bots, 2);
      expect(liveSilent.info!.pingMs, 18);

      // ServerTracker tracks Quake 3 companion getinfo cache, roster mismatch requery, and keeps 1 s poll cadence.
      final clockTrk = FakeClock();
      final netTrk = FakeNetwork(clockTrk, replyDelayMs: 20);
      netTrk.udpServer('198.51.100.92', 27960)
        ..on(q3GetStatus, [q3Status16])
        ..on(q3GetInfo, [validInfo]);
      final trkEnv = QueryEnv(catalog: catalog, net: netTrk, clock: clockTrk);
      final ticksAt = <int>[];
      final trkResults = <LiveResult>[];
      final tracker = ServerTracker(
        Queries(trkEnv),
        q3,
        '198.51.100.92',
        27960,
        onAnswer: (res, ok) {
          if (ok) {
            ticksAt.add(clockTrk.nowMs());
            trkResults.add(res);
          }
        },
      );
      await clockTrk.run(() async {
        await tracker.start();
        await clockTrk.delay(3500);
        tracker.stop();
      });
      expect(trkResults.length, greaterThanOrEqualTo(2));
      expect(trkResults.first.info!.bots, 6);
      expect(trkResults[1].info!.bots, 6);
      expect(ticksAt[1] - ticksAt[0], lessThan(cod4TrackMinWaitMs));

      // Roster change on Quake 3 clears cached bots and schedules rate-limited companion requery.
      final q3Tracker = ServerTracker(Queries(trkEnv), q3, '198.51.100.93', 27960);
      LiveResult mkQ3(int count, {Map<String, String>? infoKv}) => LiveResult()
        ..playersReceived = true
        ..q3InfoKv = infoKv
        ..players = [for (var i = 0; i < count; i++) PlayerInfo('P$i', i, '40')]
        ..info = ServerRecord(
          name: 'Q3 Track',
          game: q3.name,
          players: count,
          max: 32,
          map: 'q3ctf4',
          pingMs: 20,
          host: '198.51.100.93',
          port: 27960,
        );
      final qt1 = mkQ3(16, infoKv: {'clients': '16', 'g_humanplayers': '10', 'mapname': 'q3ctf4'});
      q3Tracker.applyQ3StatusInfo(qt1, resolvedHost: '198.51.100.93', rulesRequested: true, atMs: 1000);
      expect(qt1.info!.bots, 6);
      final qt2 = mkQ3(12);
      q3Tracker.last = qt2;
      q3Tracker.applyQ3StatusInfo(qt2, resolvedHost: '198.51.100.93', rulesRequested: false, atMs: 3000);
      expect(qt2.info!.bots, 0);
      expect(q3Tracker.cod4RulesDue(1000, 5999), isFalse);
      expect(q3Tracker.cod4RulesDue(1000, 6000), isTrue);

      // Bogus inflated hp=21 and hp > nonBotRows do not pollute tracker cache across subsequent ticks.
      final qtBogus = mkQ3(16, infoKv: {'clients': '16', 'g_humanplayers': '21', 'mapname': 'q3ctf4'});
      q3Tracker.applyQ3StatusInfo(qtBogus, resolvedHost: '198.51.100.93', rulesRequested: true, atMs: 7000);
      expect(qtBogus.info!.bots, 0);
      final qtAfterBogus = mkQ3(16);
      q3Tracker.applyQ3StatusInfo(qtAfterBogus, resolvedHost: '198.51.100.93', rulesRequested: false, atMs: 9000);
      expect(qtAfterBogus.info!.bots, 0);

      final qtOverNonBot = LiveResult()
        ..playersReceived = true
        ..q3InfoKv = {'clients': '4', 'g_humanplayers': '3', 'mapname': 'q3ctf4'}
        ..players = [
          const PlayerInfo('BotA', 10, '0', kind: PlayerKind.bot),
          const PlayerInfo('BotB', 8, '0', kind: PlayerKind.bot),
          const PlayerInfo('Human1', 12, '40'),
          const PlayerInfo('Human2', 9, '55'),
        ]
        ..info = ServerRecord(
          name: 'Q3 Track',
          game: q3.name,
          players: 4,
          bots: 2,
          max: 32,
          map: 'q3ctf4',
          pingMs: 20,
          host: '198.51.100.93',
          port: 27960,
        );
      q3Tracker.applyQ3StatusInfo(qtOverNonBot, resolvedHost: '198.51.100.93', rulesRequested: true, atMs: 12000);
      expect(qtOverNonBot.info!.bots, 2);
      final qtFourHumans = mkQ3(4);
      q3Tracker.applyQ3StatusInfo(qtFourHumans, resolvedHost: '198.51.100.93', rulesRequested: false, atMs: 14000);
      expect(qtFourHumans.info!.bots, 0);
    });
  });
}
