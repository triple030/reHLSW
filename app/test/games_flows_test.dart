import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/install.dart' show RunningJobs;
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

Future<BuildContext> _hostContext(WidgetTester t, plat.Settings settings) async {
  final ui = UiSettings(settings);
  t.view.physicalSize = const Size(900, 700);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext host;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: ui.colors,
        child: Overlay(
          key: UniqueKey(),
          initialEntries: <OverlayEntry>[
            OverlayEntry(
              builder: (c) {
                host = c;
                return const SizedBox.expand();
              },
            ),
          ],
        ),
      ),
    ),
  );
  return host;
}

({
  MemLibFs fs,
  Library coreLib,
  AppLibrary appLib,
  GamesFlows flows,
  plat.Settings settings,
  LibraryEntry manualGame,
  LibraryEntry steamGame,
  LibraryEntry installedGame,
  LibraryEntry installedGame2,
  LibraryEntry untouchedGame,
}) _makeMixedLibrary() {
  final fs = MemLibFs();
  // Manual game folder (no reHLSW marker).
  fs.put('/games/manual-q3/quake3.exe', <int>[1, 2, 3]);
  fs.put('/games/manual-q3/baseq3/pak0.pk3', <int>[4, 5, 6]);

  // reHLSW-installed game folders (have .rehlsw-game marker).
  fs.put('/games/installed-qw/$gameMarker', utf8.encode('quakeworld'));
  fs.put('/games/installed-qw/ezquake.exe', <int>[7, 8, 9]);
  fs.put('/games/installed-qw/id1/pak0.pak', <int>[10, 11, 12]);

  fs.put('/games/installed-et/$gameMarker', utf8.encode('wolfenstein_et'));
  fs.put('/games/installed-et/etl.exe', <int>[16, 17, 18]);

  // Unselected reHLSW-installed game that must never be touched.
  fs.put('/games/untouched-oa/$gameMarker', utf8.encode('openarena'));
  fs.put('/games/untouched-oa/openarena.exe', <int>[13, 14, 15]);

  final manualGame = LibraryEntry(id: 'manual-1')
    ..title = 'Quake 3 Manual'
    ..gameKey = 'quake3'
    ..path = '/games/manual-q3'
    ..exePath = '/games/manual-q3/quake3.exe'
    ..manual = true;

  final steamGame = LibraryEntry(id: 'steam-1')
    ..title = 'Counter-Strike 2'
    ..gameKey = 'counterstrike2'
    ..steamAppId = 730
    ..manual = true;

  final installedGame = LibraryEntry(id: 'installed-1')
    ..title = 'QuakeWorld Installed'
    ..gameKey = 'quakeworld'
    ..path = '/games/installed-qw'
    ..exePath = '/games/installed-qw/ezquake.exe';

  final installedGame2 = LibraryEntry(id: 'installed-2')
    ..title = 'ET Installed'
    ..gameKey = 'wolfenstein_et'
    ..path = '/games/installed-et'
    ..exePath = '/games/installed-et/etl.exe';

  final untouchedGame = LibraryEntry(id: 'untouched-1')
    ..title = 'OpenArena Untouched'
    ..gameKey = 'openarena'
    ..path = '/games/untouched-oa'
    ..exePath = '/games/untouched-oa/openarena.exe';

  final coreLib = Library(fs, '/user')
    ..entries.addAll(<LibraryEntry>[
      manualGame,
      steamGame,
      installedGame,
      installedGame2,
      untouchedGame,
    ]);
  final appLib = AppLibrary(catalog, coreLib, fs: fs);
  final settings = plat.Settings();
  final flows = GamesFlows(appLib, settings, sys: GamesSys(windows: false));

  return (
    fs: fs,
    coreLib: coreLib,
    appLib: appLib,
    flows: flows,
    settings: settings,
    manualGame: manualGame,
    steamGame: steamGame,
    installedGame: installedGame,
    installedGame2: installedGame2,
    untouchedGame: untouchedGame,
  );
}

GameRow _rowOf(LibraryEntry e) => GameRow(id: e.id, gameKey: e.gameKey, title: e.title, version: '', entry: e);

void main() {
  testWidgets('removeMany with mixed selection: clicking Remove from list removes all selected entries and deletes zero files', (t) async {
    final env = _makeMixedLibrary();
    final ctx = await _hostContext(t, env.settings);

    final asked = <(String, String, List<String>)>[];
    final result = await env.flows.removeMany(
      ctx,
      <GameRow>[
        _rowOf(env.manualGame),
        _rowOf(env.steamGame),
        _rowOf(env.installedGame),
        _rowOf(env.installedGame2),
      ],
      (title, text, buttons) async {
        asked.add((title, text, buttons));
        return 'Remove from list';
      },
    );

    expect(result, isTrue);
    expect(asked, hasLength(1));
    expect(asked.single.$1, 'Remove');
    expect(asked.single.$2, contains('Remove 4 games from the list?'));
    expect(asked.single.$2, contains('2 were installed by reHLSW.'));
    expect(asked.single.$2, contains('"Remove from list" keeps all files on disk.'));
    expect(asked.single.$2, contains('"Uninstall" deletes those 2 folders.'));
    expect(asked.single.$2, isNot(contains('installed from the server')));
    expect(asked.single.$3, <String>['Remove from list', 'Uninstall', 'Cancel']);

    // All 4 selected entries removed from library, unselected entry preserved.
    expect(env.coreLib.byId(env.manualGame.id), isNull);
    expect(env.coreLib.byId(env.steamGame.id), isNull);
    expect(env.coreLib.byId(env.installedGame.id), isNull);
    expect(env.coreLib.byId(env.installedGame2.id), isNull);
    expect(env.coreLib.byId(env.untouchedGame.id), isNotNull);

    // Zero files or folders deleted on disk.
    expect(env.fs.exists('/games/manual-q3/quake3.exe'), isTrue);
    expect(env.fs.exists('/games/manual-q3/baseq3/pak0.pk3'), isTrue);
    expect(env.fs.exists('/games/installed-qw/$gameMarker'), isTrue);
    expect(env.fs.exists('/games/installed-qw/ezquake.exe'), isTrue);
    expect(env.fs.exists('/games/installed-qw/id1/pak0.pak'), isTrue);
    expect(env.fs.exists('/games/installed-et/$gameMarker'), isTrue);
    expect(env.fs.exists('/games/installed-et/etl.exe'), isTrue);
    expect(env.fs.exists('/games/untouched-oa/openarena.exe'), isTrue);
  });

  testWidgets('removeMany with mixed selection: clicking Uninstall deletes only reHLSW-installed folders and keeps manual files', (t) async {
    final env = _makeMixedLibrary();
    final ctx = await _hostContext(t, env.settings);

    final asked = <(String, String, List<String>)>[];
    final future = env.flows.removeMany(
      ctx,
      <GameRow>[
        _rowOf(env.manualGame),
        _rowOf(env.steamGame),
        _rowOf(env.installedGame),
        _rowOf(env.installedGame2),
      ],
      (title, text, buttons) async {
        asked.add((title, text, buttons));
        return 'Uninstall';
      },
    );

    // Close the two sequential uninstall progress dialogs (installedGame and installedGame2).
    for (var i = 0; i < 2; i++) {
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('dialog-button:Close')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Close')));
      await t.pumpAndSettle();
    }

    final result = await future;
    expect(result, isTrue);
    expect(asked, hasLength(1));
    expect(asked.single.$3, <String>['Remove from list', 'Uninstall', 'Cancel']);

    // All 4 selected entries removed from library, unselected entry preserved.
    expect(env.coreLib.byId(env.manualGame.id), isNull);
    expect(env.coreLib.byId(env.steamGame.id), isNull);
    expect(env.coreLib.byId(env.installedGame.id), isNull);
    expect(env.coreLib.byId(env.installedGame2.id), isNull);
    expect(env.coreLib.byId(env.untouchedGame.id), isNotNull);

    // Only the reHLSW-installed game folders were deleted.
    expect(env.fs.dirExists('/games/installed-qw'), isFalse);
    expect(env.fs.dirExists('/games/installed-et'), isFalse);

    // Manual game files and unselected game files stay intact.
    expect(env.fs.exists('/games/manual-q3/quake3.exe'), isTrue);
    expect(env.fs.exists('/games/manual-q3/baseq3/pak0.pk3'), isTrue);
    expect(env.fs.exists('/games/untouched-oa/openarena.exe'), isTrue);
  });

  testWidgets('removeMany with mixed selection: Cancel or dismiss leaves all entries and files untouched', (t) async {
    for (final reply in <String>['Cancel', '']) {
      final env = _makeMixedLibrary();
      final ctx = await _hostContext(t, env.settings);

      final result = await env.flows.removeMany(
        ctx,
        <GameRow>[
          _rowOf(env.manualGame),
          _rowOf(env.installedGame),
        ],
        (title, text, buttons) async {
          expect(buttons, <String>['Remove from list', 'Uninstall', 'Cancel']);
          expect(text, contains('1 was installed by reHLSW.'));
          expect(text, contains('"Uninstall" deletes that folder.'));
          return reply;
        },
      );

      expect(result, isFalse);
      expect(env.coreLib.byId(env.manualGame.id), isNotNull);
      expect(env.coreLib.byId(env.installedGame.id), isNotNull);
      expect(env.fs.exists('/games/manual-q3/quake3.exe'), isTrue);
      expect(env.fs.exists('/games/installed-qw/ezquake.exe'), isTrue);
      expect(env.fs.exists('/games/installed-qw/$gameMarker'), isTrue);
    }
  });

  testWidgets('removeMany with only manual and Steam games asks Remove/Cancel and deletes zero files', (t) async {
    final env = _makeMixedLibrary();
    final ctx = await _hostContext(t, env.settings);

    final asked = <(String, String, List<String>)>[];
    final cancelled = await env.flows.removeMany(
      ctx,
      <GameRow>[_rowOf(env.manualGame), _rowOf(env.steamGame)],
      (title, text, buttons) async {
        asked.add((title, text, buttons));
        return 'Cancel';
      },
    );
    expect(cancelled, isFalse);
    expect(asked.single.$3, <String>['Remove', 'Cancel']);
    expect(asked.single.$2, 'Remove 2 games from the list?\nYour files stay where they are.');
    expect(env.coreLib.byId(env.manualGame.id), isNotNull);
    expect(env.coreLib.byId(env.steamGame.id), isNotNull);

    asked.clear();
    final removed = await env.flows.removeMany(
      ctx,
      <GameRow>[_rowOf(env.manualGame), _rowOf(env.steamGame)],
      (title, text, buttons) async {
        asked.add((title, text, buttons));
        return 'Remove';
      },
    );
    expect(removed, isTrue);
    expect(asked.single.$3, <String>['Remove', 'Cancel']);
    expect(env.coreLib.byId(env.manualGame.id), isNull);
    expect(env.coreLib.byId(env.steamGame.id), isNull);
    expect(env.coreLib.byId(env.installedGame.id), isNotNull);
    expect(env.fs.exists('/games/manual-q3/quake3.exe'), isTrue);
    expect(env.fs.exists('/games/manual-q3/baseq3/pak0.pk3'), isTrue);
  });

  testWidgets('single-select remove puts Remove from list first as the safe default for reHLSW-installed games', (t) async {
    final env = _makeMixedLibrary();
    final ctx = await _hostContext(t, env.settings);

    final asked = <(String, String, List<String>)>[];
    final removed = await env.flows.remove(
      ctx,
      _rowOf(env.installedGame),
      (title, text, buttons) async {
        asked.add((title, text, buttons));
        return 'Remove from list';
      },
    );
    expect(removed, isTrue);
    expect(asked.single.$1, 'Uninstall');
    expect(asked.single.$3, <String>['Remove from list', 'Uninstall', 'Cancel']);
    expect(env.coreLib.byId(env.installedGame.id), isNull);
    expect(env.fs.exists('/games/installed-qw/ezquake.exe'), isTrue);
    expect(env.fs.exists('/games/installed-qw/$gameMarker'), isTrue);
  });

  testWidgets('beforeLaunch blocks encrypted Valve client.dll on Xash3D and Steam with a clear dialog, allows unencrypted CS 1.3', (t) async {
    final encrypted = Uint8List(128)
      ..[0x3C] = 0x40
      ..[0x40] = 0x78
      ..[0x41] = 0x56
      ..[0x42] = 0x34
      ..[0x43] = 0x12;
    final plainPe = Uint8List(128)
      ..[0] = 0x4D
      ..[1] = 0x5A;

    final fs = MemLibFs()
      ..put('/mock/games/xash3d/xash3d.exe', plainPe)
      ..put('/mock/games/xash3d/cstrike/cl_dlls/client.dll', encrypted)
      ..put('/mock/games/xash3d/cstrike13/cl_dlls/client.dll', plainPe)
      ..put('/mock/steam/steamapps/common/Half-Life/hl.exe', plainPe)
      ..put('/mock/steam/steamapps/common/Half-Life/cstrike/cl_dlls/client.dll', encrypted);

    final xashCs15 = LibraryEntry(id: '11111111-1111-4111-8111-000000000101')
      ..title = 'Counter-Strike 1.5 (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..exePath = '/mock/games/xash3d/xash3d.exe'
      ..launchOptions = '-game cstrike';
    final xashCs13 = LibraryEntry(id: '11111111-1111-4111-8111-000000000102')
      ..title = 'Counter-Strike 1.3 (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..exePath = '/mock/games/xash3d/xash3d.exe'
      ..launchOptions = '-game cstrike13';
    final steamCs15 = LibraryEntry(id: '11111111-1111-4111-8111-000000000103')
      ..title = 'Counter-Strike 1.5 (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = '/mock/steam/steamapps/common/Half-Life/hl.exe'
      ..launchOptions = '-game cstrike';

    final coreLib = Library(fs, '/user')..entries.addAll([xashCs15, xashCs13, steamCs15]);
    final appLib = AppLibrary(catalog, coreLib, fs: fs);
    final settings = plat.Settings();
    final asked = <(String, String, List<String>)>[];
    final flows = GamesFlows(
      appLib,
      settings,
      sys: GamesSys(
        windows: false,
        linux: false,
        askDialog: (ctx, title, text, buttons) async {
          asked.add((title, text, buttons));
          return 'OK';
        },
      ),
    );
    final ctx = await _hostContext(t, settings);

    expect(await flows.beforeLaunch(ctx, xashCs15), isFalse);
    expect(asked.length, 1);
    expect(asked.last.$1, 'Incompatible mod');
    expect(asked.last.$2, encryptedClientDllXash3dReason);
    expect(asked.last.$3, <String>['OK']);

    expect(await flows.beforeLaunch(ctx, steamCs15), isFalse);
    expect(asked.length, 2);
    expect(asked.last.$1, 'Incompatible mod');
    expect(asked.last.$2, encryptedClientDllSteamReason);
    expect(asked.last.$3, <String>['OK']);

    expect(await flows.beforeLaunch(ctx, xashCs13), isTrue);
    expect(asked.length, 2);
  });

  testWidgets('08 G42c: a start of Xash3D whose library an antivirus program took says so and does not start', (t) async {
    final pe = Uint8List(128)
      ..[0] = 0x4D
      ..[1] = 0x5A;
    final fs = MemLibFs()
      ..put('/mock/games/halflife-xash3d/xash3d.exe', pe)
      ..put('/mock/games/halflife-xash3d/xash.dll', pe)
      ..put('/mock/games/halflife-xash3d/$gameMarker', utf8.encode('halflife_xash3d'));
    final mod = LibraryEntry(id: '11111111-1111-4111-8111-000000000201')
      ..title = 'Adrenaline Gamer 6.6'
      ..gameKey = 'halflife_xash3d'
      ..exePath = '/mock/games/halflife-xash3d/xash3d.exe'
      ..launchOptions = '-game ag';
    final coreLib = Library(fs, '/user')..entries.add(mod);
    final appLib = AppLibrary(catalog, coreLib, fs: fs);
    final settings = plat.Settings();
    final asked = <(String, String, List<String>)>[];
    final flows = GamesFlows(
      appLib,
      settings,
      sys: GamesSys(
        windows: false,
        linux: false,
        askDialog: (ctx, title, text, buttons) async {
          asked.add((title, text, buttons));
          return 'OK';
        },
      ),
    );
    final ctx = await _hostContext(t, settings);

    expect(await flows.beforeLaunch(ctx, mod), isFalse);
    expect(asked.single.$1, 'File missing');
    expect(asked.single.$2, missingLibraryReason('filesystem_stdio.dll', '/mock/games/halflife-xash3d'));
    expect(asked.single.$3, <String>['OK']);

    fs.put('/mock/games/halflife-xash3d/filesystem_stdio.dll', pe);
    expect(await flows.beforeLaunch(ctx, mod), isTrue);
    expect(asked, hasLength(1));
  });

  testWidgets('remove refuses entry when folder or gameKey job is running and succeeds after release', (t) async {
    final env = _makeMixedLibrary();
    final ctx = await _hostContext(t, env.settings);

    // Hold folder lock on installedGame.
    final folderJob = <String>[RunningJobs.folder(env.installedGame.path)];
    expect(RunningJobs.take(env.coreLib, folderJob), isTrue);
    final asked = <(String, String, List<String>)>[];
    expect(
      await env.flows.remove(ctx, _rowOf(env.installedGame), (title, text, buttons) async {
        asked.add((title, text, buttons));
        return 'OK';
      }),
      isFalse,
    );
    expect(asked, hasLength(1));
    expect(asked.single.$2, '${env.installedGame.title} is being installed or removed. Wait until it is done.');
    expect(asked.single.$3, <String>['OK']);
    expect(env.coreLib.byId(env.installedGame.id), isNotNull);
    RunningJobs.release(env.coreLib, folderJob);

    // Hold gameKey lock on manualGame.
    final gameJob = <String>[RunningJobs.game(env.manualGame.gameKey)];
    expect(RunningJobs.take(env.coreLib, gameJob), isTrue);
    asked.clear();
    expect(
      await env.flows.remove(ctx, _rowOf(env.manualGame), (title, text, buttons) async {
        asked.add((title, text, buttons));
        return 'OK';
      }),
      isFalse,
    );
    expect(asked, hasLength(1));
    expect(asked.single.$2, '${env.manualGame.title} is being installed or removed. Wait until it is done.');
    expect(env.coreLib.byId(env.manualGame.id), isNotNull);
    RunningJobs.release(env.coreLib, gameJob);

    // Once released, removal succeeds.
    expect(
      await env.flows.remove(ctx, _rowOf(env.manualGame), (title, text, buttons) async => 'Remove'),
      isTrue,
    );
    expect(env.coreLib.byId(env.manualGame.id), isNull);
  });

  testWidgets('removeMany refuses removal when any selected entry has a running job before or during prompt', (t) async {
    final env = _makeMixedLibrary();
    final ctx = await _hostContext(t, env.settings);

    // Pre-existing gameKey lock blocks batch up front without touching any entry.
    final gameJob = <String>[RunningJobs.game(env.installedGame.gameKey)];
    expect(RunningJobs.take(env.coreLib, gameJob), isTrue);
    final asked = <(String, String, List<String>)>[];
    expect(
      await env.flows.removeMany(
        ctx,
        <GameRow>[_rowOf(env.manualGame), _rowOf(env.installedGame)],
        (title, text, buttons) async {
          asked.add((title, text, buttons));
          return 'OK';
        },
      ),
      isFalse,
    );
    expect(asked, hasLength(1));
    expect(asked.single.$2, '${env.installedGame.title} is being installed or removed. Wait until it is done.');
    expect(env.coreLib.byId(env.manualGame.id), isNotNull);
    expect(env.coreLib.byId(env.installedGame.id), isNotNull);
    RunningJobs.release(env.coreLib, gameJob);

    // Lock acquired while the confirmation prompt is open protects that entry inside the loop.
    final folderJob = <String>[RunningJobs.folder(env.installedGame.path)];
    asked.clear();
    final result = await env.flows.removeMany(
      ctx,
      <GameRow>[_rowOf(env.manualGame), _rowOf(env.installedGame)],
      (title, text, buttons) async {
        asked.add((title, text, buttons));
        if (asked.length == 1) {
          RunningJobs.take(env.coreLib, folderJob);
          return 'Remove from list';
        }
        return 'OK';
      },
    );
    RunningJobs.release(env.coreLib, folderJob);
    expect(result, isTrue);
    expect(asked, hasLength(2));
    expect(asked.last.$2, '${env.installedGame.title} is being installed or removed. Wait until it is done.');
    expect(env.coreLib.byId(env.manualGame.id), isNull);
    expect(env.coreLib.byId(env.installedGame.id), isNotNull);
  });
}
