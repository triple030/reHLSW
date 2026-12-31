import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/desktop.dart';
import '../../core/install.dart';
import '../../core/library.dart';
import '../home/about_windows.dart';
import 'add_game_window.dart';
import 'game_file_problems.dart';
import 'games_dialogs.dart';
import 'games_flows.dart';

/// Check runs `--show=dialog-NAME`: each Games dialog in the state of its design (08 GD1 to GD13). Release lookups never
/// answer (nothing on the wire), so the official installs show "Looking up the newest release ...".
void showDialogShot(BuildContext context, String name, AppLibrary lib, GamesFlows flows) {
  String game(String key, String fallback) => lib.catalog.byKey(key)?.name ?? fallback;
  final q3 = game('quake3', 'Quake 3 Arena');
  final qw = game('quakeworld', 'QuakeWorld');
  final never = Completer<ReleaseAsset>().future;
  void official(String key, {int client = 0}) {
    final d = lib.catalog.byKey(key);
    final clients = lib.clientsOf(key).where((m) => m.steamApp == 0).toList();
    if (d == null || clients.isEmpty) {
      return;
    }
    final plan = InstallPlan(d, clients, client: client);
    unawaited(plan.lookUp((_) => never));
    unawaited(showOfficialInstall(context, plan, target: pjoin(r'C:\Games', plan.folder), free: flows.freeText, openPage: flows.sys.openPage));
  }

  JobState job(String status, double f, List<LogLine> log, {bool done = false, String host = 'github.com', String hostUrl = ''}) {
    final j = JobState()
      ..status = status
      ..fraction = f
      ..host = host
      ..hostUrl = hostUrl
      ..done = done;
    j.log.addAll(log);
    return j;
  }

  if (name.startsWith('add-game-')) {
    // 08 G50: Add a game at each step
    unawaited(showAddGameWindow(context, sampleAddGameFlow(lib, name.substring(9))));
    return;
  }
  switch (name) {
    case 'rename':
      final e = lib.lib.entries.where((x) => x.gameKey == 'quake3').firstOrNull;
      if (e != null) {
        unawaited(showRename(context, lib.lib, e));
      }
    case 'launcher':
      unawaited(showLauncherChoice(context, game('arma3', 'Arma 3')));
    case 'new-game':
      unawaited(showNewGame(context, lib.catalog, add: (_) => null, onFind: () {}));
    case 'install':
      unawaited(showPlainInstall(context, game: q3, size: 'Download size: ${formatSize(512 << 20)}', root: r'C:\Games\Quake3', free: flows.freeText));
    case 'official':
      official('quakeworld');
    case 'official-xash':
      official('halflife_steam');
    case 'official-jk2':
      official('jediknight2');
    case 'official-warsow':
      official('warsow');
    case 'license':
      unawaited(showLicense(context, 'id Software EULA', Completer<List<String>>().future));
    case 'preparing':
      unawaited(showPreparing(context, q3));
    case 'progress':
      unawaited(
        showProgress(
          context,
          qw,
          // the lines of the old app's picture (12-progress): long ones wrap
          job(
            'Downloading ezQuake ...',
            0.35,
            [
              (text: 'Textures: The release snapshot has no file textures-GONE.zip. (skipping)', error: true),
              (text: 'Installed ezquake/configs/samples/very/long/folder/name/that/does/not/fit/the/box  (8 files, 0.9 MB)', error: false),
            ],
            hostUrl: 'https://github.com/QW-Group/ezquake-source/releases/tag/3.6.9',
          ),
          openPage: flows.sys.openPage,
        ),
      );
    case 'progress-done':
      unawaited(
        showProgress(
          context,
          qw,
          job(
            'Installed.',
            1,
            [
              (text: 'Source: official release', error: false),
              (text: '  github:QW-Group/ezquake-source/ezQuake-windows-x64.zip', error: false),
              (text: 'SHA-256 checked: ok', error: false),
              (text: 'Installed.', error: false),
            ],
            done: true,
            hostUrl: 'https://github.com/QW-Group/ezquake-source/releases/tag/3.6.9',
          ),
          openPage: flows.sys.openPage,
        ),
      );
    case 'uninstall':
      unawaited(showUninstall(context, qw, job('Removing $qw ...', 0, [(text: r'Folder: C:\Games\QuakeWorld', error: false)])));
    case 'problem-log':
      unawaited(
        showProblemLog(
          context,
          qw,
          'The download stopped.',
          job('', 0, [
            (text: '12:00:01 Download started', error: false),
            (text: '12:00:09 Connection lost', error: false),
            (text: '12:00:09 Retrying (1 of 3)', error: false),
          ]),
        ),
      );
    case 'move-library':
      unawaited(showMoveLibrary(context, job('Preparing...', 0, const [])));
    case 'credits':
      unawaited(showCredits(context));
    case 'game-files':
      unawaited(
        showGameFileProblems(context, const [
          FileProblem('mygame.yml', 12, 7, "unknown key 'quer'", '    quer:'),
          FileProblem('other.yml', 3, 1, 'title missing'),
        ], openFolder: () => DesktopPlatform.current.openFolder(r'C:\Games\reHLSW\games')),
      );
    case 'redist' || 'redist-two':
      final two = name == 'redist-two';
      final l = <RedistEntry>[?lib.redist['directx9']];
      unawaited(showRedist(context, two ? game('callofduty4', 'Call of Duty 4') : q3, l, install: (_, _, _) async => null, remember: (_) {}, openPage: flows.sys.openPage, status0: two && l.isNotEmpty ? 'Downloading... ${l.first.name}' : '', frac0: two ? 0.4 : null));
  }
}
