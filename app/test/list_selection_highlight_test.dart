import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/theme/tracker_scheme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'games_test.dart' show entries;
import 'library_test.dart' show library;
import 'support.dart';

const TrackerScheme _customOliveScheme = TrackerScheme(
  name: 'Custom Olive',
  isDark: true,
  borderStyle: TrackerBorderStyle.subtle,
  colors: <String, Color>{
    'WindowBG': Color(0xFF485140),
    'ControlBG': Color(0xFF485140),
    'ControlDarkBG': Color(0xFF232428),
    'SidebarBG': Color(0xFF485140),
    'ContentBG': Color(0xFF485140),
    'ListBG': Color(0xFF3E3F44),
    'BorderBright': Color(0xFF3A3D45),
    'BorderDark': Color(0xFF2D2E34),
    'BorderSelection': Color(0xFF5678A8),
    'BaseText': Color(0xFFEBEEF3),
    'BrightBaseText': Color(0xFFEBEEF3),
    'DimBaseText': Color(0xFFA0A5B0),
    'DimListText': Color(0xFF7D828E),
    'DisabledText1': Color(0xFF555963),
    'BrightControlText': Color(0xFF7AA7E0),
    'SelectionBG': Color(0xFF404249),
    'SelectedText': Color(0xFFFFFFFF),
    'ButtonArmedBgColor': Color(0xFF5678A8),
    'AccentColor': Color(0xFF5678A8),
    'LinkColor': Color(0xFF7AA7E0),
  },
);

RehlswColors _paletteFor(String label) => switch (label) {
  'reHLSW Dark' => RehlswColors.dark,
  'reHLSW Bright' => RehlswColors.bright,
  'Custom Olive (Modern)' => _customOliveScheme.compileToRehlswColors(isRetro: false, composited: false),
  'Night (Modern)' => TrackerSchemeRegistry.byName('Night')!.compileToRehlswColors(isRetro: false, composited: false),
  '2003 Original' => classicSkinThemes['2003 Original']!,
  'Acid (2003)' => TrackerSchemeRegistry.byName('Acid')!.compileToClassic2003(template: classic2003Original, composited: false),
  _ => throw ArgumentError(label),
};

void main() {
  testWidgets('ServerList single-click visibly marks selected row across Dark, Bright, Custom Olive, Night, and 2003', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(960, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    for (final label in const <String>[
      'reHLSW Dark',
      'reHLSW Bright',
      'Custom Olive (Modern)',
      'Night (Modern)',
      '2003 Original',
      'Acid (2003)',
    ]) {
      final colors = _paletteFor(label);
      final r1 = rec('Alpha Server', '198.51.100.1', 27015, game: 'Counter-Strike 1.6');
      final r2 = rec('Beta Server', '198.51.100.2', 27015, game: 'Counter-Strike 1.6');
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{'Counter-Strike 1.6': <ServerRecord>[r1, r2]}));
      final uiSettings = UiSettings.memory();
      m.pickGame('Counter-Strike 1.6');
      await m.refreshAll();
      final row2 = m.view.firstWhere((r) => r.rec.host == '198.51.100.2');
      final ctl = ServerListController(m, uiSettings);
      final focusOther = FocusNode();

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: colors,
            child: Column(
              children: <Widget>[
                Focus(focusNode: focusOther, child: const SizedBox(width: 20, height: 10)),
                Expanded(
                  child: ServerList(controller: ctl),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();

      // Single left-click selects row 2.
      final row2Finder = find.byKey(ValueKey<String>('row:${row2.key}'));
      expect(row2Finder, findsOneWidget, reason: label);
      await t.tap(row2Finder);
      await t.pump();
      expect(m.selected?.key, row2.key, reason: label);

      // Move pointer away and shift focus elsewhere: selection highlight must remain visible.
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(2, 2));
      await mouse.moveTo(const Offset(2, 2));
      focusOther.requestFocus();
      await t.pump();
      await mouse.removePointer();

      final band = find.descendant(of: row2Finder, matching: find.byKey(rowBandKey));
      expect(band, findsOneWidget, reason: '$label: selected row must render selection band');

      final listBg = Color.alphaBlend(colors.list, const Color(0xFF141518));
      expect(colors.selection.toARGB32() & 0xFFFFFF, isNot(listBg.toARGB32() & 0xFFFFFF), reason: '$label: selection != list');
      expect(ColourModel.contrast(colors.selection, listBg), greaterThanOrEqualTo(1.24), reason: '$label: visible selection contrast');

      if (colors.kit == null) {
        final box = t.widget<DecoratedBox>(find.descendant(of: band, matching: find.byType(DecoratedBox)));
        final dec = box.decoration as BoxDecoration;
        expect(dec.color, colors.selection, reason: '$label: painted selection fill matches theme selection');
      }

      focusOther.dispose();
      ctl.dispose();
      m.dispose();
    }
  });

  testWidgets('GamesWindow single-click visibly highlights selected row in Modern Dark, Bright, Custom Olive, Night, and 2003 skins', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(300, 520);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    // 1. Modern themes: single left-click selects without launching and paints DecoratedBox with c.selection != c.list.
    for (final label in const <String>[
      'reHLSW Dark',
      'reHLSW Bright',
      'Custom Olive (Modern)',
      'Night (Modern)',
    ]) {
      final colors = _paletteFor(label);
      final lib = library(entries: entries());
      final uiSettings = UiSettings.memory();
      final launcher = FakeLauncher();
      final focusOther = FocusNode();

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: colors,
            child: Overlay(
              key: ValueKey<String>('games-overlay:$label'),
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Column(
                    children: <Widget>[
                      Focus(focusNode: focusOther, child: const SizedBox(width: 20, height: 10)),
                      Expanded(
                        child: GamesWindow(
                          library: lib,
                          ui: uiSettings,
                          iconOf: (k, [mod = '', entry = '']) => k,
                          actions: gamesActions(lib, launcher, findServers: (_) {}),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();

      final rowFinder = find.byKey(const ValueKey<String>('game-row:Quake 3 Arena'));
      await t.tap(rowFinder);
      await t.pump();
      expect(launcher.started, isEmpty, reason: '$label: single click must not launch');
      expect((t.state<State<GamesWindow>>(find.byType(GamesWindow)) as dynamic).selectedId, 'quake3-1', reason: label);

      // Move focus away: highlight must stay on the selected game row.
      focusOther.requestFocus();
      await t.pump();

      final decBoxes = t.widgetList<DecoratedBox>(find.descendant(of: rowFinder, matching: find.byType(DecoratedBox))).toList();
      expect(
        decBoxes.any((b) => b.decoration is BoxDecoration && (b.decoration as BoxDecoration).color == colors.selection),
        isTrue,
        reason: '$label: selected Games row must paint c.selection fill',
      );
      final listBg = Color.alphaBlend(colors.list, const Color(0xFF141518));
      expect(ColourModel.contrast(colors.selection, listBg), greaterThanOrEqualTo(1.24), reason: '$label: distinct selection');
      focusOther.dispose();
    }

    // 2. Classic 2003 skins (including Acid where WindowBG == ListBG): single left-click paints s.selection pixels on the row.
    for (final label in const <String>['2003 Original', 'Acid (2003)']) {
      final colors = _paletteFor(label);
      final lib = library(entries: entries());
      final uiSettings = UiSettings.memory();
      final launcher = FakeLauncher();
      final shot = GlobalKey();

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: shot,
            child: RehlswTheme(
              colors: colors,
              child: Overlay(
                key: ValueKey<String>('games-2003:$label'),
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (_) => GamesWindow(
                      library: lib,
                      ui: uiSettings,
                      updates: const <String, String>{'et-1': '2.83.1'},
                      iconOf: (k, [mod = '', entry = '']) => k,
                      actions: gamesActions(lib, launcher, findServers: (_) {}),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pump();

      final listRect = t.getRect(find.byKey(const ValueKey<String>('games-list')));
      // Row 1 (Quake 3 Arena): top = 28 + 20 = 48 inside list.
      final q3Center = listRect.topLeft + const Offset(60, 28.0 + 20 + 8);
      await t.tapAt(q3Center);
      await t.pump();
      expect(launcher.started, isEmpty, reason: '$label: single click must not launch');
      expect((t.state<State<GamesWindow>>(find.byType(GamesWindow)) as dynamic).selectedId, 'quake3-1', reason: label);

      // Sample a pixel inside the selected row background (right side, clear of text/icon) and verify it equals colors.selection.
      late int selRgb;
      late int listRgb;
      await t.runAsync(() async {
        final img = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final w = img.width;
        int rgbAt(int x, int y) {
          final off = (y * w + x) * 4;
          return (data.getUint8(off) << 16) | (data.getUint8(off + 1) << 8) | data.getUint8(off + 2);
        }
        final sx = (listRect.right - 26).round();
        final sy = (listRect.top + 28 + 20 + 8).round();
        final uy = (listRect.top + 28 + 8).round(); // Row 0 (unselected)
        selRgb = rgbAt(sx, sy);
        listRgb = rgbAt(sx, uy);
        img.dispose();
      });
      expect(selRgb, colors.selection.toARGB32() & 0xFFFFFF, reason: '$label: selected 2003 row painted with s.selection');
      expect(selRgb, isNot(listRgb), reason: '$label: selected 2003 row visually distinct from unselected row');

      // Selecting row 2 (Wolfenstein: ET with Update action) draws Update in onSelection instead of c.link.
      final etCenter = listRect.topLeft + const Offset(60, 28.0 + 40 + 8);
      await t.tapAt(etCenter);
      await t.pump();
      final updateFinder = find.descendant(
        of: find.byKey(const ValueKey<String>('game-update:Wolfenstein: Enemy Territory')),
        matching: find.byType(Text),
      );
      final updateText = t.widget<Text>(updateFinder);
      final expectedOnSel = colors.role('on-selection') ?? (colors.role('text/white') ?? const Color(0xFFFFFFFF));
      expect(updateText.style?.color, expectedOnSel, reason: '$label: Update link uses s.onSelection when row is selected');
    }
  });
}
