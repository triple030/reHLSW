import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

double rowHeight(WidgetTester t) => RehlswTheme.metricsOf(t.element(find.byType(ServerList))).rowList;

void main() {
  testWidgets('Ctrl+Plus, Ctrl+Minus, Ctrl+0 change the text step of the whole window (S30, S31)', (tester) async {
    final m = model(net: q3Net());
    await pumpApp(tester, m);
    expect(rowHeight(tester), 17);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(m.settings.zoomStep, 2);
    expect(rowHeight(tester), greaterThan(17));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(m.settings.zoomStep, 0);
    expect(rowHeight(tester), 17);
  });

  testWidgets('a sidebar game lists its servers; the count line and the pill follow (L23, L29)', (tester) async {
    final m = model(net: q3Net(), settings: plat.Settings()..setBool('srv.hideFake', true));
    m.togglePin(q3);
    await pumpApp(tester, m);
    expect(find.text('Choose a game in the sidebar to list its internet servers.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('game:$q3')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Server 0'), findsOneWidget);
    expect(find.text('20'), findsWidgets);
    final line = tester.widget<Text>(find.byKey(const ValueKey<String>('count-line')));
    expect(line.textSpan!.toPlainText(), startsWith('20 servers ('));
    expect(find.text('65 fake hidden'), findsOneWidget);
  });

  testWidgets('size presets: Compact 17, Default 20, Large 23 px rows (13 S75)', (tester) async {
    for (final (p, h) in [('compact', 17.0), ('default', 20.0), ('large', 23.0)]) {
      final m = model(net: q3Net());
      m.settings.set('ui.density', p);
      await pumpApp(tester, m);
      expect(rowHeight(tester), h, reason: p);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('every list follows the preset; default column widths grow with the list text, set widths stay (owner 2026-11-27)', (tester) async {
    for (final (p, side, scale) in [('compact', 18.0, 1.0), ('default', 21.0, 11.5 / 11), ('large', 24.0, 12.5 / 11)]) {
      final m = model(net: q3Net());
      m.settings.set('ui.density', p);
      m.togglePin(q3);
      m.chooseGame(q3);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings);
      await pumpApp(tester, m, ui: ui);
      tester.view.physicalSize = const Size(1200, 744);
      await tester.pump();
      // the sidebar list rows
      expect(tester.getSize(find.byKey(const ValueKey<String>('game:$q3'))).height, side, reason: p);
      // the Players column: the design width times the list text (so "12 (14) / 16" keeps fitting at Large)
      final ctl = tester.widget<ServerList>(find.byType(ServerList)).controller;
      expect(ctl.width('Players'), (128 * scale).roundToDouble(), reason: p);
      expect(RehlswTheme.textOf(tester.element(find.byType(ServerList))).list.fontSize, closeTo(11 * scale, 0.01), reason: p);
      // a width the user set stays as set
      ctl.resize('Players', 90);
      ctl.endResize();
      await tester.pump();
      expect(ctl.width('Players'), 90, reason: p);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('zoom scales every list metric with the text (13 S76): factor 1.0, about 1.25 and 1.5; whole pixels, text not cut', (tester) async {
    for (final (steps, factor) in [(0, 1.0), (3, 14 / 11), (5, 16 / 11)]) {
      final m = model(net: q3Net(), settings: plat.Settings()..setBool('srv.hideFake', true));
      m.chooseGame(q3);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings);
      ui.stepText(steps);
      await pumpApp(tester, m, ui: ui);
      final mt = RehlswTheme.metricsOf(tester.element(find.byType(ServerList)));
      final t = RehlswTheme.textOf(tester.element(find.byType(ServerList)));
      expect(t.body.fontSize, closeTo(11 * factor, 0.01), reason: '$steps');
      expect(mt.rowList, (17 * factor).roundToDouble(), reason: '$steps');
      expect(mt.rowHeader, (18 * factor).roundToDouble());
      expect(mt.spaceCellPad, (5 * factor).roundToDouble());
      expect(mt.rowMenu, (19 * factor).roundToDouble());
      expect(mt.heightButtonRow, (31 * factor).roundToDouble());
      for (final v in [mt.rowList, mt.rowHeader, mt.spaceCellPad, mt.rowInfo]) {
        expect(v, v.roundToDouble());
      }
      // the server names fit their rows: the paragraph is never taller than the row
      final name = find.text('Server 0');
      expect(tester.getSize(name).height, lessThanOrEqualTo(mt.rowList));
      expect(tester.getSize(name).height, greaterThanOrEqualTo(t.body.fontSize!));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('main toolbar has no Size button; density and zoom apply live (13 S75, S76)', (tester) async {
    final m = model(net: q3Net());
    final ui = UiSettings(m.settings);
    await pumpApp(tester, m, ui: ui);
    expect(find.byKey(const ValueKey<String>('button:size')), findsNothing);
    ui.setPreset(plat.SizePreset.large);
    await tester.pump();
    expect(m.settings.get('ui.density'), 'large');
    expect(rowHeight(tester), 23);
    ui.stepText(1);
    await tester.pump();
    expect(ui.textStep, 1);
    expect(rowHeight(tester), greaterThan(23));
  });
}
