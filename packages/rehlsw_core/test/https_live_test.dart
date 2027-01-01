import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/teeworlds.dart' show teeExtToken, teeInfoExtRequest, teeInfoRequest;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

class _HttpsFakeNet implements Network {
  _HttpsFakeNet(this.urls);
  final Map<String, String> urls;
  int getCount = 0;

  @override
  Future<String?> resolve(String host, int timeoutMs) async => host;
  @override
  Future<UdpLink?> udp(String ip, int port, {int timeoutMs = 4000}) async => null;
  @override
  Future<BulkUdp?> bulkUdp() async => null;
  @override
  Future<TcpLink?> tcp(String ip, int port, int timeoutMs) async => null;
  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async => null;
  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    getCount++;
    final body = urls[url];
    if (body == null) return null;
    return HttpAnswer(200, Uint8List.fromList(utf8.encode(body)));
  }
}

class _FakeClock implements Clock {
  int ms = 10000;
  @override
  int nowMs() => ms;
  @override
  Future<void> delay(int ms) async => this.ms += ms;
}

void main() {
  final catalog = Catalog.build(DirCatalogFiles('../../data'));

  test('W3D Hub live fallback parses Renegade players, teams, and rules + caches per env', () async {
    final json = jsonEncode([
      {
        'game': 'ren',
        'channel': 'release',
        'address': '198.51.100.72',
        'port': 5001,
        'region': 'Europe',
        'status': {
          'name': 'RenCorner Marathon',
          'map': 'C&C_Islands_U1.mix',
          'maxplayers': 60,
          'numplayers': 2,
          'remaining': '15:30',
          'teams': [
            {'id': 0, 'name': 'Nod', 'score': 15265},
            {'id': 1, 'name': 'GDI', 'score': 14758},
          ],
          'players': [
            {'nick': 'Thor', 'team': 0, 'score': 1053, 'kills': 17, 'deaths': 5},
            {'nick': 'Daybreak', 'team': 1, 'score': 1133, 'kills': 0, 'deaths': 3},
          ],
        },
      },
    ]);
    final net = _HttpsFakeNet({w3dUrl: json});
    final clock = _FakeClock();
    final env = QueryEnv(catalog: catalog, net: net, clock: clock);
    final q = Queries(env);
    final ren = catalog.byKey('renegade')!;

    final live = await q.live(ren, '198.51.100.72', 5001, queryPort: 5001);
    expect(live.info, isNotNull);
    expect(live.info!.name, 'RenCorner Marathon');
    expect(live.info!.map, 'C&C_Islands_U1');
    expect(live.info!.players, 2);
    expect(live.info!.max, 60);
    expect(live.players.length, 2);
    expect(live.players[0].name, 'Thor');
    expect(live.players[0].team, 'Nod');
    expect(live.players[0].score, 1053);
    expect(live.players[0].deaths, 5);
    expect(live.players[1].team, 'GDI');
    expect(live.rule('team_nod_score'), '15265');
    expect(live.rule('team_gdi_score'), '14758');
    expect(live.rule('region'), 'Europe');

    // Second call within TTL uses cache instead of re-fetching HTTPS
    final p = await q.probeServer(ren, '198.51.100.72', 5001, queryPort: 5001);
    expect(p?.name, 'RenCorner Marathon');
    expect(net.getCount, 1);
  });

  test('Plutonium master keeps JSON rows when UDP does not answer and live fallback reads players', () async {
    final json = jsonEncode([
      {
        'ip': '198.51.100.187',
        'port': 21890,
        'game': 't6mp',
        'hostname': '^5Tony ^3Pack^7',
        'map': 'mp_nuketown_2020',
        'gametype': 'tdm',
        'players': [
          {'username': '^1Alice', 'id': 1, 'ping': 42},
        ],
        'maxplayers': 18,
        'hardcore': false,
        'password': false,
        'bots': 2,
        'voice': 1,
        'revision': 5354,
        'codInfo': r'\mod\mods/TonyPack\rounds\0',
      },
    ]);
    final net = _HttpsFakeNet({plutoniumUrl: json});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final bo2 = catalog.byKey('callofduty_bo2')!;

    final mr = await plutoniumMaster(env, bo2, 'plutonium:t6mp');
    expect(mr.rows.length, 1);
    expect(mr.rows.first.name, 'Tony Pack');
    expect(mr.rows.first.players, 3);
    expect(mr.rows.first.bots, 2);
    expect(mr.rows.first.botsByServer, isTrue);
    expect(mr.rows.first.version, 'r5354');

    final live = await Queries(env).live(bo2, '198.51.100.187', 21890);
    expect(live.info?.name, 'Tony Pack');
    expect(live.players.length, 1);
    expect(live.players.first.name, 'Alice');
    expect(live.players.first.ping, '42');
    expect(live.rule('mod'), 'mods/TonyPack');
  });

  test('CryMP and OpenRA live fallbacks return info, players, and rules', () async {
    final cryJson = jsonEncode([
      {
        'ip': '198.51.100.242',
        'port': 11511,
        'name': 'CryMP Mesa',
        'mapnm': 'Mesa',
        'rules': 'PowerStruggle',
        'numpl': 1,
        'maxpl': 64,
        'ver': 6156,
        'timel': '37:10',
        'pass': '0',
        'players': [
          {'name': 'Bogi', 'kills': 11, 'deaths': 9, 'team': 2},
        ],
      },
    ]);
    final oraJson = jsonEncode([
      {
        'name': 'EU Zero-Lag',
        'address': '198.51.100.13:1234',
        'state': 2,
        'mods': 'ra@release-20250330',
        'map': 'c4c578cea5e8f36c',
        'players': 3,
        'maxplayers': 8,
        'bots': '1',
        'spectators': 2,
        'protected': 'false',
        'location': 'Germany',
      },
    ]);
    final net = _HttpsFakeNet({crympUrl: cryJson, openRaUrl: oraJson});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final q = Queries(env);

    final cry = await q.live(catalog.byKey('crysis')!, '198.51.100.242', 11511);
    expect(cry.info?.name, 'CryMP Mesa');
    expect(cry.players.length, 1);
    expect(cry.players.first.team, 'US');
    expect(cry.rule('timeleft'), '37:10');

    final ora = await q.live(catalog.byKey('openra_ra')!, '198.51.100.13', 1234);
    expect(ora.info?.name, 'EU Zero-Lag');
    expect(ora.info?.players, 3);
    expect(ora.info?.mode, 'Playing');
    expect(ora.rule('location'), 'Germany');
  });

  test('Catalog check: flatout2 has GS1 key and ravenshield has no keyless gs1 master', () {
    final fo2 = catalog.byKey('flatout2')!;
    expect(fo2.onlineSource, 'gs1:flatout2pc:GtGLyx');
    final rvs = catalog.byKey('ravenshield')!;
    expect(rvs.onlineSource, isEmpty);
  });

  test('Soldat HTTPS master & live parser', () async {
    const soldatUrl = 'https://api.soldat.pl/v0/servers';
    final soldatJson = jsonEncode({
      'Servers': [
        {
          'IP': '198.51.100.12',
          'Port': 23073,
          'Name': 'EU CTF Classic',
          'CurrentMap': 'ctf_Ash',
          'GameStyle': 'CTF',
          'NumPlayers': 6,
          'NumBots': 2,
          'MaxPlayers': 12,
          'Private': false,
          'Version': '1.7.1',
          'Country': 'DE',
          'Realistic': false,
          'Survival': false,
          'Advance': false,
          'BonusFreq': 2,
          'Respawn': 180,
          'OS': 'Linux',
        },
      ],
    });
    final net = _HttpsFakeNet({soldatUrl: soldatJson});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final q = Queries(env);

    final list = parseSoldat(soldatJson, catalog.byKey('soldat')!.name);
    expect(list.length, 1);
    expect(list.first.name, 'EU CTF Classic');
    expect(list.first.map, 'ctf_Ash');
    expect(list.first.mode, 'CTF');
    expect(list.first.bots, 2);

    final live = await q.live(catalog.byKey('soldat')!, '198.51.100.12', 23073);
    expect(live.info?.name, 'EU CTF Classic');
    expect(live.info?.version, '1.7.1');
    expect(live.rule('country'), 'DE');
  });

  test('QuakeOne raw master list parser', () {
    const raw = '# comment\n198.51.100.12:26000 EU Quake\n203.0.113.59:26001\nquakeserver.example.org:26001\nbadline\n';
    final eps = parseQuakeOne(raw);
    expect(eps.length, 2);
    expect(eps[0].$1.host, '198.51.100.12');
    expect(eps[0].$1.port, 26000);
    expect(eps[0].$2, 'EU Quake');
    expect(eps[1].$1.host, '203.0.113.59');
    expect(eps[1].$1.port, 26001);
  });

  test('ServerFilter supports -exclude, @player/player:, and noBots', () {
    final r1 = ServerRow(
      name: 'EU Dust2 Fun',
      game: 'Counter-Strike',
      players: '8 (10) / 16',
      map: 'de_dust2',
      latency: '25',
      bots: 2,
      playerNames: const ['PlayerOne', 'BotAlpha'],
    );
    final r2 = ServerRow(
      name: 'DE Classic 24/7',
      game: 'Counter-Strike',
      players: '12 / 16',
      map: 'de_inferno',
      latency: '20',
      bots: 0,
      playerNames: const ['Hans', 'Fritz'],
    );

    final fExcludeName = ServerFilter()..name = 'eu -24/7';
    expect(fExcludeName.match(r1, catalog), isTrue);
    expect(fExcludeName.match(r2, catalog), isFalse);

    final fExcludeMap = ServerFilter()..map = '-dust2';
    expect(fExcludeMap.match(r1, catalog), isFalse);
    expect(fExcludeMap.match(r2, catalog), isTrue);

    final fAtPlayer = ServerFilter()..name = '@playerone';
    expect(fAtPlayer.match(r1, catalog), isTrue);
    expect(fAtPlayer.match(r2, catalog), isFalse);

    final fPlayerPrefix = ServerFilter()..name = 'player:fritz';
    expect(fPlayerPrefix.match(r1, catalog), isFalse);
    expect(fPlayerPrefix.match(r2, catalog), isTrue);

    final fNoBots = ServerFilter()..noBots = true;
    expect(fNoBots.match(r1, catalog), isFalse);
    expect(fNoBots.match(r2, catalog), isTrue);
  });

  test('SWAT 4 Stats HTTPS master & live parser', () async {
    const swatUrl = 'https://swat4stats.com/api/servers/';
    final swatJson = jsonEncode([
      {
        'ip': '203.0.113.78',
        'port': 11481,
        'country': 'de',
        'country_human': 'Germany',
        'hostname': '[c=0099ff]DSK Deutschland 2',
        'name_clean': 'DSK Deutschland 2',
        'status': {
          'hostname_clean': 'DSK Deutschland 2',
          'port': 11481,
          'passworded': false,
          'gamename': 'SWAT 4X',
          'gamever': '1.0',
          'gametype': 'CO-OP',
          'mapname': '-EXP- Drug Lab',
          'player_num': 4,
          'player_max': 10,
          'round_num': 2,
          'round_max': 5,
        },
      },
    ]);
    final net = _HttpsFakeNet({swatUrl: swatJson});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final q = Queries(env);

    final list = parseSwat4(swatJson, catalog.byKey('swat4')!.name);
    expect(list.length, 1);
    expect(list.first.name, 'DSK Deutschland 2');
    expect(list.first.map, '-EXP- Drug Lab');
    expect(list.first.mode, 'CO-OP');
    expect(list.first.players, 4);
    expect(list.first.version, 'SWAT 4X 1.0');
    expect(list.first.queryPort, 11482);

    final live = await q.live(catalog.byKey('swat4')!, '203.0.113.78', 11481);
    expect(live.info?.name, 'DSK Deutschland 2');
    expect(live.rule('country'), 'Germany');
    expect(live.rule('round'), '2/5');
  });

  test('bflist.io HTTPS master pagination, bot count & live detail fallback', () async {
    const p1Url = 'https://api.bflist.io/v2/bf2/servers?perPage=100';
    const p2Url = 'https://api.bflist.io/v2/bf2/servers?perPage=100&cursor=cur-1&after=203.0.113.26%3A16567';
    final p1Json = jsonEncode({
      'servers': [
        {
          'ip': '203.0.113.26',
          'port': 16567,
          'queryPort': 29900,
          'name': 'Karkand Infantry',
          'numPlayers': 12,
          'maxPlayers': 64,
          'mapName': 'Strike At Karkand',
          'password': false,
          'gameType': 'gpm_cq',
          'gameVersion': '1.5.3153-802.0',
          'players': [
            {'name': 'Alpha', 'tag': 'CLAN', 'score': 42, 'ping': 31, 'teamLabel': 'US', 'aibot': false},
            {'name': 'BotOne', 'tag': '', 'score': 10, 'ping': 0, 'teamLabel': 'MEC', 'aibot': true},
          ],
        },
      ],
      'cursor': 'cur-1',
      'hasMore': true,
    });
    final p2Json = jsonEncode({
      'servers': [
        {
          'ip': '203.0.113.138',
          'port': 16587,
          'queryPort': 29910,
          'name': 'Coop Page Two',
          'numPlayers': 2,
          'maxPlayers': 32,
          'mapName': 'Wake Island 2007',
          'password': true,
          'gameType': 'gpm_coop',
          'gameVersion': '1.5.3153-802.0',
          'gameVariant': 'bf2',
          'ranked': true,
          'players': [
            {'name': 'PlayerTwo', 'tag': '', 'score': 99, 'ping': 25, 'teamLabel': 'US', 'aibot': false},
            {'name': 'Kylmamaa', 'tag': 'BOT - M.', 'score': 5, 'ping': 0, 'teamLabel': 'PLA', 'aibot': false},
          ],
        },
      ],
      'cursor': 'cur-2',
      'hasMore': false,
    });
    final bf2 = catalog.byKey('battlefield2')!;
    final net = _HttpsFakeNet({p1Url: p1Json, p2Url: p2Json});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final res = await bflistMaster(env, bf2, 'bflist:bf2');
    expect(res.rows.length, 2);
    expect(res.rows[0].name, 'Karkand Infantry');
    expect(res.rows[0].mode, 'Conquest');
    expect(res.rows[0].bots, 1);
    expect(res.rows[1].name, 'Coop Page Two');
    expect(res.rows[1].mode, 'Co-op');
    expect(res.rows[1].bots, 1);
    expect(res.rows[1].password, isTrue);

    final q = Queries(env);
    final live = await q.live(bf2, '203.0.113.138', 16587);
    expect(live.info?.name, 'Coop Page Two');
    expect(live.players.length, 2);
    expect(live.players.first.name, 'PlayerTwo');
    expect(live.players.first.team, 'US');
    expect(live.rule('ranked'), 'true');
  });

  test('Plutonium comma-separated slugs fetch multiplayer and zombies in one HTTP call', () async {
    final json = jsonEncode([
      {
        'ip': '198.51.100.187',
        'port': 21890,
        'game': 't6mp',
        'hostname': 'BO2 MP Server',
        'map': 'mp_nuketown_2020',
        'gametype': 'tdm',
        'players': [{'username': 'P1', 'id': 1, 'ping': 30}],
        'maxplayers': 18,
      },
      {
        'ip': '198.51.100.188',
        'port': 21891,
        'game': 't6zm',
        'hostname': 'BO2 Zombies Server',
        'map': 'zm_transit',
        'gametype': 'zclassic',
        'players': [{'username': 'Z1', 'id': 1, 'ping': 25}],
        'maxplayers': 8,
      },
      {
        'ip': '198.51.100.189',
        'port': 21892,
        'game': 't4mp',
        'hostname': 'WaW Server',
        'map': 'mp_castle',
        'gametype': 'tdm',
        'players': <Object?>[],
        'maxplayers': 24,
      },
    ]);
    final net = _HttpsFakeNet({plutoniumUrl: json});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final bo2 = catalog.byKey('callofduty_bo2')!;
    expect(bo2.onlineSource, 'plutonium:t6mp,t6zm');
    expect(catalog.byKey('callofduty_bo')!.onlineSource, 'plutonium:t5mp,t5sp');
    expect(catalog.byKey('callofduty_waw')!.onlineSource, 'plutonium:t4mp,t4sp');

    final mr = await plutoniumMaster(env, bo2, bo2.onlineSource);
    expect(net.getCount, 1);
    expect(mr.rows.map((r) => r.name).toSet(), {'BO2 MP Server', 'BO2 Zombies Server'});
  });

  test('DDNet master preserves JSON 40/64 player counts when UDP gie3 reply truncates to 15/16', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 25);
    final ddnetJson = jsonEncode({
      'servers': [
        {
          'addresses': ['tw-0.6+udp://9.9.9.77:8303'],
          'info': {
            'name': 'DDNet GER 64',
            'map': {'name': 'Kobra 4'},
            'game_type': 'DDraceNetwork',
            'version': '0.6.4, 18.5',
            'max_clients': 64,
            'max_players': 64,
            'passworded': false,
            'clients': [for (var i = 0; i < 40; i++) {'name': 'Tee$i', 'score': 10, 'is_player': true}],
          },
        },
      ],
    });
    net.web[ddnetUrl] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(ddnetJson)));
    // Vanilla Teeworlds gie3 UDP reply caps players/max at 15/16 (token = 42 = 0x2A).
    final gie3Reply = Uint8List.fromList([
      0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
      ...latin1.encode('inf342\x000.6.4\x00DDNet GER 64\x00Kobra 4\x00DDraceNetwork\x000\x0015\x0016\x0015\x0016\x00'),
    ]);
    net.udpServer('9.9.9.77', 8303).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF], [gie3Reply]);

    final env = QueryEnv(catalog: catalog, net: net, clock: clock);
    final tw = catalog.byKey('teeworlds')!;
    final streamed = <ServerRecord>[];
    final res = await clock.run(() => ddnetMaster(env, tw, tw.onlineSource, MasterRun(found: streamed.add)));
    expect(res.rows, hasLength(1));
    expect(res.rows.first.players, 40);
    expect(res.rows.first.max, 64);
    expect(res.rows.first.pingMs, greaterThan(0));
    expect(streamed.single.players, 40);
    expect(streamed.single.max, 64);
  });

  test('Space Station 14 Hub HTTPS master parser, URI validation, and join handling', () async {
    final ss14Json = jsonEncode([
      {
        'address': 'ss14://203.0.113.85:1212',
        'statusData': {
          'name': 'WizDen Lizard',
          'map': 'Saltern',
          'preset': 'Secret',
          'players': 42,
          'soft_max_players': 80,
          'run_level': 1,
          'round_start_time': '2026-12-27T20:00:00Z',
          'queue': 3,
          'round_id': 12345,
          'panic_bunker': false,
          'tags': ['lang:en', 'region:eu_w', 'rp:low'],
        },
      },
      {
        'address': 'ss14s://game1.station14.ru/elysium/server',
        'statusData': {
          'name': 'Elysium Station',
          'map': 'Box',
          'preset': 'Extended',
          'players': 15,
          'soft_max_players': 100,
          'tags': ['lang:ru', 'region:eu_e'],
        },
      },
      // Unsafe or private addresses must be ignored
      {
        'address': 'ss14://127.0.0.1:1212',
        'statusData': {'name': 'Localhost', 'players': 1, 'soft_max_players': 10},
      },
      {
        'address': 'https://evil.example/launch',
        'statusData': {'name': 'Bad Scheme', 'players': 1, 'soft_max_players': 10},
      },
    ]);
    final net = _HttpsFakeNet({ss14Url: ss14Json});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final ss14 = catalog.byKey('ss14')!;
    expect(ss14.onlineSource, 'ss14:https://hub.spacestation14.com/api/servers');

    final mr = await ss14Master(env, ss14, ss14.onlineSource);
    expect(mr.rows, hasLength(2));
    expect(mr.rows[0].name, 'WizDen Lizard');
    expect(mr.rows[0].players, 42);
    expect(mr.rows[0].max, 80);
    expect(mr.rows[0].map, 'Saltern');
    expect(mr.rows[0].mode, 'Secret');
    expect(mr.rows[0].region, 'EU West');
    expect(mr.rows[0].queue, 3);
    expect(mr.rows[0].invite, 'ss14://203.0.113.85:1212');
    expect(mr.rows[0].host, isEmpty);
    expect(mr.rows[1].invite, 'ss14s://game1.station14.ru/elysium/server');
    expect(mr.rows[1].region, 'EU East');

    expect(validSs14JoinUrl('ss14://203.0.113.85:1212'), isTrue);
    expect(validSs14JoinUrl('ss14s://game1.station14.ru/elysium/server'), isTrue);
    expect(validSs14JoinUrl('ss14://localhost:1212'), isFalse);
    expect(validSs14JoinUrl('ss14://host/../bad'), isFalse);
    expect(validSs14JoinUrl('ss14://host?q=1'), isFalse);
    expect(validSs14JoinUrl('http://203.0.113.85:1212'), isFalse);
    expect(gameUrl(ss14.joinArgs, '203.0.113.85', 1212), 'ss14://203.0.113.85:1212');

    // Live fallback lookup by host:port, normalized ss14:// URI, and path-based ss14s:// URI.
    final q = Queries(env);
    final liveIp = await q.live(ss14, '203.0.113.85', 1212);
    expect(liveIp.info?.name, 'WizDen Lizard');
    expect(liveIp.info?.players, 42);
    expect(liveIp.info?.map, 'Saltern');
    expect(liveIp.rule('preset'), 'Secret');
    expect(liveIp.rule('run_level'), '1');
    expect(liveIp.rule('round_id'), '12345');
    expect(liveIp.rule('soft_max_players'), '80');
    expect(liveIp.rule('round_start_time'), '2026-12-27T20:00:00Z');
    expect(liveIp.rule('tags'), 'lang:en, region:eu_w, rp:low');
    expect(liveIp.rule('address'), 'ss14://203.0.113.85:1212');
    expect(liveIp.rule('region'), 'EU West');
    expect(liveIp.rule('queue'), '3');

    // Verify [master] summary logs answered=2 (not answered=0) for HTTPS-only SS14.
    final logs = <String>[];
    final prevSink = DebugLog.sink;
    DebugLog.sink = (tag, msg) => logs.add('[$tag] $msg');
    try {
      final res = await InternetLists(env).list(ss14, runFollowUps: false);
      expect(res.rows, hasLength(2));
      expect(logs.any((l) => l.contains('[master] summary game=ss14') && l.contains('answered=2 kept=2')), isTrue);
    } finally {
      DebugLog.sink = prevSink;
    }

    final liveUri = await httpsLiveFallback(env, ss14, 'ss14://203.0.113.85:1212/', '203.0.113.85', 0);
    expect(liveUri?.info?.name, 'WizDen Lizard');

    final livePath = await httpsLiveFallback(env, ss14, 'ss14s://game1.station14.ru/elysium/server', '', 0);
    expect(livePath?.info?.name, 'Elysium Station');
    expect(livePath?.info?.players, 15);

    // Non-matching path on the same host returns null.
    final missPath = await httpsLiveFallback(env, ss14, 'ss14s://game1.station14.ru/other/server', '', 0);
    expect(missPath, isNull);

    // Quick refresh snapshot returns matching SS14 records.
    final snap = await httpsRequerySnapshot(env, ss14, const [
      Endpoint('203.0.113.85', 1212),
      Endpoint('ss14s://game1.station14.ru/elysium/server', 0),
    ]);
    expect(snap, isNotNull);
    expect(snap!.map((r) => r.name).toList(), ['WizDen Lizard', 'Elysium Station']);
  });

  test('Luanti HTTPS master parser, live detail players, and join arguments', () async {
    final ltJson = jsonEncode({
      'list': [
        {
          'address': 'your-land.de',
          'port': 30000,
          'name': 'Your Land',
          'clients': 2,
          'clients_max': 52,
          'clients_list': ['Alice', 'Bob'],
          'gameid': 'minetest',
          'mapgen': 'valleys',
          'version': '5.18.1',
          'password': true,
          'pvp': true,
          'creative': false,
          'geo_continent': 'EU',
          'description': 'Survival server',
        },
        {
          'address': '203.0.113.45',
          'port': 40001,
          'name': 'FFA Groundwars',
          'clients': 18,
          'clients_max': 70,
          'gameid': 'jma-capturetheflag',
          'version': '5.18.0',
          'password': false,
        },
        {
          'address': '192.168.1.5',
          'port': 30000,
          'name': 'Private LAN',
          'clients': 1,
          'clients_max': 10,
        },
      ],
    });
    final net = _HttpsFakeNet({luantiUrl: ltJson});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final lt = catalog.byKey('luanti')!;
    expect(lt.onlineSource, 'luanti:https://servers.luanti.org/list');

    final mr = await luantiMaster(env, lt, lt.onlineSource);
    expect(mr.rows, hasLength(2));
    expect(mr.rows[0].host, 'your-land.de');
    expect(mr.rows[0].port, 30000);
    expect(mr.rows[0].name, 'Your Land');
    expect(mr.rows[0].players, 2);
    expect(mr.rows[0].max, 52);
    expect(mr.rows[0].mode, isEmpty);
    expect(mr.rows[0].map, 'valleys');
    expect(mr.rows[0].password, isTrue);
    expect(mr.rows[1].host, '203.0.113.45');
    expect(mr.rows[1].mode, 'jma-capturetheflag');

    final live = await Queries(env).live(lt, 'your-land.de', 30000);
    expect(live.info?.name, 'Your Land');
    expect(live.info?.mode, isEmpty);
    expect(live.players.map((p) => p.name).toList(), ['Alice', 'Bob']);
    expect(live.rule('gameid'), 'minetest');
    expect(live.rule('continent'), 'EU');

    final tpls = JoinTemplates(catalog);
    expect(
      joinArgsFor(tpls, lt, 'your-land.de', 30000),
      ['--address', 'your-land.de', '--port', '30000', '--go'],
    );
    expect(
      joinArgsFor(tpls, lt, 'your-land.de', 30000, password: 'secret'),
      ['--password', 'secret', '--address', 'your-land.de', '--port', '30000', '--go'],
    );
  });

  test('parseOpenMp strips SA-MP color tags and recovers CP1251-in-Latin1, parseSoldat populates anticheat, parseCrymp populates mode, parseDdnet blanks digit modes', () {
    final omp = parseOpenMp(
      jsonEncode([
        {
          'core': {
            'ip': '198.51.100.10:7777',
            'hn': '{d6410f}Lumo {faf4f2}\u00D1\u00E5\u00F0\u00E2\u00E5\u00F0 01',
            'gm': '{FF0000}Roleplay',
            'la': 'Russian',
            'pc': 12,
            'pm': 100,
            'pa': false,
            'vn': 'open.mp 1.4',
          },
        },
      ]),
      'SA-MP',
    );
    expect(omp, hasLength(1));
    expect(omp.single.name, 'Lumo \u0421\u0435\u0440\u0432\u0435\u0440 01');
    expect(omp.single.mode, 'Roleplay');
    expect(omp.single.map, isEmpty);

    final ompWithMap = parseOpenMp(
      jsonEncode([
        {
          'core': {
            'ip': '198.51.100.11:7777',
            'hn': 'San Andreas Server',
            'gm': 'Freeroam',
            'la': 'EN',
            'pc': 4,
            'pm': 50,
            'pa': false,
            'vn': 'open.mp 1.4',
          },
          'ru': {'mapname': 'San Andreas'},
        },
        {
          'core': {
            'ip': '198.51.100.13:7777',
            'hn': 'Fallback Map Server',
            'gm': 'Freeroam',
            'mapname': 'Los Santos',
            'pc': 2,
            'pm': 32,
            'pa': false,
            'vn': 'open.mp 1.4',
          },
          'ru': {'mapname': ''},
        },
        {
          'core': {
            'ip': '198.51.100.14:7777',
            'hn': 'Item Map Server',
            'gm': 'Freeroam',
            'mapname': '{FFFFFF}',
            'pc': 2,
            'pm': 32,
            'pa': false,
            'vn': 'open.mp 1.4',
          },
          'ru': {'mapname': '   '},
          'mapname': 'Las Venturas',
        },
      ]),
      'SA-MP',
    );
    expect(ompWithMap[0].map, 'San Andreas');
    expect(ompWithMap[1].map, 'Los Santos');
    expect(ompWithMap[2].map, 'Las Venturas');

    final soldatRows = parseSoldat(
      jsonEncode({
        'Servers': [
          {
            'IP': '198.51.100.12',
            'Port': 23073,
            'Name': 'Soldat AC',
            'NumPlayers': 4,
            'MaxPlayers': 12,
            'NumBots': 0,
            'CurrentMap': 'ctf_Ash',
            'GameStyle': 'CTF',
            'Private': false,
            'Version': '1.7.1',
            'AC': true,
          },
        ],
      }),
      'Soldat',
    );
    expect(soldatRows, hasLength(1));
    expect(soldatRows.single.raw?['anticheat'], 'true');
    expect(antiCheatOf(catalog.byKey('soldat'), info: soldatRows.single), 'Yes');

    final cryRows = parseCrymp(
      jsonEncode([
        {
          'ip': '198.51.100.242',
          'port': 11511,
          'name': 'CryMP Mesa',
          'mapnm': 'Mesa',
          'rules': 'PowerStruggle',
          'numpl': 1,
          'maxpl': 64,
          'ver': 6156,
        },
      ]),
      'Crysis',
    );
    expect(cryRows.single.mode, 'PowerStruggle');

    final ddRows = parseDdnet(
      jsonEncode({
        'servers': [
          {
            'addresses': ['tw-0.6+udp://198.51.100.20:8303'],
            'info': {'name': 'DD', 'game_type': '2026', 'max_clients': 64, 'clients': <Object?>[]},
          },
        ],
      }),
      'Teeworlds',
    );
    expect(ddRows.single.row.mode, isEmpty);
  });

  test('OpenRCT2 HTTPS master parser, format stripping, live detail, and join arguments', () async {
    final rctJson = jsonEncode({
      'servers': [
        {
          'ip': {'v4': ['203.0.113.122'], 'v6': <String>[]},
          'port': 11756,
          'version': '0.5.8-0',
          'requiresPassword': true,
          'players': 4,
          'maxPlayers': 50,
          'name': '{YELLOW}[DKMP] {BABYBLUE}Deurklink {TOPAZ}Free-For-All',
          'description': '{YELLOW}Welcome!',
          'provider': {'name': 'DKMP', 'website': 'https://dkmp.wtf'},
          'gameInfo': {
            'mapSize': {'x': 118, 'y': 118},
            'guests': 3581,
            'parkValue': 10210510,
            'cash': 0,
          },
        },
        {
          'ip': {'v4': ['10.0.0.5'], 'v6': <String>[]},
          'port': 11753,
          'version': '0.5.8-0',
          'requiresPassword': false,
          'players': 0,
          'maxPlayers': 8,
          'name': 'LAN Park',
        },
      ],
    });
    final net = _HttpsFakeNet({openRct2Url: rctJson});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final rct = catalog.byKey('openrct2')!;
    expect(rct.onlineSource, 'openrct2:https://servers.openrct2.io/');

    final mr = await openRct2Master(env, rct, rct.onlineSource);
    expect(mr.rows, hasLength(1));
    expect(mr.rows.first.host, '203.0.113.122');
    expect(mr.rows.first.port, 11756);
    expect(mr.rows.first.name, '[DKMP] Deurklink Free-For-All');
    expect(mr.rows.first.players, 4);
    expect(mr.rows.first.max, 50);
    expect(mr.rows.first.map, '118x118');
    expect(mr.rows.first.password, isTrue);
    expect(mr.rows.first.version, '0.5.8-0');

    final live = await Queries(env).live(rct, '203.0.113.122', 11756);
    expect(live.info?.name, '[DKMP] Deurklink Free-For-All');
    expect(live.rule('guests'), '3581');
    expect(live.rule('provider'), 'DKMP');

    final tpls = JoinTemplates(catalog);
    expect(
      joinArgsFor(tpls, rct, '203.0.113.122', 11756),
      ['join', '203.0.113.122', '--port', '11756'],
    );
    expect(
      joinArgsFor(tpls, rct, '203.0.113.122', 11756, password: 'park'),
      ['join', '203.0.113.122', '--port', '11756', '--password', 'park'],
    );
  });

  test('OpenRA Combined Arms and OpenHV catalog definitions reuse openra master', () {
    final ca = catalog.byKey('openra_ca')!;
    expect(ca.onlineSource, 'openra:ca');
    expect(ca.joinArgs, ['Launch.Connect=<ADDRPORT>']);
    final hv = catalog.byKey('openra_hv')!;
    expect(hv.onlineSource, 'openra:hv');
    expect(hv.joinArgs, ['Launch.Connect=<ADDRPORT>']);
  });

  test('httpsLiveFallback indexes cached response once and serves multiple servers from one fetch', () async {
    final json = jsonEncode([
      {
        'ip': '198.51.100.187',
        'port': 21890,
        'game': 't6mp',
        'hostname': 'Server One',
        'map': 'mp_nuketown_2020',
        'gametype': 'tdm',
        'players': [{'username': 'Alice', 'id': 1, 'ping': 30}],
        'maxplayers': 18,
      },
      {
        'ip': '198.51.100.188',
        'port': 21891,
        'game': 't6mp',
        'hostname': 'Server Two',
        'map': 'mp_hijacked',
        'gametype': 'dom',
        'players': [{'username': 'Bob', 'id': 2, 'ping': 45}],
        'maxplayers': 18,
      },
    ]);
    final net = _HttpsFakeNet({plutoniumUrl: json});
    final env = QueryEnv(catalog: catalog, net: net, clock: _FakeClock());
    final bo2 = catalog.byKey('callofduty_bo2')!;

    final first = await httpsLiveFallback(env, bo2, '198.51.100.187', '198.51.100.187', 21890);
    final second = await httpsLiveFallback(env, bo2, '198.51.100.188', '198.51.100.188', 21891);
    final miss = await httpsLiveFallback(env, bo2, '198.51.100.199', '198.51.100.199', 21899);
    expect(net.getCount, 1);
    expect(first?.info?.name, 'Server One');
    expect(second?.info?.name, 'Server Two');
    expect(miss, isNull);
  });

  test('Teeworlds live uses DDNet extended iext/iex+ for >16 slots and falls back to legacy inf3', () async {
    final tw = catalog.byKey('teeworlds')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 20);

    Uint8List extPkt(String head, List<String> fields) => Uint8List.fromList([
      ...List<int>.filled(10, 0xFF),
      ...latin1.encode(head),
      for (final f in fields) ...[...utf8.encode(f), 0],
    ]);

    final iext = extPkt('iext', [
      '$teeExtToken',
      '0.6, 20.4',
      'DDNet GER - Novice',
      'Linear',
      '-282168629',
      '187165',
      'DDraceNetwork',
      '0',
      '20',
      '127',
      '20',
      '127',
      '',
      for (var i = 0; i < 12; i++) ...['Player$i', '', '276', '10', '1', ''],
    ]);
    final iexMore = extPkt('iex+', [
      '$teeExtToken',
      '1',
      '',
      for (var i = 12; i < 20; i++) ...['Player$i', '', '276', '12', '1', ''],
    ]);
    net.udpServer('203.0.113.22', 8322).on(teeInfoExtRequest, [iext, iexMore]);

    final env = QueryEnv(catalog: catalog, net: net, clock: clock);
    final ddLive = await clock.run(() => Queries(env).live(tw, '203.0.113.22', 8322));
    expect(ddLive.info?.name, 'DDNet GER - Novice');
    expect(ddLive.info?.players, 20);
    expect(ddLive.info?.max, 127);
    expect(ddLive.players, hasLength(20));
    expect(ddLive.players.last.name, 'Player19');
    expect(ddLive.playersReceived, isTrue);
    expect(ddLive.playersTruncated, isFalse);

    // Dropped iex+ continuation marks playersTruncated when fewer than declared players arrive.
    net.udpServer('203.0.113.26', 8322).on(teeInfoExtRequest, [iext]);
    final ddTrunc = await clock.run(() => Queries(env).live(tw, '203.0.113.26', 8322));
    expect(ddTrunc.info?.players, 20);
    expect(ddTrunc.players, hasLength(12));
    expect(ddTrunc.playersReceived, isTrue);
    expect(ddTrunc.playersTruncated, isTrue);

    // Vanilla 0.6 server or mock that only replies to legacy gie3 falls back cleanly.
    final inf3 = extPkt('inf3', [
      '42',
      '0.6.4',
      'Vanilla TW',
      'dm1',
      'DM',
      '0',
      '2',
      '16',
      '2',
      '16',
      'Alice',
      '',
      '0',
      '5',
      '1',
      'Bob',
      '',
      '0',
      '3',
      '0',
    ]);
    net.udpServer('203.0.113.23', 8303).on(teeInfoRequest, [inf3]);
    final vanillaLive = await clock.run(() => Queries(env).live(tw, '203.0.113.23', 8303));
    expect(vanillaLive.info?.name, 'Vanilla TW');
    expect(vanillaLive.info?.players, 2);
    expect(vanillaLive.info?.max, 16);
    expect(vanillaLive.players.map((p) => p.name).toList(), ['Alice', 'Bob']);
    expect(vanillaLive.playersTruncated, isFalse);

    // Capped inf3 declaring more clients than listed sets playersTruncated.
    final inf3Trunc = extPkt('inf3', [
      '42',
      '0.6.4',
      'Vanilla Capped',
      'dm1',
      'DM',
      '0',
      '20',
      '32',
      '20',
      '32',
      'Alice',
      '',
      '0',
      '5',
      '1',
      'Bob',
      '',
      '0',
      '3',
      '0',
    ]);
    net.udpServer('203.0.113.27', 8303).on(teeInfoRequest, [inf3Trunc]);
    final vanillaTrunc = await clock.run(() => Queries(env).live(tw, '203.0.113.27', 8303));
    expect(vanillaTrunc.players, hasLength(2));
    expect(vanillaTrunc.playersTruncated, isTrue);

    // DDNet extended validation: rejects packetNo 64, incomplete 5-field extended client, caps roster to declared count,
    // and preserves bot matches inside the accepted prefix of an oversized continuation.
    final iextStrict = extPkt('iext', [
      '$teeExtToken',
      '0.6, 20.4',
      'DDNet Strict',
      'Linear',
      '1',
      '100',
      'DDraceNetwork',
      '0',
      '2',
      '64',
      '2',
      '64',
      '',
      'Bot_0', '', '0', '10', '1', '',
      'TruncatedOnlyFiveFields', '', '276', '10', '1',
    ]);
    final badPkt64 = extPkt('iex+', ['$teeExtToken', '64', '', 'Bad64', '', '276', '0', '1', '']);
    final extraPkt1 = extPkt('iex+', [
      '$teeExtToken',
      '1',
      '',
      'Bot_1', '', '0', '11', '1', '',
      'ThirdOverCount', '', '276', '12', '1', '',
    ]);
    net.udpServer('203.0.113.24', 8322).on(teeInfoExtRequest, [iextStrict, badPkt64, extraPkt1]);
    final strictLive = await clock.run(() => Queries(env).live(tw, '203.0.113.24', 8322));
    expect(strictLive.players.map((p) => p.name).toList(), ['Bot_0', 'Bot_1']);
    expect(strictLive.info?.bots, 2);
    expect(strictLive.info?.botsByServer, isTrue);

    // Vanilla Teeworlds 0.6 server stays discoverable on LAN deepScan (sends legacy gie3 alongside extended xe),
    // and DDNet LAN discovery prefers iext (20/127) over inf3 (15/16) regardless of packet arrival order.
    net.udpServer('192.168.1.50', 8303).on(teeInfoRequest, [inf3]);
    final scanned = await clock.run(() => deepScan(env, [tw], const ['192.168.1.50'], const [8303]));
    expect(scanned.expand((e) => e.$2).map((r) => r.name), contains('Vanilla TW'));

    final inf3Capped = extPkt('inf3', ['42', '0.6.4', 'DDNet GER - Novice [20/127]', 'Linear', 'DDraceNetwork', '0', '15', '16', '15', '16']);
    // Arrival order 1: legacy inf3 arrives before extended iext on deepScan and LanRows.assign.
    net.udpServer('192.168.1.51', 8303)
      ..on(teeInfoExtRequest, [inf3Capped, iext])
      ..on(teeInfoRequest, [inf3Capped]);
    final scanInfFirst = await clock.run(() => deepScan(env, [tw], const ['192.168.1.51'], const [8303]));
    final rowInfFirst = scanInfFirst.expand((e) => e.$2).singleWhere((r) => r.host == '192.168.1.51');
    expect(rowInfFirst.players, 20);
    expect(rowInfFirst.max, 127);
    expect(rowInfFirst.name, 'DDNet GER - Novice');

    // Arrival order 2: extended iext arrives before legacy inf3.
    net.udpServer('192.168.1.52', 8303)
      ..on(teeInfoExtRequest, [iext, inf3Capped])
      ..on(teeInfoRequest, [inf3Capped]);
    final scanExtFirst = await clock.run(() => deepScan(env, [tw], const ['192.168.1.52'], const [8303]));
    final rowExtFirst = scanExtFirst.expand((e) => e.$2).singleWhere((r) => r.host == '192.168.1.52');
    expect(rowExtFirst.players, 20);
    expect(rowExtFirst.max, 127);
    expect(rowExtFirst.name, 'DDNet GER - Novice');

    // LanRows.assign upgrades fallback inf3 row to iext when inf3 arrives before iext.
    final twFam = Families().byName('teeworlds')!;
    final infRec = twFam.parse(tw, inf3Capped, const Endpoint('192.168.1.53', 8303), 10)!;
    final extRec = twFam.parse(tw, iext, const Endpoint('192.168.1.53', 8303), 10)!;
    expect(twFam.isFallbackAnswer(tw, infRec), isTrue);
    expect(twFam.isFallbackAnswer(tw, extRec), isFalse);
    final lanRows = LanRows();
    lanRows.assign(catalog, [tw], [infRec]);
    expect(lanRows.rows.single.max, 16);
    final upgraded = lanRows.assign(
      catalog,
      [tw],
      [extRec],
      canUpgrade: (owner, prev, next) => twFam.isFallbackAnswer(owner, prev) && !twFam.isFallbackAnswer(owner, next),
    );
    expect(upgraded, hasLength(1));
    expect(lanRows.rows.single.players, 20);
    expect(lanRows.rows.single.max, 127);
    expect(lanRows.rows.single.name, 'DDNet GER - Novice');

    // Reverse arrival order: LanRows.assign keeps iext when inf3 arrives second.
    final lanRowsRev = LanRows();
    lanRowsRev.assign(catalog, [tw], [extRec]);
    final ignoredFallback = lanRowsRev.assign(
      catalog,
      [tw],
      [infRec],
      canUpgrade: (owner, prev, next) => twFam.isFallbackAnswer(owner, prev) && !twFam.isFallbackAnswer(owner, next),
    );
    expect(ignoredFallback, isEmpty);
    expect(lanRowsRev.rows.single.players, 20);
    expect(lanRowsRev.rows.single.max, 127);
    expect(lanRowsRev.rows.single.name, 'DDNet GER - Novice');

    // Single-probe vanilla inf3 reply to teeInfoExtRequest returns immediately without holding or F7 mirror recheck.
    net.udpServer('203.0.113.25', 8303).on(teeInfoExtRequest, [inf3]);
    final sentBefore = net.sentTo.length;
    final vanillaProbed = await clock.run(() => Queries(env).probe(tw, const Endpoint('203.0.113.25', 8303)));
    expect(vanillaProbed?.name, 'Vanilla TW');
    expect(net.sentTo.length - sentBefore, 1, reason: 'no redundant gie3 retry after inf3 reply');

    final sentBeforeFollow = net.sentTo.length;
    final mirrors = MirrorNotes(clock);
    await clock.run(() => listFollowUps(Queries(env), tw, [vanillaProbed!, vanillaProbed], 2, mirrors));
    expect(net.sentTo.length, sentBeforeFollow, reason: 'Teeworlds inf3 rows skip GoldSrc F7 mirror recheck');
  });

  test('OpenRA decodes HTML entities, OpenRCT2 strips provider/website tags, W3D strips .lsd map suffix', () {
    final openRaJson = jsonEncode([
      {
        'name': 'C&amp;C Marathon &#039;27 &quot;RA&quot; &lt;EU&gt; &amp;lt;kept',
        'address': '203.0.113.100:1235',
        'mods': 'ra@C&amp;C Marathon',
        'map': 'd7b94438abcdef0123456789abcdef0123456789',
        'state': 1,
        'players': 2,
        'maxplayers': 8,
        'bots': 0,
        'protected': false,
        'location': 'EU &amp; US',
      },
    ]);
    final ra = catalog.byKey('openra_ra')!;
    final raRows = parseOpenRa(openRaJson, 'ra', ra.name, ra.key);
    expect(raRows.single.name, 'C&C Marathon \'27 "RA" <EU> &lt;kept');
    expect(raRows.single.version, 'C&C Marathon');
    final raLive = parseOpenRaLive(openRaJson, 'ra', ra, '203.0.113.100', '203.0.113.100', 1235)!;
    expect(raLive.info?.name, 'C&C Marathon \'27 "RA" <EU> &lt;kept');
    expect(raLive.info?.version, 'C&C Marathon');
    expect(raLive.rule('location'), 'EU & US');

    final rctJson = jsonEncode({
      'servers': [
        {
          'ip': {'v4': ['203.0.113.205'], 'v6': <String>[]},
          'port': 11760,
          'version': '0.5.8-0',
          'requiresPassword': false,
          'players': 2,
          'maxPlayers': 20,
          'name': 'Mozar FFA',
          'description': '',
          'provider': {
            'name': '{TOPAZ}All Hail Mozar',
            'website': '{YELLOW}https://discord.gg/example',
          },
        },
      ],
    });
    final rct = catalog.byKey('openrct2')!;
    final rctLive = parseOpenRct2Live(rctJson, rct, '203.0.113.205', '203.0.113.205', 11760)!;
    expect(rctLive.rule('provider'), 'All Hail Mozar');
    expect(rctLive.rule('website'), 'https://discord.gg/example');

    final w3dJson = jsonEncode([
      {
        'game': 'ren',
        'address': '198.51.100.72',
        'port': 5001,
        'status': {
          'name': 'W3D Hub',
          'map': 'astrogade.lsd',
          'numplayers': 3,
          'maxplayers': 40,
          'password': false,
          'version': '4.8',
        },
      },
    ]);
    final ren = catalog.byKey('renegade')!;
    expect(parseW3d(w3dJson, 'ren', ren.name).single.map, 'astrogade');
    expect(parseW3dLive(w3dJson, 'ren', ren, '198.51.100.72', '198.51.100.72', 5001)?.info?.map, 'astrogade');
  });
}
