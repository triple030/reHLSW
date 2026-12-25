// 05 L0, L24: a game switched while its scan runs: no row of the old game in the new list, no "Scanning"
// left behind, the old game's list kept under its own name; a second Refresh all during a scan starts no second scan.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

const q3 = 'Quake 3 Arena', ut = 'Unreal Tournament';

/// Streams each game's scan by hand: the sinks stay with their scan (03 rule 11b).
class _HandNet extends FakeNet {
  _HandNet(Map<String, List<ServerRecord>> rows) : super(internet: rows);
  final Map<String, (ListSink?, RowSink?, ProbeProgress?, Completer<void>)> open = {};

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
    scans++;
    final done = Completer<void>();
    open[d.name] = (listed, found, progress, done);
    await done.future;
    return InternetResult(internet[d.name] ?? const []);
  }
}

void main() {
  test('switching game during a scan', () async {
    final net = FakeNet(internet: {
      q3: [for (var i = 0; i < 30; i++) rec('Q3 $i', '198.51.100.${i + 1}', 27960)],
      ut: [for (var i = 0; i < 12; i++) rec('UT $i', '203.0.113.${i + 1}', 7778, game: ut)],
    })
      ..hold = Completer<void>();
    final m = model(net: net);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);
    expect(m.scanning, isTrue);
    m.chooseGame(ut);
    await Future<void>.delayed(Duration.zero);
    net.hold!.complete();
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(m.game, ut);
    expect(m.view.map((r) => r.rec.name).where((n) => n.startsWith('Q3')), isEmpty);
    expect(m.view.length, 12);
    expect(m.scanning, isFalse);
    expect(m.internetList!.scanning, isFalse);
    // the old game's list stays under its name
    m.chooseGame(q3);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(m.view.length, 30);
    expect(m.view.every((r) => r.rec.name.startsWith('Q3')), isTrue);
    expect(m.scanning, isFalse);
  });

  test('Refresh all while a scan runs asks the source once', () async {
    final net = FakeNet(internet: {
      q3: [for (var i = 0; i < 10; i++) rec('Q3 $i', '198.51.100.${i + 1}', 27960)],
    })
      ..hold = Completer<void>();
    final m = model(net: net);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);
    final scans = net.scans;
    unawaited(m.refreshAll());
    unawaited(m.refreshAll());
    await Future<void>.delayed(Duration.zero);
    expect(net.scans, scans);
    net.hold!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(m.view.length, 10);
    expect(m.scanning, isFalse);
  });

  test('rows of the old game that stream in after a switch stay out of the new list and its count (review 2026-12-02)', () async {
    final q3rows = [for (var i = 0; i < 30; i++) rec('Q3 $i', '198.51.100.${i + 1}', 27960)];
    final utrows = [for (var i = 0; i < 12; i++) rec('UT $i', '203.0.113.${i + 1}', 7778, game: ut)];
    final net = _HandNet({q3: q3rows, ut: utrows});
    final m = model(net: net);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);
    final (qListed, qFound, qProgress, qDone) = net.open[q3]!;
    qListed!(pendingRows(m.catalog.byName(q3)!, [for (final f in q3rows) Endpoint(f.host, f.port)]));
    qFound!(q3rows.first);
    m.chooseGame(ut);
    await Future<void>.delayed(Duration.zero);
    final (uListed, uFound, _, uDone) = net.open[ut]!;
    // the old scan goes on: a second master of Quake 3 lists more, answers come
    for (final f in q3rows.skip(1).take(10)) {
      qFound(f);
    }
    qProgress?.call(30, 11);
    uListed!(pendingRows(m.catalog.byName(ut)!, [for (final f in utrows) Endpoint(f.host, f.port)]));
    for (final f in utrows.take(5)) {
      uFound!(f);
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(m.game, ut);
    expect(m.view.where((r) => r.rec.name.startsWith('Q3') || r.rec.host.startsWith('198.51.100.')), isEmpty);
    expect(m.view.length, 12);
    expect(m.counts.$1, 12);
    expect(m.internetList!.listed, 12);
    qDone.complete();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(m.view.length, 12);
    expect(m.scanning, isTrue);
    uDone.complete();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(m.scanning, isFalse);
    expect(m.view.every((r) => r.rec.name.startsWith('UT')), isTrue);
    m.chooseGame(q3);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(m.view.length, 30);
  });
}
