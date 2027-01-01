import 'dart:io';

export 'add_game.dart' show AddGameFlow, AddGameHooks, AddGameSys;
export 'check_run.dart' show CheckRun;
export 'game_actions.dart' show addDesktopShortcut, gameActionSys, gameFolder, openGameFolder;
export 'game_icon_import.dart' show pickImageFile, userIconName;
export 'games.dart' show GameRow, configProgramOf, entryName, gameMenuRows, iconModOf, launchRowFor;
export 'join.dart' show JoinSystem, folderFiles;
export 'launch.dart' show actEntryOf, actRowOf, findServersOf, launchEntry, launchPlanOf, onGameStarted;
export 'library.dart' show AppLibrary;
export 'perf_probe.dart' show PerfProbe;
export 'rcon.dart' show RconController, RconControllerAdmin, RconControllerLiveLog, RconOpen;
export 'start_check.dart' show CheckLauncher;
export 'ux_sweep.dart' show UxSweep;

/// A variable of the environment; null when it is not set.
String? readEnv(String name) => Platform.environment[name];

/// One line at the end of the file [path] (check runs).
void appendLogLine(String path, String line) => File(path).writeAsStringSync('$line\n', mode: FileMode.append, flush: true);

/// The resident memory of the process (check runs).
int residentBytes() => ProcessInfo.currentRss;
