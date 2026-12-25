// 05 L19e: Undo remove follows its list over a rename and a delete.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ListEntry, maxListEntries, serverId;

import 'lists_test.dart' show listNet;
import 'support.dart';

ServersModel two() {
  final m = model(net: listNet());
  m.paste('198.51.100.10:27960 198.51.100.40:27015');
  m.setTab(ServersTab.lists);
  return m;
}

void main() {
  test('05 L19e: after a rename the entries return to the list under its new name', () {
    final m = two();
    m.removeFromList([m.view.first]);
    expect(m.renameList('Favorites', 'Fav2'), isTrue);
    expect(m.canUndoRemove, isTrue);
    expect(m.undoRemove(), isTrue);
    expect(m.lists.names, ['Fav2']);
    expect(m.lists.entries('Fav2').length, 2);
  });

  test('05 L19e: after the list was deleted there is nothing to undo and no list comes back', () {
    final m = two();
    final other = m.newList()!;
    m.useList('Favorites');
    m.removeFromList([m.view.first]);
    m.useList(other);
    expect(m.deleteList('Favorites'), isTrue);
    expect(m.canUndoRemove, isFalse);
    expect(m.undoRemove(), isFalse);
    expect(m.lists.names, [other]);
  });

  test('05 L19: an undo that would pass the most entries is refused, drops nothing and can be done later', () {
    final m = model(net: listNet());
    addTearDown(m.dispose);
    ListEntry at(int i) => ListEntry(game: 'Quake 3 Arena', host: '10.0.${i ~/ 256}.${i % 256}', port: 27960);
    m.lists.add('Favorites', [for (var i = 0; i < maxListEntries; i++) at(i)]);
    m.setTab(ServersTab.lists);
    m.removeFromList([m.view.first]);
    expect(m.lists.add('Favorites', [at(maxListEntries)]), 1);
    final hosts = [for (final e in m.lists.entries('Favorites')) e.host];
    expect(m.undoRemove(), isFalse);
    expect([for (final e in m.lists.entries('Favorites')) e.host], hosts);
    expect(m.note, ServersModel.listsFull);
    expect(m.canUndoRemove, isTrue);
    m.lists.remove('Favorites', [serverId(at(maxListEntries).host, 27960)]);
    expect(m.undoRemove(), isTrue);
    expect(m.lists.entries('Favorites').first.host, at(0).host);
    expect(m.lists.entries('Favorites').length, maxListEntries);
    expect(m.canUndoRemove, isFalse);
  });

  test('05 L19: an entry added again before the undo is there once', () {
    final m = two();
    addTearDown(m.dispose);
    m.removeFromList(m.view.toList());
    m.paste('198.51.100.40:27015');
    expect(m.undoRemove(), isTrue);
    expect([for (final e in m.lists.entries('Favorites')) e.host], ['198.51.100.10', '198.51.100.40']);
  });

  test('replaceFavoritesWith prunes stale entry rows and drops empty buckets', () {
    final m = two();
    addTearDown(m.dispose);
    expect(m.view.length, 2);
    expect(m.entryRowCountOf('Favorites'), 2);
    final keep = m.lists.entries('Favorites').first.copy();
    expect(m.createList('Small'), isTrue);
    expect(m.lists.add('Small', [keep]), 1);
    expect(m.createList('Empty'), isTrue);

    expect(m.replaceFavoritesWith('Small'), 1);
    expect(m.entryRowCountOf('Favorites'), 1);

    expect(m.replaceFavoritesWith('Empty'), 0);
    expect(m.entryRowCountOf('Favorites'), 0);
  });

  test('resetSessionState clears undo stacks, cached rows, and history cache', () {
    final m = two();
    addTearDown(m.dispose);
    expect(m.view.length, 2);
    m.removeFromList([m.view.first]);
    expect(m.canUndoRemove, isTrue);

    m.history.record('Quake 3 Arena', '198.51.100.10', 27960, 0, 'Arena');
    m.setTab(ServersTab.history);
    expect(m.view.length, 1);
    expect(m.lastConnectedOf(m.view.first), isNotEmpty);
    m.removeFromHistory([m.view.first]);
    expect(m.canUndoHistoryRemove, isTrue);
    expect(m.entryRowBucketCount, greaterThan(0));

    m.resetSessionState();
    expect(m.canUndoRemove, isFalse);
    expect(m.canUndoHistoryRemove, isFalse);
    expect(m.entryRowBucketCount, 0);
  });
}
