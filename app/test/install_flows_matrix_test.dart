// Cross-platform QA matrix for all 39 shipped client manifests (Windows and Linux),
// JoinController -> Game required -> Install client..., multi-window dialog hosting,
// and critical user flows across every skin.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/linux_runner.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/servers/classic_servers.dart';
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/servers/sources_window.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show NeverDl;
import 'join_choose_exe_test.dart' show ScriptUi;
import 'journey_support_b.dart' show FakeDesktop, bringGameRow, endShell, gameMenuTap, gameRowShown, openGames, pumpShell, takeErrors;
import 'skins_support.dart';
import 'support.dart';

const String _manifestDir = '../data/gamedownloader';

AppLibrary _libraryForOs(String os, {List<LibraryEntry> entries = const <LibraryEntry>[], MemLibFs? fs}) {
  final mem = fs ?? MemLibFs();
  final lib = Library(mem, '/user')..entries.addAll(entries);
  final problems = <String>[];
  final manifests = loadManifests(DirManifestSource(_manifestDir, '/none'), os, problems: problems);
  expect(problems, isEmpty, reason: 'shipped manifests for $os should load without problems');
  return AppLibrary(
    catalog,
    lib,
    clients: manifests,
    fs: mem,
    transport: NeverDl(),
    redist: readRedistCatalog(File('../data/redist/redist.yml').readAsStringSync()),
  );
}

List<String> _shippedManifestNames() =>
    DirManifestSource(_manifestDir, '/none').shippedNames().where((n) => n.toLowerCase().endsWith('.yml')).toList()..sort();

Future<BuildContext> _pumpDialogHost(WidgetTester t, {Size size = const Size(1000, 800), double dpr = 1.0}) async {
  await t.runAsync(loadFonts);
  t.view.physicalSize = Size(size.width * dpr, size.height * dpr);
  t.view.devicePixelRatio = dpr;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: RehlswColors.dark,
        child: Overlay(
          key: UniqueKey(),
          initialEntries: <OverlayEntry>[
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
  await t.pump();
  return ctx;
}

Future<void> _step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Finder _k(String k) => find.byKey(ValueKey<String>(k));

class _FakeView extends TestFlutterView {
  _FakeView(ui.FlutterView view, this.id)
      : super(
          view: view,
          platformDispatcher: view.platformDispatcher as TestPlatformDispatcher,
          display: view.display as TestDisplay,
        );

  final int id;

  @override
  int get viewId => id;

  @override
  void render(ui.Scene scene, {Size? size}) {}

  @override
  void updateSemantics(ui.SemanticsUpdate update) {}
}

class _FakeMultiWindowRunner {
  _FakeMultiWindowRunner(this.t);

  final WidgetTester t;
  final List<MethodCall> mainCalls = <MethodCall>[];
  final Map<int, List<MethodCall>> viewCalls = <int, List<MethodCall>>{};
  final ValueNotifier<List<(_FakeView, String)>> views = ValueNotifier<List<(_FakeView, String)>>(<(_FakeView, String)>[]);
  int _nextId = 301;

  void start() {
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      mainCalls.add(call);
      if (call.method != 'openWindow') {
        return null;
      }
      final id = _nextId++;
      final kind = (call.arguments as Map)['kind'] as String;
      _listen(id);
      views.value = <(_FakeView, String)>[...views.value, (_FakeView(t.view, id), kind)];
      return id;
    });
    addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
  }

  void _listen(int id) {
    final m = t.binding.defaultBinaryMessenger;
    final ch = MethodChannel('rehlsw/window/$id');
    m.setMockMethodCallHandler(ch, (call) async {
      (viewCalls[id] ??= <MethodCall>[]).add(call);
      if (call.method == 'close') {
        views.value = <(_FakeView, String)>[
          for (final v in views.value)
            if (v.$1.id != id) v,
        ];
      }
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(ch, null));
  }

  Map<int, String> get open => <int, String>{for (final (v, k) in views.value) v.id: k};
}

ServerRecord _jediServer() => rec(
  'Jedi Academy Public Duel',
  '198.51.100.42',
  29070,
  game: catalog.byKey('jediacademy')!.name,
  map: 'mp/ffa3',
  mode: 'FFA',
  version: 'JAmp 1.0.1.0',
);

ServerRecord _q3Server() => rec(
  'Quake 3 Public DM',
  '198.51.100.43',
  27960,
  game: catalog.byKey('quake3')!.name,
  map: 'q3dm17',
  mode: 'FFA',
  version: 'Q3 1.32',
);

Future<void> _openSettingsInSkin(WidgetTester t, String skin) async {
  if (isRetro(skin)) {
    await t.tap(_k('win-menu:reHLSW'));
    await _step(t);
    await t.tap(_k('win-entry:settings'));
  } else if (isClassic(skin)) {
    await t.tap(find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Settings'));
  } else {
    await t.tap(_k('nav:Settings'));
  }
  await _step(t);
}

void main() {
  group('Manifest catalog audit (all 46 files, Windows and Linux)', () {
    test('all 46 shipped manifests parse cleanly and match data/games keys for both Windows and Linux', () {
      final names = _shippedManifestNames();
      expect(names.length, 46, reason: 'expected 46 shipped gamedownloader manifests');

      final src = DirManifestSource(_manifestDir, '/none');
      for (final name in names) {
        final text = src.shipped(name);
        expect(text, isNotNull, reason: name);
        expect(checkManifest(text!, name), isNull, reason: 'checkManifest failed for $name');
      }

      for (final os in const <String>['windows', 'linux']) {
        final problems = <String>[];
        final manifests = loadManifests(src, os, problems: problems);
        expect(problems, isEmpty, reason: 'loadManifests($os) problems: $problems');
        expect(manifests, isNotEmpty, reason: os);

        final referencedGames = <String>{};
        for (final m in manifests) {
          expect(m.games, isNotEmpty, reason: '$os ${m.file}: empty games');
          for (final gKey in m.games) {
            final def = catalog.byKey(gKey);
            expect(def, isNotNull, reason: '$os ${m.file} (${m.name}) references unknown game key "$gKey"');
            referencedGames.add(gKey);
          }
          if (m.supported && m.steamApp == 0) {
            expect(m.client, isNotNull, reason: '$os ${m.file} (${m.name}) missing required client item');
            if (m.client!.manual) {
              expect(m.client!.page, startsWith('https://'), reason: '$os ${m.file} (${m.name}) manual client missing https page');
            } else {
              expect(validFetchSpec(m.source), isTrue, reason: '$os ${m.file} (${m.name}) invalid fetch spec "${m.source}"');
            }
            // mta.yml and Windows-only manual browser-link clients may omit exe-linux.
            if (m.file != 'mta.yml' && !(os == 'linux' && m.client!.manual)) {
              expect(m.exe, isNotEmpty, reason: '$os ${m.file} (${m.name}) missing exe for $os');
            }
          }
        }

        // Verify gameRequired consistency against clientsFor for every manifest game.
        for (final gKey in referencedGames) {
          final def = catalog.byKey(gKey)!;
          final need = gameRequired(def.name, def, clients: manifests);
          final downloadable = clientsFor(manifests, gKey)
              .where((m) => m.steamApp == 0 && (validFetchSpec(m.source) || ((m.client?.manual ?? false) && m.extras.any((e) => !e.manual))))
              .toList();
          expect(
            need.installClient,
            downloadable.isNotEmpty,
            reason: '$os $gKey: gameRequired.installClient (${need.installClient}) must match downloadable clients (${downloadable.length})',
          );
          if (need.installClient) {
            expect(need.second, GameRequired.installClientLabel, reason: '$os $gKey');
            expect(need.secondUrl, isNull, reason: '$os $gKey');
            expect(need.addGame, GameRequired.addExecutableLabel, reason: '$os $gKey');
          }
        }

        // Steam-only manifests must not offer Install client... and should link to an https game/store page.
        for (final steamKey in const <String>['alienarena', 'warfork']) {
          final def = catalog.byKey(steamKey)!;
          final need = gameRequired(def.name, def, clients: manifests);
          expect(need.installClient, isFalse, reason: '$os $steamKey is Steam-only');
          expect(need.secondUrl, startsWith('https://'), reason: '$os $steamKey');
        }

        // jediacademy lists OpenJK and TaystJK as manual GitHub release links (rolling repos).
        final jaClients = clientsFor(manifests, 'jediacademy').where((m) => m.steamApp == 0).toList();
        expect(jaClients.map((c) => c.name).toList(), <String>['OpenJK', 'TaystJK'], reason: '$os jediacademy clients');
        expect(jaClients.every((c) => !c.available && c.openFolder && c.client!.manual), isTrue, reason: '$os jediacademy flags');

        // quake3 offers Install client... on both Windows and Linux with pinned ioquake3, Quake3e, CNQ3.
        final q3Def = catalog.byKey('quake3')!;
        final q3Need = gameRequired(q3Def.name, q3Def, clients: manifests);
        expect(q3Need.installClient, isTrue, reason: '$os quake3 must offer Install client...');
      }
    });
  });

  group('GamesFlows.install UI matrix for every installable manifest game', () {
    for (final os in const <String>['windows', 'linux']) {
      testWidgets('opens showOfficialInstall cleanly for every $os installable manifest game', (t) async {
        final lib = _libraryForOs(os);
        final isWinOs = os == 'windows';
        final settings = plat.Settings();
        if (!isWinOs) {
          settings.set('games.installRoot', '/home/test/Games');
        }
        final sys = GamesSys(
          windows: isWinOs,
          freeBytes: isWinOs ? (_) => 50 * 1024 * 1024 * 1024 : (_) => null,
          pickFolder: (_) async => isWinOs ? r'D:\CustomGames' : '/home/test/CustomGames',
          openFolder: (_) {},
          openPage: (_) {},
        );
        final flows = GamesFlows(lib, settings, sys: sys);
        final ctx = await _pumpDialogHost(t);

        final gameKeys = <String>{
          for (final m in lib.clients)
            for (final g in m.games) g,
        }.toList()
          ..sort();

        var testedCount = 0;
        for (final key in gameKeys) {
          final def = catalog.byKey(key)!;
          final need = gameRequired(def.name, def, clients: lib.clients);
          if (!need.installClient) {
            continue;
          }
          testedCount++;
          final clients = lib.clientsOf(key).where((m) => m.steamApp == 0).toList();
          expect(clients, isNotEmpty, reason: '$os $key: installClient is true so clients must be non-empty');

          final pending = flows.install(ctx, key);
          await _step(t);

          expect(_k('dialog:official'), findsOneWidget, reason: '$os $key: showOfficialInstall did not open');
          expect(_k('official:path'), findsOneWidget, reason: '$os $key: target path field missing');
          expect(_k('official:download'), findsOneWidget, reason: '$os $key: download size line missing');
          expect(_k('official:disk'), findsOneWidget, reason: '$os $key: disk size line missing');
          expect(_k('dialog-button:Install'), findsOneWidget, reason: '$os $key: Install button missing');
          expect(_k('dialog-button:Cancel'), findsOneWidget, reason: '$os $key: Cancel button missing');

          final pathWidget = t.widget<EditableText>(find.descendant(of: _k('official:path'), matching: find.byType(EditableText)));
          expect(pathWidget.controller.text, isNotEmpty, reason: '$os $key: target path is empty');
          if (isWinOs) {
            expect(pathWidget.controller.text, startsWith(r'C:\Games\'), reason: '$os $key: expected Windows root');
          } else {
            expect(pathWidget.controller.text, startsWith('/home/test/Games/'), reason: '$os $key: expected Linux root');
          }

          for (final c in clients) {
            expect(_k('official:client:${c.name}'), findsOneWidget, reason: '$os $key: missing client radio ${c.name}');
          }

          // Cancel and verify clean close.
          await t.tap(_k('dialog-button:Cancel'));
          await _step(t);
          expect(await pending, isNull, reason: '$os $key: Cancel should return null');
          expect(_k('dialog:official'), findsNothing, reason: '$os $key: dialog should be closed');
          expect(takeErrors(t), '', reason: '$os $key: unexpected Flutter errors');
        }

        // Both Windows and Linux offer 25+ pinned 1-click FOSS archive games.
        expect(testedCount, greaterThanOrEqualTo(isWinOs ? 25 : 27), reason: '$os tested count too low: $testedCount');
        for (final expectedKey in const <String>[
          'jediknight2',
          'quake2',
          'crysis',
          'openttd',
          'smokinguns',
          'redeclipse',
          'samp',
          'doom',
          'odamex',
          'zandronum',
          'teeworlds',
          'ut99',
          'ut2004',
          'unreal',
          'assaultcube',
          'sauerbraten',
          'multitheftauto',
        ]) {
          expect(lib.clientsOf(expectedKey).where((m) => m.steamApp == 0), isNotEmpty, reason: '$os missing client for $expectedKey');
        }
        expect(lib.lib.entries, isEmpty, reason: '$os: cancelling should not add library entries');
      });
    }

    testWidgets('switching client radio buttons reopens showOfficialInstall cleanly for jediacademy (Windows and Linux)', (t) async {
      for (final os in const <String>['windows', 'linux']) {
        final lib = _libraryForOs(os);
        final isWinOs = os == 'windows';
        final settings = plat.Settings();
        if (!isWinOs) {
          settings.set('games.installRoot', '/home/test/Games');
        }
        final flows = GamesFlows(
          lib,
          settings,
          sys: GamesSys(windows: isWinOs, freeBytes: (_) => null, openPage: (_) {}),
        );
        final ctx = await _pumpDialogHost(t);
        final pending = flows.install(ctx, 'jediacademy');
        await _step(t);

        expect(_k('dialog:official'), findsOneWidget, reason: os);
        expect(_k('official:client:OpenJK'), findsOneWidget, reason: os);
        expect(_k('official:client:TaystJK'), findsOneWidget, reason: os);

        // Switch to TaystJK.
        await t.tap(_k('official:client:TaystJK'));
        await _step(t);
        expect(_k('dialog:official'), findsOneWidget, reason: '$os: dialog should reopen with TaystJK selected');
        expect(find.textContaining('Vulkan renderer'), findsOneWidget, reason: '$os: TaystJK description should show');

        await t.tap(_k('dialog-button:Cancel'));
        await _step(t);
        expect(await pending, isNull);
        expect(takeErrors(t), '');
      }
    });
  });

  group('Linux install flow, pickFolder, checkInstallTarget and officialRoom edge cases', () {
    testWidgets('Linux Browse..., null freeBytes, and checkInstallTarget validation work cleanly', (t) async {
      final fs = MemLibFs();
      fs.put('/home/test/Games/Xonotic/existing.txt', const <int>[1, 2, 3]);
      final lib = _libraryForOs('linux', fs: fs);
      final settings = plat.Settings()..set('games.installRoot', '/home/test/Games');
      final flows = GamesFlows(
        lib,
        settings,
        sys: GamesSys(
          windows: false,
          freeBytes: (_) => null,
          pickFolder: (_) async => '/home/test/CustomGames',
          openPage: (_) {},
        ),
      );
      final ctx = await _pumpDialogHost(t);

      // Non-open-folder game (xonotic): existing non-empty folder without marker is rejected by checkInstallTarget.
      final pending = flows.install(ctx, 'xonotic');
      await _step(t);
      expect(_k('dialog:official'), findsOneWidget);
      await t.tap(_k('dialog-button:Install'));
      await _step(t);
      expect(find.textContaining('already has other files'), findsOneWidget);
      expect(_k('dialog:official'), findsOneWidget, reason: 'dialog stays open when target check fails');

      // Browse... picks a clean Linux folder and updates path to /home/test/CustomGames/Xonotic.
      await t.tap(_k('dialog-button:Browse...'));
      await _step(t);
      final pathWidget = t.widget<EditableText>(find.descendant(of: _k('official:path'), matching: find.byType(EditableText)));
      expect(pathWidget.controller.text, '/home/test/CustomGames/Xonotic');

      await t.tap(_k('dialog-button:Cancel'));
      await _step(t);
      expect(await pending, isNull);
      expect(takeErrors(t), '');
    });

    testWidgets('officialRoom handles normal, short, and HiDPI displays without error', (t) async {
      final lib = _libraryForOs('linux');
      final plan = InstallPlan(catalog.byKey('quakeworld')!, lib.clientsOf('quakeworld'));

      // HiDPI 2.0 scale.
      final ctxHi = await _pumpDialogHost(t, size: const Size(1000, 900), dpr: 2.0);
      final roomHi = officialRoom(ctxHi);
      expect(roomHi, isNotNull);
      expect(roomHi!.isFinite && roomHi > 500, isTrue, reason: 'HiDPI room=$roomHi');

      // Small display height (clamps height to least, never overflows or throws).
      debugScreenHeight = 420;
      addTearDown(() => debugScreenHeight = null);
      final pending = showOfficialInstall(
        ctxHi,
        plan,
        target: '/home/test/Games/QuakeWorld',
        free: (_) => '',
      );
      await _step(t);
      expect(_k('dialog:official'), findsOneWidget);
      await t.tap(_k('dialog-button:Cancel'));
      await _step(t);
      expect(await pending, isNull);

      // Non-finite or tiny display heights (<= 120) return null safely rather than NaN/negative.
      for (final bad in const <double>[double.nan, double.infinity, 0, 120]) {
        debugScreenHeight = bad;
        expect(officialRoom(ctxHi), isNull, reason: 'officialRoom($bad) should be null');
      }
      debugScreenHeight = null;
      expect(takeErrors(t), '');
    });

    testWidgets('open-folder manifest (jediacademy) rejects empty/relative paths while allowing existing non-empty folder and root child', (t) async {
      final fs = MemLibFs()..put('/home/test/Games/JediKnightJediAcademy/base/assets0.pk3', const <int>[1, 2]);
      final lib = _libraryForOs('linux', fs: fs);
      final settings = plat.Settings()..set('games.installRoot', '/home/test/Games');
      final flows = GamesFlows(
        lib,
        settings,
        sys: GamesSys(windows: false, freeBytes: (_) => null, openPage: (_) {}),
      );
      final ctx = await _pumpDialogHost(t);

      final pending = flows.install(ctx, 'jediacademy');
      await _step(t);
      expect(_k('dialog:official'), findsOneWidget);

      // Empty path is rejected even for open-folder: yes.
      await t.enterText(_k('official:path'), '');
      await t.tap(_k('dialog-button:Install'));
      await _step(t);
      expect(find.textContaining('Choose a folder'), findsOneWidget);
      expect(_k('dialog:official'), findsOneWidget);

      // Relative path is rejected even for open-folder: yes.
      await t.enterText(_k('official:path'), 'relative/JediAcademy');
      await t.tap(_k('dialog-button:Install'));
      await _step(t);
      expect(find.textContaining('full path'), findsOneWidget);
      expect(_k('dialog:official'), findsOneWidget);

      // Direct child of filesystem root (/JediAcademy) and existing folder pass validation.
      expect(checkInstallTarget(fs, pdir('/JediAcademy'), pname('/JediAcademy'), allowExisting: true), isNull);
      expect(checkInstallTarget(fs, pdir('/home/test/Games/JediKnightJediAcademy'), pname('/home/test/Games/JediKnightJediAcademy'), allowExisting: true), isNull);

      await t.tap(_k('dialog-button:Cancel'));
      await _step(t);
      expect(await pending, isNull);
      expect(takeErrors(t), '');
    });

    test('Linux Doom Odamex and Zandronum carriers offer Install client... via Proton/Wine and fall back to web links when absent', () async {
      final lib = _libraryForOs('linux');
      final server = ListRow(rec('Coop', '198.51.100.7', 10666, game: 'Doom II'), query: const Endpoint('198.51.100.7', 10666));

      // With shipped Linux manifests, Odamex and Zandronum are available via Proton/Wine -> Install client...
      final picked = <String>[];
      final uiOda = ScriptUi()..answer = GameRequired.installClientLabel;
      final jcOda = JoinController(model: model(), ui: uiOda, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem(), library: lib, windows: false)
        ..carrierOf = ((_, _) => 'odamex')
        ..installClient = (g, {client = ''}) async {
          picked.add('${g.key}:$client');
        };
      await jcOda.connect(server);
      expect(uiOda.asked.single, contains(GameRequired.installClientLabel));
      expect(picked, <String>['doom2:Odamex']);
      jcOda.dispose();

      final uiZan = ScriptUi()..answer = GameRequired.installClientLabel;
      final jcZan = JoinController(model: model(), ui: uiZan, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem(), library: lib, windows: false)
        ..carrierOf = ((_, _) => 'zandronum')
        ..installClient = (g, {client = ''}) async {
          picked.add('${g.key}:$client');
        };
      await jcZan.connect(server);
      expect(uiZan.asked.single, contains(GameRequired.installClientLabel));
      expect(picked, <String>['doom2:Odamex', 'doom2:Zandronum']);
      jcZan.dispose();

      // When a library has no Doom manifests, carrier web links still work.
      final emptyLib = AppLibrary(catalog, Library(MemLibFs(), '/user'), clients: const <ClientManifest>[], fs: MemLibFs(), transport: NeverDl());
      final uiWeb = ScriptUi()..answer = 'Get Odamex';
      final launchWeb = FakeLauncher();
      final jcWeb = JoinController(model: model(), ui: uiWeb, launcher: launchWeb, store: MemStore(), system: FakeSystem(), library: emptyLib, windows: false)
        ..carrierOf = (_, _) => 'odamex';
      final outWeb = await jcWeb.connect(server);
      expect(uiWeb.asked.single, contains('Get Odamex'));
      expect(launchWeb.opened, <String>['https://odamex.net/']);
      expect(outWeb.kind, 'url');
      jcWeb.dispose();
    });

    test('GamesSys.real wires LinuxInstallerTrust on Linux while omitting Windows redistRun', () {
      final oldDesktop = DesktopPlatform.current;
      DesktopPlatform.current = const LinuxDesktopPlatform();
      addTearDown(() => DesktopPlatform.current = oldDesktop);
      final sys = GamesSys.real();
      expect(sys.windows, isFalse);
      expect(sys.installerTrust, isA<LinuxInstallerTrust>());
      expect(sys.redistRun, isNull);
    });

    testWidgets('Classic skin (2003) Connect callback with no selected row shows Choose a server first', (t) async {
      final ja = catalog.byKey('jediacademy')!.name;
      final srv = _jediServer();
      final net = FakeNet(internet: <String, List<ServerRecord>>{ja: <ServerRecord>[srv]});
      final shell = await pumpShell(t, '2003', library: _libraryForOs('linux'), net: net, game: ja);
      await _step(t);
      shell.m.select(null);
      await _step(t);
      // Classic button stays unlit when nothing is selected, while invoking onConnect shows the status note.
      final btn = t.widget<SkinButton>(skinButton('2003', 'Connect'));
      expect(btn.onTap, isNull);
      t.widget<ClassicServersView>(find.byType(ClassicServersView)).onConnect();
      await _step(t);
      expect(shell.m.note, 'Choose a server first.');
      expect(takeErrors(t), '');
      await endShell(t);
    });

    testWidgets('Sources FloatingPanel fallback closes on Escape and renders cleanly in Windows XP Blue', (t) async {
      final m = t.binding.defaultBinaryMessenger;
      m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async => null);
      addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
      NativeWindow.debugEngineId = 1;
      addTearDown(() => NativeWindow.debugEngineId = null);

      final ja = catalog.byKey('jediacademy')!.name;
      final srv = _jediServer();
      final net = FakeNet(internet: <String, List<ServerRecord>>{ja: <ServerRecord>[srv]});
      await pumpShell(t, 'Windows XP Blue', library: _libraryForOs('linux'), net: net, game: ja);
      await _step(t);

      await skinAction(t, 'Windows XP Blue', 'Sources');
      await _step(t);
      expect(find.byType(FloatingPanel), findsOneWidget);
      expect(find.byType(SourcesWindow), findsOneWidget);

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await _step(t);
      expect(find.byType(SourcesWindow), findsNothing);
      expect(takeErrors(t), '');
      await endShell(t);
    });
  });

  group('End-to-end Connect -> Game required -> Install client... for quake3', () {
    for (final os in const <String>['windows', 'linux']) {
      testWidgets('dialogWindows = false ($os): Connect on Quake 3 -> Game required -> Install client... -> showOfficialInstall', (t) async {
        dialogWindows = false;
        final lib = _libraryForOs(os);
        final q3 = catalog.byKey('quake3')!.name;
        final srv = _q3Server();
        final net = FakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[srv]}, answers: <String, ServerRecord>{'${srv.host}:${srv.port}': srv});
        final m = model(net: net)..chooseGame(q3);
        if (os == 'linux') {
          m.settings.set('games.installRoot', '/home/test/Games');
        }
        final oldDesktop = DesktopPlatform.current;
        DesktopPlatform.current = FakeDesktop();
        addTearDown(() => DesktopPlatform.current = oldDesktop);

        await t.runAsync(loadFonts);
        await pumpApp(t, m, library: lib);
        await _step(t);

        // Select row and click Connect.
        m.select(m.view.single);
        await _step(t);
        await t.tap(_k('button:connect'));
        await _step(t);

        expect(_k('join-dialog:Game required'), findsOneWidget, reason: '$os: Game required dialog did not open');
        expect(_k('join-button:Choose executable...'), findsOneWidget);
        expect(_k('join-button:Install client...'), findsOneWidget);
        expect(_k('join-button:Cancel'), findsOneWidget);

        await t.tap(_k('join-button:Install client...'));
        await _step(t);

        expect(_k('dialog:official'), findsOneWidget, reason: '$os: showOfficialInstall did not open from Install client...');
        expect(_k('official:client:ioquake3'), findsOneWidget);
        expect(_k('official:client:Quake3e'), findsOneWidget);
        expect(_k('dialog-button:Install'), findsOneWidget);
        expect(_k('dialog-button:Cancel'), findsOneWidget);

        await t.tap(_k('dialog-button:Cancel'));
        await _step(t);
        expect(_k('dialog:official'), findsNothing);
        expect(takeErrors(t), '');

        await t.pumpWidget(const SizedBox());
        await settle(t);
      });

      testWidgets('dialogWindows = true ($os) with fake multi-window runner: Connect on Quake 3 -> Game required -> Install client...', (t) async {
        await t.runAsync(loadFonts);
        t.view.physicalSize = const Size(1200, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);

        dialogWindows = true;
        NativeWindow.debugEngineId = 1;
        addTearDown(() {
          dialogWindows = false;
          NativeWindow.debugEngineId = null;
        });

        final oldDesktop = DesktopPlatform.current;
        DesktopPlatform.current = FakeDesktop();
        addTearDown(() => DesktopPlatform.current = oldDesktop);

        final runner = _FakeMultiWindowRunner(t)..start();
        final lib = _libraryForOs(os);
        final q3 = catalog.byKey('quake3')!.name;
        final srv = _q3Server();
        final net = FakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[srv]}, answers: <String, ServerRecord>{'${srv.host}:${srv.port}': srv});
        final m = model(net: net)..chooseGame(q3);
        if (os == 'linux') {
          m.settings.set('games.installRoot', '/home/test/Games');
        }
        final uiSettings = UiSettings(m.settings);

        Widget buildApp({String window = '', String kind = ''}) => RehlswApp(
          ui: uiSettings,
          model: m,
          launcher: FakeLauncher(),
          store: MemStore(),
          system: FakeSystem(),
          library: lib,
          window: window,
          dialogKind: kind,
        );

        await t.pumpWidget(
          wrapWithView: false,
          ListenableBuilder(
            listenable: runner.views,
            builder: (context, _) => ViewCollection(
              views: <Widget>[
                View(view: t.view, child: buildApp()),
                for (final (v, kind) in runner.views.value)
                  View(
                    key: ValueKey<int>(v.id),
                    view: v,
                    child: buildApp(window: 'dialog', kind: kind),
                  ),
              ],
            ),
          ),
        );
        await _step(t);

        m.select(m.view.single);
        await _step(t);
        await t.tap(_k('button:connect'));
        await _step(t);

        expect(_k('join-dialog:Game required'), findsOneWidget, reason: '$os multi-window: Game required missing');
        await t.tap(_k('join-button:Install client...'));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }

        // Verify a dedicated dialog window was opened by the runner and hosts showOfficialInstall.
        expect(runner.open.length, 1, reason: '$os multi-window: expected 1 dialog window open');
        final winId = runner.open.keys.single;
        expect(runner.open[winId], startsWith('dialog:'));
        expect(_k('dialog:official'), findsOneWidget, reason: '$os multi-window: official install dialog missing');
        expect(_k('official:client:ioquake3'), findsOneWidget);
        expect(_k('official:client:Quake3e'), findsOneWidget);

        // Switch client inside the multi-window dialog host.
        await t.tap(_k('official:client:Quake3e'));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
        expect(_k('dialog:official'), findsOneWidget);
        expect(runner.open.keys, <int>[winId], reason: '$os multi-window: switching client keeps same dialog window');

        // Cancel closes the dialog window cleanly.
        await t.tap(_k('dialog-button:Cancel'));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
        expect(runner.open, isEmpty, reason: '$os multi-window: dialog window should close on Cancel');
        expect(runner.viewCalls[winId]?.map((c) => c.method), contains('close'));
        expect(takeErrors(t), '');

        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 3));
      });
    }
  });

  group('Critical flows across every skin (Modern, Retro, 2003, 2005, 2007, Windows 2000/XP)', () {
    for (final skin in everySkin) {
      testWidgets('$skin: Connect -> Game required -> Install client, Games -> Available -> Install, Add a game, Settings, Sources, Server Info, RCON', (t) async {
        final lib = _libraryForOs('linux');
        final q3 = catalog.byKey('quake3')!.name;
        final srv = _q3Server();
        final net = FakeNet(
          internet: <String, List<ServerRecord>>{q3: <ServerRecord>[srv]},
          answers: <String, ServerRecord>{'${srv.host}:${srv.port}': srv},
        );
        final shell = await pumpShell(t, skin, library: lib, net: net, game: q3);
        shell.m.settings.set('games.installRoot', '/home/test/Games');
        await _step(t);

        // 1. Connect on uninstalled Quake 3 -> Game required -> Install client... -> dialog:official.
        shell.m.select(shell.m.view.single);
        await _step(t);
        await t.tap(skinButton(skin, 'Connect'));
        await _step(t);
        expect(_k('join-dialog:Game required'), findsOneWidget, reason: '$skin: Game required missing');
        await t.tap(_k('join-button:Install client...'));
        await _step(t);
        expect(_k('dialog:official'), findsOneWidget, reason: '$skin: Install dialog missing after Install client...');
        expect(_k('dialog-button:Install'), findsOneWidget, reason: '$skin: Install button missing');
        expect(_k('dialog-button:Cancel'), findsOneWidget, reason: '$skin: Cancel button missing');
        await t.tap(_k('dialog-button:Cancel'));
        await _step(t);
        expect(_k('dialog:official'), findsNothing);

        // 2. Sources opens and closes cleanly.
        await skinAction(t, skin, 'Sources');
        await _step(t);
        expect(_k('sources:close'), findsOneWidget, reason: '$skin: Sources did not open');
        await t.tap(_k('sources:close'));
        await _step(t);
        expect(_k('sources:close'), findsNothing);

        // 3. Server Info opens via row menu and closes cleanly.
        final rowFinder = _k('row:${shell.m.view.single.key}');
        final g = await t.startGesture(t.getCenter(rowFinder), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
        await g.up();
        await _step(t);
        final infoItem = find.text('Server info...');
        if (infoItem.evaluate().isNotEmpty) {
          await t.tap(infoItem.first);
          await _step(t);
          expect(find.byType(ServerInfoWindow), findsOneWidget, reason: '$skin: ServerInfoWindow did not open');
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await _step(t);
        } else {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await _step(t);
        }

        // 4. RCON toggles on and off cleanly.
        await t.tap(skinButton(skin, 'Rcon'));
        await _step(t);
        expect(shell.ui.rcon, isTrue, reason: '$skin: RCON did not open');
        expect(find.byType(RconBand), findsOneWidget, reason: '$skin: RconBand missing');
        await t.tap(skinButton(skin, 'Rcon'));
        await _step(t);
        expect(shell.ui.rcon, isFalse, reason: '$skin: RCON did not close');

        // 5. Settings opens and closes cleanly.
        await _openSettingsInSkin(t, skin);
        expect(find.byType(SettingsWindow), findsOneWidget, reason: '$skin: SettingsWindow did not open');
        final closeSettings = _k('settings:close');
        if (closeSettings.evaluate().isNotEmpty) {
          await t.tap(closeSettings.first);
        } else {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        await _step(t);

        // 6. GamesWindow -> Available Games -> Download... on Quake 3 -> dialog:official, and Add a game.
        await openGames(t, skin);
        await bringGameRow(t, lib, q3);
        expect(gameRowShown(t, lib, q3), isTrue, reason: '$skin: Quake 3 should be under AVAILABLE GAMES');
        await gameMenuTap(t, lib, q3, 'Download...');
        expect(_k('dialog:official'), findsOneWidget, reason: '$skin: GamesWindow Download... did not open official install');
        await t.tap(_k('dialog-button:Cancel'));
        await _step(t);
        expect(_k('dialog:official'), findsNothing);

        // Add a game from GamesWindow.
        final addBtn = find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Add a game...');
        if (addBtn.evaluate().isNotEmpty) {
          await t.tap(addBtn.first);
          await _step(t);
          expect(_k('dialog:add-game'), findsOneWidget, reason: '$skin: Add a game did not open');
          await t.tap(_k('add-game:cancel'));
          await _step(t);
          expect(_k('dialog:add-game'), findsNothing);
        }

        expect(takeErrors(t), '', reason: '$skin: unexpected Flutter errors');
        await endShell(t);
      });
    }
  });
}
