import 'package:rehlsw_core/rehlsw_core.dart';

import 'library.dart';

/// The picture of a game key, the mod an entry starts and the entry itself (08 G19e: an install's own pictures, never
/// another install's; '' for a game without an entry).
typedef GameIconOf = String Function(String gameKey, [String mod, String entry]);

/// One row of the Games window (08 G0): an entry of the library (MY GAMES) or a game with a free client (AVAILABLE GAMES).
class GameRow {
  const GameRow({
    required this.id,
    required this.gameKey,
    required this.title,
    required this.version,
    this.update,
    this.available = false,
    this.entry,
    this.mod = '',
    this.incompatReason,
  });

  /// The mod folder the entry starts (08 G6a), for its icon.
  final String mod;
  final String id;
  final String gameKey;
  final String title;

  /// The note shown dim after the name (08 G6).
  final String version;

  /// A newer client ("Update to X"); null: none known.
  final String? update;
  final bool available;
  final LibraryEntry? entry;

  /// Reason this entry cannot launch on its configured engine (e.g. encrypted Valve client.dll on Xash3D or Steam).
  final String? incompatReason;

  bool get incompatible => incompatReason != null && incompatReason!.isNotEmpty;
}

final RegExp _oldCsTitleRx = RegExp(r'^Counter-?Strike\s+(?:Beta|1\.[0123]\b)', caseSensitive: false);

/// The mod folder used to pick an entry's icon: its `-game` mod, or `cstrike` for retail Counter-Strike (`cstrike.exe`).
/// Counter-Strike installs up to 1.3 using `cstrike` or versioned `cstrike_*` folders use `cstrike_beta`.
String iconModOf(Library lib, LibraryEntry e) {
  final raw = lib.modOf(e);
  final m = raw.isNotEmpty ? raw : (pname(e.exePath).toLowerCase() == 'cstrike.exe' ? 'cstrike' : '');
  final low = m.toLowerCase();
  if ((low == 'cstrike' || low.startsWith('cstrike_')) && _oldCsTitleRx.hasMatch(lib.shownTitle(e))) {
    return 'cstrike_beta';
  }
  return m;
}

/// The two lists of the Games window: my games, then the games not installed that have a client to download (free, or
/// needing the bought game's files, 08 G0c). The one adapter between the
/// library and every shown game name (08 G6, G6a, G6b): titles and notes come from the core's [Library.listRows], never
/// from the raw entry. [updates]: entry id to the newer version the client updates found (G37).
({List<GameRow> mine, List<GameRow> available}) gameRows(AppLibrary lib, {Map<String, String> updates = const {}}) {
  final have = <String>{for (final e in lib.lib.entries.take(2000)) ...lib.served(e)};
  final mine = <GameRow>[
    for (final r in lib.lib.listRows().take(2000))
      (() {
        final incompat = r.entry.incomplete ? null : lib.incompatReasonOf(r.entry);
        return GameRow(
          id: r.entry.id,
          gameKey: r.entry.gameKey,
          title: r.title,
          // 08 G6e: the note cleaned in the core; incomplete or engine-incompatible installs are marked clearly
          version: r.entry.incomplete
              ? (r.note.isEmpty ? '(incomplete)' : '${r.note} (incomplete)')
              : incompat != null
                  ? (r.note.isEmpty ? '(incompatible)' : '${r.note} (incompatible)')
                  : r.note,
          update: r.entry.incomplete ? null : updates[r.entry.id],
          entry: r.entry,
          mod: iconModOf(lib.lib, r.entry),
          incompatReason: incompat,
        );
      })(),
  ];
  final available = <GameRow>[];
  for (final d in lib.catalog.games) {
    if (have.contains(d.key) || !isListedGame(d)) {
      continue;
    }
    if (!lib.freeToGet(d.key) && !lib.needsGame(d.key)) {
      continue;
    }
    available.add(GameRow(id: 'free:${d.key}', gameKey: d.key, title: d.name, version: '', available: true));
  }
  available.sort((a, b) => compareGameNames(a.title, b.title)); // 05 L14, L15a
  return (mine: mine, available: available);
}

/// The row Launch starts for game [gameKey]: a copy whose `-iwad` is that game's data (07 J13c), else [r] itself.
GameRow launchRowFor(GameRow r, String gameKey, Set<String> files) {
  final e = r.entry;
  final o = e == null ? '' : iwadFor(gameKey, e.launchOptions, files);
  if (e == null || o == e.launchOptions) {
    return r;
  }
  final c = e.duplicate(e.id)
    ..title = e.title
    ..launchOptions = o;
  return GameRow(id: r.id, gameKey: r.gameKey, title: r.title, version: r.version, update: r.update, entry: c, mod: r.mod, incompatReason: r.incompatReason);
}

/// The rows the game menu of [gameKey] acts on (Launch, Game options, Open game folder): the game's own entries, else the
/// entries whose client serves it (07 J13: Odamex installed for Doom launches Doom II too).
List<GameRow> gameMenuRows(AppLibrary lib, String gameKey) {
  final mine = gameRows(lib, updates: lib.updateVersions).mine;
  final own = [for (final r in mine) if (r.gameKey == gameKey) r];
  return own.isNotEmpty ? own : [for (final r in mine) if (r.entry != null && lib.served(r.entry!).contains(gameKey)) r];
}

/// The game presets of Add a game: every listed game, in list order (05 L14).
List<GameDef> presetGames(Catalog catalog) =>
    <GameDef>[...catalog.games.where(isListedGame)]..sort((a, b) => compareGameNames(a.name, b.name));

/// Entries of the row menu of the Games window (08 G0, G0f; design window-extra-games-menu); "" is a separator: the
/// table of the core ([gameActs]: names and order), then the entries of an own game. An available game: Download..., Find servers.
/// [config]: the game has a config program (08 G23b): "Configure..." under Launch.
/// [own]: a game written by Add a game (08 G57): Edit game..., Export game..., Remove game.
List<String> gameMenu(GameRow r, {bool config = false, bool own = false}) {
  if (r.available) {
    return <String>['Download...', GameAct.findServers, if (own) ...const ['', 'Edit game...', 'Export game...', 'Remove game']];
  }
  // 08 G8a: an install that did not finish is resumed or removed, never started
  if (r.entry?.incomplete ?? false) {
    return const ['Resume install', '', 'Remove (delete the files loaded so far)'];
  }
  return <String>[
    ...gameActs(config: config, update: r.update),
    if (own) ...const ['', 'Edit game...', 'Export game...', 'Remove game'],
  ];
}

/// The config program of an entry (08 G23b): its own, else the game file's found beside the program; '' = none.
String configProgramOf(AppLibrary lib, LibraryEntry e) => GameOptions(lib.catalog, lib.lib.fs, e).configProgram();

/// The title of a game's Options window (08 G23): "Options - " and the shown title (G6).
String optionsTitle(AppLibrary lib, LibraryEntry e) => GameOptions(lib.catalog, lib.lib.fs, e).windowTitle(lib.lib.shownTitle(e));

/// The shown names of the mods of a base game (08 G23: under "Change executable for all mods").
List<String> modNames(AppLibrary lib, List<LibraryEntry> mods) => [for (final m in mods) lib.lib.shownTitle(m)];

/// The shown name of an entry (08 G6): the one place UI and dialogs take it from.
String entryName(Library lib, LibraryEntry e) => lib.shownTitle(e);

/// Duplicate (G7): the same program, options and icon under a new id, the shown title + " (copy)".
LibraryEntry duplicateEntry(Library lib, LibraryEntry e, String newId) {
  final c = e.duplicate(newId);
  if (lib.isRenamed(e.id)) {
    c.title = '${lib.titleOf(e)} (copy)';
  }
  c.iconFile = _copyPicture(lib, e, newId);
  lib.add(c);
  return c;
}

/// 08 G7a: the copy's own copy of the entry's picture of the user's (`ID-32.png`, `ID-16.png`, the names an entry takes
/// with it when it leaves, G57a); any other IconFile is kept as it is; '' when the picture cannot be copied.
String _copyPicture(Library lib, LibraryEntry e, String newId) {
  String name(String id) => id.replaceAll(RegExp('[^A-Za-z0-9-]'), '').toLowerCase();
  final from = e.iconFile;
  if (from.isEmpty || pname(from).toLowerCase() != '${name(e.id)}-32.png') {
    return from;
  }
  final dir = pdir(from);
  try {
    for (final s in const ['-32.png', '-16.png']) {
      // two pictures of 32 and 16 px (08 G19); 1 MB is far above them
      final b = lib.fs.read(pjoin(dir, '${name(e.id)}$s'), max: 1 << 20);
      if (b == null) {
        return '';
      }
      lib.fs.writeAtomic(pjoin(dir, '${name(newId)}$s'), b);
    }
  } on Object {
    return '';
  }
  return pjoin(dir, '${name(newId)}-32.png');
}
