// Games dialogs (08 GD1 to GD13) through the real widgets: what each button does, what each dialog writes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/launch.dart' show launchEntry;
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/dialog_old.dart' show OldNote, OldOptionList;
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw/ui/window/window_frame.dart' show ClassicResizeGripPainter;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'install_test.dart' show FakeDl, makeZip, sha;
import 'support.dart';

/// HTTP that never answers: nothing leaves this computer in these tests.
class NeverDl implements DownloadTransport {
  final List<String> asked = [];
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) {
    asked.add(url);
    return Completer<DownloadResponse?>().future;
  }
}

AppLibrary library({List<LibraryEntry> entries = const [], DownloadTransport? transport, MemLibFs? fs}) {
  final mem = fs ?? MemLibFs();
  final lib = Library(mem, '/user')..entries.addAll(entries);
  return AppLibrary(
    catalog,
    lib,
    clients: loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'windows'),
    fs: mem,
    transport: transport ?? NeverDl(),
    redist: readRedistCatalog(File('../data/redist/redist.yml').readAsStringSync()),
  );
}

RehlswColors _lookColors(String look) => switch (look) {
  're' => RehlswColors.dark,
  're-light' => RehlswColors.bright,
  _ => classicSkinThemes['$look Original']!,
};

Future<BuildContext> _skinHost(WidgetTester t, String look, {Size size = const Size(1000, 900)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  final child = Overlay(
    initialEntries: [
      OverlayEntry(
        builder: (c) {
          ctx = c;
          return const SizedBox.expand();
        },
      ),
    ],
  );
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: _lookColors(look),
        metrics: RehlswMetrics.design,
        child: child,
      ),
    ),
  );
  return ctx;
}

const String q3Id = '11111111-2222-4333-8444-000000000001';
const String handId = '11111111-2222-4333-8444-000000000002';

Future<BuildContext> host(WidgetTester t, {Size size = const Size(1000, 800)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: RehlswColors.dark,
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (c) {
                ctx = c;
                return const SizedBox.expand();
              },
            ),
          ],
        ),
      ),
    ),
  );
  return ctx;
}

Finder button(String label) => find.byKey(ValueKey<String>('dialog-button:$label'));

void main() {
  testWidgets('GD1 Rename: OK keeps the own name, an empty name restores the original, Cancel changes nothing', (t) async {
    final ctx = await host(t);
    final lib = Library(MemLibFs(), '/user');
    final e = LibraryEntry(id: q3Id)..title = 'Quake 3 Arena';
    lib.entries.add(e);
    var r = showRename(ctx, lib, e);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:rename')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey<String>('rename:field')), 'Q3 LAN');
    await t.tap(button('OK'));
    await t.pumpAndSettle();
    expect(await r, isTrue);
    expect(lib.shownTitle(e), 'Q3 LAN');
    r = showRename(ctx, lib, e);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey<String>('rename:field')), 'Other');
    await t.tap(button('Cancel'));
    await t.pumpAndSettle();
    expect((await r, lib.shownTitle(e)), (false, 'Q3 LAN'));
    r = showRename(ctx, lib, e);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey<String>('rename:field')), '');
    await t.tap(button('OK'));
    await t.pumpAndSettle();
    expect((await r, lib.shownTitle(e), lib.isRenamed(q3Id)), (true, 'Quake 3 Arena', false));
  });

  testWidgets('GD2 the join\'s launcher question opens How to start with Remember my choice; the choice is kept', (t) async {
    final ctx = await host(t);
    final kept = <String>[];
    final ui = AppJoinUi(() => ctx, iconOf: (_) => '')..rememberStart = (g, m) => kept.add('$g=$m');
    final r = ui.ask('How to start Arma 3?', 'Start Arma 3 directly or open its launcher?', const ['Directly', 'Launcher', 'Cancel']);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:launcher')), findsOneWidget);
    expect(find.text('Directly: Arma 3 starts and joins this server.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('launcher:remember')));
    await t.pump();
    await t.tap(button('Launcher'));
    await t.pumpAndSettle();
    expect(await r, 'Launcher');
    expect(kept, ['Arma 3=launcher']);
    // not remembered: nothing kept; Cancel answers Cancel
    final c = ui.ask('How to start Arma 3?', '', const ['Directly', 'Launcher', 'Cancel']);
    await t.pumpAndSettle();
    await t.tap(button('Cancel'));
    await t.pumpAndSettle();
    expect((await c, kept.length), ('Cancel', 1));
  });

  testWidgets('07 J13f Version not supported: the text, Remember my choice, Start anyway, Choose other version, Cancel', (t) async {
    final ctx = await host(t);
    final ui = AppJoinUi(() => ctx, iconOf: (_) => '');
    const text = 'This version (Half-Life (Steam)) does not support 1.1.1.0 (P46) servers.';
    const buttons = ['Start anyway', 'Choose other version', 'Cancel'];
    var r = ui.askRemember('Version not supported', text, buttons);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:version-question')), findsOneWidget);
    expect(find.text(text), findsOneWidget);
    for (final b in buttons) {
      expect(find.byKey(ValueKey<String>('version:$b')), findsOneWidget, reason: b);
    }
    await t.tap(find.byKey(const ValueKey<String>('version:remember')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('version:Start anyway')));
    await t.pumpAndSettle();
    expect(await r, ('Start anyway', true));
    r = ui.askRemember('Version not supported', text, buttons);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('version:Choose other version')));
    await t.pumpAndSettle();
    expect(await r, ('Choose other version', false));
    r = ui.askRemember('Version not supported', text, buttons);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('version:remember')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('version:Cancel')));
    await t.pumpAndSettle();
    expect(await r, ('Cancel', false), reason: 'Cancel never remembers');
  });

  testWidgets('GD3 New game: a missing name is said in red; a good game goes to add', (t) async {
    final ctx = await host(t);
    final added = <GameDef>[];
    final r = showNewGame(ctx, catalog, add: (g) {
      added.add(g);
      return null;
    });
    await t.pumpAndSettle();
    await t.tap(button('Add game'));
    await t.pump();
    expect(find.text('Please enter a name.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey<String>('new-game:name')), 'Old Mod');
    await t.enterText(find.byKey(const ValueKey<String>('new-game:extra')), 'oldmod');
    await t.tap(button('Add game'));
    await t.pumpAndSettle();
    await r;
    expect(added.single.key, 'oldmod');
    expect((added.single.family, added.single.onlineSource, added.single.folders?.join()), ('goldsrc', 'won2', 'oldmod'));
  });

  testWidgets('GD5 official install: ticks change the plan, a refused folder is said, Install gives the folder; another client reopens', (t) async {
    final ctx = await host(t, size: const Size(1000, 900));
    final plan = InstallPlan(catalog.byKey('quake3')!, library().clientsOf('quake3'));
    var refuse = true;
    final r = showOfficialInstall(ctx, plan, target: '/mock/games/Quake3Arena', free: (_) => '9 GB free', check: (p) => refuse ? 'The folder Quake3Arena already has other files. Choose another folder.' : null);
    await t.pumpAndSettle();
    expect(find.text('Looking up the newest release ...'), findsOneWidget);
    expect(find.text('9 GB free'), findsOneWidget);
    final defrag = plan.extras.indexWhere((e) => e.name == 'DeFRaG 1.91.31');
    expect(plan.ticked.contains(defrag), isFalse);
    await t.tap(find.byKey(const ValueKey<String>('official:extra:DeFRaG 1.91.31')));
    await t.pump();
    expect(plan.ticked.contains(defrag), isTrue);
    await t.tap(button('Install'));
    await t.pump();
    expect(find.text('The folder Quake3Arena already has other files. Choose another folder.'), findsOneWidget);
    // CNQ3: the window comes again with its own extras
    await t.tap(find.byKey(const ValueKey<String>('official:client:CNQ3')));
    await t.pumpAndSettle();
    expect(plan.manifest.name, 'CNQ3');
    expect(find.byKey(const ValueKey<String>('official:extra:CPMA 1.53')), findsOneWidget);
    refuse = false;
    await t.tap(button('Install'));
    await t.pumpAndSettle();
    expect(await r, '/mock/games/Quake3Arena');
  });

  testWidgets('GD6 License: the text when loaded, I Disagree says no', (t) async {
    final ctx = await host(t);
    final text = Completer<List<String>>();
    final r = showLicense(ctx, 'id Software EULA', text.future);
    await t.pumpAndSettle();
    expect(find.text('Loading the license ...'), findsOneWidget);
    text.complete(['1. Grant of License', 'You may play.']);
    await t.pumpAndSettle();
    expect(find.text('You may play.'), findsOneWidget);
    await t.tap(button('I Disagree'));
    await t.pumpAndSettle();
    expect(await r, isFalse);
  });

  testWidgets('GD8 progress: status and log follow the job, Cancel stops it, Close when done', (t) async {
    final ctx = await host(t);
    final job = JobState()..host = 'github.com';
    final r = showProgress(ctx, 'QuakeWorld', job);
    await t.pumpAndSettle();
    expect(find.text('Installing QuakeWorld'), findsOneWidget);
    job
      ..step('Downloading ezQuake ...', 0.4, detail: '12.4 / 45.0 MB (8.2 MB/s)')
      ..say('Textures: no file', error: true);
    await t.pump();
    expect(find.text('Downloading ezQuake ...'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('progress:detail')), findsOneWidget);
    expect(find.text('12.4 / 45.0 MB (8.2 MB/s)'), findsOneWidget);
    expect(find.text('Textures: no file'), findsOneWidget);
    // Transfer detail stays below the progress bar and above the action buttons.
    final barRect = t.getRect(find.byKey(const ValueKey<String>('progress:bar')));
    final detailRect = t.getRect(find.byKey(const ValueKey<String>('progress:detail')));
    final cancelRect = t.getRect(button('Cancel'));
    expect(detailRect.top, greaterThanOrEqualTo(barRect.bottom));
    expect(detailRect.bottom, lessThanOrEqualTo(cancelRect.top));
    await t.tap(button('Cancel'));
    expect(job.cancelled, isTrue);
    job.finish();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('progress:detail')), findsNothing);
    expect(button('Cancel'), findsNothing);
    await t.tap(button('Close'));
    await t.pumpAndSettle();
    await r;
    expect(find.text('Installing QuakeWorld'), findsNothing);
  });

  testWidgets('GD8a UX-10 Esc and the title bar close follow the button: Cancel while the job runs, Close when it is done', (t) async {
    final ctx = await host(t);
    final job = JobState()..host = 'github.com';
    final r = showProgress(ctx, 'QuakeWorld', job);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(job.cancelled, isTrue, reason: 'Esc while it runs is Cancel');
    expect(find.text('Installing QuakeWorld'), findsOneWidget, reason: 'the window stays and tells how it ended');
    job.finish();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Installing QuakeWorld'), findsNothing, reason: 'Esc when done is Close');
    await r;
    // Moving library, ended with a problem: the title bar's close button closes it
    final move = JobState();
    final m = showMoveLibrary(ctx, move);
    await t.pumpAndSettle();
    move.finish(problem: 'The folder is in use.');
    await t.pump();
    expect(find.text('Moving library'), findsOneWidget, reason: 'a move that ended with a problem stays to tell it');
    final closeButtons = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_CaptionButton');
    expect(closeButtons, findsOneWidget);
    await t.tap(closeButtons);
    await t.pumpAndSettle();
    expect(find.text('Moving library'), findsNothing, reason: 'the close button when done is Close');
    await m;
  });

  testWidgets('GD10 Install log: Copy to clipboard holds the problem and every line', (t) async {
    final ctx = await host(t);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') {
        copied = (c.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final job = JobState()
      ..say('12:00:01 Download started')
      ..say('12:00:09 Connection lost', error: true);
    unawaited(showProblemLog(ctx, 'QuakeWorld', 'The download stopped.', job));
    await t.pumpAndSettle();
    expect(find.text('Install log - QuakeWorld'), findsOneWidget);
    await t.tap(button('Copy to clipboard'));
    await t.pump();
    expect(copied, 'The download stopped.\r\n12:00:01 Download started\r\n12:00:09 Connection lost');
  });

  testWidgets('GD11 Moving library: Cancel asks the job to stop', (t) async {
    final ctx = await host(t);
    final job = JobState();
    unawaited(showMoveLibrary(ctx, job));
    await t.pumpAndSettle();
    await t.tap(button('Cancel'));
    expect(job.cancelled, isTrue);
  });

  testWidgets('GD13 Missing component: each runtime with its size; Install runs them in order, a failure is said; Do not ask again is kept', (t) async {
    final ctx = await host(t);
    final cat = library();
    final dx9 = cat.redist['directx9']!;
    final second = RedistEntry(
      key: 'extra1',
      name: 'Extra Runtime',
      url: 'https://download.microsoft.com/download/extra1.exe',
      sha256: 'a' * 64,
      size: 512 * 1024,
      signer: 'Microsoft Corporation',
      check: const ['extra1.dll'],
      page: 'https://www.microsoft.com/download/',
    );
    final two = [dx9, second];
    final ran = <String>[];
    bool? skip;
    var fail = true;
    final r = showRedist(
      ctx,
      'Call of Duty 4',
      two,
      install: (e, report, _) async {
        ran.add(e.key);
        report('Downloading...', 0.5);
        return fail && e.key == 'extra1' ? 'The signature is not the expected one.' : null;
      },
      remember: (s) => skip = s,
    );
    await t.pumpAndSettle();
    expect(find.text('${two[0].name}  (${formatSize(two[0].size)})'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('redist:skip')));
    await t.pump();
    await t.tap(button('Install'));
    await t.pumpAndSettle();
    expect(ran, ['directx9', 'extra1']);
    expect(find.text('${two[1].name}: The signature is not the expected one.'), findsOneWidget);
    expect(skip, isTrue);
    fail = false;
    await t.tap(button('Install'));
    await t.pumpAndSettle();
    expect(await r, 'install');
  });

  testWidgets('Games window: Rename..., Duplicate, Remove from library and Install Client... do their work', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(800, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final dl = NeverDl();
    final lib = library(transport: dl, entries: [
      LibraryEntry(id: q3Id)
        ..title = 'Quake 3 Arena'
        ..exePath = '/mock/games/quake3/quake3'
        ..gameKey = 'quake3',
      LibraryEntry(id: handId)
        ..title = 'Counter-Strike 2'
        ..gameKey = 'counterstrike2'
        ..steamAppId = 730
        ..manual = true,
    ]);
    final settings = plat.Settings();
    final flows = GamesFlows(lib, settings, sys: GamesSys(windows: false));
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => GamesWindow(library: lib, ui: UiSettings(settings), flows: flows, iconOf: (k, [mod = '', entry = '']) => k, actions: gamesActions(lib, FakeLauncher(), findServers: (_) {})),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    Future<void> menu(String row, String entry) async {
      await t.tap(find.text(row).first, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey<String>('games-menu:$entry')));
      await t.pumpAndSettle();
    }

    await menu('Quake 3 Arena', 'Duplicate');
    expect(find.text('Quake 3 Arena (copy)'), findsOneWidget);
    await menu('Quake 3 Arena (copy)', 'Rename...');
    await t.enterText(find.byKey(const ValueKey<String>('rename:field')), 'Q3 second');
    await t.tap(button('OK'));
    await t.pumpAndSettle();
    expect(find.text('Q3 second'), findsOneWidget);
    // a game added by hand only leaves the list (G2): asked first
    await menu('Counter-Strike 2', 'Remove from library');
    expect(find.textContaining('No file is deleted.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('join-button:Remove')));
    await t.pumpAndSettle();
    expect(find.text('Counter-Strike 2'), findsNothing);
    expect(lib.lib.byId(handId), isNull);
    // Install Client...: the official install of the game's free client; its release facts asked (a fake that never answers)
    await menu('Quake 3 Arena', 'Install Client...');
    expect(find.byKey(const ValueKey<String>('dialog:official')), findsOneWidget);
    expect(dl.asked.where((u) => u.startsWith('https://files.ioquake3.org/')), isNotEmpty);
    expect(dl.asked.where((u) => u.startsWith('https://api.github.com/repos/')), isEmpty);
    await t.tap(find.byKey(const ValueKey<String>('official:client:Quake3e')));
    await t.pumpAndSettle();
    expect(dl.asked.where((u) => u.startsWith('https://github.com/ec-/Quake3e/releases/download/2026-10-14/')), isNotEmpty);
    await t.tap(button('Cancel'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:official')), findsNothing);
    expect(lib.lib.entries.length, 2);
  });

  testWidgets('double-clicking a manual-client install (Xash3D without xash3d.exe) opens actionable missing-exe dialog; recovers once placed', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(800, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final fs = MemLibFs()..put('/mock/games/halflife-xash3d/valve/halflife.wad', utf8.encode('WAD3'));
    final xash = LibraryEntry(id: '11111111-2222-4333-8444-000000000077')
      ..title = 'Half-Life (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..path = '/mock/games/halflife-xash3d'
      ..clientName = 'Xash3D FWGS';
    final lib = library(entries: [xash], fs: fs);
    final launcher = FakeLauncher();
    final openedFolders = <String>[];
    final openedPages = <String>[];
    final settings = plat.Settings();
    final flows = GamesFlows(
      lib,
      settings,
      sys: GamesSys(windows: true, openFolder: openedFolders.add, openPage: openedPages.add),
    );
    final baseActions = gamesActions(lib, launcher, findServers: (_) {});
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => GamesWindow(
                  library: lib,
                  ui: UiSettings(settings),
                  flows: flows,
                  iconOf: (k, [mod = '', entry = '']) => k,
                  actions: GamesActions(
                    launch: (r) async => r.entry == null ? null : launchEntry(lib, launcher, r.entry!, windows: true),
                    findServers: baseActions.findServers,
                    remove: baseActions.remove,
                    openLocation: baseActions.openLocation,
                    pickExe: baseActions.pickExe,
                    configure: baseActions.configure,
                    masterServers: baseActions.masterServers,
                    pickGameFile: baseActions.pickGameFile,
                    pickFolder: baseActions.pickFolder,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();

    // Row renders Half-Life + Xash3D FWGS (never duplicate Half-Life (Xash3D)).
    expect(find.byKey(const ValueKey<String>('game-row:Half-Life')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('game-row:Half-Life (Xash3D)')), findsNothing);

    // Double-click opens actionable missing-exe dialog.
    final rowAt = t.getCenter(find.byKey(const ValueKey<String>('game-row:Half-Life')));
    await t.tapAt(rowAt);
    await t.pump(const Duration(milliseconds: 100));
    await t.tapAt(rowAt);
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('dialog:missing-exe')), findsOneWidget);
    expect(find.text('xash3d.exe was not found in /mock/games/halflife-xash3d.'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('missing-exe:link')), findsOneWidget);
    expect(launcher.started, isEmpty);

    await t.tap(find.byKey(const ValueKey<String>('missing-exe:link')));
    await t.pump();
    expect(openedPages, ['https://github.com/FWGS/xash3d-fwgs/releases']);

    await t.tap(button('Open folder'));
    await t.pump();
    expect(openedFolders, ['/mock/games/halflife-xash3d']);

    await t.tap(button('Close'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:missing-exe')), findsNothing);

    // Once xash3d.exe is placed into the install folder, double-click recovers exePath and launches.
    fs.put('/mock/games/halflife-xash3d/xash3d.exe', const <int>[0x4D, 0x5A, 0x90, 0x00]);
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(rowAt);
    await t.pump(const Duration(milliseconds: 100));
    await t.tapAt(rowAt);
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('dialog:missing-exe')), findsNothing);
    expect(xash.exePath, '/mock/games/halflife-xash3d/xash3d.exe');
    expect(launcher.started.single.file, '/mock/games/halflife-xash3d/xash3d.exe');
  });

  testWidgets('double-clicking a game whose configured exe was deleted shows missing-exe dialog', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(800, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final fs = MemLibFs()..put('/mock/games/quake3/baseq3/pak0.pk3', const <int>[1, 2, 3]);
    final q3 = LibraryEntry(id: q3Id)
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..path = '/mock/games/quake3'
      ..exePath = '/mock/games/quake3/quake3e.exe'
      ..clientName = 'Quake3e';
    final lib = library(entries: [q3], fs: fs);
    final launcher = FakeLauncher();
    final openedFolders = <String>[];
    final settings = plat.Settings();
    final flows = GamesFlows(lib, settings, sys: GamesSys(windows: true, openFolder: openedFolders.add, openPage: (_) {}));
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => GamesWindow(
                  library: lib,
                  ui: UiSettings(settings),
                  flows: flows,
                  iconOf: (k, [mod = '', entry = '']) => k,
                  actions: gamesActions(lib, launcher, findServers: (_) {}),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();

    final q3At = t.getCenter(find.byKey(const ValueKey<String>('game-row:Quake 3 Arena')));
    await t.tapAt(q3At);
    await t.pump(const Duration(milliseconds: 100));
    await t.tapAt(q3At);
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('dialog:missing-exe')), findsOneWidget);
    expect(find.text('quake3e.exe was not found in /mock/games/quake3.'), findsOneWidget);
    expect(button('Open folder'), findsOneWidget);
    expect(button('Close'), findsOneWidget);
    expect(launcher.started, isEmpty);

    await t.tap(button('Open folder'));
    await t.pump();
    expect(openedFolders, ['/mock/games/quake3']);

    await t.tap(button('Close'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:missing-exe')), findsNothing);
  });

  group('Install completion screen across all skins', () {
    for (final look in const <String>['re', 're-light', '2003']) {
      testWidgets('$look: launchable completion shows Launch + Close, invokes launch on click, no overlap', (t) async {
        final ctx = await _skinHost(t, look);
        var launched = 0;
        final job = JobState()
          ..host = 'github.com'
          ..hostUrl = 'https://github.com/QW-Group/ezquake-source/releases/tag/3.6.9'
          ..say('Installed.')
          ..finish();
        final completion = ValueNotifier<InstallCompletion?>(
          InstallCompletion(
            headline: 'ezQuake installed',
            folder: '/mock/games/quakeworld',
            canLaunch: true,
            onLaunch: () => launched++,
          ),
        );
        addTearDown(completion.dispose);

        final closed = showProgress(ctx, 'QuakeWorld', job, openPage: (_) {}, completion: completion);
        await t.pumpAndSettle();

        expect(button('Launch'), findsOneWidget, reason: look);
        expect(button('Close'), findsOneWidget, reason: look);
        expect(button('Cancel'), findsNothing, reason: look);
        expect(find.byKey(const ValueKey<String>('progress:folder')), findsOneWidget, reason: look);

        final barRect = t.getRect(find.byKey(const ValueKey<String>('progress:bar')));
        final folderRect = t.getRect(find.byKey(const ValueKey<String>('progress:folder')));
        final launchRect = t.getRect(button('Launch'));
        final closeRect = t.getRect(button('Close'));
        final hostRect = t.getRect(find.byKey(const ValueKey<String>('dialog:host')));
        expect(folderRect.top, greaterThanOrEqualTo(barRect.bottom), reason: '$look folder below bar');
        expect(launchRect.right, lessThanOrEqualTo(closeRect.left), reason: '$look Launch left of Close');
        expect(launchRect.bottom, lessThanOrEqualTo(hostRect.top), reason: '$look buttons above host');

        await t.tap(button('Launch'));
        await t.pumpAndSettle();
        await closed;
        expect(launched, 1, reason: '$look clicking Launch launches immediately');
        expect(find.byKey(const ValueKey<String>('dialog:progress')), findsNothing, reason: look);
      });

      testWidgets('$look: manual-exe completion (Xash3D Windows) shows note, release link, Open folder + Close, no Launch', (t) async {
        final ctx = await _skinHost(t, look);
        var folders = 0;
        final pages = <String>[];
        final job = JobState()
          ..host = 'github.com'
          ..hostUrl = 'https://github.com/FWGS/xash3d-fwgs/releases'
          ..say('Installed.')
          ..finish();
        final completion = ValueNotifier<InstallCompletion?>(
          const InstallCompletion(
            headline: 'Xash3D FWGS installed',
            folder: '/mock/games/halflife-xash3d',
            canLaunch: false,
            showOpenFolder: true,
            note: 'Place xash3d.exe from the FWGS release into this folder.',
            releaseUrl: 'https://github.com/FWGS/xash3d-fwgs/releases',
          ),
        );
        addTearDown(completion.dispose);

        final closed = showProgress(
          ctx,
          'Half-Life',
          job,
          openFolder: () => folders++,
          openPage: pages.add,
          completion: completion,
        );
        await t.pumpAndSettle();

        expect(button('Launch'), findsNothing, reason: '$look no broken Launch button');
        expect(button('Open folder'), findsOneWidget, reason: look);
        expect(button('Close'), findsOneWidget, reason: look);
        expect(find.byKey(const ValueKey<String>('progress:manual-note')), findsOneWidget, reason: look);
        expect(find.byKey(const ValueKey<String>('progress:release-link')), findsOneWidget, reason: look);

        final noteRect = t.getRect(find.byKey(const ValueKey<String>('progress:manual-note')));
        final linkRect = t.getRect(find.byKey(const ValueKey<String>('progress:release-link')));
        final openRect = t.getRect(button('Open folder'));
        final closeRect = t.getRect(button('Close'));
        final hostRect = t.getRect(find.byKey(const ValueKey<String>('dialog:host')));
        final logRect = t.getRect(find.byKey(const ValueKey<String>('progress:log')));
        expect(linkRect.top, greaterThanOrEqualTo(noteRect.bottom), reason: '$look link below note');
        expect(openRect.top, greaterThanOrEqualTo(linkRect.bottom), reason: '$look buttons below link');
        expect(openRect.right, lessThanOrEqualTo(closeRect.left), reason: '$look Open folder left of Close');
        expect(openRect.bottom, lessThanOrEqualTo(hostRect.top), reason: '$look buttons above host');
        expect(logRect.top, greaterThanOrEqualTo(hostRect.bottom), reason: '$look log below host');

        await t.tap(find.byKey(const ValueKey<String>('progress:release-link')));
        await t.pump();
        expect(pages, ['https://github.com/FWGS/xash3d-fwgs/releases'], reason: look);

        await t.tap(button('Open folder'));
        await t.pump();
        expect(folders, 1, reason: look);

        await t.tap(button('Close'));
        await t.pumpAndSettle();
        await closed;
        expect(find.byKey(const ValueKey<String>('dialog:progress')), findsNothing, reason: look);
      });
    }
  });

  testWidgets('GamesFlows.install stays open in completion state and Launch triggers onLaunch immediately', (t) async {
    final prevPrep = GamesFlows.preparingTime;
    GamesFlows.preparingTime = Duration.zero;
    addTearDown(() => GamesFlows.preparingTime = prevPrep);

    final ctx = await host(t, size: const Size(1000, 900));
    final zip = makeZip([
      ('ezquake.exe', const <int>[0x4D, 0x5A, 0x90, 0x00], false),
    ]);
    final yml = '''
game: quakeworld
name: ezQuake
exe: ezquake.exe
items:
  - name: ezQuake
    url: https://github.com/QW-Group/ezquake-source/releases/download/3.6.9/ezQuake-windows-x64.zip
    sha256: ${sha(zip)}
    required: yes
''';
    const ezDlUrl = 'https://github.com/QW-Group/ezquake-source/releases/download/3.6.9/ezQuake-windows-x64.zip';
    final releaseJson = utf8.encode(jsonEncode({
      'tag_name': '3.6.9',
      'published_at': '2026-12-01T00:00:00Z',
      'assets': [
        {
          'name': 'ezQuake-windows-x64.zip',
          'size': zip.length,
          'browser_download_url': ezDlUrl,
          'digest': 'sha256:${sha(zip)}',
        },
      ],
    }));
    final dl = FakeDl()
      ..file('https://api.github.com/repos/QW-Group/ezquake-source/releases/tags/3.6.9', releaseJson)
      ..file(ezDlUrl, zip);
    final fs = MemLibFs();
    final lib = AppLibrary(
      catalog,
      Library(fs, '/user'),
      clients: parseManifests(yml, 'quakeworld.yml', 'windows'),
      fs: fs,
      transport: dl,
    );
    final launched = <LibraryEntry>[];
    final flows = GamesFlows(
      lib,
      plat.Settings(),
      sys: GamesSys(windows: true, openFolder: (_) {}, openPage: (_) {}),
    );

    final pending = flows.install(ctx, 'quakeworld', onLaunch: launched.add);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:official')), findsOneWidget);

    await t.tap(button('Install'));
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 120));
    }
    await t.pumpAndSettle();

    // Progress dialog stays open in completion state with Launch + Close.
    expect(find.byKey(const ValueKey<String>('dialog:progress')), findsOneWidget);
    expect(find.text('ezQuake installed'), findsOneWidget);
    expect(button('Launch'), findsOneWidget);
    expect(button('Close'), findsOneWidget);
    expect(launched, isEmpty);

    await t.tap(button('Launch'));
    await t.pumpAndSettle();
    final installed = await pending;
    expect(installed, isNotNull);
    expect(launched.single.id, installed!.id);
    expect(find.byKey(const ValueKey<String>('dialog:progress')), findsNothing);
  });

  testWidgets('GamesFlows.install for open-folder zip client offers Launch and Open folder buttons', (t) async {
    final prevPrep = GamesFlows.preparingTime;
    GamesFlows.preparingTime = Duration.zero;
    addTearDown(() => GamesFlows.preparingTime = prevPrep);

    final ctx = await host(t, size: const Size(1000, 900));
    final q3Zip = makeZip([
      ('quake3e.x64.exe', const <int>[0x4D, 0x5A, 0x90, 0x00], false),
      ('baseq3/extras.pk3', utf8.encode('PK3'), false),
    ]);
    const q3DlUrl = 'https://github.com/ec-/Quake3e/releases/download/2026-10-14/quake3e-windows-x86_64.zip';
    final yml = '''
game: quake3
open-folder: yes
name: Quake3e
exe: quake3e.x64.exe
items:
  - name: Quake3e
    url: $q3DlUrl
    sha256: ${sha(q3Zip)}
    required: yes
''';
    final dl = FakeDl()..file(q3DlUrl, q3Zip);
    final fs = MemLibFs();
    final lib = AppLibrary(
      catalog,
      Library(fs, '/user'),
      clients: parseManifests(yml, 'quake3.yml', 'windows'),
      fs: fs,
      transport: dl,
    );
    final openedFolders = <String>[];
    final openedPages = <String>[];
    final launched = <LibraryEntry>[];
    final flows = GamesFlows(
      lib,
      plat.Settings()..set('games.installRoot', '/mock/games'),
      sys: GamesSys(
        windows: true,
        openFolder: openedFolders.add,
        openPage: openedPages.add,
      ),
    );

    final pending = flows.install(ctx, 'quake3', onLaunch: launched.add);
    await t.pumpAndSettle();
    await t.tap(button('Install'));
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 120));
    }
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('dialog:progress')), findsOneWidget);
    expect(find.text('Quake3e installed'), findsOneWidget);
    expect(button('Launch'), findsOneWidget);
    expect(button('Open folder'), findsOneWidget);
    expect(button('Close'), findsOneWidget);

    await t.tap(button('Open folder'));
    await t.pump();
    expect(openedFolders, ['/mock/games/Quake3Arena']);

    await t.tap(button('Launch'));
    await t.pumpAndSettle();
    final installed = await pending;
    expect(installed, isNotNull);
    expect(installed!.exePath, '/mock/games/Quake3Arena/quake3e.x64.exe');
    expect(launched.single.id, installed.id);
    expect(find.byKey(const ValueKey<String>('dialog:progress')), findsNothing);
  });

  group('Install - Counter-Strike 1.6 responsive layout and resizing', () {
    const notice0 = 'Open-source engine only, needs valve/ and cstrike/ from your Steam or retail copy';
    const notice1 = 'Download Xash3D FWGS and CS16Client from GitHub releases (rolling builds)';

    for (final look in const <String>['re', 're-light', '2003']) {
      testWidgets('$look: wraps notice text inside dialog bounds and resizes larger/smaller with zero overflow', (t) async {
        final ctx = await _skinHost(t, look, size: const Size(1000, 900));
        final lib = library();
        final plan = InstallPlan(
          lib.catalog.byKey('counterstrike16')!,
          lib.clientsOf('counterstrike16').where((m) => m.steamApp == 0).toList(),
        );
        final pending = showOfficialInstall(
          ctx,
          plan,
          target: '/mock/games/CounterStrike16',
          free: (_) => '118.9 GB free',
          openPage: (_) {},
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);

        final dlgFinder = find.byKey(const ValueKey<String>('dialog:official'));
        final pathFinder = find.byKey(const ValueKey<String>('official:path'));
        final optsFinder = find.byKey(const ValueKey<String>('official:options'));
        final n0Finder = find.byKey(const ValueKey<String>('official:notice:0'));
        final n1Finder = find.byKey(const ValueKey<String>('official:notice:1'));
        final seFinder = find.byKey(const ValueKey<String>('dialog-resize:se'));
        final gripFinder = find.byKey(const ValueKey<String>('dialog-resize-grip'));

        expect(dlgFinder, findsOneWidget, reason: look);
        expect(n0Finder, findsOneWidget, reason: look);
        expect(n1Finder, findsOneWidget, reason: look);
        expect(seFinder, findsOneWidget, reason: look);
        expect(gripFinder, findsOneWidget, reason: look);
        if (look == '2003') {
          expect(t.widget<CustomPaint>(gripFinder).painter, isA<ClassicResizeGripPainter>());
        } else {
          expect(find.text(notice0), findsOneWidget);
          expect(find.text(notice1), findsOneWidget);
          expect(t.widget<PText>(n0Finder).softWrap, isTrue);
        }

        void checkBounds(String phase) {
          expect(t.takeException(), isNull, reason: '$look $phase: no overflow or exception');
          final dlg = t.getRect(dlgFinder);
          final n0 = t.getRect(n0Finder);
          final n1 = t.getRect(n1Finder);
          final installBtn = t.getRect(button('Install'));
          final cancelBtn = t.getRect(button('Cancel'));
          expect(n0.left, greaterThanOrEqualTo(dlg.left), reason: '$look $phase: notice0 left');
          expect(n0.right, lessThanOrEqualTo(dlg.right), reason: '$look $phase: notice0 right inside dialog');
          expect(n1.right, lessThanOrEqualTo(dlg.right), reason: '$look $phase: notice1 right inside dialog');
          expect(n1.bottom, lessThanOrEqualTo(installBtn.top), reason: '$look $phase: notices above buttons');
          expect(installBtn.bottom, lessThanOrEqualTo(dlg.bottom - 12), reason: '$look $phase: Install inside bottom');
          expect(cancelBtn.right, lessThanOrEqualTo(dlg.right - 12), reason: '$look $phase: Cancel inside right');
          if (look == '2003') {
            final lines = OldNote.layoutLines('2003', const <(String, String?)>[(notice0, null)], n0.width);
            for (final line in lines) {
              if (line.isNotEmpty) {
                expect(line.last.x + line.last.w, lessThanOrEqualTo(n0.width + 0.5), reason: '$look $phase: line fits width');
              }
            }
          }
        }

        // Default size
        final initialDlg = t.getRect(dlgFinder);
        final initialOpts = t.getRect(optsFinder);
        final initialPath = t.getRect(pathFinder);
        expect(initialDlg.width, closeTo(520, 1), reason: look);
        checkBounds('default');

        // Resize larger
        await t.drag(seFinder, const Offset(140, 100));
        await t.pumpAndSettle();
        final largerDlg = t.getRect(dlgFinder);
        final largerOpts = t.getRect(optsFinder);
        final largerPath = t.getRect(pathFinder);
        expect(largerDlg.width, greaterThan(initialDlg.width + 80), reason: '$look grew wider');
        expect(largerDlg.height, greaterThan(initialDlg.height + 60), reason: '$look grew taller');
        expect(largerOpts.width, greaterThan(initialOpts.width + 80), reason: '$look options grew wider');
        expect(largerOpts.height, greaterThan(initialOpts.height + 60), reason: '$look options grew taller');
        expect(largerPath.width, greaterThan(initialPath.width + 80), reason: '$look path field grew wider');
        checkBounds('larger');

        // Resize smaller down to minSize (480 x 440)
        await t.drag(seFinder, const Offset(-320, -320));
        await t.pumpAndSettle();
        final smallDlg = t.getRect(dlgFinder);
        expect(smallDlg.width, closeTo(480, 1), reason: '$look clamped to min width');
        expect(smallDlg.height, closeTo(440, 1), reason: '$look clamped to min height');
        checkBounds('smaller');

        await t.tap(button('Cancel'));
        await t.pumpAndSettle();
        expect(await pending, isNull);
      });

      testWidgets('$look: Installing progress dialog is resizable and wraps long folder and note lines cleanly', (t) async {
        final ctx = await _skinHost(t, look, size: const Size(1000, 900));
        final job = JobState()
          ..host = 'github.com'
          ..hostUrl = 'https://github.com/FWGS/xash3d-fwgs/releases'
          ..say('Installed.')
          ..finish();
        final completion = ValueNotifier<InstallCompletion?>(
          const InstallCompletion(
            headline: 'CS16Client (Xash3D) installed',
            folder: '/mock/users/player/documents/games/CounterStrike16/VeryLongInstallDirectoryName',
            canLaunch: false,
            showOpenFolder: true,
            note: 'Open-source engine only, needs valve/ and cstrike/ from your Steam or retail copy in this folder.',
            releaseUrl: 'https://github.com/FWGS/xash3d-fwgs/releases',
          ),
        );
        addTearDown(completion.dispose);

        final closed = showProgress(ctx, 'Counter-Strike 1.6', job, openFolder: () {}, openPage: (_) {}, completion: completion);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);

        final dlgFinder = find.byKey(const ValueKey<String>('dialog:progress'));
        final seFinder = find.byKey(const ValueKey<String>('dialog-resize:se'));
        final logFinder = find.byKey(const ValueKey<String>('progress:log'));
        final noteFinder = find.byKey(const ValueKey<String>('progress:manual-note'));
        final folderFinder = find.byKey(const ValueKey<String>('progress:folder'));

        expect(seFinder, findsOneWidget, reason: look);
        final initDlg = t.getRect(dlgFinder);
        final initLog = t.getRect(logFinder);
        expect(t.getRect(noteFinder).right, lessThanOrEqualTo(initDlg.right), reason: '$look note inside dialog');
        expect(t.getRect(folderFinder).right, lessThanOrEqualTo(initDlg.right), reason: '$look folder inside dialog');

        await t.drag(seFinder, const Offset(120, 90));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final grownDlg = t.getRect(dlgFinder);
        final grownLog = t.getRect(logFinder);
        expect(grownDlg.width, greaterThan(initDlg.width + 60), reason: '$look progress grew wider');
        expect(grownDlg.height, greaterThan(initDlg.height + 50), reason: '$look progress grew taller');
        expect(grownLog.height, greaterThan(initLog.height + 50), reason: '$look log grew taller');

        await t.tap(button('Close'));
        await t.pumpAndSettle();
        await closed;
      });
    }
  });

  testWidgets('OldOptionList Enter on web row calls onLink instead of onRow', (t) async {
    final rowCalls = <String>[];
    final linkCalls = <String>[];
    final options = OldOptionList.of(const <InstallRow>[
      InstallRow('heading', 'CLIENTS'),
      InstallRow('client', 'Engine', index: 0, checked: true),
      InstallRow('web', 'Official site', page: 'https://example.invalid/download'),
    ]);
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: classicSkinThemes['2003 Original']!,
          child: SizedBox(
            width: 460,
            height: 200,
            child: OldOptionList(
              look: '2003',
              options: options,
              onRow: (r) => rowCalls.add(r.text),
              onLink: (r) => linkCalls.add(r.page ?? ''),
            ),
          ),
        ),
      ),
    );
    await t.pump();

    final webRow = find.byKey(const ValueKey<String>('official:row:Official site'));
    expect(webRow, findsOneWidget);
    Focus.of(t.element(find.descendant(of: webRow, matching: find.byWidgetPredicate((w) => w is! Focus)).last)).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();

    expect(linkCalls, ['https://example.invalid/download']);
    expect(rowCalls, isEmpty);
  });
}
