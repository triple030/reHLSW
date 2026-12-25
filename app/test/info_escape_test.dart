// 06 S0c: Escape closes the Server info window as Close does, in every look.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;

import 'keyboard_windows_test.dart' show host, skins, uiOf;
import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  setUp(() => dialogWindows = false);

  for (final (skin, theme) in skins) {
    testWidgets('06 S0c $skin: Escape closes the Server info window; a click into the window first changes nothing', (t) async {
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final m = model(net: q3Net());
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = uiOf(skin, theme);
      var closed = 0;
      await t.pumpWidget(host(ui.colors, const Size(480, 620), ServerInfoWindow(model: m, ui: ui, row: m.view[1], onClose: () => closed++)));
      await t.pump();
      await t.tapAt(const Offset(240, 300));
      await t.pump();
      expect(closed, 0);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(closed, 1);
      await t.pumpWidget(const SizedBox());
    });
  }
}
