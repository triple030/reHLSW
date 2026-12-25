import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';

// Explicit ui.smooth toggle always works, even when Windows "Show animations" is off.
void main() {
  tearDown(() => UiSettings.reduceMotion = false);

  test('explicit ui.smooth toggle works even when reduceMotion is true', () {
    final ui = UiSettings.memory();
    expect(ui.smoothWindows, isFalse);
    UiSettings.reduceMotion = true;
    ui.setSmoothWindows(true);
    expect(ui.smoothWindows, isTrue);
    expect(ui.settings.getBool('ui.smooth', false), isTrue);
    ui.setSmoothWindows(false);
    expect(ui.smoothWindows, isFalse);
  });
}
