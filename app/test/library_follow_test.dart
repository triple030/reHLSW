// 05 L29b: the Servers window follows the library at once in every look: the game icons of the server rows take a
// picture the library got later (08 G19, G19c) without another click or scan.

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'journey_support_b.dart';
import 'skins_support.dart';
import 'support.dart';

void main() {
  const q3 = 'Quake 3 Arena';
  for (final skin in everySkin) {
    testWidgets('05 L29b (J-75) $skin: a server row shows the picture an installed game got later (Change icon, a program icon)', (t) async {
      final row = rec('Arena one', '203.0.113.9', 27960);
      final net = FakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[row]}, answers: <String, ServerRecord>{'203.0.113.9:27960': row});
      final e = entry('q3-1', 'quake3', q3, exe: '/games/q3/quake3.exe', version: '1.32c');
      final s = await pumpShell(t, skin, entries: <LibraryEntry>[e], net: net, game: q3);
      putExe(s.w, '/games/q3/quake3.exe');
      await t.pump(const Duration(seconds: 2));
      Finder picture() => find.descendant(of: find.byType(ServerList), matching: find.byWidgetPredicate((w) => w is GameIcon && w.name == 'file:/user/icons/q3-1'));
      expect(s.m.view, isNotEmpty, reason: '$skin: the list shows the server');
      expect(picture(), findsNothing);
      // Game Options OK with a new picture: the entry has it and the library says so
      e.iconFile = '/user/icons/q3-1-32.png';
      s.w.lib.touched();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(picture(), findsWidgets, reason: '$skin: the rows keep the old picture until something else redraws');
      await endShell(t);
    });
  }
}
