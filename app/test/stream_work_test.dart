// 05 L0 (185 of 788 frames of a CS2 scan were slow): a stream flush costs work by the rows it changed,
// not by the whole list: no whole sort, no address index made again, no version or mode choices per flush. The view after
// each flush is the very list a whole build gives, for every sort column, both ways, with filters.
@Tags(<String>['slow'])
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

/// A scan the test drives: the list first, then batches of answers, each when the test says.
class _StepNet extends FakeNet {
  _StepNet(this.rows) : super(internet: {'Quake 3 Arena': rows});
  final List<ServerRecord> rows;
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
      bool Function(String host)? probeHost,
      bool Function()? cancelled}) async {
    this.listed = listed;
    this.found = found;
    started.complete();
    await done.future;
    return InternetResult(rows);
  }
}

List<ServerRecord> made(int n, int seed) {
  final r = Random(seed);
  const names = ['^1Red Rail', 'alpha', 'Beta Base', 'gamma', '[EU] Duel', 'zeta', 'Omega CTF', '\u00C4rger', 'delta'];
  return [
    for (var i = 0; i < n; i++)
      rec('${names[r.nextInt(names.length)]} ${r.nextInt(50)}', '10.${i ~/ 60000}.${(i ~/ 250) % 240}.${1 + i % 250}', 27960 + r.nextInt(3),
          players: r.nextInt(18), max: 16, ping: r.nextInt(5) == 0 ? 0 : 5 + r.nextInt(300), map: 'q3dm${r.nextInt(19)}', mode: ['FFA', 'CTF', 'Duel'][r.nextInt(3)],
          password: r.nextInt(7) == 0, version: ['1.32c', '1.32e', 'ioq3 1.36', ''][r.nextInt(4)]),
  ];
}

ServersModel _streamModel(_StepNet net) => ServersModel(
      catalog: catalog,
      net: net,
      settings: plat.Settings()..setBool('srv.hideDead', false),
      fs: plat.MemFs(),
      userDir: '/user',
    );

Future<void> flush({bool large = false}) =>
    Future<void>.delayed((large ? ServersModel.streamFlushLargeEvery : ServersModel.streamFlushEvery) + const Duration(milliseconds: 60));

void main() {
  const columns = ['name', 'latency', 'players', 'map', 'mode', 'version', 'ip', 'game'];
  for (final column in columns) {
    for (final asc in [true, false]) {
      test('view after every flush is the whole build: $column ${asc ? 'up' : 'down'}', () async {
        final rows = made(1200, column.hashCode ^ (asc ? 1 : 2));
        final net = _StepNet(rows);
        final m = _streamModel(net)..setTab(ServersTab.internet);
        if (m.sortColumn != column || m.sortAsc != asc) {
          m.sortBy(column);
          if (m.sortAsc != asc) m.sortBy(column);
        }
        if (column == 'map') m.setFilters(minPlayers: 1);
        if (column == 'mode') m.setFilters(name: 'a', latency: 200);
        m.chooseGame('Quake 3 Arena');
        await net.started.future;
        final d = catalog.byName('Quake 3 Arena')!;
        net.listed!(pendingRows(d, [for (final f in rows) Endpoint(f.host, f.port)]));
        await flush();
        final r = Random(3);
        final order = List.generate(rows.length, (i) => i)..shuffle(r);
        var at = 0;
        for (var step = 0; step < 12; step++) {
          // a few rows answer (often twice: a better ping), now and then a row no master listed
          for (var k = 0; k < 40 && at < order.length; k++) {
            final f = rows[order[at++]];
            net.found!(f);
            if (k % 7 == 0) net.found!(f.copyWith(pingMs: f.pingMs ~/ 2 + 1, players: (f.players + 1) % 17));
          }
          net.found!(rec('late $step', '10.200.0.${step + 1}', 27960, ping: 30 + step));
          await flush();
          final merged = List.of(m.view);
          m.rowsTouched();
          final whole = m.view;
          expect(merged.length, whole.length, reason: 'step $step');
          for (var i = 0; i < whole.length; i++) {
            expect(identical(merged[i], whole[i]), isTrue, reason: 'step $step row $i: ${merged[i].rec.name} / ${whole[i].rec.name}');
          }
          expect(m.counts.$1, whole.length);
        }
        expect(m.view, isNotEmpty);
        net.done.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(m.scanning, isFalse);
      });
    }
  }

  test('work per flush follows the rows it changed, not the 30,000 of the list', () async {
    final rows = made(30000, 30);
    final net = _StepNet(rows);
    final m = _streamModel(net)..setTab(ServersTab.internet);
    m.chooseGame('Quake 3 Arena');
    await net.started.future;
    net.listed!(pendingRows(catalog.byName('Quake 3 Arena')!, [for (final f in rows) Endpoint(f.host, f.port)]));
    await flush();
    expect(m.view.length, 30000);
    var at = 0;
    final per = <int>[];
    for (var step = 0; step < 10; step++) {
      final w0 = ServersModel.viewWork;
      for (var k = 0; k < 400; k++) {
        net.found!(rows[at++]);
      }
      await flush(large: true);
      m.view;
      m.counts;
      per.add(ServersModel.viewWork - w0);
    }
    // 400 answers a flush: filter and keys of those rows, about 16 comparisons each; a whole build is over 60,000
    // ignore: avoid_print
    print('work per flush of 400 answers on 30,000 rows: $per');
    expect(per.every((w) => w < 400 * 24), isTrue, reason: '$per');
    net.done.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
