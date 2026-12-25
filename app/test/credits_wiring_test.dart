// Credits entry points across active skins (reHLSW and 2003) and absence of the removed News nav item.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  testWidgets('reHLSW: nav bar has Games, Servers, Settings without News', (t) async {
    final m = model(net: q3Net());
    await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1300, 900));
    await t.pump();
    final nav = t.widget<NavBar>(find.byType(NavBar));
    expect(nav.built, const <int>{0, 1, 2});
    expect(find.byKey(const ValueKey<String>('nav:News')), findsNothing);
    expect(find.byKey(const ValueKey<String>('nav:Games')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('nav:Servers')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('nav:Settings')), findsOneWidget);
  });

  testWidgets('2003 Original: titlebar switcher has About reHLSW and opens Credits', (t) async {
    final m = model(net: q3Net());
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m, ui: UiSettings(m.settings), size: const Size(1300, 900));
    await t.pump();
    final bar = t.widget<TitleBar>(find.byType(TitleBar).first);
    expect(bar.onSwitcher, isNotNull);
    bar.onSwitcher!(const Offset(40, 20));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey<String>('switcher:about')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('switcher:about')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey<String>('credits:text')), findsOneWidget);
  });

  for (final look in const <(String, String)>[
    ('reHLSW', 'reHLSW Dark'),
    ('2003', '2003 Original'),
  ]) {
    testWidgets('Settings Credits button opens Credits in ${look.$1}', (t) async {
      final m = model(net: q3Net());
      m.settings
        ..set('ui.skin', look.$1)
        ..set('ui.theme', look.$2);
      final ui = UiSettings(m.settings);
      t.view.physicalSize = const Size(800, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        RehlswHost(
          colors: classicSkinThemes[look.$2],
          child: SizedBox(
            width: 580,
            height: 540,
            child: SettingsHost(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user', iconOf: (_) => 'quake3'),
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey<String>('settings:credits')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('settings:credits')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey<String>('credits:text')), findsOneWidget);
    });
  }
}
