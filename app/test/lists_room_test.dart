// 05 L19, L27a: a change the server lists have no room for is refused and said, and favorites.json stays readable.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

/// 200 characters that take six bytes each in the file.
final String _wide = String.fromCharCode(0x4E16) * 200;

ListEntry _at(int i, {String title = '', String game = 'Quake 3 Arena'}) =>
    ListEntry(game: game, host: '10.${i ~/ 65536}.${i ~/ 256 % 256}.${i % 256}', port: 27960, title: title);

/// One favorite, and a list Archive filled until not even a short entry fits.
void _fill(ServersModel m) {
  m.lists
    ..add('Favorites', [_at(0)])
    ..create('Archive');
  var i = 1;
  while (m.lists.add('Archive', [for (var k = 0; k < 50; k++) _at(i + k, title: _wide)]) == 50) {
    i += 50;
  }
  while (m.lists.add('Archive', [_at(i)]) == 1) {
    i++;
  }
}

void main() {
  test('full lists refuse an add, a paste, an import and a copy; the file written is read back whole', () async {
    final fs = plat.MemFs();
    var ran = Duration.zero;
    final m = model(fs: fs, mono: () => ran);
    addTearDown(m.dispose);
    _fill(m);
    m.saveLists();
    ran += const Duration(seconds: 10);
    final count = m.lists.entries('Archive').length;
    void refused(String what) {
      expect(m.note, ServersModel.listsFull, reason: what);
      expect(m.lists.names, ['Archive', 'Favorites'], reason: what);
      expect(m.lists.entries('Favorites').length, 1, reason: what);
      // the notice is over before the next step
      ran += const Duration(seconds: 10);
      expect(m.note, isEmpty);
    }

    expect(await m.addServers('Favorites', '198.51.100.1:27960', game: 'Quake 3 Arena'), ServersModel.listsFull);
    refused('add');
    expect(m.paste('198.51.100.1:27960'), ServersModel.listsFull);
    refused('paste');
    final file = Uint8List.fromList(utf8.encode([for (var i = 0; i < 20; i++) '198.51.100.$i:27960;Quake 3 Arena;$_wide'].join('\n')));
    expect(m.importBytes('party.csv', file), ServersModel.listsFull);
    refused('import');
    expect(m.duplicateList('Archive'), isNull);
    refused('duplicate');
    expect(m.replaceFavoritesWith('Archive'), -1);
    refused('replace');
    m.lists.use('Archive');
    expect(m.saveFavoritesAs('Copy'), isFalse);
    refused('save as');

    final again = model(fs: fs);
    addTearDown(again.dispose);
    expect(again.lists.entries('Archive').length, count);
  });

  test('lists over the size are never written over the file that can be read', () {
    final fs = plat.MemFs();
    final m = model(fs: fs);
    addTearDown(m.dispose);
    m.lists.add('Favorites', [_at(1)]);
    m.saveLists();
    // past the checks of the lists, as a file written by hand can load
    m.lists.entries('Favorites').addAll([for (var i = 2; i < 2000; i++) _at(i, title: _wide)]);
    m.saveLists();
    expect(m.note, ServersModel.listsFull);
    final again = model(fs: fs);
    addTearDown(again.dispose);
    expect(again.lists.entries('Favorites').single.host, _at(1).host);
  });

  test('the answer of a server fills an entry only while there is room', () async {
    final host = _at(1).host;
    final net = FakeNet(answers: {'$host:27960': rec('Arena', host, 27960)});
    final m = model(net: net);
    addTearDown(m.dispose);
    m.lists.add('Favorites', [_at(1, game: '')]);
    var i = 2;
    while (m.lists.add('Favorites', [_at(i, title: _wide)]) == 1) {
      i++;
    }
    while (m.lists.add('Favorites', [ListEntry(host: _at(i).host, port: 1)]) == 1) {
      i++;
    }
    m.setTab(ServersTab.lists);
    await m.refreshAll();
    final e = m.lists.entries('Favorites').first;
    expect(e.host, host);
    expect(m.view.firstWhere((r) => r.rec.host == host).rec.name, 'Arena');
    expect(netJson(m.lists.toJson()).length, lessThanOrEqualTo(maxListFile));
  });

  test('a new list gets a free name of at most 40 characters, the number whole', () {
    final m = model();
    addTearDown(m.dispose);
    final long = 'z' * 45;
    expect(m.newList(long), 'z' * 40);
    expect(m.newList(long), '${'z' * 38} 2');
    expect(m.newList('z' * 40), '${'z' * 38} 3');
    for (var i = 4; i < 10; i++) {
      m.newList(long);
    }
    expect(m.newList(long), '${'z' * 37} 10');
    expect(m.lists.names.every((n) => n.length <= 40), isTrue);
    expect(m.lists.names.length, 11);
    expect(m.importBytes('$long.txt', Uint8List.fromList(utf8.encode('198.51.100.1:27960'))), '1 server imported');
    expect(m.lists.current, '${'z' * 37} 11');
  });
}
