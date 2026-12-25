// Journeys, charter 1: the first start on an empty profile, with the start notices on as in a real
// run (no check run switches): nothing asks, the window names the next step, a game picked the look's own way lists
// its servers, and the second start is where the first ended.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show ModalKeys;

import 'journey_state_test.dart' show bigNet, key;
import 'journey_support_a.dart';
import 'model_test.dart' show q3;
import 'skins_support.dart';

/// The hint in the empty list (05 L24), as the list draws it in every look.
String hintOf(WidgetTester t) => t.widget<ServerList>(find.byType(ServerList)).empty ?? '';

void main() {
  testWidgets('journeys A: the pictures of every look load first', warmLooks);

  for (final look in journeyLooks) {
    testWidgets('13 S70a, 05 L24, L27 ($look): the first start asks nothing and names the next step; a game picked there lists its servers; the second start shows them again', (t) async {
      final p = Profile();
      final net = bigNet();
      var (m, ui) = p.start(net: net);
      expect(p.fs.read('/user/settings.json', max: 1 << 20), isNull, reason: 'an empty profile');
      if (look != 'reHLSW') {
        // the look comes from an earlier choice in Settings; everything else is new
        setLook(ui, look);
      }
      await pumpMain(t, m, ui, startNotices: true);
      await turn(t);
      await t.pump(const Duration(seconds: 6));
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey<String>('welcome:step1')), findsNothing);
      expect(find.byKey(const ValueKey<String>('welcome:card')), findsNothing);
      expect(find.byType(ModalKeys), findsNothing, reason: 'nothing asks on the first start');
      expect((m.tab, m.game, m.scanning), (ServersTab.internet, '', false), reason: 'no game chosen, nothing asked on the network');
      expect(net.scans, 0, reason: 'no packet before the user chose a game');

      // the next step, named where it is
      final hint = hintOf(t);
      expect(hint, startsWith('Choose a game in the '));
      if (hint.contains('sidebar')) {
        expect(key('game-picker'), findsOneWidget, reason: hint);
        await t.tap(key('game-picker'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(key('game-picker-popup'), findsOneWidget);
        await t.enterText(find.descendant(of: key('game-picker:filter'), matching: find.byType(EditableText)), 'Quake 3 Ar');
        await t.pump();
        await t.tap(find.descendant(of: key('game-picker-popup'), matching: find.text(q3)).first);
      } else {
        expect(hint, contains(isRetro(look) ? 'Game box above' : 'filter below'));
        if (!isRetro(look)) {
          await openFilters(t, look, ui);
          await t.pump(const Duration(milliseconds: 300));
        }
        expect(key('filter:game'), findsOneWidget, reason: hint);
        expect(t.widget<ChoiceBox>(key('filter:game')).value, m.boxGame, reason: 'the Game box reads All games');
        await chooseIn(t, 'filter:game', q3);
      }
      await turn(t);
      expect(m.game, q3);
      expect(net.scans, 1, reason: 'the choice lists the servers at once');
      expect(m.view.length, 120);
      expect(find.byType(ModalKeys), findsNothing);
      p.exit(m);
      await closeApp(t);

      // the second start: the same look, tab and game, the list from the cache, nothing asked
      final net2 = bigNet();
      (m, ui) = p.start(net: net2);
      expect(lookOf(ui), look);
      await pumpMain(t, m, ui, startNotices: true);
      await turn(t);
      await t.pump(const Duration(seconds: 6));
      expect((m.tab, m.game), (ServersTab.internet, q3));
      expect(m.view.length, 120, reason: 'the list of the last run shows at once (05 L27)');
      expect(net2.scans, 0, reason: 'no scan at the start while the cache is fresh');
      expect(find.byType(ModalKeys), findsNothing);
      expect(p.errors, isEmpty);
      await closeApp(t);
    });
  }
}
