// 05 L17d, L18b: typed addresses. Add a server and the Lists paste field read a text the same way (hosts without a
// port get theirs looked for), say what they do while the ports are tried, and never blame the clipboard for a typed
// text; a paste from the clipboard keeps its own sentence.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'journey_servers_test.dart' show Run, SlowPortNet, key, openDialogs, type;
import 'journey_support_a.dart';
import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

const String looking = 'Looking for the port of 198.51.100.1 ...';

SlowPortNet slowNet() {
  final one = rec('Server 0', '198.51.100.1', 27960);
  return SlowPortNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[one]}, answers: <String, ServerRecord>{'198.51.100.1:27960': one});
}

List<String> entries(Run r) => <String>[for (final e in r.m.lists.entries('Favorites')) '${e.host}:${e.port}'];

void main() {
  setUpAll(loadFonts);

  for (final look in everySkin) {
    testWidgets('05 L18b ($look): Add a server stays open and says so while a port is looked for; Cancel ends it and adds nothing', (t) async {
      final net = slowNet();
      final r = Run(look, net: net);
      await r.open(t);
      await chooseTab(t, look, ServersTab.lists);
      await turn(t);
      net.slow = Completer<void>();
      await skinAction(t, look, 'Add a server');
      await turn(t);
      await type(t, 'dialog-field', '198.51.100.1');
      await t.tap(key('dialog-button:Add'));
      await turn(t);
      expect(key('add:looking'), findsOneWidget, reason: 'the window says what it waits for');
      if (!isClassic(look)) {
        // (2003, 2005 and 2007 paint their lines: no text widget to read)
        expect(shownTexts(t).where((s) => s.contains('Looking for the port')), <String>[looking]);
      }
      expect(openDialogs(t), isNotEmpty);
      // Add is off meanwhile: a second click starts no second search
      final asked = net.waiting;
      await t.tap(key('dialog-button:Add'), warnIfMissed: false);
      await turn(t);
      expect(net.waiting, asked);
      // Cancel: the window goes, the answer that comes later adds nothing
      await t.tap(key('dialog-button:Cancel'));
      await turn(t);
      expect(openDialogs(t), isEmpty);
      net.slow!.complete();
      await turn(t, 100);
      await t.pump(const Duration(seconds: 12));
      expect(entries(r), isEmpty, reason: 'Cancel ended the search');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });

    testWidgets('05 L18b, L17d ($look): Enter in Add a server goes the same way; with the port found the entry is added and the window closes', (t) async {
      final net = slowNet();
      final r = Run(look, net: net);
      await r.open(t);
      await chooseTab(t, look, ServersTab.lists);
      await turn(t);
      net.slow = Completer<void>();
      await skinAction(t, look, 'Add a server');
      await turn(t);
      await type(t, 'dialog-field', '198.51.100.1');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await turn(t);
      expect(key('add:looking'), findsOneWidget, reason: 'Enter looks for the port as Add does');
      net.slow!.complete();
      await turn(t, 100);
      expect(openDialogs(t), isEmpty, reason: 'the window closes when the port is found');
      expect(entries(r), <String>['198.51.100.1:27960']);
      // a text with no address in it: the sentence for typed text
      await skinAction(t, look, 'Add a server');
      await turn(t);
      await type(t, 'dialog-field', '!!! ???');
      await t.tap(key('dialog-button:Add'));
      await turn(t);
      expect(r.m.note, noAddressTyped);
      expect(r.m.note, isNot(contains('clipboard')));
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  for (final look in everySkin) {
    testWidgets('05 L16a (F-04) ($look): Add a server takes no words of a sentence as hosts', (t) async {
      final net = slowNet();
      final r = Run(look, net: net);
      await r.open(t);
      await chooseTab(t, look, ServersTab.lists);
      await turn(t);
      await skinAction(t, look, 'Add a server');
      await turn(t);
      await type(t, 'dialog-field', 'not an address!');
      await t.tap(key('dialog-button:Add'));
      await turn(t, 100);
      expect(entries(r), isEmpty, reason: 'not:27015 and an:27015 are no servers');
      expect(r.m.note, noAddressTyped);
      expect(net.probed, isEmpty, reason: 'no port is looked for at a word');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  for (final look in const <String>['2003', '2005', '2007']) {
    testWidgets('05 L18c (F-02) ($look): Quick add says that it looks for the port, for as long as the ports are tried', (t) async {
      final net = slowNet()..slow = Completer<void>();
      final r = Run(look, net: net);
      await r.open(t);
      await chooseTab(t, look, ServersTab.lists);
      await turn(t);
      await t.enterText(find.descendant(of: key('filter:quickadd'), matching: find.byType(EditableText)), '198.51.100.1');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(r.m.note, looking);
      expect(key('quickadd-note'), findsOneWidget, reason: 'the look shows the notice');
      // nothing answers: five ports of 1.8 s each; the notice of 4 s (L32) still stands after 5 and 8 s
      await t.pump(const Duration(seconds: 5));
      expect(r.m.note, looking);
      await t.pump(const Duration(seconds: 3));
      expect(r.m.note, looking);
      expect(entries(r), isEmpty);
      await t.pump(const Duration(seconds: 2));
      await turn(t);
      expect(entries(r), <String>['198.51.100.1:27015'], reason: 'no port answered: the default (L18)');
      expect(r.m.note, 'Added to favorites');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  for (final look in retroThemes) {
    testWidgets('05 L18c (F-02) ($look): the IP/Port box says that it looks for the port', (t) async {
      final net = slowNet()..slow = Completer<void>();
      final r = Run(look, net: net);
      await r.open(t);
      await turn(t);
      final box = key('win-address');
      await t.tap(box);
      await t.pump();
      await t.enterText(find.descendant(of: box, matching: find.byType(EditableText)), '198.51.100.1');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(r.m.note, looking);
      await t.pump(const Duration(seconds: 5));
      expect(r.m.note, looking, reason: 'held while the ports are tried');
      net.slow!.complete();
      await turn(t, 100);
      expect(entries(r), <String>['198.51.100.1:27960']);
      expect(r.m.note, isNot(looking));
      expect(r.m.selected?.key, '198.51.100.1:27960');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });
  }

  test('05 L16a (F-04): Quick add and the IP/Port box read typed text with the same reader', () async {
    final box = rec('Box', 'gamebox', 27960);
    final m = model(net: FakeNet(answers: <String, ServerRecord>{'gamebox:27960': box, '198.51.100.1:27960': rec('One', '198.51.100.1', 27960)}));
    List<String> fav() => <String>[for (final e in m.lists.entries('Favorites')) '${e.host}:${e.port}'];
    m.setTab(ServersTab.lists);
    expect(await m.quickAddSubmit('not an address!'), isFalse);
    expect(await m.enterAddress('not an address!'), isFalse);
    expect(await m.enterAddress('192.168.1'), isFalse, reason: 'no full IPv4 address');
    expect(await m.addServers('Favorites', 'please add these two'), noAddressTyped);
    expect(fav(), isEmpty);
    // a bare machine name of the LAN: alone its port is looked for, with a port it is taken as typed
    expect(await m.enterAddress('gamebox'), isTrue);
    expect(fav(), <String>['gamebox:27960']);
    expect(m.selected?.key, 'gamebox:27960');
    expect(await m.quickAddSubmit('come to lanbox:27015 at eight'), isTrue);
    expect(fav(), <String>['gamebox:27960', 'lanbox:27015']);
    expect(await m.enterAddress('198.51.100.1 is the one'), isTrue, reason: 'the first address of the text');
    expect(fav(), <String>['gamebox:27960', 'lanbox:27015', '198.51.100.1:27960']);
    m.dispose();
  });

  testWidgets('05 L17d, L18b (reHLSW): the paste field says that it looks for a port, adds what it reads and keeps a text it cannot read', (t) async {
    final net = slowNet();
    final r = Run('reHLSW', net: net);
    await r.open(t);
    await chooseTab(t, 'reHLSW', ServersTab.lists);
    await turn(t);
    String field() => t.widget<EditableText>(find.descendant(of: key('paste-field'), matching: find.byType(EditableText))).controller.text;
    // a host without a port, the answer held back
    net.slow = Completer<void>();
    await type(t, 'paste-field', '198.51.100.1');
    await t.tap(key('paste-add'));
    await turn(t);
    expect(key('paste-looking'), findsOneWidget);
    expect(shownTexts(t).where((s) => s.contains('Looking for the port')), <String>[looking]);
    expect(field(), '198.51.100.1', reason: 'the text stays until it is added');
    net.slow!.complete();
    net.slow = null;
    await turn(t, 100);
    expect(key('paste-looking'), findsNothing);
    expect(entries(r), <String>['198.51.100.1:27960']);
    expect(field(), '');
    // several addresses at once
    await type(t, 'paste-field', '198.51.100.7:27960 198.51.100.8:27961');
    await t.tap(key('paste-add'));
    await turn(t, 100);
    expect(entries(r), <String>['198.51.100.1:27960', '198.51.100.7:27960', '198.51.100.8:27961']);
    expect(field(), '');
    // nothing to read: said in the words for typed text, and the text stays to be corrected
    await type(t, 'paste-field', '!!! ???');
    await t.tap(key('paste-add'));
    await turn(t, 100);
    expect(r.m.note, noAddressTyped);
    expect(field(), '!!! ???');
    expect(t.takeException(), isNull);
    await closeApp(t);
  });

  test('05 L17, L17d: a paste from the clipboard keeps its own sentence; the notes of typed text', () {
    final m = model();
    expect(m.paste('!!! ???'), 'No server addresses in the clipboard');
    expect(pasteNote(0, 0), 'No server addresses in the clipboard');
    expect(pasteNote(0, 0, typed: true), noAddressTyped);
    expect(pasteNote(2, 1, typed: true), pasteNote(2, 1));
    expect(withPort('a.example b.example:1 a.example', 'a.example', 27960), 'a.example:27960 b.example:1 a.example:27960');
    expect(withPort('xa.example a.example.org', 'a.example', 5), 'xa.example a.example.org', reason: 'only where the host stands alone');
  });
}
