// 05 L21a: favorites of Half-Life and Steam are found on this computer and imported as lists.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';

import 'model_test.dart' show q3Net;
import 'support.dart';

void main() {
  test('Half-Life favsvrs.dat in the library folders and Steam favorites per account are found and imported', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw-fav');
    addTearDown(() => tmp.deleteSync(recursive: true));
    String p(List<String> parts) => [tmp.path, ...parts].join(Platform.pathSeparator);
    Directory(p(['hl'])).createSync();
    File(p(['hl', 'favsvrs.dat'])).writeAsStringSync('{\n server\n {\n  "address" "203.0.113.5"\n  "port" "27015"\n  "name" "Berlin CS"\n  "protocol" "46"\n }\n}\n');
    Directory(p(['other'])).createSync();
    Directory(p(['steam', 'userdata', '123', '7', 'remote'])).createSync(recursive: true);
    Directory(p(['steam', 'userdata', '456'])).createSync(recursive: true);
    File(p(['steam', 'userdata', '123', '7', 'remote', 'serverbrowser_hist.vdf']))
        .writeAsStringSync('"Filters"\n{\n "favorites"\n {\n  "1"\n  {\n   "name" "My server"\n   "address" "203.0.113.8:27016"\n  }\n }\n}\n');

    final files = ListFiles(tmp.path, steamRoot: () => p(['steam']), gameFolders: () => [p(['hl']), p(['other']), p(['HL'])]);
    expect(files.halfLifeFavorites(), [p(['hl', 'favsvrs.dat'])], reason: 'one file per folder, other folders have none');
    expect(files.steamFavorites(), [p(['steam', 'userdata', '123', '7', 'remote', 'serverbrowser_hist.vdf'])]);

    final m = model(net: q3Net());
    m.importBytes('Half-Life favorites.dat', files.read(files.halfLifeFavorites().single));
    expect(m.lists.current, 'Half-Life favorites');
    final hl = m.lists.entries('Half-Life favorites').single;
    expect('${hl.host}:${hl.port} ${hl.title} ${hl.game}', '203.0.113.5:27015 Berlin CS Half-Life (WON)');
    m.importBytes('Steam favorites.vdf', files.read(files.steamFavorites().single));
    expect(m.lists.entries('Steam favorites').single.title, 'My server');
  });

  test('no Steam folder, no library: nothing found', () {
    const files = ListFiles('.');
    expect(files.halfLifeFavorites(), isEmpty);
    expect(files.steamFavorites(), isEmpty);
  });
}
