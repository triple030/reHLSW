// Journeys, charter 2: find servers and join, driven from the first click to the end state a user
// expects, in reHLSW, 2005 Original and reHLSW Retro Windows XP Silver. The single steps have their own tests in every
// skin (servers_parity_test, join_test, lists_test); here they run as one chain on one window. A defect is a finding
// test (QA_FINDINGS=1).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart' show ListRow;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'journey_support_a.dart';
import 'model_test.dart' show q3;
import 'servers_menus_test.dart' show menuRows, secondaryClick, shownMenus;
import 'skins_support.dart';
import 'support.dart';

const JoinEntry q3Entry = JoinEntry(id: 'q3a', title: 'Quake 3 Arena', exe: '/mock/games/quake3/quake3', gameKey: 'quake3');

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// 12 plain servers, a locked one, two full ones, one the master lists but that never answers, 3 LAN servers.
FakeNet journeyNet() {
  final rows = <ServerRecord>[
    for (var i = 0; i < 12; i++) rec('Server $i', '198.51.100.${i + 1}', 27960, players: i % 5, ping: 20 + i * 7, map: i.isEven ? 'q3dm6' : 'q3dm17'),
    rec('Locked Clan', '198.51.100.50', 27960, password: true, players: 2, ping: 15),
    rec('Full House', '198.51.100.51', 27960, players: 16, max: 16, ping: 18),
    rec('Full Too', '198.51.100.53', 27960, players: 8, max: 8, ping: 19),
    rec('Silent One', '198.51.100.52', 27960),
  ];
  final lan = <ServerRecord>[for (var i = 0; i < 3; i++) rec('Lan ${String.fromCharCode(65 + i)}', '192.168.1.${20 + i}', 27960, ping: 1 + i)];
  return FakeNet(
      internet: <String, List<ServerRecord>>{q3: rows},
      answers: <String, ServerRecord>{for (final r in <ServerRecord>[...rows.take(15), ...lan]) '${r.host}:${r.port}': r},
      lan: lan,
    )
    ..stream = true
    ..silentLast = 1;
}

/// A network whose port search (a probe without a game, 05 L18) waits until [slow] ends.
class SlowPortNet extends FakeNet {
  SlowPortNet({super.internet, super.answers});
  Completer<void>? slow;
  int waiting = 0;

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) async {
    if (slow != null && d == null) {
      waiting++;
      await slow!.future;
    }
    return super.probe(d, host, port, qport);
  }
}

/// One program run of a journey: the window of [look] on a profile that a second run can open again.
class Run {
  Run(this.look, {FakeNet? net, plat.Settings? settings, plat.MemFs? fs, MemStore? store, DateTime? at, this.entries = const <JoinEntry>[q3Entry]})
    : net = net ?? journeyNet(),
      fs = fs ?? plat.MemFs(),
      store = store ?? MemStore(),
      clock = at ?? DateTime(2026, 12, 7, 20) {
    m = model(net: this.net, settings: settings, fs: this.fs, now: () => clock);
    ui = UiSettings(m.settings);
  }

  final String look;

  /// The installed games a join can start.
  final List<JoinEntry> entries;
  final FakeNet net;
  final plat.MemFs fs;
  final MemStore store;
  final FakeLauncher launcher = FakeLauncher();
  DateTime clock;
  late final ServersModel m;
  late final UiSettings ui;

  /// The window; [game]: Quake 3 Arena chosen before it shows (its scan runs).
  Future<void> open(WidgetTester t, {bool game = true}) async {
    if (m.settings.get('ui.skin').isEmpty) {
      useSkin(m, look);
    }
    await warmLooks(t);
    if (game && m.game.isEmpty) {
      m.chooseGame(q3);
    }
    MenuShots.on = true;
    addTearDown(() => MenuShots.on = false);
    await pumpApp(t, m, ui: ui, size: const Size(1200, 800), launcher: launcher, store: store, entries: entries);
    await turn(t);
  }

  /// Time goes on (the model's clock and the timers of the window): notices end.
  Future<void> later(WidgetTester t, [int seconds = 6]) async {
    clock = clock.add(Duration(seconds: seconds));
    await t.pump(Duration(seconds: seconds));
    await t.pump(const Duration(milliseconds: 400));
  }

  ListRow row(String name) => m.view.firstWhere((r) => r.rec.name == name, orElse: () => throw StateError('no row "$name" in ${<String>[for (final r in m.view) r.rec.name]}'));

  ListRow at(String host) => m.view.firstWhere((r) => r.rec.host == host, orElse: () => throw StateError('no row at $host in ${<String>[for (final r in m.view) r.address]}'));

  Future<void> choose(WidgetTester t, ListRow r) async {
    final i = m.view.indexWhere((x) => x.key == r.key);
    if (i >= 0) {
      t.widget<ServerList>(find.byType(ServerList)).controller.ensureVisible(i);
      await t.pump();
    }
    await t.tap(key('row:${r.key}'), warnIfMissed: false);
    await t.pump();
    expect(m.selected?.key, r.key, reason: 'a click chooses the row');
  }

  /// A click on the look's Connect.
  Future<void> connect(WidgetTester t) async {
    await t.tap(skinButton(look, 'Connect').first, warnIfMissed: false);
    await turn(t);
  }

  /// The second run on the same profile (settings, files, protected store).
  Run again() => Run(look, net: journeyNet(), settings: m.settings, fs: fs, store: store, at: clock, entries: entries);
}

/// The entries of the menu panel opened last, as MenuShots writes them ("~" greyed, "[x]" ticked, "-" a line).
List<String> menuNow() => shownMenus().last.split(' | ');

String _plain(String entry) => entry.replaceFirst(RegExp(r'^~'), '').replaceFirst(RegExp(r'^\[.\] '), '').replaceFirst(RegExp(r' >$'), '').replaceFirst(RegExp(r'\.\.\.$'), '');

/// Clicks the entry [label] of the menu panel opened last.
Future<void> pick(WidgetTester t, String label) async {
  final live = menuNow().where((e) => e != '-' && !e.startsWith('~')).toList();
  final i = live.indexWhere((e) => _plain(e) == label);
  expect(i, isNot(-1), reason: 'the open menu offers "$label": ${menuNow()}');
  final rows = menuRows();
  await t.tapAt(t.getCenter(find.byWidget(rows[rows.length - live.length + i].widget)));
  await t.pump();
  await t.pump();
}

Future<void> rowMenu(WidgetTester t, ListRow r) => secondaryClick(t, t.getCenter(key('row:${r.key}')));

Future<void> connectMenu(WidgetTester t, String look) => secondaryClick(t, t.getCenter(skinButton(look, 'Connect').first));

Future<void> closeMenu(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await t.pump();
  await t.pump();
}

/// The dialogs and windows over the list now.
List<String> openDialogs(WidgetTester t) => <String>[
  for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && RegExp(r'^(join-dialog:|dialog:|info-window$)').hasMatch((w.key! as ValueKey<String>).value)).evaluate())
    (e.widget.key! as ValueKey<String>).value,
];

Future<void> type(WidgetTester t, String field, String text) async {
  await t.enterText(find.descendant(of: key(field), matching: find.byType(EditableText)), text);
  await t.pump();
}

Future<void> ctrl(WidgetTester t, LogicalKeyboardKey k) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(k);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pump();
}

List<String> joined(Run r) => <String>[for (final s in r.launcher.started) s.args.join(' ')];

void main() {
  testWidgets('journeys: the pictures of every look load first', warmLooks);

  for (final look in journeyLooks) {
    testWidgets('05 L0, L23, L15, L9, 06 S0, 07 J16 ($look): a scan streams its rows, the count line follows sort and filters, Server info and Refresh server act on the chosen row, Connect starts the game and History has it', (t) async {
      final hold = Completer<void>();
      final r = Run(look);
      r.net.hold = hold;
      await r.open(t);
      final m = r.m;
      // the list at once, half of it answered, the footer counts (05 L0)
      expect(m.scanning, isTrue);
      expect(m.view.length, 16, reason: 'every listed server shows while the scan runs');
      expect(footerText(t), 'Scanning: 7 of 16 servers');
      // the list is usable meanwhile
      await r.choose(t, r.row('Server 1'));
      hold.complete();
      await turn(t);
      expect(m.scanning, isFalse);
      expect(footerText(t), startsWith('16 servers'));
      expect(footerText(t), contains('Last updated: 20:00:00'));
      expect(m.selected?.rec.name, 'Server 1', reason: 'the choice made during the scan stays');

      // sort: fullest first after two clicks on Players
      await t.tap(key('header:Players').first);
      await t.pump();
      await t.tap(key('header:Players').first);
      await t.pump();
      expect((m.sortColumn, m.sortAsc), ('players', false));
      expect(m.view.first.rec.name, 'Full House');

      // filters: each narrows the list and the count line says how many are left
      await openFilters(t, look, r.ui);
      await t.pump(const Duration(milliseconds: 300));
      await type(t, 'filter:name', 'Server 1');
      expect(<String>[for (final x in m.view) x.rec.name]..sort(), <String>['Server 1', 'Server 10', 'Server 11']);
      expect(footerText(t), startsWith('3 servers'));
      await type(t, 'filter:name', '');
      expect(m.view.length, 16);
      await t.tap(key('check:Hide unresponsive'));
      await t.pump();
      expect(m.view.length, 15, reason: 'the server that never answered goes');
      expect(footerText(t), startsWith('15 servers'));
      await t.tap(key('check:Is not password protected'));
      await t.pump();
      expect(m.view.any((x) => x.rec.password), isFalse);
      await t.tap(key('check:Server not full'));
      await t.pump();
      expect(m.view.length, 12);
      expect(footerText(t), startsWith('12 servers'));
      await t.tap(key('check:Is not password protected'));
      await t.tap(key('check:Server not full'));
      await t.pump();
      expect(m.view.length, 15);

      // Server info of the chosen row: its own window, the server is asked for its details
      final s3 = r.row('Server 3');
      await r.choose(t, s3);
      await rowMenu(t, s3);
      await pick(t, 'Server info');
      await turn(t);
      expect(key('info-window'), findsOneWidget);
      expect(r.net.lives, contains(s3.key));
      await t.tap(key('info:close'));
      await turn(t);
      expect(key('info-window'), findsNothing);

      // Refresh via Quick Refresh (F6): the row shows the new answer
      r.net.answers[s3.key] = rec('Server 3 renamed', '198.51.100.4', 27960, players: 9, ping: 33);
      await m.refreshRows([s3]);
      await turn(t);
      expect((s3.rec.name, s3.rec.players), ('Server 3 renamed', 9));

      // Connect: the game starts with the address, the window says so, History has the server
      await r.connect(t);
      expect(r.launcher.started.single.file, q3Entry.exe);
      expect(joined(r).single, contains('+connect 198.51.100.4:27960'));
      expect(noticeText(t), contains('Started Quake 3 Arena on 198.51.100.4:27960'));
      expect(m.playing, 'Quake 3 Arena on 198.51.100.4:27960');
      expect(m.history.all.single.host, '198.51.100.4');
      await r.later(t);
      await chooseTab(t, look, ServersTab.history);
      await turn(t);
      expect(m.view.single.rec.name, 'Server 3 renamed');
      expect(m.lastConnectedOf(m.view.single), 'Today 20:00');
      expect(t.takeException(), isNull);
      await closeApp(t);
    });

    testWidgets('07 J16, J17 ($look): a locked server: Cancel starts and records nothing; a saved password joins without a question; Forget saved password asks again', (t) async {
      final r = Run(look);
      await r.open(t);
      final locked = r.row('Locked Clan');
      await r.choose(t, locked);
      await r.connect(t);
      expect(openDialogs(t), <String>['join-dialog:Server password']);
      await t.tap(key('join-button:Cancel'));
      await turn(t);
      expect(openDialogs(t), isEmpty);
      expect(r.launcher.started, isEmpty);
      expect(r.m.history.all, isEmpty, reason: 'a cancelled join is no join (07 J16)');
      expect(r.store.data, isEmpty);

      await r.connect(t);
      await type(t, 'join-password', 'fr4gn1ght');
      await t.tap(key('join-save'));
      await t.pump();
      await t.tap(key('join-button:Connect'));
      await turn(t);
      expect(joined(r).single, '+set password fr4gn1ght +connect 198.51.100.50:27960');
      expect(r.store.data, <String, String>{joinPasswordKey('198.51.100.50', 27960): 'fr4gn1ght'});
      expect(r.m.history.all.single.host, '198.51.100.50');
      // nothing of the password in the files of the profile (07 J17)
      for (final f in r.fs.files.entries) {
        expect(String.fromCharCodes(f.value), isNot(contains('fr4gn1ght')), reason: f.key);
      }
      expect(r.m.settings.ini.values.join('\n'), isNot(contains('fr4gn1ght')));

      await r.later(t);
      await r.connect(t);
      expect(openDialogs(t), isEmpty, reason: 'the saved password joins without the question');
      expect(r.launcher.started.length, 2);
      await r.later(t);

      await rowMenu(t, locked);
      await pick(t, 'Forget saved password');
      await turn(t);
      expect(r.store.data, isEmpty);
      expect(noticeText(t), contains('Saved password removed'));
      await r.later(t);
      await r.connect(t);
      expect(openDialogs(t), <String>['join-dialog:Server password']);
      await t.tap(key('join-button:Cancel'));
      await turn(t);
      expect(r.launcher.started.length, 2);
      await closeApp(t);
    });

    testWidgets('06 S12, 07 J16 ($look): a full server: Auto-retry waits and joins once when a slot is free; unticked, the question comes: Cancel does nothing, Join anyway joins', (t) async {
      final r = Run(look);
      await r.open(t);
      final full = r.row('Full House');
      await r.choose(t, full);
      await r.connect(t);
      expect(openDialogs(t), <String>['info-window'], reason: 'Auto-retry is on: Server info opens instead of a question');
      expect(noticeText(t), contains('Server is full - joining when a slot is free'));
      expect(r.launcher.started, isEmpty);
      await r.later(t, 12);
      expect(r.launcher.started, isEmpty, reason: 'still full');
      r.net.answers[full.key] = rec('Full House', '198.51.100.51', 27960, players: 14, max: 16, ping: 18);
      await r.later(t, 12);
      expect(joined(r), <String>['+connect 198.51.100.51:27960']);
      await r.later(t, 30);
      expect(r.launcher.started.length, 1, reason: 'one join, the wait is over');
      if (key('info:close').evaluate().isNotEmpty) {
        await t.tap(key('info:close'));
        await turn(t);
      }

      // unticked: the question
      await connectMenu(t, look);
      expect(menuNow(), contains('[x] Auto-retry'));
      await pick(t, 'Auto-retry');
      await turn(t);
      final too = r.row('Full Too');
      await r.choose(t, too);
      await r.connect(t);
      expect(openDialogs(t), <String>['join-dialog:Server is full']);
      await t.tap(key('join-button:Cancel'));
      await turn(t);
      expect(r.launcher.started.length, 1);
      await r.later(t, 30);
      expect(r.launcher.started.length, 1, reason: 'Cancel waits for nothing');
      await r.connect(t);
      await t.tap(key('join-button:Join anyway'));
      await turn(t);
      expect(joined(r).last, '+connect 198.51.100.53:27960');
      expect(<String>[for (final h in r.m.history.all) h.host], <String>['198.51.100.53', '198.51.100.51']);
      await closeApp(t);
    });

    testWidgets("05 L17, L17b, L18, L19, L27 ($look): Lists: Add a server finds the port of a host typed without one, the look's own address field adds too, Del and Ctrl+Z, Connect, and a new start shows the list again", (t) async {
      var r = Run(look);
      await r.open(t);
      await chooseTab(t, look, ServersTab.lists);
      await turn(t);
      expect(r.m.view, isEmpty);
      await skinAction(t, look, 'Add a server');
      await turn(t);
      expect(openDialogs(t), <String>['dialog:Add a server']);
      await type(t, 'dialog-field', '198.51.100.7:27960 198.51.100.8 not-an-address:99999');
      expect(key('add-preview:198.51.100.7:27960   new'), findsOneWidget);
      expect(key('add-preview:not-an-address:99999   not an address'), findsOneWidget);
      await t.tap(key('dialog-button:Add'));
      await turn(t, 100);
      await turn(t, 100);
      expect(openDialogs(t), isEmpty);
      expect(<String>[for (final x in r.m.view) x.address]..sort(), <String>['198.51.100.7:27960', '198.51.100.8:27960'], reason: 'the host without a port was found on 27960 (05 L18)');
      expect(<String>[for (final x in r.m.view) x.rec.name]..sort(), <String>['Server 6', 'Server 7'], reason: 'new entries are asked at once');
      expect(r.m.note, '2 servers added, 0 already there');
      await r.later(t);

      // the address field this look has on the Lists tab
      if (isRetro(look)) {
        await type(t, 'win-address', '198.51.100.3:27960');
      } else if (isClassic(look)) {
        await openFilters(t, look, r.ui);
        await t.pump(const Duration(milliseconds: 300));
        await type(t, 'filter:quickadd', '198.51.100.3:27960');
      } else {
        await type(t, 'paste-field', '198.51.100.3:27960');
      }
      if (isRetro(look) || isClassic(look)) {
        await t.testTextInput.receiveAction(TextInputAction.done);
      } else {
        await t.tap(key('paste-add'));
      }
      await turn(t, 100);
      await turn(t, 100);
      expect(r.m.lists.entries('Favorites').length, 3);
      expect(r.at('198.51.100.3').rec.name, 'Server 2');
      await r.later(t);

      // Del takes the chosen entry out, Ctrl+Z puts it back at its place
      final order = <String>[for (final x in r.m.view) x.key];
      final gone = r.at('198.51.100.8');
      await r.choose(t, gone);
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      await t.pump();
      expect(r.m.lists.entries('Favorites').length, 2);
      await ctrl(t, LogicalKeyboardKey.keyZ);
      expect(<String>[for (final x in r.m.view) x.key], order);

      // Connect from the list
      await r.choose(t, r.at('198.51.100.7'));
      await r.connect(t);
      expect(joined(r).single, '+connect 198.51.100.7:27960');
      await r.later(t);
      await closeApp(t);

      // the next start: the same tab and list
      r = r.again();
      await r.open(t, game: false);
      await turn(t, 100);
      expect(r.m.tab, ServersTab.lists);
      expect(<String>[for (final x in r.m.view) x.address]..sort(), <String>['198.51.100.3:27960', '198.51.100.7:27960', '198.51.100.8:27960']);
      expect(r.m.history.all.single.host, '198.51.100.7');
      await closeApp(t);
    });

    testWidgets('05 L22, L22a, L22d, L30 ($look): History: a second join of a server counts, Last connected sorts by the last join, Remove server takes it out for good, a new start keeps the rest', (t) async {
      var r = Run(look);
      await r.open(t);
      for (final name in const <String>['Server 3', 'Server 5', 'Server 3']) {
        await r.choose(t, r.row(name));
        await r.connect(t);
        r.clock = r.clock.add(const Duration(minutes: 3));
        await r.later(t);
      }
      expect(r.launcher.started.length, 3);
      await chooseTab(t, look, ServersTab.history);
      await turn(t);
      expect(r.m.view.length, 2, reason: 'one entry per server (05 L22)');
      expect(r.m.lastConnectedOf(r.row('Server 3')), 'Today 20:06 (2x)');
      expect(r.m.lastConnectedOf(r.row('Server 5')), 'Today 20:03');
      // the Version column is Last connected here: a click sorts by the last join, oldest first, a second newest first
      await t.tap(key('header:Version').first);
      await t.pump();
      expect(<String>[for (final x in r.m.view) x.rec.name], <String>['Server 5', 'Server 3']);
      await t.tap(key('header:Version').first);
      await t.pump();
      expect(<String>[for (final x in r.m.view) x.rec.name], <String>['Server 3', 'Server 5']);
      if (look == 'reHLSW') {
        expect(<String>[for (final x in r.m.recent) x.$1], <String>['Server 3', 'Server 5']);
        expect(key('recent:0'), findsOneWidget);
        expect(key('recent:1'), findsOneWidget);
      }
      final s5 = r.row('Server 5');
      await rowMenu(t, s5);
      await pick(t, 'Remove server');
      await turn(t);
      expect(<String>[for (final h in r.m.history.all) h.host], <String>['198.51.100.4']);
      if (look == 'reHLSW') {
        expect(key('recent:1'), findsNothing, reason: 'the sidebar follows at once (05 L22a)');
      }
      await closeApp(t);

      r = r.again();
      await r.open(t, game: false);
      await turn(t, 100);
      expect(r.m.tab, ServersTab.history);
      expect(r.m.view.single.rec.host, '198.51.100.4');
      expect(r.m.lastConnectedOf(r.m.view.single), endsWith('(2x)'));
      await closeApp(t);
    });

    testWidgets('05 L24, 09 N49 ($look): Lan: every switch to the tab searches, the rows stand under All games, Connect joins and History has the server', (t) async {
      final r = Run(look);
      await r.open(t);
      expect(r.net.lanSearches, 0);
      await chooseTab(t, look, ServersTab.lan);
      await turn(t, 100);
      expect(r.net.lanSearches, 1);
      expect(r.m.game, isEmpty, reason: 'All games');
      expect(<String>[for (final x in r.m.view) x.rec.name]..sort(), <String>['Lan A', 'Lan B', 'Lan C']);
      expect(footerText(t), startsWith('3 servers'));
      await chooseTab(t, look, ServersTab.internet);
      await turn(t);
      expect(r.m.game, q3, reason: 'Internet keeps its game');
      await chooseTab(t, look, ServersTab.lan);
      await turn(t, 100);
      expect(r.net.lanSearches, 2);
      expect(r.m.view.length, 3, reason: 'the rows of the last search stay, none twice');
      await r.choose(t, r.row('Lan B'));
      await r.connect(t);
      expect(joined(r).single, '+connect 192.168.1.21:27960');
      expect(r.m.history.all.single.host, '192.168.1.21');
      await closeApp(t);
    });

    testWidgets('05 L36, L36b ($look): Ignore server hides it on Internet and History, the count line says so, a new start keeps it hidden, Stop ignoring brings it back', (t) async {
      var r = Run(look);
      await r.open(t);
      final s3 = r.row('Server 3');
      await r.choose(t, s3);
      await r.connect(t);
      await r.later(t);
      await rowMenu(t, s3);
      await pick(t, 'Ignore server');
      await turn(t);
      expect(r.m.view.any((x) => x.key == s3.key), isFalse);
      await r.later(t);
      expect(key('ignored-link'), findsOneWidget, reason: 'the count line names the ignored server');
      await chooseTab(t, look, ServersTab.history);
      await turn(t);
      expect(r.m.view, isEmpty, reason: 'History hides it too (05 L36)');
      await closeApp(t);

      r = r.again();
      await r.open(t, game: false);
      await turn(t, 100);
      expect(r.m.tab, ServersTab.history);
      expect(r.m.view, isEmpty, reason: 'ignored for good');
      await chooseTab(t, look, ServersTab.internet);
      await turn(t);
      expect(r.m.view.any((x) => x.rec.host == '198.51.100.4'), isFalse);
      await r.later(t);
      await t.tap(key('ignored-link'));
      await turn(t);
      await t.tap(key('ignored:198.51.100.4:27960'));
      await t.pump();
      await t.tap(key('ignored:stop'));
      await turn(t);
      expect(r.m.view.any((x) => x.rec.host == '198.51.100.4'), isTrue, reason: 'Stop ignoring shows it again');
      if (key('ignored:close').evaluate().isNotEmpty) {
        await t.tap(key('ignored:close'));
        await turn(t);
      }
      await chooseTab(t, look, ServersTab.history);
      await turn(t);
      expect(r.m.view.single.rec.host, '198.51.100.4');
      await closeApp(t);
    });

    testWidgets('07 J13 ($look): a server of a game that is not installed: Game required says so, Cancel and Escape start nothing', (t) async {
      final r = Run(look, entries: const <JoinEntry>[]);
      await r.open(t);
      await r.choose(t, r.row('Server 3'));
      await r.connect(t);
      expect(openDialogs(t), <String>['join-dialog:Game required']);
      expect(key('join-button:Choose executable...'), findsOneWidget);
      await t.tap(key('join-button:Cancel'));
      await turn(t);
      expect(openDialogs(t), isEmpty);
      expect(r.launcher.started, isEmpty);
      expect(r.launcher.opened, isEmpty);
      // Enter on the row asks the same
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await turn(t);
      expect(openDialogs(t), <String>['join-dialog:Game required']);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await turn(t);
      expect(openDialogs(t), isEmpty, reason: 'Escape closes the question');
      expect(r.launcher.started, isEmpty);
      await closeApp(t);
    });


    testWidgets('07 J16b (J-01) ($look): a join elsewhere ends the Auto-retry wait, no second game starts later', (t) async {
      final r = Run(look);
      await r.open(t);
      final full = r.row('Full House');
      await r.choose(t, full);
      await r.connect(t);
      expect(r.m.note, 'Server is full - joining when a slot is free');
      await r.later(t);
      if (key('info:close').evaluate().isNotEmpty) {
        await t.tap(key('info:close'));
        await turn(t);
      }
      // the user does not wait: another server
      await r.choose(t, r.row('Server 3'));
      await r.connect(t);
      expect(joined(r), <String>['+connect 198.51.100.4:27960']);
      // he plays there; the full server gets a free slot
      r.net.answers[full.key] = rec('Full House', '198.51.100.51', 27960, players: 10, max: 16, ping: 18);
      await r.later(t, 12);
      await r.later(t, 12);
      expect(joined(r), <String>['+connect 198.51.100.4:27960'], reason: 'a second game was started on the full server while the first one runs');
      await closeApp(t);
    });

    testWidgets('05 L24, L22, L15c ($look), J-02: the History tab of a new profile lists the joined servers newest first', (t) async {
      var r = Run(look);
      await r.open(t);
      for (final name in const <String>['Server 3', 'Server 5', 'Server 0']) {
        await r.choose(t, r.row(name));
        await r.connect(t);
        r.clock = r.clock.add(const Duration(minutes: 3));
        await r.later(t);
      }
      // the Internet list sorted by Players: History does not follow it
      r.m.sortBy('players');
      await chooseTab(t, look, ServersTab.history);
      await turn(t);
      const newestFirst = <String>['Server 0', 'Server 5', 'Server 3'];
      expect(<String>[for (final x in r.m.view) x.rec.name], newestFirst, reason: 'sorted by ${r.m.sortColumn}, the sort of the Internet tab');
      expect((r.m.sortColumn, r.m.sortAsc), ServersModel.historySortDefault, reason: 'the arrow is on Last connected');
      // History sorted by a click on Last connected: oldest first, kept for the next start; Internet keeps its own
      r.m.sortBy('version');
      await turn(t);
      expect(<String>[for (final x in r.m.view) x.rec.name], newestFirst.reversed.toList());
      await chooseTab(t, look, ServersTab.internet);
      await turn(t);
      expect((r.m.sortColumn, r.m.sortAsc), ('players', true));
      await closeApp(t);
      r = r.again();
      await r.open(t, game: false);
      expect((r.m.sortColumn, r.m.sortAsc), ('players', true));
      await chooseTab(t, look, ServersTab.history);
      await turn(t);
      expect(<String>[for (final x in r.m.view) x.rec.name], newestFirst.reversed.toList(), reason: 'a new start');
      await closeApp(t);
    });

    testWidgets('05 L32b (J-03) ($look): Add to list and Copy server link of the row menu say what they did', (t) async {
      final r = Run(look);
      await r.open(t);
      final silent = <String>[];
      final s3 = r.row('Server 3');
      await rowMenu(t, s3);
      await pick(t, 'Add to list');
      await pick(t, 'Favorites');
      await turn(t);
      expect(r.m.lists.entries('Favorites').single.host, '198.51.100.4');
      if (r.m.note.isEmpty) {
        silent.add('Add to list > Favorites');
      }
      await r.later(t);
      await rowMenu(t, s3);
      await pick(t, 'Copy server link');
      await turn(t);
      if (r.m.note.isEmpty) {
        silent.add('Copy server link');
      }
      expect(silent, isEmpty, reason: 'no notice in the footer (Copy IP address has one)');
      await closeApp(t);
    });

    testWidgets('07 J16b, 06 S12 (J-04) ($look): Auto-retry chosen in the Server is full question shows as on and can be turned off', (t) async {
      final r = Run(look);
      await r.open(t);
      await connectMenu(t, look);
      await pick(t, 'Auto-retry');
      await turn(t);
      await r.choose(t, r.row('Full House'));
      await r.connect(t);
      expect(openDialogs(t), <String>['join-dialog:Server is full']);
      await t.tap(key('join-button:Auto-retry'));
      await turn(t);
      expect(r.m.note, 'Server is full - joining when a slot is free');
      await r.later(t);
      // the wait runs: Server info with the check box on (06 S12), and the ticked menu entry
      final window = key('info-window').evaluate().isNotEmpty;
      expect(window, isTrue, reason: 'Server info opens when Auto-retry starts');
      await t.tap(key('info:close'));
      await turn(t);
      await connectMenu(t, look);
      final menu = menuNow();
      await closeMenu(t);
      expect(menu, contains('[x] Auto-retry'), reason: 'the Auto-retry switch reads off: $menu');
      await closeApp(t);
    });

    testWidgets('07 J16a (J-05) ($look): Connect on a server that did not answer still launches the client', (t) async {
      final r = Run(look);
      await r.open(t);
      final dead = r.at('198.51.100.52');
      expect(dead.online, isFalse);
      await r.choose(t, dead);
      await r.connect(t);
      expect(r.launcher.started, hasLength(1), reason: 'an unresponsive row must still allow direct connect');
      expect(r.m.note.isNotEmpty, isTrue);
      await closeApp(t);
    });

    testWidgets('05 L0d ($look), J-06: Auto-retry unticked in the Connect menu stays off at the next start', (t) async {
      var r = Run(look);
      await r.open(t);
      await connectMenu(t, look);
      await pick(t, 'Auto-retry');
      await turn(t);
      await connectMenu(t, look);
      expect(menuNow(), contains('[ ] Auto-retry'));
      await closeMenu(t);
      await closeApp(t);
      r = r.again();
      await r.open(t, game: false);
      await connectMenu(t, look);
      expect(menuNow(), contains('[ ] Auto-retry'), reason: 'the tick is back (Icons only beside it is kept)');
      await closeMenu(t);
      await closeApp(t);
    });

    testWidgets('07 J16 (J-09) ($look): a join that never starts (Game required, Cancel) is not in History', (t) async {
      final r = Run(look, entries: const <JoinEntry>[]);
      await r.open(t);
      await r.choose(t, r.row('Server 3'));
      await r.connect(t);
      expect(openDialogs(t), <String>['join-dialog:Game required']);
      await t.tap(key('join-button:Cancel'));
      await turn(t);
      expect(r.launcher.started, isEmpty);
      expect(<String>[for (final h in r.m.history.all) '${h.host}:${h.port}'], isEmpty, reason: 'nothing started, yet History (and Recent) lists the server as joined');
      await closeApp(t);
    });

    testWidgets('J-07 05 L18b ($look): Add a server with a host without a port says that it looks for the port meanwhile', (t) async {
      final one = rec('Server 0', '198.51.100.1', 27960);
      final net = SlowPortNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[one]}, answers: <String, ServerRecord>{'198.51.100.1:27960': one});
      final r = Run(look, net: net);
      await r.open(t);
      await chooseTab(t, look, ServersTab.lists);
      await turn(t);
      net.slow = Completer<void>();
      await skinAction(t, look, 'Add a server');
      await turn(t);
      await type(t, 'dialog-field', '198.51.100.1');
      await t.tap(key('dialog-button:Add'));
      await turn(t);
      await t.pump(const Duration(seconds: 2));
      expect(net.waiting, greaterThan(0), reason: 'the ports are being tried (1.8 s each, five ports)');
      final said = r.m.note.isNotEmpty || r.m.scanning || r.m.view.isNotEmpty || openDialogs(t).isNotEmpty;
      final seen = 'rows ${r.m.view.length}, notice "${r.m.note}", count line "${r.m.countLine.$1}"';
      net.slow!.complete();
      await turn(t, 100);
      expect(r.m.view.single.address, '198.51.100.1:27960');
      expect(said, isTrue, reason: 'the dialog is gone and nothing says that the ports are tried (up to 9 s a host): $seen');
      await closeApp(t);
    });
  }

  testWidgets('J-08 05 L17d (L18a, L16) (reHLSW): the paste field of the Lists tab takes a host without a port, as Quick add and Add a server do, and never blames the clipboard for typed text', (t) async {
    final r = Run('reHLSW');
    await r.open(t);
    await chooseTab(t, 'reHLSW', ServersTab.lists);
    await turn(t);
    await type(t, 'paste-field', '198.51.100.9');
    await t.tap(key('paste-add'));
    await turn(t, 100);
    final note = r.m.note;
    expect(<String>[for (final e in r.m.lists.entries('Favorites')) e.host], <String>['198.51.100.9'], reason: 'refused with "$note"');
    await closeApp(t);
  });
}
