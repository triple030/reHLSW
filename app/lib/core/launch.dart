import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';

import 'games.dart';
import 'library.dart';
import 'servers_model.dart';

/// 07 J10f: a game started by Launch (the Servers window sets it: Close all windows when a game starts, recent games).
/// [plan]: how it was started (07 J12a: a start by Steam is watched by name).
void Function(LibraryEntry e, StartPlan plan)? onGameStarted;

/// The planned start of a library entry without a server (07 J10b): the program, the Steam link, or the reason.
StartPlan launchPlanOf(
  AppLibrary lib,
  LibraryEntry e, {
  bool? windows,
  String? steamClientExe,
  String? localAppData,
}) {
  final win = windows ?? Platform.isWindows;
  final isCod4x = e.gameKey == 'callofduty4' &&
      detectCod4Install(
        lib.fs,
        e.exePath,
        localAppData: localAppData ?? (win ? (Platform.environment['LOCALAPPDATA'] ?? '') : ''),
        launchOptions: '${e.launchOptions} ${e.joinExtra}',
      ).cod4xActive;
  return planStart(
    joinEntryOf(e, clients: lib.clients),
    def: lib.catalog.byKey(e.gameKey),
    windows: win,
    steamClientExe: steamClientExe,
    isCod4x: isCod4x,
  );
}

/// Launch: the one way a game starts without a server, from every menu and window. null = started, else the reason.
Future<String?> launchEntry(AppLibrary lib, ProcessLauncher launcher, LibraryEntry e, {bool? windows}) async {
  final win = windows ?? Platform.isWindows;
  final plan = launchPlanOf(lib, e, windows: win, steamClientExe: lib.steam.steamExecutable());
  final err = await runPlan(launcher, plan, windows: win);
  if (err == null) {
    onGameStarted?.call(e, plan);
    // 07 J10d: started, but something could not go along (the launch options did not fit the Steam link)
    return plan.note.isEmpty ? null : plan.note;
  }
  return err;
}

/// Configure... (08 G23b): the config program of an entry, started by the run step of every start (07 J10e: a program
/// that needs administrator rights goes through the shell). null = started, else the reason.
Future<String?> configureProgram(ProcessLauncher launcher, String program, {bool? windows}) {
  final win = windows ?? Platform.isWindows;
  final i = program.replaceAll('/', r'\').lastIndexOf(r'\');
  final dir = i > 0 ? program.substring(0, i) : '';
  final useWine = !win && program.toLowerCase().endsWith('.exe');
  return runPlan(launcher, StartPlan.program(LaunchSpec(useWine ? 'wine' : program, useWine ? [program] : const [], dir)), windows: win);
}

/// Find servers of a game (08 G0g): its Internet list; a game without an online source has none: its Lan list.
void findServersOf(ServersModel m, String gameName) {
  final d = m.catalog.byName(ServersModel.realOf(gameName).$1);
  m
    ..setTab(d != null && d.onlineSource.isEmpty && !m.net.hasSource(d) ? ServersTab.lan : ServersTab.internet)
    ..chooseGame(gameName);
}

/// The row of a game its menu acts on without asking (07 J10g): the only install, else the one of Choose version...
/// ([pickedId], `join.pick.<game>`), else the first; null when the game has no entry.
GameRow? actRowOf(List<GameRow> mine, List<JoinEntry> versions, String pickedId) {
  if (mine.isEmpty) {
    return null;
  }
  final id = versions.length == 1 ? versions.first.id : (versions.any((v) => v.id == pickedId) ? pickedId : '');
  return mine.where((r) => r.id == id).firstOrNull ?? mine.first;
}

/// The entry the game actions of game [gameKey] act on (07 J10g): Game options of the game menu and of the row menu.
LibraryEntry? actEntryOf(AppLibrary lib, String? gameKey, String Function(String key) setting) {
  final d = gameKey == null ? null : lib.catalog.byKey(gameKey);
  if (d == null) {
    return null;
  }
  return actRowOf(gameMenuRows(lib, d.key), lib.executableVersionsFor(d.key), setting('join.pick.${d.name}'))?.entry;
}
