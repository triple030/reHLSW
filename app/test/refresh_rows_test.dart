// 05 L31: "Refresh N servers" of the row menu: one list pass per game, the answers kept, a silent server marked.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

class _HeldRequeryNet extends FakeNet {
  Completer<List<ServerRecord>>? requeryHold;
  bool Function()? lastCancelled;
  bool throwOnRequery = false;

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    bool Function()? cancelled,
  }) async {
    lastCancelled = cancelled;
    if (throwOnRequery) {
      throw StateError('network down');
    }
    final h = requeryHold;
    if (h != null) {
      return h.future;
    }
    return const <ServerRecord>[];
  }
}

void main() {
  test('05 L31: Refresh of selected rows asks them once per game, keeps answers, marks the silent one', () async {
    final net = q3Net();
    final m = model(net: net);
    m.chooseGame(q3);
    await pumpEventQueue();
    final rows = m.view.take(3).toList();
    expect(rows.map((r) => r.rec.name), everyElement(isNot(endsWith(' new'))));
    // the third server stops answering
    net.answers.remove('${rows[2].rec.host}:${rows[2].rec.port}');
    final before = net.requeries;
    await m.refreshRows(rows);
    expect(net.requeries - before, 1, reason: 'one list pass for the one game');
    expect(rows[0].rec.name, endsWith(' new'));
    expect(rows[1].rec.name, endsWith(' new'));
    expect(rows[0].rec.players, 7);
    expect(rows[2].online, isFalse, reason: 'no answer: the row goes silent');
    m.dispose();
  });

  test('refreshRows cancels cleanly on stopAllRefreshes and catches net.requery errors', () async {
    final net = _HeldRequeryNet()..requeryHold = Completer<List<ServerRecord>>();
    final m = model(net: net);
    addTearDown(m.dispose);
    final row = ListRow(rec('Alpha', '198.51.100.1', 27960, players: 2), query: const Endpoint('198.51.100.1', 27960));
    final rows = <ListRow>[row];

    final inflight = m.refreshRows(rows);
    expect(net.lastCancelled, isNotNull);
    expect(net.lastCancelled!(), isFalse);

    m.stopAllRefreshes();
    expect(net.lastCancelled!(), isTrue);

    net.requeryHold!.complete([rec('Alpha updated', '198.51.100.1', 27960, players: 9)]);
    await inflight;
    expect(row.rec.name, 'Alpha', reason: 'cancelled refresh must not mutate rows');

    net
      ..requeryHold = null
      ..throwOnRequery = true;
    await expectLater(m.refreshRows(rows), completes);
    expect(row.rec.name, 'Alpha');
  });
}
