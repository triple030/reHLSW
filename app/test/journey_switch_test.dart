// Journeys, charter 3: the look is switched in the middle of a journey (13 S28, S100d). The Settings
// window is its own window in the program, so every state of the Servers window can meet a switch: a scan under way,
// filters typed, a dialog open, the Settings window itself.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';

import 'journey_state_test.dart' show bigNet, key;
import 'journey_support_a.dart';
import 'model_test.dart' show q3;
import 'skins_support.dart';

String fieldText(WidgetTester t, String k) =>
    t.widget<EditableText>(find.descendant(of: key(k), matching: find.byType(EditableText))).controller.text;

void main() {
  testWidgets('journeys A: the pictures of every look load first', warmLooks);

  for (final skin in journeyLooks) {
    testWidgets('13 S100d ($skin first): a scan under way, a chosen server and a typed filter go through every look', (t) async {
      final p = Profile();
      final net = bigNet()
        ..stream = true
        ..hold = Completer<void>();
      final (m, ui) = p.start(net: net);
      setLook(ui, skin);
      await pumpMain(t, m, ui, size: const Size(1300, 820));
      m.chooseGame(q3);
      await turn(t);
      expect(m.scanning, isTrue, reason: 'half of the servers answered, the rest waits');
      final half = m.view.where((r) => r.rec.pingMs > 0).length;
      expect(half, 60);
      final chosen = m.view[3];
      await t.tap(key('row:${chosen.key}'), warnIfMissed: false);
      await t.pump();
      expect(m.selected?.key, chosen.key);

      final others = <String>[for (final s in everySkin) if (s != skin) s, skin];
      var typed = '';
      for (final look in others) {
        setLook(ui, look);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull, reason: look);
        expect(m.scanning, isTrue, reason: 'the scan goes on under $look');
        expect(m.selected?.key, chosen.key, reason: look);
        expect(key('row:${chosen.key}'), findsOneWidget, reason: 'the chosen row under $look');
        // the filter field of this look shows what the last look's field got, and takes more
        await openFilters(t, look, ui);
        await t.pump(const Duration(milliseconds: 300));
        expect(fieldText(t, 'filter:name'), typed, reason: 'the name filter under $look');
        typed = typed.isEmpty ? 'Server' : (typed == 'Server' ? 'Server 0' : typed);
        await t.enterText(find.descendant(of: key('filter:name'), matching: find.byType(EditableText)), typed);
        await t.pump();
        expect(m.fName, typed);
      }
      net.hold!.complete();
      await turn(t);
      expect(m.scanning, isFalse);
      expect(m.view.length, 100, reason: 'every server answered; the filter Server 0 shows 100 of 120');
      expect(m.selected?.key, chosen.key);
      await closeApp(t);
    });
  }

  // J-42. The Settings window is another window, so the look can change while a dialog is open: the dialog takes the
  // new look (colours, sizes, layout) and does not keep the old one inside the new window.
  testWidgets('J-42 13 S28a: an open dialog follows a theme change as its window does', (t) async {
    final p = Profile();
    final (m, ui) = p.start(net: bigNet());
    await pumpMain(t, m, ui);
    m.setTab(ServersTab.lists);
    await t.pump();
    showAddServer(t.element(key('header:servers')), m);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final field = find.descendant(of: key('dialog-field'), matching: find.byType(EditableText));
    expect(field, findsOneWidget);
    await t.enterText(field, '198.51.100.7:27960');
    await t.pump();
    expect(RehlswTheme.of(t.element(field)), RehlswColors.dark);
    ui.setTheme('reHLSW Bright');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(RehlswTheme.of(t.element(key('header:servers'))), RehlswColors.bright, reason: 'the window follows at once');
    expect(field, findsOneWidget, reason: 'the dialog stays open');
    expect(t.widget<EditableText>(field).controller.text, '198.51.100.7:27960', reason: 'what was typed stays');
    expect(RehlswTheme.of(t.element(field)), RehlswColors.bright, reason: 'the dialog is still drawn in reHLSW Dark over a reHLSW Bright window');
    await closeApp(t);
  });

  // The Settings window as the program builds it (its own view): the look is switched from inside it.
  Future<void> pumpSettings(WidgetTester t, ServersModel m, UiSettings ui, Size window) => pumpSettingsView(t, m, ui, window: window);

  Future<void> choose(WidgetTester t, String box, String value) => chooseIn(t, box, value);

  testWidgets('13 S100d: the Settings window keeps its choices when the Skin box switches the look', (t) async {
    final p = Profile();
    final (m, ui) = p.start();
    await pumpSettings(t, m, ui, SettingsWindow.defaultSize);
    final ctl = t.widget<SettingsWindow>(find.byType(SettingsWindow)).ctl;
    await choose(t, 'settings:start-window', 'Games');
    expect(ctl.startWindow, 'Games');
    await t.tap(key('settings:close-on-launch'));
    await t.pump();
    expect(ctl.closeOnLaunch, isTrue);
    expect((p.settings.get('app.startWindow'), p.settings.getBool('app.closeOnLaunch', false)), ('Games', true));
    for (final look in const <String>['2003', 'reHLSW Retro', 'reHLSW']) {
      await choose(t, 'settings:skin', look);
      expect(ui.skin, look, reason: 'the Skin box switches at once (13 S28)');
      expect(t.takeException(), isNull, reason: look);
      expect(identical(t.widget<SettingsWindow>(find.byType(SettingsWindow)).ctl, ctl), isTrue, reason: 'the window was built anew under $look');
      expect(ctl.tab, SettingsTab.interfaceTab);
      expect((ctl.startWindow, ctl.closeOnLaunch), ('Games', true), reason: 'choices under $look');
      expect(t.widget<ChoiceBox>(key('settings:start-window')).value, 'Games', reason: 'the Start Window box under $look');
    }
    await t.tap(key('settings:apply'));
    await t.pump();
    expect((p.settings.get('app.startWindow'), p.settings.getBool('app.closeOnLaunch', false)), ('Games', true));
    await closeApp(t);
  });

  // J-43. The Settings window asks the runner for the size of its page (13 S19g, servers_window_dialogs.dart _openSettings).
  testWidgets('J-43 13 S97h, S28, S19g: Settings opened under reHLSW and switched to 2003 shows every control of the 2003 page', (t) async {
    final p = Profile();
    final (m, ui) = p.start();
    setLook(ui, 'reHLSW');
    await pumpSettings(t, m, ui, SettingsWindow.defaultSize);
    final asked = <Size>[];
    runnerGivesSizes(t, asked: asked);
    await choose(t, 'settings:skin', '2003');
    expect(ui.skin, '2003');
    expect(asked, <Size>[SettingsWindow.visibleSizeFor(ui)], reason: 'the window asks for the size of the 2003 page, once');
    expect(asked.single.height, greaterThanOrEqualTo(490));
    final window = t.getRect(key('settings-window'));
    final apply = t.getRect(key('settings:apply'));
    final cut = <String>[];
    for (final id in const <String>[
      'settings:skin',
      'settings:theme',
      'settings:theme-customize',
      'settings:theme-import',
      'settings:density',
      'settings:start-window',
      'settings:links-register',
      'settings:close-on-launch',
    ]) {
      final r = t.getRect(key(id));
      if (r.bottom > window.bottom || r.bottom > apply.top) {
        cut.add('$id at ${(r.top - window.top).round()}..${(r.bottom - window.top).round()} of ${window.height.round()} (Apply from ${(apply.top - window.top).round()})');
      }
    }
    expect(cut, isEmpty, reason: cut.join('\n'));
    await closeApp(t);
  });
}
