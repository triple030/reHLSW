/// Fuzz targets for the readers of foreign data that had none: a stranger's game file, own client files
/// and join templates, the block writer of games_user.yml, tar and tar.gz, release facts, release file names, packed Source
/// answers, numbers of rules, the text cleaner above U+FFFF, rcon values and map answers, ignored servers, pasted
/// addresses, the game detection and the LAN search against senders of garbage. Never an error other than the declared
/// ones, never slow. FUZZ_N as in fuzz_test.dart (200000 for the full run).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'fuzz_test.dart' show mutate, seeds;
import 'golden/catalog_adapter.dart' show shippedCatalog, shippedData;
import 'tar_test.dart' show header, tar;

final int n = int.tryParse(Platform.environment['FUZZ_N'] ?? '') ?? 20000;
const int maxMs = 250;

String randomText(Random r, String alphabet, int max) {
  final len = r.nextInt(max + 1);
  return String.fromCharCodes([for (var i = 0; i < len; i++) alphabet.codeUnitAt(r.nextInt(alphabet.length))]);
}

/// A text with a few characters changed, cut, doubled or replaced by odd ones.
String mutateText(Random r, String s) {
  if (s.isEmpty) return randomText(r, 'ab:\n -[]{}<>\'"#', 40);
  final odd = ['\u0000', '\n', '\r\n', '  ', ':', ': ', '- ', '[', ']', '{', '}', '<', '>', '"', "'", '#', '..', '/', '\\', '%2e', '*', '&', '|', String.fromCharCode(0x202E), String.fromCharCode(0xD800), '9' * 40, 'a' * 300];
  var t = s;
  for (var k = 0; k < 1 + r.nextInt(4); k++) {
    final at = r.nextInt(t.length + 1);
    switch (r.nextInt(5)) {
      case 0:
        t = t.substring(0, at);
      case 1:
        t = t.substring(0, at) + odd[r.nextInt(odd.length)] + t.substring(at);
      case 2:
        final end = min(t.length, at + r.nextInt(30));
        t = t.substring(0, at) + t.substring(end);
      case 3:
        final end = min(t.length, at + r.nextInt(60));
        t = t.substring(0, end) + t.substring(at, end) + t.substring(end);
      default:
        final lines = t.split('\n');
        lines.shuffle(r);
        t = lines.join('\n');
    }
    if (t.isEmpty) break;
  }
  return t;
}

class _Lan implements LanSearchNet {
  _Lan(this.net);
  final FakeNetwork net;
  @override
  List<(String, String)> networks() => const [('192.168.1.10', '255.255.255.0')];
  @override
  Future<bool> ping(String ip, int timeoutMs) async => false;
  @override
  Future<BulkUdp?> broadcastUdp() => net.bulkUdp();
}

class _Json implements DownloadTransport {
  String body = '';
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async =>
      DownloadResponse(200, const {}, Stream.value(utf8.encode(body)));
}

void main() {
  final cat = shippedCatalog();
  void timed(String what, void Function() f) {
    final sw = Stopwatch()..start();
    f();
    final ms = sw.elapsedMilliseconds;
    if (ms > maxMs) fail('$what took $ms ms');
  }

  test('a stranger\'s game file, own templates and client files against garbage (08 G59 to G61)', () {
    final r = Random(71);
    const sha = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';
    final good = [
      'rehlsw-game: 1\ngames:\n  hutshooter:\n    title: Hut Shooter\n    keywords: [hut, shooter]\n    query:\n      family: q3\n      lan-ports: 29070\n      protocols: 68\n'
          '    masters: dp:master.hut.example/27950/68\n    join:\n      template: own_hutshooter\n    folders: [hut]\n'
          'join-templates:\n  games:\n    own_hutshooter:\n      name: Hut Shooter\n      type: Parameter\n      file: hut.exe\n      connect: [+connect, <CONNECTADDRPORT>]\n      password: [+password, <PASSWORD>]\n'
          'client:\n  name: Hut\n  exe: bin/hut.exe\n  url: https://files.hut.example/hut-1.0.zip\n  sha256: $sha\n  strip: 1\n  start-in: install\n  inner: engine.zip\n',
      'rehlsw-game: 1\ngames:\n  hut2:\n    title: Hut Two\n    query:\n      family: goldsrc\n      lan-ports: 27015-27020\n    join:\n      args: [+connect, <ADDRPORT>]\n'
          'client:\n  name: Hut\n  exe: hut.exe\n  url: https://github.com/o/r/releases/latest/download/hut-*.zip\n',
    ];
    final base = Catalog.build(MapCatalogFiles(shippedData(), const {'games_user.yml': ''}));
    const fams = {'q3', 'goldsrc', 'gs1', 'gs3', 'q2', 'qw', 'd3', 'tpl'};
    var read = 0;
    for (var i = 0; i < n ~/ 20; i++) {
      final text = i % 7 == 0 ? randomText(r, 'ab: \n-[]<>{}"\'#01', 400) : mutateText(r, good[r.nextInt(good.length)]);
      timed('readShareFile', () {
        final s = readShareFile(text, 'x.rehlsw-game.yml', families: fams, catalog: base, isOwn: (_) => r.nextBool());
        if (s.error == null) {
          read++;
          // what passed keeps its promises
          expect(GameKeys.validNew(s.game!.key), isTrue);
          expect(s.game!.name.length, inInclusiveRange(2, 60));
          for (final h in listSourceHosts(s.game!)) {
            expect(lanByText(h) == true || h.toLowerCase() == 'localhost', isFalse, reason: text);
          }
          final t = s.template;
          if (t != null) {
            expect(checkOwnTemplate(t.toSection()), isNull);
            for (final a in [...t.connect, ...t.password]) {
              expect(RegExp(r'^[A-Za-z0-9_.+\-=?:<>]{1,60}$').hasMatch(a), isTrue, reason: a);
            }
          }
          final c = s.client;
          if (c != null) {
            expect(checkOwnClient(s.game!.key, c), isNull);
            expect(c.exe.contains('..') || c.exe.contains('\\') || c.exe.startsWith('/'), isFalse);
          }
          listHostsOf(s.game!);
          emitShareFile(s.game!, template: s.template, client: s.client);
        }
      });
      timed('own client and template readers', () {
        readOwnClient(text);
        try {
          parseManifests(text, 'own-x.yml', r.nextBool() ? 'windows' : 'linux', own: true);
        } on ManifestError {
          // declared
        } on YamlError {
          // declared
        }
        checkManifest(text, 'x.yml');
        ownArgOk(text.length > 80 ? text.substring(0, 80) : text, templatePlaceholders);
        final up = upsertNestedBlock(text, const ['join-templates', 'games'], 'own_x', '    own_x:\n      name: X\n      type: Parameter\n      connect: [<CONNECTADDRPORT>]\n');
        if (up.text != null) removeNestedBlock(up.text!, const ['join-templates', 'games'], 'own_x');
        removeNestedBlock(text, const ['join-templates', 'games'], 'own_x');
      });
    }
    expect(read, greaterThan(0), reason: 'some mutated files still pass, so the checks after the reader ran');
  }, timeout: const Timeout(Duration(minutes: 20)));

  test('tar and tar.gz archives against garbage: no file outside, no own name, no error but the declared (08 G33c)', () {
    final r = Random(72);
    final names = ['a.txt', 'dir/b.pk3', './c/d.cfg', '../up.txt', '/abs.txt', 'C:/x.txt', 'a\\..\\b.txt', '.rehlsw-uninstall.bat', 'con.txt', 'x' * 99, 'nul', 'a:b', 'ok/../../x', 'q3/baseq3/pak0.pk3'];
    Uint8List one() {
      final entries = <(Uint8List, List<int>)>[];
      for (var k = 0; k < 1 + r.nextInt(5); k++) {
        final data = List.generate(r.nextInt(700), (_) => r.nextInt(256));
        final type = const [0x30, 0x30, 0x30, 0, 0x31, 0x32, 0x35, 0x4C, 0x78, 0x67, 0x53][r.nextInt(11)];
        var size = data.length;
        if (r.nextInt(12) == 0) size = r.nextInt(1 << 30);
        final h = header(names[r.nextInt(names.length)], size, type: type, prefix: r.nextInt(5) == 0 ? names[r.nextInt(names.length)] : '', badSum: r.nextInt(25) == 0);
        if (type == 0x78) {
          final rec = utf8.encode(r.nextBool() ? '20 path=../../evil\n' : '${r.nextInt(40)} path=${names[r.nextInt(names.length)]}\n');
          entries.add((header('pax', rec.length, type: 0x78), rec));
        } else {
          entries.add((h, data));
        }
      }
      final b = Uint8List.fromList(tar(entries, end: r.nextInt(6) != 0));
      for (var k = 0; k < r.nextInt(4) && b.isNotEmpty; k++) {
        b[r.nextInt(b.length)] = r.nextInt(256);
      }
      return r.nextInt(8) == 0 ? Uint8List.sublistView(b, 0, r.nextInt(b.length + 1)) : b;
    }

    for (var i = 0; i < n ~/ 10; i++) {
      final fs = MemLibFs();
      final st = StagedFiles(fs, '/games/x');
      final bytes = one();
      final gz = r.nextInt(3) == 0;
      final src = BytesSource(gz ? Uint8List.fromList(gzip.encode(bytes)) : bytes);
      timed('addTarSource', () {
        try {
          st.addTarSource(src, ClientItem(name: 'x', required: true, strip: r.nextInt(3)), gzip: gz, stream: ioChunkInflater, allowPrograms: r.nextBool());
          st.commit();
        } on DownloadRefused {
          st.abort();
        }
      });
      for (final f in st.files) {
        expect(safeRelative(f), isTrue, reason: f);
        expect(f.toLowerCase().contains('.rehlsw'), isFalse, reason: f);
      }
      gzipDataStart(BytesSource(mutate(r, [Uint8List.fromList(gzip.encode(const [1, 2, 3]))])));
    }
  }, timeout: const Timeout(Duration(minutes: 20)));

  test('release facts and release file names against garbage (08 G30, G55)', () async {
    final r = Random(73);
    final good = jsonEncode({
      'tag_name': 'v1.2',
      'published_at': '2026-01-02T00:00:00Z',
      'assets': [
        {'name': 'game-1.2-win64.zip', 'browser_download_url': 'https://github.com/o/r/releases/download/v1.2/game-1.2-win64.zip', 'size': 5, 'digest': 'sha256:${'ab' * 32}'},
        {'name': 'game-1.2-linux.tar.gz', 'browser_download_url': 'https://github.com/o/r/releases/download/v1.2/game-1.2-linux.tar.gz', 'size': 7},
      ]
    });
    final t = _Json();
    var clock = 0;
    for (var i = 0; i < n ~/ 40; i++) {
      t.body = i % 5 == 0 ? randomText(r, '{}[]":,0123456789abc', 200) : mutateText(r, good);
      clock += 400000; // past the 5 minute memory of the resolver
      final res = ReleaseResolver(t, MemLibFs(), '/cache', nowMs: () => clock);
      final sw = Stopwatch()..start();
      try {
        final a = await res.resolve('github:o/r/${randomText(r, 'game-*.zip12w', 30)}');
        expect(a.url.startsWith('https://'), isTrue);
        expect(RegExp(r'^[A-Za-z0-9._\-+]+$').hasMatch(a.name), isTrue);
      } on DownloadRefused {
        // declared
      } on FormatException {
        // the bounded JSON reader's refusal
      }
      try {
        for (final a in await res.listAssets('https://github.com/o/r/releases/tag/${randomText(r, 'v1.%2e/zZ\\', 12)}')) {
          expect(a.size >= 0 && a.size <= maxDownloadBytes, isTrue);
        }
      } on DownloadRefused {
        // declared
      } on FormatException {
        // the bounded JSON reader's refusal
      }
      expect(sw.elapsedMilliseconds, lessThan(maxMs * 4));
    }
    // the name match against a pattern of the same meaning, on small alphabets where a pattern is cheap
    for (var i = 0; i < n; i++) {
      final p = randomText(r, 'ab*.', 8), name = randomText(r, 'ab.!', 10);
      final rx = RegExp('^${RegExp.escape(p).replaceAll(r'\*', '[A-Za-z0-9._\\-+]*')}\$');
      expect(assetNameMatches(p, name), rx.hasMatch(name), reason: '$p on $name');
    }
    timed('long name', () => assetNameMatches(List.filled(60, 'a*').join(), 'a' * 255));
  }, timeout: const Timeout(Duration(minutes: 20)));

  test('packed Source answers, numbers of rules, records and the cleaner above U+FFFF against garbage (02 rules 27a, 84; 16 X10a)', () {
    final r = Random(74);
    final seedList = seeds();
    for (var i = 0; i < n; i++) {
      final parts = <Uint8List>[];
      for (var k = 0; k < 1 + r.nextInt(4); k++) {
        final len = 10 + r.nextInt(40);
        final b = Uint8List.fromList(List.generate(len, (_) => r.nextInt(256)));
        b.setRange(0, 4, const [0xFE, 0xFF, 0xFF, 0xFF]);
        if (r.nextBool()) b[7] = 0x80 | b[7];
        if (r.nextBool()) b[8] = 1 + r.nextInt(3);
        if (r.nextBool()) b[9] = r.nextInt(3);
        if (r.nextInt(3) == 0 && len > 23) b.setRange(20, 23, const [0x42, 0x5A, 0x68]);
        if (r.nextInt(3) == 0 && len > 21) b.setRange(18, 21, const [0x42, 0x5A, 0x68]);
        parts.add(b);
      }
      timed('reassemble', () {
        try {
          reassemble(parts);
        } on PacketError {
          // declared
        }
      });
      final s = randomText(r, '0123456789.+-eE x', 30);
      final d = tryDouble(s);
      if (d != null) expect(double.tryParse(s.trim()), isNotNull, reason: s);
      final units = [for (var k = 0; k < r.nextInt(24); k++) const [0x41, 0x20, 0xD800, 0xDB40, 0xDBFF, 0xDC00, 0xDC41, 0xDFFF, 0x202E, 0xD83D, 0xDE00, 0xDB80, 0xFFFE, 0x1][r.nextInt(14)]];
      final text = String.fromCharCodes(units);
      final c = TextSafe.clean(text, 1 + r.nextInt(40));
      for (final rune in c.runes) {
        expect(rune >= 0xD800 && rune <= 0xDFFF, isFalse, reason: 'no lone surrogate: $units');
        expect(rune >= 0xE0000 && rune <= 0xE00FF || rune >= 0xF0000 || rune == 0x202E, isFalse, reason: '$units');
      }
      final rec = ServerRecord(name: text, game: text, players: r.nextInt(1 << 31) - (1 << 30), max: r.nextInt(1 << 31), map: text, pingMs: 1, host: '1.2.3.4', port: r.nextInt(1 << 31) - (1 << 30), queryPort: r.nextInt(1 << 20) - 1000)
          .cleaned();
      expect(rec.port >= 0 && rec.port <= 65535 && rec.queryPort >= 0 && rec.queryPort <= 65535, isTrue);
      expect(rec.game.length <= TextLimits.name, isTrue);
    }
    timed('long digits', () => tryDouble('${'7' * 200000}!'));
    expect(seedList, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 20)));

  test('rcon values, map answers, ignored servers and pasted addresses against garbage (12 R3, R39; 05 L17, L36)', () {
    final r = Random(75);
    const alpha = 'ab\\n"\' ;\t\u0000.-_bspmad0123456789:\n';
    for (var i = 0; i < n; i++) {
      final v = randomText(r, alpha, 40);
      final cmd = rconFill('kick "<PLAYERNAME>" <ARG> <BAN> <PLAYERSLOT> <BANTIME>', name: v, arg: randomText(r, alpha, 20), ban: v, slot: v, time: v);
      expect(cmd.contains(r'\n'), isFalse, reason: '${v.codeUnits}');
      expect(cmd.codeUnits.any((c) => c < 32), isFalse);
      expect('"'.allMatches(cmd).length, 2, reason: 'only the quotes of the template');
      rconBytes(v).forEach((b) => expect(b <= 0xFF, isTrue));
    }
    for (var i = 0; i < n ~/ 200; i++) {
      final unit = ['a', 'a.', '.bsp', '\n', ' ', 'Map:1 \'', '1: "', 'x.map ', '.bsp.bz2', '-'][r.nextInt(10)];
      final big = (unit * (50000 ~/ unit.length)) + randomText(r, alpha, 50);
      timed('parseRconMaps', () => parseRconMaps(big));
      timed('parseRconMapFiles', () => parseRconMapFiles(big));
      timed('bf2MapIndex', () => bf2MapIndex(big, 'x'));
      timed('parseRconPlayers', () => parseRconPlayers(big));
      timed('parseRconBans', () => parseRconBans(big, r.nextBool() ? 'ID' : 'IP'));
      final c = RconConsole()..add(big);
      expect(c.lines.every((l) => l.length <= 2000 && !l.codeUnits.any((u) => u < 32)), isTrue);
    }
    for (var i = 0; i < n ~/ 20; i++) {
      final text = randomText(r, 'ab1.2:3-\n\r ,;[]/x', 300);
      timed('IgnoredServers', () => IgnoredServers.fromText(text));
      timed('parseAddresses', () {
        for (final a in parseAddresses(text).$1) {
          expect(a.$2 >= 1 && a.$2 <= 65535, isTrue);
          expect(RegExp(r'^[A-Za-z0-9.\-]{1,100}$').hasMatch(a.$1), isTrue, reason: a.$1);
        }
      });
    }
  }, timeout: const Timeout(Duration(minutes: 20)));

  test('game detection and the LAN search against senders of garbage (02 rule 80, 09 N51)', () async {
    final r = Random(76);
    final seedList = seeds();
    final rounds = n ~/ 400 < 10 ? 10 : n ~/ 400;
    final lanGames = [for (final g in cat.games) if (g.lanPorts.isNotEmpty) g];
    for (var i = 0; i < rounds; i++) {
      final c = FakeClock();
      final net = FakeNetwork(c);
      final env = QueryEnv(catalog: cat, net: net, clock: c);
      final replies = [for (var k = 0; k < 1 + r.nextInt(6); k++) mutate(r, seedList)];
      for (final p in [27015, 27016, 27025, 27960, 7778, 7787]) {
        net.udpServer('203.0.113.9', p).onPrefix(const [], replies);
        net.udpServer('192.168.1.30', p).onPrefix(const [], replies);
      }
      final det = Detector(Queries(env));
      final one = await c.run(() => det.detect('203.0.113.9', 27015));
      if (one != null) {
        expect(one.game.length <= TextLimits.name && one.port >= 0 && one.port <= 65535, isTrue);
      }
      for (final (rec, fam) in await c.run(() => det.detectAll('203.0.113.9', 27015))) {
        expect(fam, isNotEmpty);
        expect(rec.game.length <= TextLimits.name && rec.name.length <= TextLimits.name, isTrue);
      }
      final some = [for (var k = 0; k < 6; k++) lanGames[r.nextInt(lanGames.length)]];
      final rows = await c.run(() => LanSearch(env, _Lan(net)).search(some));
      expect(rows.length <= LanRows.maxRows, isTrue);
      for (final row in rows) {
        expect(row.name.length <= TextLimits.name && row.port >= 0 && row.port <= 65535, isTrue);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 30)));
}
