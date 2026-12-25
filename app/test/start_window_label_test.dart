// 13 S40a (old app StartWindowChoices): the Start Window box shows labels, never the stored keys.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  test('labels of the keys', () {
    expect(SettingsController.startWindowLabel('Last'), 'Last used window');
    expect(SettingsController.startWindowLabel('Servers'), 'Servers');
    expect(SettingsController.startWindowLabel('Games'), 'Games');
  });

  for (final skin in <String?>[null, '2003', '2005']) {
    testWidgets('the box shows "Last used window" for Last (${skin ?? 'reHLSW'})', (t) async {
      final s = plat.Settings()..set('app.startWindow', 'Last');
      if (skin != null) {
        s
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
      }
      final ctl = SettingsController(ui: UiSettings(s), catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);
      await t.pumpWidget(
        RehlswHost(
          colors: ctl.ui.colors,
          child: SizedBox(
            width: SettingsWindow.defaultSize.width,
            height: SettingsWindow.defaultSize.height + 40,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Last'), findsNothing);
      // 2005 paints its box text: the box's label function is asked
      if (skin != '2005') {
        expect(find.text('Last used window'), findsOneWidget);
      }
    });
  }
}
