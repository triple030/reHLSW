/// Unit tests verifying all Block 2B reversing fixes (A-01 through A-15, A-19, and game URL updates).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart';
import 'package:rehlsw_core/src/query/gs1.dart';
import 'package:rehlsw_core/src/query/gs3.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _nqServerInfo(String addr, String host, String map, int players, int max, int proto) {
  final body = <int>[
    ...latin1.encode(addr), 0,
    ...latin1.encode(host), 0,
    ...latin1.encode(map), 0,
    players,
    max,
    proto,
  ];
  final len = 5 + body.length;
  return Uint8List.fromList([0x80, 0x00, (len >> 8) & 0xFF, len & 0xFF, 0x83, ...body]);
}

Uint8List _sampInfoReply(String ip, int port, String host, String mode, String lang, {int players = 5, int max = 50, bool pw = false}) {
  final addr = parseIPv4(ip)!;
  final b = BytesBuilder()
    ..add([0x53, 0x41, 0x4D, 0x50, addr[0], addr[1], addr[2], addr[3], port & 0xFF, (port >> 8) & 0xFF, 0x69])
    ..addByte(pw ? 1 : 0)
    ..add([players & 0xFF, (players >> 8) & 0xFF, max & 0xFF, (max >> 8) & 0xFF]);
  for (final s in [host, mode, lang]) {
    final bytes = utf8.encode(s);
    b
      ..add(le32(bytes.length))
      ..add(bytes);
  }
  return b.takeBytes();
}

void main() {
  final cat = shippedCatalog();
  final jt = JoinTemplates(cat);

  group('A-01: sourceProtocolOk exempts GoldSrc engine AppIDs', () {
    for (final (key, appId, folder) in const [
      ('counterstrike16', 10, 'cstrike'),
      ('tfc', 20, 'tfc'),
      ('dod_13', 30, 'dod'),
      ('cs_cz', 80, 'czero'),
    ]) {
      test('$key (AppID $appId) keeps protocol 47/48 and rejects WON protocol 46', () {
        final d = cat.byKey(key)!;
        final rec48 = ServerRecord(
          name: 'Live $key',
          game: d.name,
          players: 12,
          max: 32,
          map: 'de_dust2',
          pingMs: 20,
          host: '198.51.100.10',
          port: 27015,
          proto: 48,
          appId: appId,
          folder: folder,
        );
        expect(sourceProtocolOk(d, rec48), isTrue);
        expect(listKeeps(cat, d, rec48), isTrue);
        expect(listKeeps(cat, d, rec48.copyWith(proto: 47)), isTrue);
        expect(listKeeps(cat, d, rec48.copyWith(proto: 46)), isFalse);
      });
    }

    test('Source engine AppIDs still reject GoldSrc protocol 48', () {
      final css = cat.byKey('cs_source')!;
      final tf2 = cat.byKey('teamfortress2')!;
      final sven = cat.byKey('svencoop')!;
      const base = ServerRecord(
        name: 'Srv',
        game: '',
        players: 1,
        max: 16,
        map: 'm',
        pingMs: 10,
        host: '198.51.100.11',
        port: 27015,
        proto: 48,
        appId: 240,
        folder: 'cstrike',
      );
      expect(sourceProtocolOk(css, base), isFalse);
      expect(sourceProtocolOk(tf2, base.copyWith(appId: 440, folder: 'tf')), isFalse);
      expect(sourceProtocolOk(sven, base.copyWith(appId: 225840, folder: 'svencoop')), isFalse);
      expect(sourceProtocolOk(sven, base.copyWith(proto: 17, appId: 225840, folder: 'svencoop')), isTrue);
    });
  });

  group('A-02: netquake uses family nq and detects classic NQ + DarkPlaces', () {
    test('netquake catalog entry uses nq family and parses both classic NQ and DarkPlaces', () {
      final d = cat.byKey('netquake')!;
      expect(d.family, 'nq');
      final fam = Families().of(d)!;
      expect(fam, isA<NetQuakeFamily>());

      const ep = Endpoint('198.51.100.20', 26000);
      final nqPkt = _nqServerInfo('198.51.100.20:26000', 'Classic Quake 1', 'dm4', 4, 16, 3);
      final nqRec = fam.parse(d, nqPkt, ep, 25);
      expect(nqRec, isNotNull);
      expect(nqRec!.name, 'Classic Quake 1');
      expect(nqRec.map, 'dm4');
      expect(nqRec.players, 4);
      expect(nqRec.max, 16);
      expect(nqRec.proto, 3);

      final dpPkt = Uint8List.fromList([
        0xFF, 0xFF, 0xFF, 0xFF,
        ...latin1.encode('statusResponse\n\\gamename\\DarkPlaces-Quake\\protocol\\3\\sv_maxclients\\12\\mapname\\e1m1\\hostname\\DP Quake\n'),
      ]);
      final dpRec = fam.parse(d, dpPkt, ep, 30);
      expect(dpRec, isNotNull);
      expect(dpRec!.name, 'DP Quake');
      expect(dpRec.map, 'e1m1');
      expect(listKeeps(cat, d, dpRec), isTrue);
      expect(listKeeps(cat, cat.byKey('quake3')!, dpRec), isFalse);
    });

    test('Detector identifies classic NetQuake server on port 26000', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final nqPkt = _nqServerInfo('198.51.100.21:26000', 'QuakeSpasm DM', 'dm6', 2, 8, 3);
      net.udpServer('198.51.100.21', 26000).on(nqInfoReq, [nqPkt]);
      final det = Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock)));
      final got = await clock.run(() => det.detect('198.51.100.21', 26000));
      expect(got, isNotNull);
      expect(got!.game, 'NetQuake');
      expect(got.name, 'QuakeSpasm DM');
      expect(got.map, 'dm6');
    });
  });

  group('A-03: SampFamily bulk probe uses per-endpoint IP and port', () {
    test('probesFor embeds target endpoint IPv4 and little-endian port', () {
      final d = cat.byKey('samp')!;
      final fam = SampFamily();
      const ep = Endpoint('203.0.113.42', 7788);
      final pr = fam.probesFor(d, ep).single;
      expect(pr, sampPacket('203.0.113.42', 7788, 0x69));
      expect(pr.sublist(4, 8), [203, 0, 113, 42]);
      expect(pr[8] | (pr[9] << 8), 7788);
    });

    test('probeList with >= 64 SA-MP servers sends per-endpoint packets in bulk mode', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final d = cat.byKey('samp')!;
      final eps = <Endpoint>[];
      for (var i = 1; i <= 70; i++) {
        final ip = '198.51.100.$i';
        final port = 7777 + (i % 5);
        final ep = Endpoint(ip, port);
        eps.add(ep);
        // Only answer when the exact SAMP packet carries this server's own IPv4 and port.
        net.udpServer(ip, port).on(
          sampPacket(ip, port, 0x69),
          [_sampInfoReply(ip, port, 'SA-MP #$i', 'Freeroam', 'English', players: i % 10, max: 50)],
        );
      }
      final q = Queries(QueryEnv(catalog: cat, net: net, clock: clock));
      final rows = await clock.run(() => probeList(q, d, eps));
      expect(rows.length, 70);
      expect(rows.map((r) => '${r.host}:${r.port}').toSet(), eps.map((e) => '${e.host}:${e.port}').toSet());
    });
  });

  group('A-04: steamUrl checks steamRuns and steamNoConnect before title matching', () {
    test('projectzomboid and arma3 return null from steamUrl and plan steam://run', () {
      final pz = cat.byKey('projectzomboid')!;
      final arma3 = cat.byKey('arma3')!;
      expect(steamUrl(pz, pz.name, '198.51.100.30', 16261), isNull);
      expect(steamUrl(arma3, arma3.name, '198.51.100.31', 2302), isNull);
      expect(steamUrlByTitle('Insurgency', '198.51.100.30', 27015), 'steam://connect/198.51.100.30:27015');

      const stubPz = JoinEntry(id: 'pz', title: 'Project Zomboid', gameKey: 'projectzomboid', steamAppId: 108600, useSteam: true);
      final plan = planStart(
        stubPz,
        def: pz,
        join: const JoinTarget(['+connect', '198.51.100.30:16261'], ipv4: '198.51.100.30', port: 16261, game: 'Project Zomboid'),
        windows: true,
      );
      expect(plan.bySteam, isTrue);
      expect(plan.url, startsWith('steam://run/108600//'));
    });
  });

  group('A-05: gameSpyNamesOf includes gs2 sources (Halo, Halo CE, BF2)', () {
    test('parses gs2:GAME:KEY and gs2:HOST/PORT:GAME:KEY', () {
      expect(gameSpyNamesOf('gs2:halor:e4Rd9J'), ['halor']);
      expect(gameSpyNamesOf('gs2:halom:e4Rd9J'), ['halom']);
      expect(gameSpyNamesOf('bflist:bf2;gs2:master.playbf2.ru/28910:battlefield2:hW6m9a;gs1:battlefield2:hW6m9a'), ['battlefield2', 'battlefield2']);
    });

    test('lanOwnerSure and Detector resolve Halo and Halo CE by gamename', () async {
      final group = lanFamily(cat, 'gs1');
      final haloRec = const ServerRecord(
        name: 'Halo LAN',
        game: '',
        players: 4,
        max: 16,
        map: 'bloodgulch',
        pingMs: 5,
        host: '192.168.1.50',
        port: 2302,
        gameKey: 'halor',
      );
      final (hOwner, hSure) = lanOwnerSure(cat, group, haloRec);
      expect(hOwner?.key, 'halo');
      expect(hSure, isTrue);

      final (ceOwner, ceSure) = lanOwnerSure(cat, group, haloRec.copyWith(gameKey: 'halom'));
      expect(ceOwner?.key, 'haloce');
      expect(ceSure, isTrue);

      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final srv = net.udpServer('198.51.100.55', 2302);
      srv.on(gs1Basic, [latin1Bytes(r'\gamename\halom\gamever\01.00.10.0621\final\')]);
      srv.on(gs1Info, [latin1Bytes(r'\hostname\Halo CE Pub\hostport\2302\mapname\bloodgulch\numplayers\8\maxplayers\16\final\')]);
      final det = Detector(Queries(QueryEnv(catalog: cat, net: net, clock: clock)));
      final got = await clock.run(() => det.detect('198.51.100.55', 2302));
      expect(got, isNotNull);
      expect(got!.game, 'Halo Custom Edition');
    });
  });

  group('A-06: Sven Co-op 5 (AppID 225840) is not rewritten to hl.exe -game svencoop', () {
    test('resolveSteamGoldSrcEntry excludes 225840 while standalone svencoop.exe joins directly without -game svencoop', () {
      const hlExe = JoinEntry(id: 'hl', title: 'Half-Life', exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe', gameKey: 'halflife_steam', steamAppId: 70);
      const svenStub = JoinEntry(id: 'sven', title: 'Sven Co-op', gameKey: 'svencoop', steamAppId: 225840, useSteam: true);
      const csStub = JoinEntry(id: 'cs', title: 'Counter-Strike 1.6', gameKey: 'counterstrike16', steamAppId: 10, useSteam: true);
      final svenDef = cat.byKey('svencoop')!;

      final resSven = resolveSteamGoldSrcEntry(svenStub, const [hlExe, svenStub]);
      expect(resSven.exe, isEmpty);
      expect(resSven.launchOptions, isEmpty);
      expect(joinsDirectGoldSrc(svenStub, svenDef), isFalse);

      const svenStandalone = JoinEntry(
        id: 'sven2',
        title: 'Sven Co-op',
        exe: r'C:\Steam\steamapps\common\Sven Co-op\svencoop.exe',
        gameKey: 'svencoop',
        steamAppId: 225840,
        useSteam: true,
      );
      expect(joinsDirectGoldSrc(svenStandalone, svenDef), isTrue);
      expect(
        withGoldSrcMod(svenDef, svenStandalone, const ['+connect', '198.51.100.1:27015'], mod: 'svencoop'),
        const ['+connect', '198.51.100.1:27015'],
      );

      final resCs = resolveSteamGoldSrcEntry(csStub, const [hlExe, csStub]);
      expect(resCs.exe, hlExe.exe);
      expect(resCs.launchOptions, '-game cstrike');
      expect(joinsDirectGoldSrc(resCs, cat.byKey('counterstrike16')), isTrue);
    });
  });

  group('A-07: queryPort offsets and Queries.probeServer queryPorts fallback', () {
    test('gs1, gs3, and frostbite queryPort offsets match each engine', () {
      final gs1 = Gamespy1Family();
      final gs3 = Gamespy3Family();
      final fb = FrostbiteFamily();

      expect(gs1.queryPort(cat.byKey('ut2003')!, 7777), 7787);
      expect(gs1.queryPort(cat.byKey('unreal2')!, 7777), 7787);
      expect(gs1.queryPort(cat.byKey('avp2')!, 27888), 27888);
      expect(gs1.queryPort(cat.byKey('renegade')!, 4848), 25300);

      expect(gs3.queryPort(cat.byKey('swat4')!, 10480), 10481);
      expect(gs3.queryPort(cat.byKey('armedassault')!, 2302), 2303);
      expect(gs3.queryPort(cat.byKey('tribesvengeance')!, 7777), 7778);
      expect(gs3.queryPort(cat.byKey('stalker')!, 5445), 5447);
      expect(gs3.queryPort(cat.byKey('battlefield2')!, 16567), 29900);
      expect(gs3.queryPort(cat.byKey('battlefield2142')!, 16567), 29900);
      expect(gs3.queryPort(cat.byKey('battlefield2142')!, 17567), 29900);
      expect(gs3.queryPort(cat.byKey('bfvietnam')!, 15567), 23000);
      expect(gs3.queryPort(cat.byKey('vietcong2')!, 5425), 19967);

      expect(fb.queryPort(cat.byKey('battlefield_bc2')!, 19567), 48888);
      expect(fb.queryPort(cat.byKey('battlefield3')!, 25200), 47200);
    });

    test('gs1 parse keeps from.port for avp2 when hostport is omitted', () {
      final gs1 = Gamespy1Family();
      final avp2 = cat.byKey('avp2')!;
      final rec = gs1.parse(avp2, latin1Bytes(r'\hostname\AvP2 Server\mapname\DM_Leadworks\numplayers\2\maxplayers\16\final\'), const Endpoint('198.51.100.40', 27888), 15);
      expect(rec, isNotNull);
      expect(rec!.port, 27888);
    });

    test('Queries.probeServer falls back through d.queryPorts when queryPort is 0', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final valheim = cat.byKey('valheim')!;
      // Valheim game port 2456 is silent; A2S answers on query port +1 = 2457.
      final a2s = Uint8List.fromList([
        0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17,
        ...utf8.encode('Valheim Coop\x00World1\x00valheim\x00Valheim\x00'),
        0x00, 0x00, // 16-bit appid is 0 when Steam AppID > 65535 (matched via folder)
        3, 10, 0, 0x64, 0x6C, 0, 0,
        ...utf8.encode('0.219.16\x00'),
      ]);
      net.udpServer('198.51.100.60', 2457).on(a2sInfoRequest, [a2s]);
      final q = Queries(QueryEnv(catalog: cat, net: net, clock: clock));
      final rec = await clock.run(() => q.probeServer(valheim, '198.51.100.60', 2456));
      expect(rec, isNotNull);
      expect(rec!.name, 'Valheim Coop');
      expect(rec.port, 2456);
      expect(rec.queryPort, 2457);
    });
  });

  group('A-08 & A-19: Password CLI arguments and URL-scheme join args', () {
    test('empty joinArgs games never get synthetic +password', () {
      for (final key in const ['minecraft', 'minecraft_be']) {
        final d = cat.byKey(key)!;
        expect(withPassword(d, const [], 'Secret123'), isEmpty);
        expect(joinArgsFor(jt, d, '198.51.100.1', 25565, password: 'Secret123'), isEmpty);
      }
    });

    test('per-game password templates produce engine-native CLI switches', () {
      expect(joinArgsFor(jt, cat.byKey('samp')!, '198.51.100.1', 7777, password: 'Sec1'), ['--password', 'Sec1', '--host', '198.51.100.1', '--port', '7777']);
      expect(joinArgsFor(jt, cat.byKey('soldat')!, '198.51.100.1', 23073, password: 'Sec1'), ['-join', '198.51.100.1', '23073', 'Sec1']);
      expect(joinArgsFor(jt, cat.byKey('soldat')!, '198.51.100.1', 23073), ['-join', '198.51.100.1', '23073']);
      expect(joinArgsFor(jt, cat.byKey('moh_airborne')!, '198.51.100.1', 12300, password: 'Sec1'), ['198.51.100.1:12300?password=Sec1']);
      expect(joinArgsFor(jt, cat.byKey('ravenshield')!, '198.51.100.1', 7777, password: 'Sec1'), ['198.51.100.1:7777?password=Sec1']);
    });

    test('openra games never inject +password', () {
      for (final key in const ['openra_ra', 'openra_cnc', 'openra_d2k']) {
        final d = cat.byKey(key)!;
        expect(joinArgsFor(jt, d, '198.51.100.1', 1234, password: 'Sec1'), ['Launch.Connect=198.51.100.1:1234']);
      }
    });

    test('IW4x clientConnectArgs forwards password via --game-args and strips cleanly when empty', () {
      const connect = '--game-args +set --game-args password --game-args <PASSWORD> --game-args +connect --game-args <ADDRPORT>';
      expect(
        clientConnectArgs(connect, '198.51.100.1:28960', 'Sec1'),
        ['--game-args', '+set', '--game-args', 'password', '--game-args', 'Sec1', '--game-args', '+connect', '--game-args', '198.51.100.1:28960'],
      );
      expect(
        clientConnectArgs(connect, '198.51.100.1:28960', ''),
        ['--game-args', '+connect', '--game-args', '198.51.100.1:28960'],
      );
    });

    test('A-19: URL-scheme games (mtasa, fivem) never get +password prepended', () {
      expect(joinArgsFor(jt, cat.byKey('multitheftauto')!, '198.51.100.1', 22003, password: 'Sec1'), ['mtasa://198.51.100.1:22003']);
      expect(joinArgsFor(jt, cat.byKey('fivem')!, '198.51.100.1', 30120, password: 'Sec1'), ['fivem://connect/198.51.100.1:30120']);
    });
  });

  group('A-09: neverwinter NWN template keeps port', () {
    test('NWN template builds +connect <HOST>:<PORT>', () {
      final d = cat.byKey('neverwinter')!;
      expect(jt.build(d, '198.51.100.5', 5122), ['+connect', '198.51.100.5:5122']);
      expect(jt.build(d, '198.51.100.5', 5122, password: 'Sec1'), ['+password', 'Sec1', '+connect', '198.51.100.5:5122']);
    });
  });

  group('A-10: slotFor splits multi-source strings and supports gs2', () {
    test('warfork, doom, doom2, callofduty_mw2 slots have no trailing ;source corruption', () {
      for (final key in const ['warfork', 'doom', 'doom2', 'callofduty_mw2']) {
        final slot = slotFor(cat, cat.byKey(key)!)!;
        expect(slot.defaults, isNotEmpty, reason: key);
        for (final entry in slot.defaults) {
          expect(entry, isNot(contains(';')), reason: '$key: $entry');
        }
      }
    });

    test('halo and haloce get gs2 slot with hosthpc.com/28910', () {
      for (final key in const ['halo', 'haloce']) {
        final slot = slotFor(cat, cat.byKey(key)!)!;
        expect(slot.id, 'gs2');
        expect(slot.defaultPort, 28910);
        expect(slot.transport, 'TCP');
        expect(slot.defaults, contains('hosthpc.com/28910'));
      }
    });
  });

  group('A-11: masterKinds matches internetKinds', () {
    test('soldat, quakeone, swat4, bflist, iw4x are registered in masterKinds', () {
      expect(masterKinds['soldat'], 'SoldatMaster');
      expect(masterKinds['quakeone'], 'QuakeOneMaster');
      expect(masterKinds['swat4'], 'Swat4Master');
      expect(masterKinds['bflist'], 'BflistMaster');
      expect(masterKinds['iw4x'], 'Iw4xMaster');
      for (final k in internetKinds) {
        expect(masterKinds.containsKey(k), isTrue, reason: 'missing $k in masterKinds');
      }
    });
  });

  group('A-12: master_tester does not burst 5 concurrent dpmaster packets', () {
    test('sends a single protocol 68 packet when dpmaster responds', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 25)..names['master.example.org'] = '198.51.100.70';
      final resp = concatBytes([
        const [0xFF, 0xFF, 0xFF, 0xFF],
        latin1Bytes(r'getserversResponse\'),
        const [198, 51, 100, 1, 0x6D, 0x38],
        latin1Bytes(r'\EOT'),
        const [0, 0, 0],
      ]);
      net.udpServer('198.51.100.70', 27950).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF], [resp]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final q3 = cat.byKey('quake3')!;
      final slot = slotFor(cat, q3)!;
      final out0 = env.traffic.packetsOut;
      final res = await clock.run(() => testMasterEntry(env, q3, slot, 'master.example.org'));
      expect(res.ok, isTrue);
      expect(res.count, 1);
      expect(env.traffic.packetsOut - out0, 1, reason: 'must not burst 5 packets simultaneously');
    });
  });

  group('A-13: Q3-family, Quake 2, and QuakeWorld mod templates', () {
    for (final (key, noMod, mod) in const [
      ('quake3', 'baseq3', 'osp'),
      ('openarena', 'baseoa', 'excessive'),
      ('warfork', 'basewf', 'bomb'),
      ('rtcw', 'main', 'osp'),
      ('jediknight2', 'base', 'japlus'),
      ('jediacademy', 'base', 'MBII'),
      ('soldierfortune2', 'base', 'rocmod'),
      ('warsow', 'basewsw', 'racesow'),
    ]) {
      test('$key passes +set fs_game for $mod and omits it for $noMod', () {
        final d = cat.byKey(key)!;
        expect(jt.build(d, '198.51.100.8', 27960, mod: mod), ['+set', 'fs_game', mod, '+connect', '198.51.100.8:27960']);
        expect(jt.build(d, '198.51.100.8', 27960, mod: noMod), ['+connect', '198.51.100.8:27960']);
      });
    }

    test('quake2 passes +set game for mods and omits it for baseq2', () {
      final q2 = cat.byKey('quake2')!;
      expect(jt.build(q2, '198.51.100.8', 27910, mod: 'action'), ['+set', 'game', 'action', '+connect', '198.51.100.8:27910']);
      expect(jt.build(q2, '198.51.100.8', 27910, mod: 'baseq2'), ['+connect', '198.51.100.8:27910']);
    });

    test('quakeworld EZQ template passes -game and +set password, omitting -game for qw', () {
      final qw = cat.byKey('quakeworld')!;
      expect(
        jt.build(qw, '198.51.100.8', 27500, mod: 'fortress', password: 'secret'),
        ['-game', 'fortress', '+set', 'password', 'secret', '+connect', '198.51.100.8:27500'],
      );
      expect(jt.build(qw, '198.51.100.8', 27500, mod: 'qw'), ['+connect', '198.51.100.8:27500']);
    });
  });

  group('A-15 & URL fixes: Doom3 disconnect, DOOM -iwad exclusion, BF2/BF2142 identify, game URLs', () {
    test('Doom3 Disable ID video uses [+disconnect] without trailing 1', () {
      final p = jt.params(cat.byKey('doom3')).firstWhere((x) => x.name == 'Disable ID video');
      expect(p.values, ['+disconnect']);
    });

    test('DOOM -iwad options are mutually exclusive across all 7 IWADs', () {
      final params = jt.params(cat.byKey('doom'));
      final iwads = [for (final p in params) if (p.values.isNotEmpty && p.values.first == '-iwad') p];
      expect(iwads.length, 7);
      final names = {for (final p in iwads) p.name};
      for (final p in iwads) {
        expect(p.incompatibleNames.toSet(), names.difference({p.name}), reason: p.name);
      }
      final plutonia = iwads.firstWhere((p) => p.name == 'IWAD: Plutonia');
      final tnt = iwads.firstWhere((p) => p.name == 'IWAD: TNT Evilution');
      final step1 = GameOptions.setParam(plutonia, '-fast', true, all: params);
      expect(step1, '-fast -iwad plutonia.wad');
      final step2 = GameOptions.setParam(tnt, step1, true, all: params);
      expect(step2, '-fast -iwad tnt.wad');
    });

    test('battlefield2 and battlefield2142 identify rules distinguish both games', () {
      expect(cat.byRules(const {'gamename': 'battlefield2'})?.key, 'battlefield2');
      expect(cat.byRules(const {'gamevariant': 'bf2'})?.key, 'battlefield2');
      expect(cat.byRules(const {'gamename': 'stella'})?.key, 'battlefield2142');
      expect(cat.byRules(const {'gamevariant': 'bf2142'})?.key, 'battlefield2142');
    });

    test('updated game download URLs point to verified reachable hosts', () {
      expect(cat.byKey('openarena')!.download, 'https://sourceforge.net/projects/oarena/files/');
      expect(cat.byKey('odamex')!.download, 'https://github.com/odamex/odamex/releases');
      expect(cat.byKey('doom')!.download, 'https://github.com/UZDoom/UZDoom/releases');
      expect(cat.byKey('doom2')!.download, 'https://github.com/UZDoom/UZDoom/releases');
      expect(cat.byKey('minecraft')!.download, 'https://www.minecraft.net/en-us/download');
    });
  });
}
