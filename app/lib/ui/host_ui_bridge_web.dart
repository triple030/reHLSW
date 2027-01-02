import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import '../core/found_server.dart';
import '../core/host_bridge_web.dart' show AddGameFlow, AppLibrary, JoinSystem, RconController;
import '../core/rows.dart';
import '../core/ui_settings.dart';

export '../web/web_join.dart' show JoinController;

Never _none() => throw UnsupportedError('Only in the desktop app.');

typedef GameIconOf = String Function(String gameKey, [String mod, String entry]);

abstract class GamesActions {
  Future<String?> Function(String program)? get configure;
  Future<String?> Function(String title)? get pickExe;
}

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

abstract final class GameOptionsBody {
  static void Function()? openUserGames;
}

abstract class GamesWindow implements Widget {
  factory GamesWindow({required AppLibrary library, required UiSettings ui, required GameIconOf iconOf, required GamesActions actions, VoidCallback? onClose}) => _none();
}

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
bool get isWindowsCod2xHost => false;
Future<bool> runCod2xInstallUi(BuildContext context, AppLibrary library, LibraryEntry entry) async => false;
bool get isWindowsCod4xHost => false;
Future<bool> runCod4xInstallUi(BuildContext context, AppLibrary library, LibraryEntry entry) async => false;

Future<void> showTracerouteDialog(BuildContext context, {String initialHost = ''}) => _none();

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
