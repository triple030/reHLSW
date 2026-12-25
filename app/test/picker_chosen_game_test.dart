// Sidebar game picker shows a static "Choose game" label and never leaks raw mod separators.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

final RegExp _controlChars = RegExp(r'[\x00-\x1f\x7f]');

Iterable<String> _textsUnder(WidgetTester t, Finder root) {
  final out = <String>[];
  for (final w in t.widgetList<Text>(find.descendant(of: root, matching: find.byType(Text)))) {
    if (w.data != null) {
      out.add(w.data!);
    } else if (w.textSpan != null) {
      out.add(w.textSpan!.toPlainText());
    }
  }
  return out;
}

void main() {
  testWidgets('sidebar picker always reads Choose game even when a game is removed from the sidebar', (t) async {
    final m = model(net: q3Net());
    m.settings
      ..set('games.pinned', '')
      ..set('games.recent', 'quake3');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();
    expect(key('game:$q3'), findsOneWidget);
    expect(find.descendant(of: key('game-picker'), matching: find.text('Choose game')), findsOneWidget);
    expect(find.descendant(of: key('game-picker'), matching: find.text(q3)), findsNothing);
    m.removeFromSidebar(q3);
    await t.pump();
    expect(m.game, q3);
    expect(key('game:$q3'), findsNothing);
    expect(find.descendant(of: key('game-picker'), matching: find.text('Choose game')), findsOneWidget);
    expect(find.descendant(of: key('game-picker'), matching: find.text(q3)), findsNothing);
  });

  testWidgets('selecting a GoldSrc mod (Half-Life (Xash3D) + valve) keeps Choose game and never leaks control chars', (t) async {
    const xash = 'Half-Life (Xash3D)';
    const sep = ServersModel.modSep;
    final rows = <ServerRecord>[
      rec('Xash Valve 1', '198.51.100.10', 27015, game: xash).copyWith(folder: 'valve'),
      rec('Xash Valve 2', '198.51.100.11', 27015, game: xash).copyWith(folder: 'valve'),
      rec('Xash CS', '198.51.100.12', 27015, game: xash).copyWith(folder: 'cstrike'),
    ];
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{xash: rows}))..setTab(ServersTab.internet);
    m.settings
      ..set('games.pinned', 'halflife_xash3d')
      ..set('games.recent', '');
    m.chooseGame(xash);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();

    // Tap the game row so mods auto-expand, then select the valve mod row.
    await t.tap(key('game:$xash'));
    await t.pump();
    final valve = key('game:$xash${sep}valve');
    expect(valve, findsOneWidget);
    await t.tap(valve);
    await t.pump();

    expect(m.game, '$xash${sep}valve');
    expect(find.descendant(of: key('game-picker'), matching: find.text('Choose game')), findsOneWidget);
    for (final text in _textsUnder(t, key('game-picker'))) {
      expect(_controlChars.hasMatch(text), isFalse, reason: 'unexpected control char in picker: $text');
      expect(text, isNot(contains(xash)));
      expect(text, isNot(contains('valve')));
    }

    // Popup menu still opens, has no control chars, and switches games cleanly.
    await t.tap(key('game-picker'));
    await t.pump();
    expect(key('game-picker-popup'), findsOneWidget);
    for (final text in _textsUnder(t, key('game-picker-popup'))) {
      expect(_controlChars.hasMatch(text), isFalse, reason: 'unexpected control char in popup: $text');
    }
    await t.enterText(key('game-picker:filter'), 'Xonotic');
    await t.pump();
    await t.tap(key('popup:Xonotic'));
    await t.pump();
    expect(m.game, 'Xonotic');
    expect(find.descendant(of: key('game-picker'), matching: find.text('Choose game')), findsOneWidget);
  });
}
