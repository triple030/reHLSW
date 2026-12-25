/// Catalog, icon, LAN identification, query, and RCON checks for manual-only Frostbite, Cfx.re, and A2S games.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final cat = shippedCatalog();
  final icons = GameIcons(cat);
  final iconDir = '${Directory.current.path}/../../assets/icons/games';
  bool iconExists(String n) => File('$iconDir/$n.png').existsSync();

  const manualKeys = <String>[
    'battlefield4',
    'conanexiles',
    'postscriptum',
    'redm',
    'sandstorm',
    'squad',
    'theforest',
  ];

  test('all 7 manual-only games load cleanly without an Internet master source', () {
    expect(cat.problems, isEmpty);
    for (final key in manualKeys) {
      final d = cat.byKey(key);
      expect(d, isNotNull, reason: 'missing $key');
      expect(d!.onlineSource, isEmpty, reason: '$key must not list on Internet masters');
      expect(hasInternetSource(d), isFalse, reason: '$key must not have an Internet source');
      expect(hasScanSource(cat, d), isFalse, reason: '$key must not have a scan source');
      expect(steamUrl(d, d.name, '198.51.100.10', 27015), isNull, reason: '$key must not emit steam://connect');
    }
  });

  test('every added game resolves to a shipped PNG icon', () {
    for (final key in manualKeys) {
      final d = cat.byKey(key)!;
      final name = icons.of(d.name);
      expect(name, isNotEmpty, reason: key);
      expect(iconExists(name), isTrue, reason: '$key -> $name.png');
      expect(icons.shown(d.name, '', iconExists), name, reason: key);
    }
    expect(icons.of('Battlefield 4'), 'bf4');
  });

  test('manual-only A2S games match their own AppID and never claim Half-Life or GMod on LAN', () {
    final goldsrcGroup = lanFamily(cat, 'goldsrc');
    const ownCases = <(String, int, String, int)>[
      ('conanexiles', 440900, 'conanexiles', 27015),
      ('postscriptum', 736220, 'postscriptum', 27165),
      ('sandstorm', 581320, 'sandstorm', 27131),
      ('squad', 393380, 'squad', 27165),
      ('theforest', 242760, 'theforest', 27016),
    ];
    for (final (key, appId, folder, port) in ownCases) {
      final rec = ServerRecord(
        name: 'Test $key',
        game: '',
        players: 4,
        max: 64,
        map: 'map1',
        pingMs: 12,
        host: '192.168.1.50',
        port: port,
        folder: folder,
        proto: 17,
        appId: appId,
        raw: ciMap<String>()
          ..['appid'] = '$appId'
          ..['folder'] = folder,
      );
      final (owner, sure) = lanOwnerSure(cat, goldsrcGroup, rec);
      expect(owner?.key, key, reason: key);
      expect(sure, isTrue, reason: key);
    }

    final hl = ServerRecord(
      name: 'HL LAN',
      game: '',
      players: 2,
      max: 16,
      map: 'crossfire',
      pingMs: 5,
      host: '192.168.1.20',
      port: 27015,
      folder: 'valve',
      proto: 48,
      appId: 70,
      raw: ciMap<String>()
        ..['appid'] = '70'
        ..['folder'] = 'valve'
        ..['proto'] = '48',
    );
    expect(lanOwnerSure(cat, goldsrcGroup, hl).$1?.key, 'halflife_steam');
  });

  test('RCON mappings resolve for Frostbite and Source RCON console games', () {
    final bf4 = rconSetFor(cat, cat.byKey('battlefield4'));
    expect(bf4, isNotNull);
    expect(bf4!.$2, 'BF3');
    expect(bf4.$1.protocol, 'BF3');
    expect(rconDefaultPortFor('battlefield4', bf4.$1), 47200);
    for (final key in const ['postscriptum', 'squad', 'sandstorm', 'conanexiles']) {
      final pair = rconSetFor(cat, cat.byKey(key));
      expect(pair, isNotNull, reason: key);
      expect(pair!.$2, 'SOURCE_RCON_CONSOLE', reason: key);
      expect(pair.$1.protocol, 'HL2', reason: key);
      expect(pair.$1.extraPort, isTrue, reason: key);
    }
    expect(rconDefaultPortFor('postscriptum', rconSetFor(cat, cat.byKey('postscriptum'))!.$1), 21114);
    expect(rconDefaultPortFor('sandstorm', rconSetFor(cat, cat.byKey('sandstorm'))!.$1), 27015);
    expect(rconSetFor(cat, cat.byKey('theforest')), isNull);
    expect(rconSetFor(cat, cat.byKey('redm')), isNull);
  });

  test('Battlefield 4 probes via Frostbite TCP and RedM probes via FiveM HTTP JSON', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final q = Queries(env);

    final bf4 = cat.byKey('battlefield4')!;
    const bf4Title = 'BF4 Locker 24/7';
    const bf4Ip = '198.51.100.91';
    final infoWords = ['OK', bf4Title, '32', '64', 'ConquestLarge0', 'MP_Prison', '0', '1', '2', '200', '300', '800', '', 'true', 'true', 'false'];
    net.tcpServer(
      bf4Ip,
      47200,
      FakeTcpServer(answer: (_) => RconClient.frostbitePacket(1 | 0x40000000, infoWords)),
    );
    final bf4Rec = await clock.run(() => q.probe(bf4, const Endpoint(bf4Ip, 47200)));
    expect(bf4Rec, isNotNull);
    expect(bf4Rec!.name, bf4Title);
    expect(bf4Rec.players, 32);
    expect(bf4Rec.max, 64);

    final redm = cat.byKey('redm')!;
    net.web['http://198.51.100.93:30120/dynamic.json'] = (_, _) => HttpAnswer(
      200,
      Uint8List.fromList(utf8.encode(jsonEncode({'hostname': 'Valentine RP', 'clients': 18, 'sv_maxclients': 64, 'mapname': 'rdr3'}))),
    );
    final rec = await clock.run(() => q.probe(redm, const Endpoint('198.51.100.93', 30120)));
    expect(rec, isNotNull);
    expect(rec!.name, 'Valentine RP');
    expect(rec.players, 18);
    expect(rec.max, 64);
  });
}
