// 13 S100u: under Retro Bright, Retro Dark and the Windows themes, toggle tools (Rcon, Preview, Games) show their active state.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/retro_servers.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

import 'servers_game_menu_test.dart' show q3Library;
import 'skins_support.dart';

Finder _tool(String id) => find.byKey(ValueKey<String>('win-tool:$id'));

void main() {
  for (final theme in <String>['Retro Bright', 'Retro Dark']) {
    testWidgets('13 S100u $theme: Rcon, Preview and Games forward toggle and active state', (t) async {
      await pumpSkin(t, theme, library: q3Library(), setUp: (ui) => ui.setRcon(true));
      for (final id in <String>['rcon', 'info', 'games']) {
        expect(_tool(id), findsOneWidget);
      }
      Iterable<SkinButton> buttons(String id) => t.widgetList<SkinButton>(find.descendant(of: _tool(id), matching: find.byType(SkinButton)));
      final ui = t.widget<RetroServersView>(find.byType(RetroServersView)).ui;
      expect(ui.rcon, isTrue);
      expect(buttons('rcon'), isNotEmpty);
      for (final b in buttons('rcon')) {
        expect(b.on, isTrue, reason: 'Rcon band open');
        expect(b.toggle, isTrue);
      }
      ui.setInfo(true);
      await t.pump();
      for (final b in buttons('info')) {
        expect(b.on, isTrue, reason: 'Preview band open');
        expect(b.toggle, isTrue);
      }
      await t.tap(_tool('games'));
      await t.pump(const Duration(milliseconds: 300));
      expect(t.widget<RetroServersView>(find.byType(RetroServersView)).gamesOn, isTrue);
      for (final b in buttons('games')) {
        expect(b.on, isTrue, reason: 'Games window open');
        expect(b.toggle, isTrue);
      }
      ui.setRcon(false);
      await t.pump();
      for (final b in buttons('rcon')) {
        expect(b.on, isFalse, reason: 'Rcon band closed');
      }
      await settle(t);
    });
  }
}
