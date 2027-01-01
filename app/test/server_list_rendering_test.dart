import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3;
import 'support.dart';

class _ScriptedScanNet extends FakeNet {
  _ScriptedScanNet({
    this.onScan,
    this.onViewportRequery,
  });

  final Future<InternetResult> Function(
    GameDef d,
    ListSink? listed,
    RowSink? found,
    ProbeProgress? progress,
    SourcesSink? sources,
  )? onScan;

  final Future<List<ServerRecord>> Function(
    GameDef d,
    List<Endpoint> eps,
    RowSink? found,
  )? onViewportRequery;

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async {
    if (onScan != null) {
      return onScan!(d, listed, found, progress, sources);
    }
    return super.scan(
      d,
      status: status,
      progress: progress,
      off: off,
      listed: listed,
      found: found,
      sources: sources,
      dropFakes: dropFakes,
      probeHost: probeHost,
      cancelled: cancelled,
    );
  }

  @override
  Future<List<ServerRecord>> viewportRequery(
    GameDef d,
    List<Endpoint> eps, {
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    if (onViewportRequery != null) {
      return onViewportRequery!(d, eps, found);
    }
    return super.viewportRequery(d, eps, found: found, cancelled: cancelled);
  }
}

void main() {
  testWidgets('duplicate row keys and duplicate instances never leave ghost rows across game or tab switches', (t) async {
    final l4d2 = catalog.byKey('left4dead2')!.name;
    final cod4 = catalog.byKey('callofduty4')!.name;
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        l4d2: <ServerRecord>[
          rec('L4D2 Alpha', '198.51.100.10', 27015, game: l4d2, players: 8, max: 8, ping: 20),
          rec('L4D2 Beta', '198.51.100.11', 27015, game: l4d2, players: 7, max: 8, ping: 25),
        ],
        cod4: const <ServerRecord>[],
        q3: <ServerRecord>[
          rec('Q3 Single', '198.51.100.50', 27960, game: q3, players: 4, max: 16, ping: 18),
        ],
      },
    );
    final m = model(net: net);
    await pumpApp(t, m, ui: UiSettings(m.settings)..setInfo(false));
    m.chooseGame(l4d2);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();

    // Force both a duplicate ListRow.key (distinct ListRow instances sharing host:port)
    // and a duplicate ListRow object reference to exercise the UI keying guard directly.
    final g = m.internetList!;
    final dupKeyRow = ListRow(
      rec('L4D2 Collide', '198.51.100.10', 27015, game: l4d2, players: 6, max: 8, ping: 30),
      query: const Endpoint('198.51.100.10', 27016),
      no: 2,
    );
    g.rows
      ..add(dupKeyRow)
      ..add(dupKeyRow);
    g.bump();
    m.rowsTick.value++;
    m.setFilters(dead: false, fake: false);
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('L4D2 Collide'), findsWidgets);

    // Switch to a 0-server game: zero L4D2 rows may remain painted.
    m.chooseGame(cod4);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(m.view, isEmpty);
    expect(find.text('L4D2 Alpha'), findsNothing);
    expect(find.text('L4D2 Collide'), findsNothing);

    // Switch to a short 1-row game: only Q3 Single appears.
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('Q3 Single'), findsOneWidget);
    expect(find.text('L4D2 Alpha'), findsNothing);
    expect(find.text('L4D2 Collide'), findsNothing);

    // Switch to empty Lists tab: zero ghost rows remain.
    m.setTab(ServersTab.lists);
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('Q3 Single'), findsNothing);
    expect(find.text('L4D2 Collide'), findsNothing);

    await t.pumpWidget(const SizedBox());
  });

  testWidgets('mutating ctl.rows between build and onPointerDown/onHover never throws RangeError', (t) async {
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          rec('Row 0', '198.51.100.1', 27960, players: 10, ping: 15),
          rec('Row 1', '198.51.100.2', 27960, players: 9, ping: 20),
        ],
      },
    );
    final m = model(net: net);
    await pumpApp(t, m, ui: UiSettings(m.settings)..setInfo(false));
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();

    final listBox = t.getRect(find.byType(ServerList));
    final firstRowRect = t.getRect(find.byKey(ValueKey<String>('row:${m.view.first.key}')));
    final rowH = firstRowRect.height;
    final listTop = firstRowRect.top;

    // Grow m.view from 2 rows to 6 rows without pumping a widget rebuild.
    final g = m.internetList!;
    for (var i = 2; i < 6; i++) {
      g.rows.add(
        ListRow(
          rec('Row $i', '198.51.100.${i + 1}', 27960, players: 10 - i, ping: 20 + i),
          query: Endpoint('198.51.100.${i + 1}', 27960),
          no: i,
        ),
      );
    }
    g.bump();
    m.rejudgeInternet();
    expect(m.view.length, 6);

    // Hover and click row index 4 (beyond the stale build-time length of 2).
    final row4Pos = Offset(listBox.left + 80, listTop + rowH * 4.5);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: row4Pos);
    await mouse.moveTo(row4Pos);
    await t.tapAt(row4Pos);
    expect(t.takeException(), isNull);
    expect(m.selected?.rec.name, 'Row 4');

    // Secondary click on row index 5 while widget still holds older build length.
    final row5Pos = Offset(listBox.left + 80, listTop + rowH * 5.5);
    await t.tapAt(row5Pos, buttons: kSecondaryMouseButton);
    expect(t.takeException(), isNull);
    expect(m.selected?.rec.name, 'Row 5');

    // Rebuild at 6 rows, then shrink to 1 row without pumping a widget rebuild.
    await t.pump();
    g.rows.removeRange(1, g.rows.length);
    g.bump();
    m.rejudgeInternet();
    expect(m.view.length, 1);

    // Hover and click at old row index 4 (now past live length 1).
    await mouse.moveTo(row4Pos);
    await t.tapAt(row4Pos);
    expect(t.takeException(), isNull);
    expect(m.selected, isNull);

    await t.pumpWidget(const SizedBox());
  });

  test('multi-instance query ports reporting same game port never create duplicate ListRow keys', () async {
    final l4d2 = catalog.byKey('left4dead2')!.name;
    final hold = Completer<void>();
    final listedRows = <ServerRecord>[
      ServerRecord(name: '', game: l4d2, players: 0, max: 0, map: '', pingMs: 0, host: '198.51.100.9', port: 27016, queryPort: 27016),
      ServerRecord(name: '', game: l4d2, players: 0, max: 0, map: '', pingMs: 0, host: '198.51.100.9', port: 27017, queryPort: 27017),
      ServerRecord(name: '', game: l4d2, players: 0, max: 0, map: '', pingMs: 0, host: '198.51.100.9', port: 27018, queryPort: 27018),
      // Single non-colliding server on another IP: must still rebind query port 7778 -> game port 7777.
      ServerRecord(name: '', game: l4d2, players: 0, max: 0, map: '', pingMs: 0, host: '198.51.100.20', port: 7778, queryPort: 7778),
    ];
    final ans1 = ServerRecord(name: 'Inst 1', game: l4d2, players: 8, max: 8, map: 'c1m1', pingMs: 20, host: '198.51.100.9', port: 27015, queryPort: 27016);
    final ans2 = ServerRecord(name: 'Inst 2', game: l4d2, players: 6, max: 8, map: 'c2m1', pingMs: 22, host: '198.51.100.9', port: 27015, queryPort: 27017);
    final ans3 = ServerRecord(name: 'Inst 3', game: l4d2, players: 4, max: 8, map: 'c3m1', pingMs: 24, host: '198.51.100.9', port: 27015, queryPort: 27018);
    final ansSingle = ServerRecord(name: 'Solo', game: l4d2, players: 5, max: 8, map: 'c4m1', pingMs: 18, host: '198.51.100.20', port: 7777, queryPort: 7778);

    final net = _ScriptedScanNet(
      onScan: (d, listed, found, progress, sources) async {
        listed?.call(listedRows);
        found?.call(ans1);
        found?.call(ans2);
        found?.call(ans3);
        found?.call(ansSingle);
        await hold.future;
        // Include duplicate/overlapping records in final result to exercise settle dedup too.
        return InternetResult(<ServerRecord>[ans1, ans2, ans3, ans1, ansSingle]);
      },
      onViewportRequery: (d, eps, found) async {
        final r1 = ans1.copyWith(players: 7, pingMs: 19);
        final r2 = ans2.copyWith(players: 5, pingMs: 21);
        found?.call(r1);
        found?.call(r2);
        return <ServerRecord>[r1, r2];
      },
    );

    var clockMono = const Duration(seconds: 10);
    final m = model(net: net, mono: () => clockMono);
    addTearDown(m.dispose);
    m.chooseGame(l4d2);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    // Mid-scan: all keys are unique and solo row rebound to 7777.
    final midRows = m.internetList!.rows;
    final midKeys = <String>{for (final r in midRows) r.key};
    expect(midKeys.length, midRows.length);
    expect(midKeys, containsAll(<String>['198.51.100.9:27015', '198.51.100.9:27017', '198.51.100.9:27018', '198.51.100.20:7777']));

    hold.complete();
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Post-settle: zero duplicate ListRow instances or keys.
    final finalRows = m.internetList!.rows;
    final finalKeys = <String>{for (final r in finalRows) r.key};
    final finalObjs = Set<ListRow>.identity()..addAll(finalRows);
    expect(finalKeys.length, finalRows.length);
    expect(finalObjs.length, finalRows.length);
    expect(finalRows.firstWhere((r) => r.key == '198.51.100.20:7777').rec.queryPort, 7778);

    // Viewport refresh matches byQuery before byGameRow and keeps keys unique.
    clockMono += const Duration(minutes: 5);
    await m.refreshViewport(periodic: true);
    final byKey = <String, ListRow>{for (final r in m.internetList!.rows) r.key: r};
    expect(byKey.length, m.internetList!.rows.length);
    expect(byKey['198.51.100.9:27015']!.rec.players, 7);
    expect(byKey['198.51.100.9:27017']!.rec.players, 5);
  });

  test('recordFromJson restores gameKey and ListRow.answer preserves existing gameKey', () {
    const src = ServerRecord(
      name: 'Doom Server',
      game: 'Doom',
      gameKey: 'zandronum',
      players: 4,
      max: 16,
      map: 'E1M1',
      pingMs: 35,
      host: '198.51.100.77',
      port: 10666,
      queryPort: 10666,
    );
    final raw = <String, Object?>{...src.toCacheJson(), 'gameKey': 'zandronum'};
    final restored = recordFromJson(raw);
    expect(restored, isNotNull);
    expect(restored!.gameKey, 'zandronum');

    final row = ListRow(restored, query: const Endpoint('198.51.100.77', 10666));
    row.answer(restored.copyWith(gameKey: '', players: 6, pingMs: 28));
    expect(row.rec.gameKey, 'zandronum');
    expect(row.rec.players, 6);
  });

  test('Doom shared-carrier scan reports combined probeTarget and asked progress instead of clamping to 58 of 58', () async {
    final doom = catalog.byKey('doom')!.name;
    final hold = Completer<void>();
    ProbeProgress? progressSink;
    SourcesSink? sourcesSink;
    RowSink? foundSink;

    final net = _ScriptedScanNet(
      onScan: (d, listed, found, progress, sources) async {
        progressSink = progress;
        sourcesSink = sources;
        foundSink = found;
        sources?.call(const <SourceSeen>[
          SourceSeen('master1.odamex.net', 144, 'direct'),
          SourceSeen('master.zandronum.com', 785, 'direct'),
        ]);
        for (var i = 0; i < 58; i++) {
          found?.call(
            ServerRecord(
              name: 'Doom $i',
              game: doom,
              gameKey: 'zandronum',
              players: 2,
              max: 16,
              map: 'E1M1',
              pingMs: 30,
              host: '198.51.100.${(i % 200) + 1}',
              port: 10666 + i,
              queryPort: 10666 + i,
            ),
          );
        }
        progress?.call(650, 590);
        await hold.future;
        return InternetResult(const <ServerRecord>[]);
      },
    );

    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(doom);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final g = m.internetList!;
    expect(progressSink, isNotNull);
    expect(sourcesSink, isNotNull);
    expect(foundSink, isNotNull);
    expect(g.sharedCarrierScan, isTrue);
    expect(g.probeTarget, 929);
    expect(g.scanTotal, 929);
    expect(g.statusLine, 'Scanning: 650 of 929 servers');

    // Even if probeTarget were 0 while listed is 58 and asked is 650, scanTotal never clamps below asked.
    final fallback = GameList(doom)
      ..listed = 58
      ..asked = 650
      ..answered = 590
      ..sharedCarrierScan = true;
    expect(fallback.scanTotal, 650);
    expect(fallback.statusLine, 'Scanning: 650 of 650 servers');

    hold.complete();
    await pumpEventQueue();
    expect(g.sharedCarrierScan, isFalse);
    expect(g.probeTarget, 0);
  });

  test('Valheim suppresses foreign zomboid sidebar sub-mod while legitimate multi-mod games keep sub-mods', () async {
    final valheim = catalog.byKey('valheim')!.name;
    final hlSteam = catalog.byKey('halflife_steam')!.name;
    final hlWon = catalog.byKey('halflife_won')!.name;
    final gmod = catalog.byKey('garrysmod')!.name;

    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        valheim: <ServerRecord>[
          for (var i = 0; i < 40; i++)
            rec('Valheim $i', '198.51.100.${i + 1}', 2456, game: valheim).copyWith(folder: 'valheim'),
          rec('Chez Reg', '207.6.58.145', 16261, game: valheim).copyWith(folder: 'zomboid'),
          rec('Chez Reg 2', '207.6.58.146', 16261, game: valheim).copyWith(folder: 'zomboid'),
        ],
        hlSteam: <ServerRecord>[
          rec('HL Valve', '198.51.101.1', 27015, game: hlSteam).copyWith(folder: 'valve'),
          rec('HL AG', '198.51.101.2', 27015, game: hlSteam).copyWith(folder: 'ag'),
        ],
        hlWon: <ServerRecord>[
          rec('WON CS', '198.51.102.1', 27015, game: hlWon).copyWith(folder: 'cstrike'),
          rec('WON Valve', '198.51.102.2', 27015, game: hlWon).copyWith(folder: 'valve'),
        ],
        q3: <ServerRecord>[
          rec('Q3 Base', '198.51.103.1', 27960, game: q3).copyWith(folder: 'baseq3'),
          rec('Q3 CPMA', '198.51.103.2', 27960, game: q3).copyWith(folder: 'cpma'),
        ],
        gmod: <ServerRecord>[
          for (var i = 0; i < 4; i++)
            rec('GMod Base $i', '198.51.104.${i + 1}', 27015, game: gmod).copyWith(folder: 'garrysmod'),
          for (var i = 0; i < 3; i++)
            rec('GMod TTT $i', '198.51.104.${i + 10}', 27015, game: gmod).copyWith(folder: 'terrortown'),
          rec('Stray Zomboid', '198.51.104.99', 16261, game: gmod).copyWith(folder: 'zomboid'),
        ],
      },
    );

    final m = model(net: net);
    addTearDown(m.dispose);

    m.chooseGame(valheim);
    await pumpEventQueue();
    expect(m.modsOf(valheim), isEmpty);

    m.chooseGame(hlSteam);
    await pumpEventQueue();
    expect(m.modsOf(hlSteam), contains('$hlSteam${ServersModel.modSep}ag'));

    m.chooseGame(hlWon);
    await pumpEventQueue();
    expect(m.modsOf(hlWon), contains('$hlWon${ServersModel.modSep}cstrike'));

    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.modsOf(q3), <String>['$q3${ServersModel.modSep}cpma']);

    m.chooseGame(gmod);
    await pumpEventQueue();
    expect(m.modsOf(gmod), <String>['$gmod${ServersModel.modSep}terrortown']);
  });

  testWidgets('ServerName gates caret color parsing by usesCaretColorCodes and nameRuns drops lone trailing caret', (t) async {
    expect(nameRuns('[AFK]{JoF}Erudition{^').map((r) => r.$1).join(), '[AFK]{JoF}Erudition{');
    expect(nameRuns('foo^^').map((r) => r.$1).join(), 'foo^^');
    expect(nameRuns('^').map((r) => r.$1).join(), '^');
    expect(nameRuns('^1Red^'), <(String, String?)>[('Red', '1')]);

    const cs16 = 'Counter-Strike 1.6';
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        cs16: <ServerRecord>[
          rec('Cute ^_^ Dust2 ^o^', '198.51.100.60', 27015, game: cs16, players: 4, max: 16, ping: 15),
        ],
        q3: <ServerRecord>[
          rec('^1Red ^7Rail^', '198.51.100.61', 27960, game: q3, players: 4, max: 16, ping: 18),
        ],
      },
    );
    final m = model(net: net);
    await pumpApp(t, m, ui: UiSettings(m.settings)..setInfo(false));

    // CS 1.6 does not use caret color codes: emoticons survive untouched.
    m.chooseGame(cs16);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();
    final csName = t.widget<ServerName>(find.byType(ServerName).first);
    expect(csName.caretCodes, isFalse);
    expect(find.text('Cute ^_^ Dust2 ^o^'), findsOneWidget);

    // Quake 3 uses caret color codes: ^1/^7 parsed and trailing ^ dropped.
    m.chooseGame(q3);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();
    final q3Name = t.widget<ServerName>(find.byType(ServerName).first);
    expect(q3Name.caretCodes, isTrue);
    expect(find.text('Red Rail', findRichText: true), findsOneWidget);

    await t.pumpWidget(const SizedBox());
  });

  testWidgets('ServerList invalidates cached _ServerRow immediately when only liveHiddenFakes changes on same rec', (t) async {
    const cs16 = 'Counter-Strike 1.6';
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        cs16: <ServerRecord>[
          rec('Overlay Cache Test', '198.51.100.70', 27015, game: cs16, players: 31, max: 32, ping: 15),
        ],
      },
    );
    final m = model(net: net);
    addTearDown(m.dispose);
    await pumpApp(t, m, ui: UiSettings(m.settings)..setInfo(false));
    m.chooseGame(cs16);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();

    final row = m.internetList!.rows.single;
    expect(find.text('31 / 32'), findsOneWidget);

    // Mutate only liveHiddenFakes without changing row.rec -> displayRevision bumps and row repaints 12 / 32!
    final revBefore = row.displayRevision;
    row.setLiveHiddenFakes(19, mono: m.mono(), map: row.rec.map, maxSlots: 32);
    expect(row.displayRevision, greaterThan(revBefore));
    m.rowTouched(row, occupancyChanged: true);
    await t.pump();
    expect(find.text('12 / 32'), findsOneWidget);
    expect(find.text('31 / 32'), findsNothing);

    // Expiring the overlay (same row.rec) repaints 31 / 32 immediately!
    row.clearLiveHiddenFakes();
    m.rowTouched(row, occupancyChanged: true);
    await t.pump();
    expect(find.text('31 / 32'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
  });
}
