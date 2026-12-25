// Parity with the old app: a Steam entry of the Games window starts with its launch options (08 G13; old
// GamesLaunchers.cs StartUrl -> SteamApps.RunUrl(id, LaunchOptions)).
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;
import 'support.dart';

void main() {
  test('Launch of a Steam entry: options go into steam://run, -game FOLDER left out; none: rungameid', () {
    final lib = library(entries: [
      LibraryEntry(id: 'go')
        ..title = 'Counter-Strike: Global Offensive'
        ..gameKey = 'counterstrike_go'
        ..steamAppId = 730
        ..launchOptions = '-novid -game csgo -high',
      LibraryEntry(id: 'tf')
        ..title = 'Team Fortress 2'
        ..gameKey = 'teamfortress2'
        ..steamAppId = 440,
    ]);
    final launcher = FakeLauncher();
    final a = gamesActions(lib, launcher, findServers: (_) {});
    for (final r in gameRows(lib).mine) {
      a.launch!(r);
    }
    // old values: tests/golden/08-library/steam-run-urls (SteamApps.RunUrl)
    expect(launcher.opened, ['steam://run/730//-novid%20-high/', 'steam://rungameid/440']);
  });
}
