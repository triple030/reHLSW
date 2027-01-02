// Responsive Web Lite shells across mobile (375x812), tablet (768x1024), desktop (1280x800), and dynamic resizes.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/app_shell.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart' show AppJoinUi;
import 'package:rehlsw/ui/servers/mobile_details_sheet.dart';
import 'package:rehlsw/ui/servers/mobile_filter_sheet.dart';
import 'package:rehlsw/ui/servers/mobile_game_picker.dart';
import 'package:rehlsw/ui/servers/mobile_server_list.dart';
import 'package:rehlsw/ui/servers/mobile_servers_shell.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/servers/tablet_servers_shell.dart';
import 'package:rehlsw/ui/settings/settings_2003.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/desktop_app.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;
import 'package:rehlsw/web/web_join.dart' as web_join;
import 'package:rehlsw/web/web_stage.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

const List<String> _responsiveSkins = <String>['reHLSW', 'Retro Dark', '2003'];
const String _cs16 = 'Counter-Strike 1.6';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// Enough rows so both mobile (60px/row) and tablet (~24px/row at 1024px height) scroll vertically.
FakeNet _scrollableNet() {
  final q3Rows = <ServerRecord>[
    for (var i = 0; i < 60; i++)
      rec(
        'Server $i',
        '198.51.100.${i + 1}',
        27960,
        players: i % 12,
        max: 16,
        ping: 20 + (i % 15) * 5,
        map: i.isEven ? 'q3dm6' : 'q3dm17',
      ),
  ];
  final csRows = <ServerRecord>[
    for (var i = 0; i < 12; i++)
      rec(
        'CS Arena $i',
        '198.51.101.${i + 1}',
        27015,
        game: _cs16,
        players: 8 + (i % 8),
        max: 20,
        ping: 30 + i * 3,
        map: 'de_dust2',
        version: '48',
      ),
  ];
  return FakeNet(
    internet: <String, List<ServerRecord>>{
      q3: q3Rows,
      _cs16: csRows,
    },
    answers: <String, ServerRecord>{
      for (final r in q3Rows) '${r.host}:${r.port}': r,
      for (final r in csRows) '${r.host}:${r.port}': r,
    },
  );
}

/// Pumps the responsive Web Lite shell matching [RehlswWebApp].
Future<(ServersModel, UiSettings, FakeLauncher)> _pumpResponsive(
  WidgetTester t, {
  required Size page,
  String skin = 'reHLSW',
  FakeNet? net,
  bool game = true,
  bool hasGames = false,
  bool webLite = false,
  void Function(UiSettings ui)? setUp,
}) async {
  await faces(t);
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = page;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);

  final m = model(net: net ?? _scrollableNet());
  useSkin(m, skin);
  if (game) {
    m.chooseGame(q3);
  }
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  final ui = UiSettings(m.settings);
  setUp?.call(ui);
  final launcher = FakeLauncher();

  await t.pumpWidget(
    WidgetsApp(
      color: ui.colors.frame,
      builder: (context, _) => Overlay(
        initialEntries: <OverlayEntry>[
          OverlayEntry(
            builder: (_) => TextSizeKeys(
              ui: ui,
              closeKeys: false,
              child: Skin(
                ui: ui,
                child: WebStage(
                  minOf: () => ui.serversMin,
                  responsive: true,
                  child: Overlay(
                    key: const ValueKey<String>('window-overlay'),
                    initialEntries: <OverlayEntry>[
                      OverlayEntry(
                        builder: (_) => StageScroll(
                          minOf: () => ui.serversMin,
                          responsive: true,
                          child: ServersWindow(
                            model: m,
                            ui: ui,
                            launcher: launcher,
                            store: MemStore(),
                            system: FakeSystem(),
                            hasGames: hasGames,
                            webLite: webLite,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
  await t.pump();
  await t.pump();
  return (m, ui, launcher);
}

Future<void> _end(WidgetTester t) async {
  OpenPopups.closeAll();
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

Future<void> _touchDragVertical(WidgetTester t, Offset from, double dy) async {
  final g = await t.startGesture(from, kind: PointerDeviceKind.touch);
  const steps = 10;
  for (var i = 0; i < steps; i++) {
    await g.moveBy(Offset(0, dy / steps));
    await t.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await g.removePointer();
  await t.pumpAndSettle();
}

void main() {
  late List<String> opened;

  setUp(() {
    opened = <String>[];
    final before = openDesktopApp;
    openDesktopApp = opened.add;
    addTearDown(() {
      OpenPopups.closeAll();
      openDesktopApp = before;
    });
  });

  group('mobile 375x812 across all skins', () {
    testWidgets('renders MobileServersShell with no horizontal StageScroll, game picker, touch scroll, details sheet, filters, and full-screen settings', (t) async {
      var copied = '';
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = ((call.arguments as Map?)?['text'] as String?) ?? '';
        }
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      for (final skin in _responsiveSkins) {
        copied = '';
        final (m, _, _) = await _pumpResponsive(t, page: const Size(375, 812), skin: skin);
        expect(t.takeException(), isNull, reason: '$skin initial render');
        expect(find.byType(MobileServersShell), findsOneWidget, reason: skin);
        expect(find.byType(TabletServersShell), findsNothing, reason: skin);
        expect(t.getRect(key('stage-window')), const Rect.fromLTWH(0, 0, 375, 812), reason: skin);

        // No horizontal StageScroll at mobile width (StageScroll skips its SingleChildScrollView wrappers).
        expect(
          find.ancestor(of: find.byType(ServersWindow), matching: find.byType(SingleChildScrollView)),
          findsNothing,
          reason: '$skin no StageScroll SingleChildScrollView',
        );
        expect(t.state<WebStageState>(find.byType(WebStage)).hiddenX.value, (left: 0.0, right: 0.0), reason: skin);

        // Game picker opens and selects another game, then switches back to Q3.
        await t.tap(key('mobile:game-button'));
        await t.pumpAndSettle();
        expect(find.byType(MobileGamePickerSheet), findsOneWidget, reason: skin);
        expect(t.takeException(), isNull, reason: '$skin game picker open');
        await t.enterText(find.descendant(of: key('mobile-picker:search'), matching: find.byType(EditableText)), _cs16);
        await t.pump();
        await t.tap(key('mobile-picker:$_cs16'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pumpAndSettle();
        expect(find.byType(MobileGamePickerSheet), findsNothing, reason: skin);
        expect(m.game, _cs16, reason: skin);
        expect(m.view.length, 12, reason: skin);

        // Switch back to Quake 3 Arena for the 60-row scroll check.
        await t.tap(key('mobile:game-button'));
        await t.pumpAndSettle();
        await t.enterText(find.descendant(of: key('mobile-picker:search'), matching: find.byType(EditableText)), q3);
        await t.pump();
        await t.tap(key('mobile-picker:$q3'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pumpAndSettle();
        expect(m.game, q3, reason: skin);
        expect(m.view.length, 60, reason: skin);

        // MobileServerList renders 2-line rows (60px height) and scrolls cleanly on vertical touch drag.
        expect(find.byType(MobileServerList), findsOneWidget, reason: skin);
        final firstRowKey = 'mobile-row:${m.view.first.key}';
        expect(t.getSize(key(firstRowKey)).height, 60.0, reason: skin);
        final listScroll = t.state<ScrollableState>(
          find.descendant(of: key('mobile:server-list'), matching: find.byType(Scrollable)),
        );
        expect(listScroll.position.pixels, 0, reason: skin);
        await _touchDragVertical(t, t.getCenter(key('mobile:server-list')), -260);
        expect(listScroll.position.pixels, greaterThan(100), reason: '$skin vertical touch scroll');
        expect(t.takeException(), isNull, reason: '$skin after scroll');

        // Scroll back to top and single-tap first row to open MobileDetailsSheet.
        listScroll.position.jumpTo(0);
        await t.pump();
        final tappedRow = m.view.first;
        await t.tap(key('mobile-row:${tappedRow.key}'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pumpAndSettle();
        expect(find.byType(MobileDetailsSheet), findsOneWidget, reason: skin);
        expect(key('mobile-details:connect'), findsOneWidget, reason: skin);
        expect(key('mobile-details:copy'), findsOneWidget, reason: skin);
        expect(key('mobile-details:favorite'), findsOneWidget, reason: skin);
        expect(key('mobile-details:refresh'), findsNothing, reason: skin);
        expect(key('mobile-details:tab-info'), findsOneWidget, reason: skin);
        expect(key('mobile-details:tab-players'), findsOneWidget, reason: skin);
        expect(key('mobile-details:tab-cvars'), findsOneWidget, reason: skin);

        // Verify Copy IP address and Favorite actions inside MobileDetailsSheet.
        await t.tap(key('mobile-details:copy'));
        await t.pump();
        expect(copied, tappedRow.address, reason: skin);
        final favBefore = m.isFavorite(tappedRow);
        await t.ensureVisible(key('mobile-details:favorite'));
        await t.tap(key('mobile-details:favorite'));
        await t.pump();
        expect(m.isFavorite(tappedRow), !favBefore, reason: skin);

        // Verify Info, Players, and Cvars tabs switch with zero overflow.
        await t.tap(key('mobile-details:tab-players'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$skin details Players tab');
        await t.tap(key('mobile-details:tab-cvars'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$skin details Cvars tab');
        await t.tap(key('mobile-details:tab-info'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$skin details Info tab');
        await t.tap(key('mobile-details:close'));
        await t.pumpAndSettle();
        expect(find.byType(MobileDetailsSheet), findsNothing, reason: skin);

        // MobileFilterSheet toggles filters and resets cleanly.
        await t.tap(key('mobile:filters'));
        await t.pumpAndSettle();
        expect(find.byType(MobileFilterSheet), findsOneWidget, reason: skin);
        await t.ensureVisible(key('mobile-filter:players-min'));
        await t.enterText(find.descendant(of: key('mobile-filter:players-min'), matching: find.byType(EditableText)), '1');
        await t.pump();
        await t.ensureVisible(key('mobile-filter:not-full'));
        await t.tap(key('mobile-filter:not-full'));
        await t.pump();
        expect((m.fMinPlayers, m.fNotFull, m.filtersNarrowing), (1, true, true), reason: skin);
        expect(t.takeException(), isNull, reason: '$skin filters toggled');
        await t.tap(key('mobile-filter:reset'));
        await t.pump();
        expect((m.fMinPlayers, m.fNotFull, m.filtersAtReset), (null, false, true), reason: skin);
        await t.tap(key('mobile-filter:close'));
        await t.pumpAndSettle();
        expect(find.byType(MobileFilterSheet), findsNothing, reason: skin);

        // Settings opens full-screen (including under 2003 skin) with zero overflow.
        await t.tap(key('mobile-nav:Settings'));
        await t.pumpAndSettle();
        expect(key('settings-floating'), findsOneWidget, reason: skin);
        expect(t.getRect(key('settings-floating')), const Rect.fromLTWH(0, 0, 375, 812), reason: '$skin full-screen settings');
        expect(find.byType(SettingsWindow), findsOneWidget, reason: skin);
        expect(find.byType(SettingsShell2003), findsNothing, reason: '$skin mobile settings never uses 560px 2003 shell');
        expect(t.takeException(), isNull, reason: '$skin settings Interface tab');

        await t.tap(key('settings-tab:masters'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$skin settings Masters tab');
        await t.tap(key('settings-tab:games'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$skin settings Games tab');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(key('settings-floating'), findsNothing, reason: skin);
        expect(t.takeException(), isNull, reason: '$skin after closing settings');

        await _end(t);
      }
    });

    testWidgets('Connect on a desktop-only game opens a clamped Connect dialog with zero overflow across all skins', (t) async {
      for (final skin in _responsiveSkins) {
        final (m, _, launcher) = await _pumpResponsive(t, page: const Size(375, 812), skin: skin);
        final ctx = t.element(find.byType(ServersWindow));
        final join = web_join.JoinController(
          model: m,
          ui: AppJoinUi(() => ctx, iconOf: m.iconOf),
          launcher: launcher,
          store: MemStore(),
        );
        final hlWon = catalog.byKey('halflife_won')!;
        final row = ListRow(
          ServerRecord(
            name: 'Classic Half-Life WON Arena Server',
            game: hlWon.name,
            players: 10,
            max: 16,
            map: 'crossfire',
            pingMs: 0,
            host: '198.51.100.77',
            port: 27015,
            folder: 'valve',
          ),
          query: const Endpoint('198.51.100.77', 27015),
        );

        final pending = join.connect(row);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$skin connect dialog render');
        final dialogRect = t.getRect(key('join-dialog:Connect'));
        expect(dialogRect.left, greaterThanOrEqualTo(0), reason: skin);
        expect(dialogRect.right, lessThanOrEqualTo(375), reason: skin);
        expect(dialogRect.width, lessThanOrEqualTo(351), reason: '$skin clamped to viewport - 24');
        expect(key('desktop-join:download'), findsOneWidget, reason: skin);
        expect(key('desktop-join:open'), findsOneWidget, reason: skin);
        expect(key('desktop-join:copy'), findsOneWidget, reason: skin);
        expect(key('desktop-join:close'), findsOneWidget, reason: skin);
        for (final k in const <String>['desktop-join:download', 'desktop-join:open', 'desktop-join:copy', 'desktop-join:close']) {
          final r = t.getRect(key(k));
          expect(r.left >= 0 && r.right <= 375, isTrue, reason: '$skin $k inside 375px viewport ($r)');
        }
        await t.tap(key('desktop-join:close'));
        await t.pumpAndSettle();
        final out = await pending;
        expect(out.kind, 'cancelled', reason: skin);
        expect(t.takeException(), isNull, reason: '$skin after closing connect dialog');
        await _end(t);
      }
    });

    testWidgets('German (Deutsch) localization renders cleanly at 375x812 with zero layout exceptions', (t) async {
      addTearDown(() => Lang.use('English', const <String, String>{}));
      Lang.use('German', plat.Languages.parse(File('../data/lang/German.txt').readAsLinesSync()));

      for (final skin in const <String>['reHLSW', '2003']) {
        final (m, _, launcher) = await _pumpResponsive(t, page: const Size(375, 812), skin: skin);
        expect(t.takeException(), isNull, reason: 'German $skin main shell');

        // Game picker in German.
        await t.tap(key('mobile:game-button'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'German $skin game picker');
        await t.tap(key('mobile-picker:close'));
        await t.pumpAndSettle();

        // Details sheet in German across all 3 tabs.
        await t.tap(key('mobile-row:${m.view.first.key}'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'German $skin details Info');
        await t.tap(key('mobile-details:tab-players'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'German $skin details Players');
        await t.tap(key('mobile-details:tab-cvars'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'German $skin details Cvars');
        await t.tap(key('mobile-details:close'));
        await t.pumpAndSettle();

        // Filter sheet in German.
        await t.tap(key('mobile:filters'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'German $skin filters');
        await t.tap(key('mobile-filter:close'));
        await t.pumpAndSettle();

        // Full-screen Settings in German.
        await t.tap(key('mobile-nav:Settings'));
        await t.pumpAndSettle();
        expect(t.getRect(key('settings-floating')), const Rect.fromLTWH(0, 0, 375, 812), reason: 'German $skin settings');
        expect(t.takeException(), isNull, reason: 'German $skin settings');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();

        // Clamped Connect dialog in German.
        final ctx = t.element(find.byType(ServersWindow));
        final join = web_join.JoinController(
          model: m,
          ui: AppJoinUi(() => ctx, iconOf: m.iconOf),
          launcher: launcher,
          store: MemStore(),
        );
        final pending = join.connect(m.view.first);
        await t.pumpAndSettle();
        expect(t.getRect(key('join-dialog:Connect')).right, lessThanOrEqualTo(375), reason: 'German $skin connect dialog');
        expect(t.takeException(), isNull, reason: 'German $skin connect dialog');
        await t.tap(key('desktop-join:close'));
        await t.pumpAndSettle();
        await pending;

        await _end(t);
      }
    });
  });

  group('tablet 768x1024 across all skins', () {
    testWidgets('renders TabletServersShell edge-to-edge, toggles drawer, touch-scrolls compact ServerList, and opens 2-pane DetailsBand without squishing', (t) async {
      for (final skin in _responsiveSkins) {
        final (m, _, _) = await _pumpResponsive(
          t,
          page: const Size(768, 1024),
          skin: skin,
          setUp: (ui) => ui.setInfo(true),
        );
        expect(t.takeException(), isNull, reason: '$skin tablet initial');
        expect(find.byType(TabletServersShell), findsOneWidget, reason: skin);
        expect(find.byType(MobileServersShell), findsNothing, reason: skin);
        expect(t.getRect(key('stage-window')), const Rect.fromLTWH(0, 0, 768, 1024), reason: '$skin edge-to-edge');
        expect(key('stage-grip:left'), findsNothing, reason: skin);

        // Verify ServerList uses compactTablet: true.
        final listWidget = t.widget<ServerList>(find.byType(ServerList));
        expect(listWidget.compactTablet, isTrue, reason: skin);

        // Sidebar drawer toggles open and closed cleanly.
        expect(key('tablet:drawer'), findsNothing, reason: skin);
        await t.tap(key('tablet:sidebar-toggle'));
        await t.pumpAndSettle();
        expect(key('tablet:drawer'), findsOneWidget, reason: skin);
        expect(t.getRect(key('tablet:drawer')).width, 240.0, reason: skin);
        expect(t.takeException(), isNull, reason: '$skin drawer open');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(key('tablet:drawer'), findsNothing, reason: skin);

        // Vertical touch drag scrolls ServerList(compactTablet: true).
        final listCtl = listWidget.controller;
        expect(listCtl.firstRow, 0, reason: skin);
        final listRect = t.getRect(find.byType(ServerList));
        await _touchDragVertical(t, Offset(listRect.center.dx, listRect.top + 160), -260);
        expect(listCtl.firstRow, greaterThan(0), reason: '$skin tablet touch scroll');
        expect(t.takeException(), isNull, reason: '$skin after tablet scroll');

        // Scroll back and tap a row to display 2-pane DetailsBand (Info + tabbed Players | Cvars).
        listCtl.scrollRows(-listCtl.firstRow);
        await t.pump();
        await t.tapAt(Offset(listRect.left + 120, listRect.top + 38));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pumpAndSettle();
        expect(m.selected, isNotNull, reason: skin);
        expect(find.byType(DetailsBand), findsOneWidget, reason: skin);
        expect(key('details:two-pane'), findsOneWidget, reason: '$skin 2-pane details');
        expect(key('details:info'), findsOneWidget, reason: skin);
        expect(key('details:compact-tab-players'), findsOneWidget, reason: skin);
        expect(key('details:compact-tab-cvars'), findsOneWidget, reason: skin);

        // Verify neither pane is squished.
        final infoRect = t.getRect(key('details:info'));
        final playersTabRect = t.getRect(key('details:compact-tab-players'));
        final cvarsTabRect = t.getRect(key('details:compact-tab-cvars'));
        expect(infoRect.width, greaterThanOrEqualTo(160), reason: '$skin info pane width');
        expect(playersTabRect.width + cvarsTabRect.width, greaterThanOrEqualTo(350), reason: '$skin right pane width');
        expect(key('table:players'), findsOneWidget, reason: skin);

        // Switch to Cvars tab and back to Players tab.
        await t.tap(key('details:compact-tab-cvars'));
        await t.pumpAndSettle();
        expect(key('table:cvars'), findsOneWidget, reason: skin);
        expect(t.takeException(), isNull, reason: '$skin tablet cvars tab');
        await t.tap(key('details:compact-tab-players'));
        await t.pumpAndSettle();
        expect(key('table:players'), findsOneWidget, reason: skin);
        expect(t.takeException(), isNull, reason: '$skin tablet players tab');

        await _end(t);
      }
    });
  });

  group('desktop 1280x800 Web Lite', () {
    testWidgets('renders unchanged floating WebStage window and ServersWindow with zero mobile or tablet shells', (t) async {
      for (final skin in _responsiveSkins) {
        await _pumpResponsive(t, page: const Size(1280, 800), skin: skin);
        expect(t.takeException(), isNull, reason: skin);
        expect(find.byType(ServersWindow), findsOneWidget, reason: skin);
        expect(find.byType(MobileServersShell), findsNothing, reason: skin);
        expect(find.byType(TabletServersShell), findsNothing, reason: skin);
        expect(key('stage-grip:left'), findsOneWidget, reason: '$skin floating grips present');
        final winRect = t.getRect(key('stage-window'));
        expect(winRect.width, lessThan(1280), reason: '$skin floating window width');
        expect(winRect.height, lessThan(800), reason: '$skin floating window height');
        expect(winRect.left, greaterThanOrEqualTo(104), reason: '$skin leaves desktop shortcut gutter');
        await _end(t);
      }
    });
  });

  group('dynamic viewport resize', () {
    testWidgets('1280x800 -> 768x1024 -> 375x812 -> 1280x800 preserves game, tab, search filter, and selected server with zero exceptions', (t) async {
      final (m, _, _) = await _pumpResponsive(t, page: const Size(1280, 800), skin: 'reHLSW');
      expect(t.takeException(), isNull);
      expect(find.byType(MobileServersShell), findsNothing);
      expect(find.byType(TabletServersShell), findsNothing);

      // Establish state: Quake 3 Arena, Internet tab, search filter "Server 1", selected server "Server 10".
      m.setFilters(name: 'Server 1');
      await t.pump();
      final chosen = m.view.firstWhere((r) => r.rec.name == 'Server 10');
      m.select(chosen);
      await t.pump();

      void checkPreserved(String step) {
        expect(m.game, q3, reason: '$step game');
        expect(m.tab, ServersTab.internet, reason: '$step tab');
        expect(m.fName, 'Server 1', reason: '$step search filter');
        expect(m.selected?.key, chosen.key, reason: '$step selected server');
        expect(t.takeException(), isNull, reason: '$step zero exceptions');
      }

      checkPreserved('initial 1280x800');

      final keptWindowState = t.state(find.byType(ServersWindow));

      // Resize 1280x800 -> 768x1024 (tablet).
      t.view.physicalSize = const Size(768, 1024);
      await t.pump();
      await t.pump();
      expect(find.byType(TabletServersShell), findsOneWidget);
      expect(find.byType(MobileServersShell), findsNothing);
      expect(t.state(find.byType(ServersWindow)), same(keptWindowState), reason: 'ServersWindow keeps state across 1024px breakpoint');
      checkPreserved('tablet 768x1024');

      // Resize 768x1024 -> 375x812 (mobile).
      t.view.physicalSize = const Size(375, 812);
      await t.pump();
      await t.pump();
      expect(find.byType(MobileServersShell), findsOneWidget);
      expect(find.byType(TabletServersShell), findsNothing);
      expect(t.state(find.byType(ServersWindow)), same(keptWindowState));
      checkPreserved('mobile 375x812');
      // Mobile search field also reflects the preserved search text.
      final mobileSearch = t.widget<EditableText>(find.descendant(of: key('mobile:search'), matching: find.byType(EditableText)));
      expect(mobileSearch.controller.text, 'Server 1');

      // Resize 375x812 -> 1280x800 (back to desktop).
      t.view.physicalSize = const Size(1280, 800);
      await t.pump();
      await t.pump();
      expect(find.byType(MobileServersShell), findsNothing);
      expect(find.byType(TabletServersShell), findsNothing);
      expect(key('stage-grip:left'), findsOneWidget);
      expect(t.state(find.byType(ServersWindow)), same(keptWindowState));
      checkPreserved('restored 1280x800');

      // Also verify a non-Internet tab (Lists) with a favorited server survives the same resize loop cleanly.
      m
        ..toggleFavorite(chosen)
        ..setTab(ServersTab.lists)
        ..setFilters(name: 'Server 1');
      await t.pump();
      final listsGameBefore = m.game;
      for (final (size, label) in const <(Size, String)>[
        (Size(768, 1024), 'lists tablet'),
        (Size(375, 812), 'lists mobile'),
        (Size(1280, 800), 'lists desktop'),
      ]) {
        t.view.physicalSize = size;
        await t.pump();
        await t.pump();
        expect(m.tab, ServersTab.lists, reason: label);
        expect(m.game, listsGameBefore, reason: label);
        expect(m.fName, 'Server 1', reason: label);
        expect(t.takeException(), isNull, reason: label);
      }

      await _end(t);
    });

    testWidgets('desktop 1020x700 keeps 3-pane DetailsBody without compact 2-pane regression', (t) async {
      await faces(t);
      GameIcon.dir = '../assets/icons/games';
      t.view.physicalSize = const Size(1020, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final m = model(net: _scrollableNet());
      useSkin(m, 'reHLSW');
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings)..setInfo(true);
      m.select(m.view.first);

      await t.pumpWidget(
        WidgetsApp(
          color: ui.colors.frame,
          builder: (context, _) => Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => Skin(
                  ui: ui,
                  child: ServersWindow(
                    model: m,
                    ui: ui,
                    launcher: FakeLauncher(),
                    store: MemStore(),
                    system: FakeSystem(),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await t.pump();
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.byType(DetailsBand), findsOneWidget);
      expect(key('details:two-pane'), findsNothing, reason: 'desktop 1020x700 must keep 3-pane DetailsBody');
      expect(key('details:info'), findsOneWidget);
      expect(key('table:players'), findsOneWidget);
      expect(key('table:cvars'), findsOneWidget);
      await _end(t);
    });

    testWidgets('MobileDetailsSheet at landscape 667x375 has zero overflow and stays synced across refreshAll', (t) async {
      final rows = <ServerRecord>[
        for (var i = 0; i < 8; i++)
          rec(
            'Landscape Arena $i',
            '198.51.102.${i + 1}',
            27960,
            players: 4 + i,
            max: 16,
            ping: 25 + i,
            map: 'q3dm6',
          ),
      ];
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{q3: rows},
        answers: <String, ServerRecord>{for (final r in rows) '${r.host}:${r.port}': r},
      );

      final (m, _, _) = await _pumpResponsive(t, page: const Size(667, 375), skin: 'reHLSW', net: net);
      expect(t.takeException(), isNull);
      expect(find.byType(MobileServersShell), findsOneWidget);

      await t.tap(key('mobile-row:${m.view.first.key}'));
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pumpAndSettle();
      expect(find.byType(MobileDetailsSheet), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'landscape 667x375 Info tab');

      await t.tap(key('mobile-details:tab-players'));
      await t.pumpAndSettle();
      expect(find.text('Ben'), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'landscape 667x375 Players tab');

      await t.tap(key('mobile-details:tab-cvars'));
      await t.pumpAndSettle();
      expect(find.text('timelimit'), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'landscape 667x375 Cvars tab');

      // Refresh the list while details sheet is open; live details must stay synced and non-blank.
      await t.runAsync(m.refreshAll);
      await t.pumpAndSettle();
      expect(find.byType(MobileDetailsSheet), findsOneWidget);
      expect(find.text('timelimit'), findsOneWidget);
      expect(t.takeException(), isNull);

      await t.tap(key('mobile-details:close'));
      await t.pumpAndSettle();
      await _end(t);
    });

    testWidgets('MobileFilterSheet flushes debounced typing on immediate close', (t) async {
      final manyRows = <ServerRecord>[
        for (var i = 0; i < 2050; i++)
          rec(
            i == 42 ? 'Target Frag Server' : 'Server $i',
            '198.51.${100 + (i ~/ 250)}.${(i % 250) + 1}',
            27960,
            players: i % 16,
            max: 16,
            ping: 20,
            map: i == 42 ? 'q3dm17' : 'q3dm6',
          ),
      ];
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{q3: manyRows},
        answers: <String, ServerRecord>{for (final r in manyRows) '${r.host}:${r.port}': r},
      );
      final (m, _, _) = await _pumpResponsive(t, page: const Size(375, 812), skin: 'reHLSW', net: net);
      expect(m.sourceLength, greaterThanOrEqualTo(2000));

      await t.tap(key('mobile:filters'));
      await t.pumpAndSettle();
      expect(find.byType(MobileFilterSheet), findsOneWidget);

      await t.enterText(find.descendant(of: key('mobile-filter:name'), matching: find.byType(EditableText)), 'Target Frag');
      await t.enterText(find.descendant(of: key('mobile-filter:map'), matching: find.byType(EditableText)), 'q3dm17');
      // Close immediately before the 150ms debounce timer fires.
      await t.tap(key('mobile-filter:close'));
      await t.pump();
      expect(find.byType(MobileFilterSheet), findsNothing);
      expect(m.fName, 'Target Frag');
      expect(m.fMap, 'q3dm17');
      expect(m.view.length, 1);
      expect(t.takeException(), isNull);

      await _end(t);
    });

    testWidgets('TabletServersShell at 680x1024 with German and Large text preset has zero overflow', (t) async {
      addTearDown(() => Lang.use('English', const <String, String>{}));
      Lang.use('German', plat.Languages.parse(File('../data/lang/German.txt').readAsLinesSync()));

      for (final skin in const <String>['reHLSW', '2003']) {
        final (m, ui, _) = await _pumpResponsive(
          t,
          page: const Size(680, 1024),
          skin: skin,
          setUp: (u) {
            u
              ..setPreset(plat.SizePreset.large)
              ..setFilters(true)
              ..setInfo(true);
          },
        );
        expect(ui.preset, plat.SizePreset.large);
        expect(find.byType(TabletServersShell), findsOneWidget, reason: skin);
        expect(t.takeException(), isNull, reason: 'German Large $skin tablet 680x1024');
        expect(m.view.isNotEmpty, isTrue, reason: skin);

        // Open and close drawer + verify no overflow.
        await t.tap(key('tablet:sidebar-toggle'));
        await t.pumpAndSettle();
        expect(key('tablet:drawer'), findsOneWidget, reason: skin);
        expect(t.takeException(), isNull, reason: 'German Large $skin drawer');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();

        await _end(t);
      }
    });

    testWidgets('ServerList touch drag scrolls without triggering onOpen Connect', (t) async {
      var openedCount = 0;
      final (m, ui, _) = await _pumpResponsive(t, page: const Size(768, 1024), skin: 'reHLSW');
      final listCtl = ServerListController(m, ui);
      addTearDown(listCtl.dispose);

      await t.pumpWidget(
        WidgetsApp(
          color: ui.colors.frame,
          builder: (context, _) => Skin(
            ui: ui,
            child: SizedBox(
              width: 768,
              height: 400,
              child: ServerList(
                controller: listCtl,
                compactTablet: true,
                actions: ServerListActions(
                  onOpen: (_) => openedCount++,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();

      final listRect = t.getRect(find.byType(ServerList));
      final start = Offset(listRect.left + 120, listRect.top + 80);
      // Two rapid touch drags from the exact same spot within 500ms must scroll, never trigger Connect.
      await _touchDragVertical(t, start, -120);
      expect(listCtl.firstRow, greaterThan(0));
      await _touchDragVertical(t, start, -120);
      expect(openedCount, 0, reason: 'touch drag scrolling must never trigger onOpen Connect');
      expect(t.takeException(), isNull);

      await _end(t);
    });

    testWidgets('WebLiteStrip renders on mobile and tablet across skins, opens desktop app link, and stays dismissed across resize', (t) async {
      for (final skin in _responsiveSkins) {
        opened.clear();
        await _pumpResponsive(t, page: const Size(375, 812), skin: skin, webLite: true);
        expect(t.takeException(), isNull, reason: '$skin mobile WebLiteStrip');
        expect(key('web-lite-strip'), findsOneWidget, reason: '$skin mobile strip shown');
        expect(t.getSize(key('web-lite-strip')).height, lessThanOrEqualTo(48), reason: '$skin compact strip height');
        expect(t.getSize(key('web-lite-strip:dismiss')).width, greaterThanOrEqualTo(36), reason: '$skin touch dismiss width');
        expect(t.getSize(key('web-lite-strip:dismiss')).height, greaterThanOrEqualTo(32), reason: '$skin touch dismiss height');

        // Tap dismiss on mobile and confirm it hides and stays dismissed when resizing to tablet.
        await t.tap(key('web-lite-strip:dismiss'));
        await t.pump();
        expect(key('web-lite-strip'), findsNothing, reason: '$skin mobile dismissed');

        t.view.physicalSize = const Size(768, 1024);
        await t.pumpAndSettle();
        expect(find.byType(TabletServersShell), findsOneWidget, reason: skin);
        expect(key('web-lite-strip'), findsNothing, reason: '$skin stays dismissed on tablet');
        await _end(t);

        // Fresh tablet mount shows strip cleanly and dismisses cleanly.
        await _pumpResponsive(t, page: const Size(768, 1024), skin: skin, webLite: true);
        expect(t.takeException(), isNull, reason: '$skin tablet WebLiteStrip');
        expect(key('web-lite-strip'), findsOneWidget, reason: '$skin tablet strip shown');
        await t.tap(key('web-lite-strip:dismiss'));
        await t.pump();
        expect(key('web-lite-strip'), findsNothing, reason: '$skin tablet dismissed');
        await _end(t);
      }
    });

    testWidgets('MobileDetailsSheet in Web Lite hides Refresh, omits None lines, shows snapshot hint and VAC', (t) async {
      await faces(t);
      t.view.physicalSize = const Size(375, 812);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final cs = catalog.byKey('counterstrike16')!;
      final server = ServerRecord(
        name: 'VAC Mobile Server',
        game: cs.name,
        players: 14,
        max: 24,
        map: 'de_dust2',
        pingMs: 0,
        host: '8.8.4.88',
        port: 27015,
        version: '1.1.2.7 (P48)',
        proto: 48,
        raw: const <String, String>{'secure': '1'},
      );
      final net = FakeNet(internet: <String, List<ServerRecord>>{cs.name: <ServerRecord>[server]});
      final m = model(net: net);
      addTearDown(m.dispose);
      m.chooseGame(cs.name);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final row = m.view.single;
      m.select(row);
      final ctl = DetailsController(m, tick: const Duration(hours: 1), queries: false);
      addTearDown(ctl.dispose);
      ctl.follow(true);

      await t.pumpWidget(
        RehlswHost(
          child: MobileDetailsSheet(
            row: row,
            model: m,
            controller: ctl,
            onClose: () {},
            onConnect: (_) {},
            onCopyAddress: (_) {},
            onCopyLink: (_) {},
            onAddedToList: (_, _) {},
          ),
        ),
      );
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      await t.pump();

      expect(t.takeException(), isNull);
      expect(key('mobile-details:refresh'), findsNothing);
      expect(key('mobile-details:snapshot-hint'), findsOneWidget);
      expect(find.text('Valve Anti-Cheat'), findsOneWidget);
      expect(find.text('Limits'), findsNothing);
      expect(find.text('AddOns'), findsNothing);
      expect(find.text('None'), findsNothing);
      expect(find.text('Players (14)'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
    });

    testWidgets('mobile and tablet overflow menus offer Source (GitHub) opening the repository', (t) async {
      opened.clear();
      await _pumpResponsive(t, page: const Size(375, 812), skin: 'reHLSW', webLite: true);
      final mobileMore = find.descendant(
        of: key('mobile:topbar'),
        matching: find.byWidgetPredicate((w) => w is CompactIconButton && w.tip == 'View'),
      );
      await t.tap(mobileMore);
      await t.pumpAndSettle();
      expect(key('mobile-menu:source'), findsOneWidget);
      await t.tap(key('mobile-menu:source'));
      await t.pumpAndSettle();
      expect(opened, <String>[desktopAppUrl]);
      await _end(t);

      opened.clear();
      await _pumpResponsive(t, page: const Size(768, 1024), skin: 'reHLSW', webLite: true);
      final tabletMore = find.descendant(
        of: key('tablet:toolbar'),
        matching: find.byWidgetPredicate((w) => w is CompactIconButton && w.tip == 'View'),
      );
      await t.tap(tabletMore);
      await t.pumpAndSettle();
      expect(key('tablet-menu:source'), findsOneWidget);
      await t.tap(key('tablet-menu:source'));
      await t.pumpAndSettle();
      expect(opened, <String>[desktopAppUrl]);
      await _end(t);
    });

    testWidgets('TabletServersShell scan progress bar shows during Web Lite unknown-total fetch and proportional known-total scan', (t) async {
      final (m, _, _) = await _pumpResponsive(t, page: const Size(768, 1024), skin: 'reHLSW', webLite: true);
      expect(find.byType(TabletServersShell), findsOneWidget);
      expect(key('tablet:scan-progress'), findsNothing);

      final g = m.internetList!;
      // Web Lite static feed fetch: scanning=true while listed==0.
      g
        ..scanning = true
        ..listed = 0
        ..answered = 0;
      m.progressTick.value++;
      await t.pump();
      expect(key('tablet:scan-progress'), findsOneWidget);
      var frac = t.widget<FractionallySizedBox>(
        find.descendant(of: key('tablet:scan-progress'), matching: find.byType(FractionallySizedBox)),
      );
      expect(frac.widthFactor, 1.0);
      var fill = t.widget<ColoredBox>(
        find.descendant(
          of: find.descendant(of: key('tablet:scan-progress'), matching: find.byType(FractionallySizedBox)),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(fill.color.a, closeTo(0.45, 0.02));

      // Known-total scan: proportional width at full opacity.
      g
        ..listed = 100
        ..answered = 35;
      m.progressTick.value++;
      await t.pump();
      frac = t.widget<FractionallySizedBox>(
        find.descendant(of: key('tablet:scan-progress'), matching: find.byType(FractionallySizedBox)),
      );
      expect(frac.widthFactor, closeTo(0.35, 0.001));
      fill = t.widget<ColoredBox>(
        find.descendant(
          of: find.descendant(of: key('tablet:scan-progress'), matching: find.byType(FractionallySizedBox)),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(fill.color.a, closeTo(1.0, 0.01));

      // Background Internet scan must not leak onto Lists tab when Lists is not scanning.
      m.setTab(ServersTab.lists);
      await t.pump();
      expect(key('tablet:scan-progress'), findsNothing);

      // Switching back to Internet restores it; finishing scan hides it.
      m.setTab(ServersTab.internet);
      await t.pump();
      expect(key('tablet:scan-progress'), findsOneWidget);
      g.scanning = false;
      m.progressTick.value++;
      await t.pump();
      expect(key('tablet:scan-progress'), findsNothing);

      await _end(t);
    });
  });
}
