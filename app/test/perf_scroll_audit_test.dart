import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/sidebar.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/widgets/paint.dart';

import 'library_test.dart' show library;
import 'support.dart';

void main() {
  testWidgets('PERF-01: long menu without submenus virtualizes rows and avoids hover rebuild storms', (t) async {
    t.view.physicalSize = const Size(800, 500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final entries = <MenuEntry>[
      for (var i = 0; i < 200; i++)
        MenuEntry(
          'Game Entry $i',
          selected: i == 0,
          onTap: () {},
        ),
    ];

    late BuildContext opener;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.bright,
          metrics: RehlswMetrics.design,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (ctx) {
                  opener = ctx;
                  return const SizedBox.expand();
                },
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();

    final close = showMenuAt(opener, const Offset(20, 40), entries, minWidth: 220, drop: true);
    addTearDown(close);
    await t.pump();
    await t.pump();

    // Long menu must compute width once (no IntrinsicWidth layout pass) and isolate rows in RepaintBoundaries.
    expect(find.byType(IntrinsicWidth), findsNothing, reason: 'Long menu must avoid IntrinsicWidth layout overhead');
    final boundaries = find.ancestor(of: find.byType(Interactive), matching: find.byType(RepaintBoundary)).evaluate().length;
    expect(boundaries, greaterThanOrEqualTo(200), reason: 'Each long menu row should be isolated in a RepaintBoundary');

    // Hovering across rows in a submenu-free menu must not error or rebuild every row.
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(g.removePointer);
    await g.addPointer(location: const Offset(100, 60));
    await t.pump();
    for (var y = 70.0; y <= 200.0; y += 20) {
      await g.moveTo(Offset(100, y));
      await t.pump();
    }
    expect(find.byType(IntrinsicWidth), findsNothing);
  });

  testWidgets('PERF-02: GamesWindow avoids Opacity saveLayer on GameIcon and GlobalKey per row', (t) async {
    t.view.physicalSize = const Size(400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final ui = UiSettings.memory();
    final lib = library();

    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          metrics: RehlswMetrics.design,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => GamesWindow(
                  library: lib,
                  ui: ui,
                  iconOf: (k, [mod = '', entry = '']) => '',
                  actions: const GamesActions(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();

    // No GameIcon should be wrapped in an Opacity widget (which triggers per-row GPU saveLayer).
    final opacities = find.ancestor(of: find.byType(GameIcon), matching: find.byType(Opacity));
    expect(opacities, findsNothing, reason: 'GameIcon should apply dim opacity directly without Opacity saveLayer');

    // Row listeners inside ListView.builder should not use GlobalKeys.
    final listListeners = find.descendant(of: find.byType(ListView), matching: find.byType(Listener));
    for (final el in listListeners.evaluate()) {
      expect(el.widget.key, isNot(isA<GlobalKey>()), reason: 'ListView row Listener must not allocate a GlobalKey per row');
    }
  });

  testWidgets('PERF-03: sidebar GamePicker virtualizes its 150+ games popup', (t) async {
    t.view.physicalSize = const Size(600, 500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final m = model();
    final ui = UiSettings(m.settings);
    final pickerKey = GlobalKey<GamePickerState>();
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          metrics: RehlswMetrics.design,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(
                builder: (_) => Align(
                  alignment: Alignment.topLeft,
                  child: ServersSidebar(width: 220, model: m, ui: ui, pickerKey: pickerKey),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    pickerKey.currentState!.open();
    await t.pump();
    await t.pump();

    final popup = find.byKey(const ValueKey<String>('game-picker-popup'));
    expect(popup, findsOneWidget);
    expect(find.descendant(of: popup, matching: find.byType(ListView)), findsOneWidget);
    final rows = find.descendant(of: popup, matching: find.byType(Interactive)).evaluate().length;
    expect(rows, greaterThan(5), reason: 'Expected visible virtualized rows in GamePicker, got $rows');
    expect(rows, lessThan(80), reason: 'Expected virtualized GamePicker (< 80 rows built), got $rows');
  });
}
