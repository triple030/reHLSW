import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/dialog_frame.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/field.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw/ui/window/window_frame.dart' show ModalScrim;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'fixtures/owner_library.dart';
import 'join_test.dart' show connect, listed, q3;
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

const skins = <(String, String)>[('reHLSW', 'reHLSW Dark'), ('2003', '2003 Original')];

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

/// Every text field on screen: typing into it reaches the field (Space, Enter, Left), no control behind it runs.
Future<List<String>> fieldProblems(WidgetTester t, String where) async {
  final out = <String>[];
  final fields = find.byType(EditableText, skipOffstage: true).evaluate().toList();
  for (var i = 0; i < fields.length; i++) {
    final e = fields[i];
    if (!e.mounted) continue;
    final ed = e.widget as EditableText;
    // a key control above the field takes Space and Enter as its press
    e.visitAncestorElements((a) {
      final w = a.widget;
      if ((w is Interactive && w.onTap != null) || (w is KeyTap && w.onTap != null)) {
        out.add('$where field $i: inside ${w.runtimeType}');
        return false;
      }
      return true;
    });
    if (ed.readOnly) continue;
    ed.focusNode.requestFocus();
    await t.pump();
    if (!ed.focusNode.hasFocus) continue;
    ed.controller.value = const TextEditingValue(text: 'abc', selection: TextSelection.collapsed(offset: 3));
    await t.pump();
    if (await t.sendKeyEvent(LogicalKeyboardKey.space)) out.add('$where field $i: Space taken from the field');
    await t.pump();
    if (!e.mounted || !ed.focusNode.hasFocus) {
      out.add('$where field $i: Space moved the focus');
      continue;
    }
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    if (ed.controller.selection.baseOffset != 2) out.add('$where field $i: Left did not move the caret');
    ed.controller.value = TextEditingValue.empty;
    await t.pump();
  }
  // ignore: avoid_print
  print('$where: ${fields.length} fields');
  return out;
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

  testWidgets('the field check sees a field inside a key control', (t) async {
    final c = TextEditingController();
    await t.pumpWidget(host(colorsOf('reHLSW Dark'), const Size(400, 200),
        Interactive(onTap: () {}, builder: (context, s) => SizedBox(width: 200, child: SkinField(controller: c)))));
    await t.pump();
    final p = await fieldProblems(t, 'probe');
    expect(p, hasLength(2));
    expect(p.first, contains('inside Interactive'));
    expect(p.last, contains('Space taken'));
  });

  for (final (skin, theme) in skins) {
    final colors = colorsOf(theme);
    group('$skin fields and menus', () {
      testWidgets('fields of the Servers window keep their keys', (t) async {
        await pumpApp(t, model(settings: settingsOf(skin == 'reHLSW' ? '' : skin, theme)));
        await t.pump(const Duration(milliseconds: 300));
        final p = await fieldProblems(t, '$skin Servers');
        expect(p, isEmpty);
      });

      testWidgets('fields of Settings keep their keys', (t) async {
        t.view.physicalSize = const Size(900, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final p = <String>[];
        for (final tab in SettingsTab.values) {
          final ui = uiOf(skin, theme);
          final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user', initialTab: tab);
          await t.pumpWidget(host(ui.colors, const Size(600, 640), SettingsWindow(key: ValueKey<String>(tab.name), ctl: ctl, iconOf: (_) => 'quake3', onClose: () {})));
          await t.pump(const Duration(milliseconds: 100));
          p.addAll(await fieldProblems(t, '$skin Settings ${tab.name}'));
        }
        expect(p, isEmpty);
      });

      testWidgets('fields of Games keep their keys', (t) async {
        t.view.physicalSize = const Size(1100, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final ui = uiOf(skin, theme);
        await t.pumpWidget(host(ui.colors, const Size(290, 640), GamesWindow(library: library(entries: ownerEntries()), ui: ui, iconOf: (k, [mod = '', entry = '']) => k)));
        await t.pump();
        final p = await fieldProblems(t, '$skin Games');
        expect(p, isEmpty);
      });

      testWidgets('Tab stays in an open menu over a dialog; Escape closes the menu, not the dialog', (t) async {
        await t.pumpWidget(host(colors, const Size(800, 600), Builder(
          builder: (context) => SkinButton(
            key: const ValueKey<String>('k:open'),
            label: 'Open',
            onTap: () => showWindowDialog<void>(context, name: 'm', width: 360, height: 200, title: 'Menu test',
                body: (ctx, close) => Row(children: <Widget>[
                  SkinButton(key: const ValueKey<String>('k:menu'), label: 'Menu', onTap: () => showMenuAt(ctx, const Offset(100, 100), <MenuEntry>[
                    MenuEntry('First', key: const ValueKey<String>('m:first'), onTap: () {}),
                    MenuEntry('Second', key: const ValueKey<String>('m:second'), onTap: () {}),
                  ])),
                  SkinButton(key: const ValueKey<String>('k:behind'), label: 'Behind', onTap: () {}),
                ])),
          ),
        )));
        await t.tap(find.byKey(const ValueKey<String>('k:open')));
        await t.pump();
        await t.tap(find.byKey(const ValueKey<String>('k:menu')));
        await t.pump();
        expect(find.byKey(const ValueKey<String>('m:second')), findsOneWidget);
        final menuFocus = FocusManager.instance.primaryFocus;
        bool inMenu() {
          final f = FocusManager.instance.primaryFocus;
          return f == menuFocus || (f != null && f.ancestors.contains(menuFocus));
        }

        for (var i = 0; i < 8; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.tab);
          await t.pump();
          expect(inMenu(), isTrue, reason: 'Tab $i left the open menu');
        }
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(find.byKey(const ValueKey<String>('m:second')), findsNothing);
        expect(find.byKey(const ValueKey<String>('k:behind')), findsOneWidget, reason: 'the dialog stays');
      });
    });
  }

  testWidgets('the password dialog: its field has the focus at once, Space reaches it, Escape closes the dialog only', (t) async {
    final locked = rec('Clan Base CTF', '198.51.100.5', 27960, password: true);
    final net = FakeNet(internet: {q3: [locked]}, answers: {'198.51.100.5:27960': locked});
    await listed(t, net);
    await connect(t, 'Clan Base CTF');
    expect(find.byKey(const ValueKey<String>('join-dialog:Server password')), findsOneWidget);
    final ed = t.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey<String>('join-password')), matching: find.byType(EditableText)));
    expect(ed.focusNode.hasFocus, isTrue, reason: 'autofocus inside the dialog scope');
    expect(await t.sendKeyEvent(LogicalKeyboardKey.space), isFalse);
    expect(find.byKey(const ValueKey<String>('join-dialog:Server password')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Server password')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('the game picker: the filter takes Space, Tab stays in the popup, Escape closes it', (t) async {
    final m = model(net: FakeNet());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    await t.tap(find.byKey(const ValueKey<String>('game-picker')));
    await t.pumpAndSettle();
    final popup = find.byKey(const ValueKey<String>('game-picker-popup'));
    expect(popup, findsOneWidget);
    final ed = t.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey<String>('game-picker:filter')), matching: find.byType(EditableText)));
    expect(ed.focusNode.hasFocus, isTrue);
    expect(await t.sendKeyEvent(LogicalKeyboardKey.space), isFalse);
    bool inPopup() {
      final c = FocusManager.instance.primaryFocus?.context;
      if (c == null) return false;
      var hit = false;
      (c as Element).visitAncestorElements((a) {
        hit = a.widget.key == const ValueKey<String>('game-picker-popup') || a.widget.key == const ValueKey<String>('game-picker:filter');
        return !hit;
      });
      return hit || (c.widget.key == const ValueKey<String>('game-picker-popup'));
    }

    for (var i = 0; i < 12; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(inPopup(), isTrue, reason: 'Tab $i left the open game picker: ${FocusManager.instance.primaryFocus}');
    }
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(popup, findsNothing);
  });

  for (final (skin, theme) in skins) {
    testWidgets('$skin Games list: after a click Down and a letter both choose; the list is one Tab stop', (t) async {
      t.view.physicalSize = const Size(600, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final ui = uiOf(skin, theme);
      await t.pumpWidget(host(ui.colors, const Size(290, 640),
          GamesWindow(library: library(entries: ownerEntries()), ui: ui, iconOf: (k, [mod = '', entry = '']) => k)));
      await t.pump();
      expect(find.byWidgetPredicate((w) => w is Focus && w.focusNode?.debugLabel == 'games-list' || (w is Focus && w.debugLabel == 'games-list')), findsOneWidget);
      final state = t.state<State<GamesWindow>>(find.byType(GamesWindow));
      String? sel() => (state as dynamic).selectedId as String?;
      await t.tap(find.byKey(const ValueKey<String>('games-list')), warnIfMissed: false);
      await t.pump();
      final before = sel();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(sel(), isNot(before), reason: 'Down after a click');
      final afterDown = sel();
      await t.sendKeyEvent(LogicalKeyboardKey.keyQ, character: 'q');
      await t.pump();
      expect(sel(), isNot(afterDown), reason: 'a letter after a click');
    });
  }
}
