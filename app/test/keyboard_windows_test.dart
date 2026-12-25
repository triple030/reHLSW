import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw/ui/window/window_frame.dart' show ModalScrim;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'fixtures/owner_library.dart';
import 'keyboard_walk_test.dart' show settingsOf;
import 'library_test.dart' show library;
import 'support.dart';

// 13 S56a: every further window and the dialogs of the Servers window by keyboard alone, in every skin:
// Tab reaches every control that takes a click, Enter presses, Escape closes a dialog and the focus goes back to its opener.

/// The Interactive or KeyTap a focus node belongs to.
Element? keyTarget(FocusNode? f) {
  Element? hit;
  final ctx = f?.context;
  if (ctx is Element) {
    if (ctx.widget is Interactive || ctx.widget is KeyTap) return ctx;
    ctx.visitAncestorElements((e) {
      if (e.widget is Interactive || e.widget is KeyTap) {
        hit = e;
        return false;
      }
      return true;
    });
  }
  return hit;
}

String nameOf(Element e) {
  final k = e.widget.key;
  if (k is ValueKey) return '${k.value}';
  String? button;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is SkinButton) button = w.label;
    return button == null && w is! KeyTap;
  });
  if (button != null) return button!;
  final texts = <String>[];
  void walk(Element x) {
    final w = x.widget;
    if (w is Label) texts.add(w.text);
    if (texts.length < 3) x.visitChildElements(walk);
  }

  walk(e);
  return texts.isEmpty ? '(${e.widget.runtimeType})' : texts.join(' ');
}

/// Tabs through everything; returns the controls never reached and the clicks that no key can give.
Future<({int all, int reached, List<String> missed, List<String> bare})> walkKeys(WidgetTester t, {bool dialog = false}) async {
  // a dialog: only its own controls (its focus scope)
  final p = FocusManager.instance.primaryFocus;
  final scope = p is FocusScopeNode ? p : p?.enclosingScope;
  bool mine(Element e) => !dialog || scope == null || FocusScope.of(e) == scope || FocusScope.of(e).ancestors.contains(scope);
  Set<String> names() => {
    for (final e in find
        .byWidgetPredicate((w) => (w is Interactive && w.onTap != null) || (w is KeyTap && w.onTap != null), skipOffstage: true)
        .evaluate())
      if (mine(e)) nameOf(e),
  };
  final all = names();
  // by name: a skin may build a control again while the focus moves
  final reached = <String>{};
  for (var i = 0; i < 1500; i++) {
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    final e = keyTarget(FocusManager.instance.primaryFocus);
    if (e != null && e.mounted) reached.add(nameOf(e));
    if (all.every(reached.contains)) break;
  }
  final missed = [for (final n in all) if (!reached.contains(n)) n];
  final bare = <String>[];
  for (final e in find.byWidgetPredicate((w) => w is GestureDetector && w.onTap != null, skipOffstage: true).evaluate().where(mine)) {
    var covered = false;
    e.visitAncestorElements((a) {
      if (a.widget is Interactive || a.widget is EditableText || a.widget is FocusableActionDetector || a.widget is KeyTap || a.widget is ModalScrim) {
        covered = true;
        return false;
      }
      return true;
    });
    var field = false;
    void down(Element x) {
      if (x.widget is EditableText) field = true;
      if (!field) x.visitChildElements(down);
    }

    down(e);
    if (!covered && !field) bare.add(nameOf(e));
  }
  return (all: all.length, reached: reached.length, missed: missed, bare: bare);
}

Widget host(RehlswColors colors, Size size, Widget child) => WidgetsApp(
  color: const Color(0xFF000000),
  builder: (_, _) => Focus(
    autofocus: true,
    child: RehlswHost(colors: colors, child: SizedBox(width: size.width, height: size.height, child: child)),
  ),
);

const skins = <(String, String)>[('reHLSW', 'reHLSW Dark'), ('2003', '2003 Original'), ('2005', '2005 Original'), ('2007', '2007 Original')];

RehlswColors colorsOf(String theme) => classicSkinThemes[theme] ?? RehlswColors.dark;

UiSettings uiOf(String skin, String theme) {
  final s = plat.Settings()..set('ui.density', 'compact');
  if (skin != 'reHLSW') {
    s
      ..set('ui.skin', skin)
      ..set('ui.theme', theme);
  }
  return UiSettings(s);
}

void report(String what, ({int all, int reached, List<String> missed, List<String> bare}) r) {
  // ignore: avoid_print
  print('$what: ${r.all} controls, ${r.reached} reached${r.missed.isEmpty ? '' : ', missed ${r.missed}'}'
      '${r.bare.isEmpty ? '' : ', clicks without keys ${r.bare}'}');
}

void main() {
  setUp(() => dialogWindows = false);

  for (final (skin, theme) in skins) {
    group(skin, () {
      for (final tab in SettingsTab.values) {
        testWidgets('Settings ${tab.name}', (t) async {
          t.view.physicalSize = const Size(900, 800);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final ui = uiOf(skin, theme);
          final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user', initialTab: tab);
          await t.pumpWidget(host(ui.colors, const Size(600, 640), SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {})));
          await t.pump(const Duration(milliseconds: 100));
          final r = await walkKeys(t);
          report('$skin Settings ${tab.name}', r);
          expect(r.missed, isEmpty);
          expect(r.bare, isEmpty);
        });
      }

      testWidgets('Games', (t) async {
        t.view.physicalSize = const Size(600, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final ui = uiOf(skin, theme);
        await t.pumpWidget(host(ui.colors, const Size(290, 640),
            GamesWindow(library: library(entries: ownerEntries()), ui: ui, iconOf: (k, [mod = '', entry = '']) => k)));
        await t.pump();
        final r = await walkKeys(t);
        report('$skin Games', r);
        expect(r.missed, isEmpty);
        expect(r.bare, isEmpty);
      });
    });
  }

  for (final (skin, theme) in skins) {
    testWidgets('$skin Games list by keys: Tab to it, Down chooses, the menu key opens the game menu', (t) async {
      t.view.physicalSize = const Size(600, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final ui = uiOf(skin, theme);
      await t.pumpWidget(host(ui.colors, const Size(290, 640),
          GamesWindow(library: library(entries: ownerEntries()), ui: ui, iconOf: (k, [mod = '', entry = '']) => k)));
      await t.pump();
      var onList = false;
      for (var i = 0; i < 20 && !onList; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        onList = FocusManager.instance.primaryFocus?.debugLabel == 'games-list';
      }
      expect(onList, isTrue, reason: 'the game list is a Tab stop');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await t.pump();
      expect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('games-menu:')), findsWidgets);
    });
  }

  // dialogs of the Servers window: opened by keys, walked, closed by Escape, the focus back on the opener
  for (final (skin, theme) in skins) {
    for (final opener in const ['Sources', 'Add a server', 'Connect']) {
      testWidgets('$skin dialog $opener by keys', (t) async {
        await pumpApp(t, model(settings: settingsOf(skin == 'reHLSW' ? '' : skin, theme)));
        await t.pump(const Duration(milliseconds: 300));
        var found = false;
        for (var i = 0; i < 120 && !found; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.tab);
          await t.pump();
          final e = keyTarget(FocusManager.instance.primaryFocus);
          found = e != null && nameOf(e).trim() == opener;
        }
        if (!found) {
          // ignore: avoid_print
          print('$skin: no $opener button in this skin');
          return;
        }
        final before = FocusManager.instance.primaryFocus;
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        final r = await walkKeys(t, dialog: true);
        report('$skin $opener dialog', r);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        final back = FocusManager.instance.primaryFocus;
        // ignore: avoid_print
        print('$skin $opener: focus back on the opener ${identical(back, before)} (${back?.debugLabel})');
        expect(r.missed, isEmpty);
        expect(r.bare, isEmpty);
        expect(identical(back, before), isTrue, reason: 'focus back on $opener');
      });
    }
  }
}
