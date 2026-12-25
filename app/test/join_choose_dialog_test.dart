// Choose a version dialog: Open game folder button and right-click context menu (Open game folder, Remove from list).
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart' show DesktopPlatform;
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'skins_support.dart';
import 'support.dart';

String _expectedDir(String path) => DesktopPlatform.current.isWindows ? path.replaceAll('/', r'\') : path;

void main() {
  tearDown(() {
    Lang.use('English', const <String, String>{});
  });

  final entries = <JoinEntry?>[
    const JoinEntry(id: 'a', title: 'Quake III 1.32b', exe: '/mock/games/q3-a/quake3.exe', gameKey: 'quake3', note: '1.32b'),
    const JoinEntry(id: 'b', title: 'Quake III 1.32c', exe: '/mock/games/q3-b/quake3.exe', gameKey: 'quake3', note: '1.32c'),
    const JoinEntry(id: 'empty', title: 'Steam only', exe: '', gameKey: 'quake3'),
  ];

  for (final skin in everySkin) {
    testWidgets('$skin: Open game folder button fits cleanly, follows selection, and disables on empty exe', (t) async {
      await pumpSkin(t, skin, size: const Size(1300, 900));
      final opened = <String>[];
      final ui = AppJoinUi(
        () => t.element(find.byType(ServerList).first),
        iconOf: (_) => '',
        openFolder: opened.add,
      );
      final future = ui.choose('Quake III Arena', entries);
      await t.pumpAndSettle();

      final dlg = find.byKey(const ValueKey<String>('join-dialog:Choose a version'));
      final chooseBtn = find.byKey(const ValueKey<String>('join-button:Choose executable...'));
      final folderBtn = find.byKey(const ValueKey<String>('join-button:Open game folder'));
      final startBtn = find.byKey(const ValueKey<String>('join-button:Start'));
      final cancelBtn = find.byKey(const ValueKey<String>('join-button:Cancel'));

      expect(dlg, findsOneWidget);
      expect(chooseBtn, findsOneWidget);
      expect(folderBtn, findsOneWidget);
      expect(startBtn, findsOneWidget);
      expect(cancelBtn, findsOneWidget);

      final dlgRect = t.getRect(dlg);
      final chooseRect = t.getRect(chooseBtn);
      final folderRect = t.getRect(folderBtn);
      final startRect = t.getRect(startBtn);
      final cancelRect = t.getRect(cancelBtn);

      expect(chooseRect.left >= dlgRect.left && chooseRect.right <= dlgRect.right, isTrue);
      expect(folderRect.left >= chooseRect.right, isTrue, reason: 'Open game folder sits right next to Choose executable...');
      expect(folderRect.right <= dlgRect.right, isTrue);
      expect(startRect.right <= dlgRect.right && cancelRect.right <= dlgRect.right, isTrue);
      expect(t.takeException(), isNull);

      // Initially selects row 'a'.
      await t.tap(folderBtn);
      await t.pump();
      expect(opened, <String>[_expectedDir('/mock/games/q3-a')]);

      // Switching selection to row 'b' updates the opened folder.
      await t.tap(find.byKey(const ValueKey<String>('choose:b')), warnIfMissed: false);
      await t.pump();
      await t.tap(folderBtn);
      await t.pump();
      expect(opened, <String>[_expectedDir('/mock/games/q3-a'), _expectedDir('/mock/games/q3-b')]);

      // Selecting an entry with an empty executable disables Open game folder.
      await t.tap(find.byKey(const ValueKey<String>('choose:empty')), warnIfMissed: false);
      await t.pump();
      await t.tap(folderBtn);
      await t.pump();
      expect(opened.length, 2, reason: 'disabled Open game folder does nothing on empty exe');

      await t.tap(cancelBtn);
      await t.pumpAndSettle();
      expect(await future, isNull);
      await settle(t);
    });

    testWidgets('$skin: long translations fit in Choose a version footer without overflow', (t) async {
      Lang.use('Long', const <String, String>{
        'Choose executable...': 'Pasirinkti vykdomaji faila...',
        'Open game folder': 'Atidaryti zaidimo aplanka',
        'Start': 'Pradeti',
        'Cancel': 'Atsaukti',
      });
      await pumpSkin(t, skin, size: const Size(1300, 900));
      final ui = AppJoinUi(
        () => t.element(find.byType(ServerList).first),
        iconOf: (_) => '',
        openFolder: (_) {},
      );
      final future = ui.choose('Quake III Arena', entries.take(2).toList());
      await t.pumpAndSettle();

      final dlgRect = t.getRect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')));
      for (final key in const <String>[
        'join-button:Choose executable...',
        'join-button:Open game folder',
        'join-button:Start',
        'join-button:Cancel',
      ]) {
        final r = t.getRect(find.byKey(ValueKey<String>(key)));
        expect(r.left >= dlgRect.left - 0.5 && r.right <= dlgRect.right + 0.5, isTrue, reason: '$skin: $key fits horizontally');
        expect(r.top >= dlgRect.top - 0.5 && r.bottom <= dlgRect.bottom + 0.5, isTrue, reason: '$skin: $key fits vertically');
      }
      expect(t.takeException(), isNull);

      await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
      await t.pumpAndSettle();
      await future;
      await settle(t);
    });

    testWidgets('$skin: right-click context menu opens folder and removes entries including last one', (t) async {
      await pumpSkin(t, skin, size: const Size(1300, 900));
      final opened = <String>[];
      final removed = <String>[];
      final ui = AppJoinUi(
        () => t.element(find.byType(ServerList).first),
        iconOf: (_) => '',
        openFolder: opened.add,
        removeEntry: (e) => removed.add(e.id),
      );
      final two = <JoinEntry?>[
        const JoinEntry(id: 'a', title: 'Quake III 1.32b', exe: '/mock/games/q3-a/quake3.exe', gameKey: 'quake3'),
        const JoinEntry(id: 'b', title: 'Quake III 1.32c', exe: '/mock/games/q3-b/quake3.exe', gameKey: 'quake3'),
      ];
      final future = ui.choose('Quake III Arena', two);
      await t.pumpAndSettle();

      // Right-click row 'b' -> Open game folder.
      await t.tap(find.byKey(const ValueKey<String>('choose:b')), buttons: kSecondaryMouseButton, warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('choose-menu:Open game folder')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('choose-menu:Remove from list')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('choose-menu:Open game folder')));
      await t.pumpAndSettle();
      expect(opened, <String>[_expectedDir('/mock/games/q3-b')]);

      // Right-click row 'b' -> Remove from list.
      await t.tap(find.byKey(const ValueKey<String>('choose:b')), buttons: kSecondaryMouseButton, warnIfMissed: false);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('choose-menu:Remove from list')));
      await t.pumpAndSettle();

      expect(removed, <String>['b']);
      expect(find.byKey(const ValueKey<String>('choose:b')), findsNothing);
      expect(find.byKey(const ValueKey<String>('choose:a')), findsOneWidget);

      // Selection falls back to 'a': clicking footer Open game folder opens 'a'.
      await t.tap(find.byKey(const ValueKey<String>('join-button:Open game folder')));
      await t.pump();
      expect(opened.last, _expectedDir('/mock/games/q3-a'));

      // Remove the last remaining entry 'a'.
      await t.tap(find.byKey(const ValueKey<String>('choose:a')), buttons: kSecondaryMouseButton, warnIfMissed: false);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('choose-menu:Remove from list')));
      await t.pumpAndSettle();

      expect(removed, <String>['b', 'a']);
      expect(find.byKey(const ValueKey<String>('choose:a')), findsNothing);

      // With 0 entries remaining, keys, Start, and Open game folder do not crash or close the dialog.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      await t.tap(find.byKey(const ValueKey<String>('join-button:Open game folder')));
      await t.tap(find.byKey(const ValueKey<String>('join-button:Start')));
      await t.pump();
      expect(opened.length, 2);
      expect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')), findsOneWidget);
      expect(t.takeException(), isNull);

      // Cancel still closes the dialog cleanly.
      await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
      await t.pumpAndSettle();
      expect(await future, isNull);
      await settle(t);
    });

    testWidgets('$skin: incompatible rows render dimmed, auto-select first compatible, show inline reason, and disable Start', (t) async {
      await pumpSkin(t, skin, size: const Size(1300, 900));
      final opened = <String>[];
      final ui = AppJoinUi(
        () => t.element(find.byType(ServerList).first),
        iconOf: (_) => '',
        openFolder: opened.add,
      );
      const incompatRow = JoinEntry(
        id: 'xash-cs15',
        title: 'Counter-Strike 1.5',
        exe: '/mock/games/halflife-xash3d/xash3d.exe',
        gameKey: 'halflife_xash3d',
        note: 'Xash3D',
        launchOptions: '-game cstrike',
        incompatReason: encryptedClientDllXash3dReason,
      );
      const compatRow = JoinEntry(
        id: 'won-cs15',
        title: 'Counter-Strike 1.5',
        exe: '/mock/games/halflife-won/hl.exe',
        gameKey: 'halflife_won',
        note: 'WON 1.1.1.0',
        launchOptions: '-game cstrike',
      );

      // Put incompatible first to verify initial selection skips to the first compatible row.
      final future = ui.choose('Counter-Strike 1.5', const <JoinEntry?>[incompatRow, compatRow]);
      await t.pumpAndSettle();

      // Initially selected row is compatRow: Open game folder opens halflife-won and no inline reason is shown.
      expect(find.byKey(const ValueKey<String>('choose:incompat-reason')), findsNothing);
      await t.tap(find.byKey(const ValueKey<String>('join-button:Open game folder')));
      await t.pump();
      expect(opened, <String>[_expectedDir('/mock/games/halflife-won')]);

      // Select the incompatible row: inline reason appears, Start/Enter/double-click do not launch, Open game folder still works.
      await t.tap(find.byKey(const ValueKey<String>('choose:xash-cs15')), warnIfMissed: false);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('choose:incompat-reason')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('join-button:Start')));
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')), findsOneWidget);

      // Double-click on incompatible row also does not launch.
      await t.tap(find.byKey(const ValueKey<String>('choose:xash-cs15')), warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(find.byKey(const ValueKey<String>('choose:xash-cs15')), warnIfMissed: false);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')), findsOneWidget);

      // Open game folder still works on the incompatible row.
      await t.tap(find.byKey(const ValueKey<String>('join-button:Open game folder')));
      await t.pump();
      expect(opened.last, _expectedDir('/mock/games/halflife-xash3d'));
      expect(t.takeException(), isNull);

      // Selecting the compatible row clears the inline reason and Start launches it.
      await t.tap(find.byKey(const ValueKey<String>('choose:won-cs15')), warnIfMissed: false);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('choose:incompat-reason')), findsNothing);
      await t.tap(find.byKey(const ValueKey<String>('join-button:Start')));
      await t.pumpAndSettle();
      final picked = await future;
      expect(picked?.$1.id, 'won-cs15');
      await settle(t);
    });

    testWidgets('$skin: all-incompatible picker falls back to row 0, shows inline reason, and disables Start', (t) async {
      await pumpSkin(t, skin, size: const Size(1300, 900));
      final opened = <String>[];
      final ui = AppJoinUi(
        () => t.element(find.byType(ServerList).first),
        iconOf: (_) => '',
        openFolder: opened.add,
      );
      const onlyBad = JoinEntry(
        id: 'xash-cs15',
        title: 'Counter-Strike 1.5',
        exe: '/mock/games/halflife-xash3d/xash3d.exe',
        gameKey: 'halflife_xash3d',
        note: 'Xash3D',
        launchOptions: '-game cstrike',
        incompatReason: encryptedClientDllXash3dReason,
      );

      final future = ui.choose('Counter-Strike 1.5', const <JoinEntry?>[onlyBad]);
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('choose:incompat-reason')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('join-button:Start')));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('join-button:Open game folder')));
      await t.pump();
      expect(opened, <String>[_expectedDir('/mock/games/halflife-xash3d')]);

      await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
      await t.pumpAndSettle();
      expect(await future, isNull);
      expect(t.takeException(), isNull);
      await settle(t);
    });

    testWidgets('$skin: hosted resizable DialogHost expands Choose a version chrome and list to 900x700 and sorts columns while preserving selection', (t) async {
      await faces(t);
      final m = model();
      useSkin(m, skin);
      final uiSettings = UiSettings(m.settings);
      t.view.physicalSize = const Size(900, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      late BuildContext host;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: uiSettings.colors,
            metrics: metricsFor(preset: uiSettings.preset, textPx: uiSettings.textPx),
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => DialogHost(
                    sizes: <Size>[],
                    resizable: true,
                    child: Builder(
                      builder: (c) {
                        host = c;
                        return const SizedBox.expand();
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final opened = <String>[];
      final joinUi = AppJoinUi(() => host, iconOf: (_) => '', openFolder: opened.add);
      const sortRows = <JoinEntry?>[
        JoinEntry(id: 'tfc', title: 'Team Fortress Classic 1.5', note: 'WON 1.1.1.0', exe: '/mock/games/zeta/hl.exe', gameKey: 'halflife_won'),
        JoinEntry(id: 'dmc', title: 'Deathmatch Classic', note: 'Steam', exe: '/mock/games/alpha/hl.exe', gameKey: 'halflife_steam'),
        JoinEntry(id: 'ric', title: 'Ricochet', note: 'WON 1.0.1.6', exe: '/mock/games/mid/hl.exe', gameKey: 'halflife_won'),
        null,
        JoinEntry(id: 'xash-z', title: 'Xash3D Zeta', note: 'Xash3D', exe: '/mock/games/xash-z/xash3d.exe', gameKey: 'halflife_xash3d'),
        JoinEntry(id: 'xash-a', title: 'Xash3D Alpha', note: 'Xash3D', exe: '/mock/games/xash-a/xash3d.exe', gameKey: 'halflife_xash3d'),
      ];

      final future = joinUi.choose('Half-Life', sortRows);
      await t.pumpAndSettle();

      // Dialog chrome and list must fill the hosted 900x700 resizable viewport.
      final dlgRect = t.getRect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')));
      expect(dlgRect.width, greaterThanOrEqualTo(890), reason: '$skin: dialog width fills 900px viewport');
      expect(dlgRect.height, greaterThanOrEqualTo(690), reason: '$skin: dialog height fills 700px viewport');

      final oldPanel = find.byKey(const ValueKey<String>('choose-list'));
      final listFinder = oldPanel.evaluate().isNotEmpty
          ? oldPanel
          : find.descendant(
              of: find.byKey(const ValueKey<String>('join-dialog:Choose a version')),
              matching: find.byType(ListView),
            );
      final listRect = t.getRect(listFinder);
      expect(listRect.width, greaterThanOrEqualTo(750), reason: '$skin: list expands horizontally');
      expect(listRect.height, greaterThanOrEqualTo(400), reason: '$skin: list expands vertically beyond fixed height');

      List<String> rowOrder() {
        const ids = <String>['tfc', 'dmc', 'ric', 'xash-z', 'xash-a'];
        final pos = <(String, double)>[
          for (final id in ids) (id, t.getRect(find.byKey(ValueKey<String>('choose:$id'))).top),
        ]..sort((a, b) => a.$2.compareTo(b.$2));
        return [for (final p in pos) p.$1];
      }

      // Default open preserves input compatibility order.
      expect(rowOrder(), <String>['tfc', 'dmc', 'ric', 'xash-z', 'xash-a']);

      // Select 'ric' before sorting so we verify selection stays pinned to 'ric'.
      await t.tap(find.byKey(const ValueKey<String>('choose:ric')), warnIfMissed: false);
      await t.pump();

      // Sort by Game ascending (each section around null sorts independently), then descending.
      await t.tap(find.byKey(const ValueKey<String>('choose-col:game')));
      await t.pump();
      expect(rowOrder(), <String>['dmc', 'ric', 'tfc', 'xash-a', 'xash-z']);

      await t.tap(find.byKey(const ValueKey<String>('choose-col:game')));
      await t.pump();
      expect(rowOrder(), <String>['tfc', 'ric', 'dmc', 'xash-z', 'xash-a']);

      // Sort by Version ascending, then descending.
      await t.tap(find.byKey(const ValueKey<String>('choose-col:version')));
      await t.pump();
      expect(rowOrder().sublist(0, 3), <String>['dmc', 'ric', 'tfc']);

      await t.tap(find.byKey(const ValueKey<String>('choose-col:version')));
      await t.pump();
      expect(rowOrder().sublist(0, 3), <String>['tfc', 'ric', 'dmc']);

      // Sort by File ascending, then descending.
      await t.tap(find.byKey(const ValueKey<String>('choose-col:file')));
      await t.pump();
      expect(rowOrder(), <String>['dmc', 'ric', 'tfc', 'xash-a', 'xash-z']);

      await t.tap(find.byKey(const ValueKey<String>('choose-col:file')));
      await t.pump();
      expect(rowOrder(), <String>['tfc', 'ric', 'dmc', 'xash-z', 'xash-a']);

      // Selection stayed on 'ric' across all sorts.
      await t.tap(find.byKey(const ValueKey<String>('join-button:Open game folder')));
      await t.pump();
      expect(opened, <String>[_expectedDir('/mock/games/mid')]);

      await t.tap(find.byKey(const ValueKey<String>('join-button:Start')));
      await t.pumpAndSettle();
      final picked = await future;
      expect(picked?.$1.id, 'ric');
      expect(t.takeException(), isNull);
      await settle(t);
    });
  }

  test('JoinController.removeEntry persists removal to library.json', () {
    final fs = MemLibFs();
    final e1 = LibraryEntry(id: '11111111-1111-4111-8111-111111111111')
      ..title = 'Quake III A'
      ..exePath = '/mock/games/q3-a/quake3.exe'
      ..gameKey = 'quake3';
    final e2 = LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
      ..title = 'Quake III B'
      ..exePath = '/mock/games/q3-b/quake3.exe'
      ..gameKey = 'quake3';
    final lib = Library(fs, '/user')..entries.addAll(<LibraryEntry>[e1, e2]);
    final appLib = AppLibrary(catalog, lib, fs: fs);
    final join = JoinController(
      model: model(),
      ui: _NoopUi(),
      launcher: FakeLauncher(),
      store: MemStore(),
      system: FakeSystem(),
      library: appLib,
    );

    final target = join.choices.firstWhere((e) => e.id == e1.id);
    expect(join.removeEntry(target), isTrue);
    expect(appLib.lib.entries.map((e) => e.id), <String>[e2.id]);
    expect(join.choices.map((e) => e.id), <String>[e2.id]);
    final saved = String.fromCharCodes(fs.read('/user/library.json', max: 1 << 20)!);
    expect(saved, isNot(contains(e1.id)));
    expect(saved, contains(e2.id));
    join.dispose();
  });
}

class _NoopUi implements JoinUi {
  @override
  Future<String> ask(String title, String text, List<String> buttons) async => 'Cancel';

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async => ('Cancel', false);

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async => null;

  @override
  void clipboard(String text) {}

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
}
