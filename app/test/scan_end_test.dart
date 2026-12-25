// 05 L27c (a 0.5 s stop at the end of a 30,000 row scan, 156 ms of it the cache file, is what this avoids): the turn that
// ends a scan writes no cache row; the file follows in slices of at most 2000 rows a turn and is byte for byte the whole
// write. Counted in rows, not timed.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

/// A scan the test drives: the list, then every answer, then the end.
class _EndNet extends FakeNet {
  _EndNet(this.rows, {this.result}) : super(internet: {'Quake 3 Arena': rows});
  final List<ServerRecord> rows;
  final List<ServerRecord>? result;
  ListSink? listed;
  RowSink? found;
  final Completer<void> done = Completer<void>();
  final Completer<void> started = Completer<void>();

  @override
  Future<InternetResult> scan(GameDef d,
      {void Function(String)? status,
      ProbeProgress? progress,
      Set<String> off = const {},
      bool dropFakes = true,
      ListSink? listed,
      RowSink? found,
      SourcesSink? sources,
      bool Function()? cancelled}) async {
    this.listed = listed;
    this.found = found;
    started.complete();
    await done.future;
    return InternetResult(result ?? rows);
  }
}

List<ServerRecord> _made(int n, int seed) {
  final r = Random(seed);
  const names = ['^1Red Rail', 'alpha', 'Beta Base', 'gamma', '[EU] Duel', 'zeta', 'Omega CTF', '\u00c4rger', 'delta'];
  return [
    for (var i = 0; i < n; i++)
      rec('${names[r.nextInt(names.length)]} ${r.nextInt(50)}', '10.${i ~/ 60000}.${(i ~/ 250) % 240}.${1 + i % 250}', 27960 + r.nextInt(3),
          players: r.nextInt(18), max: 16, ping: r.nextInt(5) == 0 ? 0 : 5 + r.nextInt(300), map: 'q3dm${r.nextInt(19)}', mode: ['FFA', 'CTF', 'Duel'][r.nextInt(3)],
          password: r.nextInt(7) == 0, version: ['1.32c', '1.32e', 'ioq3 1.36', ''][r.nextInt(4)]),
  ];
}

Future<void> _flush() => Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 60));

Future<(ServersModel, plat.MemFs)> _scan(List<ServerRecord> rows, {List<ServerRecord>? result}) async {
  final net = _EndNet(rows, result: result);
  final fs = plat.MemFs();
  final m = ServersModel(catalog: catalog, net: net, settings: plat.Settings()..setBool('srv.hideDead', false), fs: fs, userDir: '/user')
    ..setTab(ServersTab.internet)
    ..chooseGame('Quake 3 Arena');
  await net.started.future;
  final d = catalog.byName('Quake 3 Arena')!;
  net.listed!(pendingRows(d, [for (final f in rows) Endpoint(f.host, f.port)]));
  await _flush();
  for (final f in rows) {
    net.found!(f);
  }
  await _flush();
  m.view;
  ServersModel.endMicros = <String, int>{};
  net.done.complete();
  while (m.scanning) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return (m, fs);
}

void main() {
  tearDown(() {
    ServersModel.endMicros = null;
    ServersModel.cacheTurns = null;
  });

  test('a 30,000 row scan end: no cache row in its turn, then slices of at most 2000 rows; the file is the whole write', () async {
    ServersModel.cacheTurns = <int>[];
    final rows = _made(30000, 7);
    final (m, fs) = await _scan(rows);
    // the turn that ended the scan encoded nothing: the slices run in later turns
    final t = ServersModel.endMicros!;
    expect(ServersModel.cacheTurns, isNot(contains(30000)));
    while (fs.read('/user/servers.cache.json') == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final turns = ServersModel.cacheTurns!;
    expect(turns.every((n) => n <= ServersModel.cacheSlice), isTrue, reason: '$turns');
    expect(turns.fold<int>(0, (a, b) => a + b), 30000);
    expect(turns.length, 15);
    final g = m.internetList!;
    final whole = JsonUtf8Encoder().convert({
      'Schema': 2,
      'Lists': [
        {'Game': g.game, 'At': g.at!.toUtc().toIso8601String(), 'LeftOut': g.leftOut, 'Rows': [for (final r in g.rows) r.rec.toCacheJson()]},
      ],
    });
    expect(fs.read('/user/servers.cache.json'), whole);
    // ignore: avoid_print
    print('scan end ms: ${[for (final e in t.entries) '${e.key} ${(e.value / 1000).toStringAsFixed(1)}'].join(', ')}');
    m.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('cache bytes in slices equal one whole encode: several lists, hostile texts, empty and one row lists', () {
    final r = Random(11);
    String text() => String.fromCharCodes([for (var i = 0; i < r.nextInt(30); i++) [0x22, 0x5c, 0x0a, 0x01, 0x7f, 0xe4, 0x4e2d, 0xd83d, 0xde00, 0x41 + r.nextInt(26)][r.nextInt(10)]]);
    for (var round = 0; round < 20; round++) {
      final lists = [
        for (var l = 0; l < 1 + r.nextInt(4); l++)
          (text(), DateTime.utc(2026, 12, 2, r.nextInt(24)).toIso8601String(), r.nextInt(9),
              [for (var i = 0; i < r.nextInt(3) * r.nextInt(2500); i++) rec(text(), '10.0.${i ~/ 250}.${1 + i % 250}', 1 + r.nextInt(65535), map: text(), version: text())]),
      ];
      final whole = JsonUtf8Encoder().convert({
        'Schema': 2,
        'Lists': [
          for (final (game, at, left, rows) in lists) {'Game': game, 'At': at, 'LeftOut': left, 'Rows': [for (final x in rows) x.toCacheJson()]},
        ],
      });
      expect(ServersModel.cacheBytes(lists), whole, reason: 'round $round');
    }
  });

  test('a newer save replaces one still running; dispose ends a running one', () async {
    ServersModel.cacheTurns = <int>[];
    final rows = _made(5000, 3);
    final (m, fs) = await _scan(rows);
    m
      ..saveCache()
      ..saveCache();
    m.dispose();
    final whole = fs.read('/user/servers.cache.json');
    expect(whole, isNotNull);
    expect(jsonDecode(utf8.decode(whole!)), isA<Map<String, Object?>>());
    final before = ServersModel.cacheTurns!.length;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ServersModel.cacheTurns!.length, before, reason: 'no slice runs after the save ended');
  });
}
