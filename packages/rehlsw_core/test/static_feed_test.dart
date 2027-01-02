/// Unit tests for StaticFeed (v1 compact codec, bounded gunzip, SSRF/LAN rejection, ETag 304, 3-tier valveMaster priority).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const String _validKey = '0123456789ABCDEF0123456789ABCDEF';
const String _feedBase = 'https://lists.example.org/v1';

List<int> _a2sInfo(String name, String map, String folder, int appId) => [
      0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48,
      ...utf8.encode('$name\x00$map\x00$folder\x00Counter-Strike\x00'),
      appId & 0xFF, (appId >> 8) & 0xFF,
      5, 32, 0,
      0x64, 0x6C, 0, 1,
      ...utf8.encode('1.1.2.7\x00'),
    ];

List<int> _valve0x31Reply(List<Endpoint> eps) {
  final b = BytesBuilder()..add(const [0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A]);
  for (final e in eps) {
    b.add([...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF]);
  }
  b.add(const [0, 0, 0, 0, 0, 0]);
  return b.takeBytes();
}

void main() {
  final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  final cs16 = cat.byKey('counterstrike16')!;
  final now = DateTime.utc(2026, 12, 22, 15, 0, 0);

  group('URL validation and SSRF hardening', () {
    test('accepts clean https feed URLs and strips trailing slashes', () {
      expect(normalizeFeedUrl('https://lists.example.org/v1'), 'https://lists.example.org/v1');
      expect(normalizeFeedUrl('  https://lists.example.org/v1/  '), 'https://lists.example.org/v1');
      expect(feedGameUrl('https://lists.example.org/v1/', 'counterstrike16'), 'https://lists.example.org/v1/counterstrike16.json.gz');
    });

    test('rejects http, userinfo, query/fragment, private/loopback/local hosts, and traversal game keys', () {
      for (final bad in const <String>[
        '',
        '   ',
        'http://lists.example.org/v1',
        'ftp://lists.example.org/v1',
        'https://user:pass@lists.example.org/v1',
        'https://lists.example.org/v1?x=1',
        'https://lists.example.org/v1#frag',
        'https://localhost/v1',
        'https://sub.localhost/v1',
        'https://127.0.0.1/v1',
        'https://127.1/v1',
        'https://0x7f000001/v1',
        'https://10.0.0.1/v1',
        'https://172.16.0.1/v1',
        'https://192.168.1.1/v1',
        'https://169.254.169.254/v1',
        'https://100.64.0.1/v1',
        'https://[::1]/v1',
        'https://[fc00::1]/v1',
        'https://mybox.local/v1',
        'https://mybox.lan/v1',
        'https://lists.example.org/v1 with space',
      ]) {
        expect(normalizeFeedUrl(bad), isNull, reason: 'should reject $bad');
      }
      expect(normalizeFeedUrl('https://127.0.0.1:8443/v1', allowLocal: true), 'https://127.0.0.1:8443/v1');
      expect(feedGameUrl(_feedBase, '../secret'), isNull);
      expect(feedGameUrl(_feedBase, 'a/b'), isNull);
      expect(feedGameUrl(_feedBase, ''), isNull);
    });
  });

  group('v1 JSON codec and bounded gunzip', () {
    test('round-trips rows, omits zero/empty defaults on encode, and restores GoldSrc P48', () {
      final rows = <ServerRecord>[
        const ServerRecord(
          name: 'Public Dust2',
          game: 'Counter-Strike 1.6',
          players: 12,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '1.2.3.4',
          port: 27015,
          folder: 'cstrike',
          proto: 48,
          bots: 2,
          version: '1.1.2.7 (P48)',
          appId: 10,
        ),
        const ServerRecord(
          name: '',
          game: 'Counter-Strike 1.6',
          players: 0,
          max: 0,
          map: '',
          pingMs: 0,
          host: '8.8.4.4',
          port: 27015,
          queryPort: 27016,
          password: true,
        ),
      ];
      final jsonText = encodeStaticFeedJson(gameKey: cs16.key, rows: rows, updated: now);
      final rawDoc = jsonDecode(jsonText) as Map<String, Object?>;
      expect(rawDoc['v'], 1);
      expect(rawDoc['game'], 'counterstrike16');
      expect(rawDoc['updated'], '2026-12-22T15:00:00Z');
      final rawList = rawDoc['servers'] as List<Object?>;
      expect(rawList.length, 2);
      final second = rawList[1] as Map<String, Object?>;
      expect(second.containsKey('n'), isFalse, reason: 'empty name omitted');
      expect(second.containsKey('p'), isFalse, reason: 'zero players omitted');
      expect(second.containsKey('b'), isFalse, reason: 'zero bots omitted');
      expect(second['q'], 27016);
      expect(second['w'], 1);

      final gz = gzipJsonBytes(jsonText);
      final unpacked = boundedGunzip(gz);
      expect(unpacked, isNotNull);
      final snap = decodeStaticFeedJson(utf8.decode(unpacked!), cs16, now: now);
      expect(snap, isNotNull);
      expect(snap!.stale, isFalse);
      expect(snap.rows.length, 2);
      expect(snap.rows[0].host, '1.2.3.4');
      expect(snap.rows[0].port, 27015);
      expect(snap.rows[0].name, 'Public Dust2');
      expect(snap.rows[0].map, 'de_dust2');
      expect(snap.rows[0].players, 12);
      expect(snap.rows[0].max, 32);
      expect(snap.rows[0].bots, 2);
      expect(snap.rows[0].folder, 'cstrike');
      expect(snap.rows[0].appId, 10);
      expect(snap.rows[0].proto, 48);
      expect(snap.rows[0].version, '1.1.2.7 (P48)');
      expect(snap.rows[1].host, '8.8.4.4');
      expect(snap.rows[1].port, 27015);
      expect(snap.rows[1].queryPort, 27016);
      expect(snap.rows[1].password, isTrue);
      expect(snap.rows[1].players, 0);
    });

    test('StaticFeed.fetch preserves onlineSource, steamApp, and modes across async/isolate decode and steamRow stores neutral secure', () async {
      final ddd = cat.byKey('dinodday')!;
      final payload = jsonEncode(<String, Object?>{
        'v': 1,
        'game': ddd.key,
        'updated': '2026-12-22T15:00:00Z',
        'servers': <Map<String, Object?>>[
          {
            'a': '8.8.4.40:27015',
            'n': 'Dino Pub',
            'm': 'ddd_anzio',
            'p': 6,
            'x': 24,
            'g': 'dinodday',
            'i': 70000,
            't': 'koth',
            's': 1,
          },
        ],
      });
      final clock = FakeClock();
      final net = FakeNetwork(clock)
        ..web['$_feedBase/${ddd.key}.json.gz'] = (u, h) => HttpAnswer(200, gzipJsonBytes(payload));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now, useIsolate: false);
      final rows = await clock.run(() => feed.fetch(_feedBase, ddd));
      expect(rows, isNotNull);
      expect(rows, hasLength(1));
      final row = rows!.single;
      expect(row.mode, 'King of the Hill');
      expect(row.raw?['secure'], '1');
      expect(antiCheatOf(ddd, info: row), 'Valve Anti-Cheat');

      final apiRow = steamRow(cat.byKey('valheim')!, <String, Object?>{
        'addr': '8.8.4.41:2456',
        'name': '<i><color=#6a9f53>Miskatonic</color></i>',
        'map': '<b>Midgard</b>',
        'players': 3,
        'max_players': 10,
        'appid': 892970,
        'secure': true,
        'os': 'l',
      }, '')!;
      expect(apiRow.name, 'Miskatonic');
      expect(apiRow.map, 'Midgard');
      expect(apiRow.raw?['secure'], '1');
      expect(apiRow.raw?['os'], 'l');
      expect(antiCheatOf(cat.byKey('valheim'), info: apiRow), isEmpty);
    });

    test('strips poisoned LAN, loopback, link-local, multicast, and invalid port rows via targetOk', () {
      final poisoned = jsonEncode(<String, Object?>{
        'v': 1,
        'game': cs16.key,
        'updated': '2026-12-22T15:00:00Z',
        'servers': <Map<String, Object?>>[
          {'a': '127.0.0.1:27015', 'n': 'Loopback'},
          {'a': '10.0.0.5:27015', 'n': 'RFC1918 10'},
          {'a': '192.168.1.10:27015', 'n': 'RFC1918 192'},
          {'a': '172.16.4.2:27015', 'n': 'RFC1918 172'},
          {'a': '0.0.0.0:27015', 'n': 'Zero'},
          {'a': '169.254.1.2:27015', 'n': 'LinkLocal'},
          {'a': '100.64.0.1:27015', 'n': 'CGNAT'},
          {'a': '224.0.0.1:27015', 'n': 'Multicast'},
          {'a': '1.2.3.4:0', 'n': 'BadPort0'},
          {'a': '1.2.3.4:70000', 'n': 'BadPortHigh'},
          {'a': '1.2.3.4:27015', 'q': 99999, 'n': 'BadQueryPort'},
          {'a': '1.2.3.4:27015', 'n': 'Valid Public', 'm': 'de_dust2', 'p': 4, 'x': 16},
        ],
      });
      final snap = decodeStaticFeedJson(poisoned, cs16, now: now);
      expect(snap, isNotNull);
      expect(snap!.droppedInvalid, 11);
      expect(snap.rows.length, 1);
      expect(snap.rows.single.host, '1.2.3.4');
      expect(snap.rows.single.name, 'Valid Public');
    });

    test('rejects gzip bombs exceeding maxDecompressedBytes and allows payloads up to 48 MB', () {
      expect(staticFeedMaxCompressedBytes, 12 * 1024 * 1024);
      expect(staticFeedMaxDecompressedBytes, 48 * 1024 * 1024);

      // 20 MB of zeros is well under the 48 MB cap (DayZ raw JSON is ~30 MB).
      final okRaw = Uint8List(20 * 1024 * 1024);
      final okGz = Uint8List.fromList(GZipCodec(level: 1).encode(okRaw));
      expect(boundedGunzip(okGz, maxBytes: staticFeedMaxDecompressedBytes)?.length, okRaw.length);

      // 50 MB of zeros compresses to ~50 KB gzip payload and must be rejected.
      final bombRaw = Uint8List(50 * 1024 * 1024);
      final bombGz = Uint8List.fromList(GZipCodec(level: 1).encode(bombRaw));
      expect(bombGz.length, lessThan(512 * 1024));
      expect(boundedGunzip(bombGz, maxBytes: staticFeedMaxDecompressedBytes), isNull);
    });

    test('encodeStaticFeedGzipBytes streams JSON identical to encodeStaticFeedJson', () {
      final rows = <ServerRecord>[
        const ServerRecord(
          name: 'Quoted "Dust2" \\ Arena\tLine\nCtrl\x07\u2605',
          game: 'Counter-Strike 1.6',
          players: 18,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '1.2.3.4',
          port: 27015,
          folder: 'cstrike',
          proto: 48,
          bots: 2,
          version: '1.1.2.7 (P48)',
          appId: 10,
          raw: {'secure': '1', 'os': 'l', 'keywords': 'classic,"fast"'},
        ),
        const ServerRecord(
          name: 'Duplicate Port Should Be Deduped',
          game: 'Counter-Strike 1.6',
          players: 1,
          max: 16,
          map: 'de_nuke',
          pingMs: 0,
          host: '1.2.3.4',
          port: 27015,
        ),
        const ServerRecord(
          name: 'Private Should Be Dropped',
          game: 'Counter-Strike 1.6',
          players: 1,
          max: 16,
          map: 'de_nuke',
          pingMs: 0,
          host: '192.168.1.5',
          port: 27015,
        ),
        const ServerRecord(
          name: '',
          game: 'Counter-Strike 1.6',
          players: 0,
          max: 0,
          map: '',
          pingMs: 0,
          host: '8.8.4.4',
          port: 27015,
          queryPort: 27016,
          password: true,
        ),
        for (var i = 1; i <= 250; i++)
          ServerRecord(
            name: 'Bulk Server #$i',
            game: 'Counter-Strike 1.6',
            players: i % 32,
            max: 32,
            map: 'de_inferno',
            pingMs: 0,
            host: '8.8.${(i ~/ 250) + 1}.${(i % 250) + 1}',
            port: 27015 + (i % 10),
            folder: 'cstrike',
            appId: 10,
          ),
      ];

      final expectedJson = encodeStaticFeedJson(gameKey: cs16.key, rows: rows, updated: now);
      final streamedGz = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: rows, updated: now, level: 6);
      final unpacked = boundedGunzip(streamedGz);
      expect(unpacked, isNotNull);
      final streamedJson = utf8.decode(unpacked!);
      expect(streamedJson, expectedJson);

      final snapA = decodeStaticFeedJson(expectedJson, cs16, now: now)!;
      final snapB = decodeStaticFeedJson(streamedJson, cs16, now: now)!;
      expect(snapB.rows.length, snapA.rows.length);
      expect(snapB.rows.first.name, snapA.rows.first.name);
      expect(snapB.rows.last.host, snapA.rows.last.host);
    });

    test('decodes s/o/k metadata and populates raw so strictOk works on Web Lite (left4dead vs left4dead2)', () {
      final l4d1 = cat.byKey('left4dead')!;
      final l4d2 = cat.byKey('left4dead2')!;
      const l4d1Row = ServerRecord(
        name: 'L4D1 Classic',
        game: 'Left 4 Dead',
        players: 4,
        max: 4,
        map: 'l4d_hospital01_apartment',
        pingMs: 0,
        host: '8.8.4.10',
        port: 27015,
        folder: 'left4dead',
        appId: 500,
        version: '1.0.4.1',
        raw: {'secure': '1', 'os': 'l', 'keywords': 'coop,campaign'},
      );
      const l4d2Row = ServerRecord(
        name: 'L4D2 Versus',
        game: 'Left 4 Dead 2',
        players: 8,
        max: 8,
        map: 'c1m1_hotel',
        pingMs: 0,
        host: '8.8.4.11',
        port: 27015,
        folder: 'left4dead2',
        appId: 550,
        version: '2.2.4.1',
        raw: {'secure': '1', 'os': 'w', 'keywords': 'versus'},
      );
      final jsonText = encodeStaticFeedJson(gameKey: l4d1.key, rows: const [l4d1Row, l4d2Row], updated: now);
      final snap = decodeStaticFeedJson(jsonText, l4d1, now: now)!;
      expect(snap.rows, hasLength(2));
      expect(snap.rows[0].raw?['secure'], '1');
      expect(snap.rows[0].raw?['os'], 'l');
      expect(snap.rows[0].raw?['keywords'], 'coop,campaign');
      expect(snap.rows[0].raw?['appid'], '500');
      expect(snap.rows[0].raw?['folder'], 'left4dead');
      expect(strictOk(cat, l4d1, snap.rows[0]), isTrue);
      expect(listKeeps(cat, l4d1, snap.rows[0]), isTrue);
      // Left 4 Dead 2 row must be rejected by Left 4 Dead strict filter and kept by Left 4 Dead 2.
      expect(strictOk(cat, l4d1, snap.rows[1]), isFalse);
      expect(listKeeps(cat, l4d1, snap.rows[1]), isFalse);
      expect(listKeeps(cat, l4d2, snap.rows[1]), isTrue);
    });

    test('maps s=1 to VAC for Steam feed games only, never non-Steam classic games', () {
      final steamRow = decodeFeedRow(cs16, <String, Object?>{
        'a': '8.8.4.20:27015',
        'n': 'VAC Server',
        'm': 'de_dust2',
        'p': 10,
        'x': 20,
        'g': 'cstrike',
        'i': 10,
        'v': '1.1.2.7',
        's': 1,
      })!;
      expect(steamRow.raw?['secure'], '1');
      expect(steamRow.raw?['vac'], isNull);
      expect(antiCheatOf(cs16, info: steamRow), 'Valve Anti-Cheat');
      final steamLive = LiveResult()..info = steamRow;
      expect(addOnsOf(cat, cs16, steamLive)['AntiCheatTool'], contains('Valve Anti-Cheat'));
      expect(detailLines(cat, cs16, steamLive), contains(('Anticheat', 'Valve Anti-Cheat')));

      // Raw secure=1 without vac key still resolves to VAC for Steam/Valve games.
      final secureOnlySteam = ServerRecord(
        name: 'Secure Only Steam',
        game: cs16.name,
        players: 4,
        max: 16,
        map: 'de_dust2',
        pingMs: 0,
        host: '8.8.4.21',
        port: 27015,
        raw: const <String, String>{'secure': '1'},
      );
      expect(addOnsOf(cat, cs16, LiveResult()..info = secureOnlySteam)['AntiCheatTool'], contains('Valve Anti-Cheat'));

      // Non-Steam classic games with s=1 keep raw['secure'] = '1' without falsely reporting VAC.
      for (final key in const <String>['quake3', 'halflife_won', 'ut99']) {
        final d = cat.byKey(key)!;
        final classicRow = decodeFeedRow(d, <String, Object?>{
          'a': '8.8.4.30:27960',
          'n': 'Classic $key',
          'm': 'dm1',
          'p': 4,
          'x': 16,
          's': 1,
        })!;
        expect(classicRow.raw?['secure'], '1', reason: key);
        expect(classicRow.raw?['vac'], isNull, reason: key);
        final classicLive = LiveResult()..info = classicRow;
        expect(addOnsOf(cat, d, classicLive)['AntiCheatTool'] ?? const <String>[], isNot(contains('Valve Anti-Cheat')), reason: key);
      }

      // Encoding a live A2S record with vac='1' writes compact s=1.
      final encoded = encodeFeedRow(
        ServerRecord(
          name: 'Live VAC',
          game: cs16.name,
          players: 2,
          max: 16,
          map: 'de_dust2',
          pingMs: 25,
          host: '8.8.4.22',
          port: 27015,
          raw: const <String, String>{'vac': '1'},
        ),
      );
      expect(encoded?['s'], 1);
    });

    test('WARDOGS detailLines omits bogus Limits, AddOns, and Anticheat None entries', () {
      final wd = cat.byKey('wardogs')!;
      final rec = ServerRecord(
        name: 'EU WARDOGS',
        game: wd.name,
        gameKey: wd.key,
        players: 60,
        max: 100,
        map: 'Ozeti',
        mode: 'KOTH',
        version: 'Community',
        pingMs: 0,
        host: '',
        port: 0,
        invite: 'https://wardogserverlist.com/join?key=id%7Cabc123',
      );
      final live = LiveResult()
        ..info = rec
        ..rules = const <(String, String)>[('Weather', 'Clear, midday')];
      final lines = detailLines(cat, wd, live);
      expect(lines, const <(String, String)>[('Version', 'Community'), ('Mode', 'KOTH')]);
    });

    test('rejects snapshots older than 24 hours', () {
      final oldJson = encodeStaticFeedJson(
        gameKey: cs16.key,
        rows: const [
          ServerRecord(name: 'Old', game: 'Counter-Strike 1.6', players: 1, max: 16, map: 'de_dust2', pingMs: 0, host: '1.2.3.4', port: 27015),
        ],
        updated: now.subtract(const Duration(hours: 25)),
      );
      final snap = decodeStaticFeedJson(oldJson, cs16, now: now);
      expect(snap, isNotNull);
      expect(snap!.stale, isTrue);
    });
  });

  group('StaticFeed HTTP client and ETag caching', () {
    test('uses ETag / If-None-Match 304 cache and rejects gzip bomb or stale responses', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var currentWall = now;
      final seenHeaders = <Map<String, String>>[];
      final payload = gzipJsonBytes(
        encodeStaticFeedJson(
          gameKey: cs16.key,
          rows: const [
            ServerRecord(name: 'Feed Server', game: 'Counter-Strike 1.6', players: 5, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.1', port: 27015),
          ],
          updated: now,
        ),
      );
      net.webAll = (url, headers) {
        seenHeaders.add(Map.of(headers));
        if (headers['if-none-match'] == '"abc123"') {
          return HttpAnswer(304, Uint8List(0), headers: const {'etag': '"abc123"'});
        }
        return HttpAnswer(200, payload, headers: const {'etag': '"abc123"', 'content-encoding': 'gzip'});
      };
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => currentWall);

      final first = await feed.fetch(_feedBase, cs16);
      expect(first, isNotNull);
      expect(first!.length, 1);
      expect(first.single.host, '8.8.4.1');
      expect(seenHeaders.length, 1);
      expect(seenHeaders.first.containsKey('if-none-match'), isFalse);

      // Within the 3-minute local freshness TTL, no HTTP request is sent.
      currentWall = now.add(const Duration(minutes: 2));
      final freshCached = await feed.fetch(_feedBase, cs16);
      expect(freshCached, isNotNull);
      expect(freshCached!.single.host, '8.8.4.1');
      expect(seenHeaders.length, 1);

      // forceRefresh bypasses the freshness TTL and sends If-None-Match.
      final forced = await feed.fetch(_feedBase, cs16, forceRefresh: true);
      expect(forced, isNotNull);
      expect(forced!.single.host, '8.8.4.1');
      expect(seenHeaders.length, 2);
      expect(seenHeaders[1]['if-none-match'], '"abc123"');

      // After the 3-minute TTL expires, If-None-Match is sent automatically.
      currentWall = now.add(const Duration(minutes: 6));
      final afterTtl = await feed.fetch(_feedBase, cs16);
      expect(afterTtl, isNotNull);
      expect(afterTtl!.single.host, '8.8.4.1');
      expect(seenHeaders.length, 3);
      expect(seenHeaders[2]['if-none-match'], '"abc123"');

      // After 25h, cached 304 snapshot is treated as stale and rejected.
      currentWall = now.add(const Duration(hours: 25));
      final staleRes = await feed.fetch(_feedBase, cs16);
      expect(staleRes, isNull);
      expect(feed.lastStop, contains('stale'));

      // Gzip bomb exceeding 48 MB from remote server is rejected cleanly.
      final bombGz = Uint8List.fromList(GZipCodec(level: 1).encode(Uint8List(50 * 1024 * 1024)));
      net.webAll = (_, __) => HttpAnswer(200, bombGz, headers: const {'content-encoding': 'gzip'});
      currentWall = now;
      final bombRes = await feed.fetch(_feedBase, cs16);
      expect(bombRes, isNull);
      expect(feed.lastStop, contains('gzip'));
    });

    test('caps in-memory feed cache at 8 entries with LRU eviction', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final fetchedUrls = <String>[];
      net.webAll = (url, _) {
        fetchedUrls.add(url);
        final key = url.split('/').last.replaceAll('.json.gz', '');
        final gz = encodeStaticFeedGzipBytes(
          gameKey: key,
          rows: const [
            ServerRecord(name: 'Srv', game: 'G', players: 1, max: 16, map: 'm', pingMs: 0, host: '8.8.4.1', port: 27015),
          ],
          updated: now,
        );
        return HttpAnswer(200, gz, headers: {'etag': '"$key"', 'content-encoding': 'gzip'});
      };
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now);
      final games = cat.games.where((g) => feedGameUrl(_feedBase, g.key) != null).take(9).toList();
      expect(games.length, 9);

      for (var i = 0; i < 8; i++) {
        expect(await feed.fetch(_feedBase, games[i]), isNotNull);
      }
      expect(fetchedUrls.length, 8);

      // Touch game0 so game1 becomes the least recently used entry.
      expect(await feed.fetch(_feedBase, games[0]), isNotNull);
      expect(fetchedUrls.length, 8);

      // Fetching game8 evicts game1, keeping game0 and game8 cached.
      expect(await feed.fetch(_feedBase, games[8]), isNotNull);
      expect(fetchedUrls.length, 9);

      expect(await feed.fetch(_feedBase, games[0]), isNotNull);
      expect(await feed.fetch(_feedBase, games[8]), isNotNull);
      expect(fetchedUrls.length, 9, reason: 'LRU touch kept game0 cached');

      expect(await feed.fetch(_feedBase, games[1]), isNotNull);
      expect(fetchedUrls.length, 10, reason: 'game1 was evicted and required a new HTTP call');
    });

    test('testStaticFeed reports OK for valid index.json.gz and FAIL for invalid/404', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.names['lists.example.org'] = '93.184.216.34';
      final idxGz = gzipJsonBytes(jsonEncode({'v': 1, 'updated': '2026-12-22T15:00:00Z', 'games': {'counterstrike16': {'count': 10}}}));
      net.webAll = (url, _) => url == '$_feedBase/index.json.gz' ? HttpAnswer(200, idxGz, headers: const {'content-encoding': 'gzip'}) : HttpAnswer(404, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);

      final ok = await testStaticFeed(env, _feedBase);
      expect(ok.ok, isTrue);
      expect(ok.count, 1);
      expect(ok.formatLine(), contains('[OK]'));

      final badScheme = await testStaticFeed(env, 'http://lists.example.org/v1');
      expect(badScheme.ok, isFalse);
    });
  });

  group('3-tier priority in valveMaster', () {
    test('Tier 1: user steamKey takes priority over feedUrl', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final askedUrls = <String>[];
      net.webAll = (url, _) {
        askedUrls.add(url);
        if (url.startsWith(steamApiUrl)) {
          return HttpAnswer(
            200,
            Uint8List.fromList(
              utf8.encode(
                jsonEncode({
                  'response': {
                    'servers': [
                      {'addr': '8.8.4.10:27015', 'gameport': 27015, 'name': 'From API', 'map': 'de_dust2', 'gamedir': 'cstrike', 'appid': 10, 'players': 5, 'max_players': 32, 'version': '1.1.2.7'},
                    ],
                  },
                }),
              ),
            ),
          );
        }
        return null;
      };
      net.udpServer('8.8.4.10', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('From API', 'de_dust2', 'cstrike', 10)]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        steam: SteamApi(env),
        steamKey: _validKey,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, __) => const [],
      );
      final res = await clock.run(() => valveMaster(ctx, cs16, 'valve:appid=10'));
      expect(res.rows.map((r) => r.host), contains('8.8.4.10'));
      expect(askedUrls.any((u) => u.startsWith(steamApiUrl)), isTrue);
      expect(askedUrls.any((u) => u.startsWith(_feedBase)), isFalse);
    });

    test('Tier 2: feedUrl used when steamKey is empty, probes servers, skips Steam Web API', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final askedUrls = <String>[];
      final feedPayload = gzipJsonBytes(
        encodeStaticFeedJson(
          gameKey: cs16.key,
          rows: const [
            ServerRecord(name: 'From Feed', game: 'Counter-Strike 1.6', players: 8, max: 32, map: 'de_inferno', pingMs: 0, host: '8.8.4.20', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
          ],
          updated: now,
        ),
      );
      net.webAll = (url, _) {
        askedUrls.add(url);
        if (url == '$_feedBase/counterstrike16.json.gz') {
          return HttpAnswer(200, feedPayload, headers: const {'etag': '"e1"', 'content-encoding': 'gzip'});
        }
        return null;
      };
      net.udpServer('8.8.4.20', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('From Feed', 'de_inferno', 'cstrike', 10)]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        steam: SteamApi(env),
        steamKey: '',
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, __) => const [],
      );
      final res = await clock.run(() => valveMaster(ctx, cs16, 'valve:appid=10'));
      expect(res.rows.map((r) => r.host), contains('8.8.4.20'));
      expect(askedUrls, ['$_feedBase/counterstrike16.json.gz']);
      expect(askedUrls.any((u) => u.startsWith(steamApiUrl)), isFalse);
    });

    test('Tier 3: falls back to community 0x31 masters when feedUrl returns 404', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.names['ms.example.org'] = '9.9.9.1';
      net.webAll = (_, __) => HttpAnswer(404, Uint8List(0));
      final m = net.udpServer('9.9.9.1', 27011);
      m.onPrefix(const [0x31, 0xFF], [_valve0x31Reply(const [Endpoint('8.8.4.30', 27015)])]);
      net.udpServer('8.8.4.30', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Community Server', 'de_nuke', 'cstrike', 10)]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        steamKey: '',
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (slot, defaults) => slot == 'valve' ? const ['ms.example.org/27011'] : defaults,
      );
      final res = await clock.run(() => valveMaster(ctx, cs16, 'valve:appid=10'));
      expect(res.rows.map((r) => r.host), contains('8.8.4.30'));
    });
  });

  group('Shared remote banlist (fetchBanList and BanList remote layer)', () {
    test('defaultSteamFeedUrl is active and feedBanListUrl enforces HTTPS/SSRF rules', () {
      expect(defaultSteamFeedUrl, 'https://master.rehlsw.workers.dev/v1');
      expect(feedBanListUrl('https://lists.example.org/v1/'), 'https://lists.example.org/v1/banlist.tsv.gz');
      expect(feedBanListUrl('http://lists.example.org/v1'), isNull);
      expect(feedBanListUrl('https://127.0.0.1/v1'), isNull);
      expect(feedBanListUrl('https://127.0.0.1/v1', allowLocal: true), 'https://127.0.0.1/v1/banlist.tsv.gz');
    });

    test('fetchBanList handles gzip, plain edge-decoded TSV, ETag 304, bombs, bad header, and fail-open errors', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final tsv = '$banListVersion\n'
          '# ip\tport\treason\tfirst\tlast\tevidence\n'
          '198.51.100.7\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\t3/3 changed\n';
      final gz = Uint8List.fromList(GZipCodec(level: 9).encode(utf8.encode(tsv)));
      final seenHeaders = <Map<String, String>>[];
      net.webAll = (url, headers) {
        if (url != '$_feedBase/banlist.tsv.gz') return HttpAnswer(404, Uint8List(0));
        seenHeaders.add(Map.of(headers));
        if (headers['if-none-match'] == '"b1"') {
          return HttpAnswer(304, Uint8List(0), headers: const {'etag': '"b1"'});
        }
        return HttpAnswer(200, gz, headers: const {'etag': '"b1"', 'content-encoding': 'gzip'});
      };
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now);

      final first = await feed.fetchBanList(_feedBase);
      expect(first, tsv);
      expect(seenHeaders.first.containsKey('if-none-match'), isFalse);

      // ETag 304 returns cached TSV text.
      final second = await feed.fetchBanList(_feedBase);
      expect(second, tsv);
      expect(seenHeaders[1]['if-none-match'], '"b1"');

      // Plain edge-decoded TSV works when content-encoding is absent.
      feed.clearCache();
      net.webAll = (_, __) => HttpAnswer(200, Uint8List.fromList(utf8.encode(tsv)));
      expect(await feed.fetchBanList(_feedBase), tsv);

      // Gzip bomb exceeding 4 MB decompressed cap is rejected.
      feed.clearCache();
      final bombGz = Uint8List.fromList(GZipCodec(level: 9).encode(Uint8List(5 * 1024 * 1024)));
      net.webAll = (_, __) => HttpAnswer(200, bombGz, headers: const {'content-encoding': 'gzip'});
      expect(await feed.fetchBanList(_feedBase), isNull);
      expect(feed.lastStop, contains('gzip'));

      // Invalid header is rejected.
      net.webAll = (_, __) => HttpAnswer(200, Uint8List.fromList(utf8.encode('not a banlist\n')));
      expect(await feed.fetchBanList(_feedBase), isNull);
      expect(feed.lastStop, contains('header'));

      // Offline / 404 / 500 fail open with null.
      net.webAll = (_, __) => HttpAnswer(404, Uint8List(0));
      expect(await feed.fetchBanList(_feedBase), isNull);
      net.webAll = (_, __) => null;
      expect(await feed.fetchBanList(_feedBase), isNull);

      // seedBanListCache primes ETag after restart so the first request gets 304.
      final restarted = StaticFeed(env, wallNow: () => now);
      restarted.seedBanListCache(_feedBase, etag: '"persisted-tag"', text: tsv);
      expect(restarted.banListEtag(_feedBase), '"persisted-tag"');
      final restartHeaders = <Map<String, String>>[];
      net.webAll = (_, headers) {
        restartHeaders.add(Map.of(headers));
        return HttpAnswer(304, Uint8List(0), headers: const {'etag': '"persisted-tag"'});
      };
      expect(await restarted.fetchBanList(_feedBase), tsv);
      expect(restartHeaders.single['if-none-match'], '"persisted-tag"');
    });

    test('BanList.loadRemoteText keeps remote separate from banlist.tsv and honors allow-list and unban', () {
      final store = MemoryTextStore()
        ..files['banlist-allow.txt'] = '8.8.4.20:27015 whitelisted by user\n';
      final bans = BanList(store, now: () => now);
      final tsv = '$banListVersion\n'
          '8.8.4.10\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tev\n'
          '8.8.4.11\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tev\n'
          '8.8.4.20\t27015\t$cloneBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tev\n';

      expect(bans.loadRemoteText(tsv), 3);
      expect(bans.remoteCount, 3);
      expect(bans.count, 0, reason: 'remote bans do not inflate local ban count');
      expect(bans.isBanned('8.8.4.10', 27015), isTrue);
      expect(bans.why('8.8.4.10', 27015), 'shared: $mirrorBan');
      expect(bans.isBanned('8.8.4.11', 27099), isTrue, reason: 'whole-IP remote ban');
      expect(bans.why('8.8.4.11', 27099), 'shared: 3 ports proven fake');

      // Allow-list always wins over remote bans.
      expect(bans.isAllowed('8.8.4.20', 27015), isTrue);
      expect(bans.isBanned('8.8.4.20', 27015), isFalse);
      expect(bans.why('8.8.4.20', 27015), isNull);

      // Local save() never persists remote entries into banlist.tsv.
      bans.save();
      expect(store.files['banlist.tsv'], isNot(contains('8.8.4.10')));
      expect(store.files['banlist.tsv'], isNot(contains('8.8.4.11')));

      // Unbanning a remote-banned server adds it to banlist-allow.txt and persists across restarts.
      expect(bans.unban('8.8.4.10', 27015), isTrue);
      expect(bans.isBanned('8.8.4.10', 27015), isFalse);
      expect(store.files['banlist-allow.txt'], contains('8.8.4.10:27015'));

      final reloaded = BanList(store, now: () => now)..loadRemoteText(tsv);
      expect(reloaded.isBanned('8.8.4.10', 27015), isFalse);
      expect(reloaded.isBanned('8.8.4.11', 27099), isTrue);

      reloaded.clearRemote();
      expect(reloaded.remoteCount, 0);
      expect(reloaded.isBanned('8.8.4.11', 27099), isFalse);
    });

    test('v3 per-game remote banlist scopes whole-IP bans per game, accepts 6-col format, and keeps v2 + allow-list working', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final v3Tsv = '$banListV3Version\n'
          '# game\tip\tport\treason\tfirst\tlast\tevidence\n'
          'counterstrike16\t8.8.4.50\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          '*\t8.8.4.51\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\t3/3 changed\n'
          'BAD_GAME\t8.8.4.52\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t8.8.4.53\t27015\t\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t8.8.4.54\t27015\t$cloneBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n';
      final gz = Uint8List.fromList(GZipCodec(level: 9).encode(utf8.encode(v3Tsv)));
      net.webAll = (url, _) => url == '$_feedBase/banlist.tsv.gz'
          ? HttpAnswer(200, gz, headers: const {'etag': '"v3-1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now);
      final fetched = await feed.fetchBanList(_feedBase);
      expect(fetched, v3Tsv);

      final store = MemoryTextStore()..files['banlist-allow.txt'] = '8.8.4.54:27015 allowed by user\n';
      final bans = BanList(store, now: () => now);
      expect(bans.loadRemoteText(fetched!), 3, reason: 'invalid game key and empty reason lines are skipped');
      expect(bans.remoteCount, 3);

      // counterstrike16 whole-IP ban blocks counterstrike16 only.
      expect(bans.isBanned('8.8.4.50', 27015, game: 'counterstrike16'), isTrue);
      expect(bans.isBanned('8.8.4.50', 27099, game: 'counterstrike16'), isTrue);
      expect(bans.why('8.8.4.50', 27015, game: 'counterstrike16'), 'shared: 3 ports proven fake');
      expect(bans.isBanned('8.8.4.50', 27015, game: 'halflife_steam'), isFalse);
      expect(bans.isBanned('8.8.4.50', 27015, game: 'teamfortress2'), isFalse);
      expect(bans.isBanned('8.8.4.50', 27015, game: 'cs_source'), isFalse);
      expect(bans.isBanned('8.8.4.50', 27015), isFalse);
      expect(bans.why('8.8.4.50', 27015, game: 'halflife_steam'), isNull);

      // Global '*' ban blocks every game and empty game lookups.
      expect(bans.isBanned('8.8.4.51', 27015, game: 'counterstrike16'), isTrue);
      expect(bans.isBanned('8.8.4.51', 27015, game: 'halflife_steam'), isTrue);
      expect(bans.isBanned('8.8.4.51', 27015), isTrue);

      // banlist-allow.txt always overrides v3 remote bans.
      expect(bans.isBanned('8.8.4.54', 27015, game: 'counterstrike16'), isFalse);
      expect(bans.why('8.8.4.54', 27015, game: 'counterstrike16'), isNull);

      // unban removes matching remote entry and persists to banlist-allow.txt.
      expect(bans.unban('8.8.4.50', 27015, game: 'counterstrike16'), isTrue);
      expect(bans.isBanned('8.8.4.50', 27015, game: 'counterstrike16'), isFalse);
      expect(bans.isBanned('8.8.4.50', 27016, game: 'counterstrike16'), isTrue, reason: 'other port stays banned');
      expect(store.files['banlist-allow.txt'], contains('8.8.4.50:27015'));

      // v2 format still loads as global '*' and replaces the remote layer.
      final v2Tsv = '$banListVersion\n'
          '8.8.4.60\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tev\n';
      expect(bans.loadRemoteText(v2Tsv), 1);
      expect(bans.isBanned('8.8.4.60', 27015, game: 'halflife_steam'), isTrue);
      expect(bans.isBanned('8.8.4.50', 27016, game: 'counterstrike16'), isFalse);
    });
  });

  group('Multi-part valve: deduplication and per-game ban scoping in InternetLists', () {
    test('multi-part valve: game (counterstrike16) fetches feed once, probes once, and counts leftOut/SourceBook once', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final hl = cat.byKey('halflife_steam')!;
      expect(cs16.onlineSource, 'valve:appid=10;valve:gamedir=cstrike');

      final feedUrls = <String>[];
      final csFeedPayload = gzipJsonBytes(
        encodeStaticFeedJson(
          gameKey: cs16.key,
          rows: const [
            ServerRecord(name: 'Legit CS 1.6', game: 'Counter-Strike 1.6', players: 12, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.70', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
            ServerRecord(name: 'Fake 255 Mirror', game: 'Counter-Strike 1.6', players: 0, max: 255, map: 'de_dust2', pingMs: 0, host: '8.8.4.71', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
            ServerRecord(name: 'CS Banned Host', game: 'Counter-Strike 1.6', players: 10, max: 32, map: 'de_inferno', pingMs: 0, host: '8.8.4.72', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
          ],
          updated: now,
        ),
      );
      final hlFeedPayload = gzipJsonBytes(
        encodeStaticFeedJson(
          gameKey: hl.key,
          rows: const [
            ServerRecord(name: 'HL on Same IP', game: 'Half-Life (Steam)', players: 6, max: 16, map: 'crossfire', pingMs: 0, host: '8.8.4.72', port: 27016, folder: 'valve', appId: 70, version: '1.1.2.2'),
          ],
          updated: now,
        ),
      );
      net.webAll = (url, _) {
        feedUrls.add(url);
        if (url == '$_feedBase/counterstrike16.json.gz') {
          return HttpAnswer(200, csFeedPayload, headers: const {'etag': '"cs1"', 'content-encoding': 'gzip'});
        }
        if (url == '$_feedBase/halflife_steam.json.gz') {
          return HttpAnswer(200, hlFeedPayload, headers: const {'etag': '"hl1"', 'content-encoding': 'gzip'});
        }
        return HttpAnswer(404, Uint8List(0));
      };
      final legitSrv = net.udpServer('8.8.4.70', 27015)..onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Legit CS 1.6', 'de_dust2', 'cstrike', 10)]);
      net.udpServer('8.8.4.72', 27016).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('HL on Same IP', 'crossfire', 'valve', 70)]);

      final bans = BanList(null, now: () => now)
        ..loadRemoteText('$banListV3Version\n'
            'counterstrike16\t8.8.4.72\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final lists = InternetLists(
        env,
        bans: bans,
        feedUrl: _feedBase,
        feed: StaticFeed(env, wallNow: () => now),
      );

      var lastAsked = 0;
      var lastAnswered = 0;
      final csRes = await clock.run(() => lists.list(
            cs16,
            off: const {'ms.cs16.net', 'master1.cs16.net', 'ms.gs4u.net', 'ms.goldsrc.ru', 'master.hlmaster.net'},
            progress: (a, n) {
              lastAsked = a;
              lastAnswered = n;
            },
          ));
      expect(feedUrls.where((u) => u == '$_feedBase/counterstrike16.json.gz').length, 1, reason: 'static feed fetched once');
      expect(csRes.rows.map((r) => '${r.host}:${r.port}'), ['8.8.4.70:27015']);
      expect(csRes.leftOut, 2, reason: 'each fake counted once, never 2x');
      expect(csRes.fakeLog.length, 2);
      final steamSrc = csRes.sources.singleWhere((s) => s.name == 'Steam');
      expect(steamSrc.count, 3, reason: 'SourceBook count recorded once');
      expect(steamSrc.fakes, 2, reason: 'SourceBook fakes recorded once');
      expect((lastAsked, lastAnswered), (1, 1), reason: 'only 1 kept server probed once');
      // Legit server received exactly 1 A2S_INFO (0x54) probe, never 2.
      final a2sInfoProbes = legitSrv.got.where((p) => p.length >= 5 && p[4] == 0x54).length;
      expect(a2sInfoProbes, 1);

      // Scanning Half-Life (Steam) on the same IP 8.8.4.72 must NOT be blocked by the counterstrike16 whole-IP ban.
      final hlRes = await clock.run(() => lists.list(hl, off: const {'ms.cs16.net', 'master1.cs16.net', 'ms.gs4u.net', 'ms.goldsrc.ru', 'master.hlmaster.net'}));
      expect(hlRes.rows.map((r) => '${r.host}:${r.port}'), ['8.8.4.72:27016']);
      expect(hlRes.leftOut, 0);
    });
  });

  group('StaticFeed fast startup streaming and farm sampling optimizations', () {
    test('static feed streams perIp <= 2 servers to found concurrently with sampleFarms and never double-probes them', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final feedRows = <ServerRecord>[
        // Silent 65-port farm suspect causes sampleFarms to wait on 8 UDP timeouts.
        for (var i = 0; i < 65; i++)
          ServerRecord(
            name: 'Silent Farm $i',
            game: 'Counter-Strike 1.6',
            players: 10,
            max: 32,
            map: 'de_dust2',
            pingMs: 0,
            host: '9.9.9.9',
            port: 27100 + i,
            folder: 'cstrike',
            appId: 10,
            version: '1.1.2.7',
          ),
        // Small-IP real servers (perIp = 1 and perIp = 2) that answer A2S immediately.
        const ServerRecord(name: 'Small Single', game: 'Counter-Strike 1.6', players: 8, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.80', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
        const ServerRecord(name: 'Small Pair A', game: 'Counter-Strike 1.6', players: 6, max: 32, map: 'de_nuke', pingMs: 0, host: '8.8.4.81', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
        const ServerRecord(name: 'Small Pair B', game: 'Counter-Strike 1.6', players: 4, max: 32, map: 'de_inferno', pingMs: 0, host: '8.8.4.81', port: 27016, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
        // Single-row GoldSrc fake (255 slots) must not be probed early or streamed.
        const ServerRecord(name: 'Fake 255', game: 'Counter-Strike 1.6', players: 0, max: 255, map: 'de_dust2', pingMs: 0, host: '8.8.4.82', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
      ];
      final payload = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: feedRows, updated: now);
      net.webAll = (url, _) => url == '$_feedBase/counterstrike16.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"fast1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));

      final s1 = net.udpServer('8.8.4.80', 27015)..onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Small Single', 'de_dust2', 'cstrike', 10)]);
      final s2 = net.udpServer('8.8.4.81', 27015)..onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Small Pair A', 'de_nuke', 'cstrike', 10)]);
      final s3 = net.udpServer('8.8.4.81', 27016)..onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Small Pair B', 'de_inferno', 'cstrike', 10)]);
      final fakeSrv = net.udpServer('8.8.4.82', 27015)..onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Fake 255', 'de_dust2', 'cstrike', 10)]);

      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, __) => const [],
      );
      final foundAt = <String, int>{};
      var listedAt = -1;
      final res = await clock.run(
        () => valveMaster(
          ctx,
          cs16,
          cs16.onlineSource,
          MasterRun(
            listed: (_) {
              if (listedAt < 0) listedAt = clock.nowMs();
            },
            found: (f) => foundAt['${f.host}:${f.port}'] = clock.nowMs(),
          ),
        ),
        limitMs: 3600000,
      );

      expect(listedAt, lessThan(100), reason: 'listed fires immediately after feed parse + banlist without waiting on sampleFarms');
      expect(foundAt.keys.toSet(), {'8.8.4.80:27015', '8.8.4.81:27015', '8.8.4.81:27016'});
      for (final entry in foundAt.entries) {
        expect(entry.value, lessThan(1000), reason: '${entry.key} must stream in under 1 second concurrently with sampleFarms');
      }
      expect(s1.got.where((p) => p.length >= 5 && p[4] == 0x54).length, 1, reason: 'never double-probed');
      expect(s2.got.where((p) => p.length >= 5 && p[4] == 0x54).length, 1, reason: 'never double-probed');
      expect(s3.got.where((p) => p.length >= 5 && p[4] == 0x54).length, 1, reason: 'never double-probed');
      expect(fakeSrv.got, isEmpty, reason: 'single-row fake never probed early');

      final byAddr = {for (final r in res.rows) '${r.host}:${r.port}': r};
      expect(byAddr['8.8.4.80:27015']?.pingMs, greaterThan(0));
      expect(byAddr['8.8.4.81:27015']?.pingMs, greaterThan(0));
      expect(byAddr['8.8.4.81:27016']?.pingMs, greaterThan(0));
      expect(byAddr.containsKey('8.8.4.82:27015'), isFalse);
    });

    test('sampleFarms sends 0 UDP packets to farm IPs already whole-IP banned for the game', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final rows = <ServerRecord>[
        // 9.9.8.10 is whole-IP banned for counterstrike16 in remote v3 banlist.
        for (var i = 0; i < 65; i++)
          ServerRecord(name: 'Banned Farm $i', game: cs16.name, players: 25, max: 32, map: 'de_dust2', pingMs: 0, host: '9.9.8.10', port: 27100 + i, folder: 'cstrike', appId: 10),
        // 9.9.8.11 is whole-IP banned only for cs_source, so counterstrike16 still samples it.
        for (var i = 0; i < 65; i++)
          ServerRecord(name: 'Other Game Farm $i', game: cs16.name, players: 5, max: 32, map: 'de_dust2', pingMs: 0, host: '9.9.8.11', port: 27100 + i, folder: 'cstrike', appId: 10),
      ];
      for (var i = 0; i < 65; i++) {
        net.udpServer('9.9.8.10', 27100 + i).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Banned Farm $i', 'de_dust2', 'cstrike', 10)]);
        net.udpServer('9.9.8.11', 27100 + i).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Other Game Farm $i', 'de_dust2', 'cstrike', 10)]);
      }
      final bans = BanList(null, now: () => now)
        ..loadRemoteText('$banListV3Version\n'
            'counterstrike16\t9.9.8.10\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
            'cs_source\t9.9.8.11\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(env, bans: bans);

      final asked = await clock.run(() => sampleFarms(ctx, cs16, rows, const MasterRun()));
      expect(asked, 8, reason: 'only the unbanned-for-cs16 farm IP is sampled');
      expect(net.sentTo.where((e) => e.host == '9.9.8.10'), isEmpty, reason: '0 UDP packets sent to whole-IP banned farm');
      expect(net.sentTo.where((e) => e.host == '9.9.8.11').map((e) => e.port).toSet().length, 8);

      // When the IP is explicitly allowed in banlist-allow.txt, sampleFarms still probes it.
      final store = MemoryTextStore()..files['banlist-allow.txt'] = '9.9.8.10 allowed hoster\n';
      final allowedBans = BanList(store, now: () => now)
        ..loadRemoteText('$banListV3Version\n'
            'counterstrike16\t9.9.8.10\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      final clock2 = FakeClock();
      final net2 = FakeNetwork(clock2);
      for (var i = 0; i < 65; i++) {
        net2.udpServer('9.9.8.10', 27100 + i).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Banned Farm $i', 'de_dust2', 'cstrike', 10)]);
      }
      final ctx2 = MasterContext(QueryEnv(catalog: cat, net: net2, clock: clock2), bans: allowedBans);
      final askedAllowed = await clock2.run(() => sampleFarms(ctx2, cs16, rows.where((r) => r.host == '9.9.8.10'), const MasterRun()));
      expect(askedAllowed, 8);
      expect(net2.sentTo.where((e) => e.host == '9.9.8.10').map((e) => e.port).toSet().length, 8);
    });

    test('remaining eps in _finishSteamRows probe small-IP servers before high-port-count IPs', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      // Put three 25-port IPs FIRST in the feed (75 ports total, below farmSuspects threshold),
      // and a 4-port legit hoster LAST (perIp = 4, so it goes into remaining eps, not earlyEps).
      final feedRows = <ServerRecord>[
        for (final host in const ['9.9.10.1', '9.9.10.2', '9.9.10.3'])
          for (var i = 0; i < 25; i++)
            ServerRecord(name: 'Big $host #$i', game: cs16.name, players: 0, max: 32, map: 'de_dust2', pingMs: 0, host: host, port: 27100 + i, folder: 'cstrike', appId: 10),
        for (var i = 0; i < 4; i++)
          ServerRecord(name: 'Small Hoster #$i', game: cs16.name, players: 5, max: 32, map: 'de_inferno', pingMs: 0, host: '8.8.4.90', port: 27015 + i, folder: 'cstrike', appId: 10),
      ];
      for (final r in feedRows) {
        net.udpServer(r.host, r.port).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo(r.name, r.map, 'cstrike', 10)]);
      }
      final payload = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: feedRows, updated: now);
      net.webAll = (url, _) => url == '$_feedBase/counterstrike16.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"sort1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, __) => const [],
      );
      await clock.run(
        () => valveMaster(ctx, cs16, cs16.onlineSource, MasterRun(found: (_) {})),
        limitMs: 3600000,
      );

      final firstFourHosts = net.sentTo.take(4).map((e) => e.host).toList();
      expect(firstFourHosts, ['8.8.4.90', '8.8.4.90', '8.8.4.90', '8.8.4.90'],
          reason: '4-port host must be probed before 25-port hosts despite appearing last in the feed');
      final lastSmallIdx = net.sentTo.lastIndexWhere((e) => e.host == '8.8.4.90');
      final firstBigIdx = net.sentTo.indexWhere((e) => e.host.startsWith('9.9.10.'));
      expect(lastSmallIdx, lessThan(firstBigIdx));
    });
  });

  group('Resilience hardening (circuit breaker, stale short-circuit, dropFakes false, cancel, single fallback)', () {
    test('StaticFeed per-host circuit breaker backs off on 429/5xx/null, respects Retry-After, and clears on 2xx', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var wall = now;
      var httpCalls = 0;
      final okPayload = encodeStaticFeedGzipBytes(
        gameKey: cs16.key,
        rows: const [
          ServerRecord(name: 'Recovered', game: 'Counter-Strike 1.6', players: 4, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.120', port: 27015),
        ],
        updated: now.add(const Duration(minutes: 10)),
      );
      net.webAll = (_, _) {
        httpCalls++;
        return HttpAnswer(429, Uint8List(0), headers: const {'retry-after': '120'});
      };
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => wall);

      // First call hits 429 with Retry-After: 120s.
      expect(await feed.fetch(_feedBase, cs16), isNull);
      expect(feed.lastStop, 'HTTP 429');
      expect(httpCalls, 1);

      // Within 120s, both fetch() and fetchBanList() return null immediately with 0 HTTP calls.
      wall = now.add(const Duration(seconds: 60));
      expect(await feed.fetch(_feedBase, cs16), isNull);
      expect(feed.lastStop, 'feed temporarily unavailable');
      expect(await feed.fetchBanList(_feedBase), isNull);
      expect(feed.lastStop, 'feed temporarily unavailable');
      expect(httpCalls, 1);

      // Retry-After lower clamp: 10s clamps to 60s.
      wall = now.add(const Duration(seconds: 121));
      net.webAll = (_, _) {
        httpCalls++;
        return HttpAnswer(429, Uint8List(0), headers: const {'retry-after': '10'});
      };
      expect(await feed.fetch(_feedBase, cs16), isNull);
      expect(httpCalls, 2);
      wall = wall.add(const Duration(seconds: 45));
      expect(await feed.fetch(_feedBase, cs16), isNull);
      expect(feed.lastStop, 'feed temporarily unavailable');
      expect(httpCalls, 2);

      // After 60s clamp expires, 200 OK clears backoff.
      wall = wall.add(const Duration(seconds: 20));
      net.webAll = (_, _) {
        httpCalls++;
        return HttpAnswer(200, okPayload, headers: const {'etag': '"ok"', 'content-encoding': 'gzip'});
      };
      final ok = await feed.fetch(_feedBase, cs16);
      expect(ok, isNotNull);
      expect(ok!.single.host, '8.8.4.120');
      expect(httpCalls, 3);

      // Network timeout (null) triggers default 5-minute backoff.
      wall = wall.add(const Duration(minutes: 4));
      net.webAll = (_, _) {
        httpCalls++;
        return null;
      };
      expect(await feed.fetch(_feedBase, cs16, forceRefresh: true), isNull);
      expect(httpCalls, 4);
      wall = wall.add(const Duration(minutes: 4));
      expect(await feed.fetch(_feedBase, cs16, forceRefresh: true), isNull);
      expect(feed.lastStop, 'feed temporarily unavailable');
      expect(httpCalls, 4);
    });

    test('decodeStaticFeedJson short-circuits stale snapshots before parsing rows and fetch cools down for 5 minutes', () async {
      // Include invalid rows that would bump droppedInvalid if the decode loop ran.
      final staleDoc = jsonEncode(<String, Object?>{
        'v': 1,
        'game': cs16.key,
        'updated': '2026-12-20T00:00:00Z',
        'servers': <Map<String, Object?>>[
          {'a': '127.0.0.1:27015', 'n': 'Invalid Loopback'},
          {'a': '8.8.4.121:27015', 'n': 'Valid Old'},
        ],
      });
      final snap = decodeStaticFeedJson(staleDoc, cs16, now: now);
      expect(snap, isNotNull);
      expect(snap!.stale, isTrue);
      expect(snap.rows, isEmpty, reason: 'stale snapshot returns empty rows immediately');
      expect(snap.droppedInvalid, 0, reason: 'row decode loop was skipped');

      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var wall = now;
      var httpCalls = 0;
      final staleGz = gzipJsonBytes(staleDoc);
      net.webAll = (_, _) {
        httpCalls++;
        return HttpAnswer(200, staleGz, headers: const {'content-encoding': 'gzip'});
      };
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => wall);

      expect(await feed.fetch(_feedBase, cs16), isNull);
      expect(feed.lastStop, contains('stale'));
      expect(httpCalls, 1);

      // Repeated clicks within 5 minutes do not re-download the stale file.
      wall = now.add(const Duration(minutes: 3));
      expect(await feed.fetch(_feedBase, cs16), isNull);
      expect(feed.lastStop, contains('stale'));
      expect(httpCalls, 1);

      // After 5 minutes, client checks again.
      wall = now.add(const Duration(minutes: 6));
      expect(await feed.fetch(_feedBase, cs16), isNull);
      expect(httpCalls, 2);
    });

    test('dropFakes false probes and returns remote-banned and heuristic-fake Steam servers with live pings', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final payload = encodeStaticFeedGzipBytes(
        gameKey: cs16.key,
        rows: const [
          ServerRecord(name: 'Legit', game: 'Counter-Strike 1.6', players: 6, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.130', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
          ServerRecord(name: 'Fake 255', game: 'Counter-Strike 1.6', players: 0, max: 255, map: 'de_dust2', pingMs: 0, host: '8.8.4.131', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
          ServerRecord(name: 'Remote Banned', game: 'Counter-Strike 1.6', players: 12, max: 32, map: 'de_inferno', pingMs: 0, host: '8.8.4.132', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
        ],
        updated: now,
      );
      net.webAll = (url, _) => url == '$_feedBase/counterstrike16.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"df1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      net.udpServer('8.8.4.130', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Legit', 'de_dust2', 'cstrike', 10)]);
      net.udpServer('8.8.4.131', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Fake 255', 'de_dust2', 'cstrike', 10)]);
      net.udpServer('8.8.4.132', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Remote Banned', 'de_inferno', 'cstrike', 10)]);

      final bans = BanList(null, now: () => now)
        ..loadRemoteText('$banListV3Version\n'
            'counterstrike16\t8.8.4.132\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      final env = QueryEnv(catalog: cat, net: net, clock: clock);

      // With dropFakes: false, all 3 servers are listed and returned in memory, while confirmed remote-banned
      // rows skip automatic UDP bulk probing (pingMs == 0) unless locally allowlisted.
      final listedHosts = <String>{};
      final ctxKeep = MasterContext(
        env,
        bans: bans,
        dropFakes: false,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, _) => const [],
      );
      final resKeep = await clock.run(
        () => valveMaster(
          ctxKeep,
          cs16,
          cs16.onlineSource,
          MasterRun(listed: (l) => listedHosts.addAll(l.map((r) => r.host))),
        ),
      );
      expect(listedHosts, {'8.8.4.130', '8.8.4.131', '8.8.4.132'});
      final byHost = {for (final r in resKeep.rows) r.host: r};
      expect(byHost.keys.toSet(), {'8.8.4.130', '8.8.4.131', '8.8.4.132'});
      expect(byHost['8.8.4.130']!.pingMs, greaterThan(0), reason: 'legit server probed');
      expect(byHost['8.8.4.131']!.pingMs, greaterThan(0), reason: 'heuristic fake probed when dropFakes is false');
      expect(byHost['8.8.4.132']!.pingMs, 0, reason: 'confirmed remote-banned server skipped from automatic UDP probing');
      expect(net.sentTo.where((e) => e.host == '8.8.4.132'), isEmpty, reason: '0 UDP packets sent to confirmed remote ban');

      // When locally allowlisted, the same server IS probed normally.
      final allowStore = MemoryTextStore()..files['banlist-allow.txt'] = '8.8.4.132:27015 user allowed\n';
      final bansAllowed = BanList(allowStore, now: () => now)
        ..loadRemoteText('$banListV3Version\n'
            'counterstrike16\t8.8.4.132\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      final ctxAllow = MasterContext(
        env,
        bans: bansAllowed,
        dropFakes: false,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, _) => const [],
      );
      final resAllow = await clock.run(() => valveMaster(ctxAllow, cs16, cs16.onlineSource, const MasterRun()));
      expect(resAllow.rows.firstWhere((r) => r.host == '8.8.4.132').pingMs, greaterThan(0),
          reason: 'locally allowlisted server is probed');
    });

    test('_finishSteamRows stops immediately when cancelled during sampleFarms without probing remaining suspect ports', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final feedRows = <ServerRecord>[
        for (var i = 0; i < 65; i++)
          ServerRecord(name: 'Farm $i', game: cs16.name, players: 10, max: 32, map: 'de_dust2', pingMs: 0, host: '9.9.11.1', port: 27100 + i, folder: 'cstrike', appId: 10),
        for (var i = 0; i < 5; i++)
          ServerRecord(name: 'Normal $i', game: cs16.name, players: 4, max: 32, map: 'de_inferno', pingMs: 0, host: '8.8.4.140', port: 27015 + i, folder: 'cstrike', appId: 10),
      ];
      final payload = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: feedRows, updated: now);
      net.webAll = (url, _) => url == '$_feedBase/counterstrike16.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"c1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, _) => const [],
      );
      var cancelNow = false;
      final t0 = clock.nowMs();
      await clock.run(() async {
        final fut = valveMaster(
          ctx,
          cs16,
          cs16.onlineSource,
          MasterRun(
            cancelled: () => cancelNow,
          ),
        );
        await clock.delay(100);
        cancelNow = true;
        await fut;
      });
      final elapsed = clock.nowMs() - t0;
      expect(elapsed, lessThan(500), reason: 'cancelled scan exits immediately without waiting for timeouts');
      // Only the 8 sampled farm ports could have been touched, never the remaining 57 suspect ports.
      expect(net.sentTo.where((e) => e.host == '9.9.11.1').map((e) => e.port).toSet().length, lessThanOrEqualTo(8));
    });

    test('client scan performance: cross-game ban scope filters cstrike farms in halflife_steam while keeping valve servers', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final hl = cat.byKey('halflife_steam')!.copyWith(onlineSource: 'valve:goldsrc');
      final payload = encodeStaticFeedGzipBytes(
        gameKey: hl.key,
        rows: <ServerRecord>[
          for (var i = 0; i < 65; i++)
            ServerRecord(
              name: 'CS Farm $i',
              game: hl.name,
              players: 31,
              max: 32,
              map: 'de_dust2',
              pingMs: 0,
              host: '8.8.7.10',
              port: 27100 + i,
              folder: 'cstrike',
              appId: 10,
              version: '1.1.2.7',
            ),
          const ServerRecord(
            name: 'Legit HL Valve Same IP',
            game: 'Half-Life (Steam)',
            players: 6,
            max: 16,
            map: 'crossfire',
            pingMs: 0,
            host: '8.8.7.10',
            port: 27015,
            folder: 'valve',
            appId: 70,
            version: '1.1.2.2',
          ),
          const ServerRecord(
            name: 'Banned CZ Subgame',
            game: 'Half-Life (Steam)',
            players: 10,
            max: 32,
            map: 'de_dust2_cz',
            pingMs: 0,
            host: '8.8.7.11',
            port: 27015,
            folder: 'czero',
            appId: 80,
            version: '1.1.2.7',
          ),
        ],
        updated: now,
      );
      net.webAll = (url, _) => url == '$_feedBase/halflife_steam.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"hl-cross"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      net.udpServer('8.8.7.10', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Legit HL Valve Same IP', 'crossfire', 'valve', 70)]);
      final bans = BanList(null, now: () => now)
        ..loadRemoteText('$banListV3Version\n'
            'counterstrike16\t8.8.7.10\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
            'cs_cz\t8.8.7.11\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        bans: bans,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, _) => const [],
      );
      final listed = <ServerRecord>[];
      final res = await clock.run(() => valveMaster(ctx, hl, hl.onlineSource, MasterRun(listed: listed.addAll)));
      expect(listed.map((r) => '${r.host}:${r.port}'), ['8.8.7.10:27015']);
      expect(res.rows.map((r) => '${r.host}:${r.port}'), ['8.8.7.10:27015']);
      expect(ctx.fakeLog.length, 66, reason: 'all 65 cstrike farm ports + 1 czero banned port dropped');
      expect(net.sentTo.where((e) => e.port >= 27100), isEmpty, reason: '0 UDP packets sent to banned cstrike farm ports');
      expect(net.sentTo.where((e) => e.host == '8.8.7.11'), isEmpty, reason: '0 UDP packets sent to banned czero port');
    });

    test('client scan performance: halflife_steam does not block 50-55 s on multi-filter commSoon MasterGate', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final hl = cat.byKey('halflife_steam')!.copyWith(onlineSource: 'valve:goldsrc');
      net.names['ms.example.org'] = '9.9.9.50';
      // Community master answers cstrike filter with one extra server; 11 filters would take 55 s on MasterGate.
      net.udpServer('9.9.9.50', 27010).onPrefix(
        const [0x31, 0xFF],
        [_valve0x31Reply(const [Endpoint('8.8.7.51', 27015)])],
      );
      final payload = encodeStaticFeedGzipBytes(
        gameKey: hl.key,
        rows: const [
          ServerRecord(name: 'Feed HL', game: 'Half-Life (Steam)', players: 8, max: 16, map: 'crossfire', pingMs: 0, host: '8.8.7.50', port: 27015, folder: 'valve', appId: 70, version: '1.1.2.2'),
        ],
        updated: now,
      );
      net.webAll = (url, _) => url == '$_feedBase/halflife_steam.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"hl-comm"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      net.udpServer('8.8.7.50', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Feed HL', 'crossfire', 'valve', 70)]);
      net.udpServer('8.8.7.51', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Comm Extra', 'de_dust2', 'cstrike', 10)]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (slot, defaults) => slot == 'valve' ? const ['ms.example.org/27010'] : defaults,
      );
      var listedAt = -1;
      var feedFoundAt = -1;
      final t0 = clock.nowMs();
      final res = await clock.run(
        () => valveMaster(
          ctx,
          hl,
          hl.onlineSource,
          MasterRun(
            listed: (_) {
              if (listedAt < 0) listedAt = clock.nowMs() - t0;
            },
            found: (f) {
              if (f.host == '8.8.7.50' && feedFoundAt < 0) feedFoundAt = clock.nowMs() - t0;
            },
          ),
        ),
        limitMs: 300000,
      );
      final totalMs = clock.nowMs() - t0;
      expect(listedAt, lessThan(100), reason: 'listed fired immediately without waiting for commSoon');
      expect(feedFoundAt, lessThan(1000), reason: 'feed server answered in under 1 s');
      expect(totalMs, lessThan(10000), reason: 'scan did not stall 50-55 s on 11-filter MasterGate');
      expect(res.rows.map((r) => r.host), containsAll(['8.8.7.50', '8.8.7.51']));
    });

    test('client scan performance: queue prioritization probes populated > low-perIp > standard ports first', () async {
      final perIp = <String, int>{'8.8.8.1': 1, '8.8.8.2': 1, '8.8.8.3': 10, '8.8.8.4': 1, '8.8.8.5': 1};
      final items = <ServerRecord>[
        const ServerRecord(name: 'Empty HighPort', game: 'CS', players: 0, max: 32, map: 'm', pingMs: 0, host: '8.8.8.1', port: 39000),
        const ServerRecord(name: 'Empty StdPort', game: 'CS', players: 0, max: 32, map: 'm', pingMs: 0, host: '8.8.8.2', port: 27015),
        const ServerRecord(name: 'Pop MultiIp', game: 'CS', players: 12, max: 32, map: 'm', pingMs: 0, host: '8.8.8.3', port: 27015),
        const ServerRecord(name: 'Pop LowIp HighPort', game: 'CS', players: 12, max: 32, map: 'm', pingMs: 0, host: '8.8.8.4', port: 39001),
        const ServerRecord(name: 'Pop LowIp StdPort', game: 'CS', players: 12, max: 32, map: 'm', pingMs: 0, host: '8.8.8.5', port: 27015),
        const ServerRecord(name: 'Top Pop', game: 'CS', players: 28, max: 32, map: 'm', pingMs: 0, host: '8.8.8.3', port: 27020),
      ];
      prioritizeScanRows(items, perIp);
      expect(
        items.map((r) => r.name).toList(),
        [
          'Top Pop',
          'Pop LowIp StdPort',
          'Pop LowIp HighPort',
          'Pop MultiIp',
          'Empty StdPort',
          'Empty HighPort',
        ],
      );
    });

    test('StaticFeed decodes > 256 KB gzipped feed off-thread via Isolate.run', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      // Generate enough unique rows so the gzipped payload exceeds staticFeedIsolateThresholdBytes (256 KB).
      final bigRows = <ServerRecord>[
        for (var i = 0; i < 16000; i++)
          ServerRecord(
            name: 'Server #$i ${((i * 2654435761) & 0x7FFFFFFF).toRadixString(36)} Arena ${((i * 1103515245) & 0x7FFFFFFF).toRadixString(16)}',
            game: cs16.name,
            players: i % 32,
            max: 32,
            map: 'de_map_${i % 400}_custom_long_name',
            pingMs: 0,
            host: '8.${1 + (i ~/ 250) % 200}.${1 + (i % 250)}.${1 + (i * 7) % 250}',
            port: 27015 + (i % 50),
            folder: 'cstrike',
            appId: 10,
            version: '1.1.2.7',
          ),
      ];
      final gz = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: bigRows, updated: now, level: 1);
      expect(gz.length, greaterThan(staticFeedIsolateThresholdBytes));
      net.webAll = (url, _) => url == '$_feedBase/counterstrike16.json.gz'
          ? HttpAnswer(200, gz, headers: const {'etag': '"iso1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now, useIsolate: true);
      final got = await feed.fetch(_feedBase, cs16);
      expect(got, isNotNull);
      expect(got!.length, bigRows.length);
      expect(got.first.name, bigRows.first.name);
      expect(got.last.host, bigRows.last.host);
    });

    test('offline static feed failure queries community 0x31 master only once', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final dayz = cat.byKey('dayz')!;
      net.names['ms.example.org'] = '9.9.9.2';
      net.webAll = (_, _) => null;
      final m = net.udpServer('9.9.9.2', 27011);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (slot, defaults) => slot == 'valve' ? const ['ms.example.org/27011'] : defaults,
      );
      await clock.run(() => valveMaster(ctx, dayz, dayz.onlineSource));
      expect(m.got.length, 1, reason: 'community master asked once, not duplicated by failed static feed');
    });

    test('silent >60-port mega-IP (0/8 UDP answers) is neither marked verified real nor probed in remainingSuspectRows', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final feedRows = <ServerRecord>[
        // 200-port dead mega-IP: 0 UDP answers.
        for (var i = 0; i < 200; i++)
          ServerRecord(
            name: 'Dead Mega $i',
            game: cs16.name,
            players: 12,
            max: 32,
            map: 'de_dust2',
            pingMs: 0,
            host: '9.9.20.1',
            port: 27100 + i,
            folder: 'cstrike',
            appId: 10,
            version: '1.1.2.7',
          ),
        // 25-port F6 random-token farm: must be dropped synchronously before run.listed with 0 UDP packets.
        for (var i = 0; i < 25; i++)
          ServerRecord(
            name: 'aB${i % 10}dE${(i + 2) % 10}gH${(i + 4) % 10}jK${(i + 6) % 10}mN',
            game: cs16.name,
            players: 20,
            max: 32,
            map: 'de_dust2',
            pingMs: 0,
            host: '9.9.20.2',
            port: 27100 + i,
            folder: 'cstrike',
            appId: 10,
            version: '1.1.2.7',
          ),
        // 2 normal live CS 1.6 servers.
        const ServerRecord(name: 'Real CS A', game: 'Counter-Strike 1.6', players: 14, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.150', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
        const ServerRecord(name: 'Real CS B', game: 'Counter-Strike 1.6', players: 10, max: 32, map: 'de_inferno', pingMs: 0, host: '8.8.4.151', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
      ];
      final payload = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: feedRows, updated: now);
      net.webAll = (url, _) => url == '$_feedBase/counterstrike16.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"mega1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      net.udpServer('8.8.4.150', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Real CS A', 'de_dust2', 'cstrike', 10)]);
      net.udpServer('8.8.4.151', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Real CS B', 'de_inferno', 'cstrike', 10)]);

      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final ctx = MasterContext(
        env,
        feed: StaticFeed(env, wallNow: () => now),
        feedUrl: _feedBase,
        slotEntries: (_, _) => const [],
      );
      final listedHosts = <String>{};
      final t0 = clock.nowMs();
      final res = await clock.run(
        () => valveMaster(
          ctx,
          cs16,
          cs16.onlineSource,
          MasterRun(listed: (l) => listedHosts.addAll(l.map((r) => r.host))),
        ),
        limitMs: 60000,
      );
      final elapsed = clock.nowMs() - t0;

      // F6 random-token IP was dropped synchronously before run.listed and never sent a UDP packet.
      expect(listedHosts.contains('9.9.20.2'), isFalse, reason: 'F6 random-token farm dropped before run.listed');
      expect(net.sentTo.where((e) => e.host == '9.9.20.2'), isEmpty, reason: '0 UDP packets sent to F6 random-token farm');
      expect(ctx.fakeLog.where((e) => e.item.host == '9.9.20.2').length, 25);

      // 0/8 silent mega-IP: only the 8 sampled ports were probed, not the remaining 192 ports.
      final megaPortsProbed = {
        for (final e in net.sentTo)
          if (e.host == '9.9.20.1') e.port,
      };
      expect(megaPortsProbed.length, 8, reason: 'remaining 192 ports of 0/8 silent mega-IP skipped');
      expect(ctx.farms.of('9.9.20.1'), isNull, reason: 'silent mega-IP not cached as verified real or permanently fake');
      expect(elapsed, lessThan(3000), reason: 'fast sampleFarms + skipped silent mega-IP finishes in under 3 s');
      expect(res.rows.where((r) => r.host == '8.8.4.150' && r.pingMs > 0).length, 1);
      expect(res.rows.where((r) => r.host == '8.8.4.151' && r.pingMs > 0).length, 1);
    });

    test('InternetLists marks static feed as backend on success and no answer on outage, and caps discarded general lists', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final payload = encodeStaticFeedGzipBytes(
        gameKey: cs16.key,
        rows: const [
          ServerRecord(name: 'Feed CS', game: 'Counter-Strike 1.6', players: 8, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.160', port: 27015, folder: 'cstrike', appId: 10, version: '1.1.2.7'),
        ],
        updated: now,
      );
      net.webAll = (url, _) => url == '$_feedBase/counterstrike16.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"src1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      net.udpServer('8.8.4.160', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Feed CS', 'de_dust2', 'cstrike', 10)]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);

      // Feed success -> Steam provider is 'backend' (mapped to 'reHLSW Master' in UI).
      final resOk = await clock.run(
        () => InternetLists(env, feedUrl: _feedBase, feed: StaticFeed(env, wallNow: () => now)).list(cs16),
      );
      final steamOk = resOk.sources.firstWhere((s) => s.name == 'Steam');
      expect(steamOk.provider, 'backend');
      expect(steamOk.count, 1);

      // Feed outage (HTTP 503) -> Steam stays in sources as '0 | no answer' instead of disappearing blank.
      final netDown = FakeNetwork(clock)
        ..webAll = (_, _) => HttpAnswer(503, Uint8List(0));
      final envDown = QueryEnv(catalog: cat, net: netDown, clock: clock);
      final resDown = await clock.run(
        () => InternetLists(envDown, feedUrl: _feedBase, feed: StaticFeed(envDown, wallNow: () => now)).list(cs16),
      );
      final steamDown = resDown.sources.firstWhere((s) => s.name == 'Steam');
      expect(steamDown.provider, 'no answer');
      expect(steamDown.count, 0);

      // SourceBook.discardEndpoints caps discarded unknown-appid general list from 4672 down to 0.
      final book = SourceBook(const {});
      final fakeEps = [for (var i = 0; i < 4672; i++) Endpoint('9.10.${i ~/ 250}.${1 + i % 250}', 27015)];
      book.recordTargets('ms.gs4u.net', fakeEps);
      book.note('ms.gs4u.net', fakeEps.length, 'direct', answered: true);
      expect(book.seen['ms.gs4u.net']!.count, 4672);
      book.discardEndpoints(fakeEps);
      expect(book.seen['ms.gs4u.net']!.count, 0);
      expect(book.seen['ms.gs4u.net']!.provider, 'direct');
    });

    test('StaticFeed.fetch cancels immediately during a 15 s blackhole hang without recording host backoff', () async {
      final clock = FakeClock();
      final blackhole = _BlackholeHttpNet(clock);
      final env = QueryEnv(catalog: cat, net: blackhole, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now);
      var stopped = false;

      final t0 = clock.nowMs();
      final fut = feed.fetch(_feedBase, cs16, cancelled: () => stopped);
      final res = await clock.run(() async {
        await clock.delay(300);
        stopped = true;
        return fut;
      }, limitMs: 20000);
      final elapsed = clock.nowMs() - t0;

      expect(res, isNull);
      expect(feed.lastStop, 'cancelled');
      expect(elapsed, lessThan(1000), reason: 'must cancel promptly instead of waiting 15 s timeout');

      // Cancelling must NOT put the host in 5-minute circuit-breaker backoff.
      blackhole.hang = false;
      final payload = encodeStaticFeedGzipBytes(
        gameKey: cs16.key,
        rows: const [
          ServerRecord(name: 'Recovered', game: 'Counter-Strike 1.6', players: 2, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.161', port: 27015, folder: 'cstrike', appId: 10),
        ],
        updated: now,
      );
      blackhole.webAll = (url, _) => HttpAnswer(200, payload, headers: const {'etag': '"rec1"', 'content-encoding': 'gzip'});
      final retry = await clock.run(() => feed.fetch(_feedBase, cs16));
      expect(retry, hasLength(1));
    });

    test('InternetResult.feedUsed is true on static feed delivery and false on fallback or Steam Web API', () async {
      final clock = FakeClock();
      final payload = encodeStaticFeedGzipBytes(
        gameKey: cs16.key,
        rows: const [
          ServerRecord(
            name: 'Feed Server',
            game: 'Counter-Strike 1.6',
            players: 8,
            max: 32,
            map: 'de_dust2',
            pingMs: 0,
            host: '8.8.4.180',
            port: 27015,
            folder: 'cstrike',
            appId: 10,
          ),
        ],
        updated: now,
      );
      final netOk = FakeNetwork(clock)
        ..webAll = (url, _) => url.endsWith('/counterstrike16.json.gz')
            ? HttpAnswer(200, payload, headers: const {'etag': '"fu1"', 'content-encoding': 'gzip'})
            : HttpAnswer(404, Uint8List(0));
      netOk.udpServer('8.8.4.180', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [_a2sInfo('Feed Server', 'de_dust2', 'cstrike', 8)]);
      final envOk = QueryEnv(catalog: cat, net: netOk, clock: clock);
      final resFeed = await clock.run(
        () => InternetLists(envOk, feedUrl: _feedBase, feed: StaticFeed(envOk, wallNow: () => now)).list(cs16),
      );
      expect(resFeed.feedUsed, isTrue);

      // Feed failure falls back to community masters -> feedUsed must be false.
      final netDown = FakeNetwork(clock)..webAll = (_, _) => HttpAnswer(503, Uint8List(0));
      final envDown = QueryEnv(catalog: cat, net: netDown, clock: clock);
      final resFallback = await clock.run(
        () => InternetLists(envDown, feedUrl: _feedBase, feed: StaticFeed(envDown, wallNow: () => now)).list(cs16),
      );
      expect(resFallback.feedUsed, isFalse);

      // ServerRecord.toCacheJson persists listed when >= 0 and omits it when < 0.
      const withListed = ServerRecord(
        name: 'Listed Test',
        game: 'Counter-Strike 1.6',
        players: 10,
        max: 32,
        map: 'de_dust2',
        pingMs: 20,
        host: '8.8.4.181',
        port: 27015,
        listed: 9,
      );
      expect(withListed.toCacheJson()['listed'], 9);
      expect(withListed.copyWith(listed: -1).toCacheJson().containsKey('listed'), isFalse);
    });

    test('StaticFeed uses 32 KB gzip isolate threshold and async/web decode yields cleanly on >512 rows', () async {
      expect(staticFeedGzipIsolateThresholdBytes, 32 * 1024);
      final clock = FakeClock();
      final rows = [
        for (var i = 0; i < 1200; i++)
          ServerRecord(
            name: 'Row $i',
            game: cs16.name,
            players: i % 32,
            max: 32,
            map: 'de_dust2',
            pingMs: 0,
            host: '8.${1 + i ~/ 250}.${1 + i % 250}.1',
            port: 27015,
            folder: 'cstrike',
            appId: 10,
          ),
      ];
      final rawJson = Uint8List.fromList(utf8.encode(encodeStaticFeedJson(gameKey: cs16.key, rows: rows, updated: now)));
      final net = FakeNetwork(clock)..webAll = (_, _) => HttpAnswer(200, rawJson);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final webFeed = StaticFeed(env, wallNow: () => now, transportUnpacks: true, useIsolate: false);
      final decoded = await webFeed.fetch(_feedBase, cs16);
      expect(decoded, hasLength(1200));
    });
  });

  group('StaticFeed.fetchIndex and dynamic non-Steam feed discovery', () {
    List<int> q3StatusPacket(String name, String map, {int players = 2, int max = 16}) {
      final sb = StringBuffer('statusResponse\n\\sv_hostname\\$name\\mapname\\$map\\sv_maxclients\\$max\\protocol\\68\\version\\ioq3 1.36\n');
      for (var i = 0; i < players; i++) {
        sb.write('10 40 "Player$i"\n');
      }
      return <int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('$sb')];
    }

    List<int> dpmReply(List<Endpoint> eps) {
      final b = BytesBuilder()..add(<int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getserversResponse')]);
      for (final e in eps) {
        b.add(<int>[0x5C, ...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF]);
      }
      b.add(latin1.encode(r'\EOT'));
      return b.takeBytes();
    }

    test('feedIndexUrl validates URLs and fetchIndex handles gzip, unpacked, ETag/304, freshTtl, invalid JSON, and browser no-backoff', () async {
      expect(feedIndexUrl('https://lists.example.org/v1/'), 'https://lists.example.org/v1/index.json.gz');
      expect(feedIndexUrl('http://lists.example.org/v1'), isNull);
      expect(feedIndexUrl('https://127.0.0.1/v1'), isNull);
      expect(feedIndexUrl('https://127.0.0.1/v1', allowLocal: true), 'https://127.0.0.1/v1/index.json.gz');

      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var currentWall = now;
      final indexJson = jsonEncode(<String, Object?>{
        'v': 1,
        'updated': '2026-12-22T15:00:00Z',
        'games': <String, Object?>{
          'CounterStrike16': <String, Object?>{'count': 100},
          'quake3': <String, Object?>{'count': 42},
          'tribesvengeance': <String, Object?>{'count': 5},
          '../bad': <String, Object?>{'count': 1},
          'not_a_map': 123,
        },
      });
      final indexGz = gzipJsonBytes(indexJson);
      final seenHeaders = <Map<String, String>>[];
      net.webAll = (url, headers) {
        if (url != '$_feedBase/index.json.gz') return HttpAnswer(404, Uint8List(0));
        seenHeaders.add(Map.of(headers));
        if (headers['if-none-match'] == '"idx-1"') {
          return HttpAnswer(304, Uint8List(0), headers: const {'etag': '"idx-1"'});
        }
        return HttpAnswer(200, indexGz, headers: const {'etag': '"idx-1"', 'content-encoding': 'gzip'});
      };
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => currentWall);

      final first = await feed.fetchIndex(_feedBase);
      expect(first, <String>{'counterstrike16', 'quake3', 'tribesvengeance'});
      expect(seenHeaders.length, 1);

      // Within 5-minute freshTtl no HTTP request is made.
      currentWall = now.add(const Duration(minutes: 4));
      final cached = await feed.fetchIndex(_feedBase);
      expect(cached, <String>{'counterstrike16', 'quake3', 'tribesvengeance'});
      expect(seenHeaders.length, 1);

      // forceRefresh sends If-None-Match and keeps cached keys on 304.
      final forced = await feed.fetchIndex(_feedBase, forceRefresh: true);
      expect(forced, <String>{'counterstrike16', 'quake3', 'tribesvengeance'});
      expect(seenHeaders.length, 2);
      expect(seenHeaders[1]['if-none-match'], '"idx-1"');

      // After freshTtl expires, If-None-Match is sent automatically.
      currentWall = now.add(const Duration(minutes: 10));
      final afterTtl = await feed.fetchIndex(_feedBase);
      expect(afterTtl, <String>{'counterstrike16', 'quake3', 'tribesvengeance'});
      expect(seenHeaders.length, 3);

      // clearCache drops cached index so next call omits If-None-Match.
      feed.clearCache();
      net.webAll = (_, headers) {
        seenHeaders.add(Map.of(headers));
        return HttpAnswer(200, Uint8List.fromList(utf8.encode(indexJson)));
      };
      final unpacked = await feed.fetchIndex(_feedBase);
      expect(unpacked, <String>{'counterstrike16', 'quake3', 'tribesvengeance'});
      expect(seenHeaders.last.containsKey('if-none-match'), isFalse);

      // Invalid schema version or non-map games is rejected.
      feed.clearCache();
      net.webAll = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode({'v': 2, 'games': <String, Object?>{'quake3': <String, Object?>{}}}))));
      expect(await feed.fetchIndex(_feedBase), isNull);
      net.webAll = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode({'v': 1, 'games': <String>['quake3']}))));
      expect(await feed.fetchIndex(_feedBase), isNull);

      // Browser mode (transportUnpacks: true): failed index fetch must NOT put host in backoff for game feeds.
      final browserFeed = StaticFeed(env, wallNow: () => currentWall, transportUnpacks: true, useIsolate: false);
      final csPayload = Uint8List.fromList(
        utf8.encode(
          encodeStaticFeedJson(
            gameKey: cs16.key,
            rows: const [
              ServerRecord(name: 'CS Ok', game: 'Counter-Strike 1.6', players: 4, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.90', port: 27015, folder: 'cstrike', appId: 10),
            ],
            updated: currentWall,
          ),
        ),
      );
      net.webAll = (url, _) => url.endsWith('/index.json.gz') ? null : HttpAnswer(200, csPayload);
      expect(await browserFeed.fetchIndex(_feedBase), isNull);
      final gameRows = await browserFeed.fetch(_feedBase, cs16);
      expect(gameRows, hasLength(1));
      expect(gameRows!.single.host, '8.8.4.90');
    });

    test('InternetLists uses non-Steam static feed first, probes UDP, merges live ping, and keeps silent snapshot fallback', () async {
      final q3 = cat.byKey('quake3')!;
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 25);
      final feedPayload = encodeStaticFeedGzipBytes(
        gameKey: q3.key,
        rows: const [
          ServerRecord(name: 'Snap Live', game: 'Quake 3 Arena', players: 1, max: 16, map: 'q3dm1', pingMs: 0, host: '8.8.4.201', port: 27960, queryPort: 27961),
          ServerRecord(name: 'Snap Silent', game: 'Quake 3 Arena', players: 3, max: 16, map: 'q3dm17', pingMs: 0, host: '8.8.4.202', port: 27960),
        ],
        updated: now,
      );
      net.webAll = (url, _) => url == '$_feedBase/quake3.json.gz'
          ? HttpAnswer(200, feedPayload, headers: const {'etag': '"q3-1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      net.udpServer('8.8.4.201', 27961).onPrefix(
        <int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getstatus')],
        [q3StatusPacket('Live Updated', 'q3dm6', players: 4, max: 16)],
      );
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final listedBatches = <List<ServerRecord>>[];
      final foundRows = <ServerRecord>[];
      final lists = InternetLists(
        env,
        feedUrl: _feedBase,
        feed: StaticFeed(env, wallNow: () => now),
        feedGames: const <String>{'quake3'},
      );
      final res = await clock.run(() => lists.list(q3, listed: listedBatches.add, found: foundRows.add));
      expect(res.feedUsed, isTrue);
      expect(listedBatches.single.length, 2);
      expect(foundRows.length, 1);
      expect((foundRows.single.host, foundRows.single.port, foundRows.single.queryPort), ('8.8.4.201', 27960, 27961));
      expect(res.rows.length, 2);
      final live = res.rows.firstWhere((r) => r.host == '8.8.4.201');
      final silent = res.rows.firstWhere((r) => r.host == '8.8.4.202');
      expect((live.name, live.map, live.players, live.port, live.queryPort), ('Live Updated', 'q3dm6', 4, 27960, 27961));
      expect(live.pingMs, greaterThan(0));
      expect((silent.name, silent.map, silent.players, silent.pingMs), ('Snap Silent', 'q3dm17', 3, 0));
      final src = res.sources.singleWhere((s) => s.name == 'reHLSW Master');
      expect((src.count, src.provider), (2, 'backend'));
    });

    test('InternetLists falls back to community masters on 404/empty, honors reHLSW Master off, and respects user master overrides', () async {
      final q3 = cat.byKey('quake3')!;
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 10);
      for (final h in cat.masterLists['dpmaster']!) {
        net.names[h.split('/').first] = '9.9.8.1';
      }
      net.udpServer('9.9.8.1', 27950).onPrefix(
        <int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getservers')],
        [dpmReply(const [Endpoint('8.8.4.210', 27960)])],
      );
      net.udpServer('8.8.4.210', 27960).onPrefix(
        <int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getstatus')],
        [q3StatusPacket('Community Q3', 'q3dm17', players: 2)],
      );
      // 1) 404 falls back to community masters.
      net.webAll = (_, _) => HttpAnswer(404, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final res404 = await clock.run(
        () => InternetLists(env, feedUrl: _feedBase, feed: StaticFeed(env, wallNow: () => now), feedGames: const {'quake3'}).list(q3),
      );
      expect(res404.feedUsed, isFalse);
      expect(res404.rows.map((r) => r.host), ['8.8.4.210']);

      // 2) reHLSW Master switched off skips HTTP feed and uses community masters.
      var httpAsked = 0;
      net.webAll = (_, _) {
        httpAsked++;
        return HttpAnswer(200, encodeStaticFeedGzipBytes(gameKey: 'quake3', rows: const [], updated: now));
      };
      final resOff = await clock.run(
        () => InternetLists(env, feedUrl: _feedBase, feed: StaticFeed(env, wallNow: () => now), feedGames: const {'quake3'})
            .list(q3, off: const {'reHLSW Master'}),
      );
      expect(httpAsked, 0);
      expect(resOff.feedUsed, isFalse);
      expect(resOff.sources.firstWhere((s) => s.name == 'reHLSW Master').provider, 'off');
      expect(resOff.rows.map((r) => r.host), ['8.8.4.210']);

      // 3) User master override in catalog.userMasters bypasses static feed completely.
      final customCat = Catalog.build(
        MapCatalogFiles(
          const <String, String>{
            'games/index.yml': 'files:\n  - quake3.yml\n',
            'games/quake3.yml': 'games:\n  quake3:\n    title: Quake 3 Arena\n    query:\n      family: q3\n    masters: dpmaster\n',
          },
          const <String, String>{
            'games_user.yml': 'masters:\n  dpmaster:\n    - custom.q3.example:27950\n',
          },
        ),
      );
      final customNet = FakeNetwork(clock, replyDelayMs: 10);
      customNet.names['custom.q3.example'] = '9.9.8.2';
      customNet.udpServer('9.9.8.2', 27950).onPrefix(
        <int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getservers')],
        [dpmReply(const [Endpoint('8.8.4.211', 27960)])],
      );
      customNet.udpServer('8.8.4.211', 27960).onPrefix(
        <int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getstatus')],
        [q3StatusPacket('Custom Master Q3', 'q3dm6', players: 1)],
      );
      var overrideHttp = 0;
      customNet.webAll = (_, _) {
        overrideHttp++;
        return HttpAnswer(404, Uint8List(0));
      };
      final customEnv = QueryEnv(catalog: customCat, net: customNet, clock: clock);
      final resOverride = await clock.run(
        () => InternetLists(
          customEnv,
          feedUrl: _feedBase,
          feed: StaticFeed(customEnv, wallNow: () => now),
          feedGames: const {'quake3'},
        ).list(customCat.byKey('quake3')!),
      );
      expect(overrideHttp, 0);
      expect(resOverride.feedUsed, isFalse);
      expect(resOverride.rows.map((r) => r.host), ['8.8.4.211']);
    });

    test('InternetLists accepts silent NetQuake static feed rows without stripping compact snapshots', () async {
      final nq = cat.byKey('netquake')!;
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final payload = encodeStaticFeedGzipBytes(
        gameKey: nq.key,
        rows: const [
          ServerRecord(
            name: 'NetQuake Classic',
            game: 'NetQuake',
            players: 6,
            max: 16,
            map: 'dm4',
            pingMs: 0,
            host: '8.8.4.220',
            port: 26000,
            folder: 'id1',
            version: '1.09',
          ),
        ],
        updated: now,
      );
      net.webAll = (url, _) => url == '$_feedBase/netquake.json.gz'
          ? HttpAnswer(200, payload, headers: const {'etag': '"nq-1"', 'content-encoding': 'gzip'})
          : HttpAnswer(404, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final res = await clock.run(
        () => InternetLists(
          env,
          feedUrl: _feedBase,
          feed: StaticFeed(env, wallNow: () => now),
          feedGames: const {'netquake'},
        ).list(nq),
      );
      expect(res.feedUsed, isTrue);
      expect(res.rows.length, 1);
      expect((res.rows.single.host, res.rows.single.port, res.rows.single.name, res.rows.single.map), ('8.8.4.220', 26000, 'NetQuake Classic', 'dm4'));
    });

    test('mode field round-trips via optional t key, web_games stays web-only, and ddnet/openmp bypass static feed on desktop', () async {
      final now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final tw = cat.byKey('teeworlds')!;
      final samp = cat.byKey('samp')!;

      // 1) Optional 't' key preserves mode across encodeFeedRow, encodeStaticFeedGzipBytes, and decodeFeedRow.
      const withMode = ServerRecord(
        name: 'DDNet GER',
        game: 'Teeworlds',
        players: 12,
        max: 64,
        map: 'Multeasymap',
        mode: 'DDraceNetwork',
        pingMs: 0,
        host: '8.8.4.221',
        port: 8303,
      );
      const noMode = ServerRecord(
        name: 'Plain Server',
        game: 'Teeworlds',
        players: 1,
        max: 16,
        map: 'dm1',
        pingMs: 0,
        host: '8.8.4.222',
        port: 8303,
      );
      final encodedWith = encodeFeedRow(withMode)!;
      final encodedNo = encodeFeedRow(noMode)!;
      expect(encodedWith['t'], 'DDraceNetwork');
      expect(encodedNo.containsKey('t'), isFalse);

      final gz = encodeStaticFeedGzipBytes(gameKey: tw.key, rows: const [withMode, noMode], updated: now);
      final snap = decodeStaticFeedBytes(boundedGunzip(gz)!, tw, now: now)!;
      expect(snap.rows.length, 2);
      expect(snap.rows[0].mode, 'DDraceNetwork');
      expect(snap.rows[1].mode, '');

      // 2) fetchIndex returns only `games` for desktop (includeWebGames: false) and `games` + `web_games` for Web Lite.
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final idxBytes = gzipJsonBytes(jsonEncode(<String, Object?>{
        'v': 1,
        'updated': '2026-12-26T12:00:00Z',
        'games': {'quake3': {'count': 50, 'bytes': 500, 'updated': '2026-12-26T12:00:00Z'}},
        'web_games': {
          'samp': {'count': 100, 'bytes': 1000, 'updated': '2026-12-26T12:00:00Z'},
          'teeworlds': {'count': 200, 'bytes': 2000, 'updated': '2026-12-26T12:00:00Z'},
        },
      }));
      final askedUrls = <String>[];
      net.webAll = (url, _) {
        askedUrls.add(url);
        if (url == '$_feedBase/index.json.gz') {
          return HttpAnswer(200, idxBytes, headers: const {'etag': '"idx-w"', 'content-encoding': 'gzip'});
        }
        return HttpAnswer(200, Uint8List.fromList(utf8.encode('[]')));
      };
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now);
      final desktopKeys = await clock.run(() => feed.fetchIndex(_feedBase));
      final webKeys = await clock.run(() => feed.fetchIndex(_feedBase, includeWebGames: true));
      expect(desktopKeys, {'quake3'});
      expect(webKeys, {'quake3', 'samp', 'teeworlds'});

      // 3) InternetLists bypasses _nonSteamStaticFeed for ddnet/openmp even when present in feedGames,
      //    and runFollowUps: false skips spawning follow-up probes.
      askedUrls.clear();
      final resSamp = await clock.run(
        () => InternetLists(
          env,
          feedUrl: _feedBase,
          feed: feed,
          feedGames: const {'samp', 'teeworlds'},
        ).list(samp, runFollowUps: false),
      );
      expect(resSamp.feedUsed, isFalse);
      expect(resSamp.later, isNull);
      expect(askedUrls.any((u) => u.endsWith('/samp.json.gz')), isFalse);

      // 4) encodeStaticFeedGzipBytes enforces optional maxDecompressedBytes on exact UTF-8 bytes.
      expect(
        () => encodeStaticFeedGzipBytes(
          gameKey: 'teeworlds',
          rows: const [withMode, noMode],
          updated: now,
          maxDecompressedBytes: 80,
        ),
        throwsA(isA<StaticFeedTooLargeException>()),
      );
      expect(
        encodeStaticFeedGzipBytes(
          gameKey: 'teeworlds',
          rows: const [withMode, noMode],
          updated: now,
          maxDecompressedBytes: 4096,
        ),
        isNotEmpty,
      );
    });

    test('mega Steam feed (> 10,000 rows) probes all populated rows + at most 2,000 empty rows and records unprobedKeys', () async {
      expect(bulkMassiveSubBatch, 25);
      expect(bulkMassiveSubTickMs, 20);
      final ark = cat.byKey('ark_evolved')!;
      final feedRows = <ServerRecord>[
        for (var i = 0; i < 40; i++)
          ServerRecord(
            name: 'Pop $i',
            game: ark.name,
            players: 5 + (i % 10),
            max: 70,
            map: 'TheIsland',
            pingMs: 0,
            host: '8.10.${i ~/ 250}.${(i % 250) + 1}',
            port: 7777,
            queryPort: 27015,
            folder: 'ark_survival_evolved',
            appId: 346110,
          ),
        for (var i = 0; i < 10020; i++)
          ServerRecord(
            name: 'Empty $i',
            game: ark.name,
            players: 0,
            max: 70,
            map: 'TheIsland',
            pingMs: 0,
            host: '8.${11 + i ~/ 62500}.${(i ~/ 250) % 250}.${(i % 250) + 1}',
            port: 7777,
            queryPort: 27015,
            folder: 'ark_survival_evolved',
            appId: 346110,
          ),
      ];
      final bytes = gzipJsonBytes(encodeStaticFeedJson(gameKey: ark.key, rows: feedRows, updated: now));
      final clock = FakeClock();
      final fake = FakeNetwork(clock);
      fake.webAll = (url, _) => HttpAnswer(200, bytes, headers: const {'content-encoding': 'gzip'});
      final wire = CountingNetwork(fake, clock);
      final env = QueryEnv(catalog: cat, net: wire, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now);
      // Warm StaticFeed in-memory cache before entering FakeClock.run (decoding 10k rows yields >3 event-loop turns).
      final warmed = await feed.fetch(_feedBase, ark);
      expect(warmed, hasLength(10060));
      final res = await clock.run(
        () => InternetLists(env, feedUrl: _feedBase, feed: feed).list(ark, runFollowUps: false),
        limitMs: 600000,
      );
      expect(res.feedUsed, isTrue);
      expect(res.rows.length, 10060);
      expect(res.unprobedKeys.length, 10020 - megaFeedEmptyProbeCap);
      // Every populated server must have been probed (none in unprobedKeys).
      for (var i = 0; i < 40; i++) {
        final host = '8.10.${i ~/ 250}.${(i % 250) + 1}';
        expect(res.unprobedKeys.contains('$host:7777'), isFalse);
        expect(wire.to(Endpoint(host, 27015)), isNotEmpty);
      }
      // Distinct probed endpoints must not exceed 40 populated + 2000 empty.
      final probedEps = {for (final p in wire.sent) if (p.via == 'udp') p.to};
      expect(probedEps.length, lessThanOrEqualTo(40 + megaFeedEmptyProbeCap));
    });

    test('v1 static feed encodes and decodes optional f (extraBots) and clamps malformed f > b', () {
      final cod4 = cat.byKey('callofduty4')!;
      final raw = <String, Object?>{
        'a': '8.8.4.77:28960',
        'n': 'CoD4 Server',
        'm': 'mp_crash',
        'p': 0,
        'b': 10,
        'f': 10,
        'x': 32,
        'i': 7940,
      };
      final rec = decodeFeedRow(cod4, raw)!;
      expect(rec.playersExcludeBots, isTrue);
      expect(rec.players, 0);
      expect(rec.bots, 10);
      expect(rec.extraBots, 10);
      expect(rec.max, 32);
      expect(rec.appId, 7940);
      expect(playersText(rec), '0 (10) / 32');

      final occ = serverOccupancy(rec);
      expect((occ.humans, occ.bots, occ.total), (0, 10, 10));
      final row = ServerRow(
        name: rec.name,
        game: rec.game,
        players: playersText(rec),
        bots: occ.bots,
        botsByServer: true,
        humansValue: occ.humans,
        slotsCur: occ.total,
        slotsMax: rec.max,
      );
      final hasPlayersFilter = ServerFilter()..hasPlayers = true;
      expect(hasPlayersFilter.match(row, cat), isFalse);

      // Encode + stream round-trip preserves f when > 0 and omits f when 0.
      final encoded = encodeFeedRow(rec)!;
      expect(encoded['f'], 10);
      final encodedZero = encodeFeedRow(rec.copyWith(extraBots: 0))!;
      expect(encodedZero.containsKey('f'), isFalse);

      final jsonText = encodeStaticFeedJson(gameKey: cod4.key, rows: [rec], updated: now);
      final gz = encodeStaticFeedGzipBytes(gameKey: cod4.key, rows: [rec], updated: now);
      expect(utf8.decode(boundedGunzip(gz)!), jsonText);
      final snap = decodeStaticFeedJson(jsonText, cod4, now: now)!;
      expect(snap.rows.single.extraBots, 10);
      expect(snap.rows.single.bots, 10);
      expect(playersText(snap.rows.single), '0 (10) / 32');

      // Malformed f > b must clamp extraBots down to bots instead of inflating bots or KF2 players.
      final malformed = decodeFeedRow(cod4, <String, Object?>{
        'a': '8.8.4.78:28960',
        'n': 'CoD4 Malformed',
        'm': 'mp_crash',
        'p': 4,
        'b': 2,
        'f': 15,
        'x': 32,
        'i': 7940,
      })!;
      expect(malformed.bots, 2);
      expect(malformed.extraBots, 2);
      expect(malformed.players, 4);

      final kf2 = cat.byKey('killingfloor2')!;
      final kf2Malformed = decodeFeedRow(kf2, <String, Object?>{
        'a': '8.8.4.79:7777',
        'q': 27015,
        'n': 'KF2 Malformed',
        'm': 'KF-BurningParis',
        'p': 4,
        'b': 0,
        'f': 20,
        'x': 6,
        'i': 232090,
      })!;
      expect(kf2Malformed.players, 4);
      expect(kf2Malformed.bots, 0);
      expect(kf2Malformed.extraBots, 0);

      // Encoders clamp uncleaned records with extraBots > bots (or bots <= 0) so f > b is never emitted on the wire.
      const uncleanedOver = ServerRecord(
        name: 'Uncleaned Over',
        game: 'Call of Duty 4',
        players: 4,
        max: 32,
        bots: 3,
        extraBots: 12,
        map: 'mp_crash',
        pingMs: 0,
        host: '8.8.4.80',
        port: 28960,
        appId: 7940,
      );
      const uncleanedZeroBots = ServerRecord(
        name: 'Uncleaned Zero Bots',
        game: 'Call of Duty 4',
        players: 4,
        max: 32,
        bots: 0,
        extraBots: 5,
        map: 'mp_crash',
        pingMs: 0,
        host: '8.8.4.81',
        port: 28960,
        appId: 7940,
      );
      const uncleanedNegBots = ServerRecord(
        name: 'Uncleaned Neg Bots',
        game: 'Call of Duty 4',
        players: 4,
        max: 32,
        bots: -2,
        extraBots: 5,
        map: 'mp_crash',
        pingMs: 0,
        host: '8.8.4.82',
        port: 28960,
        appId: 7940,
      );
      final encOver = encodeFeedRow(uncleanedOver)!;
      expect(encOver['b'], 3);
      expect(encOver['f'], 3);
      expect(encodeFeedRow(uncleanedZeroBots)!.containsKey('f'), isFalse);
      expect(encodeFeedRow(uncleanedNegBots)!.containsKey('f'), isFalse);

      final clampedRows = const [uncleanedOver, uncleanedZeroBots, uncleanedNegBots];
      final clampedJson = encodeStaticFeedJson(gameKey: cod4.key, rows: clampedRows, updated: now);
      final clampedGz = encodeStaticFeedGzipBytes(gameKey: cod4.key, rows: clampedRows, updated: now);
      expect(utf8.decode(boundedGunzip(clampedGz)!), clampedJson);
      final clampedDoc = jsonDecode(clampedJson) as Map<String, Object?>;
      final clampedServers = clampedDoc['servers'] as List<Object?>;
      expect((clampedServers[0] as Map<String, Object?>)['f'], 3);
      expect((clampedServers[1] as Map<String, Object?>).containsKey('f'), isFalse);
      expect((clampedServers[2] as Map<String, Object?>).containsKey('f'), isFalse);
    });

    test('StaticFeed.snapshotUpdated stays fixed on HTTP 304 and advances on newer 200 snapshot', () async {
      final t1 = DateTime.utc(2026, 12, 22, 15, 0, 0);
      final t2 = DateTime.utc(2026, 12, 22, 15, 10, 0);
      var wall = t1;
      var step = 0;
      const sample = ServerRecord(
        name: 'Snapshot Test',
        game: 'Counter-Strike 1.6',
        players: 5,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '8.8.4.83',
        port: 27015,
        folder: 'cstrike',
        appId: 10,
      );
      final gz1 = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: const [sample], updated: t1);
      final gz2 = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: const [sample], updated: t2);

      final clock = FakeClock();
      final net = FakeNetwork(clock)
        ..web['$_feedBase/${cs16.key}.json.gz'] = (u, h) {
          step++;
          if (step == 1) {
            return HttpAnswer(200, gz1, headers: const {'etag': '"v1"'});
          }
          if (step == 2) {
            return HttpAnswer(304, Uint8List(0), headers: const {'etag': '"v1"'});
          }
          return HttpAnswer(200, gz2, headers: const {'etag': '"v2"'});
        };
      final feed = StaticFeed(
        QueryEnv(catalog: cat, net: net, clock: clock),
        wallNow: () => wall,
        useIsolate: false,
      );

      expect(feed.snapshotUpdated(_feedBase, cs16), isNull);
      expect(await clock.run(() => feed.fetch(_feedBase, cs16)), hasLength(1));
      expect(feed.snapshotUpdated(_feedBase, cs16), t1);

      wall = t1.add(const Duration(minutes: 5));
      expect(await clock.run(() => feed.fetch(_feedBase, cs16, forceRefresh: true)), hasLength(1));
      expect(feed.snapshotUpdated(_feedBase, cs16), t1);

      wall = t2;
      expect(await clock.run(() => feed.fetch(_feedBase, cs16, forceRefresh: true)), hasLength(1));
      expect(feed.snapshotUpdated(_feedBase, cs16), t2);
    });
  });

  group('FeedAuth signing, clock-skew recovery, 403 backoff, and unsigned self-build skip', () {
    final keyBytes = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final keyB64 = base64Encode(keyBytes);

    test('FeedAuth signs canonical HMAC-SHA256 only for official https://master.rehlsw.workers.dev:443', () {
      final auth = FeedAuth.fromBase64(kid: 'k1', base64Key: keyB64, appVersion: '1.1.0');
      expect(auth.isConfigured, isTrue);
      expect(auth.isOfficialFeedUrl('https://master.rehlsw.workers.dev/v1/counterstrike16.json.gz'), isTrue);
      expect(auth.isOfficialFeedUrl('https://master.rehlsw.workers.dev:443/v1/index.json.gz'), isTrue);
      expect(auth.isOfficialFeedUrl('https://master.rehlsw.workers.dev:8443/v1/index.json.gz'), isFalse);
      expect(auth.isOfficialFeedUrl('http://master.rehlsw.workers.dev/v1/index.json.gz'), isFalse);
      expect(auth.isOfficialFeedUrl('https://lists.example.org/v1/index.json.gz'), isFalse);

      const url = 'https://master.rehlsw.workers.dev/v1/counterstrike16.json.gz';
      const ts = 1798730000;
      final hdrs = auth.signHeaders(url: url, method: 'GET', nowSec: ts);
      const expectedCanonical = 'rehlsw-feed-v1\nmaster.rehlsw.workers.dev\nGET\n/v1/counterstrike16.json.gz\n1798730000\nk1\n1.1.0';
      expect(hdrs['X-Rehlsw-Kid'], 'k1');
      expect(hdrs['X-Rehlsw-Ts'], '$ts');
      expect(hdrs['X-Rehlsw-Ver'], '1.1.0');
      expect(hdrs['X-Rehlsw-Sig'], hmacSha256Hex(keyBytes, utf8.encode(expectedCanonical)));
      expect(hdrs['User-Agent'], 'reHLSW/1.1.0');

      // Custom third-party host receives no auth headers.
      expect(auth.signHeaders(url: '$_feedBase/counterstrike16.json.gz', method: 'GET', nowSec: ts), isEmpty);

      // Invalid base64 or short key yields unconfigured auth.
      expect(FeedAuth.fromBase64(kid: 'k1', base64Key: 'not-base64!', appVersion: '1.1.0').isConfigured, isFalse);
      expect(FeedAuth.fromBase64(kid: 'k1', base64Key: base64Encode(Uint8List(16)), appVersion: '1.1.0').isConfigured, isFalse);
      expect(FeedAuth.fromBase64(kid: 'BAD KID', base64Key: keyB64, appVersion: '1.1.0').isConfigured, isFalse);
    });

    test('StaticFeed attaches HMAC headers only to official host, never to custom URLs', () async {
      final auth = FeedAuth.fromBase64(kid: 'rel26', base64Key: keyB64, appVersion: '1.1.0');
      final clock = FakeClock();
      final seen = <String, Map<String, String>>{};
      final gz = encodeStaticFeedGzipBytes(
        gameKey: cs16.key,
        rows: const [
          ServerRecord(name: 'Auth Srv', game: 'Counter-Strike 1.6', players: 3, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.51', port: 27015),
        ],
        updated: now,
      );
      final net = FakeNetwork(clock)
        ..webAll = (url, headers) {
          seen[url] = Map.of(headers);
          return HttpAnswer(200, gz, headers: const {'content-encoding': 'gzip'});
        };
      final feed = StaticFeed(QueryEnv(catalog: cat, net: net, clock: clock), wallNow: () => now, auth: auth);

      expect(await feed.fetch(defaultSteamFeedUrl, cs16), hasLength(1));
      expect(await feed.fetch(_feedBase, cs16), hasLength(1));

      final officialHdrs = seen['$defaultSteamFeedUrl/${cs16.key}.json.gz']!;
      expect(officialHdrs['X-Rehlsw-Kid'], 'rel26');
      expect(officialHdrs['X-Rehlsw-Ver'], '1.1.0');
      expect(officialHdrs['X-Rehlsw-Sig'], matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(officialHdrs['User-Agent'], 'reHLSW/1.1.0');

      final customHdrs = seen['$_feedBase/${cs16.key}.json.gz']!;
      expect(customHdrs.containsKey('X-Rehlsw-Kid'), isFalse);
      expect(customHdrs.containsKey('X-Rehlsw-Sig'), isFalse);
      expect(customHdrs.containsKey('User-Agent'), isFalse);
    });

    test('StaticFeed retries once on 403 with skewed Date header, commits offset, and validates snapshot freshness with adjusted clock', () async {
      final auth = FeedAuth.fromBase64(kid: 'k1', base64Key: keyB64, appVersion: '1.1.0');
      // Server time is 2026-12-22 15:00:00 UTC; client clock is 2 hours behind (13:00:00 UTC).
      final serverUtc = DateTime.utc(2026, 12, 22, 15, 0, 0);
      final skewedLocal = serverUtc.subtract(const Duration(hours: 2));
      final serverSec = serverUtc.millisecondsSinceEpoch ~/ 1000;

      // Snapshot updated at serverUtc would look 2h in the future to skewedLocal (> 1h future limit) without clockOffsetSec.
      final gz = encodeStaticFeedGzipBytes(
        gameKey: cs16.key,
        rows: const [
          ServerRecord(name: 'Skew Srv', game: 'Counter-Strike 1.6', players: 4, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.52', port: 27015),
        ],
        updated: serverUtc,
      );
      final clock = FakeClock();
      final sentTs = <int>[];
      final net = FakeNetwork(clock)
        ..webAll = (url, headers) {
          final ts = int.parse(headers['X-Rehlsw-Ts']!);
          sentTs.add(ts);
          if ((serverSec - ts).abs() > 300) {
            return HttpAnswer(
              403,
              Uint8List(0),
              headers: const {'date': 'Tue, 22 Dec 2026 15:00:00 GMT'},
            );
          }
          return HttpAnswer(200, gz, headers: const {'content-encoding': 'gzip', 'etag': '"ok"'});
        };
      final feed = StaticFeed(QueryEnv(catalog: cat, net: net, clock: clock), wallNow: () => skewedLocal, auth: auth);

      final rows = await feed.fetch(defaultSteamFeedUrl, cs16);
      expect(rows, isNotNull);
      expect(rows!.single.host, '8.8.4.52');
      expect(sentTs, hasLength(2));
      expect(sentTs[0], skewedLocal.millisecondsSinceEpoch ~/ 1000);
      expect(sentTs[1], serverSec);
      expect(auth.clockOffsetSec, 7200);
    });

    test('StaticFeed backs off official host for 45 minutes across fetch, fetchBanList, and fetchIndex on persistent 403', () async {
      final auth = FeedAuth.fromBase64(kid: 'revoked', base64Key: keyB64, appVersion: '1.1.0');
      var wall = now;
      final clock = FakeClock();
      final hits = <String>[];
      final net = FakeNetwork(clock)
        ..webAll = (url, _) {
          hits.add(url);
          final h = wall.hour.toString().padLeft(2, '0');
          final m = wall.minute.toString().padLeft(2, '0');
          final s = wall.second.toString().padLeft(2, '0');
          return HttpAnswer(
            403,
            Uint8List(0),
            headers: <String, String>{'date': 'Tue, 22 Dec 2026 $h:$m:$s GMT'},
          );
        };
      final feed = StaticFeed(QueryEnv(catalog: cat, net: net, clock: clock), wallNow: () => wall, auth: auth);

      // Delta is 0s (<= 240s), so no clock-skew retry: exactly 1 HTTP request then 45m backoff.
      expect(await feed.fetch(defaultSteamFeedUrl, cs16), isNull);
      expect(feed.lastStop, 'HTTP 403');
      expect(hits, hasLength(1));

      // Backoff applies to fetch, fetchBanList, and fetchIndex for 45 minutes.
      wall = now.add(const Duration(minutes: 44));
      expect(await feed.fetch(defaultSteamFeedUrl, cs16, forceRefresh: true), isNull);
      expect(await feed.fetchBanList(defaultSteamFeedUrl), isNull);
      expect(await feed.fetchIndex(defaultSteamFeedUrl, forceRefresh: true), isNull);
      expect(hits, hasLength(1), reason: 'all 3 methods share the 45-minute 403 host backoff');

      // After 45 minutes, requests are allowed again.
      wall = now.add(const Duration(minutes: 45));
      expect(await feed.fetchIndex(defaultSteamFeedUrl, forceRefresh: true), isNull);
      expect(hits, hasLength(2));
    });

    test('unsigned self-build skips official host with zero HTTP requests in StaticFeed and testStaticFeed while allowing custom URLs', () async {
      final unsigned = FeedAuth.unconfigured(appVersion: '1.1.0');
      expect(unsigned.isConfigured, isFalse);

      final clock = FakeClock();
      final hits = <String>[];
      final idxGz = gzipJsonBytes(jsonEncode({'v': 1, 'updated': '2026-12-22T15:00:00Z', 'games': {'counterstrike16': {'count': 1}}}));
      final net = FakeNetwork(clock)
        ..webAll = (url, _) {
          hits.add(url);
          if (url == '$_feedBase/index.json.gz') {
            return HttpAnswer(200, idxGz, headers: const {'content-encoding': 'gzip'});
          }
          return HttpAnswer(404, Uint8List(0));
        };
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final feed = StaticFeed(env, wallNow: () => now, auth: unsigned);

      expect(await feed.fetch(defaultSteamFeedUrl, cs16), isNull);
      expect(await feed.fetchBanList(defaultSteamFeedUrl), isNull);
      expect(await feed.fetchIndex(defaultSteamFeedUrl), isNull);
      final probeOfficial = await testStaticFeed(env, defaultSteamFeedUrl, auth: unsigned, wallNow: () => now);
      expect(probeOfficial.ok, isFalse);
      expect(probeOfficial.note, 'This build does not include credentials for the official hosted feed.');
      expect(hits, isEmpty, reason: 'unsigned self-build must send 0 HTTP requests to official host');

      // Custom third-party feed URL still works on unsigned self-builds.
      final probeCustom = await testStaticFeed(env, _feedBase, auth: unsigned, wallNow: () => now);
      expect(probeCustom.ok, isTrue);
      expect(hits, ['$_feedBase/index.json.gz']);
    });

    test('decodeFeedRow parses WON protocol from v and Insurgency/NMRiH modes from keywords', () {
      final won = cat.byKey('halflife_won')!;
      final cs15 = decodeFeedRow(won, {
        'a': '8.8.4.234:27016',
        'n': 'Berlin Deathmatch CS 1.5',
        'm': 'de_dust2',
        'g': 'cstrike',
        'v': '1.1.1.0 (P46)',
        'p': 6,
        'x': 20,
      })!;
      expect(cs15.proto, 46);
      expect(
        gameCell(ServerRow(name: cs15.name, game: cs15.game, folder: cs15.folder, version: cs15.version, proto: cs15.proto), cat),
        'Counter-Strike 1.5 (cstrike)',
      );

      final hl1108 = decodeFeedRow(won, {
        'a': '8.8.4.235:27015',
        'n': 'Old WON',
        'm': 'crossfire',
        'g': 'valve',
        'v': '1.1.0.8 (P45)',
      })!;
      expect(hl1108.proto, 45);

      final hl1016 = decodeFeedRow(won, {
        'a': '8.8.4.236:27015',
        'n': 'Classic WON',
        'm': 'boot_camp',
        'g': 'valve',
        'v': '1.0.1.6 (P40)',
      })!;
      expect(hl1016.proto, 40);

      final ins = cat.byKey('insurgency')!;
      final insRow = decodeFeedRow(ins, {
        'a': '8.8.4.237:27015',
        'n': 'Ins Push',
        'm': 'sinjar',
        'g': 'insurgency',
        'i': 222880,
        'd': 'Insurgency',
        'k': 'g:push,p:nwi/pvp_sustained,battleye,noff',
      })!;
      expect(insRow.mode, 'Push');

      final nmrih = cat.byKey('nmrih')!;
      final nmrihRow = decodeFeedRow(nmrih, {
        'a': '8.8.4.238:27070',
        'n': 'NMRiH Pub',
        'm': 'nmo_broadway',
        'g': 'nmrih',
        'i': 224260,
        'd': 'No More Room in Hell',
        'k': 'objective,classic,ff:off',
      })!;
      expect(nmrihRow.mode, 'Objective');
    });

    test('round-trips optional {h, vm, sf, vx} verdict fields across encodeFeedRow and encodeStaticFeedGzipBytes', () {
      final nowSec = now.millisecondsSinceEpoch ~/ 1000;
      final vx = nowSec + 1800;
      final rows = <ServerRecord>[
        ServerRecord(
          name: 'Loki Dust2',
          game: cs16.name,
          players: 31,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '8.8.4.110',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          bots: 1,
          verifiedHumans: 7,
          verifiedMap: 'de_inferno',
          spoofFlags: SpoofFlags.spoofer | SpoofFlags.mapSpoofed | SpoofFlags.nonA2sProof,
          verdictExpiresAt: vx,
        ),
        ServerRecord(
          name: 'Zero Real Humans',
          game: cs16.name,
          players: 30,
          max: 32,
          map: 'de_nuke',
          pingMs: 0,
          host: '8.8.4.111',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
          verifiedHumans: 0,
          spoofFlags: SpoofFlags.spoofer,
          verdictExpiresAt: vx,
        ),
        ServerRecord(
          name: 'Clean Row Without Verdict',
          game: cs16.name,
          players: 14,
          max: 32,
          map: 'de_train',
          pingMs: 0,
          host: '8.8.4.112',
          port: 27015,
          folder: 'cstrike',
          appId: 10,
        ),
      ];

      final encoded0 = encodeFeedRow(rows[0])!;
      expect(encoded0['h'], 7);
      expect(encoded0['vm'], 'de_inferno');
      expect(encoded0['sf'], 7);
      expect(encoded0['vx'], vx);

      // h == 0 is preserved explicitly (distinct from null/absent).
      final encoded1 = encodeFeedRow(rows[1])!;
      expect(encoded1['h'], 0);
      expect(encoded1.containsKey('vm'), isFalse);
      expect(encoded1['sf'], 1);
      expect(encoded1['vx'], vx);

      // Clean row omits all 4 verdict keys.
      final encoded2 = encodeFeedRow(rows[2])!;
      expect(encoded2.containsKey('h'), isFalse);
      expect(encoded2.containsKey('vm'), isFalse);
      expect(encoded2.containsKey('sf'), isFalse);
      expect(encoded2.containsKey('vx'), isFalse);

      // Streamed gzip encoder matches encodeStaticFeedJson byte-for-byte.
      final jsonText = encodeStaticFeedJson(gameKey: cs16.key, rows: rows, updated: now);
      final gz = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: rows, updated: now);
      expect(utf8.decode(boundedGunzip(gz)!), jsonText);

      final snap = decodeStaticFeedJson(jsonText, cs16, now: now)!;
      expect(snap.rows, hasLength(3));
      expect(snap.rows[0].verifiedHumans, 7);
      expect(snap.rows[0].verifiedMap, 'de_inferno');
      expect(snap.rows[0].spoofFlags, 7);
      expect(snap.rows[0].verdictExpiresAt, vx);

      expect(snap.rows[1].verifiedHumans, 0);
      expect(snap.rows[1].verifiedMap, '');
      expect(snap.rows[1].spoofFlags, SpoofFlags.spoofer);
      expect(snap.rows[1].verdictExpiresAt, vx);

      expect(snap.rows[2].verifiedHumans, isNull);
      expect(snap.rows[2].verifiedMap, '');
      expect(snap.rows[2].spoofFlags, 0);
      expect(snap.rows[2].verdictExpiresAt, isNull);
    });

    test('decodeFeedRow validates {h, vm, sf, vx} invariants (missing vx, >45m clamp, h > p Steam case, sf bit 2 implies bit 1)', () {
      final nowSec = now.millisecondsSinceEpoch ~/ 1000;

      // Missing vx: h and vm must be rejected, while sf can still carry spoofer flag.
      final noVx = decodeFeedRow(
        cs16,
        {'a': '8.8.4.120:27015', 'p': 20, 'x': 32, 'm': 'de_dust2', 'h': 5, 'vm': 'de_nuke', 'sf': 1},
        now: now,
      )!;
      expect(noVx.verifiedHumans, isNull);
      expect(noVx.verifiedMap, '');
      expect(noVx.verdictExpiresAt, isNull);
      expect(noVx.spoofFlags, SpoofFlags.spoofer);

      // vx further than now + 45m is clamped to now + 45m.
      final farVx = decodeFeedRow(
        cs16,
        {'a': '8.8.4.121:27015', 'p': 20, 'x': 32, 'm': 'de_dust2', 'h': 6, 'sf': 1, 'vx': nowSec + 7200},
        now: now,
      )!;
      expect(farVx.verifiedHumans, 6);
      expect(farVx.verdictExpiresAt, nowSec + 45 * 60);

      // Steam stale snapshot case: p=5, h=7, x=32 -> h is clamped to max - bots (32), NOT to p (5).
      final steamStale = decodeFeedRow(
        cs16,
        {'a': '8.8.4.122:27015', 'p': 5, 'x': 32, 'b': 2, 'm': 'de_dust2', 'h': 7, 'sf': 1, 'vx': nowSec + 600},
        now: now,
      )!;
      expect(steamStale.verifiedHumans, 7);

      // h above max - declaredBots is clamped to max - declaredBots.
      final overMax = decodeFeedRow(
        cs16,
        {'a': '8.8.4.123:27015', 'p': 32, 'x': 32, 'b': 4, 'm': 'de_dust2', 'h': 31, 'sf': 1, 'vx': nowSec + 600},
        now: now,
      )!;
      expect(overMax.verifiedHumans, 28);

      // sf bit 2 (mapSpoofed) implies bit 1 (spoofer), and vm == m is omitted.
      final mapBitOnly = decodeFeedRow(
        cs16,
        {'a': '8.8.4.124:27015', 'p': 12, 'x': 32, 'm': 'de_dust2', 'vm': 'de_dust2', 'sf': SpoofFlags.mapSpoofed, 'vx': nowSec + 600},
        now: now,
      )!;
      expect(mapBitOnly.spoofFlags, SpoofFlags.spoofer | SpoofFlags.mapSpoofed);
      expect(mapBitOnly.verifiedMap, '');
    });
  });
}

class _BlackholeHttpNet extends FakeNetwork {
  _BlackholeHttpNet(super.clock);
  bool hang = true;

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    asked.add(url);
    if (hang) {
      await clock.delay(timeoutMs);
      return null;
    }
    return super.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
  }
}
