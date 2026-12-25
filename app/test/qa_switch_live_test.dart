// Live skin switching: skin, theme, size preset, text zoom and sidebar switched live in a random order on every tab
// with rows and the bands open (13 S28, S75, S76): no exception, no overflow, the window draws after every switch.
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'qa_fonts.dart';
import 'support.dart';

void main() {
  setUpAll(loadRealFonts);
  testWidgets('200 live switches in a random order', (t) async {
    final settings = plat.Settings();
    final ui = UiSettings(settings);
    final m = model(
      settings: settings,
      net: FakeNet(internet: {'Quake 3 Arena': [for (var i = 0; i < 60; i++) rec('Server $i ${'x' * (i % 40)}', '198.51.100.${i + 1}', 27960, players: i % 9)]}),
    );
    m.chooseGame('Quake 3 Arena');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m, ui: ui);
    final r = Random(2);
    final skins = ['reHLSW', '2003', '2005', '2007', 'Tiger'];
    final errors = <String>[];
    final done = <String>[];
    for (var i = 0; i < 200; i++) {
      final what = switch (r.nextInt(7)) {
        0 => () {
          final s = skins[r.nextInt(skins.length)];
          ui.setSkin(s);
          return 'skin $s';
        }(),
        1 => () {
          final names = ui.themeNames;
          final n = names[r.nextInt(names.length)];
          ui.setTheme(n);
          return 'theme $n';
        }(),
        2 => () {
          final p = plat.SizePreset.of(['compact', 'default', 'large'][r.nextInt(3)]);
          ui.setPreset(p);
          return 'preset ${p.name}';
        }(),
        3 => () {
          final s = r.nextInt(9) - 3;
          ui
            ..resetText()
            ..stepText(s);
          return 'text $s';
        }(),
        4 => () {
          ui.setSidebar(r.nextBool());
          return 'sidebar';
        }(),
        5 => () {
          final tab = ServersTab.values[r.nextInt(ServersTab.values.length)];
          m.setTab(tab);
          return 'tab ${tab.label}';
        }(),
        _ => () {
          ui.setInfo(r.nextBool());
          ui.setFilters(r.nextBool());
          return 'bands';
        }(),
      };
      done.add(what);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      final e = t.takeException();
      if (e != null) {
        errors.add('after ${done.length}: ${done.skip(max(0, done.length - 3)).join(', ')}: ${e.toString().split(String.fromCharCode(10)).first}');
      }
      expect(find.byType(ServersWindow), findsOneWidget);
    }
    expect(errors, isEmpty, reason: errors.take(10).join('\n'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
