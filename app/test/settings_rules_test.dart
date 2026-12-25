// Rules of 13-settings and 05 L33.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  test('05 L33: list row, header and cell padding follow the size preset, the text zoom scales them in whole pixels', () {
    for (final (preset, row, header, pad) in <(plat.SizePreset, double, double, double)>[
      (plat.SizePreset.compact, 17, 18, 5),
      (plat.SizePreset.normal, 20, 21, 5),
      (plat.SizePreset.large, 23, 24, 6),
    ]) {
      final m = metricsFor(preset: preset, textPx: 0);
      expect((m.rowList, m.rowHeader, m.spaceCellPad), (row, header, pad), reason: preset.name);
      // the zoom factor is text size / preset text size; every metric a whole pixel
      final z = metricsFor(preset: preset, textPx: 2);
      final f = (preset.text + 2) / preset.text;
      expect(z.rowList, (row * f).roundToDouble(), reason: '${preset.name} zoomed row');
      expect(z.rowHeader, (header * f).roundToDouble(), reason: '${preset.name} zoomed header');
      expect(z.spaceCellPad, (pad * f).roundToDouble(), reason: '${preset.name} zoomed padding');
      for (final v in <double>[z.rowList, z.rowHeader, z.spaceCellPad, z.rowInfo, z.rowSidebar]) {
        expect(v, v.roundToDouble(), reason: 'whole pixels');
      }
    }
  });

  for (final skin in const <String>['reHLSW']) {
    testWidgets('13 S19 ($skin): tabs Interface, Masters, Supported Games; Apply left of Close where Apply is', (t) async {
      final m = model(net: q3Net());
      final ui = UiSettings(m.settings)..setSkin(skin);
      await pumpApp(t, m, ui: ui, store: MemStore());
      await t.tap(find.descendant(of: key('nav-bar'), matching: find.text('Settings')).first);
      await t.pumpAndSettle();
      final tabs = <String>['interfaceTab', 'masters', 'games'];
      final xs = <double>[for (final n in tabs) t.getRect(key('settings-tab:$n')).left];
      expect(xs, orderedEquals(List<double>.of(xs)..sort()), reason: 'left to right in this order');
      for (final n in const <String>['interfaceTab']) {
        await t.tap(key('settings-tab:$n'));
        await t.pumpAndSettle();
        expect(t.getRect(key('settings:apply')).right, lessThanOrEqualTo(t.getRect(key('settings:close')).left), reason: '$n: Apply left of Close');
      }
      for (final n in const <String>['masters', 'games']) {
        await t.ensureVisible(key('settings-tab:$n'));
        await t.tap(key('settings-tab:$n'));
        await t.pumpAndSettle();
        expect(key('settings:apply'), findsNothing, reason: '$n has its own buttons');
      }
    });
  }

  test('13 S70: a start without settings.json gives the defaults; an old client.json is never imported', () {
    final fs = plat.MemFs()..write('/data/client.json', utf8.encode('{"Ini": {"ui.skin": "2003", "srv.hideDead": "0"}, "Language": "German"}'));
    final store = plat.SettingsStore(fs: fs, dir: '/data', errorLine: (_) {});
    final s = store.load();
    expect(s.get('ui.skin'), '');
    expect(s.getBool('srv.hideDead', true), isTrue);
    expect(s.language, isNot('German'));
  });

  test('13 S64: the shipped language files are copied into data/lang at start', () {
    final fs = plat.MemFs()..write('/ship/lang/German.txt', utf8.encode('@name = Deutsch\n@version = 3\nSettings => Einstellungen\n'));
    final res = copyLanguages(fs, '/ship', '/user');
    expect(res, <String, String>{'German': 'copied'});
    expect(fs.exists('/user/lang/German.txt'), isTrue);
  });

  // 13 S65: the chosen language translates the window texts
  testWidgets('13 S65: a chosen language applies at once (German: Settings reads Einstellungen)', (t) async {
    addTearDown(() => Lang.use('English', const {}));
    final fs = plat.MemFs()..write('/ship/lang/German.txt', utf8.encode('@name = Deutsch\n@version = 3\nSettings => Einstellungen\n'));
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    final ctl = SettingsController(ui: ui, catalog: catalog, fs: fs, userDir: '/user', shippedDir: '/ship');
    addTearDown(ctl.dispose);
    await pumpApp(t, m, ui: ui, store: MemStore());
    expect(find.text('Settings'), findsWidgets);
    ctl.setLanguage('German');
    await t.pump();
    expect(find.text('Einstellungen'), findsWidgets);
    expect(m.settings.language, 'German');
  });
}
