/// 03 rule 73a (audit C-07, B-13): a master has answered only when it sent an
/// answer of its protocol. Bytes that are no such answer are silence: an empty list after them is "no answer", never
/// "0 servers from the master" (the collector drops a master's last list on an answered empty one).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

const String host = '5.5.5.5';

List<int> ff(String s) => [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode(s)];
List<int> le32(int v) => [v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255];

/// The junk a hostile or broken master sends: random looking bytes, a text page, a packet of another protocol.
final List<List<int>> junk = [
  List.generate(300, (i) => (i * 37 + 11) & 255),
  latin1.encode('HTTP/1.1 400 Bad Request\r\n\r\n<html>no</html>'),
  ff('print\nunknown command\n'),
  [0],
  List.filled(1200, 0x41),
];

void main() {
  final cat = shippedCatalog();

  /// Runs [ask] through a master cache as a scan and the collector do; whether the master counts as heard.
  Future<(bool heard, int servers)> heardUdp(int port, List<int> reply, Future<List<Endpoint>> Function(QueryEnv env) ask) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer(host, port).onPrefix(const [], [reply]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final cache = MasterCache(clock);
    final l = await clock.run(() => cache.list<Endpoint>('k', () => ask(env)));
    return (cache.heard('k'), l.length);
  }

  Future<(bool heard, int servers)> heardTcp(int port, FakeTcpServer server, Future<List<Endpoint>> Function(QueryEnv env) ask) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.tcpServer(host, port, server);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final cache = MasterCache(clock);
    final l = await clock.run(() => cache.list<Endpoint>('k', () => ask(env)));
    return (cache.heard('k'), l.length);
  }

  final udp = <String, (int, Future<List<Endpoint>> Function(QueryEnv), List<int> validEmpty)>{
    'won': (27010, (e) => wonList(e, host), [0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A, 0, 0, 0, 0]),
    'valve': (27011, (e) => valveList(e, host, 27011, r'\gamedir\cstrike'), [0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A, 0, 0, 0, 0, 0, 0]),
    'dpmaster': (27950, (e) => dpmasterList(e, host, '68'), [...ff('getserversResponse'), ...latin1.encode(r'\EOT'), 0, 0, 0]),
    'qw': (27000, (e) => qwList(e, host, 27000), [0xFF, 0xFF, 0xFF, 0xFF, 0x64, 0x0A]),
    'q2': (27900, (e) => q2List(e, host, 27900), [...ff('servers '), 0, 0, 0, 0]),
    'd3': (27650, (e) => d3List(e, host, 27650), [0xFF, 0xFF, ...latin1.encode('servers'), 0]),
    'odamex': (15000, (e) => odamexList(e, host, 15000), [...le32(777123), 0, 0]),
    'zandronum': (15300, (e) => zandronumList(e, host, 15300), [0xFF, ...le32(4)]),
  };

  for (final MapEntry(key: kind, value: (port, ask, valid)) in udp.entries) {
    test('16 X90b audit S-35 (03 rule 73a): $kind: junk from a master is no answer; its own empty answer is one', () async {
      for (final j in junk) {
        final (heard, n) = await heardUdp(port, j, ask);
        expect(heard, isFalse, reason: '$kind heard ${j.length} bytes of junk');
        expect(n, 0, reason: '$kind made servers of junk');
      }
      final (heard, n) = await heardUdp(port, valid, ask);
      expect((heard, n), (true, 0), reason: 'a valid empty $kind answer');
    });
  }

  test('16 X90b audit S-35 (03 rule 73a): TCP lists: junk is no answer (Cube, GameSpy 1, UT2004)', () async {
    for (final j in junk) {
      FakeTcpServer server() => FakeTcpServer(greeting: j, answer: (_) => j, closeAfterAnswer: true);
      expect((await heardTcp(28787, server(), (e) => cubeList(e, host, 28787))).$1, isFalse, reason: 'cube ${j.length}');
      expect((await heardTcp(28900, server(), (e) async => (await gamespyQuery(e, '$host:28900', 'ut', 'Z5Nfb0')).servers)).$1, isFalse, reason: 'gamespy ${j.length}');
      expect((await heardTcp(28902, server(), (e) async => [for (final r in (await ut2004Query(e, host, 28902)).servers) Endpoint(r.ip, r.port)])).$1, isFalse,
          reason: 'ut2004 ${j.length}');
    }
    // the masters' own answers are heard: a Cube list, a GameSpy list that ends as it should
    final cube = await heardTcp(28787, FakeTcpServer(answer: (_) => latin1.encode('addserver 8.8.4.4 28785\n'), closeAfterAnswer: true), (e) => cubeList(e, host, 28787));
    expect(cube, (true, 1));
    var step = 0;
    final gs = await heardTcp(
        28900,
        FakeTcpServer(
            greeting: latin1.encode(r'\basic\\secure\ABCDEF'),
            answer: (_) => step++ == 0 ? latin1.encode(r'\final\') : null,
            closeAfterAnswer: true),
        (e) async => (await gamespyQuery(e, '$host:28900', 'ut', 'Z5Nfb0')).servers);
    expect(gs, (true, 0), reason: 'an empty GameSpy list is an answer');
  });

  test('16 X90b audit S-35 (03 rule 73a): a reader that says "answered" itself says so only for a list that reads', () async {
    Future<bool> answered(Future<bool> Function(QueryEnv env) ask, int port, List<int> reply) async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(host, port, FakeTcpServer(greeting: reply, answer: (_) => reply, closeAfterAnswer: true));
      return clock.run(() => ask(QueryEnv(catalog: cat, net: net, clock: clock)));
    }

    for (final j in junk) {
      expect(await answered((e) async => (await gamespyQuery(e, '$host:28900', 'ut', 'Z5Nfb0')).answered, 28900, j), isFalse);
      expect(await answered((e) async => (await ut2004Query(e, host, 28902)).answered, 28902, j), isFalse);
      expect(await answered((e) async => (await gamespy2Query(e, host, 28910, 'halor', 'e4Rd9J')).answered, 28910, j), isFalse);
      expect(await answered((e) async => (await powerServerQuery(e, '$host:21988', 'opflashr', 'Y3k7x1')).answered, 21988, j), isFalse);
      expect(await answered((e) async => (await avp2Query(e, host, 27888)).answered, 27888, j), isFalse);
    }
  });

  test('16 X90b audit S-35 (03 rule 73a): HTTPS lists: a page that is no list of the kind is an error, never an empty list without one', () async {
    final pages = ['<html>hello</html>', '{"unexpected": true}', '[1, 2, 3]', 'null', '', '{"servers": "no"}'];
    for (final body in pages) {
      final clock = FakeClock();
      final net = FakeNetwork(clock)..webAll = (url, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(body)));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => json333Query(env, cat.games.firstWhere((g) => g.family == 'gs1'), 'ut'));
      expect(r.answered && r.rows.isEmpty, isFalse, reason: '333networks counted "$body" as an empty list');
    }
  });
  test('16 X90b audit S-36 (03 rule 46): the rows of one Web API fetch are bounded, and the fetch ends when the bound is reached', () async {
    final clock = FakeClock();
    var calls = 0;
    // an API that always has 9900 new rows: every way to split the list (addresses left out, names, switches) goes on
    final net = FakeNetwork(clock)
      ..webAll = (url, _) {
        final c = calls++;
        final rows = [
          for (var i = 0; i < 9900; i++)
            '{"addr":"${11 + c ~/ 200}.${c % 200}.${i >> 8}.${i & 255}:27015","gameport":27015,"name":"r","appid":730,"gamedir":"csgo","map":"m","players":1,"max_players":10}'
        ];
        return HttpAnswer(200, Uint8List.fromList(utf8.encode('{"response":{"servers":[${rows.join(',')}]}}')));
      };
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, maxRows: 30000);
    final d = cat.byKey('counterstrike2')!;
    final got = await clock.run(() => api.fetch('0123456789abcdef0123456789abcdef', r'\appid\730', steamMaker(d)), limitMs: 24 * 3600000);
    expect(got, isNotNull);
    expect(got!.length, lessThanOrEqualTo(30000));
    expect(calls, lessThan(40), reason: 'the fetch stops asking once it is full');
    expect(steamMaxRows, greaterThanOrEqualTo(150000), reason: 'the real bound is generous');
  });

}
