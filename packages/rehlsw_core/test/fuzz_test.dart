/// Fuzzing of every parser of foreign data (16-security X7): random, cut and changed packets must give a record or nothing,
/// never another error, and never take long. FUZZ_N sets the packets per family (default 20000; the full run uses 200000).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/ase.dart';
import 'package:rehlsw_core/src/query/cube.dart';
import 'package:rehlsw_core/src/query/mc.dart';
import 'package:rehlsw_core/src/query/mcpe.dart';
import 'package:rehlsw_core/src/query/native.dart';
import 'package:rehlsw_core/src/query/openttd.dart';
import 'package:rehlsw_core/src/query/template.dart';
import 'package:rehlsw_core/src/query/ut2004.dart';
import 'package:rehlsw_core/src/query/zandronum.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog, shippedData;
import 'golden/pe_build.dart';
import 'golden/runner.dart';

final int n = int.tryParse(Platform.environment['FUZZ_N'] ?? '') ?? 20000;
const int maxMs = 250;

/// Seeds: every packet of the golden cases of 02-queries and of the recorded answers in test/fixtures (4 byte length, packet).
List<Uint8List> seeds() {
  final out = <Uint8List>[];
  final root = Directory('${repoRoot().path}/tests/golden/02-queries');
  for (final f in root.listSync(recursive: true).whereType<File>()) {
    if (f.path.endsWith('.bin') || f.path.endsWith('.json') && !f.path.endsWith('case.json')) out.add(f.readAsBytesSync());
  }
  for (final dir in ['queries', 'q3answers']) {
    final d = Directory('test/fixtures/$dir');
    if (!d.existsSync()) continue;
    for (final f in d.listSync().whereType<File>().where((f) => f.path.endsWith('.bin'))) {
      final b = f.readAsBytesSync();
      for (var o = 0; o + 4 <= b.length;) {
        final len = (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
        if (o + 4 + len > b.length) break;
        out.add(Uint8List.sublistView(b, o + 4, o + 4 + len));
        o += 4 + len;
      }
    }
  }
  return out;
}

Uint8List mutate(Random r, List<Uint8List> seeds) {
  final k = r.nextInt(6);
  if (k == 0 || seeds.isEmpty) {
    return Uint8List.fromList(List.generate(r.nextInt(1500), (_) => r.nextInt(256)));
  }
  final s = seeds[r.nextInt(seeds.length)];
  switch (k) {
    case 1: // cut
      return Uint8List.sublistView(s, 0, s.isEmpty ? 0 : r.nextInt(s.length + 1));
    case 2: // flips
      final b = Uint8List.fromList(s);
      for (var i = 0; i < 1 + r.nextInt(8) && b.isNotEmpty; i++) {
        b[r.nextInt(b.length)] = r.nextInt(256);
      }
      return b;
    case 3: // big length bytes
      final b = Uint8List.fromList(s);
      for (var i = 0; i < 4 && b.isNotEmpty; i++) {
        b[r.nextInt(b.length)] = [0x00, 0x7F, 0x80, 0xFF][r.nextInt(4)];
      }
      return b;
    case 4: // seed head with random tail
      final cut = s.isEmpty ? 0 : r.nextInt(s.length + 1);
      return concatBytes([Uint8List.sublistView(s, 0, cut), List.generate(r.nextInt(300), (_) => r.nextInt(256))]);
    default: // two seeds glued
      final t = seeds[r.nextInt(seeds.length)];
      return concatBytes([s, t]);
  }
}

void main() {
  final cat = shippedCatalog();
  final seedList = seeds();
  final clock = FakeClock();
  final q = Queries(QueryEnv(catalog: cat, net: FakeNetwork(clock), clock: clock));
  const from = Endpoint('203.0.113.10', 27016);

  GameDef defFor(String family) {
    if (family == 'tpl') {
      return GameDef(
          key: 'custom:tpl',
          name: 'Tpl',
          family: 'tpl',
          query: const QueryTemplateDef(fields: {'name': 'n', 'map': 'm', 'players': 'p'}, header: r'\xFF'));
    }
    return cat.games.firstWhere((g) => g.family == family,
        orElse: () => GameDef(key: family, name: family, family: family));
  }

  void timed(String what, void Function() f, List<int> worst) {
    final sw = Stopwatch()..start();
    f();
    final ms = sw.elapsedMilliseconds;
    if (ms > worst[0]) worst[0] = ms;
    if (ms > maxMs) fail('$what took $ms ms');
  }

  for (final fam in q.families.every) {
    test('parse ${fam.name}', () {
      final r = Random(fam.name.hashCode);
      final d = defFor(fam.name);
      final worst = [0];
      for (var i = 0; i < n; i++) {
        final b = mutate(r, seedList);
        timed(fam.name, () => q.parse(d, b, from, 1), worst);
      }
      print('${fam.name}: $n packets, slowest ${worst[0]} ms');
    });
  }

  test('helper readers', () {
    final r = Random(7);
    final worst = [0];
    final tplJson = QueryTemplateDef(format: 'json', fields: const {'name': 'a.b'});
    for (var i = 0; i < n; i++) {
      final b = mutate(r, seedList);
      timed('helpers', () {
        parseOpenTtdInfo(b, b.length);
        parseCubeExt(b);
        readAse(b);
        parseUtRules(b);
        bedrockRules(b);
        zanDecode(b);
        tplFlatten(tplJson, b);
        tplFlatten(const QueryTemplateDef(), b);
        for (final f in nativeFamilies.values) {
          nativeBuild(f, defFor(f.family), [b, mutate(r, seedList), mutate(r, seedList)], from, 1);
        }
        final s = latin1Of(b);
        parseMtaList(b);
        parseMta05(s);
        parseCubeList(s);
        parseDdnet(s, 'Teeworlds');
        parseCrymp(s, 'Crysis');
        parseTribesNext(s);
        dpmasterTake(b, <Endpoint>[]);
        parseGs2List(b);
        parseGs2List(enctypexDecode('e4Rd9J', 'qaRehls1'.codeUnits, b) ?? b);
        parseOpenRa(s, 'ra', 'RA', 'openra_ra');
        parseNwnList(s);
        serviceAddr(s);
        steamRow(defFor('goldsrc'), boundedJson(s), '');
        boundedJson(s);
        mcMotd(boundedJson(s));
        keyVals(s);
        TextSafe.clean(utf8Of(b));
        try {
          utString(ByteReader(b));
        } on PacketError {
          // the one allowed error
        }
      }, worst);
    }
    print('helpers: $n packets, slowest ${worst[0]} ms');
  });

  test('yaml reader', () {
    final r = Random(11);
    final shipped = shippedData().values.toList();
    const chars = ' :-#\'"[]{},&*!|>\n\t abcxyz019';
    for (var i = 0; i < n ~/ 10; i++) {
      String t;
      if (r.nextBool()) {
        t = String.fromCharCodes(List.generate(r.nextInt(400), (_) => chars.codeUnitAt(r.nextInt(chars.length))));
      } else {
        final s = shipped[r.nextInt(shipped.length)];
        final cut = r.nextInt(s.length + 1);
        final b = s.substring(0, cut).split('');
        for (var k = 0; k < 3 && b.isNotEmpty; k++) {
          b[r.nextInt(b.length)] = chars[r.nextInt(chars.length)];
        }
        t = b.join();
      }
      try {
        Yaml.parse(t);
      } on YamlError {
        // the one allowed error
      }
      readGameText('usergames/f.yml', t, [], [], FileReadState(), {});
    }
  });

  test('UDP master readers against masters that answer garbage', () async {
    final r = Random(17);
    final mseeds = <Uint8List>[
      for (final f in Directory('${repoRoot().path}/tests/golden/03-masters').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.bin')) f.readAsBytesSync(),
      Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A, ...List.generate(600, (i) => i * 7 & 0xFF)]),
      Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0D, 1, 2, 3, 4, ...List.generate(600, (i) => i * 13 & 0xFF)]),
      concatBytes([const [0xFF, 0xFF, 0xFF, 0xFF], latin1Bytes('getserversResponse\\'), List.generate(700, (i) => i & 0xFF)]),
      concatBytes([const [0xFF, 0xFF], latin1Bytes('servers\x00'), List.generate(600, (i) => i * 3 & 0xFF)]),
      concatBytes([le32(777123), le16(4000), List.generate(600, (i) => i * 5 & 0xFF)]),
      concatBytes([le32(6), const [0, 8], List.generate(600, (i) => i * 11 & 0xFF)]),
    ];
    final readers = <String, Future<List<Endpoint>> Function(QueryEnv e, int port)>{
      'won': (e, p) => wonList(e, '127.0.0.1:$p'),
      'valve': (e, p) => valveList(e, '127.0.0.1', p, r'\gamedir\cstrike'),
      'dpmaster': (e, p) => dpmasterList(e, '127.0.0.1:$p', '68'),
      'qw': (e, p) => qwList(e, '127.0.0.1', p),
      'q2': (e, p) => q2List(e, '127.0.0.1', p),
      'd3': (e, p) => d3List(e, '127.0.0.1', p),
      'odamex': (e, p) => odamexList(e, '127.0.0.1', p),
      'zandronum': (e, p) => zandronumList(e, '127.0.0.1', p),
    };
    final rounds = n ~/ 200 < 30 ? 30 : n ~/ 200;
    for (final kv in readers.entries) {
      var worstMs = 0, most = 0;
      for (var i = 0; i < rounds; i++) {
        final c = FakeClock();
        final net = FakeNetwork(c, gapMs: 3);
        final env = QueryEnv(catalog: cat, net: net, clock: c);
        // every 5th round a flood: a master that keeps sending for longer than the total limit
        final flood = i % 5 == 4;
        final replies = [for (var k = 0; k < (flood ? 8000 : 1 + r.nextInt(8)); k++) mutate(r, mseeds)];
        net.udpServer('127.0.0.1', 40000).onPrefix(const [], replies);
        final t0 = c.nowMs();
        List<Endpoint> got;
        try {
          got = await c.run(() => kv.value(env, 40000));
        } on PacketError {
          continue; // the one allowed error
        }
        final took = c.nowMs() - t0;
        if (took > worstMs) worstMs = took;
        if (got.length > most) most = got.length;
        expect(took, lessThanOrEqualTo(udpTotalMs + 100), reason: '${kv.key}: $took ms');
        expect(got.length, lessThanOrEqualTo(udpMasterCap), reason: '${kv.key}: ${got.length} entries');
      }
      print('${kv.key} master: $rounds rounds, longest $worstMs ms (fake clock), most entries $most');
    }
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('detail of every family against servers that answer garbage', () async {
    final r = Random(13);
    final rounds = n ~/ 100 < 20 ? 20 : n ~/ 100;
    for (final fam in q.families.every) {
      final d = defFor(fam.name);
      for (var i = 0; i < rounds; i++) {
        final c = FakeClock();
        final net = FakeNetwork(c);
        final env = QueryEnv(catalog: cat, net: net, clock: c);
        final qq = Queries(env);
        final replies = [for (var k = 0; k < 1 + r.nextInt(5); k++) mutate(r, seedList)];
        for (final p in [27015, 27016, 27138, 27025]) {
          net.udpServer('127.0.0.1', p).onPrefix(const [], replies);
        }
        for (final p in [27015, 10011]) {
          net.tcpServer('127.0.0.1', p, FakeTcpServer(answer: (_) => mutate(r, seedList), closeAfterAnswer: true));
        }
        await c.run(() => qq.live(d, '127.0.0.1', 27015));
        await c.run(() => qq.probe(d, const Endpoint('127.0.0.1', 27015)));
      }
    }
  }, timeout: const Timeout(Duration(minutes: 20)));

  test('deep links, known servers, join parsers against garbage', () {
    final r = Random(11);
    final worst = [0];
    for (var i = 0; i < n; i++) {
      final b = mutate(r, seedList);
      timed('links', () {
        final s = utf8Of(b);
        DeepLink.parse('rehlsw://join/$s');
        DeepLink.parse(s);
        parseProcStat(s);
        parseKnownServer(s);
        cleanTypedPassword(s);
        safeJoinHost(s);
        quoteArgs([s, s]);
      }, worst);
    }
    print('links: $n texts, slowest ${worst[0]} ms');
  });

  test('library readers against garbage: PE icons, DIBs, zips, manifests, Steam files, version texts', () {
    final r = Random(23);
    final worst = [0];
    final ico = [for (final x in ['small-first', 'big-first', 'dib-only']) File('${repoRoot().path}/packages/rehlsw_core/test/fixtures/iconexe/$x.ico').readAsBytesSync()];
    final libSeeds = <Uint8List>[
      for (final i in ico) buildPe(i),
      for (final i in ico) for (final (_, img) in icoImages(i)) img,
      utf8.encode('''game: quake3
name: T
exe: t.exe
items:
  - name: C
    url: https://github.com/o/r/releases/latest/download/c.zip
    required: yes
    only:
      - a/
'''),
      utf8.encode('''"AppState"
{
	"appid"		"70"
	"StateFlags"		"4"
	"installdir"		"Half-Life"
}
'''),
      Uint8List.fromList([0x50, 0x4B, 3, 4, ...List.filled(26, 0), 0x50, 0x4B, 1, 2, ...List.filled(42, 0), 0x50, 0x4B, 5, 6, 0, 0, 0, 0, 1, 0, 1, 0, 46, 0, 0, 0, 30, 0, 0, 0, 0, 0]),
    ];
    for (var i = 0; i < n; i++) {
      final b = mutate(r, libSeeds);
      timed('library', () {
        extractPeIcon(b);
        dibToRgba(b);
        imageSize(b);
        final z = zipDirectory(b);
        if (z != null) {
          for (final e in z.take(8)) {
            zipRead(b, e, lanInflate);
            placeEntry(ClientItem(name: 'x', strip: r.nextInt(3), only: const ['a/']), e.name);
          }
        }
        final t = utf8Of(b);
        try {
          parseManifests(t, 'f.yml', r.nextBool() ? 'windows' : 'linux');
        } on ManifestError {
          // refused with a reason
        } on YamlError {
          // refused with a reason
        }
        acfField(t, 'appid');
        extraNameOk(t);
        fetchSpecFromUrl(t, sha256: t, md5: t);
        specOrigin(t);
        GameVersions.fileVersionIn(b);
        readRedistCatalog(t);
        LibraryEntry.fromJson(boundedJsonOrNull(t));
      }, worst);
    }
    print('library: $n inputs, slowest ${worst[0]} ms');
  });

  test('rcon answers and log lines against garbage', () async {
    final r = Random(31);
    final worst = [0];
    final seedsText = <Uint8List>[
      utf8.encode('# 1 "Alice" 2 STEAM_0:1:1234 5 10:22 30 0 192.168.1.5:27005\n# 3 "Carl" 4 BOT 0 2:00 0 0\n'),
      utf8.encode('  0    12   48 ^1Frag^7Master        0 192.168.1.9:27960     1234 25000\n    2    01:12   20    0     active 786432 1.2.3.4:5 \'Fay\'\n'),
      utf8.encode('"g_banIPs" is:"192.168.1.50 10.0.*.* bad^7" default:""\n1 STEAM_0:1:23 : permanent\n10.0.0.7 : 5.00 min\n'),
      utf8.encode('Exe version 3.1.1.1/Stdio (cstrike)\nExe build: 13:14:24 Dec 22 2003 (2615)\nde_dust2.bsp maps/x.d3dbsp\n'),
      utf8.encode('L 11/24/2026 - 21:00:11: "Dan<5><[U:1:198]><CT>" [-10 20 30] killed "Fay<7><BOT><TERRORIST>" [1 2 -3] with "ak47" (headshot penetrated)'),
      utf8.encode('L 11/24/2026 - 20:00:50: Team "CT" triggered "CTs_Win" (CT "1") (T "0")'),
    ];
    final log = MatchLog();
    for (var i = 0; i < n; i++) {
      final t = utf8Of(mutate(r, seedsText));
      timed('rcon', () {
        parseRconPlayers(t);
        parseRconMaps(t);
        parseRconMapFiles(t);
        parseRconBans(t, r.nextBool() ? 'IP' : 'ID');
        parseRconVersion(t);
        rconLogClean(t);
        for (final line in t.split('\n')) {
          log.feed(line);
        }
        if (i % 500 == 0) log.stop();
      }, worst);
    }
    _check((log.current?.players.length ?? 0) <= matchMaxPlayers && log.finished.length <= matchMaxKept);
    // the clients against servers that answer garbage: an RconError or a text, nothing else
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    for (var k = 0; k < 200; k++) {
      final g = [for (var j = 0; j < 3; j++) mutate(r, seedsText)];
      net.udpServer('127.0.0.$k', 1).onPrefix(const [0xFF], [for (final x in g) [0xFF, 0xFF, 0xFF, 0xFF, 0x6C, ...x]]);
      net.tcpServer('127.0.0.$k', 2, FakeTcpServer(answer: (_) => mutate(r, g)));
      for (final (proto, port) in const [('HL', 1), ('Q3', 1), ('D3', 1), ('HL2', 2)]) {
        final cl = RconClient(net, clock, '127.0.0.$k', port, 'pw', RconSet(protocol: proto));
        try {
          await clock.run(() => cl.exec('status'));
        } on RconError {
          // refused with a reason
        }
        cl.close();
      }
    }
    print('rcon: $n answers, slowest ${worst[0]} ms');
  });
}

void _check(bool ok) {
  if (!ok) throw StateError('bound broken');
}

Object? boundedJsonOrNull(String t) {
  try {
    return boundedJson(t, maxDepth: 6);
  } on Object {
    return null;
  }
}
