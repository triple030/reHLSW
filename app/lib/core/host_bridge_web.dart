import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import 'found_server.dart';
import 'rows.dart';
import 'servers_model.dart';
import 'ui_settings.dart';

export '../web/web_join.dart' show JoinController;

// The names of host_bridge_io.dart for a browser. No library, rcon or check run is ever made here, so the types are
// declarations and the functions behind them are not reached: the windows leave these parts out (host_caps.dart).

Never _none() => throw UnsupportedError('Only in the desktop app.');

String? readEnv(String name) => null;
void appendLogLine(String path, String line) {}
int residentBytes() => 0;

// The library and the Games windows.

abstract class AppLibrary {
  Library get lib;
  Catalog get catalog;
  ValueNotifier<int> get changed;
  Set<String> get installed;
  Set<String> get freeClients;
  Map<String, String> get updateVersions;
  List<JoinEntry> get joinEntries;
  bool get finding;
  set onRemoved(void Function(String key, String name, List<String> entries)? f);
  bool freeToGet(String key);
  List<ClientManifest> clientsOf(String key);
  List<JoinEntry> executableVersionsFor(String key);
  String userIcon(String game, String folder, {bool base = true, String entry = ''});
  String programIcon(String game, {String entry = ''});
  Future<int> findInstalledAsync({bool respectDismissed = false});
}

abstract class GameRow {
  String get id;
  String get title;
  String? get update;
  LibraryEntry? get entry;
}

abstract class GamesActions {
  Future<String?> Function(String program)? get configure;
  Future<String?> Function(String title)? get pickExe;
}

abstract class JoinSystem {
  Future<String?> pickExe(String title);
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''});
}

typedef GameIconOf = String Function(String gameKey, [String mod, String entry]);

abstract class GamesFlows {
  factory GamesFlows(AppLibrary lib, plat.Settings settings, {VoidCallback? save}) => _none();

  static bool isMissingExeError(String err) => false;
  Object? checkMissingExecutable(LibraryEntry e);
  Future<LibraryEntry?> install(
    BuildContext context,
    String gameKey, {
    LibraryEntry? existing,
    String client = '',
    FutureOr<void> Function(LibraryEntry entry)? onLaunch,
  });
  Future<void> showMissingExe(BuildContext context, LibraryEntry e, {Object? info});
  Future<void> showLaunchError(BuildContext context, LibraryEntry e, String err);
  Future<bool> ensureLinuxRunner(BuildContext context);
  Future<bool> beforeLaunch(BuildContext context, LibraryEntry e);
  Future<String?> newGame(BuildContext context, String dataDir, {VoidCallback? onFind, QueryEnv? env});
}

abstract class AddGameFlow {
  factory AddGameFlow(AddGameSys sys) => _none();
  AddGameSys get sys;
  String? remove(String key);
}

abstract class AddGameSys {
  factory AddGameSys({required AppLibrary lib, required String dataDir, required Set<String> shippedKeys, String? gamesDir, void Function()? reload}) => _none();
  bool isOwn(String key);
}

abstract final class AddGameHooks {
  static Set<String> Function()? shippedKeys;
}

abstract final class GameOptionsBody {
  static void Function()? openUserGames;
}

abstract class GamesWindow implements Widget {
  factory GamesWindow({required AppLibrary library, required UiSettings ui, required GameIconOf iconOf, required GamesActions actions, VoidCallback? onClose}) => _none();
}

void Function(LibraryEntry e, StartPlan plan)? onGameStarted;
final Object gameActionSys = Object();

AddGameFlow addGameFlowOf(AppLibrary lib) => _none();
Future<void> showAddGameWindow(BuildContext context, AddGameFlow flow, {FoundServer? server, String address = '', String name = ''}) => _none();
void showDialogShot(BuildContext context, String name, AppLibrary lib, GamesFlows flows) => _none();
GamesActions gamesActions(AppLibrary lib, ProcessLauncher launcher, {JoinSystem? system, required void Function(String gameName) findServers}) => _none();
Size gamesOpenSize(UiSettings ui) => _none();
void openAddGame(
  BuildContext context,
  AppLibrary lib, {
  required String Function(String key) iconOf,
  void Function(String? id)? onAdded,
  void Function(String text)? say,
  GameDef? preset,
}) => _none();
void showGameOptions(
  BuildContext context,
  AppLibrary lib,
  LibraryEntry entry, {
  required GameIconOf iconOf,
  Map<String, String>? settings,
  VoidCallback? onSettingsChanged,
  Future<String?> Function(String title)? pickFile,
  Future<String?> Function(String title)? pickImage,
  VoidCallback? onSaved,
}) => _none();
void openGameOptions(
  BuildContext context,
  AppLibrary lib,
  LibraryEntry entry, {
  required GameIconOf iconOf,
  Map<String, String>? settings,
  VoidCallback? onSettingsChanged,
  Future<String?> Function(String title)? pickFile,
  Future<String?> Function(String title)? pickImage,
  VoidCallback? onSaved,
}) => _none();
Future<(String, bool)?> showLauncherChoice(BuildContext context, String game) => _none();
Future<(String, bool)> showVersionQuestion(BuildContext context, String title, String text, List<String> buttons) => _none();

String userIconName(String iconFile) => '';
Future<String?> pickImageFile(String title) async => null;
String configProgramOf(AppLibrary lib, LibraryEntry e) => _none();
String entryName(Library lib, LibraryEntry e) => _none();
List<GameRow> gameMenuRows(AppLibrary lib, String gameKey) => _none();
String iconModOf(Library lib, LibraryEntry e) => _none();
GameRow launchRowFor(GameRow r, String gameKey, Set<String> files) => _none();
Set<String> folderFiles(String exe) => const <String>{};
LibraryEntry? actEntryOf(AppLibrary lib, String? gameKey, String Function(String key) setting) => _none();
GameRow? actRowOf(List<GameRow> mine, List<JoinEntry> versions, String pickedId) => null;
void findServersOf(ServersModel m, String gameName) => _none();
Future<String?> launchEntry(AppLibrary lib, ProcessLauncher launcher, LibraryEntry e) => _none();
StartPlan launchPlanOf(AppLibrary lib, LibraryEntry e, {bool? windows, String? steamClientExe}) => _none();
String addDesktopShortcut(StartPlan plan, String title, Object sys) => _none();
String gameFolder(LibraryEntry e) => '';
Future<String> openGameFolder(LibraryEntry e, Object sys) => _none();

// Traceroute.

Future<void> showTracerouteDialog(BuildContext context, {String initialHost = ''}) => _none();

// Rcon: the window makes its controller at the start, it stays without a server.

typedef RconOpen = Object Function(String host, int port, String password, Object set, {String user});

class RconController extends ChangeNotifier {
  RconController({
    required Catalog catalog,
    required ProtectedStore store,
    required RconOpen open,
    MatchStore? matches,
    void Function(ListRow row, String version)? onVersion,
    void Function(ListRow row)? onChanged,
    void Function(ListRow row)? onRulesRefresh,
    void Function(({String sender, String text}) message)? onAdminAlert,
  });

  static final ChangeNotifier activeChanges = ChangeNotifier();
  static Listenable previewChangesFor(String serverKey) => activeChanges;
  static void setTrafficPaused(bool paused) {}
  static RconController? controllerFor(String serverKey) => null;

  Listenable get previewChanges => activeChanges;

  ListRow? get row => null;
  String get password => '';
  bool get busy => false;
  bool get connected => false;
  List<RconPlayer> get players => const <RconPlayer>[];
  void follow(ListRow? r) {}
  void prefill({String password = '', String draft = '', int tab = 0}) {}
  void requestConsoleSearch({int delta = 0}) {}
}

extension RconControllerAdmin on RconController {
  void updateServerRules(String serverKey, Map<String, String> rules) {}
  Future<bool> setCvar(String name, String value) async => false;
  Future<void> connect() async {}
  Future<void> send(String line) async {}
  Future<void> loadPlayers() async {}
  Future<void> loadMaps() async {}
  Future<void> loadBans() async {}
}

extension RconControllerLiveLog on RconController {
  Future<void> startLog() async {}
}

const List<String> rconTabs = <String>[];
void Function(dynamic row)? rconJoinRowHook;
void closeUndockedConsoleWindow(RconController controller) {}

class RconBand extends StatelessWidget {
  const RconBand({
    super.key,
    required this.controller,
    required this.height,
    required ValueChanged<double> onResize,
    VoidCallback? onResizeEnd,
    required VoidCallback onCollapse,
    void Function(ListRow row)? onConnectServer,
  });

  final RconController controller;
  final double height;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

// Check runs and measurements.

abstract final class CheckRun {
  static const ({bool liveNet}) current = (liveNet: false);
}

abstract class CheckLauncher implements ProcessLauncher {
  String? get logFile;
  static void write(String? file, Map<String, Object?> line) {}
}

abstract final class PerfProbe {
  static void Function(String title)? openOptions;
  static void Function()? openGames;
  static void note(String name) {}
}

abstract final class UxSweep {
  static const int repeat = 1;
  static void line(List<Object> parts) {}
}
