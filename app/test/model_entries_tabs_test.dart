// 05 L26, L2e: Lists and History each have their own refresh state; one tab's refresh never makes the other look busy.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

const String _q3 = 'Quake 3 Arena';

ServersModel _two(FakeNet net) {
  final m = model(net: net);
  m.lists.add(m.lists.current, <ListEntry>[
    ListEntry(game: _q3, host: '198.51.100.1', port: 27960, title: 'Fav A'),
    ListEntry(game: _q3, host: '198.51.100.2', port: 27960, title: 'Fav B'),
  ]);
  m.history.record(_q3, '198.51.100.7', 27960, 0, 'Seen once');
  return m;
}

void main() {
  test('05 L26 a refresh on Lists leaves History idle and refreshable', () async {
    final net = FakeNet(answers: {
      '198.51.100.1:27960': rec('Fav A', '198.51.100.1', 27960, game: _q3),
      '198.51.100.2:27960': rec('Fav B', '198.51.100.2', 27960, game: _q3),
      '198.51.100.7:27960': rec('Seen once', '198.51.100.7', 27960, game: _q3),
    })..probeHold = Completer<void>();
    final m = _two(net);
    addTearDown(m.dispose);
    m.setTab(ServersTab.lists);
    final listsRun = m.refreshEntries(all: true);
    await pumpEventQueue();
    expect(m.scanning, isTrue);
    m.setTab(ServersTab.history);
    await pumpEventQueue();
    expect(net.probed, contains('198.51.100.7:27960'), reason: 'the switch to History starts its own refresh');
    expect(m.scanning, isTrue);
    net.probeHold!.complete();
    await listsRun;
    await pumpEventQueue();
    expect(m.scanning, isFalse);
    m.setTab(ServersTab.lists);
    expect(m.scanning, isFalse);
  });

  test('05 L26 Stop refresh on History does not stop the Lists refresh', () async {
    final net = FakeNet(answers: {
      '198.51.100.1:27960': rec('Fav A', '198.51.100.1', 27960, game: _q3),
      '198.51.100.7:27960': rec('Seen once', '198.51.100.7', 27960, game: _q3),
    })..probeHold = Completer<void>();
    final m = _two(net);
    addTearDown(m.dispose);
    m.setTab(ServersTab.lists);
    final listsRun = m.refreshEntries(all: true);
    await pumpEventQueue();
    m.setTab(ServersTab.history);
    await pumpEventQueue();
    expect(m.scanning, isTrue);
    m.stopRefresh();
    expect(m.scanning, isFalse);
    m.setTab(ServersTab.lists);
    expect(m.scanning, isTrue, reason: 'the Lists refresh still runs');
    net.probeHold!.complete();
    await listsRun;
    expect(m.scanning, isFalse);
  });
}
