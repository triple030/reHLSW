// 05 L24c (old app SteamKeyHintWindow): once after a Steam scan without a key and without the reHLSW lists.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/games/games_window.dart' show openMasterServers;
import 'package:rehlsw_core/rehlsw_core.dart' show SourceSeen;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const aoc = 'Age of Chivalry';

FakeNet steamNet() => FakeNet(internet: {
  aoc: [for (var i = 0; i < 3; i++) rec('AoC $i', '198.51.100.${i + 1}', 27015, game: aoc)],
});

ServersModel steamModel({bool key = false, bool feed = false, FakeNet? net}) {
  final s = plat.Settings()
    ..set('ui.density', 'compact')
    ..set('masters.feedUrl', feed ? '' : 'off')
    ..setBool('srv.hideDead', false);
  final m = model(net: net ?? steamNet(), settings: s);
  m.hasSteamKey = () => key;
  m.hasFeedUrl = () => feed;
  return m;
}

void main() {
  test('the hint comes once after the first Steam scan; a key, the reHLSW lists or a non Steam game: none', () async {
    final m = steamModel();
    m.chooseGame(aoc);
    await pumpEventQueue();
    expect(m.steamKeyHint, ('ageofchivalry', 3));
    expect(m.settings.get('hint.steamKey'), '1');
    m.steamKeyHint = null;
    await m.refreshAll();
    expect(m.steamKeyHint, isNull, reason: 'once');
    m.dispose();

    final withKey = steamModel(key: true);
    withKey.chooseGame(aoc);
    await pumpEventQueue();
    expect(withKey.steamKeyHint, isNull);
    expect(withKey.settings.get('hint.steamKey'), '');
    withKey.dispose();

    final withFeed = steamModel(
      net: steamNet()..sources = const [SourceSeen('Steam', 3, 'direct')],
    )..hasFeedUrl = () => true;
    withFeed.chooseGame(aoc);
    await pumpEventQueue();
    expect(withFeed.steamKeyHint, isNull, reason: 'working static feed suppresses Steam key hint');
    expect(withFeed.settings.get('hint.steamKey'), '');
    withFeed.dispose();
    final q3 = steamModel(net: FakeNet(internet: {'Quake 3 Arena': [rec('Q', '198.51.100.9', 27960)]}));
    q3.chooseGame('Quake 3 Arena');
    await pumpEventQueue();
    expect(q3.steamKeyHint, isNull);
    q3.dispose();
  });

  test('steamKeyHint does not trigger or persist hint.steamKey during feed outage or 0-row offline scan', () async {
    // Built-in feed enabled, but outage returns 0 rows and no Steam source count.
    final outage = steamModel(net: FakeNet(internet: const {}))..hasFeedUrl = () => true;
    outage.chooseGame(aoc);
    await pumpEventQueue();
    expect(outage.steamKeyHint, isNull);
    expect(outage.settings.get('hint.steamKey'), '');
    outage.dispose();

    // Built-in feed enabled, outage falls back to community rows.
    final feedDownCommUp = steamModel(net: steamNet())..hasFeedUrl = () => true;
    feedDownCommUp.chooseGame(aoc);
    await pumpEventQueue();
    expect(feedDownCommUp.steamKeyHint, isNull);
    expect(feedDownCommUp.settings.get('hint.steamKey'), '');
    feedDownCommUp.dispose();

    // Built-in feed disabled, completely offline (0 rows): do not permanently consume hint.steamKey.
    final offline = steamModel(net: FakeNet(internet: const {}))..hasFeedUrl = () => false;
    offline.chooseGame(aoc);
    await pumpEventQueue();
    expect(offline.steamKeyHint, isNull);
    expect(offline.settings.get('hint.steamKey'), '');
    offline.dispose();
  });

  for (final skin in <String?>[null, '2003']) {
    testWidgets('the window: Set up key opens Settings, Master Servers, at the game (${skin ?? 'reHLSW'})', (t) async {
      final m = steamModel();
      if (skin != null) {
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
      }
      final opened = <String>[];
      final before = openMasterServers;
      openMasterServers = opened.add;
      addTearDown(() => openMasterServers = before);
      await pumpApp(t, m, ui: UiSettings(m.settings), startNotices: true, size: const Size(1300, 900));
      m.chooseGame(aoc);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('steam-key-hint')), findsOneWidget);
      if (skin == null) {
        expect(find.text('Find all Steam servers'), findsOneWidget);
        expect(find.textContaining('3 servers found using community master servers.'), findsOneWidget);
      }
      await t.tap(find.byKey(const ValueKey<String>('join-button:Set up key')));
      await t.pumpAndSettle();
      expect(opened, ['ageofchivalry']);
      expect(find.byKey(const ValueKey<String>('steam-key-hint')), findsNothing);
    });
  }

  testWidgets('05 L24cc the count reads as every count: one server in the singular, thousands with a comma', (t) async {
    for (final (n, text) in <(int, String)>[(1, '1 server found using community master servers.'), (1800, '1,800 servers found using community master servers.')]) {
      final m = steamModel(
        net: FakeNet(internet: {
          aoc: [for (var i = 0; i < n; i++) rec('AoC $i', '198.51.${i ~/ 250}.${i % 250 + 1}', 27015, game: aoc)],
        }),
      );
      await pumpApp(t, m, ui: UiSettings(m.settings), startNotices: true, size: const Size(1300, 900));
      m.chooseGame(aoc);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      expect(find.textContaining(text), findsOneWidget, reason: text);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('check runs never show it', (t) async {
    final m = steamModel();
    await pumpApp(t, m, size: const Size(1300, 900));
    m.chooseGame(aoc);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('steam-key-hint')), findsNothing);
  });
}
