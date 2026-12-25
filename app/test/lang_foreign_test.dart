// 13 S65: only our own UI texts are translated. Server names, maps, modes, versions, addresses,
// player names, list names and game titles are foreign data: never a key of the language table, never replaced, in every
// skin. Proof: a language file that maps them to something else; the table is never even asked for them.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/info_window_2003.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

import 'model_test.dart' show q3, q3Net;
import 'px2003_test.dart' show loadFaces, themed;
import 'support.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFaces();
  });
  tearDown(() {
    Lang.debugAsked = null;
    Lang.use('English', const {});
  });

  // what a hostile or careless language file could hold
  final foreign = <String, String>{
    'Server 2': 'HIJACK name',
    'q3dm6': 'HIJACK map',
    'FFA': 'HIJACK mode',
    '1.32c': 'HIJACK version',
    '198.51.100.3:27960': 'HIJACK address',
    'Ben': 'HIJACK player',
    'Dana': 'HIJACK player 2',
    'Change filters': 'Filter ändern',
  };

  for (final skin in ['', '2003']) {
    testWidgets('${skin.isEmpty ? 'reHLSW' : skin}: list rows and Server info never translate foreign texts', (t) async {
      // Hide fake servers on (off by default): the farm of q3Net copies the names of the 20 servers
      final m = model(net: q3Net())..setFilters(fake: true);
      if (skin.isNotEmpty) {
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
      }
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings)
        ..setInfo(false)
        ..setRcon(false);
      Lang.use('Hostile', foreign);
      final asked = Lang.debugAsked = <String>[];
      await pumpApp(t, m, ui: ui);
      await t.pump();
      // our own texts are asked
      expect(asked, contains('Change filters'));
      final row = m.view[2];
      // 2003 paints its row menu: its Server info body is checked on its own below
      if (skin != '2003') {
      await t.tap(find.byWidgetPredicate((w) => w is ServerName && w.raw == row.rec.name), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.text('Server info...').evaluate().isNotEmpty ? find.text('Server info...') : find.textContaining('Server info').first);
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      }
      final hit = {for (final s in asked) if (foreign.containsKey(s) && s != 'Change filters') s};
      expect(hit, isEmpty, reason: 'foreign texts used as language keys');
      expect(find.textContaining('HIJACK'), findsNothing);
    });
  }

  testWidgets('2003 Server info: values and players are never language keys', (t) async {
    t.view.physicalSize = const Size(468, 543);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Lang.use('Hostile', foreign);
    final asked = Lang.debugAsked = <String>[];
    await t.pumpWidget(
      themed(
        SizedBox(
          width: 468,
          height: 543,
          child: InfoBody2003(
            width: 468,
            height: 543,
            titleBar: 31,
            name: 'Server 2',
            game: 'Quake 3 Arena',
            address: '198.51.100.3:27960',
            map: 'q3dm6',
            players: '5 / 16',
            latency: '45',
            locked: false,
            pings: const <int>[45],
            lines: const <(String, String)>[('Limits', 'FFA'), ('Version', '1.32c')],
            playerRows: const <(String, String, String)>[('Ben', '31', '28'), ('Dana', '27', '35')],
            playersHint: '',
            cvarsOpen: true,
            cvars: const <List<String>>[['g_gametype', 'FFA'], ['mapname', 'q3dm6']],
            cvarsHint: '',
            autoRetry: false,
            onAutoRetry: (_) {},
            onCvars: () {},
            onJoin: () {},
            onRefresh: () {},
            onClose: () {},
            nameRuns: (raw, {keepWhite = false}) => <(String, String?)>[(raw, null)],
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(asked, contains('Players on this server:'));
    final hit = {for (final s in asked) if (foreign.containsKey(s) && s != 'Change filters') s};
    expect(hit, isEmpty, reason: 'foreign texts used as language keys');
  });
}
