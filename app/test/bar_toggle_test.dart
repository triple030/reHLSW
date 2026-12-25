// 13 S53g: Games and Settings of the reHLSW nav bar and the 2005/2007 icon bar open their window; a click while that
// window is open closes it. The runner's windows are faked as in close_on_launch_test: a further view of each kind,
// its channel records `close`.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_views.dart';

import 'journey_support_a.dart';
import 'library_test.dart' show library;

/// A click on the bar item [item] (Games or Settings) of [look].
Future<void> barTap(WidgetTester t, String look, String item) async {
  await t.tap(find.byKey(ValueKey<String>('nav:$item')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('journeys: the pictures of every look load first', warmLooks);

  for (final look in const <String>['reHLSW']) {
    for (final item in const <String>['Games', 'Settings']) {
      final kind = item.toLowerCase();
      testWidgets('13 S53g $look: $item of the bottom bar opens its window, a second click closes it', (t) async {
        final p = Profile();
        final (m, ui) = p.start();
        setLook(ui, look);
        const view = 801;
        final opened = <String>[];
        final closed = <String>[];
        NativeWindow.debugEngineId = 1;
        addTearDown(() => NativeWindow.debugEngineId = null);
        NativeWindow.view(view);
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window/$view'), (call) async {
          if (call.method == 'close') {
            closed.add(kind);
            WindowViews.instance.viewsAre(const <int>[]);
          }
          return null;
        });
        addTearDown(() {
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window/$view'), null);
          WindowViews.instance.viewsAre(const <int>[]);
        });
        await pumpMain(t, m, ui, library: library());
        // the runner opens the window and tells the app its view
        recordRunner(
          t,
          answer: (call) {
            if (call.method == 'openWindow') {
              final k = (call.arguments as Map)['kind'] as String? ?? '';
              opened.add(k);
              WindowViews.instance.opened(view, k);
              WindowViews.instance.viewsAre(const <int>[view]);
              return view;
            }
            return null;
          },
        );

        await barTap(t, look, item);
        expect(opened, <String>[kind], reason: '$look: the first click opens the $item window');
        expect(closed, isEmpty);

        await barTap(t, look, item);
        expect(closed, <String>[kind], reason: '$look: the second click closes it');
        expect(opened, <String>[kind], reason: 'and opens no second one');

        await barTap(t, look, item);
        expect(opened, <String>[kind, kind], reason: '$look: a third click opens it again');
        await closeApp(t);
      });
    }
  }
}
