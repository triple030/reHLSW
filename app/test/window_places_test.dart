import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show keepMainWindow;
import 'package:rehlsw/ui/window/native_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 13 S51: the main window keeps its place; a move stores it, the next start hands it to the runner.
  test('main window: a move is kept and given back at the next start', () {
    final ui = UiSettings.memory();
    final win = NativeWindow.instance;
    expect(keepMainWindow(ui, win), isNull);
    win.onMoved?.call(2210, 64);
    win.onResized?.call(1200, 800);
    expect(ui.windowPlace('servers'), const Offset(2210, 64));
    expect(keepMainWindow(ui, win), isNotNull);
    expect(NativeWindow.sizeArgs(const Size(1200, 800), centre: true, at: const Offset(2210, 64)),
        <String, Object>{'width': 1200.0, 'height': 800.0, 'centre': true, 'x': 2210.0, 'y': 64.0});
    expect(NativeWindow.sizeArgs(const Size(1200, 800)).containsKey('x'), isFalse);
  });
}
