/// Unit tests for Call of Duty: Modern Warfare 2 (IW4x HTTPS JSON + AlterWare DP) master servers.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/q3.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _dpResponse(List<(List<int>, int)> servers) {
  final parts = <List<int>>[
    const [0xFF, 0xFF, 0xFF, 0xFF],
    latin1Bytes(r'getserversResponse\'),
  ];
  for (final (ip, port) in servers) {
    parts
      ..add([...ip, (port >> 8) & 0xFF, port & 0xFF])
      ..add(latin1Bytes(r'\'));
  }
  parts
    ..add(latin1Bytes('EOT'))
    ..add(const [0, 0, 0]);
  return concatBytes(parts);
}

Uint8List _q3Info(String kv) => concatBytes([
      const [0xFF, 0xFF, 0xFF, 0xFF],
      latin1Bytes('infoResponse\n$kv'),
    ]);

void main() {
  final cat = shippedCatalog();
  final mw2 = cat.byKey('callofduty_mw2')!;

  group('parseIw4x', () {
    test('parses valid IW4x JSON rows, strips Q3 color codes, skips malformed/private entries, and deduplicates', () {
      final json = jsonEncode({
        'servers': [
          {
            'hostname': '^1[US] Sesh ^7Trickshot',
            'gamename': 'IW4',
            'bots': 1,
            'version': 'r5286',
            'clients': 4,
            'gametype': 'sd',
            'gametype_display': 'Search and Destroy',
            'fs_game': 'mods/sesh_server_v2',
            'sv_maxclients': 18,
            'protocol': 153,
            'mapname': 'mp_quarry',
            'ip': '38.54.104.118',
            'port': 28961,
            'isPrivate': 0,
          },
          // Duplicate ip:port must be skipped
          {
            'hostname': 'Duplicate Entry',
            'ip': '38.54.104.118',
            'port': 28961,
            'clients': 10,
            'sv_maxclients': 18,
            'protocol': 153,
          },
          // Valid entry with fs_game: 0 (non-string) and private flag
          {
            'hostname': '[^6HGM^7] ^1Terminal 24/7',
            'gamename': 'IW4',
            'bots': 9,
            'version': 'r5167',
            'clients': 2,
            'gametype': 'war',
            'gametype_display': 'Team Deathmatch',
            'fs_game': 0,
            'sv_maxclients': 18,
            'protocol': 153,
            'mapname': 'mp_terminal',
            'ip': '135.125.188.240',
            'port': 5023,
            'isPrivate': 1,
          },
          // Malformed and non-public entries must be skipped
          'not-a-map',
          {'ip': '127.0.0.1', 'port': 28960, 'hostname': 'Loopback'},
          {'ip': '192.168.1.5', 'port': 28960, 'hostname': 'LAN'},
          {'ip': '10.0.0.2', 'port': 28960, 'hostname': 'RFC1918'},
          {'ip': 'bad-ip', 'port': 28960, 'hostname': 'Invalid'},
          {'ip': '38.54.104.119', 'port': 0, 'hostname': 'ZeroPort'},
          {'ip': '38.54.104.119', 'port': 70000, 'hostname': 'HighPort'},
          {'ip': '38.54.104.119', 'port': '28960', 'hostname': 'StringPort'},
        ],
      });

      final rows = parseIw4x(json, mw2);
      expect(rows.length, 2);

      expect(rows[0].name, '[US] Sesh Trickshot');
      expect(rows[0].game, mw2.name);
      expect(rows[0].host, '38.54.104.118');
      expect(rows[0].port, 28961);
      expect(rows[0].queryPort, 28961);
      expect(rows[0].players, 4);
      expect(rows[0].max, 18);
      expect(rows[0].bots, 1);
      expect(rows[0].map, 'mp_quarry');
      expect(rows[0].mode, 'Search and Destroy');
      expect(rows[0].folder, 'mods/sesh_server_v2');
      expect(rows[0].version, 'r5286');
      expect(rows[0].proto, 153);
      expect(rows[0].desc, 'IW4');
      expect(rows[0].password, isFalse);

      expect(rows[1].name, '[HGM] Terminal 24/7');
      expect(rows[1].host, '135.125.188.240');
      expect(rows[1].port, 5023);
      expect(rows[1].folder, isEmpty);
      expect(rows[1].password, isTrue);
      expect(rows[1].mode, 'Team Deathmatch');
    });

    test('rejects overly deep JSON cleanly via boundedJson maxDepth 16', () {
      final deep = '${'{"a":' * 20}1${'}' * 20}';
      expect(parseIw4x(deep, mw2), isEmpty);
      expect(parseIw4x('[]', mw2), isEmpty);
      expect(parseIw4x('{"servers":"not-a-list"}', mw2), isEmpty);
    });
  });

  group('callofduty_mw2 catalog, slotFor, masterKinds, and identify', () {
    test('catalog loads cleanly with both AlterWare DP and IW4x HTTPS sources', () {
      expect(cat.problems, isEmpty);
      expect(
        mw2.onlineSource,
        'dp:server.alterware.dev/20810/IW4 152;iw4x:https://master.iw4x.io/v1/servers/iw4x?protocol=153',
      );
      expect(hasInternetSource(mw2), isTrue);
      expect(masterKinds['iw4x'], 'Iw4xMaster');
      expect(internetKinds.contains('iw4x'), isTrue);
    });

    test('slotFor exposes AlterWare DP slot without trailing ;iw4x corruption', () {
      final slot = slotFor(cat, mw2);
      expect(slot, isNotNull);
      expect(slot!.id, 'game:callofduty_mw2');
      expect(slot.defaults, ['server.alterware.dev/20810/IW4 152']);
      expect(scanSlot('dp', 'callofduty_mw2'), 'game:callofduty_mw2');
      expect(scanSlot('iw4x', 'callofduty_mw2'), isNull);
    });

    test('identify rules match protocol 142, 152, 153 and gamename IW4', () {
      expect(cat.byRules(const {'gamename': 'IW4'})?.key, 'callofduty_mw2');
      expect(cat.byRules(const {'gamename': 'IW4x'})?.key, 'callofduty_mw2');
      expect(cat.byRules(const {'protocol': '142'})?.key, 'callofduty_mw2');
      expect(cat.byRules(const {'protocol': '152'})?.key, 'callofduty_mw2');
      expect(cat.byRules(const {'protocol': '153'})?.key, 'callofduty_mw2');
      expect(cat.byRules(const {'protocol': '1530'})?.key, isNot('callofduty_mw2'));
    });
  });

  group('iw4xMaster, multi-source InternetLists scan, HTTPS live fallback, and master_tester', () {
    test('InternetLists merges AlterWare DP (152) and IW4x HTTPS (153) servers without duplicates', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 18)
        ..names['server.alterware.dev'] = '198.51.100.5';

      // AlterWare DP master answers getservers IW4 152 with 2 servers (one shared with IW4x list to verify dedup)
      final dpReq = concatBytes([const [0xFF, 0xFF, 0xFF, 0xFF], latin1Bytes('getservers IW4 152 empty full\n')]);
      net.udpServer('198.51.100.5', 20810).on(
        dpReq,
        [
          _dpResponse([
            ([38, 54, 104, 10], 28960),
            ([38, 54, 104, 11], 28961),
          ]),
        ],
      );

      // Live AlterWare server (protocol 152)
      net.udpServer('38.54.104.10', 28960).on(
        q3GetInfo,
        [
          _q3Info(r'\hostname\^3BBC ^7All Mode\gamename\IW4\protocol\152\mapname\mp_rust_long\clients\3\sv_maxclients\18\gametype\dom'),
        ],
      );
      // Shared live server (protocol 152 on DP, also listed in IW4x JSON)
      net.udpServer('38.54.104.11', 28961).on(
        q3GetInfo,
        [
          _q3Info(r'\hostname\Shared Server\gamename\IW4\protocol\152\mapname\mp_highrise\clients\6\sv_maxclients\18\gametype\war'),
        ],
      );
      // Live IW4x server (protocol 153)
      net.udpServer('38.54.104.12', 28962).on(
        q3GetInfo,
        [
          _q3Info(r'\hostname\^1IW4x Live\gamename\IW4\protocol\153\mapname\mp_quarry\clients\5\sv_maxclients\18\gametype\sd'),
        ],
      );

      // IW4x HTTPS JSON returns live 38.54.104.12:28962, silent 38.54.104.13:28963, and overlapping 38.54.104.11:28961
      final iw4xJson = jsonEncode({
        'servers': [
          {
            'hostname': '^1IW4x Live',
            'gamename': 'IW4',
            'bots': 1,
            'version': 'r5286',
            'clients': 5,
            'gametype': 'sd',
            'gametype_display': 'Search and Destroy',
            'sv_maxclients': 18,
            'protocol': 153,
            'mapname': 'mp_quarry',
            'ip': '38.54.104.12',
            'port': 28962,
          },
          {
            'hostname': '^5Silent ^7IW4x Server',
            'gamename': 'IW4',
            'bots': 2,
            'version': 'r5300',
            'clients': 1,
            'gametype': 'war',
            'gametype_display': 'Team Deathmatch',
            'fs_game': 'mods/promod',
            'sv_maxclients': 12,
            'protocol': 153,
            'mapname': 'mp_crash',
            'ip': '38.54.104.13',
            'port': 28963,
          },
          {
            'hostname': 'Shared Server',
            'gamename': 'IW4',
            'version': 'r5286',
            'clients': 6,
            'sv_maxclients': 18,
            'protocol': 153,
            'mapname': 'mp_highrise',
            'ip': '38.54.104.11',
            'port': 28961,
          },
        ],
      });
      net.web[iw4xUrl] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(iw4xJson)));

      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final res = await clock.run(() => InternetLists(env).list(mw2));

      expect(res.rows.length, 4);
      final byAddr = {for (final r in res.rows) '${r.host}:${r.port}': r};
      expect(byAddr.keys, {'38.54.104.10:28960', '38.54.104.11:28961', '38.54.104.12:28962', '38.54.104.13:28963'});
      expect(byAddr['38.54.104.10:28960']!.map, 'mp_rust_long');
      expect(byAddr['38.54.104.12:28962']!.map, 'mp_quarry');
      expect(byAddr['38.54.104.13:28963']!.name, 'Silent IW4x Server');
      expect(byAddr['38.54.104.13:28963']!.folder, 'mods/promod');
      expect(res.sources.map((s) => s.name).toSet(), containsAll(['server.alterware.dev', 'master.iw4x.io']));

      // Silent server falls back cleanly to IW4x HTTPS live details
      final live = await clock.run(() => Queries(env).live(mw2, '38.54.104.13', 28963));
      expect(live.info, isNotNull);
      expect(live.info!.name, 'Silent IW4x Server');
      expect(live.rule('source'), 'IW4x Master (HTTPS)');
      expect(live.rule('protocol'), '153');
      expect(live.rule('fs_game'), 'mods/promod');
    });

    test('iw4xMaster handles HTTP errors and missing responses cleanly', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);

      final noAnswer = await clock.run(() => iw4xMaster(env, mw2, 'iw4x:$iw4xUrl'));
      expect(noAnswer.rows, isEmpty);
      expect(noAnswer.note, contains('did not answer'));

      net.web[iw4xUrl] = (_, _) => HttpAnswer(503, Uint8List(0));
      final err503 = await clock.run(() => iw4xMaster(env, mw2, 'iw4x:$iw4xUrl'));
      expect(err503.rows, isEmpty);
      expect(err503.note, contains('503'));
    });

    test('testMasterEntry probes both AlterWare DP slot and IW4x HTTPS slot', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 22)
        ..names['server.alterware.dev'] = '198.51.100.5'
        ..names['master.iw4x.io'] = '198.51.100.6';

      final dpReq = concatBytes([const [0xFF, 0xFF, 0xFF, 0xFF], latin1Bytes('getservers IW4 152 empty full\n')]);
      net.udpServer('198.51.100.5', 20810).on(
        dpReq,
        [
          _dpResponse([([38, 54, 104, 10], 28960)]),
        ],
      );
      net.web[iw4xUrl] = (_, _) => HttpAnswer(
            200,
            Uint8List.fromList(utf8.encode(jsonEncode({
              'servers': [
                {'ip': '38.54.104.12', 'port': 28962, 'hostname': 'IW4x Test', 'protocol': 153},
              ],
            }))),
          );

      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final dpSlot = slotFor(cat, mw2)!;
      final dpRes = await clock.run(() => testMasterEntry(env, mw2, dpSlot, 'server.alterware.dev/20810/IW4 152'));
      expect(dpRes.ok, isTrue);
      expect(dpRes.count, 1);
      expect(dpRes.ip, '198.51.100.5');

      const iw4xSlot = MasterSlot('iw4x', [iw4xUrl], 443, 'HTTPS');
      final httpsRes = await clock.run(() => testMasterEntry(env, mw2, iw4xSlot, iw4xUrl));
      expect(httpsRes.ok, isTrue);
      expect(httpsRes.count, 1);
      expect(httpsRes.ip, '198.51.100.6');
      expect(httpsRes.port, 443);
    });
  });
}
