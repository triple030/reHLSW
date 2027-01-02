@Tags(<String>['slow'])
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

class _BenchNet extends FakeNet {
  _BenchNet(this.rows) : super(internet: {'Quake 3 Arena': rows});
  final List<ServerRecord> rows;
  ListSink? listed;
  RowSink? found;
  final Completer<void> started = Completer<void>();
  final Completer<void> done = Completer<void>();

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    bool dropFakes = true,
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    this.listed = listed;
    this.found = found;
    started.complete();
    await done.future;
    return InternetResult(rows);
  }
}

List<ServerRecord> _makeRows(int n) {
  final rnd = Random(7);
  const modes = ['FFA', 'CTF', 'Duel', 'Instagib'];
  const versions = ['1.32c', '1.32e', 'ioq3 1.36', ''];
  return <ServerRecord>[
    for (var i = 0; i < n; i++)
      ServerRecord(
        name: '^${1 + i % 7}Server ${i + 1} ${modes[i % 4]}',
        game: 'Quake 3 Arena',
        players: rnd.nextInt(17),
        max: 16,
        map: 'q3dm${1 + i % 19}',
        pingMs: 10 + rnd.nextInt(250),
        host: '10.${i ~/ 65000}.${(i ~/ 250) % 256}.${1 + i % 250}',
        port: 27960,
        mode: modes[i % 4],
        version: versions[i % 4],
      ),
  ];
}

void main() {
  test('10k server model benchmark', () async {
    const n = 10000;
    final rows = _makeRows(n);
    final net = _BenchNet(rows);
    final m = ServersModel(
      catalog: catalog,
      net: net,
      settings: plat.Settings(),
      fs: plat.MemFs(),
      userDir: '/user',
    );
    for (var i = 0; i < 50; i++) {
      m.lists.add('Favorites', <ListEntry>[
        ListEntry(game: 'Quake 3 Arena', host: '198.51.100.${i + 1}', port: 27960, title: 'Fav $i'),
      ]);
    }
    m.setTab(ServersTab.internet);
    m.chooseGame('Quake 3 Arena');
    await net.started.future;

    ServersModel.flushMicros = <int>[];
    ServersModel.endMicros = <String, int>{};
    addTearDown(() {
      ServersModel.flushMicros = null;
      ServersModel.endMicros = null;
      m.dispose();
    });

    final d = catalog.byName('Quake 3 Arena')!;
    net.listed!(pendingRows(d, [for (final f in rows) Endpoint(f.host, f.port)]));
    await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 40));

    // Stream 10,000 answers in 25 flushes of 400 rows each.
    for (var offset = 0; offset < n; offset += 400) {
      for (var k = offset; k < offset + 400 && k < n; k++) {
        net.found!(rows[k]);
      }
      await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 20));
    }

    final flushUs = List<int>.of(ServersModel.flushMicros!);
    net.done.complete();
    while (m.scanning) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final endUs = Map<String, int>.of(ServersModel.endMicros!);

    // Sorts across all 9 columns (asc + desc).
    final sortDetails = <String>[];
    final sortSw = Stopwatch()..start();
    for (final c in sortColumns) {
      final cSw = Stopwatch()..start();
      m.sortBy(c);
      m.view;
      m.counts;
      final t1 = cSw.elapsedMicroseconds;
      cSw.reset();
      m.sortBy(c);
      m.view;
      m.counts;
      final t2 = cSw.elapsedMicroseconds;
      sortDetails.add('$c:${(t1 / 1000).toStringAsFixed(1)}/${(t2 / 1000).toStringAsFixed(1)}ms');
    }
    sortSw.stop();
    // Verify sortOnly/flipOnly match a forced full rebuild on key columns.
    for (final c in const ['latency', 'players', 'mode', '#']) {
      m.sortBy(c);
      m.view;
      m.sortBy(c);
      final flipped = List<ListRow>.of(m.view);
      m.rowsTouched();
      final full = m.view;
      expect(flipped.length, full.length, reason: '$c desc length');
      for (var i = 0; i < full.length; i++) {
        expect(identical(flipped[i], full[i]), isTrue, reason: '$c desc row $i');
      }
    }
    // Reset to latency ascending like --perf=list before filter benchmark.
    m.sortBy('latency');
    if (!m.sortAsc) m.sortBy('latency');
    m.view;
    // ignore: avoid_print
    print('BENCH_SORT_DETAIL: ${sortDetails.join(' ')}');

    // Measure judgeRows warm (2nd call) to separate JIT warmup from steady-state cost.
    final gList = m.internetList!;
    final jSw = Stopwatch()..start();
    judgeRows(gList.rows, 'Quake 3 Arena', m.mirrors, bans: m.net.bans);
    jSw.stop();
    // ignore: avoid_print
    print('BENCH_JUDGE_WARM: ${(jSw.elapsedMicroseconds / 1000).toStringAsFixed(2)}ms');

    // Filters sequence mirroring --perf=list.
    final filterSw = Stopwatch()..start();
    for (final s in const ['S', 'Se', 'Ser', 'Server 1', 'Server 12', 'Server 123', 'Server 12', 'Server 1', '']) {
      m.setFilters(name: s);
      m.view;
      m.counts;
    }
    m.setFilters(minPlayers: 1);
    m.view;
    m.counts;
    m.setFilters(clearMinPlayers: true);
    m.view;
    m.counts;
    m.setFilters(map: 'q3dm1');
    m.view;
    m.counts;
    m.setFilters(map: '');
    m.view;
    m.counts;
    filterSw.stop();

    // Dropdown choices and sidebar queries (50 rebuilds).
    final uiMetaSw = Stopwatch()..start();
    for (var i = 0; i < 50; i++) {
      m.countOf('Quake 3 Arena');
      m.modsOf('Quake 3 Arena');
      m.boxChoices;
    }
    m.versions;
    m.modes;
    uiMetaSw.stop();

    // Per-row hot calls simulating 600 scroll frames x 40 visible rows = 24,000 row checks.
    final view = m.view;
    final rowSw = Stopwatch()..start();
    var hits = 0;
    for (var frame = 0; frame < 600; frame++) {
      final start = (frame * 15) % (view.length - 40);
      for (var j = 0; j < 40; j++) {
        final r = view[start + j];
        if (m.inAnyList(r)) hits++;
        if (m.iconOfRow(r).isNotEmpty) hits++;
        if (m.gameCellOf(r).isNotEmpty) hits++;
      }
    }
    rowSw.stop();

    final applyTotal = [for (var i = 0; i < flushUs.length; i += 2) flushUs[i]].fold<int>(0, (a, b) => a + b);
    final viewTotal = [for (var i = 1; i < flushUs.length; i += 2) flushUs[i]].fold<int>(0, (a, b) => a + b);
    final maxFlush = flushUs.isEmpty ? 0 : flushUs.reduce(max);

    // ignore: avoid_print
    print('BENCH_10K: stream_apply=${(applyTotal / 1000).toStringAsFixed(2)}ms '
        'stream_view=${(viewTotal / 1000).toStringAsFixed(2)}ms '
        'stream_max_step=${(maxFlush / 1000).toStringAsFixed(2)}ms');
    // ignore: avoid_print
    print('BENCH_10K: scan_end=${[for (final e in endUs.entries) '${e.key}:${(e.value / 1000).toStringAsFixed(2)}ms'].join(' ')}');
    // ignore: avoid_print
    print('BENCH_10K: sort_18x=${(sortSw.elapsedMicroseconds / 1000).toStringAsFixed(2)}ms '
        'filter_13x=${(filterSw.elapsedMicroseconds / 1000).toStringAsFixed(2)}ms '
        'ui_meta_50x=${(uiMetaSw.elapsedMicroseconds / 1000).toStringAsFixed(2)}ms '
        'row_hot_24k=${(rowSw.elapsedMicroseconds / 1000).toStringAsFixed(2)}ms '
        'hits=$hits');

    expect(view.length, n);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('ListRow precomputed ServerRow numbers match string-parsed ServerRow', () {
    final rng = Random(99);
    for (var i = 0; i < 2000; i++) {
      final rec = ServerRecord(
        name: 'S$i',
        game: 'Quake 3 Arena',
        players: rng.nextInt(40),
        max: rng.nextInt(40),
        bots: rng.nextInt(40),
        botsByServer: rng.nextBool(),
        appId: rng.nextBool() ? 10 : 0,
        map: 'q3dm1',
        pingMs: rng.nextInt(5) == 0 ? 0 : 1 + rng.nextInt(500),
        host: '10.0.0.${1 + i % 250}',
        port: 27960,
      );
      for (final asked in const [true, false]) {
        final lr = ListRow(rec, query: Endpoint(rec.host, rec.port), asked: asked);
        final fast = lr.row;
        final parsed = ServerRow(
          name: fast.name,
          game: fast.game,
          players: fast.players,
          latency: fast.latency,
          online: fast.online,
          botsByServer: fast.botsByServer,
          bots: fast.bots,
        );
        expect(fast.slots, parsed.slots, reason: 'rec=$rec asked=$asked');
        expect(fast.humans, parsed.humans, reason: 'rec=$rec asked=$asked');
        expect(fast.ping, parsed.ping, reason: 'rec=$rec asked=$asked');
        expect(fast.full, parsed.full, reason: 'rec=$rec asked=$asked');
      }
    }
  });

  test('cached list key membership stays coherent across direct NamedLists mutations', () {
    final m = ServersModel(
      catalog: catalog,
      net: FakeNet(),
      settings: plat.Settings(),
      fs: plat.MemFs(),
      userDir: '/user',
    );
    addTearDown(m.dispose);
    final row = ListRow(
      rec('Test', '198.51.100.55', 27960),
      query: const Endpoint('198.51.100.55', 27960),
    );
    expect(m.inAnyList(row), isFalse);
    expect(m.isFavorite(row), isFalse);
    m.lists.add('Favorites', <ListEntry>[
      ListEntry(game: 'Quake 3 Arena', host: '198.51.100.55', port: 27960, title: 'Test'),
    ]);
    expect(m.inAnyList(row), isTrue);
    expect(m.isFavorite(row), isTrue);
    m.lists.remove('Favorites', <String>[serverId('198.51.100.55', 27960)]);
    expect(m.inAnyList(row), isFalse);
    expect(m.isFavorite(row), isFalse);
  });
}
