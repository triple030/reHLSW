// 05 L26: the rows of Lists and History belong to their entry, and take only the newest answer of their server.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

const String _q3 = 'Quake 3 Arena';
const String _ut = 'Unreal Tournament';
const String _host = '198.51.100.1';

void main() {
  test('the same address in two lists and in History has a row of its own in each', () {
    final m = model();
    addTearDown(m.dispose);
    m.lists
      ..add('Favorites', [ListEntry(game: _q3, host: _host, port: 7777, title: 'Arena')])
      ..create('Other')
      ..add('Other', [ListEntry(game: _ut, host: _host, port: 7777, qport: 7778, title: 'Deck')]);
    m.history.record(_q3, _host, 7777, 7779, 'Joined');
    m.setTab(ServersTab.lists);
    final a = m.view.single;
    expect((a.rec.game, a.rec.queryPort, a.title, a.query.port), (_q3, 0, 'Arena', 7777));
    m.useList('Other');
    final b = m.view.single;
    expect((b.rec.game, b.rec.queryPort, b.title, b.query.port), (_ut, 7778, 'Deck', 7778));
    m.setTab(ServersTab.history);
    final c = m.view.single;
    expect((c.rec.game, c.rec.queryPort, c.title, c.query.port), (_q3, 7779, 'Joined', 7779));
    expect({identical(a, b), identical(a, c), identical(b, c)}, {false});
  });

  test('an entry added again with another query port does not show the old row', () {
    final m = model();
    addTearDown(m.dispose);
    m.setTab(ServersTab.lists);
    m.paste('$_host:7777:7778');
    expect(m.view.single.query.port, 7778);
    m.removeFromList([m.view.single]);
    m.paste('$_host:7777:7790');
    expect(m.view.single.query.port, 7790);
  });

  test('an entry that takes the game of its answer keeps its row; a renamed list keeps its answers', () async {
    final m = model(net: FakeNet(answers: {'$_host:27960': rec('Arena', _host, 27960)}));
    addTearDown(m.dispose);
    m.lists.add('Favorites', [ListEntry(host: _host, port: 27960)]);
    m.setTab(ServersTab.lists);
    await pumpEventQueue();
    expect(m.lists.entries('Favorites').single.game, _q3);
    final row = m.view.single;
    expect((row.asked, row.rec.name, row.title), (true, 'Arena', 'Arena'));
    expect(m.renameList('favorites', 'Mine'), isTrue);
    expect(identical(m.view.single, row), isTrue);
  });

  test('a server joined again under a new name shows it on History before it is asked', () {
    final m = model();
    addTearDown(m.dispose);
    m.history.record(_q3, _host, 27960, 0, 'Old name');
    expect(m.recentRow(0)!.row.name, 'Old name');
    m.history.record(_q3, _host, 27960, 0, 'New name');
    final r = m.recentRow(0)!;
    expect((r.title, r.row.title, r.row.name), ('New name', 'New name', 'New name'));
  });

  test('a late timeout of an earlier query leaves the newer answer', () async {
    final net = FakeNet(answers: {'$_host:27960': rec('Arena', _host, 27960, players: 9)});
    final m = model(net: net);
    addTearDown(m.dispose);
    m.lists.add('Favorites', [ListEntry(game: _q3, host: _host, port: 27960, title: 'Arena')]);
    net.probeHold = Completer<void>();
    m.setTab(ServersTab.lists);
    await pumpEventQueue();
    expect(net.probed, ['$_host:27960']);
    final row = m.view.single;
    await m.refreshRows([row]);
    expect((row.online, row.rec.players), (true, 9));
    // the first query ends without an answer
    net.answers.clear();
    net.probeHold!.complete();
    await pumpEventQueue();
    expect(m.scanning, isFalse);
    expect((row.online, row.rec.players), (true, 9));
    // a newer query without an answer counts
    await m.refreshAll();
    expect(row.online, isFalse);
  });

  test('Refresh all and Quick refresh ask every entry, the refresh by itself 400 at a time', () async {
    const count = refreshEntriesMax + 50;
    final net = FakeNet();
    var clock = DateTime(2026, 12, 24, 12);
    final m = model(net: net, now: () => clock);
    addTearDown(m.dispose);
    m.lists.add('Favorites', [for (var i = 0; i < count; i++) ListEntry(game: _q3, host: '10.0.${i ~/ 256}.${i % 256}', port: 27960)]);
    m.setTab(ServersTab.lists);
    await pumpEventQueue(times: 200);
    expect(m.scanning, isFalse);
    expect(net.probed.toSet().length, refreshEntriesMax);
    net.probed.clear();
    await m.refreshEntries();
    expect(net.probed.length, 50, reason: 'the next check asks the rest');
    net.probed.clear();
    await m.refreshAll();
    expect(net.probed.toSet().length, count);
    net.probed.clear();
    await m.quickRefresh();
    expect(net.probed.toSet().length, count);
    clock = clock.add(const Duration(hours: 1));
    net.probed.clear();
    await m.refreshEntries();
    expect(net.probed.length, refreshEntriesMax);
  });
}
