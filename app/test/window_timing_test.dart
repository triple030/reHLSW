// 13 S52d: only a window the runner made new is timed; one it only brought to the front writes no line.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_timing.dart';

void main() {
  final lines = <String>[];
  var clock = 0;
  var next = 0;

  setUp(() {
    lines.clear();
    clock = 0;
    WindowTiming.reset();
    WindowTiming.log = lines.add;
    WindowTiming.now = () => clock;
    NativeWindow.debugEngineId = 1;
  });
  tearDown(() {
    WindowTiming.reset();
    WindowTiming.log = null;
    NativeWindow.debugEngineId = null;
  });

  void runner(WidgetTester t) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      return call.method == 'openWindow' ? next : null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
  }

  testWidgets('13 S52d an open window brought to the front again writes no Slow window line', (t) async {
    runner(t);
    next = 70901;
    expect(await NativeWindow.instance.openWindow('games', const Size(400, 500)), 70901);
    clock = 100000;
    WindowTiming.shown(70901);
    await t.pump(const Duration(seconds: 2));
    clock = 5000000;
    // a second click: the runner answers with the open window's view
    expect(await NativeWindow.instance.openWindow('games', const Size(400, 500)), 70901);
    clock = 8000000;
    await t.pump(const Duration(seconds: 3));
    expect(lines, isEmpty);
  });

  testWidgets('13 S52d a new window the app never shows is still told after 2 s', (t) async {
    runner(t);
    next = 70902;
    expect(await NativeWindow.instance.openWindow('settings', const Size(400, 500)), 70902);
    clock = 2000000;
    await t.pump(const Duration(seconds: 2));
    expect(lines.single, startsWith('Slow window: settings not shown by the app after 2000 ms'));
  });
}
