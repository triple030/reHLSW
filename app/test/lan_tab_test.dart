import 'dart:async';

// The Lan tab searches every game; "All games" on the left shows them all, a game only filters the rows,
// the pills count LAN servers (not the Internet list).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/servers/sidebar.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('All games only on Lan, with the LAN count; a click clears the game', (t) async {
    final net = FakeNet(
      lan: [rec('LAN party q3', '192.168.1.20', 27960), rec('LAN q3 two', '192.168.1.21', 27960)],
      answers: {
        '192.168.1.20:27960': rec('LAN party q3', '192.168.1.20', 27960, ping: 2),
        '192.168.1.21:27960': rec('LAN q3 two', '192.168.1.21', 27960, ping: 3),
      },
    );
    final m = model(net: net);
    await pumpApp(t, m);
    expect(key('game:all'), findsNothing, reason: 'not on Internet');

    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(key('game:all'), findsOneWidget);
    expect(find.descendant(of: key('game:all'), matching: find.text('2')), findsWidgets);

    m.chooseGame('Unreal Tournament');
    await t.pump();
    expect(m.view, isEmpty);
    await t.tap(key('game:all'));
    await t.pump();
    expect(m.game, '');
    expect(m.view.length, 2);
  });

  test('rows come through found as they answer, even when the end result is empty', () async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)])..lanEndEmpty = true;
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.view.map((r) => r.rec.name), ['LAN party q3']);
  });

  testWidgets('a start on Lan searches at once on All games; "..." stands under the last row while it searches', (t) async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)]);
    final m = model(net: net);
    m.settings
      ..set('srv.tab', '${ServersTab.lan.id}')
      ..set('srv.game.${ServersTab.lan.id}', 'Quake 3 Arena');
    final m2 = model(net: net, settings: m.settings);
    await pumpApp(t, m2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(m2.tab, ServersTab.lan);
    expect(net.lanSearches, 1, reason: 'searched at the start');
    expect(m2.game, '', reason: 'All games');
    expect(find.byKey(const ValueKey<String>('rows:busy')), findsNothing);
    m2.lan.scanning = true;
    m2.touched();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('rows:busy')), findsOneWidget);
  });

  testWidgets('the busy dots start where the server names of the rows start', (t) async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960, password: true)]);
    final m = model(net: net);
    await pumpApp(t, m);
    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    m.lan.scanning = true;
    m.touched();
    await t.pump();
    final busy = find.descendant(of: key('rows:busy'), matching: find.byType(BusyText));
    final name = find.descendant(of: key('row:${m.lan.rows.first.key}'), matching: find.byType(ServerName));
    expect(busy, findsOneWidget);
    expect(name, findsOneWidget);
    expect(t.getTopLeft(busy).dx, t.getTopLeft(name).dx);
  });

  testWidgets('on Lan the sidebar lists All games and only the games found, with their LAN counts', (t) async {
    final net = FakeNet(
      lan: [
        rec('LAN party q3', '192.168.1.20', 27960),
        rec('LAN q3 two', '192.168.1.21', 27960),
        rec('LAN ut', '192.168.1.22', 7778, game: 'Unreal Tournament'),
      ],
    );
    final m = model(net: net);
    m.settings
      ..set('games.pinned', catalog.byName('Unreal Tournament 2004')!.key)
      ..set('games.recent', catalog.byName('Half-Life (Steam)')!.key);
    await pumpApp(t, m);
    expect(key('game:Unreal Tournament 2004'), findsOneWidget, reason: 'Internet keeps the pinned games');
    expect(find.byType(GamePicker), findsOneWidget);

    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(key('game:Unreal Tournament 2004'), findsNothing, reason: 'no pinned game on Lan');
    expect(key('game:Half-Life (Steam)'), findsNothing, reason: 'no recent game on Lan');
    expect(find.byType(GamePicker), findsNothing);
    expect(find.descendant(of: key('game:all'), matching: find.text('3')), findsWidgets);
    expect(find.descendant(of: key('game:Quake 3 Arena'), matching: find.text('2')), findsWidgets);
    expect(find.descendant(of: key('game:Unreal Tournament'), matching: find.text('1')), findsWidgets);
    expect(m.lanGames, ['Quake 3 Arena', 'Unreal Tournament']);

    // ignored servers do not count
    m.ignore([m.lan.rows.firstWhere((r) => r.rec.name == 'LAN ut')]);
    await t.pump();
    expect(m.lanGames, ['Quake 3 Arena']);
    expect(find.descendant(of: key('game:all'), matching: find.text('2')), findsWidgets);

    m.setTab(ServersTab.internet);
    await t.pump();
    expect(key('game:Unreal Tournament 2004'), findsOneWidget, reason: 'other tabs unchanged');
  });

  test('every search step reads "Scanning LAN network"', () async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)]);
    final m = model(net: net);
    final seen = <String>{};
    m.addListener(() {
      if (m.lan.scanning) seen.add(m.lan.status);
    });
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(seen, {'Scanning LAN network'});
  });

  test('Refresh all purges old LAN rows immediately, removes gone servers, and falls back to All games when chosen game has none', () async {
    final net = FakeNet(
      lan: [
        rec('LAN party q3', '192.168.1.20', 27960),
        rec('LAN ut', '192.168.1.22', 7778, game: 'Unreal Tournament'),
      ],
    );
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.rows.length, 2);
    m.chooseGame('Unreal Tournament');
    net.lan = [rec('LAN party q3', '192.168.1.20', 27960)];
    net.lanHold = Completer<void>();
    net.probed.clear();
    final run = m.refreshAll();
    expect(m.lan.scanning, isTrue);
    expect(m.lan.rows, isEmpty, reason: 'Refresh all purges previous LAN rows immediately');
    net.lanHold!.complete();
    await run;
    expect(net.probed, isNot(contains('192.168.1.22:7778')), reason: 'purged old rows are not re-probed after refreshAll');
    expect(m.lan.rows.map((r) => r.rec.name), ['LAN party q3']);
    expect(m.lanGames, ['Quake 3 Arena']);
    expect(m.game, '');
  });

  // 05 L24: a UT99 server stays in the LAN list after one lost answer during a non-purge tab-switch search.
  test('a server the background tab-switch search missed stays when a direct query right after it answers', () async {
    final net = FakeNet(
      lan: [
        rec('LAN party q3', '192.168.1.20', 27960),
        rec('LAN Arena Instagib UT99', '192.168.0.100', 7777, game: 'Unreal Tournament'),
      ],
      answers: {
        '192.168.1.20:27960': rec('LAN party q3', '192.168.1.20', 27960, ping: 2),
        '192.168.0.100:7777': rec('LAN Arena Instagib UT99', '192.168.0.100', 7777, game: 'Unreal Tournament', ping: 90),
      },
    );
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.rows.length, 2);
    net.lan = [rec('LAN party q3', '192.168.1.20', 27960)];
    await m.searchLan(purge: false);
    expect(m.lan.rows.map((r) => r.rec.name).toSet(), {'LAN party q3', 'LAN Arena Instagib UT99'});
    expect(m.lanGames, contains('Unreal Tournament'));
  });

  testWidgets('a Half-Life mod server is listed under its game entry (Counter-Strike 1.6), with its count and filter', (t) async {
    ServerRecord hl(String name, String host, String game, String folder) =>
        rec(name, host, 27015, game: game, map: 'de_dust2', mode: '', version: '').copyWith(folder: folder);
    final net = FakeNet(
      lan: [
        hl('LAN cs one', '192.168.1.30', 'Counter-Strike 1.6', 'cstrike'),
        hl('LAN cs two', '192.168.1.31', 'Counter-Strike 1.6', 'cstrike'),
        hl('LAN dod', '192.168.1.32', 'Half-Life (Steam)', 'dod'),
        hl('LAN cs old', '192.168.1.33', 'Half-Life (WON)', 'cstrike'),
      ],
    );
    final m = model(net: net);
    await pumpApp(t, m);
    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(m.lanGames, ['Counter-Strike 1.5', 'Counter-Strike 1.6', 'Half-Life (Steam)']);
    expect(find.descendant(of: key('game:Counter-Strike 1.6'), matching: find.text('2')), findsWidgets);
    expect(find.descendant(of: key('game:Counter-Strike 1.5'), matching: find.text('1')), findsWidgets);
    expect(key('game:Half-Life (WON)'), findsNothing, reason: 'every WON row is taken by Counter-Strike 1.5');
    await t.tap(key('game:Counter-Strike 1.6'));
    await t.pump();
    expect(m.game, 'Counter-Strike 1.6');
    expect(m.view.map((r) => r.rec.name).toSet(), {'LAN cs one', 'LAN cs two'});
  });
  test('05 L24h a failed LAN search says it stopped, never the exception text; rows found stay', () async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)])..lanError = const FormatException('SocketException: OS Error 10013, port 0x1F4');
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.note, 'The LAN search stopped. Search again.');
    expect(m.lan.note, isNot(contains('Exception')));
    expect(m.lan.scanning, isFalse);
    expect(m.lan.rows.map((r) => r.rec.name), ['LAN party q3']);
  });

  test('05 L24i no usable network reads "No network here.", a network without servers "No servers found on the LAN."', () async {
    final net = FakeNet()..lanDown = true;
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.note, 'No network here.');
    expect(m.lan.scanning, isFalse);
    net.lanDown = false;
    await m.refreshAll();
    expect(m.lan.note, 'No servers found on the LAN.');
    // rows found win over the note
    final withRows = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)])..lanDown = true;
    final m2 = model(net: withRows);
    m2.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m2.lan.note, '');
  });

  test('05 L24j Quick refresh on Lan shows it asks, ignores a second click and sets the time it ended', () async {
    var clock = DateTime(2026, 12, 9, 10, 0, 0);
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960), rec('LAN q3 two', '192.168.1.21', 27960)], answers: {'192.168.1.20:27960': rec('LAN party q3', '192.168.1.20', 27960, ping: 2)});
    final m = model(net: net, now: () => clock);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.at, clock);
    expect(m.scanning, isFalse);
    clock = DateTime(2026, 12, 9, 10, 5, 0);
    net.probeHold = Completer<void>();
    final probesBefore = net.probed.length;
    final first = m.quickRefresh();
    await pumpEventQueue();
    expect(m.scanning, isTrue, reason: 'busy while it asks');
    expect(m.lan.status, 'Asking 2 servers');
    unawaited(m.quickRefresh());
    unawaited(m.refreshAll());
    await pumpEventQueue();
    expect(net.lanSearches, 1, reason: 'Refresh all waits too');
    net.probeHold!.complete();
    await first;
    expect(m.scanning, isFalse);
    expect(net.probed.length - probesBefore, lessThanOrEqualTo(2 + 2), reason: 'no second pass');
    expect(m.lan.at, clock);
  });

}
