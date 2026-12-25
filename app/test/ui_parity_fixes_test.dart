// P0 UI and skin parity tests: immediate Settings persistence, Sources disabled state,
// 2005/2007 Theme & Colors controls, Retro Server list & multi-delete, Retro Modern toolbar toggles,
// Ctrl+F focus in Classic skins, Scan only installed games, and Auto-retry cancel parity.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/traffic.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/classic_servers.dart';
import 'package:rehlsw/ui/servers/retro_look.dart';
import 'package:rehlsw/ui/servers/retro_modern.dart';
import 'package:rehlsw/ui/servers/retro_servers.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart';
import 'support.dart';

void main() {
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
}
