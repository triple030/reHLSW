import 'dart:io';

export '../ui/games/add_game_window.dart' show addGameFlowOf, showAddGameWindow;
export '../ui/games/dialog_shots.dart' show showDialogShot;
export '../ui/games/game_options.dart' show GameOptionsBody, openGameOptions, showGameOptions;
export '../ui/games/games_dialogs.dart' show showLauncherChoice, showVersionQuestion;
export '../ui/games/games_flows.dart' show GamesFlows;
export '../ui/games/games_window.dart' show GamesWindow, gamesActions, gamesOpenSize, openAddGame;
export '../ui/servers/rcon_band.dart' show RconBand, rconJoinRowHook, rconTabs;
export '../ui/servers/rcon_undocked_window.dart' show closeUndockedConsoleWindow;
export '../ui/servers/traceroute_dialog.dart' show showTracerouteDialog;
export 'add_game.dart' show AddGameFlow, AddGameHooks, AddGameSys;
export 'check_run.dart' show CheckRun;
export 'game_actions.dart' show addDesktopShortcut, gameActionSys, gameFolder, openGameFolder;
export 'game_icon_import.dart' show pickImageFile, userIconName;
export 'games.dart' show GameRow, configProgramOf, entryName, gameMenuRows, iconModOf, launchRowFor;
export 'join.dart' show JoinController, JoinSystem, folderFiles;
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
