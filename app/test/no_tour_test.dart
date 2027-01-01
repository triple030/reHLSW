// 13 S70a: the first start asks nothing (no welcome tour, no usage statistics question); Settings has no
// Privacy part. 13 S97h: the 2003 Original Settings window without the tour button's row.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

Future<SettingsController> settings(WidgetTester t, String skin, String theme) async {
  final ui = UiSettings.memory()
    ..setSkin(skin)
    ..setTheme(theme);
  final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
  addTearDown(ctl.dispose);
  await t.binding.setSurfaceSize(const Size(900, 800));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final size = ui.px2003 ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Skin(
        ui: ui,
        child: Overlay(
          initialEntries: <OverlayEntry>[
            OverlayEntry(
              builder: (_) => Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return ctl;
}

void main() {
  for (final skin in plat.Skins.all) {
    for (final theme in skin.themes) {
      testWidgets('13 S70a Settings has no welcome tour button and no Privacy part: $theme', (t) async {
        await settings(t, skin.name, theme);
        expect(key('settings:check-updates'), findsOneWidget);
        expect(key('settings:welcome-tour'), findsNothing);
        expect(find.text('Show welcome tour'), findsNothing);
        expect(key('settings:telemetry'), findsNothing);
        expect(key('settings:privacy-info'), findsNothing);
        expect(find.text('Send anonymous usage statistics'), findsNothing);
        expect(find.text('Privacy'), findsNothing);
      });
    }
  }

  testWidgets('2003 Original Settings: 560 x 570, balanced two-column layout', (t) async {
    expect(SettingsWindow.size2003, const Size(560, 570));
    await settings(t, '2003', '2003 Original');
    expect(t.getTopLeft(key('settings:theme-customize')), const Offset(284, 153));
    expect(t.getTopLeft(key('settings:theme-import')), const Offset(415, 153));
    expect(t.getTopLeft(key('settings:density')), Offset(t.getTopLeft(key('settings:theme')).dx, 183));
    expect(t.getTopLeft(key('settings:links-register')), const Offset(21, 373));
  });

  /// The app on [settings] as main starts it outside check runs.
  Future<ServersModel> start(WidgetTester t, plat.Settings settings) async {
    final m = model(net: q3Net(), settings: settings..set('ui.density', 'compact'));
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    t.view.physicalSize = const Size(1200, 744);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RehlswApp(ui: ui, model: m, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem(), startNotices: true));
    await t.pumpAndSettle();
    return m;
  }

  plat.Settings stored(Map<String, String> ini) {
    final fs = plat.MemFs()..write('/d/settings.json', utf8.encode(jsonEncode({'Ini': ini})));
    return plat.SettingsStore(fs: fs, dir: '/d', errorLine: fail).load();
  }

  testWidgets('13 S70a a fresh profile starts without a tour or a usage statistics question', (t) async {
    final m = await start(t, plat.Settings());
    expect(key('nav-bar'), findsOneWidget);
    expect(key('tour:step1'), findsNothing);
    expect(key('welcome:step1'), findsNothing);
    expect(key('welcome:card'), findsNothing);
    expect(key('join-dialog:Usage statistics'), findsNothing);
    expect(find.text('Send usage statistics'), findsNothing);
    expect(m.settings.ini.keys.where((k) => k.startsWith('telemetry.') || k == 'welcome.done'), isEmpty);
  });

  testWidgets('13 S70a an old profile with statistics keys starts without a question and drops the keys', (t) async {
    final m = await start(t, stored({'telemetry.on': '1', 'telemetry.asked': '0', 'tour.done': '0', 'welcome.done': '1'}));
    expect(key('welcome:card'), findsNothing);
    expect(key('join-dialog:Usage statistics'), findsNothing);
    expect(m.settings.ini.keys.where((k) => k.startsWith('telemetry.') || k == 'tour.done' || k == 'welcome.done'), isEmpty);
  });
}
