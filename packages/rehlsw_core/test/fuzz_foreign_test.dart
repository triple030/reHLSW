/// More fuzzing of foreign data (16-security X5, X7, X90): list files, ban and fake lists, backend answers,
/// oversized packets for every family, and every master kind against a network that answers only garbage.
/// Never an error other than the declared ones, never slow, never more than the bounds. FUZZ_N as in fuzz_test.dart.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/legacy_text.dart' show RawText, legacyText, rawText;
import 'package:rehlsw_core/src/query/q3.dart' show parseQ3PlayerLine;
import 'package:rehlsw_core/src/query/ut2004.dart' show parseUtPlayers;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'fuzz_test.dart' show maxMs, mutate, n, seeds;
import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/runner.dart';

List<Uint8List> _filesUnder(List<String> dirs, {bool Function(String path)? take}) => [
      for (final d in dirs)
        if (Directory('${repoRoot().path}/$d').existsSync())
          for (final f in Directory('${repoRoot().path}/$d').listSync(recursive: true).whereType<File>())
            if (take == null || take(f.path)) f.readAsBytesSync(),
    ];

void _timed(String what, void Function() f, List<int> worst) {
  final sw = Stopwatch()..start();
  f();
  final ms = sw.elapsedMilliseconds;
  if (ms > worst[0]) worst[0] = ms;
  if (ms > maxMs) fail('$what took $ms ms');
}

/// A network where every master host resolves into 198.51.100.0/24; UDP answers come from [udpReply] by address (master or listed
/// server), TCP and web answers from their generators, so a run sees lists, broken lists, floods and broken server answers.
class HostileNet implements Network, PinnedHttp {
  HostileNet(this.clock, this.r, this.udpReply, this.tcpReply, this.webReply);
  final FakeClock clock;
  final Random r;
  final List<Uint8List> Function(String host, bool master) udpReply;
  final Uint8List? Function() tcpReply;
  final Uint8List Function(String url) webReply;
  final Map<String, String> _names = {};
  int packets = 0, webAsked = 0;

  bool _ours(String host) => host.startsWith('198.51.100.');

  @override
  Future<String?> resolve(String host, int timeoutMs) async {
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return host;
    return _names.putIfAbsent(host.toLowerCase(), () => '198.51.100.${1 + _names.length % 250}');
  }

  void _later(ItemQueue<Object> q, Object v, int ms) => unawaited(clock.delay(ms).then((_) => q.add(v)));

  @override
  Future<UdpLink?> udp(String host, int port) async => _HostileUdp(this, host);

  @override
  Future<BulkUdp?> bulkUdp() async => _HostileBulk(this);

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    if (!_ours(host)) return null;
    final l = _HostileTcp(this);
    final g = tcpReply();
    if (g != null) _later(l.q, g, 1);
    return l;
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    webAsked++;
    final b = webReply(url);
    if (b.length > maxBytes) return null;
    return HttpAnswer(r.nextInt(8) == 0 ? [301, 404, 429, 500, 503][r.nextInt(5)] : 200, b,
        headers: {if (r.nextBool()) 'retry-after': '${r.nextInt(100000)}', if (r.nextBool()) 'etag': '"${r.nextInt(99)}"'});
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async =>
      _ours(host) ? getUrl('http://$host:$port$path', maxBytes: maxBytes, timeoutMs: timeoutMs) : null;

  @override
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs}) =>
      getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs);
  @override
  Future<String?> badCertPin(String url, {required int timeoutMs}) async => r.nextBool() ? 'ab' * 32 : null;
}

class _HostileUdp implements UdpLink {
  _HostileUdp(this.net, this.host) : q = ItemQueue<Object>(net.clock);
  final HostileNet net;
  final String host;
  final ItemQueue<Object> q;
  @override
  Future<void> send(List<int> b) async {
    var at = 1;
    for (final p in net.udpReply(host, net._ours(host))) {
      net.packets++;
      net._later(q, p, at);
      at += 3;
    }
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async => await q.take(timeoutMs) as Uint8List?;
  @override
  void close() => q.close();
}

class _HostileBulk implements BulkUdp {
  _HostileBulk(this.net) : q = ItemQueue<Object>(net.clock, max: 65536);
  final HostileNet net;
  final ItemQueue<Object> q;
  @override
  Future<void> send(List<int> b, Endpoint to) async {
    var at = 1;
    for (final p in net.udpReply(to.host, net._ours(to.host))) {
      net.packets++;
      net._later(q, (p, to), at);
      at += 3;
    }
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async => await q.take(timeoutMs) as (Uint8List, Endpoint)?;
  @override
  void close() => q.close();
}

class _HostileTcp implements TcpLink {
  _HostileTcp(this.net) : q = ItemQueue<Object>(net.clock, max: 4096);
  final HostileNet net;
  final ItemQueue<Object> q;
  Uint8List? _rest;
  bool _closed = false;
  @override
  Future<void> write(List<int> b) async {
    final a = net.tcpReply();
    if (a == null) {
      unawaited(net.clock.delay(2).then((_) {
        _closed = true;
        q.close();
      }));
    } else {
      net._later(q, a, 1);
    }
  }

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    var c = _rest;
    _rest = null;
    c ??= await q.take(timeoutMs) as Uint8List?;
    if (c == null) return _closed ? Uint8List(0) : null;
    if (c.length > max) {
      _rest = Uint8List.sublistView(c, max);
      return Uint8List.sublistView(c, 0, max);
    }
    return c;
  }

  @override
  void close() {
    _closed = true;
    q.close();
  }
}

void main() {
  final cat = shippedCatalog();
  final packetSeeds = seeds();

  test('old code page names (02 rules 94, 94b) against garbage: no throw, one character per byte at most', () {
    final r = Random(43);
    final worst = [0];
    // CJK, Cyrillic, Western and Quake charset names, then the golden packets
    final nameSeeds = <Uint8List>[
      Uint8List.fromList([0xC4, 0xAB, 0xBD, 0xBA, 0x20, 0x31, 0x2E, 0x36, 0x20, 0xBC, 0xAD, 0xB9, 0xF6]),
      Uint8List.fromList([0x93, 0xFA, 0x96, 0x7B, 0x8C, 0xEA, 0x83, 0x54, 0x81, 0x5B, 0x83, 0x6F, 0x81, 0x5B]),
      Uint8List.fromList([0xA5, 0x78, 0xC6, 0x57, 0xA6, 0xF8, 0xAA, 0x41, 0xBE, 0xB9]),
      Uint8List.fromList([0x5E, 0x31, 0xD6, 0xD0, 0xB9, 0xFA, 0x5E, 0x37, 0xB7, 0xFE, 0xCE, 0xF1, 0xC6, 0xF7]),
      Uint8List.fromList([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2, 0x20, 0xEC, 0xE8, 0xF0]),
      Uint8List.fromList([0x90, 0xD0, 0xCC, 0xC1, 0xD9, 0xC5, 0xD2, 0x91, 0x92, 0x93]),
      ...packetSeeds.take(200),
    ];
    for (var i = 0; i < n; i++) {
      final b = i.isEven ? mutate(r, nameSeeds) : Uint8List.fromList([for (var k = r.nextInt(64); k > 0; k--) 0x80 + r.nextInt(128)]);
      _timed('legacy text', () {
        expect(legacyText(b).length, lessThanOrEqualTo(b.length));
        final s = String.fromCharCodes(b);
        for (final how in RawText.values) {
          expect(rawText(s, how).length, lessThanOrEqualTo(b.length));
        }
      }, worst);
    }
    print('legacy text: $n inputs, slowest ${worst[0]} ms');
  });

  test('list files, ban and fake lists, backend answers, OpenTTD and LAN tables against garbage', () {
    final r = Random(41);
    final worst = [0];
    final textSeeds = <Uint8List>[
      ..._filesUnder(['packages/rehlsw_core/test/fixtures/old_lists', 'data/blacklists']),
      ..._filesUnder(['tests/golden/04-fake-filter', 'tests/golden/05-server-lists', 'tests/golden/03-masters'], take: (p) => !p.endsWith('.png')),
      utf8.encode('{"v":1,"at":"2026-11-30T10:00:00Z","lists":[{"k":"api:\\\\appid\\\\10","at":"2026-11-30T09:59:00Z","ok":true,'
          '"a":["1.2.3.4:27015","[::1]:5"],"r":[["1.2.3.4:27015",27015,"n","m",1,2,0,"1.0","cstrike",10,48]],"f":3}]}'),
      utf8.encode('# reHLSW ban list v2\n1.2.3.4:27015\troster clone\tevidence\t2026-11-01\t2026-11-20\n5.6.7.8\tfarm\tx\t2026-11-01\t2026-11-02\n'),
      utf8.encode('1.2.3.4 a reason\n5.6.7.8:27015\n# comment\n\n999.1.1.1\n'),
      utf8.encode('"Filters"\n{\n\t"favorites"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"address"\t\t"1.2.3.4:27015"\n\t\t}\n\t}\n}\n'),
    ];
    var banned = 0;
    for (var i = 0; i < n ~/ 4; i++) {
      final b = mutate(r, textSeeds);
      final t = utf8.decode(b, allowMalformed: true);
      _timed('lists', () {
        parseBlacklist(t, 'fuzz', 10);
        for (final line in t.split('\n').take(50)) {
          parseBanLine(line);
        }
        final bans = BanList(MemoryTextStore()
          ..files['banlist.tsv'] = t
          ..files['banlist-manual.txt'] = t
          ..files['banlist-allow.txt'] = t);
        banned += bans.count;
        readRefList(b, cat);
        readHlFavorites(t, cat);
        readSteamFavorites(t, cat);
        for (final name in const ['x.sslf', 'x.json', 'x.txt', 'x.sl33', 'x.sl32', 'favsvrs.dat', 'x.vdf']) {
          importList(name, b, cat);
        }
        NamedLists.fromText(t);
        History.fromText(t);
        parseIpAddrTable(b);
        try {
          parseOttdListing(b, [], [], () {});
        } on PacketError {
          // the one allowed error
        }
        parseUtPlayers(b);
        parseQ3PlayerLine(t);
        obsParseInfo(b);
        obsParseEntries(b);
        obsParsePlayers(b);
        expect((parsePowerServerList(b) ?? const []).length, lessThanOrEqualTo(powerServerEntries));
        expect((decodeAvp2(b, List<int>.filled(16, 7)) ?? const []).length, lessThanOrEqualTo(avp2Lines));
        expect(parseW3d(t, 'ren', 'R').length, lessThanOrEqualTo(w3dEntries));
        expect(parseOpenRa(t, 'ra', 'OpenRA', 'openra').length, lessThanOrEqualTo(5000));
      }, worst);
    }
    print('lists: ${n ~/ 4} inputs, slowest ${worst[0]} ms, $banned ban entries read');
  });

  test('oversized packets for every family: 64 KiB of garbage, repeats and separators', () {
    final q = Queries(QueryEnv(catalog: cat, net: FakeNetwork(FakeClock()), clock: FakeClock()));
    const from = Endpoint('203.0.113.10', 27016);
    final r = Random(43);
    final big = <Uint8List>[
      Uint8List.fromList(List.generate(65507, (_) => r.nextInt(256))),
      Uint8List(65507),
      Uint8List(65507)..fillRange(0, 65507, 0xFF),
      latin1Bytes(r'\' * 65507),
      latin1Bytes('\xFF\xFF\xFF\xFF${'statusResponse\n'}${r'\a\b' * 16000}\n${'0 0 "x"\n' * 3000}'.substring(0, 65507)),
      for (final s in packetSeeds.take(40)) Uint8List.fromList(List.generate(65507, (i) => s.isEmpty ? 0 : s[i % s.length])),
    ];
    final worst = [0];
    for (final fam in q.families.every) {
      final d = cat.games.firstWhere((g) => g.family == fam.name, orElse: () => GameDef(key: fam.name, name: fam.name, family: fam.name));
      for (final b in big) {
        _timed('${fam.name} big', () => q.parse(d, b, from, 1), worst);
      }
    }
    for (final b in big) {
      _timed('helpers big', () {
        keyVals(latin1Of(b));
        TextSafe.clean(utf8Of(b));
        legacyText(b);
        for (final how in RawText.values) {
          rawText(latin1Of(b), how);
        }
        parseUtPlayers(b);
        obsParsePlayers(b);
      }, worst);
    }
    print('oversized: ${big.length} packets x ${q.families.every.length} families, slowest ${worst[0]} ms');
  });

  test('every master kind against a network that answers only garbage', () async {
    final r = Random(47);
    final masterSeeds = _filesUnder(['tests/golden/03-masters'], take: (p) => !p.endsWith('.gitattributes'));
    // the real answers of each kind (golden folders by name), so a run also gets past the first checks
    const folder = {
      'nwnm': 'nwn', 'mta': 'mta-list', 'mta05': 'mta05', 'openra': 'openra', 'xash': 'xash', 'plutonium': 'plutonium', '333': '333', //
      'gsm': 'gamespy', 'ut2k4': 'ut2004', 'cubem': 'cube', 'ottd': 'openttd', 'won2': 'won', 'dpmaster': 'dpmaster', 'dp': 'dpmaster',
      'q2m': 'q2', 'qwm': 'qw', 'd3m': 'd3', 'odamexm': 'odamex', 'zanm': 'zandronum', 'valve': 'valve',
    };
    final root = Directory('${repoRoot().path}/tests/golden/03-masters');
    List<Uint8List> kindSeeds(String kind) => [
          for (final d in root.listSync().whereType<Directory>())
            if (folder[kind] != null && d.uri.pathSegments.where((x) => x.isNotEmpty).last.startsWith(folder[kind]!))
              for (final f in d.listSync().whereType<File>())
                if (!f.path.endsWith('case.json')) f.readAsBytesSync(),
        ];
    // Steam Web API answers: the rows of the golden cases, also 20000 of them
    final row = '{"addr":"81.0.0.9:27015","gameport":27015,"name":"x","appid":251570,"gamedir":"cstrike","version":"1.1.2.7","map":"m","players":1,"max_players":32,"bots":0}';
    final steamSeeds = <Uint8List>[
      utf8.encode('{"response":{"servers":[$row,$row]}}'),
      utf8.encode('{"response":{"servers":[${List.filled(20000, row).join(',')}]}}'),
    ];
    final kinds = <String, GameDef>{};
    for (final g in cat.games) {
      for (final p in sourceParts(g.onlineSource)) {
        final i = p.indexOf(':');
        kinds.putIfAbsent(i < 0 ? p : p.substring(0, i), () => g);
      }
    }
    expect(kinds.length, greaterThan(10));
    final rounds = n ~/ 1000 < 4 ? 4 : n ~/ 1000;
    for (final e in kinds.entries) {
      var most = 0, longest = 0, web = 0;
      for (var i = 0; i < rounds; i++) {
        final flood = i % 4 == 3;
        final clock = FakeClock();
        var servers = 0;
        final own = [...kindSeeds(e.key), if (e.key == 'valve') ...steamSeeds];
        Uint8List master() => switch (r.nextInt(3)) {
              0 when own.isNotEmpty => own[r.nextInt(own.length)],
              1 when own.isNotEmpty => mutate(r, own),
              _ => mutate(r, masterSeeds),
            };
        Uint8List body(String url) {
          if (flood && r.nextBool()) {
            return utf8.encode('[${List.generate(40000, (k) => '"203.0.${k >> 8 & 255}.${k & 255}:27015"').join(',')}]');
          }
          return master();
        }

        final net = HostileNet(
          clock,
          r,
          (host, isMaster) => isMaster
              ? [for (var k = 0; k < (flood ? 600 : 1 + r.nextInt(4)); k++) master()]
              // listed servers: a few broken or real answers, capped so the fake clock stays fast
              : (servers++ < 3000 && r.nextBool() ? [mutate(r, packetSeeds)] : const <Uint8List>[]),
          () => r.nextInt(10) == 0 ? null : (flood ? Uint8List.fromList(List.generate(200000, (_) => r.nextInt(256))) : master()),
          body,
        );
        final env = QueryEnv(catalog: cat, net: net, clock: clock);
        final t0 = clock.nowMs();
        final lists = InternetLists(env, steamKey: '0123456789abcdef0123456789abcdef', steam: SteamApi(env));
        final res = await clock.run(() => lists.list(e.value), limitMs: 6 * 3600000);
        final took = clock.nowMs() - t0;
        web += net.webAsked;
        if (took > longest) longest = took;
        if (res.rows.length > most) most = res.rows.length;
        expect(res.rows.length, lessThanOrEqualTo(150000), reason: e.key);
        for (final f in res.rows) {
          expect(f.port, inInclusiveRange(0, 65535), reason: e.key);
          expect(f.name.length, lessThanOrEqualTo(TextSafe.maxIn), reason: e.key);
        }
      }
      print('${e.key} (${e.value.key}): $rounds rounds, longest ${longest ~/ 1000} s fake time, most rows $most, web $web');
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
