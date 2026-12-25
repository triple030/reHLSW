// 13 S95, 05: the Servers window offers the same functions with the same result in every skin.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/traffic.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show NavBar;
import 'package:rehlsw/ui/servers/classic_servers.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/servers/retro_look.dart';
import 'package:rehlsw/ui/servers/retro_modern.dart';
import 'package:rehlsw/ui/servers/retro_servers.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/resize_watch.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ServerRecord, maxListFile;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart';
import 'support.dart';

/// A window title: drawn as text or in a TitleBar.
Finder titled(String title) => find.byWidgetPredicate(
  (w) => (w is Text && (w.data ?? '').contains(title)) || (w is TitleBar && w.title.contains(title)),
);

/// Labels of the menu panels open now (MenuShots), one list per panel.
List<String> openMenus() => <String>[
  for (final l in MenuShots.text.split('\n'))
    if (l.isNotEmpty) l.split('\t').last,
];

Future<List<String>> menuAfter(WidgetTester t, Future<void> Function() open) async {
  MenuShots.on = true;
  await open();
  await t.pump();
  await t.pump();
  final out = openMenus();
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await t.pump();
  MenuShots.on = false;
  return out;
}

Future<void> rightClick(WidgetTester t, Offset at) async {
  final g = await t.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await t.pump();
}

void main() {
  final rowMenus = <String, List<String>>{};
  final columnMenus = <String, List<String>>{};
  for (final skin in everySkin) {
    group(skin, () {
      testWidgets('every tab is reachable and opens its list', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        for (final tab in <ServersTab>[ServersTab.lists, ServersTab.history, ServersTab.lan, ServersTab.internet]) {
          if (!isRetro(skin)) {
            expect(skinTab(skin, tab), findsOneWidget, reason: '$tab');
          }
          await chooseTab(t, skin, tab);
          await t.pump();
          expect(m.tab, tab, reason: '$skin $tab');
        }
        await settle(t);
      });

      testWidgets('Refresh all asks the sources, Quick refresh the listed servers', (t) async {
        final (_, _, net) = await pumpSkin(t, skin);
        final scans = net.scans;
        await t.tap(skinButton(skin, 'Refresh all'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump();
        expect(net.scans, scans + 1);
        final rq = net.requeries;
        await t.tap(skinButton(skin, 'Quick refresh'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump();
        expect(net.requeries, greaterThan(rq));
        await settle(t);
      });

      testWidgets('every filter is there and sets the model', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin);
        await openFilters(t, skin, ui);
        for (final k in const <String>['filter:name', 'filter:map', 'filter:latency', 'filter:version', 'filter:mode']) {
          expect(find.byKey(ValueKey<String>(k)), findsOneWidget, reason: k);
        }
        await t.enterText(find.descendant(of: find.byKey(const ValueKey<String>('filter:name')), matching: find.byType(EditableText)), 'Server 1');
        await t.pump();
        expect(m.fName, 'Server 1');
        await t.enterText(find.descendant(of: find.byKey(const ValueKey<String>('filter:map')), matching: find.byType(EditableText)), 'dm6');
        await t.pump();
        expect(m.fMap, 'dm6');
        final checks = <String, bool Function()>{
          'Server not full': () => m.fNotFull,
          'Has users playing': () => m.fHasPlayers,
          'Is not password protected': () => m.fNoPassword,
          'Hide unresponsive': () => m.hideDead,
          'Hide fake servers': () => m.hideFake,
        };
        for (final e in checks.entries) {
          final f = find.byKey(ValueKey<String>('check:${e.key}'));
          expect(f, findsOneWidget, reason: e.key);
          final before = e.value();
          await t.tap(f);
          await t.pump();
          expect(e.value(), !before, reason: '$skin ${e.key}');
        }
        await settle(t);
      });

      testWidgets('the row menu has the same entries', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        final row = find.byKey(ValueKey<String>('row:${m.view.first.key}'));
        expect(row, findsOneWidget);
        rowMenus[skin] = await menuAfter(t, () => rightClick(t, t.getCenter(row)));
        expect(rowMenus[skin], isNotEmpty);
        if (skin != allSkins.first) {
          expect(rowMenus[skin], rowMenus[allSkins.first]);
        }
        await settle(t);
      });

      testWidgets('the column menu has the same entries', (t) async {
        await pumpSkin(t, skin);
        final h = find.byKey(const ValueKey<String>('header:Map'));
        expect(h, findsWidgets);
        columnMenus[skin] = await menuAfter(t, () => rightClick(t, t.getCenter(h.first)));
        expect(columnMenus[skin], isNotEmpty);
        if (skin != allSkins.first) {
          expect(columnMenus[skin], columnMenus[allSkins.first]);
        }
        await settle(t);
      });

      testWidgets('a click on a column title sorts by it, a second turns it round', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        final h = find.byKey(const ValueKey<String>('header:Players'));
        await t.tap(h.first);
        await t.pump();
        expect(m.sortColumn, 'players');
        final asc = m.sortAsc;
        await t.tap(h.first);
        await t.pump();
        expect(m.sortAsc, !asc);
        await settle(t);
      });

      testWidgets('keyboard: arrows move the selection, Ctrl+A selects all', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        final first = m.view.first;
        await t.tap(find.byKey(ValueKey<String>('row:${first.key}')));
        await t.pump();
        expect(m.selected?.key, first.key);
        final idx = m.view.indexWhere((r) => r.key == first.key);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        expect(m.selected?.key, m.view[idx + 1].key);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyA);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pump();
        expect(m.selection.length, m.view.length);
        await settle(t);
      });

      testWidgets('Rcon opens and closes the Rcon band', (t) async {
        final (_, ui, _) = await pumpSkin(t, skin);
        await t.tap(skinButton(skin, 'Rcon'));
        await t.pump();
        expect(ui.rcon, isTrue);
        expect(find.byType(RconBand), findsOneWidget);
        // the button shows the band is open, as Change filters does (old 2003 picture 08-rcon-panel: pushed in)
        final b = t.widget<SkinButton>(find.descendant(of: skinButton(skin, 'Rcon'), matching: find.byType(SkinButton), matchRoot: true).first);
        expect(b.toggle && b.on, isTrue, reason: skin);
        await t.tap(skinButton(skin, 'Rcon'));
        await t.pump();
        expect(ui.rcon, isFalse);
        expect(find.byType(RconBand), findsNothing);
        await settle(t);
      });

      testWidgets('a footer notice shows (copy, paste, errors: 05 L32)', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        m.note = 'Copied 198.51.100.1:27960';
        m.touched();
        await t.pump();
        expect(noticeText(t), contains('Copied 198.51.100.1:27960'), reason: skin);
        await settle(t);
      });

      testWidgets('(M fake hidden) and (N ignored) of the count line open their lists (04 F20, 05 L36)', (t) async {
        var clock = DateTime(2026, 12, 2, 12);
        final (m, ui, _) = await pumpSkin(t, skin, setUp: (ui) => ui.setFilters(false), now: () => clock);
        m.setFilters(fake: true);
        await t.pump();
        expect(footerText(t), contains('servers'));
        await t.tap(find.byKey(const ValueKey<String>('fake-link')));
        await t.pump();
        await t.pump();
        expect(titled(m.fakeReport().$1), findsWidgets, reason: skin);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t);
        expect(find.text(m.fakeReport().$1), findsNothing);
        m.ignore(<ListRow>[m.view.first]);
        await t.pump();
        // the notice "Ignored ..." first, then the count line again
        clock = clock.add(const Duration(seconds: 5));
        await t.pump(const Duration(seconds: 5));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey<String>('ignored-link')), findsOneWidget, reason: skin);
        await t.tap(find.byKey(const ValueKey<String>('ignored-link')));
        await t.pump();
        await t.pump();
        expect(find.byKey(ValueKey<String>('ignored:${m.ignored.all.first}')), findsOneWidget, reason: skin);
        await settle(t);
      });

      testWidgets('Add a server: its field takes the keys at once, Escape closes it, the rows under it get nothing', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        await t.tap(find.byKey(ValueKey<String>('row:${m.view.first.key}')));
        await t.pump();
        await skinAction(t, skin, 'Add a server');
        await t.pump();
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:Add a server')), findsOneWidget);
        expect((FocusManager.instance.primaryFocus?.context?.widget as Focus?)?.debugLabel, 'EditableText', reason: skin);
        final before = m.selected?.key;
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        expect(m.selected?.key, before, reason: 'an arrow in the dialog moved the list under it');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:Add a server')), findsNothing, reason: skin);
        await settle(t);
      });

      testWidgets('Sources: Escape closes it', (t) async {
        await pumpSkin(t, skin);
        await skinAction(t, skin, 'Sources');
        await t.pump();
        await t.pump();
        expect(titled('Server sources'), findsWidgets);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(titled('Server sources'), findsNothing, reason: skin);
        await settle(t);
      });

      // 13 S97m, S98k: News is removed from all menus and nav bars; every remaining symbol is live.
      testWidgets('13 S97m, S98k: reHLSW nav bar has no News, and every symbol is live', (t) async {
        await pumpSkin(t, skin);
        if (skin == 'reHLSW') {
          expect(find.byKey(const ValueKey<String>('nav:News')), findsNothing);
          expect(t.widget<NavBar>(find.byType(NavBar)).built, const <int>{0, 1, 2});
        }
        await settle(t);
      });

      testWidgets('without a game the hint names the place of the game choice, and it is there (05 L24, L28)', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin, game: false, setUp: (ui) => ui.setFilters(true));
        expect(m.game, isEmpty);
        final hint = find.textContaining('Choose a game in the');
        expect(hint, findsOneWidget);
        final text = t.widget<Text>(hint).data!;
        if (text.contains('sidebar')) {
          expect(find.byKey(const ValueKey<String>('game-picker')), findsOneWidget, reason: skin);
        } else {
          expect(text, contains(isRetro(skin) ? 'Game box above' : 'filter below'));
          expect(find.byKey(const ValueKey<String>('filter:game')), findsOneWidget, reason: skin);
        }
        await settle(t);
      });

      testWidgets('History: Del takes the chosen server out, Ctrl+Z puts it back at its place (05 L19, L22a)', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        for (var i = 0; i < 3; i++) {
          m.history.record(q3, '198.51.100.${i + 1}', 27960, 0, 'Server $i');
        }
        await chooseTab(t, skin, ServersTab.history);
        await t.pump();
        expect(m.view.length, 3);
        final mid = m.view[1];
        await t.tap(find.byKey(ValueKey<String>('row:${mid.key}')));
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.delete);
        await t.pump();
        expect(m.history.all.length, 2, reason: skin);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pump();
        expect(m.history.all.length, 3, reason: skin);
        expect(m.view[1].key, mid.key);
        await settle(t);
      });

      testWidgets('right click on Connect: Connect using other client and Auto-retry (05 L0)', (t) async {
        await pumpSkin(t, skin);
        final menus = await menuAfter(t, () => rightClick(t, t.getCenter(skinButton(skin, 'Connect').first)));
        expect(menus, hasLength(1), reason: skin);
        expect(menus.single, startsWith('~[ ] Connect using other client... | [x] Auto-retry'), reason: skin);
        await settle(t);
      });

      testWidgets('the mods of the chosen game are reachable and filter the list (05 L14c, L28a)', (t) async {
        const sep = ServersModel.modSep;
        final net = FakeNet(internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[
            for (var i = 0; i < 3; i++) rec('osp $i', '198.51.100.${i + 1}', 27960).copyWith(folder: 'osp'),
            rec('cpma', '198.51.100.9', 27960).copyWith(folder: 'cpma'),
          ],
        });
        final (m, _, _) = await pumpSkin(t, skin, net: net, setUp: (ui) => ui.setFilters(true));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump();
        if (isClassic(skin) || isRetro(skin)) {
          await t.tap(find.byKey(const ValueKey<String>('filter:game')));
          await t.pump();
          await t.pump();
          // the mod entry stands in the open Game list: pick it by the keyboard (first letter of its name)
          final label = m.gameChoiceLabel('$q3${sep}osp');
          final at = m.gameChoices.indexOf('$q3${sep}osp');
          expect(at, greaterThan(m.gameChoices.indexOf(q3)), reason: label);
          await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await t.pump();
          await t.sendKeyEvent(LogicalKeyboardKey.enter);
          await t.pump();
          await t.pump();
        } else {
          m.togglePin(q3);
          await t.pump();
          await t.tap(find.byKey(const ValueKey<String>('fold:$q3')));
          await t.pump();
          await t.tap(find.byKey(const ValueKey<String>('game:$q3${sep}osp')));
          await t.pump();
        }
        expect(m.game, '$q3${sep}osp', reason: skin);
        expect(<String>[for (final r in m.view) r.rec.folder], everyElement('osp'));
        await settle(t);
      });

      testWidgets('a double click on a row and Enter both start the join (07)', (t) async {
        final l = FakeLauncher();
        final (m, _, _) = await pumpSkin(t, skin, launcher: l);
        int shown() => find.byWidgetPredicate((_) => true).evaluate().length;
        final row = find.byKey(ValueKey<String>('row:${m.view.first.key}'));
        await t.tap(row);
        await t.pump();
        final before = shown();
        await t.tap(row);
        await t.pump();
        await t.pump();
        expect(shown() != before || l.started.isNotEmpty, isTrue, reason: '$skin: the double click did nothing');
        await settle(t);
      });

      testWidgets('a column edge drags its width, kept in srv.cols; Reset column width drops it (05 L25)', (t) async {
        final (_, ui, _) = await pumpSkin(t, skin);
        final edge = find.byKey(const ValueKey<String>('resize:Map'));
        expect(edge, findsOneWidget);
        final w0 = t.getSize(find.byKey(const ValueKey<String>('header:Map')).first).width;
        await t.drag(edge, const Offset(40, 0));
        await t.pump();
        expect(ui.columnWidths['Map'], isNotNull, reason: skin);
        expect(ui.columnWidths['Map']! - w0, closeTo(40, 6), reason: skin);
        ui.resetColumnWidths();
        await t.pump();
        expect(ui.columnWidths, isEmpty);
        await settle(t);
      });

      testWidgets('an empty list says what to do, only with ways this skin has; the hint follows the rows (05 L17, L24)', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        // the hint is asked again whenever the rows change, so a scan's progress is never stale
        expect(t.widget<ServerList>(find.byType(ServerList)).emptyOf, isNotNull, reason: skin);
        await chooseTab(t, skin, ServersTab.lists);
        await t.pump();
        expect(m.view, isEmpty);
        final hint = t.widget<Text>(find.textContaining('This list is empty')).data!;
        final paste = find.byType(PasteBar).evaluate().isNotEmpty;
        // reHLSW Retro has IP/Port above the list (13 S100i)
        expect(hint.contains('above'), paste || isRetro(skin), reason: '$skin: "$hint"');
        // Ctrl+V on the list adds what the hint promises
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          return call.method == 'Clipboard.getData' ? <String, Object?>{'text': '198.51.100.50:27960'} : null;
        });
        addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
        await t.tap(find.byType(ServerList));
        await t.pump();
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyV);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
        expect(m.lists.entries(m.lists.current).length, 1, reason: skin);
        await settle(t);
      });

      testWidgets('while a scan runs the footer says so', (t) async {
        final (m, _, net) = await pumpSkin(t, skin);
        net.hold = Completer<void>();
        unawaited(m.refreshAll());
        await t.pump();
        expect(m.scanning, isTrue);
        expect(footerText(t), contains('servers answered'), reason: skin);
        net.hold!.complete();
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await settle(t);
      });
    });
  }

  group('Settings Interface persistence and startWindow fallback', () {
    test('setStartWindow and setCloseOnLaunch persist immediately and unknown startWindow falls back to Servers', () {
      final m = model(net: q3Net());
      m.settings.set('app.startWindow', 'news');
      var saves = 0;
      final ctl = SettingsController(
        ui: UiSettings(m.settings),
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        saveNow: () => saves++,
      );
      addTearDown(ctl.dispose);

      expect(ctl.startWindow, 'Servers');

      ctl.setStartWindow('Games');
      expect(m.settings.get('app.startWindow'), 'Games');
      expect(saves, 1);

      ctl.setStartWindow('news');
      expect(ctl.startWindow, 'Servers');
      expect(m.settings.get('app.startWindow'), 'Servers');
      expect(saves, 2);

      ctl.setCloseOnLaunch(true);
      expect(m.settings.getBool('app.closeOnLaunch', false), isTrue);
      expect(saves, 3);
    });
  });

  group('Sources button and menu disabled when no game is selected', () {
    testWidgets('Modern: Sources button is disabled when game is empty and enabled after choosing a game', (t) async {
      final m = model(net: q3Net());
      await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1300, 900));
      await t.pump();

      final btn = t.widget<SkinButton>(find.byKey(const ValueKey<String>('button:sources')));
      expect(btn.onTap, isNull);

      m.chooseGame(q3);
      await t.pump();
      final enabledBtn = t.widget<SkinButton>(find.byKey(const ValueKey<String>('button:sources')));
      expect(enabledBtn.onTap, isNotNull);
    });

    for (final (skin, theme) in const <(String, String)>[
      ('2003', '2003 Original'),
    ]) {
      testWidgets('Classic $theme: Sources button is disabled when game is empty', (t) async {
        final (m, _, _) = await pumpSkin(t, skin, game: false);

        final sourcesBtn = t.widget<SkinButton>(
          find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Sources'),
        );
        expect(sourcesBtn.onTap, isNull);

        m.chooseGame(q3);
        await t.pump();
        final activeBtn = t.widget<SkinButton>(
          find.byWidgetPredicate((w) => w is SkinButton && w.label == 'Sources'),
        );
        expect(activeBtn.onTap, isNotNull);
        await settle(t);
      });
    }

    testWidgets('Retro: Server list > Sources... is disabled when game is empty', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', 'reHLSW Retro')
        ..set('ui.theme', 'Retro Dark');
      await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1300, 900));
      await t.pump();

      MenuShots.on = true;
      addTearDown(() => MenuShots.on = false);
      await t.tap(find.byKey(const ValueKey<String>('win-menu:Server list')));
      await t.pump();
      await t.pump();
      expect(MenuShots.text, contains('~Sources...'));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
    });
  });

  group('Retro Server list menu and multi-select Delete', () {
    testWidgets('Server list > Delete is disabled with 1 list and deletes current list when 2+ lists exist', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', 'reHLSW Retro')
        ..set('ui.theme', 'Retro Dark');
      m.setTab(ServersTab.lists);
      await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1300, 900));
      await t.pump();

      MenuShots.on = true;
      addTearDown(() => MenuShots.on = false);
      await t.tap(find.byKey(const ValueKey<String>('win-menu:Server list')));
      await t.pump();
      await t.pump();
      expect(MenuShots.text, contains('~Delete'));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();

      final created = m.newList('Clan');
      expect(created, 'Clan');
      m.useList('Clan');
      await t.pump();

      await t.tap(find.byKey(const ValueKey<String>('win-menu:Server list')));
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const ValueKey<String>('win-entry:delete-list')));
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
      await t.pump();
      expect(m.listNames, isNot(contains('Clan')));
    });

    testWidgets('Retro Server > Delete (Ctrl+D) deletes the full multi-selection', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', 'reHLSW Retro')
        ..set('ui.theme', 'Retro Dark');
      m.setTab(ServersTab.lists);
      m.paste('198.51.100.1:27960\n198.51.100.2:27960\n198.51.100.3:27960');
      await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1300, 900));
      await t.pump();
      expect(m.view, hasLength(3));

      m.selectAll();
      await t.pump();
      expect(m.selection, hasLength(3));

      await t.tap(find.byKey(const ValueKey<String>('win-menu:Server')));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Delete').last);
      await t.pump();
      expect(m.view, isEmpty);
    });
  });

  group('Retro Modern toolbar toggle state', () {
    testWidgets('Retro Dark forwards toggle and checked state to SkinButton for Rcon, Games, and Preview', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', 'reHLSW Retro')
        ..set('ui.theme', 'Retro Dark');
      final ui = UiSettings(m.settings)
        ..setRcon(true)
        ..setInfo(true);
      await pumpApp(t, m, ui: ui, size: const Size(1300, 900));
      await t.pump();

      SkinButton toolBtn(String id) => t.widget<SkinButton>(
        find.descendant(
          of: find.byKey(ValueKey<String>('win-tool:$id')),
          matching: find.byType(SkinButton),
        ),
      );

      expect(toolBtn('rcon').toggle, isTrue);
      expect(toolBtn('rcon').on, isTrue);
      expect(toolBtn('info').toggle, isTrue);
      expect(toolBtn('info').on, isTrue);
      expect(toolBtn('games').toggle, isTrue);
      expect(toolBtn('games').on, isFalse);

      ui.setRcon(false);
      await t.pump();
      expect(toolBtn('rcon').on, isFalse);
    });
  });

  group('Ctrl+F focus in Classic skins', () {
    for (final (skin, theme) in const <(String, String)>[
      ('2003', '2003 Original'),
    ]) {
      testWidgets('Ctrl+F opens Filters and focuses filter:name in $theme', (t) async {
        final (_, ui, _) = await pumpSkin(t, skin, setUp: (ui) => ui.setFilters(false));

        expect(ui.filters, isFalse);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyF);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pump();
        await t.pump();

        expect(ui.filters, isTrue);
        final editable = t.widget<EditableText>(
          find.descendant(
            of: find.byKey(const ValueKey<String>('filter:name')),
            matching: find.byType(EditableText),
          ),
        );
        expect(editable.focusNode.hasFocus, isTrue);
        await settle(t);
      });
    }
  });

  group('Auto-retry cancel parity in Classic and Retro', () {
    for (final (skin, theme) in const <(String, String)>[
      ('2003', '2003 Original'),
    ]) {
      testWidgets('Classic $theme surfaces active Auto-retry and Cancel callback', (t) async {
        final m = model(net: q3Net());
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', theme);
        final ui = UiSettings(m.settings);
        final list = ServerListController(m, ui);
        final rcon = RconController(catalog: catalog, store: MemStore(), open: (_, _, _, _, {user = ''}) => throw StateError('unused'));
        addTearDown(() {
          list.dispose();
          rcon.dispose();
        });
        var cancelled = 0;
        t.view.physicalSize = const Size(1300, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          RehlswHost(
            colors: classicSkinThemes[theme],
            child: ClassicServersView(
              model: m,
              ui: ui,
              listController: list,
              listKey: GlobalKey(),
              actions: ServerListActions(onOpen: (_) {}, onMenu: (_, _) {}),
              rcon: rcon,
              emptyText: '',
              onFiltersToggle: () {},
              onAddServer: () {},
              onSources: () {},
              onRconToggle: () {},
              onGames: () {},
              onSettings: () {},
              onConnect: () {},
              onQuickRefresh: null,
              onRefreshAll: null,
              retrying: '198.51.100.5:27960',
              onCancelRetry: () => cancelled++,
            ),
          ),
        );
        await t.pump();

        final cancel = find.byKey(const ValueKey<String>('retry-cancel'));
        expect(cancel, findsOneWidget);
        await t.tap(cancel);
        await t.pump();
        expect(cancelled, 1);
      });
    }

    testWidgets('Retro surfaces active Auto-retry and Cancel callback in status bar', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', 'reHLSW Retro')
        ..set('ui.theme', 'Retro Dark');
      final ui = UiSettings(m.settings);
      final traffic = TrafficMeter(m.net.traffic);
      addTearDown(traffic.dispose);
      var cancelled = 0;
      t.view.physicalSize = const Size(1300, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        RehlswHost(
          colors: RehlswColors.dark,
          child: RetroScope(
            look: const ModernShellLook(),
            child: RetroServersView(
              model: m,
              ui: ui,
              traffic: traffic,
              body: (_) => const SizedBox.shrink(),
              onConnect: () {},
              onConnectMenu: (_) {},
              onQuickRefresh: null,
              onRefreshAll: null,
              onRconToggle: () {},
              onInfoToggle: () {},
              onFiltersToggle: () {},
              onAddServer: () {},
              onSources: () {},
              onLists: () {},
              onGames: () {},
              onSettings: () {},
              onAbout: () {},
              onProperties: () {},
              onDelete: null,
              onFakes: () {},
              onIgnored: () {},
              retrying: '198.51.100.5:27960',
              onCancelRetry: () => cancelled++,
            ),
          ),
        ),
      );
      await t.pump();

      final cancel = find.byKey(const ValueKey<String>('retry-cancel'));
      expect(cancel, findsOneWidget);
      await t.tap(cancel);
      await t.pump();
      expect(cancelled, 1);
    });
  });

  group('No News nav/menu item in any skin', () {
    for (final skin in allSkins) {
      testWidgets('$skin has no News nav/menu item', (t) async {
        await pumpSkin(t, skin);
        expect(find.byKey(const ValueKey<String>('nav:News')), findsNothing, reason: skin);
        expect(find.byKey(const ValueKey<String>('win-entry:news')), findsNothing, reason: skin);
        await settle(t);
      });
    }
  });

  for (final skin in allSkins) {
    testWidgets('$skin: pumpSkin gives the skin its own theme, shell and pixel fonts', (t) async {
      await pumpSkin(t, skin);
      final ctx = t.element(find.byType(ServerList));
      final kit = RehlswTheme.of(ctx).kit;
      expect(isClassic(skin) ? kit?.classic : kit?.classic, isClassic(skin) ? skin : isNull, reason: skin);
      expect(_key('servers-sidebar'), skin == 'reHLSW' ? findsOneWidget : findsNothing, reason: skin);
      expect(_key('classic-servers'), isClassic(skin) ? findsOneWidget : findsNothing, reason: skin);
      // the test font draws every glyph a square: a loaded pixel face does not
      final tp = TextPainter(text: const TextSpan(text: 'Servers', style: TextStyle(fontFamily: 'Px Tahoma 11', fontSize: 11)), textDirection: TextDirection.ltr)..layout();
      expect(tp.width, lessThan(7 * 11 - 10));
      await settle(t);
    });

    testWidgets('$skin: after a dialog closes by Escape the list has the keys again (ModalKeys)', (t) async {
      final (m, _, _) = await pumpSkin(t, skin);
      await t.tap(find.byKey(ValueKey<String>('row:${m.view.first.key}')));
      await t.pump();
      for (final b in const <String>['Add a server', 'Sources']) {
        final before = m.view.indexOf(m.selected!);
        await t.tap(skinButton(skin, b));
        await t.pump();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        expect(m.view.indexOf(m.selected!), before + 1, reason: '$skin: arrow after $b closed');
      }
      await settle(t);
    });

    testWidgets('$skin: the empty list hint follows a scan when only the rows tick (05 L0, L24)', (t) async {
      final (m, _, _) = await pumpSkin(t, skin);
      m.setFilters(name: 'no such server zz');
      await t.pump();
      expect(m.view, isEmpty);
      m.internetList!
        ..scanning = true
        ..status = 'Asking'
        ..asked = 40
        ..answered = 3;
      m.rowsTouched();
      await t.pump();
      expect(find.textContaining('3 of 40'), findsWidgets, reason: skin);
      m.internetList!.answered = 7;
      m.rowsTouched();
      await t.pump();
      expect(find.textContaining('7 of 40'), findsWidgets, reason: skin);
      m.internetList!.scanning = false;
      m.touched();
      await settle(t);
    });

    testWidgets('$skin: the drop mark stands where the column lands, to the right too (05 L25)', (t) async {
      await pumpSkin(t, skin, size: const Size(1600, 900));
      final from = t.getCenter(_header('Game'));
      final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
      final to = t.getCenter(_header('Map'));
      for (var i = 1; i <= 6; i++) {
        await g.moveTo(Offset.lerp(from, to, i / 6)!);
        await t.pump();
      }
      final mark = t.getRect(_key('column-drop'));
      final map = t.getRect(_header('Map'));
      expect((mark.center.dx - map.right).abs(), lessThanOrEqualTo(2), reason: '$skin: mark $mark, Map $map');
      await g.up();
      await t.pump();
      expect(t.getTopLeft(_header('Game')).dx, greaterThan(t.getTopLeft(_header('Map')).dx), reason: '$skin: Game after Map');
      // the mark was the gap the column goes into: between Map and the column after it
      expect((t.getRect(_header('Game')).right - mark.center.dx).abs(), lessThanOrEqualTo(2), reason: '$skin: Game ends where the mark was');
      await settle(t);
    });

    testWidgets('$skin: a size drag keeps selection and place, shows filter changes and the rows a taller window holds', (t) async {
      ResizeWatch.instance.start();
      addTearDown(ResizeWatch.instance.stop);
      final (m, _, _) = await pumpSkin(t, skin, net: _manyNet(200), size: const Size(1280, 720));
      await t.pump(const Duration(milliseconds: 200));
      final list = ServerListController.last!;
      list.scrollTo(30);
      m.select(m.view[34]);
      await t.pump();
      final first = list.firstRow;
      final shown = <String>{for (final r in m.view) if (find.byKey(ValueKey<String>('row:${r.key}')).evaluate().isNotEmpty) r.key};
      for (var i = 1; i <= 20; i++) {
        t.view.physicalSize = Size(1280 + 5.0 * i, 720 + 10.0 * i);
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(ResizeWatch.instance.active.value, isTrue);
      final during = <String>{for (final r in m.view) if (find.byKey(ValueKey<String>('row:${r.key}')).evaluate().isNotEmpty) r.key};
      expect(during.length, greaterThan(shown.length), reason: '$skin: a taller window shows more rows while dragging');
      await t.pump(const Duration(milliseconds: 150));
      await t.pump();
      expect(ResizeWatch.instance.active.value, isFalse);
      expect(m.selected?.rec.name, 'Server 34', reason: skin);
      expect(list.firstRow, first, reason: '$skin: the list keeps its place');
      // a change of the rows during a drag shows at once
      final gone = m.view[34].key;
      t.view.physicalSize = const Size(1300, 900);
      await t.pump(const Duration(milliseconds: 16));
      m.setFilters(name: 'Server 19');
      await t.pump(const Duration(milliseconds: 16));
      expect(ResizeWatch.instance.active.value, isTrue);
      expect(find.byKey(ValueKey<String>('row:${m.view.first.key}')), findsOneWidget);
      expect(find.byKey(ValueKey<String>('row:$gone')), findsNothing);
      m.setFilters(name: '');
      await settle(t);
    });
  }

  testWidgets('13 S97k: a live switch to an Original theme widens a narrower window once', (t) async {
    final grown = <Size>[];
    Widget frame(RehlswColors c) => Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: c,
        child: WindowFrame(pixelMinSize: const Size(1080, 600), onMinGrow: grown.add, child: const SizedBox()),
      ),
    );
    await t.pumpWidget(frame(RehlswColors.dark));
    expect(grown, isEmpty);
    await t.pumpWidget(frame(classicSkinThemes['2003 Original']!));
    expect(grown, <Size>[const Size(1080, 600)]);
    await t.pumpWidget(frame(RehlswColors.dark));
    await t.pumpWidget(frame(classicSkinThemes['2003 Original']!));
    expect(grown.length, 2);
  });

  group('Server lists window files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('rehlsw-lists'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<_ServerListsBodyHost> pumpLists(WidgetTester t) async {
      final m = model(net: q3Net());
      final files = ListFiles(dir.path);
      await t.pumpWidget(RehlswHost(child: SizedBox(width: 500, height: 400, child: ServerListsBody(model: m, files: files))));
      await t.pump();
      return _ServerListsBodyHost(m, files);
    }

    String said(WidgetTester t) => t.widget<Label>(_key('lists:said')).text;

    testWidgets('Export into a name only writes in the data folder and asks before it replaces a file', (t) async {
      await pumpLists(t);
      final f = File('${dir.path}${Platform.pathSeparator}mine.txt')..writeAsStringSync('keep me');
      await t.tap(find.text('Export...'));
      await t.pump();
      await _typeOk(t, 'mine.txt');
      expect(_key('dialog:Export'), findsOneWidget, reason: 'asks first');
      await t.tap(_key('dialog-button:Cancel'));
      await t.pump();
      expect(f.readAsStringSync(), 'keep me');
      await t.tap(find.text('Export...'));
      await t.pump();
      await _typeOk(t, 'mine.txt');
      await t.tap(_key('dialog-button:Replace'));
      await t.pump();
      expect(f.readAsStringSync(), isNot('keep me'));
      expect(said(t), startsWith('Saved'));
      // a new name: no question
      await t.tap(find.text('Export...'));
      await t.pump();
      await _typeOk(t, 'new.csv');
      expect(File('${dir.path}${Platform.pathSeparator}new.csv').existsSync(), isTrue);
      await settle(t);
    });

    testWidgets('a list renamed to a name that gets cleaned stays the chosen one (Delete names it)', (t) async {
      final h = await pumpLists(t);
      await t.tap(find.text('New...'));
      await t.pump();
      await _typeOk(t, 'LAN');
      await t.tap(find.text('Rename...'));
      await t.pump();
      await _typeOk(t, 'LAN/2026');
      expect(h.m.lists.names, contains('LAN2026'));
      await t.tap(find.text('Delete'));
      await t.pump();
      expect(find.textContaining('"LAN2026"'), findsOneWidget);
      await t.tap(_key('dialog-button:Cancel'));
      await t.pump();
      await settle(t);
    });

    testWidgets('Import reads at most the limit, refuses a folder and a too large file, takes a relative name', (t) async {
      final h = await pumpLists(t);
      File('${dir.path}${Platform.pathSeparator}big.txt').writeAsBytesSync(Uint8List(maxListFile + 5000));
      expect(h.files.read('big.txt')!.length, maxListFile + 1);
      await t.tap(find.text('Import...'));
      await t.pump();
      await _typeOk(t, 'big.txt');
      expect(said(t), 'File is too large.');
      Directory('${dir.path}${Platform.pathSeparator}sub').createSync();
      await t.tap(find.text('Import...'));
      await t.pump();
      await _typeOk(t, 'sub');
      expect(said(t), isNotEmpty);
      File('${dir.path}${Platform.pathSeparator}lan.txt').writeAsStringSync('198.51.100.9:27960\n198.51.100.10:27960\n');
      await t.tap(find.text('Import...'));
      await t.pump();
      await _typeOk(t, 'lan.txt');
      expect(h.m.lists.names, contains('lan'));
      expect(h.m.lists.entries('lan').length, 2);
      await settle(t);
    });
  });
}

Finder _key(String k) => find.byKey(ValueKey<String>(k));

Finder _header(String id) => _key('header:$id').first;

Future<void> _typeOk(WidgetTester t, String text) async {
  await t.enterText(find.descendant(of: _key('dialog-field'), matching: find.byType(EditableText)), text);
  await t.pump();
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pump();
  await t.pump();
}

/// [n] answering servers of Quake 3 (scrolling lists).
FakeNet _manyNet(int n) => FakeNet(internet: {
  q3: [for (var i = 0; i < n; i++) rec('Server $i', '198.51.100.${i % 250 + 1}', 27960 + i ~/ 250, players: i % 5, ping: 20 + i)],
});

class _ServerListsBodyHost {
  _ServerListsBodyHost(this.m, this.files);
  final ServersModel m;
  final ListFiles files;
}
