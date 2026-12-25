// 13 S65: the join dialogs never ask the language table for foreign data (server name, address, program names, versions).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'skins_support.dart';

void main() {
  tearDown(() {
    Lang.debugAsked = null;
    Lang.use('English', const {});
  });
  final foreign = <String>{'Red Rail 24/7', '198.51.100.7:27960', 'Odd Title', '1.32c', r'C:\Games\Q3 A\quake3.exe', 'Q3 A'};
  for (final skin in everySkin) {
    testWidgets('13 S65 ($skin): Server password and Choose a version ask no foreign text', (t) async {
      await pumpSkin(t, skin, size: const Size(1300, 1000));
      final ui = AppJoinUi(() => t.element(find.byType(ServerList).first), iconOf: (_) => '');
      Lang.use('Hostile', {for (final f in foreign) f: 'HIJACK'});
      final asked = Lang.debugAsked = <String>[];
      final p = ui.password(const JoinRow(host: '198.51.100.7', port: 27960, game: 'Odd Title', title: 'Red Rail 24/7', locked: true), saveTicked: false);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
      await t.pumpAndSettle();
      await p;
      final c = ui.choose('Odd Title', <JoinEntry?>[
        const JoinEntry(id: 'a', title: 'Odd Title', exe: r'C:\Games\Q3 A\quake3.exe', gameKey: 'quake3', note: '1.32c'),
        const JoinEntry(id: 'b', title: 'Odd Title', exe: r'C:\Games\Q3 B\quake3.exe', gameKey: 'quake3', note: '1.32c'),
      ]);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
      await t.pumpAndSettle();
      await c;
      expect({for (final s in asked) if (foreign.contains(s)) s}, isEmpty, reason: 'asked the language table for foreign data');
      await settle(t);
    });
  }
}
