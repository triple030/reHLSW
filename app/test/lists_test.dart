
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

FakeNet listNet() => FakeNet(answers: {
  '198.51.100.10:27960': rec('Frag Fest #1', '198.51.100.10', 27960, players: 0),
  '198.51.100.40:27015': rec('Retro CS Night', '198.51.100.40', 27015, game: 'Counter-Strike 2', players: 10, max: 10),
});

Future<ServersModel> listsTab(WidgetTester tester, {FakeNet? net, plat.MemFs? fs}) async {
  final m = model(net: net ?? listNet(), fs: fs);
  m.setTab(ServersTab.lists);
  await pumpApp(tester, m);
  return m;
}

void main() {
  testWidgets('Lists tab: lists in the sidebar with counts, New list, the paste field adds and asks (L24, L17, D4)', (tester) async {
    final m = await listsTab(tester);
    expect(find.byKey(const ValueKey<String>('list:Favorites')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('list:new')), findsOneWidget);
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey<String>('paste-field')), matching: find.byType(EditableText)),
        'udp://198.51.100.10:27960/, 198.51.100.40:27015; host:99999');
    // Add takes the click once the box holds text (05 L2b: off while it is empty)
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('paste-add')));
    await tester.pump();
    await tester.pump();
    expect(m.lists.entries('Favorites').length, 2);
    expect(m.note, '2 servers added, 0 already there');
    expect(find.text('Frag Fest #1'), findsOneWidget);
    expect(find.text('Retro CS Night'), findsOneWidget);
    // an entry without a game takes the game of its answer
    expect(m.lists.entries('Favorites').map((e) => e.game), containsAll(['Quake 3 Arena', 'Counter-Strike 2']));
    expect(m.countLine.$1, startsWith('2 servers in 2 games   Last updated: '));
    await tester.tap(find.byKey(const ValueKey<String>('list:new')));
    await tester.pump();
    expect(m.lists.names, ['Favorites', 'New list']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Del removes from the list, Ctrl+Z puts it back at its place (L19)', (tester) async {
    final m = await listsTab(tester);
    m.paste('198.51.100.10:27960 198.51.100.40:27015');
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Frag Fest #1'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(m.lists.entries('Favorites').map((e) => e.host), ['198.51.100.40']);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(m.lists.entries('Favorites').map((e) => e.host), ['198.51.100.10', '198.51.100.40']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('list menu: Rename, Duplicate, Delete (L19 D4)', (tester) async {
    final m = await listsTab(tester);
    m.paste('198.51.100.10:27960');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('list:Favorites')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    for (final e in ['Rename...', 'Duplicate', 'Delete', 'Import...', 'Export...']) {
      expect(find.text(e), findsOneWidget, reason: e);
    }
    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();
    expect(m.lists.names, ['Favorites', 'Favorites copy']);
    expect(m.lists.entries('Favorites copy').length, 1);
    await tester.tap(find.byKey(const ValueKey<String>('list:Favorites copy')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename...'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey<String>('dialog-field')), matching: find.byType(EditableText)), 'Clan war');
    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Rename')));
    await tester.pumpAndSettle();
    expect(m.lists.names, ['Clan war', 'Favorites']);
    expect(m.listNames, ['Favorites', 'Clan war']);
    await tester.tap(find.byKey(const ValueKey<String>('list:Clan war')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete the list "Clan war" and all its servers?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
    await tester.pumpAndSettle();
    expect(m.lists.names, ['Clan war', 'Favorites']);
    await tester.tap(find.byKey(const ValueKey<String>('list:Clan war')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
    await tester.pumpAndSettle();
    expect(m.lists.names, ['Favorites']);
    await tester.pumpWidget(const SizedBox());
  });

  test('export and import round trip; a broken file is refused (L20, L21)', () {
    final m = model(net: listNet());
    m.paste('198.51.100.10:27960 198.51.100.40:27015');
    final (txt, _) = m.exportText('Favorites', '.txt');
    expect(txt, '198.51.100.10:27960\n198.51.100.40:27015\n');
    final note = m.importBytes('party.txt', Uint8List.fromList(txt.codeUnits));
    expect(note, '2 servers imported');
    expect(m.lists.current, 'party');
    expect(m.importBytes('x.txt', null), isNot(contains('imported')));
  });

  test('lists and history survive a restart (L27)', () {
    final fs = plat.MemFs();
    final a = model(net: listNet(), fs: fs);
    a.paste('198.51.100.10:27960');
    a.history.record('Quake 3 Arena', '198.51.100.10', 27960, 0, 'Frag Fest #1');
    a.saveHistory();
    final b = model(net: listNet(), fs: fs);
    expect(b.lists.entries('Favorites').single.host, '198.51.100.10');
    expect(b.history.all.single.title, 'Frag Fest #1');
    expect(b.recent.single.$1, 'Frag Fest #1');
  });

  testWidgets('History and Lan show their rows or a clear empty state', (tester) async {
    final m = model(net: listNet());
    m.setTab(ServersTab.history);
    await pumpApp(tester, m);
    expect(find.text('Servers you join show here.'), findsOneWidget);
    m.history.record('Quake 3 Arena', '198.51.100.10', 27960, 0, 'Frag Fest #1');
    m.touched();
    await m.refreshEntries();
    await tester.pump();
    expect(find.text('Frag Fest #1'), findsWidgets);
    // 05 L24: the tab reads LAN, in capitals
    expect(find.text('Lan'), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('tab:LAN')));
    await tester.pump();
    await tester.pump();
    expect(find.text('No servers found on the LAN.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
