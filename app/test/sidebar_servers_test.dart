// 05 L28: the sidebar Servers list. Pinned games first (filled star always shown, own order by drag
// with an insert line and a floating row), then the recent games; hollow star on hover; the star place is kept so names
// never shift; a row never moves under the mouse; empty by default (only the heading); right click: the game menu with
// Pin / Unpin and Remove from list.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

Future<(ServersModel, TestGesture)> open(WidgetTester t, {String pinned = '', String recent = ''}) async {
  final m = model(net: q3Net());
  m.settings
    ..set('games.pinned', pinned)
    ..set('games.recent', recent);
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  await pumpApp(t, m);
  t.view.physicalSize = const Size(1200, 744);
  await t.pump();
  final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(600, 300));
  addTearDown(mouse.removePointer);
  return (m, mouse);
}

void main() {
  testWidgets('empty by default: the heading "Server lists" only; no hint, no More... or Less', (t) async {
    await open(t);
    expect(key('group:Server lists'), findsOneWidget);
    expect(find.text('More...'), findsNothing);
    expect(find.text('Less'), findsNothing);
    expect(find.text('Star a game to pin it here.'), findsNothing);
    expect(key('game:$q3'), findsNothing);
  });

  testWidgets('pinned rows show the filled star; recent rows a hollow star on hover; names start at the same place', (t) async {
    final (m, mouse) = await open(t, pinned: 'quake3', recent: 'xonotic');
    expect(key('star:$q3'), findsOneWidget);
    expect(key('star:Xonotic'), findsNothing);
    final nameQ = t.getRect(find.descendant(of: key('game:$q3'), matching: find.text(q3)));
    final nameX = t.getRect(find.descendant(of: key('game:Xonotic'), matching: find.text('Xonotic')));
    expect(nameQ.left, nameX.left);
    await mouse.moveTo(t.getCenter(key('game:Xonotic')));
    await t.pump();
    expect(key('star:Xonotic'), findsOneWidget);
    // the hover star takes its kept place: the name does not move
    expect(t.getRect(find.descendant(of: key('game:Xonotic'), matching: find.text('Xonotic'))).left, nameX.left);
    await t.tap(key('star:Xonotic'));
    await t.pump();
    expect(m.pinned, [q3, 'Xonotic']);
    expect(m.game, q3);
  });

  testWidgets('unpinning keeps the row under the mouse; the order updates when the mouse leaves', (t) async {
    final (m, mouse) = await open(t, pinned: 'quake3,xonotic', recent: 'counterstrike2');
    final y = t.getTopLeft(key('game:$q3')).dy;
    await mouse.moveTo(t.getCenter(key('game:$q3')));
    await t.pump();
    await t.tap(key('star:$q3'));
    await t.pump();
    expect(m.pinned, ['Xonotic']);
    expect(t.getTopLeft(key('game:$q3')).dy, y);
    await mouse.moveTo(const Offset(700, 400));
    await t.pump();
    // unpinned: top of the recent part, below the pinned Xonotic
    expect(t.getTopLeft(key('game:Xonotic')).dy, y);
    expect(t.getTopLeft(key('game:$q3')).dy, greaterThan(y));
  });

  testWidgets('a clicked row never moves', (t) async {
    final (m, _) = await open(t, pinned: 'quake3', recent: 'xonotic,counterstrike2');
    final y = t.getTopLeft(key('game:Counter-Strike 2')).dy;
    await t.tap(key('game:Counter-Strike 2'));
    await t.pump();
    expect(m.game, 'Counter-Strike 2');
    expect(t.getTopLeft(key('game:Counter-Strike 2')).dy, y);
  });

  testWidgets('dragging a pinned row: insert line and floating row while dragging, the new order after the drop', (t) async {
    final (m, _) = await open(t, pinned: 'quake3,xonotic,counterstrike2');
    final from = t.getCenter(key('game:$q3'));
    final rowH = t.getSize(key('game:$q3')).height;
    final g = await t.startGesture(from);
    await g.moveBy(Offset(0, rowH * 0.6));
    await t.pump();
    await g.moveBy(Offset(0, rowH * 2.0));
    await t.pump();
    expect(key('pin-insert'), findsOneWidget);
    expect(key('pin-float'), findsOneWidget);
    await g.up();
    await t.pump();
    expect(key('pin-insert'), findsNothing);
    expect(m.pinned, ['Xonotic', 'Counter-Strike 2', q3]);
  });

  testWidgets('right click: the game menu with Pin / Unpin and Remove from list; the game picker has no Remove', (t) async {
    final (m, _) = await open(t, pinned: 'quake3', recent: 'xonotic');
    await t.tap(key('game:Xonotic'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(key('game-menu:Pin'), findsOneWidget);
    await t.tap(key('game-menu:Remove from list'));
    await t.pumpAndSettle();
    expect(m.sidebarGames, [q3]);
    await t.tap(key('game:$q3'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(key('game-menu:Unpin'));
    await t.pumpAndSettle();
    expect(m.pinned, isEmpty);
    expect(m.recentGames, [q3]);
    // game picker: right click opens the menu without Remove from list
    await t.tap(key('game-picker'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      key('popup:$q3'),
      120,
      scrollable: find.descendant(of: key('game-picker-popup'), matching: find.byType(Scrollable)).last,
    );
    await t.pumpAndSettle();
    await t.tap(key('popup:$q3'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(key('game-menu:Pin'), findsOneWidget);
    expect(key('game-menu:Remove from list'), findsNothing);
  });

  testWidgets('a pinned game under the open rows of another is dragged from its own place', (t) async {
    final net = FakeNet(
      internet: {
        q3: [
          rec('OSP', '198.51.100.1', 27960).copyWith(folder: 'osp'),
          rec('CPMA', '198.51.100.2', 27960).copyWith(folder: 'cpma'),
        ],
      },
    );
    final m = model(net: net);
    m.settings
      ..set('games.pinned', 'quake3,xonotic,counterstrike2')
      ..set('games.recent', '');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    if (!m.isOpen(q3)) {
      m.toggleOpen(q3);
      await t.pump();
    }
    final top = t.getTopLeft(key('game:$q3')).dy;
    final rowH = t.getSize(key('game:$q3')).height;
    expect(t.getTopLeft(key('game:Xonotic')).dy, greaterThan(top + 2 * rowH), reason: 'the mods stand between them');
    final g = await t.startGesture(t.getCenter(key('game:Xonotic')));
    await g.moveBy(Offset(0, rowH));
    await t.pump();
    await g.moveBy(Offset(0, rowH * 0.25));
    await t.pump();
    expect(t.getTopLeft(key('pin-float')).dy, closeTo(top + rowH * 2.25, 0.6));
    await g.moveBy(Offset(0, rowH * 0.25));
    await t.pump();
    await g.up();
    await t.pump();
    expect(m.pinned, [q3, 'Counter-Strike 2', 'Xonotic']);
  });

  testWidgets('a drag after an unpin under the mouse counts places in the real order', (t) async {
    final (m, mouse) = await open(t, pinned: 'quake3,xonotic,counterstrike2');
    await mouse.moveTo(t.getCenter(key('game:$q3')));
    await t.pump();
    await t.tap(key('star:$q3'));
    await t.pump();
    expect(m.pinned, ['Xonotic', 'Counter-Strike 2']);
    final rowH = t.getSize(key('game:Xonotic')).height;
    final g = await t.startGesture(t.getCenter(key('game:Xonotic')));
    await g.moveBy(Offset(0, rowH * 0.75));
    await t.pump();
    await g.moveBy(Offset(0, rowH * 0.75));
    await t.pump();
    await g.up();
    await t.pump();
    expect(m.pinned, ['Counter-Strike 2', 'Xonotic']);
  });
}
