/// What the join flow (07) reads of the library (08): the entries as join entries, Steam apps that are installed, the engine
/// version of a program, and the "Game required" note when no entry fits (J13, J8).
library;

import '../catalog/game_def.dart';
import '../join/join_args.dart';
import '../join/start_plan.dart' show typedSteamApp;
import 'goldsrc_client_check.dart';
import 'library_entry.dart';
import 'library_manifests.dart';
import 'library_steam.dart';
import 'library_versions.dart';

/// The parts of a library entry a join reads.
JoinEntry joinEntryOf(
  LibraryEntry e, {
  String? title,
  String note = '',
  List<ClientManifest> clients = const [],
  bool incompatible = false,
  String incompatReason = '',
}) =>
    JoinEntry(
      id: e.id,
      title: title ?? e.title,
      note: note,
      exe: e.exePath,
      launchOptions: e.launchOptions,
      goldVersion: e.goldVersion,
      gameKey: e.gameKey,
      workDir: e.workingDirectory,
      connectArgs: e.connectArgs,
      joinExtra: e.joinExtra,
      steamAppId: e.steamAppId,
      // 08 G13c: the join goes the way Join servers with says
      useSteam: joinsUsingSteam(e),
      direct: !joinsUsingSteam(e),
      // 07 J10c: Launch goes the way Start game with says
      startSteam: startsUsingSteam(e),
      launcherId: e.launchIds?['steam'] ?? '',
      incomplete: e.incomplete,
      incompatible: incompatible || incompatReason.isNotEmpty,
      incompatReason: incompatReason,
      also: [for (final k in servedGames(e.gameKey, e.clientName, clients)) if (k != e.gameKey) k],
    );

/// The entries known to joins: complete ones with a program or a Steam app (G8), once per install (G6b),
/// named as the Games list names them (G6: shown title) and always carrying their version label for Choose a version (07 J14, 08 G6e).
/// Engine-incompatible entries stay in the list marked with [JoinEntry.incompatible] and [JoinEntry.incompatReason]
/// so pickers can show them dimmed with their reason while auto-launch and compatible-only queries ignore them.
List<JoinEntry> libraryJoinEntries(
  Library lib, {
  String Function(String exe)? exeVersion,
  List<ClientManifest> clients = const [],
  bool Function(LibraryEntry e)? isIncompatible,
  String? Function(LibraryEntry e)? incompatReason,
}) {
  final notes = lib.listNotes();
  final shown = [for (final e in lib.entries) if (lib.shownInList(e) && !lib.sameSteamInstall(e)) e];
  ({bool incompatible, String reason}) incompatOf(LibraryEntry e) {
    if (incompatReason != null) {
      final r = incompatReason(e) ?? '';
      return (incompatible: r.isNotEmpty, reason: r);
    }
    if (isIncompatible != null) {
      if (!isIncompatible(e)) return (incompatible: false, reason: '');
      final r = goldSrcModIncompatReason(lib.fs, gameKey: e.gameKey, exePath: e.exePath, modFolder: lib.modOf(e)) ?? '';
      return (incompatible: true, reason: r);
    }
    final r = goldSrcModIncompatReason(lib.fs, gameKey: e.gameKey, exePath: e.exePath, modFolder: lib.modOf(e)) ?? '';
    return (incompatible: r.isNotEmpty, reason: r);
  }

  return [
    for (final e in lib.entries)
      // 07 J10c: a typed launcher id is a Steam app too
      if (!e.incomplete &&
          (e.exePath.isNotEmpty || e.steamAppId > 0 || typedSteamApp(e.launchIds?['steam'] ?? '') > 0) &&
          !lib.sameSteamInstall(e))
        (() {
          final inc = incompatOf(e);
          return joinEntryOf(
            e,
            title: lib.shownTitle(e),
            clients: clients,
            incompatible: inc.incompatible,
            incompatReason: inc.reason,
            // a mod left out of the list (G6a) takes the note it would have there
            note: lib.versionOf(e, exeVersion: exeVersion, note: notes[e.id] ?? lib.versionNote(e, shown, modOf: lib.modOf)),
          );
        })(),
  ];
}

/// Steam apps that are completely installed on this computer, read once per [everyMs].
class SteamInstalled {
  SteamInstalled(this.steam, {required this.nowMs, this.everyMs = 60000});
  final SteamLibrary steam;
  final int Function() nowMs;
  final int everyMs;
  Set<int>? _ids;
  int _at = 0;

  bool call(int app) {
    final now = nowMs();
    if (_ids == null || now - _at >= everyMs) {
      _ids = {for (final a in steam.installed()) a.id};
      _at = now;
    }
    return _ids!.contains(app);
  }
}

/// The engine version of a program for the join flow (`exeVersion`).
String Function(String exe) exeVersionOf(GameVersions v) => v.goldVersionOf;

/// The note when the game of a server is not in the library (J13).
class GameRequired {
  const GameRequired({required this.lines, this.addGame, this.second, this.secondUrl});
  static const String title = 'Game required';

  /// The two buttons of the note (07 J13, J13a; design rules T4, T5): the words of its second line, and the entry of
  /// the game menu (05 L28).
  static const String addExecutableLabel = 'Choose executable...';
  static const String installClientLabel = 'Install client...';
  final List<String> lines;

  /// "Choose executable..." when the game is known, else null.
  final String? addGame;

  /// "Install client..." (a free client of this system), or the label of the game's download or store page; null = none.
  final String? second;

  /// The page of [second] when it is a link.
  final String? secondUrl;
  bool get installClient => second == installClientLabel;
}

GameRequired gameRequired(String game, GameDef? d, {List<ClientManifest> clients = const []}) {
  final client = d == null ? null : clientFor(clients, d.key);
  final canInstall = client != null &&
      (validFetchSpec(client.source) || ((client.client?.manual ?? false) && client.extras.any((e) => !e.manual)));
  final link = canInstall ? null : getGameLink(d);
  return GameRequired(
    lines: ['$game is not in your games yet.', 'Add the game executable to join this server.'],
    addGame: d != null ? GameRequired.addExecutableLabel : null,
    second: canInstall ? GameRequired.installClientLabel : link?.$1,
    secondUrl: link?.$2,
  );
}
