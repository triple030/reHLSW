// 05 L19a (old app ServerListsWindow): the classic looks have the old app's Lists button on
// Favorites (not on Internet); its window switches, creates, renames, duplicates, deletes (after a question), imports
// and exports named lists, a double click replaces the favorites (saving them first when asked). reHLSW does it in the
// sidebar.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label;
import 'package:rehlsw_core/rehlsw_core.dart' show ListEntry;

import 'skins_support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

Future<void> typeOk(WidgetTester t, String text) async {
  await t.enterText(find.descendant(of: key('dialog-field'), matching: find.byType(EditableText)), text);
  await t.pump();
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pump();
  await t.pump();
}

String said(WidgetTester t) => t.widget<Label>(key('lists:said')).text;

Future<void> doubleTap(WidgetTester t, Finder f) async {
  await t.tap(f);
  await t.pump(const Duration(milliseconds: 50));
  await t.tap(f);
  await t.pump();
  await t.pump();
}

void main() {
  for (final skin in allSkins) {
    testWidgets('$skin: named lists can be switched and made from the Favorites tab', (t) async {
      final (m, _, _) = await pumpSkin(t, skin, size: const Size(1280, 900));
      if (isClassic(skin)) {
        expect(skinButton(skin, 'Lists'), findsNothing, reason: 'Internet keeps Sources');
      }
      await t.tap(skinTab(skin, ServersTab.lists));
      await t.pump();
      if (!isClassic(skin)) {
        // reHLSW: the sidebar lists them, "+ New list" makes one, a click switches; no Lists button
        expect(skinButton(skin, 'Lists'), findsNothing);
        await t.tap(key('list:new'));
        await t.pump();
        expect(m.lists.names.length, 2);
        await t.tap(key('list:${m.lists.names.firstWhere((n) => n != 'Favorites')}'));
        await t.pump();
        expect(m.lists.current, isNot('Favorites'));
        await settle(t);
        return;
      }
      expect(skinButton(skin, 'Sources'), findsNothing, reason: 'Favorites: Lists in the place of Sources');
      await t.tap(skinButton(skin, 'Lists'));
      await t.pump();
      await t.pump();
      expect(key('lists:head'), findsOneWidget);
      expect(key('lists:item:Favorites'), findsOneWidget);
      // the shown list is marked as the old window did, plain
      expect(find.descendant(of: key('lists:item:Favorites'), matching: find.text('Favorites  (favorites)')), findsOneWidget);

      await t.tap(skinButton(skin, 'New...'));
      await t.pump();
      await typeOk(t, 'LAN party');
      expect(m.lists.names, contains('LAN party'));
      expect(said(t), contains('created'));
      // a taken name fails (old app), no "LAN party 2"
      await t.tap(skinButton(skin, 'New...'));
      await t.pump();
      await typeOk(t, 'LAN party');
      expect(m.lists.names.where((n) => n.startsWith('LAN party')), hasLength(1));
      expect(said(t), contains('Could not create'));

      await t.tap(key('lists:item:LAN party'));
      await t.pump();
      await t.tap(skinButton(skin, 'Rename...'));
      await t.pump();
      await typeOk(t, 'LAN 2026');
      expect(m.lists.names, contains('LAN 2026'));

      await t.tap(skinButton(skin, 'Duplicate'));
      await t.pump();
      expect(m.lists.names, contains('LAN 2026 copy'));
      expect(said(t), contains('created with 0 servers'));

      // Use: Favorites shows the chosen list
      await t.tap(key('lists:item:LAN 2026'));
      await t.pump();
      await t.tap(skinButton(skin, 'Use'));
      await t.pump();
      expect(m.lists.current, 'LAN 2026');
      await t.tap(key('lists:item:Favorites'));
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(skinButton(skin, 'Use'));
      await t.pump();
      expect(m.lists.current, 'Favorites');

      // Delete asks; Cancel keeps the list, OK deletes it
      await t.tap(key('lists:item:LAN 2026 copy'));
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(skinButton(skin, 'Delete'));
      await t.pump();
      await t.tap(key('dialog-button:Cancel'));
      await t.pump();
      expect(m.lists.names, contains('LAN 2026 copy'));
      await t.tap(skinButton(skin, 'Delete'));
      await t.pump();
      await t.tap(key('dialog-button:OK'));
      await t.pump();
      expect(m.lists.names, isNot(contains('LAN 2026 copy')));

      // Import and Export ask for a file; without a data folder the line says so
      await t.tap(skinButton(skin, 'Export...'));
      await t.pump();
      await typeOk(t, 'x.txt');
      expect(said(t), 'No folder for files.');
      await t.tap(skinButton(skin, 'Import...'));
      await t.pump();
      expect(key('dialog-field'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      await settle(t);
    });

    if (!isClassic(skin)) {
      continue;
    }
    testWidgets('$skin: a double click replaces the favorites; unsaved favorites ask to be saved first (old Replace)', (t) async {
      final (m, _, _) = await pumpSkin(t, skin, size: const Size(1280, 900));
      ListEntry e(String host) => ListEntry(game: 'Quake 3 Arena', host: host, port: 27960, title: host);
      m.lists.add('Favorites', [e('198.51.100.1')]);
      m.lists.create('Clan');
      m.lists.add('Clan', [e('198.51.100.7'), e('198.51.100.8')]);
      await t.tap(skinTab(skin, ServersTab.lists));
      await t.pump();
      await t.tap(skinButton(skin, 'Lists'));
      await t.pump();
      await t.pump();
      // the shown list: nothing to replace
      await doubleTap(t, key('lists:item:Favorites'));
      expect(said(t), 'These are the favorites already.');
      // favorites held nowhere else: the question; Cancel changes nothing
      await t.pump(const Duration(milliseconds: 600));
      await doubleTap(t, key('lists:item:Clan'));
      expect(key('join-button:Yes'), findsOneWidget);
      await t.tap(key('join-button:Cancel'));
      await t.pump();
      await t.pump();
      expect([for (final x in m.lists.entries('Favorites')) x.host], ['198.51.100.1']);
      // Yes: saved under the given name, then replaced
      await t.pump(const Duration(milliseconds: 600));
      await doubleTap(t, key('lists:item:Clan'));
      await t.tap(key('join-button:Yes'));
      await t.pump();
      await t.pump();
      await typeOk(t, 'Old favorites');
      expect([for (final x in m.lists.entries('Old favorites')) x.host], ['198.51.100.1']);
      expect([for (final x in m.lists.entries('Favorites')) x.host], ['198.51.100.7', '198.51.100.8']);
      expect(m.lists.current, 'Favorites');
      expect(said(t), contains('(2 servers)'));
      await settle(t);
    });
  }
}
