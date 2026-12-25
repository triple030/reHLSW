// 05 L18a: Quick add puts the addresses into the list that was open at Enter, also when the port search takes seconds.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';

import 'support.dart';

void main() {
  test('05 L18a an address typed without a port goes into the list open at Enter, not the one open later', () async {
    final net = FakeNet(answers: {'198.51.100.50:27960': rec('Q3', '198.51.100.50', 27960)})..probeHold = Completer<void>();
    final m = model(net: net);
    addTearDown(m.dispose);
    m.setTab(ServersTab.lists);
    final first = m.lists.current;
    final other = m.newList('Other')!;
    m.useList(first);
    final done = m.quickAddSubmit('198.51.100.50');
    await pumpEventQueue();
    m.useList(other);
    net.probeHold!.complete();
    expect(await done, isTrue);
    expect(m.lists.entries(first).length, 1);
    expect(m.lists.entries(other), isEmpty);
    expect(m.selected, isNull, reason: 'the list open now has no new row to choose');
  });

  test('05 L18a another tab opened during the port search keeps its own chosen row', () async {
    final net = FakeNet(answers: {'198.51.100.50:27960': rec('Q3', '198.51.100.50', 27960)});
    final m = model(net: net);
    addTearDown(m.dispose);
    m.history.record('Quake 3 Arena', '198.51.100.7', 27960, 0, 'Seen once');
    m.setTab(ServersTab.lists);
    net.probeHold = Completer<void>();
    final done = m.quickAddSubmit('198.51.100.50');
    await pumpEventQueue();
    m.setTab(ServersTab.history);
    net.probeHold!.complete();
    expect(await done, isTrue);
    expect(m.lists.entries('Favorites').single.host, '198.51.100.50');
    expect(m.selected, isNull);
  });

  test('05 L18a a list deleted during the port search does not come back', () async {
    final net = FakeNet(answers: {'198.51.100.50:27960': rec('Q3', '198.51.100.50', 27960)})..probeHold = Completer<void>();
    final m = model(net: net);
    addTearDown(m.dispose);
    m.setTab(ServersTab.lists);
    final other = m.newList('Other')!;
    m.useList(other);
    final done = m.quickAddSubmit('198.51.100.50');
    await pumpEventQueue();
    m.deleteList(other);
    net.probeHold!.complete();
    expect(await done, isFalse);
    expect(m.lists.names, ['Favorites']);
    expect(m.lists.entries('Favorites'), isEmpty);
  });
}
