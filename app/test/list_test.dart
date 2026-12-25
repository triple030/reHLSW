import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/paint.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Future<ServersModel> listed(WidgetTester tester, {UiSettings? ui}) async {
  // Hide fake servers on (off by default): the 20 servers of q3Net without its farm of 62, which copies their names
  final m = model(net: q3Net())..setFilters(fake: true);
  m.chooseGame(q3);
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await pumpApp(tester, m, ui: ui ?? (UiSettings(m.settings)..setInfo(false)));
  return m;
}

Finder row(String name) => find.ancestor(of: find.text(name), matching: find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('row:'))).first;

void main() {
  testWidgets('an empty server keeps the normal colour, only its players text is dim; a silent one is dim as a whole row (L1, owner 2026-11-27)', (tester) async {
    // Hide fake servers on (off by default): the farm of q3Net copies the names of the 20 servers
    final m = model(net: q3Net())..setFilters(fake: true);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final empty = m.view.firstWhere((r) => r.rec.name == 'Server 0');
    final silent = m.view.firstWhere((r) => r.rec.name == 'Server 1');
    silent.rec = silent.rec.copyWith(map: 'silentmap');
    silent.silent();
    await pumpApp(tester, m);
    final c = RehlswTheme.of(tester.element(find.byType(ServerList)));
    Color name(String n) => tester.widget<ServerName>(find.byWidgetPredicate((w) => w is ServerName && w.raw == n)).color;
    Color label(String s) => tester.widget<Label>(find.byWidgetPredicate((w) => w is Label && w.text == s).first).color;
    expect(empty.total, 0);
    expect(name('Server 0'), c.text);
    expect(label('0 / 16'), c.textMuted);
    expect(name('Server 1'), c.textMuted);
    expect(label('silentmap'), c.textMuted);
    expect(name('Server 2'), c.text);
    expect(label('2 / 16'), c.text);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('header click sorts, a second click reverses (L15)', (tester) async {
    final m = await listed(tester);
    await tester.tap(find.byKey(const ValueKey<String>('header:Players')));
    await tester.pump();
    expect((m.sortColumn, m.sortAsc), ('players', true));
    expect(m.view.first.rec.players, 0);
    await tester.tap(find.byKey(const ValueKey<String>('header:Players')));
    await tester.pump();
    expect(m.sortAsc, isFalse);
    expect(m.view.first.rec.players, 4);
    expect(m.settings.get('srv.sort'), 'players|0');
  });

  testWidgets('a dragged column edge is kept in srv.cols and used again (L25)', (tester) async {
    final m = await listed(tester);
    final edge = tester.getCenter(find.byKey(const ValueKey<String>('resize:Map')));
    await tester.dragFrom(edge, const Offset(40, 0));
    await tester.pump();
    final w = UiSettings(m.settings).columnWidths['Map'];
    expect(w, 144);
    expect(m.settings.get('srv.cols'), contains('Map'));
  });

  testWidgets('click selects, arrows move, Enter connects, Ctrl+C copies the address', (tester) async {
    final m = await listed(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await tester.tap(find.text('Server 0'));
    await tester.pump();
    expect(m.selected!.rec.name, 'Server 0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(m.selected!.rec.name, m.view[1].rec.name);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(copied, m.selected!.address);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Game required')), findsOneWidget);
    // the quick query's 1.5 s timeout of the join flow runs out
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('several rows: Shift+click a range, Ctrl+click toggles, Shift+arrows extend, Ctrl+A all; the row menu acts on them (L31)', (tester) async {
    final m = await listed(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    List<String> names() => [for (final r in m.selection) r.rec.name];
    final v = [for (final r in m.view) r.rec.name];
    await tester.tap(find.text(v[1]));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.text(v[3]));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(names(), [v[1], v[2], v[3]]);
    expect(m.selected!.rec.name, v[3]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text(v[2]));
    await tester.tap(find.text(v[5]));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(names(), [v[1], v[3], v[5]]);
    expect(m.selected!.rec.name, v[5]);
    // Shift+arrows: from the anchor (the last Ctrl+click) on
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(names(), [v[5], v[6], v[7]]);
    // Ctrl+C copies every selected address, one a line
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(copied, [for (final r in m.selection) r.address].join('\r\n'));
    // the row menu inside the selection: its entries name the count; Add to list adds them all
    await tester.tap(find.text(v[6]), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Copy 3 IP addresses to clipboard'), findsOneWidget);
    expect(find.text('Ignore 3 servers'), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Add to list')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(m.lists.entries('Favorites').length, 3);
    // Ctrl+A: every row shown
    await tester.tap(find.text(v[2]));
    await tester.pump(const Duration(seconds: 1));
    expect(names(), [v[2]]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(m.selection.length, m.view.length);
    expect(m.selected!.rec.name, v[2]);
    // a plain click selects one row again
    await tester.tap(find.text(v[4]));
    await tester.pump();
    expect(names(), [v[4]]);
    // a right click outside the selection selects that row alone
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text(v[6]));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(names(), [v[4], v[6]]);
    await tester.tap(find.text(v[0]), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(names(), [v[0]]);
    expect(find.text('Copy IP address'), findsOneWidget);
  });

  testWidgets('row menu: entries of the design, Add to list puts the server into a list (L19)', (tester) async {
    final m = await listed(tester);
    await tester.tap(find.text('Server 3'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    for (final e in ['Connect', 'Connect using other client...', 'Server info...', 'Game options...', 'Add to list', 'Copy IP address', 'Copy server link', 'Ignore server']) {
      // Connect is also the tool bar's button (design rules T3: one name)
      expect(find.text(e), e == 'Connect' ? findsNWidgets(2) : findsOneWidget, reason: e);
    }
    for (final gone in ['Copy connect command', 'Copy server summary', 'Ignored servers...', 'Refresh server']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Add to list')));
    await tester.pumpAndSettle();
    expect(find.text('New list...'), findsOneWidget);
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(m.lists.entries('Favorites').map((e) => e.host), ['198.51.100.4']);
    expect(find.text('Add to list'), findsNothing);
  });

  testWidgets('the Players header explains the bar after a rest (design players-tooltip)', (tester) async {
    await listed(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey<String>('header:Players'))));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text(playersTip), findsOneWidget);
  });

  testWidgets('filter band: typing a name and choosing a latency narrow the list; Reset clears', (tester) async {
    final m = await listed(tester);
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey<String>('filter:name')), matching: find.byType(EditableText)), 'server 1');
    await tester.pump();
    expect(m.view.length, 11);
    await tester.tap(find.byKey(const ValueKey<String>('filter:latency')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('< 100').last);
    await tester.pumpAndSettle();
    expect(m.fLatency, 100);
    expect(m.view.map((r) => r.rec.name), ['Server 1', 'Server 10', 'Server 11']);
    await tester.tap(find.byKey(const ValueKey<String>('check:Server not full')));
    await tester.pump();
    expect(m.fNotFull, isTrue);
    // in the wide test font the second column of boxes stands under the first (05 L2, 13 S34): the band scrolls to Reset
    await tester.ensureVisible(find.byKey(const ValueKey<String>('filter:reset')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('filter:reset')));
    await tester.pump();
    // Reset puts every box back to off, Hide fake servers too: the farm of 62 shows beside the 20 servers
    expect((m.fName, m.fLatency, m.fNotFull, m.hideFake, m.view.length), ('', 0, false, false, 82));
  });

  testWidgets('game picker (sidebar): pinned first with a star, then every other game; typing filters; a pick enters the recent part (L28)', (tester) async {
    final m = model(net: q3Net());
    m
      ..togglePin(q3)
      ..togglePin('Counter-Strike 2');
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(tester, m);
    // the footer row has no game popup; the picker sits under the Server lists heading
    expect(find.byKey(const ValueKey<String>('game-picker')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('game-picker')));
    await tester.pumpAndSettle();
    final popup = find.byKey(const ValueKey<String>('popup:$q3'));
    expect(popup, findsOneWidget);
    expect(find.descendant(of: popup, matching: find.byWidgetPredicate((w) => w is SkinIcon && w.icon == RehlswIcon.star)), findsOneWidget);
    // pinned on top in their order, each game once
    final firstOther = m.pickerSections('')[1].$2.first;
    double y(String g) => tester.getTopLeft(find.byKey(ValueKey<String>('popup:$g'))).dy;
    expect(y(q3), lessThan(y('Counter-Strike 2')));
    expect(y('Counter-Strike 2'), lessThan(y(firstOther)));
    expect(find.byKey(ValueKey<String>('popup:$firstOther')), findsOneWidget);
    expect(find.descendant(of: find.byKey(ValueKey<String>('popup:$firstOther')), matching: find.byWidgetPredicate((w) => w is SkinIcon && w.icon == RehlswIcon.star)), findsNothing);
    expect(find.text('More...'), findsNothing);
    // the popup is taller than the window: it scrolls in its lane (05 L34)
    expect(find.descendant(of: find.byType(ListView).last, matching: find.byKey(ValueKey<String>('popup:$firstOther'))), findsOneWidget);
    // labelled parts, the magnifier in the filter field
    expect(find.byKey(const ValueKey<String>('popup-heading:Pinned')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('popup-heading:All games')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('game-picker:search')), findsOneWidget);
    // typing narrows the list: one flat list, no headings
    await tester.enterText(find.byKey(const ValueKey<String>('game-picker:filter')), 'xono');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('popup-heading:Pinned')), findsNothing);
    expect(find.byKey(const ValueKey<String>('popup:Counter-Strike 2')), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('popup:Xonotic')));
    await tester.pumpAndSettle();
    expect(m.game, 'Xonotic');
    expect(m.recentGames.first, 'Xonotic');
  });
}
