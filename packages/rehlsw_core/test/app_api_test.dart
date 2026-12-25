/// Hand cases of the public parts the app uses: the Internet list per source kind, Q3Text, probe progress, the LAN search, game icons.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'dart:async';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/runner.dart' show repoRoot;

const List<int> ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
final List<int> infoReq = [...ff4, 0x54, ...latin1.encode('Source Engine Query'), 0];
List<int> a2sInfo(String name, String map, int players, int max) =>
    [...ff4, 0x49, 48, ...utf8.encode('$name\x00$map\x00cstrike\x00Counter-Strike\x00'), 10, 0, players, max, 0, 0x64, 0x6C, 0, 0];

/// Broadcast over the fake network: a send to a broadcast address goes to every listed server on that port.
class _FanOut implements BulkUdp {
  _FanOut(this.inner, this.lanHosts);
  final BulkUdp inner;
  final List<String> lanHosts;
  final List<Endpoint> sent = [];
  @override
  Future<void> send(List<int> b, Endpoint to) async {
    sent.add(to);
    if (to.host.endsWith('.255')) {
      for (final h in lanHosts) {
        await inner.send(b, Endpoint(h, to.port));
      }
    } else {
      await inner.send(b, to);
    }
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) => inner.receive(timeoutMs);
  @override
  void close() => inner.close();
}

class _FakeLan implements LanSearchNet {
  _FakeLan(this.net, this.alive, this.lanHosts, {this.nets = const [('192.168.1.10', '255.255.255.0')]});
  final FakeNetwork net;
  final Set<String> alive;
  final List<String> lanHosts;
  final List<(String, String)> nets;
  final List<String> pinged = [];
  _FanOut? last;
  @override
  List<(String, String)> networks() => nets;
  @override
  Future<bool> ping(String ip, int timeoutMs) async {
    pinged.add(ip);
    return alive.contains(ip);
  }

  @override
  Future<BulkUdp?> broadcastUdp() async => last = _FanOut((await net.bulkUdp())!, lanHosts);
}

void main() {
  final cat = shippedCatalog();

  group('internetList sources (03 rule 65)', () {
    test('each source with its count and provider; a switched off source is not asked', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.names['master.a.example'] = '198.51.100.10';
      net.names['master.b.example'] = '198.51.100.11';
      net.names['master.c.example'] = '198.51.100.12';
      final qwReply = [0xFF, 0xFF, 0xFF, 0xFF, 0x64, 0x0A, 93, 184, 216, 34, 27500 >> 8, 27500 & 0xFF, 93, 184, 216, 35, 27500 >> 8, 27500 & 0xFF];
      net.udpServer('198.51.100.10', 27000).on(const [0x63, 0x0A, 0x00], [qwReply]);
      net.udpServer('198.51.100.11', 27000).on(const [0x63, 0x0A, 0x00], [qwReply]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final qw = cat.games.firstWhere((g) => g.family == 'qw');
      final d = qw.copyWith(onlineSource: 'qwm:master.a.example/27000,master.b.example/27000,master.c.example/27000');
      final r = await clock.run(() => internetList(env, d, off: sourcesOff(' master.B.example ,')));
      expect([for (final s in r.sources) '${s.name} ${s.count} ${s.provider}'], ['master.a.example 2 direct', 'master.b.example 0 off', 'master.c.example 0 no answer']);
      expect(net.sentTo.any((e) => e.host == '198.51.100.11'), isFalse, reason: 'an off master is not asked');
      expect(net.sentTo.any((e) => e.host == '93.184.216.34'), isTrue);
      expect(sourcesOff([for (var i = 0; i < 60; i++) 'h$i'].join(',')).length, 50);
    });

    test('Steam switched off is noted as off', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final hl = cat.byKey('halflife_steam')!.copyWith(onlineSource: 'valve:gamedir=cstrike');
      final off = await clock.run(() => internetList(env, hl, off: {'Steam'}));
      expect(off.sources.firstWhere((s) => s.name == 'Steam').provider, 'off');
    });

    test('the provider of several answers of one source: backend and direct is both, no answer gives way', () {
      final b = SourceBook(const {})
        ..note('m', 0, 'direct')
        ..note('m', 5, 'backend')
        ..note('m', 2, 'direct')
        ..note('n', 3, 'direct')
        ..note('n', 0, 'direct');
      expect([for (final s in b.list) '${s.name} ${s.count} ${s.provider}'], ['m 7 both', 'n 3 direct']);
      expect(sourceNameOf('api:x'), 'Steam');
      expect(sourceNameOf('dp:master.ioquake3.org/27950:68'), 'master.ioquake3.org');
      expect(sourceNameOf('valve:hl2master.steampowered.com:27011:gamedir=tf'), 'hl2master.steampowered.com');
    });

    test('live sources callback reports master replies and fake counts before scan finishes', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.names['master.a.example'] = '198.51.100.10';
      net.names['master.b.example'] = '198.51.100.11';
      // master.a lists 2 servers: .34 is a fake (dummy server), .35 is silent (causes probe wait)
      final qwReply = [0xFF, 0xFF, 0xFF, 0xFF, 0x64, 0x0A, 93, 184, 216, 34, 27500 >> 8, 27500 & 0xFF, 93, 184, 216, 35, 27500 >> 8, 27500 & 0xFF];
      net.udpServer('198.51.100.10', 27000).on(const [0x63, 0x0A, 0x00], [qwReply]);
      // .34 answers QuakeWorld status with a dummy server name (flagged by judgeSingleFake immediately)
      final fakeQw = [...ff4, 0x6E, ...latin1.encode('\\hostname\\This is a dummy server\\map\\dm4\\maxclients\\16\n')];
      net.udpServer('93.184.216.34', 27500).onPrefix([...ff4, ...latin1.encode('status')], [fakeQw]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final qw = cat.games.firstWhere((g) => g.family == 'qw');
      final d = qw.copyWith(onlineSource: 'qwm:master.a.example/27000,master.b.example/27000');
      final snapshots = <List<SourceSeen>>[];
      var sawMasterBeforeEnd = false;
      var sawFakeBeforeEnd = false;
      var finished = false;
      final r = await clock.run(() async {
        final res = await internetList(
          env,
          d,
          sources: (s) {
            snapshots.add(List.of(s));
            if (!finished) {
              if (s.any((x) => x.name == 'master.a.example' && x.count == 2 && x.provider == 'direct')) {
                sawMasterBeforeEnd = true;
              }
              if (s.any((x) => x.name == 'master.a.example' && x.fakes >= 1)) {
                sawFakeBeforeEnd = true;
              }
            }
          },
        );
        finished = true;
        return res;
      });
      expect(snapshots, isNotEmpty);
      expect(sawMasterBeforeEnd, isTrue, reason: 'master count emitted while scan is still running');
      expect(sawFakeBeforeEnd, isTrue, reason: 'fake count emitted live as server is classified');
      expect(r.sources.any((s) => s.provider == 'querying'), isFalse);
      final a = r.sources.firstWhere((s) => s.name == 'master.a.example');
      expect(a.count, 2);
      expect(a.provider, 'direct');
      expect(a.fakes, 1);
      final b = r.sources.firstWhere((s) => s.name == 'master.b.example');
      expect(b.count, 0);
      expect(b.provider, 'no answer');
    });
  });

  group('internetList', () {
    test('mta05: the HTML list, silent servers kept from the list; steam and unknown kinds name themselves', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final html = File('${repoRoot().path}/tests/golden/03-masters/mta05-html-list/list.html').readAsStringSync().replaceAll('198.51.100.152', '93.184.216.34');
      net.web['https://master.retro-core.de/'] = (u, h) => HttpAnswer(200, Uint8List.fromList(utf8.encode(html)));
      final silent = net.udpServer('93.184.216.34', 2425);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final d = cat.games.firstWhere((g) => g.onlineSource.contains('mta05:'));
      final mta05Only = d.copyWith(onlineSource: 'mta05:master.retro-core.de');
      var lastStatus = '';
      final r = await clock.run(() => internetList(env, mta05Only, status: (s) => lastStatus = s));
      expect(r.rows.map((f) => '${f.host}:${f.port} ${f.name} ${f.players}/${f.max} ${f.version} q${f.queryPort}').toList(),
          ['93.184.216.34:2302 Retro & Co 3/32 0.5 q2425']);
      expect(lastStatus, startsWith('Asking'));
      expect(net.asked, contains('https://master.retro-core.de/'));
      // the probe went to port + 123
      expect(silent.got, isNotEmpty);
      final none = await clock.run(() => internetList(env, d.copyWith(onlineSource: 'steam:x')));
      expect(none.note, 'Steam lists no servers of this game.');
      final odd = await clock.run(() => internetList(env, d.copyWith(onlineSource: 'nosuch:x')));
      expect(odd.note, 'This master server kind is not read yet: nosuch.');
      final lan = await clock.run(() => internetList(env, d.copyWith(onlineSource: '')));
      expect(lan.note, contains('LAN only'));
      expect(hasInternetSource(d), isTrue);
      expect(internetKinds.containsAll(masterKinds.keys), isTrue, reason: 'every catalog kind is dispatched');
    });

    test('a broken master page gives the note, not rows', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final d = cat.games.firstWhere((g) => g.onlineSource.contains('mta05:')).copyWith(onlineSource: 'mta05:master.retro-core.de');
      final r = await clock.run(() => internetList(env, d));
      expect(r.rows, isEmpty);
      expect(r.note, 'The MTA 0.5 master server did not answer.');
    });
  });

  test('a timeout that lost the race leaves no timer running (the quick join query)', () async {
    final clock = FakeClock();
    final early = await withTimeout<int>(clock, Future.value(5), quickQueryMs);
    expect(early, 5);
    await Future<void>.delayed(Duration.zero);
    expect(clock.pending, 0);
    final failed = await withTimeout<int>(clock, Future<int>.error('x'), quickQueryMs);
    expect([failed, clock.pending], [null, 0]);
    final late = await clock.run(() => withTimeout<int>(clock, Completer<int>().future, quickQueryMs));
    expect([late, clock.nowMs(), clock.pending], [null, quickQueryMs, 0]);
    final real = SystemClock();
    final sw = Stopwatch()..start();
    expect(await withTimeout<int>(real, Future.value(1), 60000), 1);
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('Q3Text is public', () {
    expect(Q3Text.strip('^1Frag^7Master'), 'FragMaster');
  });

  test('probeList progress counts asked and answered', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    for (var i = 1; i <= 3; i++) {
      net.udpServer('203.0.113.$i', 27015).on(infoReq, [a2sInfo('S$i', 'de_dust2', 1, 10)]);
    }
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final d = cat.byKey('halflife_steam')!;
    final seen = <(int, int)>[];
    final eps = [for (var i = 1; i <= 4; i++) Endpoint('203.0.113.$i', 27015)];
    final rows = await clock.run(() => probeList(Queries(env), d, eps, progress: (a, n) => seen.add((a, n))));
    expect(rows.length, 3);
    expect(seen.last, (4, 3));
    expect(seen.length, 4, reason: 'one report per server finished');
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i].$1 >= seen[i - 1].$1 && seen[i].$2 >= seen[i - 1].$2, isTrue);
    }
  });

  group('LAN search', () {
    test('broadcast and ping sweep find a server of the LAN, the game is assigned, the computer remembered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('192.168.1.30', 27015).on(infoReq, [a2sInfo('LAN CS', 'de_dust2', 2, 16)]);
      final lan = _FakeLan(net, {'192.168.1.20'}, ['192.168.1.30']);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final s = LanSearch(env, lan);
      expect(s.broadcasts(), ['255.255.255.255', '192.168.1.255']);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final found = await clock.run(() => s.search([cs]));
      expect(found.map((f) => '${f.host}:${f.port} ${f.name}').toList(), ['192.168.1.30:27015 LAN CS']);
      expect(found.single.game, isNotEmpty);
      expect(lan.pinged.length, 253, reason: 'the /24 without network, broadcast and own address');
      expect(lan.pinged, isNot(contains('192.168.1.10')));
      final sent = lan.last!.sent.map((e) => '$e').toSet();
      expect(sent, containsAll(['255.255.255.255:27015', '192.168.1.255:27015', '192.168.1.20:27015']));
      expect(s.known.hosts, contains('192.168.1.30'));
      // a second search within 30 s pings nobody again, the broadcast list is kept 10 s
      lan.pinged.clear();
      await clock.run(() => s.search([cs]));
      expect(lan.pinged, isEmpty);
    });

    // Rows come in one by one; a server on this computer shows with its LAN address; no sweep over the
    // host side (.1) of a virtual net.
    test('a broadcast hit comes before the ping sweep; an own server shows its LAN address; no sweep over a .1 net', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('192.168.1.30', 27015).on(infoReq, [a2sInfo('LAN CS', 'de_dust2', 2, 16)]);
      net.udpServer('192.168.56.1', 27016).on(infoReq, [a2sInfo('My own CS', 'de_nuke', 0, 16)]);
      final lan = _FakeLan(net, {'192.168.1.20'}, ['192.168.1.30', '192.168.56.1'],
          nets: const [('192.168.1.10', '255.255.255.0'), ('192.168.56.1', '255.255.255.0')]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final steps = <String>[];
      final early = <String, int>{};
      final found = await clock.run(
          () => LanSearch(env, lan).search([cs], status: steps.add, found: (r) => early['${r.host}:${r.port}'] = steps.length));
      // the broadcast hit is shown before the sweep's result is used ("Looking for computers")
      expect(early['192.168.1.30:27015'], lessThanOrEqualTo(steps.indexOf('Looking for computers')), reason: 'shown before the sweep');
      expect(found.map((f) => '${f.host}:${f.port}').toSet(), {'192.168.1.30:27015', '192.168.1.10:27016'});
      expect(lan.pinged, isNotEmpty);
      expect(lan.pinged.where((h) => h.startsWith('192.168.56.')), isEmpty, reason: 'no sweep over the .1 net');
    });

    test('local unicast-only server on port 27115 (e.g. Docker NAT) is found via own LAN IPv4 without broadcast', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('192.168.1.10', 27115).on(infoReq, [a2sInfo('Docker CS 1.5', 'de_dust2', 6, 16)]);
      // no broadcast answers and no ping hits: only own LAN IPv4 unicast in round 1 can reach it
      final lan = _FakeLan(net, {}, []);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final found = await clock.run(() => LanSearch(env, lan).search([cs]));
      expect(found.map((f) => '${f.host}:${f.port} ${f.name}').toList(), ['192.168.1.10:27115 Docker CS 1.5']);
    });

    test('loopback-only server on 127.0.0.1:27101 is discovered as 127.0.0.1:27101 without polluting known hosts', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27101).on(infoReq, [a2sInfo('Docker Loopback', 'de_dust2', 4, 16)]);
      final lan = _FakeLan(net, {}, []);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final streamed = <String>[];
      final search = LanSearch(env, lan);
      final found = await clock.run(() => search.search([cs], found: (r) => streamed.add('${r.host}:${r.port}')));
      expect(found.map((f) => '${f.host}:${f.port} ${f.name}').toList(), ['127.0.0.1:27101 Docker Loopback']);
      expect(streamed, ['127.0.0.1:27101']);
      expect(search.known.hosts, isNot(contains('127.0.0.1')));
      expect(search.known.servers.where((s) => s.contains('127.0.0.1')), isEmpty);
    });

    test('dual-bound 0.0.0.0:27015 server replying on both 127.0.0.1 and own LAN IP deduplicates to own LAN IP', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      // 127.0.0.1 replies on the first query while 192.168.1.10 only replies on the second query (0.5 s later),
      // proving loopback replies arriving first do not emit a duplicate row before ownFirst answers.
      net.udpServer('127.0.0.1', 27015).on(infoReq, [a2sInfo('Local CS', 'de_nuke', 2, 16)]);
      net.udpServer('192.168.1.10', 27015).onFrom(2, infoReq, [a2sInfo('Local CS', 'de_nuke', 2, 16)]);
      final lan = _FakeLan(net, {}, []);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final streamed = <String>[];
      final search = LanSearch(env, lan);
      final found = await clock.run(() => search.search([cs], found: (r) => streamed.add('${r.host}:${r.port}')));
      expect(found.map((f) => '${f.host}:${f.port} ${f.name}').toList(), ['192.168.1.10:27015 Local CS']);
      expect(streamed, ['192.168.1.10:27015']);
      expect(search.rows.rows.map((f) => '${f.host}:${f.port}').toList(), ['192.168.1.10:27015']);
    });

    test('loopback-only server is still discovered when no non-loopback network interfaces exist', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27101).on(infoReq, [a2sInfo('Offline Local', 'de_inferno', 1, 16)]);
      final lan = _FakeLan(net, {}, [], nets: const []);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final found = await clock.run(() => LanSearch(env, lan).search([cs]));
      expect(found.map((f) => '${f.host}:${f.port} ${f.name}').toList(), ['127.0.0.1:27101 Offline Local']);
    });

    // A LAN server must not vanish: live, 1 of 12 servers got no answer in about every second full search (N51a).
    test('N51a: a server that drops the first query is found by the second, 0.5 s later', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final srv = net.udpServer('192.168.1.50', 27015)..onFrom(2, infoReq, [a2sInfo('Drops one', 'de_dust2', 0, 16)]);
      // no broadcast reaches it (HLDS +ip): only the known computer is asked
      final lan = _FakeLan(net, {}, []);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final found = await clock.run(() => LanSearch(env, lan, known: LanKnown(hosts: '192.168.1.50')).search([cs]));
      expect(found.map((f) => '${f.host}:${f.port} ${f.name}').toList(), ['192.168.1.50:27015 Drops one']);
      final at = [for (var i = 0; i < srv.got.length; i++) if (bytesEqual(srv.got[i], infoReq)) srv.times[i]];
      expect(at.length, 2, reason: 'sent twice');
      expect(at[1] - at[0], greaterThanOrEqualTo(500));
    });

    test('N51a: a challenge is answered again for the second query', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('192.168.1.51', 27015)
        ..on(infoReq, [
          [...ff4, 0x41, 1, 2, 3, 4]
        ])
        ..onFrom(2, [...infoReq, 1, 2, 3, 4], [a2sInfo('Challenged', 'de_nuke', 0, 16)]);
      final lan = _FakeLan(net, {}, []);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final found = await clock.run(() => LanSearch(env, lan, known: LanKnown(hosts: '192.168.1.51')).search([cs]));
      expect(found.map((f) => f.name).toList(), ['Challenged']);
    });

    // a second Quake 2 or QuakeWorld server on the next port must be found
    test('N49: Quake 2 and QuakeWorld servers on the next ports of one computer are found', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final g = '${repoRoot().path}/tests/golden/02-queries';
      final q2 = File('$g/q2-status/answer.bin').readAsBytesSync(), qw = File('$g/qw-status/answer.bin').readAsBytesSync();
      for (final p in [27910, 27911, 27915]) {
        net.udpServer('192.168.1.60', p).onPrefix([...ff4, ...'status'.codeUnits], [q2]);
      }
      for (final p in [27500, 27501, 27505]) {
        net.udpServer('192.168.1.60', p).onPrefix([...ff4, ...'status'.codeUnits], [qw]);
      }
      final lan = _FakeLan(net, {}, []);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final found = await clock.run(
          () => LanSearch(env, lan, known: LanKnown(hosts: '192.168.1.60')).search([cat.byKey('quake2')!, cat.byKey('quakeworld')!]));
      expect(found.map((f) => '${f.port}').toSet(), {'27910', '27911', '27915', '27500', '27501', '27505'});
    });

    test('N51b: the ping is from the query to that server, not from a later step on the same port', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 300);
      final status = latin1Bytes('\xff\xff\xff\xffstatusResponse\n'
          r'\sv_hostname\Slow tick\sv_maxclients\16\version\ioq3 1.36\protocol\68\g_gametype\0\mapname\q3dm17'
          '\n');
      net.udpServer('192.168.1.60', 27960).on(latin1Bytes('\xff\xff\xff\xffgetstatus\n'), [status]);
      // the sweep finds 192.168.1.61: its round asks port 27960 again before the first answer is in
      final lan = _FakeLan(net, {'192.168.1.61'}, []);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final found = await clock.run(() => LanSearch(env, lan, known: LanKnown(hosts: '192.168.1.60')).search([cat.byKey('quake3')!]));
      expect(found.single.pingMs, 300);
    });

    test('answers from outside the own network are ignored', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('8.8.8.8', 27015).on(infoReq, [a2sInfo('Public', 'x', 1, 2)]);
      final lan = _FakeLan(net, {}, ['8.8.8.8']);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final cs = cat.games.firstWhere((g) => g.family == 'goldsrc' && g.lanPorts.contains(27015));
      final found = await clock.run(() => LanSearch(env, lan).search([cs]));
      expect(found, isEmpty);
    });

    // A UT99 server of the LAN must not show as America's Army. Its \info\ answer has no gamename, the \basic\
    // answer has only it (real answers of a UT 469e server); the name of \basic\ makes the owner sure (N54).
    test('GameSpy 1: the gamename of the \\basic\\ answer names the game of the \\info\\ answer', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('192.168.1.40', 7778)
        ..on(latin1Bytes(r'\info\'), [latin1Bytes(r'\hostname\Example Instagib UT99\hostport\7777\maptitle\Lava Giant\mapname\CTF-LavaGiant\gametype\CTFGame\numplayers\0\maxplayers\20\gamemode\openplaying\gamever\469\minnetver\432\queryid\57.1\final\')])
        ..on(latin1Bytes(r'\basic\'), [latin1Bytes(r'\gamename\ut\gamever\469\gamerevision\e - Release\minnetver\432\location\0\queryid\58.1\final\')]);
      final lan = _FakeLan(net, {}, ['192.168.1.40']);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final aao = cat.byName("America's Army: Operations")!, ut = cat.byName('Unreal Tournament')!;
      final found = await clock.run(() => LanSearch(env, lan).search([aao, ut]));
      expect(found.map((f) => '${f.host}:${f.port} ${f.game}').toList(), ['192.168.1.40:7777 Unreal Tournament']);
    });
    // Own LinuxGSM servers, real answers: Medal of Honor sends gamever only in \basic\ (N49); Battlefield
    // Vietnam answers GameSpy 1 and 3 on 23000 and is sure by its rule game_id (N54); modes named by the owner's table.
    test('GameSpy on the LAN: MoHAA version from the basic answer, BFV on 23000 by its rule, modes named', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('192.168.1.41', 12300)
        ..on(latin1Bytes(r'\info\'), [latin1Bytes(r'\gamemode\openplaying\maxplayers\14\numplayers\0\gametype\Round-Based-Match\mapname\dm/mohdm1\hostport\12203\hostname\LinuxGSM\final\\queryid\17.1')])
        ..on(latin1Bytes(r'\basic\'), [latin1Bytes(r'\location\1\gamever\1.11\gamename\mohaa\final\\queryid\18.1')]);
      final bfvGs1 = latin1Bytes(r'\hostname\LinuxGSM\hostport\15567\mapname\OPERATION IRVING\gametype\conquest\numplayers\0\maxplayers\32\gamemode\openplaying\password\0\gamever\v1.21\game_id\bfvietnam\final\\queryid\1.1');
      final bfvGs3 = latin1Bytes('\x00\x00\x00\x00\x00hostname\x00LinuxGSM\x00hostport\x0015567\x00mapname\x00OPERATION IRVING\x00gametype\x00conquest\x00numplayers\x000\x00maxplayers\x0032\x00gamemode\x00openplaying\x00password\x000\x00gamever\x00v1.21\x00game_id\x00bfvietnam\x00\x00');
      net.udpServer('192.168.1.42', 23000)
        ..on(latin1Bytes(r'\info\'), [bfvGs1])
        ..on(latin1Bytes(r'\basic\'), [bfvGs1])
        ..on([0xFE, 0xFD, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00], [bfvGs3]);
      final lan = _FakeLan(net, {}, ['192.168.1.41', '192.168.1.42']);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final games = [for (final k in ['americasarmy', 'battlefield1942', 'moh_allied', 'battlefield2', 'bfvietnam']) cat.byKey(k)!];
      final found = await clock.run(() => LanSearch(env, lan).search(games));
      final rows = {for (final f in found) '${f.host}:${f.port}': '${f.game} | ${f.mode} | ${f.version}'};
      expect(rows['192.168.1.41:12203'], 'Medal of Honor: Allied Assault | Round-Based-Match | 1.11');
      expect(rows['192.168.1.42:15567'], 'Battlefield Vietnam | Conquest | v1.21');
    });

    // An iortcw server on the LAN must not show "One Flag CTF" when Quake 3 comes first (N54, 02 rule 35a)
    test('Quake 3 on the LAN: the mode by the owner table, whichever game comes first', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('192.168.1.43', 27960).on(latin1Bytes('\xff\xff\xff\xffgetstatus\n'), [
        latin1Bytes('\xff\xff\xff\xffstatusResponse\n'
            r'\sv_hostname\LinuxGSM\sv_maxclients\32\version\iortcw 1.51c-MP linux-x86_64 Mar 16 2019\com_gamename\wolfmp'
            r'\com_protocol\61\g_gametype\5\mapname\mp_beach\gamename\main'
            '\n')
      ]);
      final lan = _FakeLan(net, {}, ['192.168.1.43']);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final games = [for (final k in ['quake3', 'wolfenstein_et', 'rtcw']) cat.byKey(k)!];
      final found = await clock.run(() => LanSearch(env, lan).search(games));
      expect(found.map((f) => '${f.game} | ${f.mode}').toList(), ['Return to Castle Wolfenstein | Objective']);
    });
  });

  test('game icons: own icon, defs by key, mod icon by folder', () {
    final icons = GameIcons(cat);
    final cs2 = cat.byKey('counterstrike2')!;
    expect(icons.of(cs2.name), 'cs2');
    final hl = cat.byKey('halflife_steam')!;
    expect(icons.of(hl.name, 'cstrike'), 'hl_cs');
    expect(icons.of(hl.name, 'nosuchmod'), icons.of(hl.name));
    expect(icons.of('No Such Game'), '');
  });
}
