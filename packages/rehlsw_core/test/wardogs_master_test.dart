/// Unit tests for WARDOGS HTTPS snapshot master, invite URL validation, filtering, and browser join flow.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

class _NoUdpNet extends FakeNetwork {
  _NoUdpNet(super.clock);
  int udpCalls = 0;

  @override
  Future<UdpLink?> udp(String host, int port) {
    udpCalls++;
    return super.udp(host, port);
  }

  @override
  Future<BulkUdp?> bulkUdp() {
    udpCalls++;
    return super.bulkUdp();
  }
}

class _MemStore implements ProtectedStore {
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

class _SpyLauncher implements ProcessLauncher {
  final List<LaunchSpec> started = [];
  final List<String> opened = [];
  String? openError;

  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return null;
  }

  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return openError;
  }
}

class _FailUi implements JoinUi {
  int calls = 0;
  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    calls++;
    return 'Cancel';
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async {
    calls++;
    return null;
  }

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    calls++;
    return null;
  }

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async {
    calls++;
    return null;
  }

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    calls++;
    return ('Cancel', false);
  }

  @override
  void clipboard(String text) {}
}

void main() {
  final cat = shippedCatalog();
  final wardogs = cat.byKey('wardogs')!;

  group('wardogs catalog registration', () {
    test('loads cleanly without Valve master and with Steam AppID 1867240', () {
      expect(cat.problems, isEmpty);
      expect(wardogs.name, 'WARDOGS');
      expect(wardogs.steamApp, 1867240);
      expect(wardogs.family, isEmpty);
      expect(wardogs.onlineSource, 'wardogs:https://api.wardogservers.com/v1/snapshot');
      expect(wardogs.onlineSource.contains('valve:'), isFalse);
      expect(hasInternetSource(wardogs), isTrue);
      expect(masterKinds['wardogs'], 'WardogsMaster');
      expect(internetKinds.contains('wardogs'), isTrue);
      expect(slotFor(cat, wardogs), isNull);
    });
  });

  group('parseWardogs', () {
    test('parses live data[] snapshot with community id| and official inst| links, fallback names, maps, modes, and password', () {
      final payload = jsonEncode({
        'meta': {'snapshotId': 'abc', 'complete': true},
        'data': [
          {
            'id': '00b9a8f0-bb5d-4e86-95a3-a30e291659ac',
            'serverId': '7faa22df-98b9-41b0-a6af-f712644386a5',
            'name': '[GER] Feldlazarett.net #001',
            'nativeName': 'Fallback Name',
            'type': 'community',
            'region': 'eu-central',
            'players': 98,
            'maxPlayers': 100,
            'passwordProtected': false,
            'map': {'base': 'Kavkazi', 'variant': 'Madrid'},
            'mode': {'experience': 'Madrid_KOTH_01', 'gameMode': 'GM_Session_C'},
            'rulesets': ['standard'],
          },
          // Duplicate community serverId must be skipped
          {
            'id': '99999999-bb5d-4e86-95a3-a30e291659ac',
            'serverId': '7faa22df-98b9-41b0-a6af-f712644386a5',
            'name': 'Duplicate Community',
            'type': 'community',
            'region': 'eu-central',
            'players': 5,
            'maxPlayers': 100,
          },
          // Official server uses inst|<id> even when numeric serverId is present
          {
            'id': '03c85cd1-70d6-4fa2-b1f6-fe393048a3f0',
            'serverId': '490891',
            'name': '',
            'nativeName': 'Official #1',
            'type': 'official',
            'region': 'na-east',
            'players': 42,
            'maxPlayers': 100,
            'passwordProtected': true,
            'map': {'base': 'Kavkazi', 'variant': null},
            'mode': {'experience': 'Moscow_KOTH_01+KOTH_Hardcore', 'gameMode': 'GM_Session_C'},
            'rulesets': ['hardcore'],
          },
          // Community server without serverId falls back to inst|<id>
          {
            'id': 'inst-only-1234',
            'serverId': '',
            'name': 'Custom Mode Server',
            'type': 'community',
            'region': 'oceania',
            'players': 12,
            'maxPlayers': 64,
            'passwordProtected': false,
            'map': {'base': 'Ozeti', 'variant': 'Sabatulo'},
            'mode': {'experience': 'Sabatulo_01', 'gameMode': 'Conquest'},
          },
          // Broken and invalid entries must be skipped
          'not-a-map',
          {'name': 'No IDs', 'type': 'community'},
          {'id': 'bad id with spaces', 'serverId': 'bad/id?x=1', 'type': 'community', 'name': 'Injected'},
        ],
      });

      final rows = parseWardogs(payload, wardogs.name);
      expect(rows.length, 3);

      expect(rows[0].name, '[GER] Feldlazarett.net #001');
      expect(rows[0].game, 'WARDOGS');
      expect(rows[0].players, 98);
      expect(rows[0].max, 100);
      expect(rows[0].map, 'Ozeti');
      expect(rows[0].mode, 'KOTH');
      expect(rows[0].region, 'EU Central');
      expect(rows[0].queue, 0);
      expect(rows[0].version, 'Community');
      expect(rows[0].password, isFalse);
      expect(rows[0].host, isEmpty);
      expect(rows[0].port, 0);
      expect(rows[0].invite, 'https://wardogserverlist.com/join?key=id%7C7faa22df-98b9-41b0-a6af-f712644386a5');
      expect(rows[0].joinCode, '7faa22df-98b9-41b0-a6af-f712644386a5');
      expect(rows[0].toCacheJson()['joinCode'], '7faa22df-98b9-41b0-a6af-f712644386a5');

      expect(rows[1].name, 'Official #1');
      expect(rows[1].players, 42);
      expect(rows[1].max, 100);
      expect(rows[1].map, 'Bakurani');
      expect(rows[1].mode, 'KOTH (Hardcore)');
      expect(rows[1].region, 'NA East');
      expect(rows[1].version, 'Official');
      expect(rows[1].password, isTrue);
      expect(rows[1].invite, 'https://wardogserverlist.com/join?key=inst%7C03c85cd1-70d6-4fa2-b1f6-fe393048a3f0');
      expect(rows[1].joinCode, '490891');
      expect(rows[1].toCacheJson()['joinCode'], '490891');

      expect(rows[2].name, 'Custom Mode Server');
      expect(rows[2].map, 'Sabatulo');
      expect(rows[2].mode, 'Conquest');
      expect(rows[2].region, 'Oceania');
      expect(rows[2].invite, 'https://wardogserverlist.com/join?key=inst%7Cinst-only-1234');
      expect(rows[2].joinCode, 'inst-only-1234');
    });

    test('maps WARDOGS regions to REG: badge tokens, normalizes/deduplicates modifiers, parses queue, and filters cleanly', () {
      const flagCases = <String, String>{
        'eu-central': 'REG:EU',
        'EU West': 'REG:EU',
        'eu-east': 'REG:EU',
        'eu-south': 'REG:EU',
        'eu-north': 'REG:EU',
        'eu-southwest': 'REG:EU',
        'na-east': 'REG:NA',
        'NA West': 'REG:NA',
        'na-central': 'REG:NA',
        'na-north': 'REG:NA',
        'south-america': 'REG:SA',
        'sa-east': 'REG:SA',
        'South Africa': 'REG:ZA',
        'za-west': 'REG:ZA',
        'oceania': 'REG:OC',
        'oc-east': 'REG:OC',
        'asia-east': 'REG:AS',
        'Asia SE': 'REG:AS',
        'asia-central': 'REG:AS',
        'asia-west': 'REG:AS',
        'middle-east': 'REG:ME',
        'me-central': 'REG:ME',
        'unknown-region': '',
        'KOTH (Hardcore)': '',
      };
      for (final e in flagCases.entries) {
        expect(wardogsRegionFlagCode(e.key), e.value, reason: e.key);
      }

      // Synthetic REG: helpers stay strictly distinct from ISO 3166-1 alpha-2 country codes.
      for (final iso in const <String>['NA', 'SA', 'AS', 'ZA', 'ME', 'EU', 'DE', 'US']) {
        expect(isRegionBadgeCode(iso), isFalse, reason: iso);
        expect(regionBadgeLabelOf(iso), '', reason: iso);
      }
      expect(isRegionBadgeCode('REG:NA'), isTrue);
      expect(isRegionBadgeCode('reg:sa'), isTrue);
      expect(regionBadgeLabelOf('REG:NA'), 'NA');
      expect(regionBadgeLabelOf('reg:as'), 'AS');
      expect(regionBadgeLabelOf('REG:XX'), 'XX');
      expect(regionBadgeLabelOf('REG:'), '');
      expect(regionBadgeLabelOf('REG:INVALID'), '');

      final payload = jsonEncode({
        'data': [
          {
            'id': 'm1',
            'serverId': 's1',
            'name': 'Standard Server',
            'type': 'official',
            'region': 'eu-central',
            'players': 100,
            'maxPlayers': 100,
            'queue': {'waiting': 7, 'full': false},
            'mode': {'experience': 'Madrid_KOTH_01', 'gameMode': 'GM_Session_C', 'modifiers': <String>[]},
            'rulesets': ['standard'],
          },
          {
            'id': 'm2',
            'serverId': 's2',
            'name': 'Inf + LimGear',
            'type': 'community',
            'region': 'na-east',
            'players': 95,
            'maxPlayers': 100,
            'queue': {'waiting': 1500, 'full': true},
            'mode': {
              'experience': 'Bakurani_KOTH_01',
              'gameMode': 'GM_Session_C',
              'modifiers': ['LimitedGear', 'KOTH_InfantryOnly'],
            },
            'rulesets': ['infantry-only', 'KOTH_LimitedGear'],
          },
          {
            'id': 'm3',
            'serverId': 's3',
            'name': 'All Three Mods',
            'type': 'community',
            'region': 'na-west',
            'players': 80,
            'maxPlayers': 100,
            'mode': {
              'experience': 'Moscow_KOTH_01',
              'gameMode': 'GM_Session_C',
              'modifiers': ['KOTH_LimitedGear', 'KOTH_Hardcore', 'KOTH_InfantryOnly'],
            },
            'rulesets': ['hardcore'],
          },
        ],
      });

      final parsed = parseWardogs(payload, wardogs.name);
      expect(parsed.length, 3);
      expect(parsed[0].mode, 'KOTH');
      expect(parsed[0].region, 'EU Central');
      expect(parsed[0].queue, 7);
      expect(parsed[0].toCacheJson()['queue'], 7);
      expect(parsed[0].toCacheJson()['region'], 'EU Central');

      expect(parsed[1].mode, 'KOTH (Infantry Only, Limited Gear)');
      expect(parsed[1].region, 'NA East');
      expect(parsed[1].queue, 999);

      expect(parsed[2].mode, 'KOTH (Hardcore, Infantry Only, Limited Gear)');
      expect(parsed[2].region, 'NA West');
      expect(parsed[2].queue, 0);

      final rows = [
        for (final r in parsed)
          ServerRow(
            name: r.name,
            game: r.game,
            players: playersText(r),
            mode: r.mode,
            region: r.region,
            queue: r.queue,
            version: r.version,
            invite: r.invite,
          ),
      ];
      expect(rows[0].playersWithQueue, '(+7) 100 / 100');
      expect(rows[2].playersWithQueue, '80 / 100');
      expect(rows[0].effectiveCountryCode, 'REG:EU');
      expect(rows[0].effectiveCountryName, 'EU Central');
      expect(rows[1].effectiveCountryCode, 'REG:NA');
      expect(rows[1].effectiveCountryName, 'NA East');
      // countryFold never leaks a raw REG: prefix even when countryName is empty.
      final regOnlyRow = ServerRow(name: 'Fallback', game: 'WARDOGS', countryCode: 'REG:NA');
      expect(regOnlyRow.countryFold, 'na');

      // Standard mode matches only servers without modifiers
      final fStd = ServerFilter()..mode = 'Standard';
      expect(rows.where((r) => fStd.match(r, cat)).map((r) => r.name), ['Standard Server']);

      // Combinable checkboxes require ALL checked modifiers
      final fCombo = ServerFilter()
        ..wdLimitedGear = true
        ..wdInfantryOnly = true;
      expect(rows.where((r) => fCombo.match(r, cat)).map((r) => r.name), ['Inf + LimGear', 'All Three Mods']);

      final fAll3 = ServerFilter()
        ..wdLimitedGear = true
        ..wdInfantryOnly = true
        ..wdHardcore = true;
      expect(rows.where((r) => fAll3.match(r, cat)).map((r) => r.name), ['All Three Mods']);

      // Specific WARDOGS region filter matches exact sub-region (NA East != NA West)
      final fNaEast = ServerFilter()..geoRegion = 'NA East';
      expect(rows.where((r) => fNaEast.match(r, cat)).map((r) => r.name), ['Inf + LimGear']);

      // Latency filter is ignored for WARDOGS rows
      final fLat = ServerFilter()..maxLatency = 50;
      expect(rows.where((r) => fLat.match(r, cat)).length, 3);
    });

    test('formats all 15 WARDOGS region slugs and unknown fallback slugs cleanly', () {
      const expected = <String, String>{
        'asia-central': 'Asia Central',
        'asia-east': 'Asia East',
        'asia-se': 'Asia SE',
        'asia-west': 'Asia West',
        'eu-central': 'EU Central',
        'eu-east': 'EU East',
        'eu-south': 'EU South',
        'eu-west': 'EU West',
        'na-central': 'NA Central',
        'na-east': 'NA East',
        'na-north': 'NA North',
        'na-west': 'NA West',
        'oceania': 'Oceania',
        'south-africa': 'South Africa',
        'south-america': 'South America',
      };
      for (final e in expected.entries) {
        expect(formatWardogsRegion(e.key), e.value, reason: e.key);
      }
      expect(formatWardogsRegion('EU-CENTRAL'), 'EU Central');
      expect(formatWardogsRegion('me-central'), 'ME Central');
      expect(formatWardogsRegion('middle-east'), 'Middle East');
      expect(formatWardogsRegion('us_west'), 'US West');
      expect(formatWardogsRegion(''), '');
    });

    test('maps internal WARDOGS codenames to in-game names and formats attributes.Sky in parentheses', () {
      expect(formatWardogsSky('str:DayStartClear'), 'Clear, morning');
      expect(formatWardogsSky('str:DayEarlyClear'), 'Clear, morning');
      expect(formatWardogsSky('str:DayEarlyFog'), 'Fog, morning');
      expect(formatWardogsSky('str:DayClear'), 'Clear, midday');
      expect(formatWardogsSky('str:DayLateClear'), 'Clear, afternoon');
      expect(formatWardogsSky('str:DayEndClear'), 'Clear, afternoon');
      expect(formatWardogsSky('str:DayLateGray'), 'Overcast, afternoon');
      expect(formatWardogsSky('str:DayLateGrayFog'), 'Fog, afternoon');
      expect(formatWardogsSky('str:DayLateRain'), 'Rain, afternoon');
      expect(formatWardogsSky('DayLateRain'), 'Rain, afternoon');
      expect(formatWardogsSky(''), '');

      // Real live /v1/servers/{serverId} detail payloads with attributes.Sky
      final detailBakurani = parseWardogsDetail(
        jsonEncode({
          'data': {
            'id': '9304e7db-6269-470d-b94f-423ee4a37b6c',
            'serverId': '168519d3-979e-4196-9510-1c8d0e56cdf6',
            'name': "[ZA] BOET'S WORLD 1 - (NORMAL)",
            'type': 'community',
            'region': 'south-africa',
            'players': 100,
            'maxPlayers': 100,
            'passwordProtected': false,
            'map': {
              'variant': 'Bakurani',
              'base': 'NorthAmerica',
              'path': '/Game/Maps/Worlds/Kavkazi/Kavkazi.Kavkazi',
            },
            'mode': {'experience': 'Bakurani_KOTH_02', 'gameMode': 'GM_Session_C', 'modifiers': <String>[]},
            'rulesets': ['standard'],
            'attributes': {
              'MAPNAME': 'str:NorthAmerica',
              'Sky': 'str:DayLateClear',
              'VariantMapName': 'str:Bakurani',
            },
          },
        }),
        wardogs.name,
      );
      expect(detailBakurani, isNotNull);
      expect(detailBakurani!.map, 'Bakurani (Clear, afternoon)');

      final detailOzeti = parseWardogsDetail(
        jsonEncode({
          'data': {
            'id': 'a4780c91-f2b3-400b-b231-76dfbb644dd2',
            'serverId': 'f4767a74-e0bc-49c1-a4c2-0b732008f965',
            'name': '[GER] Feldlazarett.net #005 | 30-65-75',
            'type': 'community',
            'region': 'eu-central',
            'players': 100,
            'maxPlayers': 100,
            'passwordProtected': false,
            'map': {
              'variant': 'Madrid',
              'base': 'Kavkazi',
              'path': '/Game/Maps/Worlds/Europe/Europe.Europe',
            },
            'mode': {'experience': 'Madrid_KOTH_01', 'gameMode': 'GM_Session_C', 'modifiers': <String>[]},
            'rulesets': ['standard'],
            'attributes': {'Sky': 'str:DayClear'},
          },
        }),
        wardogs.name,
      );
      expect(detailOzeti, isNotNull);
      expect(detailOzeti!.map, 'Ozeti (Clear, midday)');

      // Snapshot entries across all four maps + optional sky/weather fields
      final snapRows = parseWardogs(
        jsonEncode({
          'data': [
            {
              'id': 's1',
              'serverId': 'c1',
              'name': 'Detroit Rain',
              'type': 'community',
              'region': 'eu-central',
              'players': 98,
              'maxPlayers': 100,
              'map': {'variant': 'Detroit', 'base': 'Europe'},
              'attributes': {'Sky': 'str:DayLateRain'},
            },
            {
              'id': 's2',
              'serverId': 'c2',
              'name': 'Moscow Gray',
              'type': 'community',
              'region': 'eu-east',
              'players': 77,
              'maxPlayers': 100,
              'map': {'variant': 'Moscow', 'base': 'Kavkazi'},
              'sky': 'DayLateGray',
            },
            {
              'id': 's3',
              'serverId': 'c3',
              'name': 'Madrid Morning',
              'type': 'community',
              'region': 'eu-west',
              'players': 50,
              'maxPlayers': 100,
              'map': {'variant': 'Madrid', 'base': 'Europe', 'weather': 'Clear', 'timeOfDay': 'morning'},
            },
            {
              'id': 's4',
              'serverId': 'c4',
              'name': 'Unknown Variant',
              'type': 'community',
              'region': 'na-east',
              'players': 10,
              'maxPlayers': 100,
              'map': {'variant': 'NewMap', 'base': 'Kavkazi'},
            },
          ],
        }),
        wardogs.name,
      );
      expect(snapRows.map((r) => r.map).toList(), [
        'Zestafona (Rain, afternoon)',
        'Sabatulo (Overcast, afternoon)',
        'Ozeti (Clear, morning)',
        'NewMap',
      ]);
    });

    test('also accepts servers[] wrapper and handles deep/invalid JSON cleanly', () {
      final wrapped = jsonEncode({
        'servers': [
          {
            'id': 'inst-1',
            'serverId': 'srv-1',
            'name': 'Wrapped Server',
            'type': 'community',
            'region': 'eu-west',
            'players': 10,
            'maxPlayers': 100,
          },
        ],
      });
      final rows = parseWardogs(wrapped, 'WARDOGS');
      expect(rows.length, 1);
      expect(rows.single.invite, 'https://wardogserverlist.com/join?key=id%7Csrv-1');

      final deep = '${'{"a":' * 20}1${'}' * 20}';
      expect(parseWardogs(deep, 'WARDOGS'), isEmpty);
      expect(parseWardogs('[]', 'WARDOGS'), isEmpty);
      expect(parseWardogs('{"data":"invalid"}', 'WARDOGS'), isEmpty);
    });

    test('produces unique keys for 600 servers without collision and zero fake verdicts', () {
      final data = <Map<String, Object?>>[
        for (var i = 0; i < 450; i++)
          {
            'id': 'inst-c-$i',
            'serverId': 'comm-uuid-$i',
            'name': 'Community Server #$i',
            'type': 'community',
            'region': 'eu-central',
            'players': i % 100,
            'maxPlayers': 100,
            'map': {'base': 'Europe', 'variant': 'Madrid'},
            'mode': {'experience': 'Madrid_KOTH_01', 'gameMode': 'GM_Session_C'},
          },
        for (var i = 0; i < 150; i++)
          {
            'id': 'inst-o-$i',
            'serverId': '${100000 + i}',
            'name': 'Official #$i',
            'type': 'official',
            'region': 'na-east',
            'players': 0,
            'maxPlayers': 100,
            'map': {'base': 'Kavkazi', 'variant': 'Bakurani'},
            'mode': {'experience': 'Bakurani_KOTH_02', 'gameMode': 'GM_Session_C'},
          },
      ];
      final rows = parseWardogs(jsonEncode({'data': data}), 'WARDOGS');
      expect(rows.length, 600);
      expect({for (final r in rows) r.invite}.length, 600);
      expect(judgeFakes([for (final r in rows) fakeItemOf(r)]).whereType<String>(), isEmpty);

      // ServerFilter with hideDead + noPingIsDead keeps all invite rows visible
      final filter = ServerFilter()
        ..hideDead = true
        ..noPingIsDead = true;
      for (final r in rows) {
        final sr = ServerRow(
          name: r.name,
          game: r.game,
          players: playersText(r),
          map: r.map,
          latency: '',
          online: true,
          host: r.host,
          port: r.port,
          locked: r.password,
          mode: r.mode,
          version: r.version,
          invite: r.invite,
        );
        expect(filter.match(sr, cat), isTrue);
      }
    });
  });

  group('wardogsMaster and InternetLists', () {
    test('fetches snapshot, caches ETag / 304, never opens UDP sockets, and validates URLs', () async {
      final clock = FakeClock();
      final net = _NoUdpNet(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);

      // URL / SSRF validation rejects non-https and local/private hosts
      for (final bad in const [
        'wardogs:http://api.wardogservers.com/v1/snapshot',
        'wardogs:https://localhost/v1/snapshot',
        'wardogs:https://127.0.0.1/v1/snapshot',
        'wardogs:https://[::1]/v1/snapshot',
        'wardogs:https://192.168.1.5/v1/snapshot',
        'wardogs:https://user@api.wardogservers.com/v1/snapshot',
      ]) {
        final r = await clock.run(() => wardogsMaster(env, wardogs, bad));
        expect(r.rows, isEmpty, reason: bad);
        expect(r.note, contains('https'));
      }

      // No response and HTTP error
      final none = await clock.run(() => wardogsMaster(env, wardogs, wardogs.onlineSource));
      expect(none.rows, isEmpty);
      expect(none.note, contains('did not answer'));

      net.web[wardogsUrl] = (_, _) => HttpAnswer(503, Uint8List(0));
      final err503 = await clock.run(() => wardogsMaster(env, wardogs, wardogs.onlineSource));
      expect(err503.rows, isEmpty);
      expect(err503.note, contains('503'));

      // 200 with ETag followed by 304 Not Modified
      final seenIfNoneMatch = <String?>[];
      final snap = jsonEncode({
        'data': [
          {
            'id': 'i1',
            'serverId': 'c1',
            'name': 'WARDOGS EU #1',
            'type': 'community',
            'region': 'eu-central',
            'players': 65,
            'maxPlayers': 100,
            'map': {'base': 'Europe', 'variant': 'Madrid'},
            'mode': {'experience': 'Madrid_KOTH_01', 'gameMode': 'GM_Session_C'},
          },
          {
            'id': 'i2',
            'serverId': '442364',
            'name': 'Official #2',
            'type': 'official',
            'region': 'na-west',
            'players': 100,
            'maxPlayers': 100,
            'map': {'base': 'NorthAmerica', 'variant': 'Detroit'},
            'mode': {'experience': 'Detroit_KOTH_01', 'gameMode': 'GM_Session_C'},
          },
        ],
      });
      var call = 0;
      net.web[wardogsUrl] = (_, headers) {
        seenIfNoneMatch.add(headers['if-none-match']);
        if (++call == 1) {
          return HttpAnswer(200, Uint8List.fromList(utf8.encode(snap)), headers: const {'etag': 'W/"snap-1"'});
        }
        return HttpAnswer(304, Uint8List(0));
      };

      final res1 = await clock.run(() => InternetLists(env).list(wardogs));
      expect(res1.rows.length, 2);
      expect(res1.note, isEmpty);
      expect(res1.sources.map((s) => s.name), contains('api.wardogservers.com'));
      expect(net.udpCalls, 0);

      final res2 = await clock.run(() => InternetLists(env).list(wardogs));
      expect(res2.rows.length, 2);
      expect(seenIfNoneMatch, [null, 'W/"snap-1"']);
      expect(net.udpCalls, 0);
    });
  });

  group('validWardogsJoinUrl and JoinFlow', () {
    test('strictly accepts only wardogserverlist.com/join?key=id|... and inst|...', () {
      expect(validWardogsJoinUrl('https://wardogserverlist.com/join?key=id%7C7faa22df-98b9-41b0-a6af-f712644386a5'), isTrue);
      expect(validWardogsJoinUrl('https://wardogserverlist.com/join?key=inst%7C03c85cd1-70d6-4fa2-b1f6-fe393048a3f0'), isTrue);

      for (final bad in const [
        '',
        'http://wardogserverlist.com/join?key=id%7Cabc',
        'https://evil.example/join?key=id%7Cabc',
        'https://wardogserverlist.com.evil.example/join?key=id%7Cabc',
        'https://wardogserverlist.com/join?key=id%7Cabc&extra=1',
        'https://wardogserverlist.com/join?key=id%7Cabc#frag',
        'https://wardogserverlist.com/join?key=other%7Cabc',
        'https://wardogserverlist.com/join?key=id|abc',
        'https://wardogserverlist.com/join?key=id%7C',
        'https://wardogserverlist.com/other?key=id%7Cabc',
        'javascript:alert(1)',
      ]) {
        expect(validWardogsJoinUrl(bad), isFalse, reason: bad);
      }
    });

    test('JoinFlow opens WARDOGS join URL directly in browser without exe or password prompt', () async {
      final clock = FakeClock();
      final ui = _FailUi();
      final launcher = _SpyLauncher();
      final flow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(_MemStore()),
        settings: {},
        history: History(),
        log: JoinLog(),
        entries: const [], // no local exe configured
      );

      const url = 'https://wardogserverlist.com/join?key=id%7C7faa22df-98b9-41b0-a6af-f712644386a5';
      final out = await flow.connect(
        const JoinRow(
          host: '',
          port: 0,
          game: 'WARDOGS',
          title: 'Locked Community Server',
          online: true,
          locked: true,
          players: 100,
          max: 100,
          invite: url,
        ),
      );

      expect(out.kind, 'url');
      expect(out.detail, url);
      expect(launcher.opened, [url]);
      expect(launcher.started, isEmpty);
      expect(ui.calls, 0, reason: 'must not prompt for password, full server, or missing exe');

      // Untrusted invite URL is refused
      final refused = await flow.connect(
        const JoinRow(
          host: '',
          port: 0,
          game: 'WARDOGS',
          online: true,
          invite: 'https://evil.example/join?key=id%7Cabc',
        ),
      );
      expect(refused.kind, 'refused');
      expect(launcher.opened, [url]);
    });
  });

  group('wardogsServerDetail and rules parsing', () {
    test('parseWardogsDetail extracts map with weather, fresh counts/lock, and clean rules without type prefixes', () {
      final detail = parseWardogsDetail(
        jsonEncode({
          'data': {
            'id': '01786b41-9e40-4a98-9799-42dbb8cda5d4',
            'serverId': '874dbb1a-a3c9-4e93-b555-6f8af9215f9f',
            'name': '#1 [GER] LEGION.ZONE',
            'type': 'community',
            'region': 'eu-central',
            'players': 96,
            'maxPlayers': 100,
            'passwordProtected': true,
            'map': {'variant': 'Bakurani', 'base': 'Kavkazi'},
            'mode': {
              'experience': 'Bakurani_KOTH_01+KOTH_InfantryOnly',
              'gameMode': 'GM_Session_C',
              'modifiers': ['KOTH_InfantryOnly', 'KOTH_LimitedGear'],
            },
            'rulesets': ['infantry-only'],
            'queue': {'waiting': 13, 'full': false},
            'attributes': {
              'Sky': 'str:DayLateRain',
              'ScorePeriod': 'float:30.000000',
              'MaxSpectators': 'int:2',
              'PERSIST_PROGRESSION': 'bool:true',
              'CL': 'int:548173',
              'BuildConfiguration': 'str:Shipping',
              'Experience': 'str:Bakurani_KOTH_01+KOTH_InfantryOnly',
            },
            'build': {'changelist': '548173', 'configuration': 'Shipping'},
            'level': {'min': 10, 'max': 50},
            'cash': {'min': '0', 'max': '0'},
          },
        }),
        wardogs.name,
      );

      expect(detail, isNotNull);
      expect(detail!.map, 'Bakurani (Rain, afternoon)');
      expect(detail.players, 96);
      expect(detail.maxPlayers, 100);
      expect(detail.locked, isTrue);
      expect(detail.record.gameKey, 'wardogs');
      expect(detail.record.region, 'EU Central');
      expect(detail.record.queue, 13);
      expect(detail.record.mode, 'KOTH (Infantry Only, Limited Gear)');
      expect(detail.rules['Weather'], 'Rain, afternoon');
      expect(detail.rules['Region'], 'EU Central');
      expect(detail.rules['Mode'], 'KOTH (Infantry Only, Limited Gear)');
      expect(detail.rules['Experience'], 'Bakurani_KOTH_01+KOTH_InfantryOnly');
      expect(detail.rules['Modifiers'], 'KOTH_InfantryOnly, KOTH_LimitedGear');
      expect(detail.rules['Rulesets'], 'infantry-only');
      expect(detail.rules['ScorePeriod'], '30s');
      expect(detail.rules['Queue'], '13 waiting');
      expect(detail.rules['Build'], 'CL 548173 (Shipping)');
      expect(detail.rules['Level'], '10 - 50');
      expect(detail.rules['Cash'], 'Any');
      expect(detail.rules['Progression'], 'Persistent');
      expect(detail.rules['Max Spectators'], '2');
      expect(detail.rules['Join Code'], '874dbb1a-a3c9-4e93-b555-6f8af9215f9f');
      for (final v in detail.rules.values) {
        expect(v, isNot(matches(RegExp(r'^(?:str|int|int64|float|bool):'))));
      }
    });

    test('fetches community and official details, uses 120 s in-memory cache, falls back on rotated official code, and handles errors', () async {
      final clock = FakeClock();
      final net = _NoUdpNet(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      clearWardogsDetailCache(env, clearIdMap: true);

      // Parse snapshot to learn official instance-UUID -> canonical numeric serverId mapping
      final snapRows = parseWardogs(
        jsonEncode({
          'data': [
            {
              'id': '01786b41-9e40-4a98-9799-42dbb8cda5d4',
              'serverId': '874dbb1a-a3c9-4e93-b555-6f8af9215f9f',
              'name': 'Community EU #1',
              'type': 'community',
              'region': 'eu-central',
              'players': 80,
              'maxPlayers': 100,
              'map': {'variant': 'Bakurani', 'base': 'Kavkazi'},
            },
            {
              'id': '0274245e-ec62-4631-b3cb-02b816c0ec66',
              'serverId': '775858',
              'name': 'Official #10',
              'type': 'official',
              'region': 'asia-se',
              'players': 100,
              'maxPlayers': 100,
              'map': {'variant': 'Madrid', 'base': 'Europe'},
            },
            {
              'id': '09999999-ec62-4631-b3cb-02b816c0ec66',
              'serverId': '654321',
              'name': 'Official Rotated',
              'type': 'official',
              'region': 'na-east',
              'players': 50,
              'maxPlayers': 100,
              'map': {'variant': 'Moscow', 'base': 'Kavkazi'},
            },
          ],
        }),
        wardogs.name,
      );
      final commInvite = snapRows[0].invite;
      final offInvite = snapRows[1].invite;
      final rotatedInvite = snapRows[2].invite;

      expect(wardogsServerDetailId(commInvite), '874dbb1a-a3c9-4e93-b555-6f8af9215f9f');
      expect(wardogsServerDetailId(offInvite), '775858');
      expect(
        wardogsServerDetailId('https://wardogserverlist.com/join?key=inst%7Caaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'),
        'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
      );
      // Invalid or untrusted keys are rejected without any HTTP calls
      for (final bad in const [
        '',
        'https://evil.example/join?key=id%7Cabc',
        '../snapshot',
        'foo/bar',
        'id?x=1',
      ]) {
        expect(wardogsServerDetailId(bad), isEmpty, reason: bad);
        expect(await clock.run(() => wardogsServerDetail(env, bad)), isNull, reason: bad);
      }

      var commHits = 0;
      net.web['${wardogsDetailBaseUrl}874dbb1a-a3c9-4e93-b555-6f8af9215f9f'] = (_, _) {
        commHits++;
        return HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode({
            'data': {
              'id': '01786b41-9e40-4a98-9799-42dbb8cda5d4',
              'serverId': '874dbb1a-a3c9-4e93-b555-6f8af9215f9f',
              'name': 'Community EU #1',
              'type': 'community',
              'region': 'eu-central',
              'players': 85,
              'maxPlayers': 100,
              'map': {'variant': 'Bakurani', 'base': 'Kavkazi'},
              'attributes': {'Sky': 'str:DayLateRain', 'ScorePeriod': 'float:30.000000'},
            },
          }))),
        );
      };

      var offCanonicalHits = 0;
      net.web['${wardogsDetailBaseUrl}775858'] = (_, _) {
        offCanonicalHits++;
        return HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode({
            'data': {
              'id': '0274245e-ec62-4631-b3cb-02b816c0ec66',
              'serverId': '775858',
              'name': 'Official #10',
              'type': 'official',
              'region': 'asia-se',
              'players': 100,
              'maxPlayers': 100,
              'map': {'variant': 'Madrid', 'base': 'Europe'},
              'attributes': {'Sky': 'str:DayClear'},
            },
          }))),
        );
      };

      // Rotated official server: canonical 654321 returns 404, fallback instance UUID returns 200
      var rotatedFallbackHits = 0;
      net.web['${wardogsDetailBaseUrl}654321'] = (_, _) => HttpAnswer(404, Uint8List(0));
      net.web['${wardogsDetailBaseUrl}09999999-ec62-4631-b3cb-02b816c0ec66'] = (_, _) {
        rotatedFallbackHits++;
        return HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode({
            'data': {
              'id': '09999999-ec62-4631-b3cb-02b816c0ec66',
              'serverId': '654322',
              'name': 'Official Rotated',
              'type': 'official',
              'region': 'na-east',
              'players': 52,
              'maxPlayers': 100,
              'map': {'variant': 'Moscow', 'base': 'Kavkazi'},
              'attributes': {'Sky': 'str:DayLateGray'},
            },
          }))),
        );
      };

      // Error responses return null silently
      net.web['${wardogsDetailBaseUrl}err-404'] = (_, _) => HttpAnswer(404, Uint8List(0));
      net.web['${wardogsDetailBaseUrl}err-503'] = (_, _) => HttpAnswer(503, Uint8List(0));
      net.web['${wardogsDetailBaseUrl}err-badjson'] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode('{bad')));

      // Community fetch + cache hit within 120 s
      final d1 = await clock.run(() => wardogsServerDetail(env, commInvite));
      expect(d1, isNotNull);
      expect(d1!.map, 'Bakurani (Rain, afternoon)');
      expect(d1.players, 85);
      expect(commHits, 1);

      final d2 = await clock.run(() => wardogsServerDetail(env, commInvite));
      expect(d2?.map, 'Bakurani (Rain, afternoon)');
      expect(commHits, 1, reason: 'second call within 120 s TTL must use cache');

      // Advance clock past 120 s TTL -> refreshes once
      await clock.run(() => clock.delay(wardogsDetailCacheTtlMs + 1000));
      final d3 = await clock.run(() => wardogsServerDetail(env, commInvite));
      expect(d3?.map, 'Bakurani (Rain, afternoon)');
      expect(commHits, 2);

      // Official server uses canonical numeric serverId and caches
      final off1 = await clock.run(() => wardogsServerDetail(env, offInvite));
      expect(off1, isNotNull);
      expect(off1!.map, 'Ozeti (Clear, midday)');
      expect(off1.rules['Join Code'], '775858');
      expect(offCanonicalHits, 1);
      final off2 = await clock.run(() => wardogsServerDetail(env, offInvite));
      expect(off2?.map, 'Ozeti (Clear, midday)');
      expect(offCanonicalHits, 1);

      // Rotated official server falls back to instance UUID on 404
      final rot = await clock.run(() => wardogsServerDetail(env, rotatedInvite));
      expect(rot, isNotNull);
      expect(rot!.map, 'Sabatulo (Overcast, afternoon)');
      expect(rotatedFallbackHits, 1);

      // Errors and missing hosts return null cleanly
      expect(await clock.run(() => wardogsServerDetail(env, 'err-404')), isNull);
      expect(await clock.run(() => wardogsServerDetail(env, 'err-503')), isNull);
      expect(await clock.run(() => wardogsServerDetail(env, 'err-badjson')), isNull);
      expect(await clock.run(() => wardogsServerDetail(env, 'missing-no-answer')), isNull);
      expect(net.udpCalls, 0);
    });
  });

  group('wardogsTierOf, wardogsRegionKeyOf, and ServerFilter', () {
    test('classifies official/community tiers and normalizes current and legacy cached regions', () {
      expect(wardogsTierOf('Official', ''), 'official');
      expect(wardogsTierOf('Community', ''), 'community');
      expect(wardogsTierOf('Community', 'https://wardogserverlist.com/join?key=inst%7Cfallback'), 'community');
      expect(wardogsTierOf('', 'https://wardogserverlist.com/join?key=inst%7Cabc'), 'official');
      expect(wardogsTierOf('', 'https://wardogserverlist.com/join?key=id%7Cabc'), 'community');
      expect(wardogsTierOf('', ''), '');

      expect(wardogsRegionKeyOf('EU West'), 'eu-west');
      expect(wardogsRegionKeyOf('eu-west'), 'eu-west');
      expect(wardogsRegionKeyOf('Asia SE'), 'asia-se');
      expect(wardogsRegionKeyOf('South America'), 'south-america');
      expect(wardogsRegionKeyOf('KOTH (eu-west)'), 'eu-west');
      expect(wardogsRegionKeyOf('KOTH Hardcore (na-east)'), 'na-east');
      expect(wardogsRegionKeyOf('KOTH (EU Central)'), 'eu-central');
      expect(wardogsRegionKeyOf('..\\..\\Windows'), '');
      expect(wardogsRegionKeyOf(''), '');

      expect(formatWardogsRegion('EU West'), 'EU West');
      expect(formatWardogsRegion('Asia SE'), 'Asia SE');
      expect(formatWardogsRegion('south-america'), 'South America');
    });

    test('ServerFilter matches wardogsTier and wardogsRegion without setting narrowing', () {
      final commEuWest = ServerRow(
        name: 'Comm EU West',
        game: 'WARDOGS',
        mode: 'EU West',
        version: 'Community',
        invite: 'https://wardogserverlist.com/join?key=id%7Cc1',
      );
      final legacyCommEuWest = ServerRow(
        name: 'Legacy Comm EU West',
        game: 'WARDOGS',
        mode: 'KOTH (eu-west)',
        version: '',
        invite: 'https://wardogserverlist.com/join?key=id%7Cc2',
      );
      final offEuWest = ServerRow(
        name: 'Off EU West',
        game: 'WARDOGS',
        mode: 'EU West',
        version: 'Official',
        invite: 'https://wardogserverlist.com/join?key=inst%7Co1',
      );
      final commNaEast = ServerRow(
        name: 'Comm NA East',
        game: 'WARDOGS',
        mode: 'NA East',
        version: 'Community',
        invite: 'https://wardogserverlist.com/join?key=id%7Cc3',
      );

      final tierOnly = ServerFilter()..wardogsTier = 'community';
      expect(tierOnly.active, isTrue);
      expect(tierOnly.narrowing, isFalse);
      expect(tierOnly.match(commEuWest, cat), isTrue);
      expect(tierOnly.match(legacyCommEuWest, cat), isTrue);
      expect(tierOnly.match(commNaEast, cat), isTrue);
      expect(tierOnly.match(offEuWest, cat), isFalse);

      final tierAndRegion = ServerFilter()
        ..wardogsTier = 'community'
        ..wardogsRegion = 'eu-west';
      expect(tierAndRegion.active, isTrue);
      expect(tierAndRegion.narrowing, isFalse);
      expect(tierAndRegion.match(commEuWest, cat), isTrue);
      expect(tierAndRegion.match(legacyCommEuWest, cat), isTrue);
      expect(tierAndRegion.match(offEuWest, cat), isFalse);
      expect(tierAndRegion.match(commNaEast, cat), isFalse);
    });

    test('wardogsJoinCodeOf, ServerRow.displayAddress, and IP column sorting use Join Code cleanly', () {
      const commUrl = 'https://wardogserverlist.com/join?key=id%7C7faa22df-98b9-41b0-a6af-f712644386a5';
      const offUrl = 'https://wardogserverlist.com/join?key=inst%7C03c85cd1-70d6-4fa2-b1f6-fe393048a3f0';

      // Explicit joinCode takes priority (official 6-digit code even when invite is inst|<uuid>)
      expect(wardogsJoinCodeOf('490891', offUrl), '490891');
      // Fallback extracts community join code from invite URL when joinCode is empty (old cache rows)
      expect(wardogsJoinCodeOf('', commUrl), '7faa22df-98b9-41b0-a6af-f712644386a5');
      expect(wardogsJoinCodeOf('../bad', commUrl), '7faa22df-98b9-41b0-a6af-f712644386a5');

      final wdComm = ServerRow(
        name: 'Community',
        game: 'WARDOGS',
        invite: commUrl,
        joinCode: '7faa22df-98b9-41b0-a6af-f712644386a5',
        no: 0,
      );
      final wdOff = ServerRow(
        name: 'Official',
        game: 'WARDOGS',
        invite: offUrl,
        joinCode: '490891',
        no: 1,
      );
      final wdOff2 = ServerRow(
        name: 'Official 2',
        game: 'WARDOGS',
        invite: 'https://wardogserverlist.com/join?key=inst%7C99999999-70d6-4fa2-b1f6-fe393048a3f0',
        joinCode: '771643',
        no: 2,
      );
      final csRow = ServerRow(
        name: 'CS 1.6 Server',
        game: 'Counter-Strike 1.6',
        host: '198.51.100.1',
        port: 27015,
        no: 3,
      );
      final ottdRow = ServerRow(
        name: 'OpenTTD Invite',
        game: 'OpenTTD',
        invite: '+ABC123',
        no: 4,
      );

      expect(wdComm.displayAddress, '7faa22df-98b9-41b0-a6af-f712644386a5');
      expect(wdOff.displayAddress, '490891');
      expect(csRow.displayAddress, '198.51.100.1:27015');
      expect(csRow.wardogsJoinCode, isEmpty);
      expect(ottdRow.displayAddress, '+ABC123');
      expect(ottdRow.wardogsJoinCode, isEmpty);

      // IP column sort orders WARDOGS rows by Join Code consistently across sortRows, compareRows, reverseSortedByRows
      final sample = [wdComm, wdOff2, wdOff];
      final asc = sortRows(sample, 'ip', true, cat);
      expect(asc.map((r) => r.displayAddress).toList(), [
        '7faa22df-98b9-41b0-a6af-f712644386a5',
        '490891',
        '771643',
      ]);
      final byCmp = List.of(sample)..sort((a, b) => compareRows(a, b, 'ip', true, cat));
      expect(byCmp.map((r) => r.no).toList(), asc.map((r) => r.no).toList());
      final desc = sortRows(sample, 'ip', false, cat);
      final rev = reverseSortedByRows(asc, (r) => r, 'ip', cat);
      expect(rev.map((r) => r.no).toList(), desc.map((r) => r.no).toList());
    });

    test('wardogsServerDetail rejects mismatched data.id/serverId and coalesces forceRefresh singleflight requests', () async {
      final clock = FakeClock();
      final net = _AsyncWardogsNet(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      clearWardogsDetailCache(env, clearIdMap: true);

      // 1) Mismatched serverId / id in response is rejected and NOT cached.
      net.syncAnswers['https://api.wardogservers.com/v1/servers/req-server-1'] = HttpAnswer(
        200,
        Uint8List.fromList(utf8.encode(jsonEncode({
          'data': {
            'id': 'completely-different-inst',
            'serverId': 'other-server-999',
            'name': 'Wrong Server',
            'type': 'community',
            'region': 'eu-central',
            'players': 50,
            'maxPlayers': 100,
            'map': {'base': 'Ozeti', 'variant': 'Ozeti'},
            'attributes': {'Sky': 'str:DayClear'},
          },
        }))),
      );
      final mismatch = await wardogsServerDetail(env, 'req-server-1');
      expect(mismatch, isNull, reason: 'mismatched data.id/serverId must be rejected');

      // 2) forceRefresh: true still coalesces with an identical in-flight request (singleflight).
      final gate = Completer<HttpAnswer?>();
      var calls = 0;
      net.asyncHandler = (url) {
        calls++;
        return gate.future;
      };
      final f1 = wardogsServerDetail(env, 'req-server-2', forceRefresh: true);
      final f2 = wardogsServerDetail(env, 'req-server-2', forceRefresh: true);
      expect(calls, 1, reason: 'concurrent forceRefresh calls must coalesce into one HTTP request');
      gate.complete(HttpAnswer(
        200,
        Uint8List.fromList(utf8.encode(jsonEncode({
          'data': {
            'id': 'inst-2',
            'serverId': 'req-server-2',
            'name': 'Matched Server',
            'type': 'community',
            'region': 'eu-central',
            'players': 12,
            'maxPlayers': 100,
            'map': {'base': 'Ozeti', 'variant': 'Ozeti'},
            'attributes': {'Sky': 'str:DayClear'},
          },
        }))),
      ));
      final results = await Future.wait([f1, f2]);
      expect(results[0], isNotNull);
      expect(results[1], isNotNull);
      expect(results[0]!.record.joinCode, 'req-server-2');
      expect(results[1]!.record.joinCode, 'req-server-2');
      expect(calls, 1);

      // 3) onStatus reports 429 cleanly.
      int? seenStatus;
      net.asyncHandler = null;
      net.syncAnswers['https://api.wardogservers.com/v1/servers/req-server-429'] = HttpAnswer(429, Uint8List(0));
      final limited = await wardogsServerDetail(env, 'req-server-429', onStatus: (s) => seenStatus = s);
      expect(limited, isNull);
      expect(seenStatus, 429);
    });
  });
}

class _AsyncWardogsNet extends FakeNetwork {
  _AsyncWardogsNet(super.clock);
  final Map<String, HttpAnswer?> syncAnswers = {};
  Future<HttpAnswer?> Function(String url)? asyncHandler;

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    asked.add(url);
    if (asyncHandler != null) return asyncHandler!(url);
    return syncAnswers[url];
  }
}
