// 07 J14c: the keys of Choose a version bring the chosen row into view, however long the list is.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'skins_support.dart';

void main() {
  final rows = <JoinEntry?>[
    for (var i = 0; i < 14; i++) JoinEntry(id: 'e$i', title: 'Quake 3 Arena $i', exe: 'C:/Games/Q3 $i/quake3.exe', gameKey: 'quake3'),
  ];
  for (final skin in everySkin) {
    testWidgets('07 J14c: $skin: arrow down keeps the chosen row in view', (t) async {
      await pumpSkin(t, skin, size: const Size(1300, 1000));
      final ui = AppJoinUi(() => t.element(find.byType(ServerList).first), iconOf: (_) => '');
      final r = ui.choose('Quake 3 Arena', rows);
      await t.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
      }
      await t.pumpAndSettle();
      final row = find.byKey(const ValueKey<String>('choose:e12'));
      expect(row, findsOneWidget, reason: 'the chosen row is built');
      final old = find.byKey(const ValueKey<String>('choose-list'));
      final view = t.getRect(old.evaluate().isNotEmpty ? old : find.descendant(of: find.byKey(const ValueKey<String>('join-dialog:Choose a version')), matching: find.byType(ListView)));
      final at = t.getRect(row);
      expect(at.top >= view.top - 0.5 && at.bottom <= view.bottom + 0.5, isTrue, reason: 'the chosen row $at lies inside the list $view');
      await t.tap(find.byKey(const ValueKey<String>('join-button:Start')));
      await t.pumpAndSettle();
      expect((await r)!.$1.id, 'e12');
      await settle(t);
    });
  }
}
