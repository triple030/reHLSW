// A long-time user's library: Half-Life WON with cstrike, dod (not listed) and tfc mods, Half-Life Steam as a
// program and again as Steam app 70, the Counter-Strike 1.5 retail launcher, Quake 3, Unreal Tournament, Steam-only games.
// One source for the core golden case, these UI tests and the compare shot: tests/golden/08-library/games-list-rows.
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';

const String ownerCase = '../tests/golden/08-library/games-list-rows/case.json';

Map<String, Object?> _case() => jsonDecode(File(ownerCase).readAsStringSync()) as Map<String, Object?>;

List<LibraryEntry> ownerEntries() {
  var n = 0;
  return [
    for (final x in ((_case()['input']! as Map)['entries']! as List).cast<Map<String, Object?>>())
      LibraryEntry(id: '00000000-0000-0000-0000-${(++n).toString().padLeft(12, '0')}')
        ..title = x['title']! as String
        ..gameKey = x['gameKey']! as String
        ..exePath = (x['exe'] as String?) ?? ''
        ..launchOptions = (x['options'] as String?) ?? ''
        ..steamAppId = (x['steamApp'] as int?) ?? 0
        ..listed = x['listed'] as bool?,
  ];
}

/// "TITLE" or "TITLE | NOTE" per row, as the case expects them.
List<String> ownerRows() => ((_case()['expected']! as Map)['rows']! as List).cast<String>();
