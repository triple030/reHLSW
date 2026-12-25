// Parity with the old app: AVAILABLE GAMES of the Games window. Old: common/CommonData.cs GamesAsync
// (only manifests with available, games with the same clients in one row titled by the manifest, the client in dim text);
// old picture dist/uishots-now/03-games/01-games.png.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';

import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;

// finding PT7 (open): one row per game key; old grouped games with the same clients (Doom with Doom II, Half-Life (Steam)
// with Half-Life (Xash3D)) under the manifest title, with the client in dim text
const bool _pt7 = true;

void main() {
  test('08 G0c: a gamedownloader file with available: no is offered as needing the game (Quake 2); no client file, no row (S.T.A.L.K.E.R.)', () {
    final rows = gameRows(library(entries: const [])).available;
    final avail = [for (final r in rows) r.title];
    expect(rows.where((r) => r.title == 'Quake 2').map((r) => r.version), ['']);
    expect(avail, isNot(contains('S.T.A.L.K.E.R. - Shadow of Chernobyl')));
    expect(avail, containsAll(['Doom', 'OpenTTD', 'Xonotic', 'Warsow']));
  });

  test('games with the same clients are one row named by the manifest title', () {
    final avail = [for (final r in gameRows(library(entries: const [])).available) r.title];
    expect(avail.where((t) => t.startsWith('Doom')).length, 1);
    expect(avail.where((t) => t.startsWith('Half-Life')), ['Half-Life']);
  }, skip: _pt7);

  test('08 G8: an incomplete entry offers Resume install and Remove (delete the files loaded so far), not Launch', () {
    final lib = library(entries: [
      LibraryEntry(id: 'q')
        ..title = 'QuakeWorld'
        ..gameKey = 'quakeworld'
        ..path = r'C:\Games\QuakeWorld'
        ..incomplete = true,
    ]);
    final menu = gameMenu(gameRows(lib).mine.single);
    expect(menu, containsAll(['Resume install', 'Remove (delete the files loaded so far)']));
    expect(menu, isNot(contains('Launch')));
  });
}
