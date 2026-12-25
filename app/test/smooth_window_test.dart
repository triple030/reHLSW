import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/window/window_frame.dart';

import 'model_test.dart' show q3Net;
import 'support.dart';

void main() {
  test('WindowPopIn.ease follows GNOME 50 ease-out expo for windows and ease-out quad for dialogs', () {
    expect(WindowPopIn.ease(0, dialog: false), closeTo(0.0, 1e-6));
    expect(WindowPopIn.ease(0.5, dialog: false), closeTo(1 - 1 / 32, 1e-6));
    expect(WindowPopIn.ease(1, dialog: false), 1.0);

    expect(WindowPopIn.ease(0, dialog: true), 0.0);
    expect(WindowPopIn.ease(0.5, dialog: true), closeTo(0.75, 1e-6));
    expect(WindowPopIn.ease(1, dialog: true), 1.0);
  });

  testWidgets('WindowPopIn adds no wrapper when disabled; animates 150 ms from bottom-center when enabled', (t) async {
    await t.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: WindowPopIn(enabled: false, child: Text('Off')),
      ),
    );
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsNothing);

    await t.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: WindowPopIn(key: ValueKey<String>('on'), enabled: true, child: Text('Win')),
      ),
    );
    final op0 = t.widget<Opacity>(find.byKey(const ValueKey<String>('window-pop-in')));
    expect(op0.opacity, closeTo(0.0, 0.05));
    final tr0 = t.widget<Transform>(find.descendant(of: find.byKey(const ValueKey<String>('window-pop-in')), matching: find.byType(Transform)));
    expect(tr0.alignment, Alignment.bottomCenter);

    await t.pump(const Duration(milliseconds: 50));
    final opMid = t.widget<Opacity>(find.byKey(const ValueKey<String>('window-pop-in')));
    expect(opMid.opacity, greaterThan(0.5));

    await t.pump(const Duration(milliseconds: 120));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsNothing);
    expect(find.text('Win'), findsOneWidget);
  });

  testWidgets('WindowPopIn(dialog: true) unfolds vertically from center over 100 ms', (t) async {
    await t.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: WindowPopIn(enabled: true, dialog: true, child: Text('Dlg')),
      ),
    );
    final tr = t.widget<Transform>(find.descendant(of: find.byKey(const ValueKey<String>('window-pop-in')), matching: find.byType(Transform)));
    expect(tr.alignment, Alignment.center);
    expect(tr.transform.storage[0], 1.0); // scaleX stays 1.0 for dialogs

    await t.pump(const Duration(milliseconds: 110));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsNothing);
  });

  testWidgets('Smooth Window Rendering toggle in Settings applies live and animates newly opened dialogs', (t) async {
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    await pumpApp(t, m, ui: ui, store: MemStore());

    expect(ui.smoothWindows, isFalse);

    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();

    // Toggle Smooth Window Rendering ON (live, no Apply click needed)
    await t.ensureVisible(find.byKey(const ValueKey<String>('settings:smooth')));
    await t.tap(find.byKey(const ValueKey<String>('settings:smooth')));
    await t.pump();
    expect(ui.smoothWindows, isTrue);

    // Opening a dialog now runs WindowPopIn (Settings itself opens none since 13 S70a)
    unawaited(showSteamKeyHint(t.element(find.byKey(const ValueKey<String>('settings:smooth'))), 3));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsOneWidget);

    await t.pump(const Duration(milliseconds: 120));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsNothing);
    expect(find.byKey(const ValueKey<String>('join-dialog:Steam Web API key')), findsOneWidget);
  });

  testWidgets('WindowPopIn replays pop-in when replay fires and uncloaks after frame 0 at opacity 0', (t) async {
    final show = ValueNotifier<int>(0);
    addTearDown(show.dispose);
    var uncloaked = 0;

    // Mount with smooth disabled, then enable live and fire replay (simulating minimize/tray restore)
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: WindowPopIn(enabled: false, replay: show, onReplayFrame: () => uncloaked++, child: const Text('Main')),
      ),
    );
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsNothing);

    show.value++;
    await t.pump();
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsNothing);

    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: WindowPopIn(enabled: true, replay: show, onReplayFrame: () => uncloaked++, child: const Text('Main')),
      ),
    );
    // Turning smooth on does not pop-in the already visible window until restored
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsNothing);

    final before = uncloaked;
    show.value++;
    await t.pump();
    // Frame 0 commits at opacity 0, then postFrameCallback uncloaks and starts the 150 ms pop-in
    final op0 = t.widget<Opacity>(find.byKey(const ValueKey<String>('window-pop-in')));
    expect(op0.opacity, 0.0);
    expect(uncloaked, before + 1);

    await t.pump();
    await t.pump(const Duration(milliseconds: 160));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('window-pop-in')), findsNothing);
  });
}
