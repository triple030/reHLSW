// Every game, mod and client of the catalog under the right name, in the right place, with the
// right icon, in every list of the app (05 L14, L14c, L28a, 08 G6, G6a).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/library.dart' show DirManifestSource;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;
import 'support.dart';

/// Games of the catalog without a picture of their own: no picture is drawn for them here.
const Set<String> noOwnPicture = {};

/// The folder an A2S answer of a game names when the game file lists none (recorded answers, live probes).
const Map<String, String> answerFolders = {
  'insurgency': 'insurgency',
  'dod_source': 'dod',
  'zombiepanic': 'zps',
  'halflife2dm': 'hl2mp',
  'teamfortress2': 'tf',
  'garrysmod': 'garrysmod',
  'left4dead2': 'left4dead2',
  'blackmesa': 'bms',
  'counterstrike_go': 'csgo',
  'counterstrike2': 'csgo',
  'cs_source': 'cstrike',
  'synergy': 'synergy',
  'ageofchivalry': 'ageofchivalry',
  'fortressforever': 'FortressForever',
};

void main() {
  setUp(() {
    GameIcon.dir = '../assets/icons/games';
    ServersModel.iconExists = GameIcon.exists;
  });

  Map<String, Object?> iconsSection(String part) {
    final s = catalog.sections['icons'];
    return s is Map && s[part] is Map ? (s[part]! as Map).cast<String, Object?>() : const {};
  }

  test('every game resolves to a shipped picture, the same one in the Games window and in every other list', () {
    final m = model();
    final bad = <String>[];
    for (final d in catalog.games) {
      final shown = m.iconOf(d.name);
      final games = gameIconOf(catalog, m.iconOf, d.key);
      if (shown != games) {
        bad.add('${d.key}: lists "$shown", Games window "$games"');
      }
      if (!noOwnPicture.contains(d.key) && !GameIcon.exists(shown)) {
        bad.add('${d.key}: "$shown" is no shipped picture');
      }
    }
    for (final (v, _, _) in virtualGames) {
      if (!GameIcon.exists(m.iconOf(v))) {
        bad.add('$v: "${m.iconOf(v)}" is no shipped picture');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('a game without a picture shows its parent only where the data names one, never a stranger', () {
    final m = model();
    // the Doom carriers show Doom
    expect(m.iconOf('Odamex'), 'doom');
    expect(m.iconOf('Zandronum'), 'doom');
  });

  test('every picture the icon table names is shipped', () {
    final missing = <String>[];
    for (final part in ['defs', 'games']) {
      for (final e in iconsSection(part).entries) {
        if (!GameIcon.exists('${e.value}')) {
          missing.add('$part ${e.key}: ${e.value}');
        }
      }
    }
    for (final g in iconsSection('mods').entries) {
      for (final e in (g.value! as Map).entries) {
        if (!GameIcon.exists('${e.value}')) {
          missing.add('mods ${g.key} ${e.key}: ${e.value}');
        }
      }
    }
    for (final d in catalog.games) {
      final own = d.icon;
      if (own != null && own.isNotEmpty && !GameIcon.exists(own.replaceAll('.png', ''))) {
        missing.add('icon of ${d.key}: $own');
      }
    }
    expect(missing, isEmpty, reason: missing.join('\n'));
  });

  test("a server of a game in the game's own folder shows the game's own picture, a foreign mod folder its mod", () {
    final m = model();
    final bad = <String>[];
    for (final d in catalog.games) {
      if (d.key.startsWith('halflife_')) {
        continue; // the Half-Life folders are its mods
      }
      final own = <String>{if (d.folders != null && d.folders!.isNotEmpty) d.folders!.first, ?answerFolders[d.key]};
      for (final f in own) {
        if (m.iconOf(d.name, f) != m.iconOf(d.name)) {
          bad.add('${d.key} folder $f: ${m.iconOf(d.name, f)}, game ${m.iconOf(d.name)}');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    // a foreign mod inside a Source game keeps its mod picture
    expect(m.iconOf('Counter-Strike: Source', 'cspromod'), 'hl2_cspromod');
  });

  test('every Half-Life mod with a name has its picture or the picture of its Half-Life, never another game', () {
    final m = model();
    final templates = JoinTemplates(catalog);
    final own = {for (final d in catalog.games) m.iconOf(d.name)};
    final bad = <String>[];
    for (final key in ['halflife_steam', 'halflife_won', 'halflife_xash3d']) {
      final d = catalog.byKey(key)!;
      final base = m.iconOf(d.name);
      final mods = iconsSection('mods');
      final folders = <String>{
        for (final g in ['HL', 'HLWON'])
          for (final f in ((mods[g] as Map?) ?? const {}).keys) '$f',
        'hc', 'ts', 'ns', 'gearbox', 'bshift', 'esf', 'frontline', 'wizardwars', 'tod', 'action', 'oz', 'si', 'judgedm',
      };
      for (final f in folders) {
        final name = templates.modNameFor(d, f);
        final icon = m.iconOf(d.name, f);
        if (name.isEmpty || !GameIcon.exists(icon)) {
          bad.add('$key $f: "$name" icon "$icon"');
          continue;
        }
        final ownMod = mods.values.any((t) => t is Map && t.values.contains(icon));
        if (icon != base && !ownMod && own.contains(icon)) {
          bad.add('$key $f: picture of another game "$icon"');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('every client of every manifest, installed, shows the picture of the game it serves in every window', () {
    final m = model();
    final clients = loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'windows');
    expect(clients, isNotEmpty);
    final bad = <String>[];
    var n = 0;
    for (final c in clients) {
      for (final key in c.games) {
        final d = catalog.byKey(key);
        if (d == null) {
          bad.add('${c.name}: unknown game $key');
          continue;
        }
        final e = LibraryEntry(id: 'e${n++}')
          ..gameKey = key
          ..title = d.name
          ..clientName = c.name
          ..exePath = r'C:\Games\X\' '${c.exe.isEmpty ? 'x.exe' : c.exe}'
          ..launchOptions = [c.launch, c.options].where((x) => x.isNotEmpty).join(' ');
        final lib = library(entries: [e]);
        final row = gameRows(lib).mine.single;
        // the shown game of the entry: a carrier's client is a Doom client (03 rule 20a)
        final game = isListedGame(d) ? d : catalog.byKey('doom')!;
        final want = m.iconOf(game.name);
        final games = gameIconOf(catalog, m.iconOf, row.gameKey, row.mod);
        final options = gameIconOf(catalog, m.iconOf, e.gameKey, iconModOf(lib.lib, e));
        final choose = m.iconOf(catalog.byKey(e.gameKey)!.name);
        for (final (where, got) in [('Games window', games), ('Options', options), ('Choose a version', choose)]) {
          if (got != want || !GameIcon.exists(got)) {
            bad.add('${c.name} for $key: $where "$got", game "$want"');
          }
        }
        if (row.title.isEmpty) {
          bad.add('${c.name} for $key: no title');
        }
        // a Doom client (Odamex, Zandronum, UZDoom ...) installed for Doom or Doom II: the game as its name, the client
        // as its note
        if ((key == 'doom' || key == 'doom2') && (row.title != d.name || row.version != c.name)) {
          bad.add('${c.name} for $key: "${row.title}" note "${row.version}"');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('no catalog game name twice, no carrier in any game list', () {
    final names = <String, String>{};
    final dup = <String>[];
    for (final d in catalog.games) {
      final had = names[d.name.toLowerCase()];
      if (had != null) {
        dup.add('${d.name}: $had, ${d.key}');
      }
      names[d.name.toLowerCase()] = d.key;
    }
    expect(dup, isEmpty);
    final m = model();
    for (final tab in ServersTab.values) {
      m.setTab(tab);
      for (final g in [...m.allGames, ...m.gameChoices]) {
        final d = catalog.byName(ServersModel.realOf(g).$1);
        expect(d == null || isListedGame(d), isTrue, reason: '$tab: $g');
      }
    }
  });

  test('Directory of shipped pictures is the one the tests read', () {
    expect(Directory(GameIcon.dir).existsSync(), isTrue);
  });
}
