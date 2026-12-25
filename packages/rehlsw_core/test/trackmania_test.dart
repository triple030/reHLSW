/// Unit and loopback TCP tests for TrackMania GBXRemote 2 query, RCON, LAN discovery, and tmtp:// join.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

class _MockGbxServer {
  _MockGbxServer(this.server, this.port, this.calls);

  final ServerSocket server;
  final int port;
  final List<(String, List<String>)> calls;

  Future<void> close() => server.close();
}

/// Spins up a real loopback TCP server speaking GBXRemote 2.
Future<_MockGbxServer> _startMockGbx({
  String handshake = trackmaniaHandshake,
  bool requireUserAuth = false,
  bool mapInfoOnly = false,
  bool sendCallbackBeforeReply = false,
  bool sendOversizedFrame = false,
  String superAdminPassword = 'secret',
  String adminPassword = 'adminpw',
  String versionName = 'TmForever',
  String serverName = r'$o$f00LAN $gArena $$1',
  String mapName = r'$0afA01-Race $l[https://example.com]Pro$l',
  int gamePort = 2350,
}) async {
  final calls = <(String, List<String>)>[];
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);

  server.listen((socket) {
    final buf = <int>[];
    var authedRole = '';
    var callbackSeq = 1;

    // Send handshake immediately on connect.
    final hs = ascii.encode(handshake);
    final hsFrame = Uint8List(4 + hs.length);
    ByteData.sublistView(hsFrame, 0, 4).setUint32(0, hs.length, Endian.little);
    hsFrame.setRange(4, hsFrame.length, hs);
    socket.add(hsFrame);

    void sendResponse(int handle, String xml) {
      if (sendOversizedFrame) {
        final bad = Uint8List(8);
        ByteData.sublistView(bad)
          ..setUint32(0, trackmaniaMaxFrame + 1024, Endian.little)
          ..setUint32(4, handle, Endian.little);
        socket.add(bad);
        return;
      }
      if (sendCallbackBeforeReply) {
        final cbXml = gbxEncodeCall('TrackMania.PlayerChat', [1, 'racer1', 'gl hf', false]);
        socket.add(gbxFramePacket(callbackSeq++, cbXml));
      }
      socket.add(gbxFramePacket(handle, xml));
    }

    socket.listen(
      (chunk) {
        buf.addAll(chunk);
        while (buf.length >= 8) {
          final hdr = ByteData.sublistView(Uint8List.fromList(buf.sublist(0, 8)));
          final size = hdr.getUint32(0, Endian.little);
          final handle = hdr.getUint32(4, Endian.little);
          if (buf.length < 8 + size) break;
          final payload = utf8.decode(buf.sublist(8, 8 + size));
          buf.removeRange(0, 8 + size);

          final methodMatch = RegExp(r'<methodName>([^<]+)</methodName>').firstMatch(payload);
          final method = methodMatch?.group(1) ?? '';
          final paramMatches = RegExp(r'<(?:string|int|i4|boolean)>([^<]*)</(?:string|int|i4|boolean)>')
              .allMatches(payload)
              .map((m) => m.group(1)!)
              .toList();
          calls.add((method, paramMatches));

          if (method == 'Authenticate') {
            final u = paramMatches.isNotEmpty ? paramMatches[0] : '';
            final p = paramMatches.length > 1 ? paramMatches[1] : '';
            final ok = (u == 'SuperAdmin' && p == superAdminPassword) ||
                (u == 'Admin' && p == adminPassword) ||
                (u == 'User' && p == 'User');
            if (ok) authedRole = u;
            sendResponse(handle, gbxEncodeResponse(ok));
            continue;
          }

          if (requireUserAuth && authedRole.isEmpty) {
            sendResponse(handle, gbxEncodeFault(-1000, 'Permission denied.'));
            continue;
          }

          switch (method) {
            case 'GetServerOptions':
              sendResponse(
                handle,
                gbxEncodeResponse({
                  'Name': serverName,
                  'Comment': r'$iWelcome to $fffLAN!',
                  'Password': 'lanpw',
                  'CurrentMaxPlayers': 32,
                  'CurrentMaxSpectators': 8,
                }),
              );
            case 'GetServerName':
              sendResponse(handle, gbxEncodeResponse(serverName));
            case 'GetVersion':
              sendResponse(
                handle,
                gbxEncodeResponse({
                  'Name': versionName,
                  'Version': '2.11.26',
                  'Build': '2011-02-21',
                }),
              );
            case 'GetStatus':
              sendResponse(handle, gbxEncodeResponse({'Code': 4, 'Name': 'Running - Play'}));
            case 'GetCurrentChallengeInfo':
              if (mapInfoOnly) {
                sendResponse(handle, gbxEncodeFault(-506, 'Method unknown'));
              } else {
                sendResponse(
                  handle,
                  gbxEncodeResponse({
                    'Name': mapName,
                    'Author': r'$ff0Nadeo',
                    'Environnement': 'Stadium',
                    'Mood': 'Day',
                  }),
                );
              }
            case 'GetCurrentMapInfo':
              sendResponse(
                handle,
                gbxEncodeResponse({
                  'Name': mapName,
                  'Author': 'Nadeo',
                  'Environment': 'Stadium',
                  'Mood': 'Sunset',
                }),
              );
            case 'GetGameInfos':
              sendResponse(
                handle,
                gbxEncodeResponse({
                  'CurrentGameInfos': {'GameMode': 1, 'TimeAttackLimit': 300000},
                }),
              );
            case 'GetPlayerList':
              sendResponse(
                handle,
                gbxEncodeResponse([
                  {
                    'Login': 'speedy_01',
                    'NickName': r'$0f0Speedy$z Racer',
                    'LadderRanking': 1250,
                    'SpectatorStatus': 0,
                    'TeamId': 0,
                  },
                  {
                    'Login': 'watcher_02',
                    'NickName': r'$aaaSpecGuy',
                    'LadderRanking': 0,
                    'SpectatorStatus': 1,
                    'TeamId': -1,
                  },
                ]),
              );
            case 'GetChallengeList':
              sendResponse(
                handle,
                gbxEncodeResponse([
                  {'Name': r'$0f0A01-Race', 'FileName': 'Challenges/A01-Race.Challenge.Gbx'},
                  {'Name': r'$f00B02-Drift', 'FileName': 'Challenges/B02-Drift.Challenge.Gbx'},
                ]),
              );
            case 'GetBanList':
              sendResponse(
                handle,
                gbxEncodeResponse([
                  {'Login': 'rammer99', 'ClientName': r'$f00Rammer'},
                ]),
              );
            case 'GetSystemInfo':
              sendResponse(
                handle,
                gbxEncodeResponse({
                  'PublishedIp': '127.0.0.1',
                  'Port': gamePort,
                  'P2PPort': 3450,
                  'ServerLogin': 'my_lan_srv',
                }),
              );
            case 'ChatSendServerMessage' || 'NextChallenge' || 'RestartChallenge' || 'Kick' || 'Ban' || 'UnBan' || 'SetServerName' || 'SetMaxPlayers':
              sendResponse(handle, gbxEncodeResponse(true));
            default:
              sendResponse(handle, gbxEncodeFault(-506, 'Unknown method $method'));
          }
        }
      },
      onError: (_) {},
    );
  });

  return _MockGbxServer(server, server.port, calls);
}

class _FakeLanNet implements LanSearchNet {
  _FakeLanNet(this.nets, this.pingable, this.net);

  final List<(String, String)> nets;
  final Set<String> pingable;
  final FakeNetwork net;

  @override
  List<(String, String)> networks() => nets;

  @override
  Future<bool> ping(String ip, int timeoutMs) async => pingable.contains(ip);

  @override
  Future<BulkUdp?> broadcastUdp() => net.bulkUdp();
}

void main() {
  final cat = shippedCatalog();

  group('TrackMania formatting & XML-RPC codec', () {
    test('stripTrackmaniaCodes removes color, style, links, and unescapes double dollar', () {
      expect(stripTrackmaniaCodes(r'$o$f00Fast $gLAN $l[https://example.com]Server$l'), 'Fast LAN Server');
      expect(stripTrackmaniaCodes(r'$s$fffPrice $$50 $i$w$n$t$m$zOK'), r'Price $50 OK');
      expect(stripTrackmaniaCodes(r'$h[maniaplanet://#join=abc]Click$h $<tag$> $"q'), 'Click tag q');
      expect(stripTrackmaniaCodes(r'$$f00 literal'), r'$f00 literal');
      expect(stripTrackmaniaCodes('Plain Name'), 'Plain Name');
    });

    test('gbxEncodeCall escapes XML entities and encodes primitives, arrays, and structs', () {
      final xml = gbxEncodeCall('ChatSendServerMessage', [
        'A & B <C> "D" \'E\'',
        42,
        true,
        false,
        [1, 'two'],
        {'Key': 'Val'},
      ]);
      expect(xml, contains('<methodName>ChatSendServerMessage</methodName>'));
      expect(xml, contains('A &amp; B &lt;C&gt; &quot;D&quot; &apos;E&apos;'));
      expect(xml, contains('<int>42</int>'));
      expect(xml, contains('<boolean>1</boolean>'));
      expect(xml, contains('<boolean>0</boolean>'));
      expect(xml, contains('<array><data><value><int>1</int></value><value><string>two</string></value></data></array>'));
      expect(xml, contains('<struct><member><name>Key</name><value><string>Val</string></value></member></struct>'));
    });

    test('gbxDecodeResponse decodes structs, arrays, entities, bare values, and faults', () {
      final structXml = gbxEncodeResponse({
        'Name': 'A & B <1>',
        'Players': 12,
        'Locked': true,
        'Ratio': 1.5,
        'Tags': ['lan', 'stadium'],
      });
      final res = gbxDecodeResponse(structXml);
      expect(res, isNotNull);
      expect(res!.isFault, isFalse);
      final map = res.value! as Map<String, Object?>;
      expect(map['Name'], 'A & B <1>');
      expect(map['Players'], 12);
      expect(map['Locked'], isTrue);
      expect(map['Ratio'], 1.5);
      expect(map['Tags'], ['lan', 'stadium']);

      // Bare text inside <value> without <string>.
      final bare = gbxDecodeResponse('<methodResponse><params><param><value>Bare &amp; Text</value></param></params></methodResponse>');
      expect(bare?.value, 'Bare & Text');

      // Fault response.
      final fault = gbxDecodeResponse(gbxEncodeFault(-506, 'Method unknown'));
      expect(fault, isNotNull);
      expect(fault!.isFault, isTrue);
      expect(fault.fault!.code, -506);
      expect(fault.fault!.message, 'Method unknown');
    });

    test('gbxHandshakeBytes produces 11-byte LE length + GBXRemote 2', () {
      final b = gbxHandshakeBytes();
      expect(b.length, 15);
      expect(ByteData.sublistView(b, 0, 4).getUint32(0, Endian.little), 11);
      expect(ascii.decode(b.sublist(4)), 'GBXRemote 2');
    });
  });

  group('TrackMania GBXRemote 2 loopback TCP query', () {
    test('queries server info, strips codes, skips interleaved callbacks, and returns players/rules', () async {
      final mock = await _startMockGbx(sendCallbackBeforeReply: true);
      addTearDown(mock.close);

      final clock = SystemClock();
      final env = QueryEnv(catalog: cat, net: IoNetwork(clock), clock: clock);
      final q = Queries(env);
      final d = cat.byKey('trackmania_nf')!;

      final live = await q.live(d, '127.0.0.1', mock.port);
      expect(live.info, isNotNull);
      expect(live.info!.name, r'LAN Arena $1');
      expect(live.info!.map, 'A01-Race Pro');
      expect(live.info!.players, 2);
      expect(live.info!.max, 32);
      expect(live.info!.password, isTrue);
      expect(live.info!.version, '2.11.26');
      expect(live.info!.mode, 'TimeAttack');
      expect(live.info!.port, 2350);
      expect(live.info!.queryPort, mock.port);

      expect(live.players, hasLength(2));
      expect(live.players[0].name, 'Speedy Racer');
      expect(live.players[0].score, 1250);
      expect(live.players[0].ping, 'speedy_01');
      expect(live.players[0].team, 'Blue');
      expect(live.players[1].name, 'SpecGuy');
      expect(live.players[1].ping, 'Spec');

      expect(live.rule('environment'), 'Stadium');
      expect(live.rule('status'), 'Running - Play');
      expect(live.rule('serverLogin'), 'my_lan_srv');
    });

    test('falls back to Authenticate(User, User) and GetCurrentMapInfo when required', () async {
      final mock = await _startMockGbx(requireUserAuth: true, mapInfoOnly: true);
      addTearDown(mock.close);

      final clock = SystemClock();
      final env = QueryEnv(catalog: cat, net: IoNetwork(clock), clock: clock);
      final d = cat.byKey('trackmania_nf')!;
      final res = await trackmaniaQuery(env, d, '127.0.0.1', mock.port);
      expect(res, isNotNull);
      expect(res!.record.name, r'LAN Arena $1');
      expect(res.record.map, 'A01-Race Pro');
      expect(mock.calls.any((c) => c.$1 == 'Authenticate' && c.$2.length == 2 && c.$2[0] == 'User'), isTrue);
      expect(mock.calls.any((c) => c.$1 == 'GetCurrentMapInfo'), isTrue);
    });

    test('rejects invalid handshake and oversized frames cleanly', () async {
      final badHs = await _startMockGbx(handshake: 'HTTP/1.1 200');
      addTearDown(badHs.close);
      final clock = SystemClock();
      final env = QueryEnv(catalog: cat, net: IoNetwork(clock), clock: clock);
      final d = cat.byKey('trackmania_nf')!;
      expect(await trackmaniaQuery(env, d, '127.0.0.1', badHs.port), isNull);

      final bigFrame = await _startMockGbx(sendOversizedFrame: true);
      addTearDown(bigFrame.close);
      expect(await trackmaniaQuery(env, d, '127.0.0.1', bigFrame.port), isNull);
    });

    test('TrackmaniaFamily maps default game ports 2350-2351 to XML-RPC ports 5000-5001', () {
      final fam = TrackmaniaFamily();
      final d = cat.byKey('trackmania_nf')!;
      expect(fam.queryPort(d, 2350), 5000);
      expect(fam.queryPort(d, 2351), 5001);
      expect(fam.queryPort(d, 5000), 5000);
      expect(fam.queryPort(d, 41234), 41234);
    });
  });

  group('TrackMania GBXRemote 2 RCON', () {
    test('authenticates as SuperAdmin, skips callbacks, executes shortcuts and raw XML-RPC calls', () async {
      final mock = await _startMockGbx(sendCallbackBeforeReply: true);
      addTearDown(mock.close);

      final d = cat.byKey('trackmania_nf')!;
      final pair = rconSetFor(cat, d);
      expect(pair, isNotNull);
      expect(pair!.$1.protocol, 'GBX');
      expect(pair.$1.extraPort, isTrue);
      expect(rconDefaultPortFor(d.key, pair.$1), 5000);

      final clock = SystemClock();
      final client = RconClient(IoNetwork(clock), clock, '127.0.0.1', mock.port, 'secret', pair.$1);
      addTearDown(client.close);

      final initial = await client.connect();
      final players = parseRconPlayers(initial);
      expect(players, hasLength(2));
      expect(players[0].name, 'Speedy Racer');
      expect(players[0].id, 'speedy_01');
      expect(players[0].slot, 'speedy_01');

      final maps = await client.maps();
      expect(maps, ['A01-Race', 'B02-Drift']);

      final bans = await client.bans();
      expect(bans, hasLength(1));
      expect(bans[0].value, 'rammer99');

      expect((await client.say('Race starts now')).trim(), 'OK');
      expect((await client.exec('next')).trim(), 'OK');
      expect((await client.exec('restart')).trim(), 'OK');
      expect((await client.kick(players[0], reason: 'AFK')).trim(), 'OK');
      expect((await client.ban(players[0], 0)).trim(), 'OK');
      expect((await client.unban(bans[0])).trim(), 'OK');

      final status = await client.exec('status');
      expect(status, contains(r'Server: LAN Arena $1'));
      expect(status, contains('Map: A01-Race Pro'));
      expect(status, contains('Status: Running - Play'));

      // Direct raw XML-RPC method calls.
      expect((await client.exec('SetServerName My LAN Party')).trim(), 'OK');
      final sysOut = await client.exec('GetSystemInfo');
      expect(sysOut, contains('"ServerLogin":"my_lan_srv"'));
      expect((await client.exec('SetMaxPlayers 16')).trim(), 'OK');

      expect(mock.calls.any((c) => c.$1 == 'Authenticate' && c.$2[0] == 'SuperAdmin'), isTrue);
      expect(mock.calls.any((c) => c.$1 == 'SetServerName' && c.$2.length == 1 && c.$2[0] == 'My LAN Party'), isTrue);
      expect(mock.calls.any((c) => c.$1 == 'SetMaxPlayers' && c.$2.length == 1 && c.$2[0] == '16'), isTrue);
    });

    test('falls back to Admin login and rejects wrong password', () async {
      final mock = await _startMockGbx(superAdminPassword: 'super', adminPassword: 'onlyadmin');
      addTearDown(mock.close);
      final set = rconSetFor(cat, cat.byKey('trackmania_nf'))!.$1;
      final clock = SystemClock();

      final okClient = RconClient(IoNetwork(clock), clock, '127.0.0.1', mock.port, 'onlyadmin', set);
      addTearDown(okClient.close);
      final out = await okClient.connect();
      expect(parseRconPlayers(out), hasLength(2));

      final badClient = RconClient(IoNetwork(clock), clock, '127.0.0.1', mock.port, 'wrongpw', set);
      addTearDown(badClient.close);
      await expectLater(badClient.connect(), throwsA(isA<RconError>()));
    });
  });

  group('TrackMania LAN discovery', () {
    test('LanSearch discovers TrackMania GBXRemote 2 server on port 5000 and identifies game', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);

      FakeTcpServer gbxFakeServer({required String verName, required String srvName, required int gPort}) {
        return FakeTcpServer(
          greeting: gbxHandshakeBytes(),
          answer: (got) {
            if (got.length < 8) return null;
            final handle = ByteData.sublistView(got, 4, 8).getUint32(0, Endian.little);
            final xml = utf8.decode(got.sublist(8));
            if (xml.contains('<methodName>GetServerOptions</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Name': srvName, 'CurrentMaxPlayers': 16, 'Password': ''}));
            }
            if (xml.contains('<methodName>GetVersion</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Name': verName, 'Version': '2.11.26'}));
            }
            if (xml.contains('<methodName>GetStatus</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Code': 4, 'Name': 'Running - Play'}));
            }
            if (xml.contains('<methodName>GetCurrentChallengeInfo</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Name': 'Stadium 01', 'Environnement': 'Stadium'}));
            }
            if (xml.contains('<methodName>GetGameInfos</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'CurrentGameInfos': {'GameMode': 0}}));
            }
            if (xml.contains('<methodName>GetPlayerList</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse([{'Login': 'p1', 'NickName': 'Driver'}]));
            }
            if (xml.contains('<methodName>GetSystemInfo</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Port': gPort, 'ServerLogin': 'lan_tm'}));
            }
            return gbxFramePacket(handle, gbxEncodeFault(-506, 'Unknown'));
          },
        );
      }

      net.tcpServer('192.168.1.40', 5000, gbxFakeServer(verName: 'TmForever', srvName: r'$0f0TMNF LAN', gPort: 2350));
      net.tcpServer('192.168.1.41', 5000, gbxFakeServer(verName: 'TmNationsESWC', srvName: r'$ff0ESWC LAN', gPort: 2350));

      final lan = _FakeLanNet(const [('192.168.1.10', '255.255.255.0')], {'192.168.1.40', '192.168.1.41'}, net);
      final search = LanSearch(env, lan, listenMs: 50);
      final tmGames = [
        cat.byKey('trackmania_nf')!,
        cat.byKey('trackmania_uf')!,
        cat.byKey('trackmania_eswc')!,
      ];

      final rows = await clock.run(() => search.search(tmGames));
      expect(rows, hasLength(2));
      final nf = rows.firstWhere((r) => r.host == '192.168.1.40');
      expect(nf.game, 'TrackMania Nations Forever');
      expect(nf.name, 'TMNF LAN');
      expect(nf.port, 2350);
      expect(nf.queryPort, 5000);
      expect(nf.mode, 'Rounds');

      final eswc = rows.firstWhere((r) => r.host == '192.168.1.41');
      expect(eswc.game, 'TrackMania Nations ESWC');
      expect(eswc.name, 'ESWC LAN');
      expect(eswc.port, 2350);
      expect(eswc.queryPort, 5000);
    });

    test('LanSearch discovers loopback-only TrackMania server and deduplicates dual-bound server to own LAN IP', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);

      FakeTcpServer tmServer({required String srvName, required int gPort}) {
        return FakeTcpServer(
          greeting: gbxHandshakeBytes(),
          answer: (got) {
            if (got.length < 8) return null;
            final handle = ByteData.sublistView(got, 4, 8).getUint32(0, Endian.little);
            final xml = utf8.decode(got.sublist(8));
            if (xml.contains('<methodName>GetServerOptions</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Name': srvName, 'CurrentMaxPlayers': 16, 'Password': ''}));
            }
            if (xml.contains('<methodName>GetVersion</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Name': 'TmForever', 'Version': '2.11.26'}));
            }
            if (xml.contains('<methodName>GetStatus</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Code': 4, 'Name': 'Running - Play'}));
            }
            if (xml.contains('<methodName>GetCurrentChallengeInfo</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Name': 'Stadium 01', 'Environnement': 'Stadium'}));
            }
            if (xml.contains('<methodName>GetGameInfos</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'CurrentGameInfos': {'GameMode': 0}}));
            }
            if (xml.contains('<methodName>GetPlayerList</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse([]));
            }
            if (xml.contains('<methodName>GetSystemInfo</methodName>')) {
              return gbxFramePacket(handle, gbxEncodeResponse({'Port': gPort, 'ServerLogin': 'lan_tm'}));
            }
            return gbxFramePacket(handle, gbxEncodeFault(-506, 'Unknown'));
          },
        );
      }

      // Dual-bound on port 5000 (game port 2350): replies on both own LAN IP and 127.0.0.1 -> keep own LAN IP once.
      net.tcpServer('192.168.1.10', 5000, tmServer(srvName: 'Dual TM', gPort: 2350));
      net.tcpServer('127.0.0.1', 5000, tmServer(srvName: 'Dual TM', gPort: 2350));
      // Loopback-only on port 5001 (game port 2351): replies only on 127.0.0.1 -> keep 127.0.0.1:2351.
      net.tcpServer('127.0.0.1', 5001, tmServer(srvName: 'Loopback TM', gPort: 2351));

      final lan = _FakeLanNet(const [('192.168.1.10', '255.255.255.0')], {}, net);
      final search = LanSearch(env, lan, listenMs: 50);
      final rows = await clock.run(() => search.search([cat.byKey('trackmania_nf')!]));
      expect(rows.map((r) => '${r.host}:${r.port} ${r.name}').toSet(), {
        '192.168.1.10:2350 Dual TM',
        '127.0.0.1:2351 Loopback TM',
      });
    });
  });

  group('TrackMania catalog, tmtp:// URL, and direct/Steam join', () {
    test('catalog loads trackmania_nf, trackmania_uf, trackmania_eswc cleanly with join URLs and templates', () {
      expect(cat.problems, isEmpty);
      final nf = cat.byKey('trackmania_nf')!;
      final uf = cat.byKey('trackmania_uf')!;
      final eswc = cat.byKey('trackmania_eswc')!;

      expect(nf.family, 'trackmania');
      expect(nf.steamApp, 11020);
      expect(uf.family, 'trackmania');
      expect(uf.steamApp, 7200);
      expect(eswc.family, 'trackmania');
      expect(eswc.steamApp, 0);

      expect(gameUrl(nf.joinArgs, '192.168.1.50', 2350), 'tmtp://#join=192.168.1.50:2350');
      expect(gameUrl(uf.joinArgs, '192.168.1.50', 2350), 'tmtp://#join=192.168.1.50:2350');
      expect(gameUrl(eswc.joinArgs, '192.168.1.50', 2350), 'tmtp://#join=192.168.1.50:2350');

      final templates = JoinTemplates(cat);
      expect(templates.exeFor(nf).$1, 'TmForever.exe');
      expect(templates.exeFor(uf).$1, 'TmForever.exe');
      expect(templates.exeFor(eswc).$1, 'TmNationsESWC.exe');
      expect(templates.build(nf, '192.168.1.50', 2350), ['/join=192.168.1.50:2350']);
      expect(templates.build(nf, '192.168.1.50', 2350, password: 'lanpw'), ['/serverpassword=lanpw', '/join=192.168.1.50:2350']);
    });

    test('JoinFlow opens tmtp:// without local exe, and runs TmForever.exe when local exe is configured', () async {
      final clock = FakeClock();
      final launcher = FakeLauncher();
      final store = MemStore();
      final flow = JoinFlow(
        catalog: cat,
        clock: clock,
        ui: ScriptUi(),
        launcher: launcher,
        passwords: SavedPasswords(store),
        settings: {},
        history: History(),
        log: JoinLog(),
      );

      final row = const JoinRow(
        host: '192.168.1.50',
        port: 2350,
        qport: 5000,
        game: 'TrackMania Nations Forever',
      );
      final urlOut = await clock.run(() => flow.connect(row, asked: true));
      expect(urlOut.kind, 'url');
      expect(urlOut.detail, 'tmtp://#join=192.168.1.50:2350');
      expect(launcher.opened, ['tmtp://#join=192.168.1.50:2350']);

      // With a local TmForever.exe entry, direct launch runs the executable with /join and /serverpassword.
      flow.entries = [
        const JoinEntry(
          id: 'tm-local',
          title: 'TrackMania Nations Forever',
          exe: r'C:\Games\TMNF\TmForever.exe',
          gameKey: 'trackmania_nf',
        ),
      ];
      final lockedRow = const JoinRow(
        host: '192.168.1.50',
        port: 2350,
        qport: 5000,
        game: 'TrackMania Nations Forever',
        locked: true,
      );
      final exeOut = await clock.run(() => flow.connect(lockedRow, password: 'lanpw', asked: true));
      expect(exeOut.kind, 'started');
      expect(launcher.started, hasLength(1));
      expect(launcher.started.single.file, r'C:\Games\TMNF\TmForever.exe');
      expect(launcher.started.single.args, ['/serverpassword=lanpw', '/join=192.168.1.50:2350']);
    });
  });
}
