// 05 L28a: a sidebar game with 2 or more mod folders in its list opens and closes; its mods stand
// under it, indented, with icon and count.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/sidebar.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  const q3 = 'Quake 3 Arena';
  const hlXash = 'Half-Life (Xash3D)';
  const hlWon = 'Half-Life (WON)';
  const sep = ServersModel.modSep;
  final rows = <ServerRecord>[
    for (var i = 0; i < 3; i++) rec('osp $i', '198.51.100.${i + 1}', 27960).copyWith(folder: 'osp'),
    rec('cpma', '198.51.100.9', 27960).copyWith(folder: 'cpma'),
  ];
  final xashRows = <ServerRecord>[
    rec('xash valve 1', '198.51.100.21', 27015, game: hlXash).copyWith(folder: 'valve'),
    rec('xash cstrike', '198.51.100.22', 27015, game: hlXash).copyWith(folder: 'cstrike'),
  ];
  final wonRows = <ServerRecord>[
    rec('won valve 1', '198.51.100.31', 27015, game: hlWon).copyWith(folder: 'valve'),
    rec('won dmc', '198.51.100.32', 27015, game: hlWon).copyWith(folder: 'dmc'),
  ];

  Future<ServersModel> open(WidgetTester t, List<ServerRecord> list) async {
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: list}))..setTab(ServersTab.internet);
    m.settings
      ..set('games.pinned', 'quake3')
      ..set('games.recent', 'xonotic');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();
    return m;
  }

  testWidgets('a game with mods opens and closes; a mod row filters the list (05 L28a)', (t) async {
    final m = await open(t, rows);
    expect(key('fold:$q3'), findsOneWidget);
    // a game without mod folders has nothing to open
    expect(key('fold:Xonotic'), findsNothing);
    expect(key('game:$q3${sep}osp'), findsNothing);

    await t.tap(key('fold:$q3'));
    await t.pump();
    expect(m.isOpen(q3), isTrue);
    expect(m.settings.get('games.open'), 'quake3');
    final osp = key('game:$q3${sep}osp'), cpma = key('game:$q3${sep}cpma');
    expect(osp, findsOneWidget);
    // biggest first, right under the game, before the next game
    final yGame = t.getTopLeft(key('game:$q3')).dy;
    expect(t.getTopLeft(osp).dy, greaterThan(yGame));
    expect(t.getTopLeft(cpma).dy, greaterThan(t.getTopLeft(osp).dy));
    expect(t.getTopLeft(key('game:Xonotic')).dy, greaterThan(t.getTopLeft(cpma).dy));
    // indented: the mod name starts right of the game name
    final nameGame = t.getRect(find.descendant(of: key('game:$q3'), matching: find.text(q3)).first);
    final nameMod = t.getRect(find.descendant(of: osp, matching: find.text(m.modName('$q3${sep}osp'))).first);
    expect(nameMod.left, greaterThan(nameGame.left));
    expect(find.descendant(of: osp, matching: find.text('3')), findsWidgets);

    await t.tap(osp);
    await t.pump();
    expect(m.game, '$q3${sep}osp');
    expect(<String>[for (final r in m.view) r.rec.folder], <String>['osp', 'osp', 'osp']);
    // the game row is not the selected one any more, the list stays the same game's
    expect(m.sidebarGames, <String>[q3, 'Xonotic']);

    await t.tap(key('fold:$q3'));
    await t.pump();
    expect(m.isOpen(q3), isFalse);
    expect(key('game:$q3${sep}osp'), findsNothing);
  });

  testWidgets('one mod folder only: nothing to open (05 L28a)', (t) async {
    await open(t, rows.take(3).toList());
    expect(key('fold:$q3'), findsNothing);
  });

  testWidgets('clicking a sidebar game row expands its child mods and chevron still collapses/expands manually', (t) async {
    final m = await open(t, rows);
    expect(m.isOpen(q3), isFalse);
    expect(key('game:$q3${sep}osp'), findsNothing);

    await t.tap(key('game:$q3'));
    await t.pump();
    expect(m.isOpen(q3), isTrue);
    expect(key('game:$q3${sep}osp'), findsOneWidget);
    expect(key('game:$q3${sep}cpma'), findsOneWidget);

    // Chevron still toggles collapse and re-expand manually.
    await t.tap(key('fold:$q3'));
    await t.pump();
    expect(m.isOpen(q3), isFalse);
    expect(key('game:$q3${sep}osp'), findsNothing);

    await t.tap(key('fold:$q3'));
    await t.pump();
    expect(m.isOpen(q3), isTrue);
    expect(key('game:$q3${sep}osp'), findsOneWidget);
  });

  testWidgets('clicking an unfetched sidebar game expands its child mods once servers arrive', (t) async {
    final hold = Completer<void>();
    final net = FakeNet(internet: <String, List<ServerRecord>>{hlWon: wonRows})..hold = hold;
    final m = model(net: net)..setTab(ServersTab.internet);
    m.settings
      ..set('games.pinned', 'halflife_won')
      ..set('games.recent', '');
    await pumpApp(t, m);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();

    expect(m.isOpen(hlWon), isFalse);
    expect(key('game:$hlWon${sep}valve'), findsNothing);

    await t.tap(key('game:$hlWon'));
    await t.pump();
    // Marked open immediately, though mods have not arrived yet.
    expect(m.isOpen(hlWon), isTrue);
    expect(key('game:$hlWon${sep}valve'), findsNothing);

    hold.complete();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();

    expect(key('game:$hlWon${sep}valve'), findsOneWidget);
    expect(key('game:$hlWon${sep}dmc'), findsOneWidget);
  });

  testWidgets('picking a game from the Choose game dropdown expands its child mods once fetched', (t) async {
    final hold = Completer<void>();
    final net = FakeNet(internet: <String, List<ServerRecord>>{hlXash: xashRows})..hold = hold;
    final m = model(net: net)..setTab(ServersTab.internet);
    m.settings
      ..set('games.pinned', '')
      ..set('games.recent', '');
    await pumpApp(t, m);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();

    await t.tap(key('game-picker'));
    await t.pump();
    await t.enterText(key('game-picker:filter'), 'Xash3D');
    await t.pump();
    await t.tap(key('popup:$hlXash'));
    await t.pump();

    expect(m.game, hlXash);
    expect(m.isOpen(hlXash), isTrue);
    expect(key('game:$hlXash${sep}valve'), findsNothing);

    hold.complete();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();

    expect(key('game:$hlXash${sep}valve'), findsOneWidget);
    expect(key('game:$hlXash${sep}cstrike'), findsOneWidget);

    // Chevron still collapses manually after picker auto-expand.
    await t.tap(key('fold:$hlXash'));
    await t.pump();
    expect(m.isOpen(hlXash), isFalse);
    expect(key('game:$hlXash${sep}valve'), findsNothing);
  });

  testWidgets('accordion: selecting another game collapses previously open games; clicking a child mod keeps its parent open', (t) async {
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        q3: rows,
        hlXash: xashRows,
        hlWon: wonRows,
        'Xonotic': <ServerRecord>[rec('xon 1', '198.51.100.41', 26000, game: 'Xonotic')],
      },
    );
    final m = model(net: net)..setTab(ServersTab.internet);
    m.settings
      ..set('games.pinned', 'halflife_xash3d,halflife_won,quake3')
      ..set('games.recent', 'xonotic');
    // Pre-populate caches for all three games with mods.
    for (final g in <String>[hlXash, hlWon, q3]) {
      m.chooseGame(g);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    await pumpApp(t, m);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();

    // 1. Click Half-Life (Xash3D): expands its mods.
    await t.tap(key('game:$hlXash'));
    await t.pump();
    expect(m.isOpen(hlXash), isTrue);
    expect(key('game:$hlXash${sep}valve'), findsOneWidget);

    // 2. Click a child mod row under Half-Life (Xash3D): parent stays expanded.
    await t.tap(key('game:$hlXash${sep}valve'));
    await t.pump();
    expect(m.game, '$hlXash${sep}valve');
    expect(m.isOpen(hlXash), isTrue);
    expect(key('game:$hlXash${sep}valve'), findsOneWidget);
    expect(key('game:$hlXash${sep}cstrike'), findsOneWidget);

    // 3. Click Half-Life (WON): expands WON mods and collapses Xash3D.
    await t.tap(key('game:$hlWon'));
    await t.pump();
    expect(m.isOpen(hlWon), isTrue);
    expect(m.isOpen(hlXash), isFalse);
    expect(key('game:$hlWon${sep}valve'), findsOneWidget);
    expect(key('game:$hlXash${sep}valve'), findsNothing);

    // 4. Pick Quake 3 Arena from the Choose game dropdown: expands Q3 and collapses WON.
    await t.tap(key('game-picker'));
    await t.pump();
    await t.enterText(key('game-picker:filter'), 'Quake 3');
    await t.pump();
    await t.tap(key('popup:$q3'));
    await t.pump();
    expect(m.isOpen(q3), isTrue);
    expect(m.isOpen(hlWon), isFalse);
    expect(key('game:$q3${sep}osp'), findsOneWidget);
    expect(key('game:$hlWon${sep}valve'), findsNothing);

    // 5. Clicking a chevron directly still toggles that game manually without collapsing Q3.
    await t.tap(key('fold:$hlXash'));
    await t.pump();
    expect(m.isOpen(hlXash), isTrue);
    expect(m.isOpen(q3), isTrue);
    expect(key('game:$hlXash${sep}valve'), findsOneWidget);
    expect(key('game:$q3${sep}osp'), findsOneWidget);

    // 6. Clicking a child mod row under Half-Life (Xash3D) keeps Xash3D open and collapses Q3.
    await t.tap(key('game:$hlXash${sep}cstrike'));
    await t.pump();
    expect(m.isOpen(hlXash), isTrue);
    expect(m.isOpen(q3), isFalse);
    expect(key('game:$hlXash${sep}cstrike'), findsOneWidget);
    expect(key('game:$q3${sep}osp'), findsNothing);

    // 7. Selecting a game without child mods (Xonotic) collapses the previously open game.
    await t.tap(key('game:Xonotic'));
    await t.pump();
    expect(m.isOpen(hlXash), isFalse);
    expect(key('game:$hlXash${sep}cstrike'), findsNothing);
  });

  testWidgets('right-clicking a sidebar mod row invokes the parent game context menu', (t) async {
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{hlWon: wonRows}))..setTab(ServersTab.internet);
    m.settings
      ..set('games.pinned', 'halflife_won')
      ..set('games.recent', '');
    m.chooseGame(hlWon);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.toggleOpen(hlWon);

    final menuGames = <String>[];
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 240,
          height: 500,
          child: ServersSidebar(
            width: 240,
            model: m,
            ui: UiSettings(m.settings),
            onGameMenu: (game, _) => menuGames.add(game),
          ),
        ),
      ),
    );
    await t.pump();

    final dmcRow = key('game:$hlWon${sep}dmc');
    expect(dmcRow, findsOneWidget);
    await t.tap(dmcRow, buttons: kSecondaryButton);
    await t.pump();
    expect(menuGames, <String>[hlWon]);
  });

  testWidgets('Quake 3 servers parsed from getstatus gamename populate sidebar mod list and Game column', (t) async {
    final clock = FakeClock();
    final q3Fam = Queries(QueryEnv(catalog: catalog, net: FakeNetwork(clock), clock: clock)).families.byName('q3')!;
    final q3Def = catalog.byKey('quake3')!;
    ServerRecord parsed(String ip, String hostName, String gamename) {
      final pkt = Uint8List.fromList(<int>[
        0xFF, 0xFF, 0xFF, 0xFF,
        ...latin1.encode('statusResponse\n\\sv_hostname\\$hostName\\mapname\\q3dm6\\sv_maxclients\\16\\gamename\\$gamename\\protocol\\68\n'),
      ]);
      return q3Fam.parse(q3Def, pkt, Endpoint(ip, 27960), 25)!;
    }

    final parsedRows = <ServerRecord>[
      parsed('198.51.100.51', 'CPMA Duel', 'cpma'),
      parsed('198.51.100.52', 'CPMA TDM', 'cpma'),
      parsed('198.51.100.53', 'OSP Arena', 'osp'),
      parsed('198.51.100.54', 'Stock Q3', 'baseq3'),
    ];
    final m = await open(t, parsedRows);

    // Game column shows expanded mod names and keeps baseq3 plain.
    final cells = <String, String>{for (final r in m.view) r.rec.name: m.gameCellOf(r)};
    expect(cells['CPMA Duel'], 'Quake 3 Arena - Challenge Pro Mode Arena');
    expect(cells['OSP Arena'], 'Quake 3 Arena - Orange Smoothie Productions');
    expect(cells['Stock Q3'], 'Quake 3 Arena');

    // Sidebar gets a collapsible mod list with display names.
    expect(key('fold:$q3'), findsOneWidget);
    await t.tap(key('fold:$q3'));
    await t.pump();
    final cpmaRow = key('game:$q3${sep}cpma');
    final ospRow = key('game:$q3${sep}osp');
    final baseRow = key('game:$q3${sep}baseq3');
    expect(cpmaRow, findsOneWidget);
    expect(ospRow, findsOneWidget);
    expect(baseRow, findsOneWidget);
    expect(find.descendant(of: cpmaRow, matching: find.text('Challenge Pro Mode Arena')), findsOneWidget);
    expect(find.descendant(of: ospRow, matching: find.text('Orange Smoothie Productions')), findsOneWidget);
    expect(find.descendant(of: baseRow, matching: find.text('Base Q3')), findsOneWidget);
  });

  testWidgets('Half-Life (WON) sidebar shows friendly Counter-Strike mod labels for cstrk folders', (t) async {
    final csWonRows = <ServerRecord>[
      rec('cs b61', '198.51.100.61', 27015, game: hlWon).copyWith(folder: 'cstrk61'),
      rec('cs b52', '198.51.100.62', 27015, game: hlWon).copyWith(folder: 'cstrk52'),
      rec('cs 13', '198.51.100.63', 27015, game: hlWon).copyWith(folder: 'cstrk13'),
      rec('cs b71', '198.51.100.64', 27015, game: hlWon).copyWith(folder: 'cstrk71'),
    ];
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{hlWon: csWonRows}))..setTab(ServersTab.internet);
    m.settings
      ..set('games.pinned', 'halflife_won')
      ..set('games.recent', '');
    m.chooseGame(hlWon);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m);
    t.view.physicalSize = const Size(1200, 744);
    await t.pump();

    expect(m.modName('$hlWon${sep}cstrk61'), 'Counter-Strike Beta 6.1');
    expect(m.modName('$hlWon${sep}cstrk52'), 'Counter-Strike Beta 5.2');
    expect(m.modName('$hlWon${sep}cstrk13'), 'Counter-Strike 1.3');
    expect(m.modName('$hlWon${sep}cstrk71'), 'Counter-Strike Beta 7.1');
    expect(m.modName('$hlWon${sep}cstrk65'), 'Counter-Strike Beta 6.5');
    expect(m.modName('$hlWon${sep}cstrk66'), 'Counter-Strike Beta 6.6');
    expect(m.modName('$hlWon${sep}cstrk70'), 'Counter-Strike Beta 7.0');
    expect(m.modName('$hlWon${sep}cstrk10'), 'Counter-Strike 1.0');
    expect(m.modName('$hlWon${sep}cstrk11'), 'Counter-Strike 1.1');
    expect(m.modName('$hlWon${sep}cstrk15'), 'Counter-Strike 1.5');

    await t.tap(key('fold:$hlWon'));
    await t.pump();
    expect(find.descendant(of: key('game:$hlWon${sep}cstrk61'), matching: find.text('Counter-Strike Beta 6.1')), findsOneWidget);
    expect(find.descendant(of: key('game:$hlWon${sep}cstrk52'), matching: find.text('Counter-Strike Beta 5.2')), findsOneWidget);
    expect(find.descendant(of: key('game:$hlWon${sep}cstrk13'), matching: find.text('Counter-Strike 1.3')), findsOneWidget);
  });
}
