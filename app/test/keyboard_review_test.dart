import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/ui/games/dialog_frame.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/field.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'fixtures/owner_library.dart';
import 'join_test.dart' show connect, listed, q3;
import 'keyboard_walk_test.dart' show settingsOf;
import 'keyboard_windows_test.dart' show colorsOf, host, skins, uiOf;
import 'library_test.dart' show library;
import 'support.dart';

// 13 S56a: the keyboard reach must not take keys from fields or menus, in every skin.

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
    group(skin, () {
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
