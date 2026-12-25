// 13 S28a: an open dialog follows a skin or theme change as its window does. Every dialog put over a window takes the
// theme of the place that opened it through one shared part (OpenerTheme), so the rule is checked on each kind of
// dialog frame: the small dialogs (showSkinDialog), the window dialogs (showWindowDialog), the join dialogs
// (showJoinDialog) and Server sources.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/old_parts.dart' show oldLook;
import 'package:rehlsw/ui/games/dialog_frame.dart' show showWindowDialog;
import 'package:rehlsw/ui/games/game_options.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/servers/sources_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart' show MenuEntry, OpenPopups, showMenuAt;
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show LibraryEntry;

import 'journey_servers_test.dart' show rowMenu;
import 'journey_state_test.dart' show bigNet, key;
import 'journey_support_a.dart';
import 'journey_support_b.dart' show menuLabel;
import 'library_test.dart' show library;
import 'model_test.dart' show q3;
import 'servers_menus_test.dart' show menuLayer, menuRows;

void main() {
  testWidgets('the pictures of every look load first', warmLooks);

  /// What the open dialog is drawn with: the colours at [inside] and the Original look there.
  (RehlswColors, String?) lookAt(WidgetTester t, Finder inside) {
    final e = t.element(inside.first);
    return (RehlswTheme.of(e), oldLook(e));
  }

  // each opener with a part of its dialog to look at
  final openers = <String, (void Function(BuildContext, ServersModel), String)>{
    'Add a server (showSkinDialog)': (showAddServer, 'dialog-field'),
    'Ignored servers (showWindowDialog)': ((c, m) => unawaited(showIgnoredServers(c, m)), 'dialog:ignored-servers'),
    'a question (showJoinDialog)': (
      (c, m) => unawaited(
        showJoinDialog<bool>(
          c,
          name: 'Question',
          width: 380,
          dismiss: false,
          body: (ctx, done) => const SizedBox(key: ValueKey<String>('question-body'), height: 40),
          footer: (ctx, done) => <Widget>[SkinButton(label: 'OK', onTap: () => done(true))],
        ),
      ),
      'question-body',
    ),
    'Server sources': (showSources, 'sources-window'),
  };

  for (final MapEntry(key: name, value: (open, part)) in openers.entries) {
    testWidgets('13 S28a: $name follows a theme change and a skin change while it is open', (t) async {
      final was = dialogWindows;
      dialogWindows = false;
      addTearDown(() => dialogWindows = was);
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      await pumpMain(t, m, ui);
      m.chooseGame(q3);
      await turn(t);
      open(t.element(key('header:servers')), m);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(key(part), findsWidgets, reason: 'the dialog is open');
      expect(lookAt(t, key(part)), (RehlswColors.dark, null));
      // another theme of the skin
      ui.setTheme('reHLSW Bright');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(RehlswTheme.of(t.element(key('header:servers'))), RehlswColors.bright, reason: 'the window follows at once');
      expect(key(part), findsWidgets, reason: 'the dialog stays open');
      expect(lookAt(t, key(part)), (RehlswColors.bright, null), reason: 'the dialog is drawn in the new theme');
      // another skin: the window is built anew under it, the dialog stays and takes the look
      setLook(ui, '2003');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(key(part), findsWidgets, reason: 'the dialog stays open through a skin change');
      expect(lookAt(t, key(part)).$2, '2003', reason: 'the dialog takes the look of the new skin');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  testWidgets('13 S28a: what was typed into Add a server stays through a theme change and a skin change', (t) async {
    final p = Profile();
    final (m, ui) = p.start(net: bigNet());
    await pumpMain(t, m, ui);
    m.setTab(ServersTab.lists);
    await t.pump();
    showAddServer(t.element(key('header:servers')), m);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final field = find.descendant(of: key('dialog-field'), matching: find.byType(EditableText));
    await t.enterText(field, '198.51.100.7:27960');
    await t.pump();
    for (final change in <VoidCallback>[() => ui.setTheme('reHLSW Bright'), () => setLook(ui, '2003'), () => setLook(ui, 'Retro Dark'), () => setLook(ui, 'reHLSW')]) {
      change();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(field, findsOneWidget, reason: 'the dialog stays open');
      expect(t.widget<EditableText>(field).controller.text, '198.51.100.7:27960');
      expect(RehlswTheme.of(t.element(field)), RehlswTheme.of(t.element(key('header:servers'))), reason: 'the dialog has the colours of its window');
      expect(t.takeException(), isNull);
    }
    await closeApp(t);
  });

  // the three panels the Servers window puts over itself where there is no window of their own, and the Game
  // Options overlay: each follows the theme and takes the keyboard (Escape closes)
  final panels = <String, (Future<void> Function(WidgetTester, ServersModel, AppLibrary), String)>{
    'Game Options': (
      (t, m, lib) async => showGameOptions(t.element(key('header:servers')), lib, lib.lib.entries.first, iconOf: (k, [mod = '', entry = '']) => ''),
      'game-options',
    ),
    'the Games panel': ((t, m, lib) async => WindowViews.instance.openGames!(), 'games-window'),
    'the Server info panel': (
      (t, m, lib) async {
        await rowMenu(t, m.view.first);
        await t.tap(menuLabel('Server info...'));
      },
      'info-overlay',
    ),
  };

  for (final MapEntry(key: name, value: (open, part)) in panels.entries) {
    testWidgets('13 S28a, S56a (F-01): $name follows a theme change and a skin change while it is open, and Escape closes it', (t) async {
      final was = dialogWindows;
      dialogWindows = false;
      addTearDown(() => dialogWindows = was);
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      final lib = library(entries: <LibraryEntry>[
        LibraryEntry(id: '00000000-0000-4000-8000-0000000002a1')
          ..title = 'Quake 3 Arena'
          ..exePath = r'C:\Games\Q3a\quake3.exe'
          ..gameKey = 'quake3',
      ]);
      await pumpMain(t, m, ui, library: lib);
      m.chooseGame(q3);
      await turn(t);
      await open(t, m, lib);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(key(part), findsWidgets, reason: '$name is open');
      expect(lookAt(t, key(part)), (RehlswColors.dark, null));
      ui.setTheme('reHLSW Bright');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(key(part), findsWidgets, reason: '$name stays open');
      expect(lookAt(t, key(part)), (RehlswColors.bright, null), reason: '$name is drawn in the new theme');
      setLook(ui, '2003');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(key(part), findsWidgets, reason: '$name stays open through a skin change');
      expect(lookAt(t, key(part)).$2, '2003', reason: '$name takes the look of the new skin');
      expect(RehlswTheme.of(t.element(key(part).first)), RehlswTheme.of(t.element(find.byType(ServersWindow))), reason: '$name has the colours of its window');
      // the keyboard is the panel's: Escape closes it
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(key(part), findsNothing, reason: 'Escape closes $name');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  testWidgets('13 S28b (F-01): an open menu follows a theme change and closes when the skin changes', (t) async {
    final p = Profile();
    final (m, ui) = p.start(net: bigNet());
    await pumpMain(t, m, ui);
    m.chooseGame(q3);
    await turn(t);
    await rowMenu(t, m.view.first);
    expect(menuRows(), isNotEmpty, reason: 'the row menu is open');
    final row = find.byWidget(menuRows().first.widget);
    expect(RehlswTheme.of(t.element(row)), RehlswColors.dark);
    ui.setTheme('reHLSW Bright');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(menuRows(), isNotEmpty, reason: 'the menu stays open through a theme change');
    expect(RehlswTheme.of(t.element(find.byWidget(menuRows().first.widget))), RehlswColors.bright, reason: 'the menu is drawn in the new theme');
    // another skin draws its menus another way and puts its parts elsewhere: the menu goes
    setLook(ui, '2003');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(menuRows(), isEmpty, reason: 'a menu of the old skin is left open over the new one');
    expect(t.takeException(), isNull);
    await closeApp(t);
  });

  // the owner's case: a menu open in an old look, then another skin chosen
  for (final from in <String>['2003', 'Retro Bright', 'Retro Dark']) {
    testWidgets('13 S28b a menu open in $from closes when another skin is chosen', (t) async {
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      setLook(ui, from);
      await pumpMain(t, m, ui);
      m.chooseGame(q3);
      await turn(t);
      await rowMenu(t, m.view.first);
      expect(menuRows(), isNotEmpty, reason: 'the row menu is open in $from');
      setLook(ui, from == '2003' ? 'reHLSW' : '2003');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(menuRows(), isEmpty, reason: 'the menu of $from stays over the new skin');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  // the owner's case on the real build: a menu of the Retro menu bar stayed over reHLSW and its backdrop took every click
  for (final from in <String>['Retro Bright', 'Retro Dark']) {
    testWidgets('13 S28b a menu of the $from menu bar closes when another skin is chosen; the window takes clicks again', (t) async {
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      setLook(ui, from);
      await pumpMain(t, m, ui);
      m.chooseGame(q3);
      await turn(t);
      final words = find.byWidgetPredicate((w) => w.key is ValueKey<String> && RegExp(r'^(classic-menu|win-menu):[^:]+$').hasMatch((w.key! as ValueKey<String>).value));
      expect(words, findsWidgets, reason: 'the menu bar of $from');
      await t.tap(words.at(1));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(menuRows(), isNotEmpty, reason: 'a menu of the $from bar is open');
      setLook(ui, 'reHLSW');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(menuRows(), isEmpty, reason: 'the menu of the $from bar stays over reHLSW');
      final row = m.view[3];
      await t.tap(key('row:${row.key}'));
      await t.pump();
      expect(m.selected?.key, row.key, reason: 'a click on a row reaches the list');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  // the owner's case on the real build: the skin was chosen in the Settings window (another view) while a menu of the
  // Servers window was open; the menu stayed in the new look and its backdrop took every click
  for (final from in <String>['2003', 'Retro Bright', 'Retro Dark']) {
    testWidgets('13 S28b a skin chosen in any window closes every open menu at once ($from)', (t) async {
      final p = Profile();
      final (m, ui) = p.start(net: bigNet());
      setLook(ui, from);
      await pumpMain(t, m, ui);
      m.chooseGame(q3);
      await turn(t);
      await rowMenu(t, m.view.first);
      expect(OpenPopups.count, greaterThan(0), reason: 'the row menu is open');
      setLook(ui, from == '2003' ? 'reHLSW' : '2003');
      expect(OpenPopups.count, 0, reason: 'closed at the change itself, before any window is built anew');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(menuRows(), isEmpty);
      final row = m.view[3];
      await t.tap(key('row:${row.key}'));
      await t.pump();
      expect(m.selected?.key, row.key, reason: 'a click on a row reaches the list');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  testWidgets('13 S28b a menu closed before its layer was built leaves no backdrop behind', (t) async {
    final p = Profile();
    final (m, ui) = p.start(net: bigNet());
    await pumpMain(t, m, ui);
    m.chooseGame(q3);
    await turn(t);
    final close = showMenuAt(t.element(key('header:servers')), const Offset(300, 200), <MenuEntry>[MenuEntry('One', onTap: () {})]);
    // closed in the same frame it was opened, before the overlay built it
    close();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(menuLayer, findsNothing, reason: 'the layer and backdrop of a closed menu');
    final row = m.view[3];
    await t.tap(key('row:${row.key}'));
    await t.pump();
    expect(m.selected?.key, row.key, reason: 'a click on a row reaches the list');
    await closeApp(t);
  });

  testWidgets('13 S28b (F-01): a dialog in its own window asks the runner for the size of the new look when the skin changes', (t) async {
    final p = Profile();
    final (_, ui) = p.start();
    t.view.physicalSize = const Size(440, 244);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final sizes = <Size>[];
    late BuildContext host;
    // a dialog window as the program builds it: the view has the dialog's size, the dialog is hosted
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableBuilder(
          listenable: ui,
          builder: (_, _) => RehlswTheme(
            colors: ui.colors,
            metrics: metricsFor(preset: ui.preset, textPx: ui.textPx),
            child: DialogHost(
              sizes: sizes,
              child: Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (c) {
                      host = c;
                      return const SizedBox.expand();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final asked = <Size>[];
    runnerGivesSizes(t, asked: asked);
    unawaited(showWindowDialog<void>(host, name: 'sized', width: 440, height: 244, title: 'Install', body: (ctx, close) => const SizedBox.expand()));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(key('dialog:sized'), findsOneWidget);
    expect(asked, <Size>[const Size(440, 244)], reason: 'the window takes the size of the dialog');
    expect(sizes, <Size>[const Size(440, 244)]);
    // 2003 Original: the old dialog is 2 px shorter than the design (08 GD14)
    setLook(ui, '2003');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(oldLook(t.element(key('dialog:sized'))), '2003');
    expect(asked.last, const Size(440, 242), reason: 'the window keeps the size of the old look');
    expect(sizes, <Size>[const Size(440, 242)], reason: 'one dialog, its size as it is now');
    setLook(ui, 'reHLSW');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(asked.last, const Size(440, 244));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('13 S28b (F-01): Game Options in its own window takes the size of the new look when the skin changes', (t) async {
    final p = Profile();
    final (_, ui) = p.start();
    final lib = library(entries: <LibraryEntry>[
      LibraryEntry(id: '00000000-0000-4000-8000-0000000002a1')
        ..title = 'Quake 3 Arena'
        ..exePath = r'C:\Games\Q3a\quake3.exe'
        ..gameKey = 'quake3',
    ]);
    final entry = lib.lib.entries.first;
    final first = gameOptionsWindowSize(lib, entry);
    t.view.physicalSize = first;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late BuildContext host;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableBuilder(
          listenable: ui,
          builder: (_, _) => RehlswTheme(
            colors: ui.colors,
            metrics: metricsFor(preset: ui.preset, textPx: ui.textPx),
            child: DialogHost(
              sizes: <Size>[],
              child: Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (c) {
                      host = c;
                      return const SizedBox.expand();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final asked = <Size>[];
    runnerGivesSizes(t, asked: asked);
    showGameOptions(host, lib, entry, iconOf: (k, [mod = '', entry = '']) => '');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(key('game-options'), findsOneWidget);
    expect(asked, isEmpty, reason: 'opened with its size (the opener gave it to the runner)');
    setLook(ui, '2003');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(asked, <Size>[Size(540, oldOptionsHeight('2003', lib, entry))], reason: 'the old Options window has its own height');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
