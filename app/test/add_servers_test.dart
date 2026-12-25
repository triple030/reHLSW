// 05 L17b (old app AddServerWindow): Add a server with Game (used to join) and the port search of L18.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/classic/old_parts.dart' show OldLines;
import 'package:rehlsw/ui/servers/lists_parts.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  test('addServers: the chosen game on the new entries, hosts without a port asked, the note', () async {
    final net = FakeNet(answers: {'198.51.100.50:27960': rec('Q3', '198.51.100.50', 27960)});
    final m = model(net: net);
    final note = await m.addServers('Favorites', '198.51.100.10:27960 198.51.100.50', game: q3);
    final l = m.lists.entries('Favorites');
    expect([for (final e in l) '${e.host}:${e.port}'], ['198.51.100.10:27960', '198.51.100.50:27960']);
    expect(l.every((e) => e.game == q3), isTrue);
    expect(note, '2 servers added, 0 already there');
    expect(await m.addServers('Favorites', '198.51.100.10:27960'), 'These servers are already in the favorites');
    m.dispose();
  });

  for (final skin in <String?>[null, '2003']) {
    testWidgets('the dialog has Game (used to join) (${skin ?? 'reHLSW'})', (t) async {
      final m = model(net: q3Net());
      if (skin != null) {
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
      }
      m.installedGames = () => {q3};
      await pumpApp(t, m, size: const Size(1300, 900));
      m.setTab(ServersTab.lists);
      await t.pump();
      showAddServerFor(t, m);
      await t.pumpAndSettle();
      // a text in reHLSW, the old dialog line (pixels) in the Original looks (13 S98g)
      expect(find.byWidgetPredicate((w) => (w is Text && w.data == 'Game (used to join):') || (w is OldLines && w.text == 'Game (used to join):')), findsOneWidget);
      expect(key('add:game'), findsOneWidget);
      expect(find.text('(not set - join manually)'), findsOneWidget);
    });
  }
}

/// Opens Add a server as the window's button does.
void showAddServerFor(WidgetTester t, ServersModel m) => showAddServer(t.element(find.byKey(const ValueKey<String>('header:servers'))), m);
