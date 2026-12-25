// 05 L19d, 13 S65: a list's name is the user's text: the sidebar and the Add to list menu show it as it is, in every
// language.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  tearDown(() => Lang.use('English', const {}));

  testWidgets('05 L19d: list names are never translated: sidebar and Add to list', (t) async {
    // Hide fake servers on (off by default): the farm of q3Net copies the names of the 20 servers
    final m = model(net: q3Net())..setFilters(fake: true);
    m.createList('Party night');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    Lang.use('Hostile', const {'Party night': 'HIJACK party', 'Favorites': 'HIJACK fav'});
    await pumpApp(t, m);
    await t.pump();
    await t.tap(find.text(m.view[1].rec.name), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.text('Add to list')));
    await t.pumpAndSettle();
    expect(find.text('Party night'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
    expect(find.textContaining('HIJACK'), findsNothing);
    m.setTab(ServersTab.lists);
    await t.pumpAndSettle();
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey<String>('list:Party night')), matching: find.text('Party night')), findsOneWidget);
    expect(find.textContaining('HIJACK'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
