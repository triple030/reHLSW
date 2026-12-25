// 13 S50: Games keeps its place: a move of the window is written as `win.KIND`.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';

void main() {
  testWidgets('a window frame with onPlace keeps every move', (t) async {
    final ui = UiSettings.memory();
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: WindowFrame(onPlace: (at) => ui.setWindowPlace('games', at), child: const SizedBox()),
        ),
      ),
    );
    expect(NativeWindow.instance.onMoved, isNotNull);
    NativeWindow.instance.onMoved!(120, 80);
    expect(ui.windowPlace('games'), const Offset(120, 80));
    NativeWindow.instance.onMoved = null;
  });
}
