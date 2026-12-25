// Journeys, charter 7: windows and focus where two things meet: a `rehlsw:` link that arrives while a
// dialog is open, a double click on a dialog's opener, a look with a wider minimum chosen in a narrow window.
// The runner's own rules (one window per kind, a second click brings it to the front, places, the tray) are C++ and
// need the real program: not driven here.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/main.dart' show serversMinSize;

import 'journey_state_test.dart' show key;
import 'journey_support_a.dart';
import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

final duel = rec('Duel', '198.51.100.7', 27960);

FakeNet duelNet() => FakeNet(internet: {q3: [duel]}, answers: {'198.51.100.7:27960': duel});

Finder get addField => find.descendant(of: key('dialog-field'), matching: find.byType(EditableText));

Future<void> frames(WidgetTester t) async {
  await t.pump();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// Opens Add a server the way the look offers it, on the Lists tab.
Future<void> openAdd(WidgetTester t, String look) async {
  await chooseTab(t, look, ServersTab.lists);
  await frames(t);
  await skinAction(t, look, 'Add a server');
  await frames(t);
}

void main() {
  testWidgets('journeys A: the pictures of every look load first', warmLooks);

  for (final look in journeyLooks) {
    testWidgets('16 X71, 13 S56a ($look): a join link that arrives while Add a server is open asks on top; Esc closes the question first, what was typed stays, nothing starts', (t) async {
      final links = StreamController<String>();
      final p = Profile();
      final (m, ui) = p.start(net: duelNet());
      setLook(ui, look);
      m.chooseGame(q3);
      final launcher = FakeLauncher();
      await pumpMain(t, m, ui, launcher: launcher, links: links.stream);
      await turn(t);
      await openAdd(t, look);
      expect(addField, findsOneWidget, reason: 'Add a server is open');
      await t.enterText(addField, '198.51.100.9:27960');
      await t.pump();

      const link = 'rehlsw://join/198.51.100.7:27960?game=quake3';
      links.add(link);
      await frames(t);
      final question = key('join-dialog:Connect to this server?');
      expect(question, findsOneWidget, reason: 'the link asks (16 X71)');
      expect(launcher.started, isEmpty);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(t);
      expect(question, findsNothing, reason: 'Esc closes the newest dialog');
      expect(addField, findsOneWidget, reason: 'Add a server stays open under it');
      expect(t.widget<EditableText>(addField).controller.text, '198.51.100.9:27960', reason: 'what was typed stays');
      expect(launcher.started, isEmpty);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(t);
      expect(addField, findsNothing, reason: 'the second Esc closes Add a server');
      expect(m.view, isEmpty, reason: 'nothing was added to the list');

      // the same link again: Show server chooses the server, joins nothing
      links.add(link);
      await frames(t);
      expect(question, findsOneWidget);
      await t.tap(key('join-button:Show server'));
      await turn(t);
      expect(question, findsNothing);
      expect((m.selected?.rec.host, m.selected?.rec.port), ('198.51.100.7', 27960));
      expect(ui.info, isTrue, reason: 'the Preview band shows the server of the link');
      expect(launcher.started, isEmpty, reason: 'a link never starts a game by itself');
      await closeApp(t);
      unawaited(links.close());
    });
  }

  for (final look in everySkin) {
    // J-48. The first click opens the dialog in the frame of the click (design rules). The button lies outside the
    // dialog box, so the second click of a double click lands on the dialog's ground, and a click there closes the
    // dialog (lists_parts.dart showSkinDialog, the ground under the box): the dialog would flash and go.
    testWidgets('J-48 13 S52f ($look): a double click on Add a server leaves the dialog open', (t) async {
      final p = Profile();
      final (m, ui) = p.start(net: duelNet());
      setLook(ui, look);
      await pumpMain(t, m, ui);
      await chooseTab(t, look, ServersTab.lists);
      await frames(t);
      // reHLSW Retro has it in the Server list menu: there the entry gets the double click
      if (isRetro(look)) {
        await t.tap(key('win-menu:Server list'));
        await t.pump();
      }
      final at = t.getCenter(isRetro(look) ? key('win-entry:add') : skinButton(look, 'Add a server'));
      await t.tapAt(at);
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(at);
      await frames(t);
      expect(t.takeException(), isNull);
      expect(addField, findsOneWidget, reason: 'the second click of the double click closed the dialog the first one opened');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(t);
      expect(addField, findsNothing, reason: 'one Esc closes it: there was only one');
      await closeApp(t);
    });
  }

  testWidgets('13 S53d, S97k, S55: a look with a wider minimum, chosen in a narrower window, tells the runner the new minimum and makes the window grow', (t) async {
    final calls = recordRunner(t);
    final p = Profile();
    final (m, ui) = p.start();
    ui.setWindowSize('servers', const Size(1000, 600));
    await pumpMain(t, m, ui, size: const Size(1080, 684));
    await frames(t);
    Size? lastMin() {
      final f = calls.where((c) => c.method == 'setFrame').lastOrNull;
      final a = f?.arguments as Map<Object?, Object?>?;
      return a == null ? null : Size(a['minWidth']! as double, a['minHeight']! as double);
    }

    expect(lastMin(), const Size(1000, 600), reason: 'reHLSW');
    expect(calls.where((c) => c.method == 'setSize'), isEmpty);
    for (final look in everySkin.where((s) => s != 'reHLSW')) {
      calls.clear();
      ui.setWindowSize('servers', const Size(1000, 600));
      setLook(ui, 'reHLSW');
      await frames(t);
      calls.clear();
      setLook(ui, look);
      await frames(t);
      expect(t.takeException(), isNull, reason: look);
      final min = serversMinSize(ui);
      expect(lastMin() ?? const Size(1000, 600), min, reason: 'the runner knows the minimum of $look');
      final grown = calls.where((c) => c.method == 'setSize').map((c) => (c.arguments as Map<Object?, Object?>)['width']).toList();
      if (min.width > 1000) {
        expect(grown, <Object?>[min.width], reason: '$look: the window was 1000 wide, it grows to ${min.width}');
      } else {
        expect(grown, isEmpty, reason: '$look keeps the size');
      }
    }
    await closeApp(t);
  });
}
