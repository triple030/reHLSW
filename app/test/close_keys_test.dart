// 13 S30a (old app SteamWindow): Ctrl+W closes this window, Ctrl+Shift+W every window; dialog windows keep their buttons.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show TextSizeKeys;

void main() {
  Future<List<String>> keys(WidgetTester t, {required bool closeKeys, bool shift = false}) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (c) async {
      calls.add(c.method);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
    await t.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: TextSizeKeys(ui: UiSettings.memory(), closeKeys: closeKeys, child: const SizedBox())));
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyW);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    return calls;
  }

  testWidgets('Ctrl+W closes the window', (t) async {
    expect(await keys(t, closeKeys: true), ['close']);
  });
  testWidgets('Ctrl+Shift+W closes every window (here only the main one)', (t) async {
    expect(await keys(t, closeKeys: true, shift: true), ['close']);
  });
  testWidgets('a dialog window ignores Ctrl+W', (t) async {
    expect(await keys(t, closeKeys: false), isEmpty);
  });
}
