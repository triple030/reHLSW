/// Regression tests for security and reliability audit fixes in rehlsw_core.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/rcon_adapter.dart' show b, ff, setOf;

class _ImmediateNullUdp implements UdpLink {
  int receives = 0;
  @override
  Future<void> send(List<int> data) async {}
  @override
  Future<Uint8List?> receive(int timeoutMs) async {
    receives++;
    return null;
  }

  @override
  void close() {}
}

class _NullUdpNet extends FakeNetwork {
  _NullUdpNet(super.clock);
  final List<_ImmediateNullUdp> links = [];
  @override
  Future<UdpLink?> udp(String host, int port) async {
    final l = _ImmediateNullUdp();
    links.add(l);
    return l;
  }
}

void main() {
  test('H1: player name containing RCON auth error phrases does not lock out GoldSrc or Q3 admin', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final statusReply =
        'hostname:  Classic Server\n'
        'version :  48/1.1.2.7\n'
        'map     :  de_dust2 at: 0 x, 0 y, 0 z\n'
        '#      name userid uniqueid frag time ping loss adr\n'
        '# 1 "Bad rcon_password" 1 STEAM_0:0:1 0 01:00 20 0 1.2.3.4:27005\n'
        '# 2 "bad challenge" 2 STEAM_0:0:2 0 01:00 25 0 1.2.3.5:27005\n';
    net.udpServer('198.51.100.10', 27015)
      ..on([...ff, ...b('challenge rcon\n')], [
        [...ff, ...b('challenge rcon 12345\n')],
      ])
      ..onPrefix([...ff, ...b('rcon ')], [
        [...ff, 0x6C, ...utf8.encode(statusReply), 0x00],
      ]);
    final rc = RconClient(net, clock, '198.51.100.10', 27015, 'secret', setOf('HL'));
    final out = await clock.run(() => rc.exec('status'));
    expect(out, contains('Bad rcon_password'));
    expect(out, contains('bad challenge'));

    // Q3 status containing a player named "invalid password" / "rcon is disabled" must also pass.
    final q3Reply =
        'map: q3dm17\n'
        'num score ping name            lastmsg address               qport rate\n'
        '--- ----- ---- --------------- ------- --------------------- ----- -----\n'
        '  0     5   20 invalid password      0 1.2.3.4:27960         12345 25000\n'
        '  1     2   30 rcon is disabled      0 1.2.3.5:27960         12346 25000\n';
    net.udpServer('198.51.100.11', 27960).onPrefix(ff, [
      [...ff, ...b('print\n'), ...utf8.encode(q3Reply)],
    ]);
    final q3 = RconClient(net, clock, '198.51.100.11', 27960, 'secret', setOf('Q3'));
    final q3Out = await clock.run(() => q3.exec('status'));
    expect(q3Out, contains('invalid password'));

    // Real single-line auth errors still throw RconError.
    net.udpServer('198.51.100.12', 27960).onPrefix(ff, [
      [...ff, ...b('print\nBad rconpassword.\n')],
    ]);
    final q3Bad = RconClient(net, clock, '198.51.100.12', 27960, 'wrong', setOf('Q3'));
    await expectLater(clock.run(() => q3Bad.exec('status')), throwsA(isA<RconError>()));
  });

  test('H2: detect stops reader loop immediately when UDP link returns null without advancing clock', () async {
    final clock = FakeClock();
    final net = _NullUdpNet(clock);
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    final res = await clock.run(() => Detector(Queries(env)).detect('198.51.100.20', 27015));
    expect(res, isNull);
    for (final l in net.links) {
      expect(l.receives, lessThanOrEqualTo(2));
    }
  });

  test('M2: licenceTextLines strips pathological unclosed comments and tags in linear time', () {
    final sw = Stopwatch()..start();
    final nasty = '${'<!--' * 20000}${'<' * 20000}<p>Valid license line.</p>';
    final lines = licenceTextLines(nasty);
    sw.stop();
    expect(sw.elapsedMilliseconds, lessThan(500));
    expect(lines, isEmpty);

    final ok = licenceTextLines('<html><style>body{color:red}</style><!-- comment --><p>Line one.</p><br><div>Line two.</div></html>');
    expect(ok.join(' '), contains('Line one.'));
    expect(ok.join(' '), contains('Line two.'));
    expect(ok.join(' '), isNot(contains('color:red')));
  });

  test('M16: list import trims host whitespace before storing', () {
    final raw = '{"Current":"Favorites","Lists":{"Favorites":[{"Host":"198.51.100.5\\n","Port":27015,"Game":"Counter-Strike 1.6","Title":"Srv"}]}}';
    final lists = NamedLists.fromText(raw);
    expect(lists.entries('Favorites'), hasLength(1));
    expect(lists.entries('Favorites').first.host, '198.51.100.5');
  });

  test('RconConsole.shown masks password cvars beyond rcon_password', () {
    expect(RconConsole.shown('sv_password mypass', ''), 'sv_password ****');
    expect(RconConsole.shown('set rconPassword topsecret', ''), 'set rconPassword ****');
    expect(RconConsole.shown('seta g_password hunter2', ''), 'seta g_password ****');
  });

  test('DeepLinkGate resets asking flag when resolve throws', () async {
    final gate = DeepLinkGate(
      shippedCatalog(),
      () => 1000,
      resolve: (_) async => throw StateError('dns failure'),
    );
    await expectLater(gate.handle('rehlsw://join/example.invalid:27015'), throwsStateError);
    expect(gate.asking, isFalse);
  });

  test('ProxyRules does not bypass proxy for 127.0.0.1.evil.example', () {
    final cfg = ProxyRules.fromEnv({'http_proxy': 'http://proxy.local:8080'})!;
    expect(cfg.find(Uri.parse('https://127.0.0.1:443/')), 'DIRECT');
    expect(cfg.find(Uri.parse('https://127.0.0.1.evil.example/')), 'PROXY proxy.local:8080; DIRECT');
  });

  test('M5: listFollowUps stops immediately when cancelled', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    final d = env.catalog.byKey('counterstrike16')!;
    final rows = [
      for (var i = 0; i < 10; i++)
        ServerRecord(name: 'Srv $i', game: d.name, players: 20, max: 32, map: 'de_dust2', pingMs: 10, host: '198.51.100.${i + 1}', port: 27015, proto: 48),
    ];
    final out = await clock.run(() => listFollowUps(Queries(env), d, rows, 10, env.mirrors, cancelled: () => true));
    expect(out.length, 10);
    expect(env.traffic.packetsOut, 0);
  });

  test('JoinTemplates hardens plainPasswordRx, scriptForm CubeScript passwords, and single-pass substitution', () {
    // Leading hyphen forbidden in plainPasswordRx
    expect(plainPasswordRx.hasMatch('-evil'), isFalse);
    expect(plainPasswordRx.hasMatch('-'), isFalse);
    expect(plainPasswordRx.hasMatch('--flag'), isFalse);
    expect(plainPasswordRx.hasMatch('ok-pass_1'), isTrue);
    expect(plainPasswordRx.hasMatch('_leading'), isTrue);

    final cat = shippedCatalog();
    final tpls = JoinTemplates(cat, screen: () => (1920, 1080, 60));

    // scriptForm (Sauerbraten `-xconnect <CONNECTIP> <CONNECTPORT> <PASSWORD>`) rejects CubeScript metacharacters.
    final sauer = cat.byKey('sauerbraten')!;
    final badPw = tpls.build(sauer, '198.51.100.5', 28785, password: 'a(exec)b');
    expect(badPw, isNotNull);
    expect(badPw!.join(' '), isNot(contains('exec')));
    final badDollar = tpls.build(sauer, '198.51.100.5', 28785, password: r'a$b');
    expect(badDollar!.join(' '), isNot(contains(r'$')));
    final goodPw = tpls.build(sauer, '198.51.100.5', 28785, password: 'safe_pw-1');
    expect(goodPw!.join(' '), contains('safe_pw-1'));

    // Single-pass substitution: a password containing `<PLAYERNAME>` or `<SCREENW>` is never re-expanded.
    final q3 = cat.byKey('quake3')!;
    final args = tpls.build(q3, '198.51.100.5', 27960, password: '<PLAYERNAME><SCREENW>', player: 'SecretNick');
    expect(args, isNotNull);
    final pwIdx = args!.indexOf('password');
    expect(pwIdx, greaterThanOrEqualTo(0));
    expect(args[pwIdx + 1], '<PLAYERNAME><SCREENW>');
    expect(args.join(' '), isNot(contains('1920')));
  });

  test('validSs14JoinUrl blocks loopback/private/shorthand IPs and safeJoinHost rejects dot/colon garbage', () {
    for (final bad in const [
      'ss14://127.0.0.1:1212',
      'ss14://10.0.0.5:1212',
      'ss14://169.254.169.254:1212',
      'ss14://192.168.1.5:1212',
      'ss14://127.1:1212',
      'ss14://0x7f000001:1212',
      'ss14://2130706433:1212',
      'ss14://0.0.0.0:1212',
    ]) {
      expect(validSs14JoinUrl(bad), isFalse, reason: bad);
    }
    expect(validSs14JoinUrl('ss14://5.196.40.85:1212'), isTrue);
    expect(validSs14JoinUrl('ss14s://game1.station14.ru/elysium/server'), isTrue);

    for (final badHost in const ['...', '..', ':::', '1::2::3', 'a..b', '.:.:']) {
      expect(safeJoinHost(badHost), isFalse, reason: badHost);
    }
    for (final okHost in const ['198.51.100.5', 'play.example.org', '::1', '2001:db8::1']) {
      expect(safeJoinHost(okHost), isTrue, reason: okHost);
    }
  });

  test('DeepLinkGate resets asking flag on notFound so subsequent links are not blocked', () async {
    var now = 1000;
    final gate = DeepLinkGate(
      shippedCatalog(),
      () => now,
      resolve: (h) async => h == 'missing.invalid' ? null : '203.0.113.5',
    );
    final first = await gate.handle('rehlsw://server/missing.invalid:27015');
    expect(first.kind, 'notFound');
    expect(gate.asking, isFalse);

    now += 100;
    final second = await gate.handle('rehlsw://server/found.example:27015');
    expect(second.kind, 'show');
    expect(gate.asking, isFalse);
  });

  test('DeepLink.parse rejects IPv4-mapped IPv6 unspecified, broadcast, and multicast addresses', () {
    for (final bad in const [
      'rehlsw://join/[::ffff:0.0.0.0]:27015',
      'rehlsw://join/[::ffff:255.255.255.255]:27015',
      'rehlsw://join/[::ffff:224.0.0.1]:27015',
      'rehlsw://server/[::ffff:239.255.255.250]:27015',
      'rehlsw://join/[0:0:0:0:0:ffff:0:0]:27015',
    ]) {
      expect(DeepLink.parse(bad), isNull, reason: bad);
    }
    final ok = DeepLink.parse('rehlsw://join/[::ffff:198.51.100.5]:27015');
    expect(ok, isNotNull);
    expect(ok!.host, '::ffff:198.51.100.5');
  });

  test('httpsLiveFallback refuses userinfo and own-network URLs in _fetchCached', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: Catalog.build(MapCatalogFiles(const {}, const {})), net: net, clock: clock);
    const userinfoGame = GameDef(key: 'soldat', name: 'Soldat', family: 'ase', onlineSource: 'soldat:https://user:pass@master.example.test/servers');
    const loopbackGame = GameDef(key: 'iw4x', name: 'IW4x', family: 'q3', onlineSource: 'iw4x:https://127.0.0.1/servers');

    expect(await httpsLiveFallback(env, userinfoGame, '198.51.100.5', '198.51.100.5', 23073), isNull);
    expect(await httpsLiveFallback(env, loopbackGame, '198.51.100.5', '198.51.100.5', 28960), isNull);
    expect(net.asked, isEmpty);
  });

  test('GS3 live omits info when hostname is missing in single and split packets', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    const d = GameDef(key: 'battlefield2', name: 'Battlefield 2', family: 'gs3');
    // Single packet without hostname
    net.udpServer('198.51.100.30', 29900).onPrefix(const [0xFE, 0xFD], [
      [0x00, 0, 0, 0, 0, ...latin1.encode('mapname\x00karkand\x00numplayers\x004\x00\x00')],
    ]);
    // Split packet without hostname
    net.udpServer('198.51.100.31', 29900).onPrefix(const [0xFE, 0xFD], [
      [0x00, 0, 0, 0, 0, ...latin1.encode('splitnum\x00'), 0x80, 0x00, ...latin1.encode('mapname\x00wake\x00\x00')],
    ]);

    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    final q = Queries(env);
    final singleRes = await clock.run(() => q.live(d, '198.51.100.30', 16567));
    expect(singleRes.info, isNull);
    final splitRes = await clock.run(() => q.live(d, '198.51.100.31', 16567));
    expect(splitRes.info, isNull);
  });

  test('xashMaster and json333Query honor cancellation and bflistMaster caps cursor at 512 chars', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final cat = shippedCatalog();
    final env = QueryEnv(catalog: cat, net: net, clock: clock);

    // xashMaster: cancelled during hostname resolution stops lookups.
    final xashList = [for (var i = 0; i < 20; i++) 'ip host$i.example.test:27015'].join('\n');
    net.web['${xashBase}servers/valve'] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(xashList)));
    final xashGame = cat.byKey('halflife_xash3d')!;
    const cancelXash = true;
    final xashRes = await clock.run(() => xashMaster(env, xashGame, 'xash:valve', MasterRun(cancelled: () => cancelXash)));
    expect(xashRes.rows, isEmpty);
    expect(net.lookups, isEmpty);

    // json333Query: cancelled after page 1 stops fetching pages 2..N.
    var cancel333 = false;
    var pagesFetched = 0;
    net.webAll = (url, _) {
      if (url.startsWith('https://master.333networks.com/json/ut')) {
        pagesFetched++;
        cancel333 = true;
        return HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([
            [
              {'ip': '198.51.100.40', 'hostport': 7777, 'queryport': 7778, 'hostname': 'UT', 'numplayers': 1, 'maxplayers': 16},
            ],
            {'total': 500},
          ]))),
        );
      }
      return null;
    };
    final utGame = cat.byKey('ut99') ?? const GameDef(key: 'ut99', name: 'UT', family: 'gs1');
    await clock.run(() => json333Query(env, utGame, 'ut', MasterRun(collect: true, cancelled: () => cancel333)));
    expect(pagesFetched, 1);

    // bflistMaster: oversized cursor (>512 chars) stops pagination without interpolating it into URL.
    final bf2 = cat.byKey('battlefield2')!;
    final p1Url = bflistUrlFor('bf2');
    final hugeCursor = 'c' * 600;
    net.webAll = null;
    net.asked.clear();
    net.web[p1Url] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode({
            'servers': [
              {'ip': '198.51.100.55', 'port': 16567, 'queryPort': 29900, 'name': 'BF2 Box', 'numPlayers': 1, 'maxPlayers': 64},
            ],
            'cursor': hugeCursor,
            'hasMore': true,
          }))),
        );
    final bfRes = await clock.run(() => bflistMaster(env, bf2, 'bflist:bf2', const MasterRun(collect: true)));
    expect(bfRes.rows, hasLength(1));
    expect(net.asked, [p1Url]);
  });

  test('IoNetwork TCP streams >4 MB with backpressure without dropping bytes', () async {
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(srv.close);
    const totalBytes = 4 * 1024 * 1024 + 12345;
    final payload = Uint8List(totalBytes);
    for (var i = 0; i < totalBytes; i++) {
      payload[i] = (i * 31 + 7) & 0xFF;
    }
    srv.listen((sock) async {
      // Send in 16 KB chunks to push past the 2 MB high-water mark before consumer finishes.
      for (var off = 0; off < payload.length; off += 16384) {
        final end = off + 16384 > payload.length ? payload.length : off + 16384;
        sock.add(Uint8List.sublistView(payload, off, end));
      }
      await sock.flush();
      await sock.close();
    });

    final net = IoNetwork(SystemClock());
    addTearDown(() => net.close(force: true));
    final link = await net.tcp('127.0.0.1', srv.port, 5000);
    expect(link, isNotNull);
    final received = BytesBuilder(copy: false);
    // Delay slightly so server fills buffer and triggers pause() watermark.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      while (true) {
        final chunk = await link!.read(32768, 5000);
        expect(chunk, isNotNull);
        if (chunk!.isEmpty) break;
        received.add(chunk);
      }
    } finally {
      link!.close();
    }
    final got = received.takeBytes();
    expect(got.length, totalBytes);
    expect(sha256Hex(got), sha256Hex(payload));
  });
}
