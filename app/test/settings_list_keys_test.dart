// 13 S19b (old app NameList): the game and language lists of Settings take arrows, Home, End and type-ahead.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/ui/classic/px2003.dart' show PxPanel;
import 'package:rehlsw/ui/settings/settings_2003.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3Net;
import 'support.dart';

void main() {
  testWidgets('Master Servers: Down, End, Home and typed letters move the chosen game', (t) async {
    final m = model(net: q3Net());
    final ctl = SettingsController(ui: UiSettings(m.settings), catalog: catalog, fs: plat.MemFs(), userDir: '/user', initialTab: SettingsTab.masters);
    addTearDown(ctl.dispose);
    await t.pumpWidget(RehlswHost(child: SizedBox(width: SettingsWindow.defaultSize.width, height: SettingsWindow.defaultSize.height, child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}))));
    await t.pumpAndSettle();
    final games = ctl.filteredMasterGames;
    await t.tap(find.byKey(ValueKey<String>('settings:master-game:${games[1].id}')));
    await t.pump();
    expect(ctl.selectedMaster.id, games[1].id);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(ctl.selectedMaster.id, games[2].id);
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pump();
    expect(ctl.selectedMaster.id, games.last.id);
    await t.sendKeyEvent(LogicalKeyboardKey.home);
    await t.pump();
    expect(ctl.selectedMaster.id, games.first.id);
    final u = games.indexWhere((g) => g.name.toLowerCase().startsWith('u'));
    await t.sendKeyEvent(LogicalKeyboardKey.keyU, character: 'u');
    await t.pump();
    expect(ctl.selectedMaster.id, games[u].id);
  });

  /// A controller on the Interface tab: the built-in languages, more than the list shows at once.
  SettingsController withLanguages() {
    final ctl = SettingsController(ui: UiSettings(model(net: q3Net()).settings), catalog: catalog, fs: plat.MemFs(), userDir: '/user');
    addTearDown(ctl.dispose);
    addTearDown(() => Lang.use('English', const <String, String>{}));
    return ctl;
  }

  /// The row a typed letter goes to: the next language after [from] that starts with it, round (one rule with the menus).
  int nextWith(List<({String key, String name})> langs, String letter, int from) {
    for (var n = 1; n <= langs.length; n++) {
      final i = (from + n) % langs.length;
      if (langs[i].name.toLowerCase().startsWith(letter)) {
        return i;
      }
    }
    return from;
  }

  testWidgets('Interface: the Language list takes Down, End, Home and typed letters, and the chosen language comes into view', (t) async {
    final ctl = withLanguages();
    final langs = ctl.languages;
    expect(langs.length, greaterThan(24));
    await t.pumpWidget(RehlswHost(child: SizedBox(width: SettingsWindow.defaultSize.width, height: SettingsWindow.defaultSize.height, child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}))));
    await t.pumpAndSettle();
    Finder row(int i) => find.byKey(ValueKey<String>('settings:lang:${langs[i].key}'));
    // the row is built and stands whole inside the list
    void expectShown(int i) {
      expect(row(i), findsOneWidget, reason: langs[i].name);
      final list = t.getRect(find.ancestor(of: row(i), matching: find.byType(ListView)).first);
      final r = t.getRect(row(i));
      expect(r.top, greaterThanOrEqualTo(list.top), reason: langs[i].name);
      expect(r.bottom, lessThanOrEqualTo(list.bottom), reason: langs[i].name);
    }

    await t.tap(row(1));
    await t.pump();
    expect(ctl.language, langs[1].key);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(ctl.language, langs[2].key);
    // row by row down the list: every chosen row is in view
    for (var i = 3; i < 20; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(ctl.language, langs[i].key);
      expectShown(i);
    }
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pump();
    expect(ctl.language, langs.last.key);
    expectShown(langs.length - 1);
    expect(row(0), findsNothing, reason: 'the list scrolled');
    await t.sendKeyEvent(LogicalKeyboardKey.home);
    await t.pump();
    expect(ctl.language, langs.first.key);
    expectShown(0);
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pump();
    final e = nextWith(langs, 'e', langs.length - 1);
    await t.sendKeyEvent(LogicalKeyboardKey.keyE, character: 'e');
    await t.pump();
    expect(ctl.language, langs[e].key);
    expectShown(e);
  });

  testWidgets('2003 Original: the Language list takes the same keys and scrolls its panel to the chosen language', (t) async {
    final ctl = withLanguages();
    final langs = ctl.languages;
    t.view.physicalSize = const Size(700, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RehlswHost(
        colors: classicSkinThemes['2003 Original'],
        child: SizedBox(width: SettingsWindow.size2003.width, height: SettingsWindow.size2003.height, child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {})),
      ),
    );
    await t.pumpAndSettle();
    // the list is painted: rows of 20 px from 2 px under the panel's top, 7 of them in view
    final panel = t.getRect(find.descendant(of: find.byType(SettingsInterface2003), matching: find.byType(PxPanel)));
    Future<void> clickAt(double y) async {
      await t.tapAt(panel.topLeft + Offset(40, y));
      await t.pump();
    }

    await clickAt(2 + 20 + 10);
    expect(ctl.language, langs[1].key);
    for (var i = 2; i <= 11; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(ctl.language, langs[i].key);
    }
    // row 11 is the lowest row in view now: a click on that place chooses it again (unscrolled, row 6 lies there)
    await clickAt(132);
    expect(ctl.language, langs[11].key);
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pump();
    expect(ctl.language, langs.last.key);
    await t.sendKeyEvent(LogicalKeyboardKey.home);
    await t.pump();
    expect(ctl.language, langs.first.key);
    // back at the top: the second row lies on its first place again
    await clickAt(2 + 20 + 10);
    expect(ctl.language, langs[1].key);
    await t.sendKeyEvent(LogicalKeyboardKey.keyE, character: 'e');
    await t.pump();
    expect(ctl.language, langs[nextWith(langs, 'e', 1)].key);
  });

  testWidgets('Supported Games: the filter field shows the filter the list is cut by, also when the tab opens again', (t) async {
    final ctl = SettingsController(ui: UiSettings(model(net: q3Net()).settings), catalog: catalog, fs: plat.MemFs(), userDir: '/user', initialTab: SettingsTab.games);
    addTearDown(ctl.dispose);
    final all = ctl.supportedGames.length;
    ctl.setSupportedFilter('quake');
    await t.pumpWidget(RehlswHost(child: SizedBox(width: SettingsWindow.defaultSize.width, height: SettingsWindow.defaultSize.height, child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}))));
    await t.pumpAndSettle();
    String field() => t.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey<String>('settings:games-filter')), matching: find.byType(EditableText))).controller.text;
    expect(ctl.supportedGames, isNotEmpty);
    expect(ctl.supportedGames.length, lessThan(all), reason: 'the list is cut');
    expect(field(), 'quake');
    await t.enterText(find.byKey(const ValueKey<String>('settings:games-filter')), 'doom');
    await t.pump();
    expect(ctl.supportedFilter, 'doom');
    ctl.tab = SettingsTab.masters;
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('settings:games-filter')), findsNothing);
    ctl.tab = SettingsTab.games;
    await t.pumpAndSettle();
    expect(field(), 'doom');
  });
}
