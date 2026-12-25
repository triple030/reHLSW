// 05 L19, L27a: favorites.json never grows past the size it is read back at; a change without room changes nothing.
import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// 200 characters of three UTF-8 bytes each: six bytes a character in the file.
final String _wide = String.fromCharCode(0x4E16) * 200;

List<ListEntry> _entries(int from, int count, {String title = ''}) => [
  for (var i = from; i < from + count; i++) ListEntry(game: 'Quake 3 Arena', host: '10.${i ~/ 65536}.${i ~/ 256 % 256}.${i % 256}', port: 27960, title: title),
];

int _fileBytes(NamedLists l) => utf8.encode(netJson(l.toJson())).length;

/// Lists filled in steps of 50 wide entries until the next step is refused.
NamedLists _full() {
  final l = NamedLists();
  var i = 0;
  while (l.add('Favorites', _entries(i, 50, title: _wide)) == 50) {
    i += 50;
  }
  while (l.add('Favorites', _entries(i, 1)) == 1) {
    i++;
  }
  return l;
}

void main() {
  test('entries are added up to the limit of the file, which is still read back whole', () {
    final l = _full();
    expect(_fileBytes(l), lessThanOrEqualTo(maxListFile));
    expect(_fileBytes(l), greaterThan(maxListFile - 1000), reason: 'the room is used');
    final text = netJson(l.toJson());
    expect(NamedLists.readable(text), isTrue);
    expect(NamedLists.fromText(text).entries('Favorites').length, l.entries('Favorites').length);
  });

  test('a change without room is refused before anything changes', () {
    final l = _full();
    final before = netJson(l.toJson());
    var refused = 0, changed = 0;
    l
      ..refused = (() => refused++)
      ..changed = (() => changed++);
    expect(l.add('Favorites', _entries(60000, 3, title: _wide)), 0);
    expect(l.add('Missing', _entries(60000, 3, title: _wide)), 0);
    expect(l.createWith('Imported', _entries(60000, 3, title: _wide)), isFalse);
    expect(l.saveCurrentAs('Copy'), isFalse);
    expect(l.duplicate('Favorites'), isNull);
    expect(l.rename('Favorites', String.fromCharCode(0x4E16) * 40), isFalse);
    expect(l.replace('Favorites', [...l.entries('Favorites'), ..._entries(60000, 3, title: _wide)]), isFalse);
    expect(refused, 7);
    expect(changed, 0);
    expect(netJson(l.toJson()), before);
  });

  test('a full file still takes what needs no room: remove, reorder, another open list', () {
    final l = _full();
    expect(l.replace('Favorites', l.entries('Favorites').reversed.toList()), isTrue);
    final first = l.entries('Favorites').first;
    expect(l.remove('Favorites', [serverId(first.host, first.port)]), 1);
    expect(l.create('Party'), isTrue, reason: 'the removed entry left room');
    l.use('Party');
    expect(l.current, 'Party');
    expect(_fileBytes(l), lessThanOrEqualTo(maxListFile));
  });

  test('replacing the open list with another is refused as a whole', () {
    final l = NamedLists()..create('Big');
    var i = 0;
    while (_fileBytes(l) < maxListFile * 0.6) {
      l.add('Big', _entries(i, 50, title: _wide));
      i += 50;
    }
    l.add('Favorites', _entries(60000, 1));
    expect(l.replaceCurrentWith('Big'), -1);
    expect(l.entries('Favorites').single.host, _entries(60000, 1).single.host);
  });

  test('an entry takes the game and title of its server only while there is room', () {
    final l = NamedLists()..add('Favorites', [ListEntry(host: '198.51.100.1', port: 27960)]);
    final e = l.entries('Favorites').single;
    expect(l.fill(e, game: 'Quake 3 Arena', title: 'Arena'), isTrue);
    expect((e.game, e.title), ('Quake 3 Arena', 'Arena'));
    final full = _full();
    final last = full.entries('Favorites').last;
    expect(full.fill(last, game: last.game, title: _wide), isFalse);
    expect(last.title, isEmpty);
  });

  test('replace keeps the order, drops duplicates and refuses more than the most entries', () {
    final l = NamedLists();
    final two = _entries(0, 2);
    expect(l.replace('Favorites', [two[1], two[0], two[1].copy()]), isTrue);
    expect([for (final e in l.entries('Favorites')) e.host], [two[1].host, two[0].host]);
    expect(l.replace('Favorites', _entries(0, maxListEntries + 1)), isFalse);
    expect(l.entries('Favorites').length, 2);
    expect(l.replace('Nothing', two), isFalse);
  });

  test('a name with a suffix keeps the suffix within 40 characters, without half a character', () {
    expect(NamedLists.nameWith('Party', ' 2'), 'Party 2');
    expect(NamedLists.nameWith('z' * 50, ' 12'), '${'z' * 37} 12');
    final smile = String.fromCharCode(0x1F600);
    final cut = NamedLists.nameWith('${'z' * 37}$smile$smile', ' 2');
    expect(cut, '${'z' * 37} 2');
  });
}
