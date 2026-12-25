// Games window (08 G0): one list MY GAMES / AVAILABLE GAMES, one button, double click launches, row menu.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/launch.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart' show S3;
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'library_test.dart' show library;
import 'support.dart';

List<LibraryEntry> entries() => [
  LibraryEntry(id: 'quake3-1')
    ..title = 'Quake 3 Arena'
    ..exePath = '/mock/games/quake3/quake3'
    ..gameKey = 'quake3'
    ..buildVersion = '1.32c',
  LibraryEntry(id: 'cs2-1')
    ..title = 'Counter-Strike 2'
    ..gameKey = 'counterstrike2'
    ..steamAppId = 730,
  LibraryEntry(id: 'et-1')
    ..title = 'Wolfenstein: Enemy Territory'
    ..exePath = '/mock/games/et/etl'
    ..gameKey = 'wolfenstein_et'
    ..clientName = 'ET: Legacy'
    ..clientRelease = '2.83',
];

Future<(UiSettings, FakeLauncher, List<String>)> pumpGames(WidgetTester t, {Map<String, String> updates = const {}, UiSettings? settings}) async {
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = const Size(290, 640);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final lib = library(entries: entries());
  final ui = settings ?? UiSettings.memory();
  final launcher = FakeLauncher();
  final found = <String>[];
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
                ui: ui,
                updates: updates,
                iconOf: (k, [mod = '', entry = '']) => k,
                actions: gamesActions(lib, launcher, findServers: found.add),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await t.pump();
  return (ui, launcher, found);
}

void main() {
  test('row menu Game options...: the library entry of the row game, none greys it (05 L36a, 07 J10g)', () {
    final lib = library(entries: entries());
    String none(String key) => '';
    expect(actEntryOf(lib, 'quake3', none)?.gameKey, 'quake3');
    expect(actEntryOf(lib, 'ut99', none), isNull);
    expect(actEntryOf(lib, null, none), isNull);
  });

  test('rows: my games by title with version or client, available games with a free client not installed', () {
    final lib = library(entries: entries());
    final r = gameRows(lib, updates: const {'et-1': '2.83.1'});
    expect([for (final x in r.mine) x.title], ['Counter-Strike 2', 'Quake 3 Arena', 'Wolfenstein: Enemy Territory']);
    // notes from the core (08 G6): no store name, the read version, the client name
    expect([for (final x in r.mine) x.version], ['', '1.32c', 'ET: Legacy']);
    expect(r.mine.last.update, '2.83.1');
    final avail = [for (final x in r.available) x.title];
    expect(avail, contains('OpenTTD'));
    expect(avail, isNot(contains('Quake 3 Arena')));
    // 08 G0a: only a client a client file names shows (OpenTTD has none)
    expect(r.available.every((x) => x.available), isTrue);
    expect(r.available.firstWhere((x) => x.title == 'OpenTTD').version, '');
    expect(gameMenu(r.mine.last), [
      'Launch', 'Find servers', 'Install Client...', 'Update to 2.83.1', '', 'Rename...', 'Duplicate', 'Open File Location',
      'Add Desktop Shortcut', '', 'Remove from library', '', 'Master servers...', 'Options...',
    ]);
    expect(gameMenu(r.available.first), ['Download...', 'Find servers']);
  });

  testWidgets('window: headings, rows with dim version and update mark, one button, no toolbar or header', (t) async {
    await pumpGames(t, updates: const {'et-1': '2.83.1'});
    expect(find.text('Games'), findsOneWidget);
    expect(find.text('MY GAMES'), findsWidgets);
    expect(find.text('AVAILABLE OPEN-SOURCE CLIENTS'), findsWidgets);
    expect(find.text('Quake 3 Arena'), findsOneWidget);
    expect(find.text('1.32c'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('game-update:Wolfenstein: Enemy Territory')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('game-update:Quake 3 Arena')), findsNothing);
    expect(find.text('Add a game...'), findsOneWidget);
    expect(find.text('Find installed games'), findsNothing);
    expect(find.text('Location'), findsNothing);
    expect(find.text('OpenTTD'), findsOneWidget);
  });

  testWidgets('AVAILABLE GAMES folds and stays folded (games.availableClosed)', (t) async {
    final (ui, _, _) = await pumpGames(t);
    await t.tap(find.byKey(const ValueKey<String>('games:available-toggle')));
    await t.pump();
    expect(find.text('OpenTTD'), findsNothing);
    expect(ui.settings.get('games.availableClosed'), '1');
    await t.tap(find.byKey(const ValueKey<String>('games:available-toggle')));
    await t.pump();
    expect(find.text('OpenTTD'), findsOneWidget);
  });

  testWidgets('13 S11: AVAILABLE GAMES folded or open is saved with the batch, not only at the end (games.availableClosed)', (t) async {
    var saves = 0;
    final ui = UiSettings(plat.Settings(), save: () => saves++);
    await pumpGames(t, settings: ui);
    await t.tap(find.byKey(const ValueKey<String>('games:available-toggle')));
    await t.pump();
    expect(ui.settings.get('games.availableClosed'), '1');
    expect(saves, 1, reason: 'the fold asks for the batched write');
    await t.tap(find.byKey(const ValueKey<String>('games:available-toggle')));
    await t.pump();
    expect(ui.settings.get('games.availableClosed'), '0');
    expect(saves, 2);
  });

  testWidgets('double click launches; a Steam game by its link', (t) async {
    final (_, launcher, _) = await pumpGames(t);
    await t.tap(find.text('Quake 3 Arena'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Quake 3 Arena'));
    await t.pump();
    expect(launcher.started.single.file, '/mock/games/quake3/quake3');
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Counter-Strike 2'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Counter-Strike 2'));
    await t.pump();
    expect(launcher.opened, ['steam://rungameid/730']);
  });

  testWidgets('row menu of the design; Find servers; an available game: Download..., Find servers', (t) async {
    final (_, _, found) = await pumpGames(t, updates: const {'et-1': '2.83.1'});
    await t.tap(find.text('Wolfenstein: Enemy Territory'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    for (final e in ['Launch', 'Find servers', 'Install Client...', 'Update to 2.83.1', 'Rename...', 'Duplicate', 'Open File Location', 'Add Desktop Shortcut', 'Remove from library', 'Master servers...', 'Options...']) {
      expect(find.byKey(ValueKey<String>('games-menu:$e')), findsOneWidget, reason: e);
    }
    await t.tap(find.text('Find servers'));
    await t.pumpAndSettle();
    expect(found, ['Wolfenstein - Enemy Territory']);
    await t.tap(find.text('OpenTTD'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('games-menu:Download...')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('games-menu:Launch')), findsNothing);
  });

  testWidgets('Add a game...: 08 G50 the window holds Find installed games and Cancel', (t) async {
    await pumpGames(t);
    t.view.physicalSize = const Size(600, 640);
    await t.pump();
    await t.tap(find.text('Add a game...'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:add-game')), findsOneWidget);
    expect(find.text('Find installed games'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('add-game:cancel')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:add-game')), findsNothing);
  });

  test('Games keeps its place (win.games): the visible top left, bad values ignored', () {
    final ui = UiSettings.memory();
    expect(ui.windowPlace('games'), isNull);
    ui.setWindowPlace('games', const Offset(1310.4, 96));
    expect(ui.settings.get('win.games'), '1310,96');
    expect(ui.windowPlace('games'), const Offset(1310, 96));
    ui.settings.set('win.games', '1e9,5');
    expect(ui.windowPlace('games'), isNull);
    ui.settings.set('win.games', 'x');
    expect(ui.windowPlace('games'), isNull);
  });

  testWidgets('13 S50 Games keeps its size (win.games.size): a resize is kept and the next opening uses it', (t) async {
    final (ui, _, _) = await pumpGames(t);
    addTearDown(() => NativeWindow.instance
      ..onMoved = null
      ..onResized = null);
    expect(gamesOpenSize(ui), const Size(290, 640));
    expect(NativeWindow.instance.onResized, isNotNull);
    NativeWindow.instance.onResized!(360, 720);
    expect(ui.settings.get('win.games.size'), '360,720');
    expect(gamesOpenSize(ui), const Size(360, 720));
    ui.settings.set('win.games.size', '1e9,5');
    expect(gamesOpenSize(ui), const Size(290, 640));
  });

  testWidgets('a game without its own picture shows its base game, else a neutral mark, never a hole', (t) async {
    GameIcon.dir = '../assets/icons/games';
    final m = model();
    expect(gameIconOf(catalog, m.iconOf, 'odamex'), 'doom');
    expect(gameIconOf(catalog, m.iconOf, 'halflife_xash3d'), isNotEmpty);
    expect(gameIconOf(catalog, m.iconOf, 'quake3'), m.iconOf('Quake 3 Arena'));
    expect(gameIconOf(catalog, m.iconOf, 'nope'), '');
    // a mod entry of hl.exe shows its mod (08 G6a)
    expect(gameIconOf(catalog, m.iconOf, 'halflife_won', 'cstrike'), 'hl_cs');
    await t.pumpWidget(const RehlswHost(child: GameIcon('', placeholder: true)));
    expect(find.byKey(const ValueKey<String>('icon-placeholder')), findsOneWidget);
  });

  test('08 G6e MY GAMES and Choose a version show the client name cleaned in the core; AVAILABLE GAMES shows no fake version suffix', () {
    LibraryEntry mk(String id, String key, String title, String exe, String client, [String? build]) => LibraryEntry(id: id)
      ..gameKey = key
      ..title = title
      ..exePath = exe
      ..clientName = client
      ..buildVersion = build;
    final lib = library(
      entries: [
        mk('ut2k4-1', 'ut2004', 'Unreal Tournament 2004', '/mock/games/ut2004/System/UT2004.exe', 'UT2004 (OldUnreal)', '3369'),
        mk('ut99-1', 'ut99', 'Unreal Tournament', '/mock/games/ut/System/UnrealTournament.exe', 'UT99 GOTY (OldUnreal)'),
        mk('wsw-1', 'warsow', 'Warsow', '/mock/games/warsow/warsow_x64.exe', 'Warsow 2.1.2'),
        mk('xon-1', 'xonotic', 'Xonotic', '/mock/games/xonotic/xonotic.exe', 'Xonotic 0.8.6'),
        mk('jk2-1', 'jediknight2', 'Jedi Knight 2', '/mock/games/jk2/jk2mvmp.exe', 'JK2MV (64 bit)'),
        mk('et-1', 'et', 'Wolfenstein - Enemy Territory', '/mock/games/et/etl.exe', 'ET: Legacy'),
      ],
    );
    final r = gameRows(lib);
    final byTitle = {for (final x in r.mine) x.title: x.version};
    expect(byTitle['Unreal Tournament 2004'], '3369');
    expect(byTitle['Unreal Tournament'], '');
    expect(byTitle['Warsow'], '2.1.2');
    expect(byTitle['Xonotic'], '0.8.6');
    expect(byTitle['Jedi Knight 2'], 'JK2MV');
    expect(byTitle['Wolfenstein - Enemy Territory'], 'ET: Legacy');
    // Choose a version names each install as MY GAMES does
    final joins = {for (final j in lib.joinEntries) j.title: j.note};
    for (final t in ['Warsow', 'Xonotic', 'Jedi Knight 2', 'Wolfenstein - Enemy Territory', 'Unreal Tournament 2004']) {
      expect(joins[t], byTitle[t], reason: t);
    }
    // 08 G0a: no installer wrapper or bit tail as a version behind an available game
    expect(r.available.every((x) => !x.version.contains('OldUnreal') && !x.version.contains('bit)')), isTrue);
  });

  testWidgets('clicking the underlined update badge in Modern Games triggers the update flow', (t) async {
    final prevPrep = GamesFlows.preparingTime;
    GamesFlows.preparingTime = const Duration(milliseconds: 20);
    addTearDown(() => GamesFlows.preparingTime = prevPrep);

    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(640, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final lib = library(entries: entries());
    final ui = UiSettings.memory();
    final flows = GamesFlows(lib, ui.settings, sys: GamesSys(windows: true));
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => GamesWindow(
                  library: lib,
                  ui: ui,
                  flows: flows,
                  updates: const <String, String>{'et-1': '2.83.1'},
                  iconOf: (k, [mod = '', entry = '']) => k,
                  actions: gamesActions(lib, FakeLauncher(), findServers: (_) {}),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();

    final badge = find.byKey(const ValueKey<String>('game-update:Wolfenstein: Enemy Territory'));
    expect(badge, findsOneWidget);
    await t.tap(badge);
    await t.pump();
    await t.pump(const Duration(milliseconds: 5));

    expect(find.byKey(const ValueKey<String>('dialog:preparing')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
    await t.pumpAndSettle();
  });

  testWidgets('Games window shows _note above Add a game... button without clipping', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final hlEntry = LibraryEntry(id: 'hl-won-note')
      ..title = 'Half-Life (WON)'
      ..gameKey = 'halflife_won'
      ..exePath = '/mock/games/half-life/hl.exe'
      ..path = '/mock/games/half-life'
      ..goldVersion = '1.1.1.0';

    for (final skin in const <String>['reHLSW', '2003']) {
      final winW = skin == 'reHLSW' ? 290.0 : 287.0;
      t.view.physicalSize = const Size(800, 640);
      final fs = MemLibFs();
      final coreLib = Library(fs, '/user')..entries.add(hlEntry);
      final lib = AppLibrary(catalog, coreLib, fs: fs, registry: MapRegistry(const <String, String>{}));
      final ui = UiSettings.memory();
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: skin == 'reHLSW' ? RehlswColors.dark : classicSkinThemes['$skin Original']!,
            child: Overlay(
              key: ValueKey<String>('note-overlay:$skin'),
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: winW,
                      height: 640,
                      child: GamesWindow(
                        library: lib,
                        ui: ui,
                        iconOf: (k, [mod = '', entry = '']) => k,
                        actions: gamesActions(lib, FakeLauncher(), findServers: (_) {}),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();

      expect(find.byKey(const ValueKey<String>('games:add')), findsOneWidget, reason: skin);

      // Open Add a game... -> Find installed games to trigger _note at narrow width.
      await t.tap(find.byKey(const ValueKey<String>('games:add')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('add-game:find-installed')));
      await t.pump();
      while (lib.finding) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump(const Duration(milliseconds: 50));
      await t.pumpAndSettle();
      expect(lib.finding, isFalse, reason: skin);

      final noteFinder = find.byKey(const ValueKey<String>('games:note'));
      expect(noteFinder, findsOneWidget, reason: skin);
      final noteRect = t.getRect(noteFinder);
      final addRect = t.getRect(find.byKey(const ValueKey<String>('games:add')));
      expect(noteRect.bottom, lessThanOrEqualTo(addRect.top + 1), reason: '$skin note sits above button');
      expect(noteRect.right, lessThanOrEqualTo(winW), reason: '$skin note fits window width');
      expect(noteRect.width, greaterThanOrEqualTo(150), reason: '$skin note has full horizontal room');
      expect(t.takeException(), isNull, reason: skin);
    }
  });

  testWidgets('Classic Games window shows empty MY GAMES hint cleanly when library has no games', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(287, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    for (final skin in const <String>['2003']) {
      final lib = library(entries: const <LibraryEntry>[]);
      final ui = UiSettings.memory();
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classicSkinThemes['$skin Original']!,
            child: Overlay(
              key: ValueKey<String>('empty-overlay:$skin'),
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => GamesWindow(
                    library: lib,
                    ui: ui,
                    iconOf: (k, [mod = '', entry = '']) => k,
                    actions: gamesActions(lib, FakeLauncher(), findServers: (_) {}),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();

      expect(find.byKey(const ValueKey<String>('games:empty-note')), findsOneWidget, reason: skin);
      expect(t.takeException(), isNull, reason: skin);
    }
  });

  group('choosing rows', () {
    final shot = GlobalKey();

    /// The Games window on [list] in a look; the middle of a row by its entry id.
    Future<(AppLibrary, Offset Function(String id))> pumpList(
      WidgetTester t,
      List<LibraryEntry> list, {
      bool classic = false,
      bool availableClosed = false,
      Size size = const Size(290, 640),
    }) async {
      GameIcon.dir = '../assets/icons/games';
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final lib = library(entries: list);
      final ui = UiSettings.memory()..setAvailableClosed(availableClosed);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classic ? classicSkinThemes['2003 Original']! : RehlswColors.dark,
            child: Overlay(
              key: UniqueKey(),
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => RepaintBoundary(
                    key: shot,
                    child: GamesWindow(
                      library: lib,
                      ui: ui,
                      iconOf: (k, [mod = '', entry = '']) => k,
                      actions: gamesActions(lib, FakeLauncher(), findServers: (_) {}),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      // the old list is painted: a row is found by its icon; the reHLSW row by its title
      Offset at(String id) {
        if (classic) {
          final icon = t.getRect(find.byKey(ValueKey<String>('game-icon:$id'), skipOffstage: false));
          return Offset(icon.right + 30, icon.center.dy);
        }
        return t.getCenter(find.byKey(ValueKey<String>('game-row:${gameRows(lib).mine.firstWhere((r) => r.id == id).title}')));
      }

      return (lib, at);
    }

    String? chosen(WidgetTester t) => (t.state<State<GamesWindow>>(find.byType(GamesWindow)) as dynamic).selectedId as String?;

    Future<void> click(WidgetTester t, Offset at, {LogicalKeyboardKey? held, int buttons = kPrimaryButton}) async {
      if (held != null) {
        await t.sendKeyDownEvent(held);
      }
      await t.tapAt(at, buttons: buttons);
      if (held != null) {
        await t.sendKeyUpEvent(held);
      }
      await t.pump();
    }

    Future<void> closeMenu(WidgetTester t) async {
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
    }

    const many = ValueKey<String>('games-menu:Remove... (2 games)');

    for (final classic in const <bool>[false, true]) {
      final look = classic ? '2003 Original' : 'reHLSW';

      testWidgets('08 G0b ($look): a Ctrl click on a chosen row takes it out: the mark goes to the last row left, then to none', (t) async {
        final (_, at) = await pumpList(t, entries(), classic: classic);
        await click(t, at('cs2-1'));
        expect(chosen(t), 'cs2-1');
        await click(t, at('quake3-1'), held: LogicalKeyboardKey.controlLeft);
        expect(chosen(t), 'quake3-1');
        // both are chosen: the menu of one is the menu of the two
        await click(t, at('cs2-1'), buttons: kSecondaryButton);
        await t.pumpAndSettle();
        expect(find.byKey(many), findsOneWidget);
        await closeMenu(t);
        await click(t, at('quake3-1'), held: LogicalKeyboardKey.controlLeft);
        expect(chosen(t), 'cs2-1', reason: 'Quake 3 Arena left the choice and is not the marked row any more');
        await click(t, at('cs2-1'), held: LogicalKeyboardKey.controlLeft);
        expect(chosen(t), isNull);
      });

      testWidgets('08 G0b ($look): Shift takes the rows from the row an arrow, a letter or a right click chose last', (t) async {
        final (_, at) = await pumpList(t, entries(), classic: classic);
        // rows: Counter-Strike 2, Quake 3 Arena, Wolfenstein: Enemy Territory
        Future<void> shiftToQuakeTakesTwoFromWolfenstein(String how) async {
          expect(chosen(t), 'et-1', reason: how);
          await click(t, at('quake3-1'), held: LogicalKeyboardKey.shiftLeft);
          // Wolfenstein is in the choice (its menu is the menu of the two), Counter-Strike 2 is not
          await click(t, at('et-1'), buttons: kSecondaryButton);
          await t.pumpAndSettle();
          expect(find.byKey(many), findsOneWidget, reason: how);
          await closeMenu(t);
        }

        await click(t, at('cs2-1'));
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        await shiftToQuakeTakesTwoFromWolfenstein('arrows');

        await click(t, at('cs2-1'));
        await t.sendKeyEvent(LogicalKeyboardKey.keyW, character: 'w');
        await t.pump();
        await shiftToQuakeTakesTwoFromWolfenstein('a letter');

        await click(t, at('cs2-1'));
        await click(t, at('et-1'), buttons: kSecondaryButton);
        await t.pumpAndSettle();
        expect(find.byKey(many), findsNothing);
        await closeMenu(t);
        await shiftToQuakeTakesTwoFromWolfenstein('a right click');
      });
    }

    testWidgets('08 G0e (2003 Original): a row chosen with the arrows comes into view, down and up again', (t) async {
      final list = <LibraryEntry>[
        for (var i = 1; i <= 40; i++)
          LibraryEntry(id: 'g$i')
            ..title = 'Game ${'$i'.padLeft(2, '0')}'
            ..gameKey = 'quake3'
            ..exePath = '/mock/games/g$i/quake3',
      ];
      final (lib, at) = await pumpList(t, list, classic: true);
      expect([for (final r in gameRows(lib).mine) r.id], [for (var i = 1; i <= 40; i++) 'g$i']);
      final panel = t.getRect(find.byKey(const ValueKey<String>('games-list')));
      Rect icon(String id) => t.getRect(find.byKey(ValueKey<String>('game-icon:$id'), skipOffstage: false));
      bool shown(String id) => icon(id).top >= panel.top && icon(id).bottom <= panel.bottom;
      expect(shown('g1'), isTrue);
      expect(shown('g36'), isFalse, reason: 'the list is longer than its panel');

      await click(t, at('g1'));
      for (var i = 0; i < 35; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        await t.pump();
        expect(shown(chosen(t)!), isTrue, reason: 'down to ${chosen(t)}');
      }
      expect(chosen(t), 'g36');
      expect(shown('g1'), isFalse);
      for (var i = 0; i < 35; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pump();
        await t.pump();
        expect(shown(chosen(t)!), isTrue, reason: 'up to ${chosen(t)}');
      }
      expect(chosen(t), 'g1');
    });

    testWidgets('2003 Original: the line under a section title ends 8 px before the list edge at every width', (t) async {
      for (final width in const <double>[240, 290, 420]) {
        // the short list: no scroll bar takes room from the rows
        await pumpList(t, entries(), classic: true, availableClosed: true, size: Size(width, 640));
        final panel = t.getRect(find.byKey(const ValueKey<String>('games-list')));
        final dark = S3.of(t.element(find.byKey(const ValueKey<String>('games-list')))).dark.toARGB32() & 0xFFFFFF;
        late List<int> px;
        await t.runAsync(() async {
          final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final data = (await image.toByteData())!;
          px = <int>[for (var i = 0; i < data.lengthInBytes; i += 4) data.getUint32(i) >> 8];
        });
        int at(double x, int y) => px[y * width.toInt() + x.toInt()];
        // the line under MY GAMES: the one dark row a few pixels under the title
        final top = panel.top.toInt();
        final y = [for (var r = top + 18; r < top + 32; r++) r].firstWhere((r) => at(panel.left + 8, r) == dark && at(panel.left + 60, r) == dark, orElse: () => -1);
        expect(y, isNot(-1), reason: 'width $width: the line is there');
        expect(at(panel.left + 7, y), isNot(dark), reason: 'width $width: 8 px in at the left');
        expect(at(panel.right - 9, y), dark, reason: 'width $width: the line reaches 8 px before the right edge');
        expect(at(panel.right - 7, y), isNot(dark), reason: 'width $width: and ends there');
      }
    });
  });
}
