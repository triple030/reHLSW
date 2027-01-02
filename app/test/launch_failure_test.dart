// 07 J10: Launch of an entry whose program was deleted says so; no program at all says where to set it.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;
import 'support.dart';

void main() {
  const id = '00000000-0000-4000-8000-0000000000b1';
  GameRow row(LibraryEntry e) => GameRow(id: e.id, gameKey: e.gameKey, title: e.title, version: '', entry: e);

  test('a deleted program: Launch returns the reason', () async {
    final e = LibraryEntry(id: id)
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..exePath = r'C:\nowhere\rehlsw-qa\quake3.exe';
    final acts = gamesActions(library(entries: [e]), IoProcessLauncher(), findServers: (_) {});
    expect(await acts.launch!(row(e)), startsWith('The game executable was not found'));
  });

  test('no program and no Steam app: Launch says where to choose it', () async {
    final e = LibraryEntry(id: id)
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3';
    final acts = gamesActions(library(entries: [e]), IoProcessLauncher(), findServers: (_) {});
    expect(await acts.launch!(row(e)), 'No program to start. Choose it in Options.');
  });

  // 07 dialog texts: the game's name where it is known
  test('the status line names the game the link opened', () {
    final r = ListRow(rec('MTA', '198.51.100.7', 22003, game: 'Multi Theft Auto'), query: const Endpoint('198.51.100.7', 22003));
    expect(JoinController.noteOf(const JoinOutcome('url', 'mtasa://198.51.100.7:22003'), r), 'Opened Multi Theft Auto for 198.51.100.7:22003');
    expect(JoinController.noteOf(const JoinOutcome('steam', 'steam://store/440'), r), 'Opened the Steam store for 198.51.100.7:22003');
    expect(JoinController.noteOf(const JoinOutcome('steam', 'steam_store'), r), 'Opened in Steam.');
    expect(JoinController.noteOf(const JoinOutcome('steam', 'install'), r), 'Opened in Steam.');
    expect(JoinController.noteOf(const JoinOutcome('steam', 'steam://install/550'), r), 'Opened in Steam.');

    final arma = ListRow(
      rec('Arma Server', '198.51.100.7', 2302, game: 'Arma 3').copyWith(queryPort: 2303, appId: 107410),
      query: const Endpoint('198.51.100.7', 2303),
    );
    expect(JoinController.noteOf(const JoinOutcome('launcher', 'steam://rungameid/107410'), arma), 'Launcher opened, 198.51.100.7:2302 is in the clipboard');
  });
}
