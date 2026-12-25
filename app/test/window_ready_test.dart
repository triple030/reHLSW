// 13 S52c: a further window appears whole: unseen until its content is drawn.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_ready.dart';
import 'package:rehlsw/ui/window/window_timing.dart';
import 'package:rehlsw/ui/window/window_views.dart';

void main() {
  setUp(WindowReady.debugShown.clear);

  testWidgets('13 S52c a window shows after its content frame, not before', (t) async {
    await t.pumpWidget(const WindowReady(child: SizedBox()));
    expect(WindowReady.debugShown, isEmpty, reason: 'not with the first frame alone');
    for (var i = 0; i < 4; i++) {
      await t.pump();
    }
    expect(WindowReady.debugShown, [NativeWindow.instance]);
  });

  testWidgets('13 S52c a dialog window never shows its empty page: only its dialog shows it', (t) async {
    WindowViews.instance.opened(0, 'dialog:7');
    addTearDown(() => WindowViews.instance.opened(0, ''));
    await t.pumpWidget(const WindowReady(child: SizedBox()));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(WindowReady.debugShown, isEmpty, reason: 'the empty page of a dialog window never shows');
    WindowReady.show(NativeWindow.instance).ignore();
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(WindowReady.debugShown, [NativeWindow.instance]);
  });

  group('13 S52d a slow window notes its times', () {
    final lines = <String>[];
    var clock = 0;
    setUp(() {
      lines.clear();
      clock = 0;
      WindowTiming.reset();
      WindowTiming.log = lines.add;
      WindowTiming.now = () => clock;
    });
    tearDown(() {
      WindowTiming.reset();
      WindowTiming.log = null;
    });

    testWidgets('shown after 600 ms: one line with its kind, the times and the slowest frame', (t) async {
      WindowTiming.asked();
      clock = 40000;
      WindowTiming.opened(NativeWindow.instance.viewId, 'dialog:3', title: 'Game Options');
      WindowTiming.debugFrame(100000, 2000, 510000);
      WindowTiming.debugFrame(900000, 1000, 900000);
      clock = 600000;
      WindowReady.show(NativeWindow.instance).ignore();
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(lines, isEmpty, reason: 'the line waits for the frame timings');
      await t.pump(const Duration(seconds: 1));
      expect(lines, ['Slow window: Game Options (dialog:3) shown after 600 ms; made by the runner after 40 ms; slowest frame build 2 ms, raster 510 ms.']);
    });

    testWidgets('13 S52d a frame begun just before the window was asked and held while it opened is its slowest frame', (t) async {
      // UX-30: the held frame started 3 ms before the window was asked; it was left out and the line read "raster 9 ms"
      clock = 10000;
      WindowTiming.asked();
      clock = 10000;
      WindowTiming.opened(NativeWindow.instance.viewId, 'info:1', title: 'Server info');
      WindowTiming.debugFrame(7000, 0, 507000);
      WindowTiming.debugFrame(520000, 2000, 9000);
      clock = 590000;
      WindowReady.show(NativeWindow.instance).ignore();
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      await t.pump(const Duration(seconds: 1));
      expect(lines.single, contains('slowest frame build 2 ms, raster 507 ms'));
    });

    testWidgets('shown within 300 ms: nothing', (t) async {
      WindowTiming.asked();
      WindowTiming.opened(NativeWindow.instance.viewId, 'games');
      clock = 250000;
      WindowReady.show(NativeWindow.instance).ignore();
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      await t.pump(const Duration(seconds: 3));
      expect(lines, isEmpty);
    });

    testWidgets('never shown by the app: told after 2 s', (t) async {
      WindowTiming.opened(NativeWindow.instance.viewId, 'dialog:4', title: 'Add a game');
      clock = 2000000;
      await t.pump(const Duration(seconds: 2));
      expect(lines, ['Slow window: Add a game (dialog:4) not shown by the app after 2000 ms; made by the runner after 0 ms; no frame timings.']);
    });
  });
}
