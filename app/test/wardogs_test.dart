import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey, SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw/ui/servers/country_flag.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/export_dialog.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label;
import 'package:rehlsw/ui/widgets/menus.dart' show MenuShots;
import 'package:rehlsw/web/web_join.dart' as web_join;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart' show pumpSkin, settle;
import 'support.dart';

class _MemStore implements ProtectedStore {
  final Map<String, String> _m = {};
  @override
  String? read(String name) => _m[name];
  @override
  bool write(String name, String value) {
    _m[name] = value;
    return true;
  }

  @override
  void remove(String name) => _m.remove(name);
}

class _StubUi implements JoinUi {
  int calls = 0;
  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    calls++;
    return 'Cancel';
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async {
    calls++;
    return null;
  }

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    calls++;
    return null;
  }

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async {
    calls++;
    return null;
  }

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    calls++;
    return ('Cancel', false);
  }

  @override
  void clipboard(String text) {}
}

class _StubLauncher implements ProcessLauncher {
  final List<String> opened = [];
  @override
  Future<String?> start(LaunchSpec spec) async => null;
  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return null;
  }
}

ServerRecord _wdRow(
  String key,
  String name, {
  int players = 10,
  bool locked = false,
  String map = 'Ozeti (Clear, midday)',
  String region = 'EU Central',
  String mode = 'KOTH',
  int queue = 0,
  String joinCode = '',
}) =>
    ServerRecord(
      name: name,
      game: 'WARDOGS',
      gameKey: 'wardogs',
      players: players,
      max: 100,
      map: map,
      mode: mode,
      region: region,
      queue: queue,
      version: key.startsWith('id') ? 'Community' : 'Official',
      password: locked,
      pingMs: 0,
      host: '',
      port: 0,
      invite: 'https://wardogserverlist.com/join?key=$key',
      joinCode: joinCode,
    );

void main() {
  test('WARDOGS servers show with unique keys, survive hideDead, cache round-trip, quickRefresh, and browser join', () async {
    final wd = catalog.byKey('wardogs')!;
    expect(wd.name, 'WARDOGS');
    expect(wd.steamApp, 1867240);

    final rows = [
      _wdRow(
        'id%7Cf4767a74-e0bc-49c1-a4c2-0b732008f965',
        '[GER] Feldlazarett.net #005',
        players: 100,
        map: 'Ozeti (Clear, midday)',
        joinCode: 'f4767a74-e0bc-49c1-a4c2-0b732008f965',
      ),
      _wdRow(
        'inst%7C93eebec3-7c0c-4a74-9bbf-002dec039f52',
        'Official #3',
        players: 0,
        locked: true,
        map: 'Bakurani (Rain, afternoon)',
        joinCode: '771643',
      ),
    ];
    final m = model(net: FakeNet(internet: {wd.name: rows}));
    m.setFilters(dead: true);
    expect(m.hideDead, isTrue);
    m.chooseGame(wd.name);
    await pumpEventQueue();

    expect(m.view.length, 2);
    expect({for (final r in m.view) r.key}.length, 2);
    expect(m.view[0].key, 'https://wardogserverlist.com/join?key=id%7Cf4767a74-e0bc-49c1-a4c2-0b732008f965');
    expect(m.view[0].address, 'f4767a74-e0bc-49c1-a4c2-0b732008f965');
    expect(m.view[1].key, 'https://wardogserverlist.com/join?key=inst%7C93eebec3-7c0c-4a74-9bbf-002dec039f52');
    expect(m.view[1].address, '771643');
    expect(m.view.every((r) => !r.address.contains('wardogserverlist.com') && r.address != ':0'), isTrue);
    expect(m.view.map((r) => r.rec.map).toList(), ['Ozeti (Clear, midday)', 'Bakurani (Rain, afternoon)']);

    // Cache serialization / deserialization preserves valid WARDOGS invite rows and joinCode and rejects untrusted URLs
    final cached = recordFromJson(rows[1].toCacheJson());
    expect(cached, isNotNull);
    expect(cached!.invite, rows[1].invite);
    expect(cached.joinCode, '771643');
    expect(cached.map, 'Bakurani (Rain, afternoon)');
    expect(recordFromJson({...rows.first.toCacheJson(), 'invite': 'https://evil.example/join?key=id%7C1'}), isNull);

    // Quick refresh delegates cleanly instead of collapsing rows to Endpoint('', 0)
    await m.quickRefresh();
    await pumpEventQueue();
    expect(m.view.length, 2);
    expect(m.view.every((r) => r.online), isTrue);

    // JoinController opens the browser URL directly without local exe or password prompt
    final ui = _StubUi();
    final launcher = _StubLauncher();
    final join = JoinController(model: m, ui: ui, launcher: launcher, store: _MemStore());
    final lockedRow = m.view.firstWhere((r) => r.rec.password);
    final out = await join.connect(lockedRow);
    expect(out.kind, 'url');
    expect(launcher.opened, [lockedRow.rec.invite]);
    expect(ui.calls, 0);
    join.dispose();
  });

  testWidgets('clicking WARDOGS row updates table Map column and Details band rules, caches repeat clicks, and falls back on error', (tester) async {
    final wd = catalog.byKey('wardogs')!;
    const commKey = 'id%7Cf4767a74-e0bc-49c1-a4c2-0b732008f965';
    const offKey = 'inst%7C93eebec3-7c0c-4a74-9bbf-002dec039f52';
    const commInvite = 'https://wardogserverlist.com/join?key=$commKey';
    const offInvite = 'https://wardogserverlist.com/join?key=$offKey';

    final detailBakurani = WardogsDetail(
      record: _wdRow(
        commKey,
        '[GER] Feldlazarett.net #005',
        players: 96,
        locked: true,
        map: 'Bakurani (Rain, afternoon)',
      ).copyWith(gameKey: 'wardogs'),
      rules: const <String, String>{
        'Weather': 'Rain, afternoon',
        'Region': 'EU Central',
        'Mode': 'KOTH',
        'Experience': 'Bakurani_KOTH_01',
        'ScorePeriod': '30s',
        'Queue': '7 waiting',
        'Build': 'CL 548173 (Shipping)',
        'Level': 'Any',
        'Cash': 'Any',
        'Join Code': 'f4767a74-e0bc-49c1-a4c2-0b732008f965',
      },
    );

    final net = FakeNet(
      internet: {
        wd.name: [
          _wdRow(commKey, '[GER] Feldlazarett.net #005', players: 90, map: 'Bakurani'),
          _wdRow(offKey, 'Official #3', players: 44, map: 'Ozeti'),
        ],
      },
      onWardogsDetail: (key, forceRefresh) async {
        if (key == commInvite) return detailBakurani;
        if (key == offInvite) throw StateError('simulated 503');
        return null;
      },
    );

    final m = model(net: net);
    m.chooseGame(wd.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);

    // Before click: snapshot map has no weather yet
    final commRow = m.view.firstWhere((r) => r.rec.invite == commInvite);
    expect(commRow.rec.map, 'Bakurani');
    expect(commRow.row.map, 'Bakurani');

    // First click on community WARDOGS row: updates table Map column + Details band rules, zero UDP queries
    await tester.tap(find.text('[GER] Feldlazarett.net #005'));
    await tester.pump();
    await tester.pump();

    expect(commRow.rec.map, 'Bakurani (Rain, afternoon)');
    expect(commRow.row.map, 'Bakurani (Rain, afternoon)');
    expect(commRow.rec.players, 96);
    expect(commRow.rec.password, isTrue);
    expect(commRow.online, isTrue);
    expect(net.lives, isEmpty);
    expect(net.probed, isEmpty);
    expect(net.wardogsDetailCalls.where((k) => k == commInvite).length, 1);

    // Table itself renders the updated map with weather, and DetailsBand renders map + clean rules
    expect(find.descendant(of: find.byType(ServerList), matching: find.text('Bakurani (Rain, afternoon)')), findsOneWidget);
    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('Bakurani (Rain, afternoon)')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Weather')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Rain, afternoon')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Queue')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('7 waiting')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Build')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('CL 548173 (Shipping)')), findsOneWidget);

    // Click official row whose detail fetch fails: row stays online with snapshot data, no error thrown
    final offRow = m.view.firstWhere((r) => r.rec.invite == offInvite);
    await tester.tap(find.text('Official #3'));
    await tester.pump();
    await tester.pump();

    expect(offRow.online, isTrue);
    expect(offRow.rec.map, 'Ozeti');
    expect(offRow.row.map, 'Ozeti');
    expect(find.descendant(of: band, matching: find.text('Ozeti')), findsOneWidget);

    // Re-click community row within 120 s: uses in-memory cache (no second fetch!)
    await tester.tap(find.text('[GER] Feldlazarett.net #005'));
    await tester.pump();
    await tester.pump();

    expect(net.wardogsDetailCalls.where((k) => k == commInvite).length, 1);
    expect(find.descendant(of: band, matching: find.text('Rain, afternoon')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  test('DetailsController race guard ignores stale WARDOGS response after selection switches', () async {
    final wd = catalog.byKey('wardogs')!;
    const key1 = 'id%7C11111111-1111-1111-1111-111111111111';
    const key2 = 'inst%7C22222222-2222-2222-2222-222222222222';
    const inv1 = 'https://wardogserverlist.com/join?key=$key1';
    const inv2 = 'https://wardogserverlist.com/join?key=$key2';
    final slow1 = Completer<WardogsDetail?>();

    final net = FakeNet(
      internet: {
        wd.name: [
          _wdRow(key1, 'Slow Community', map: 'Bakurani'),
          _wdRow(key2, 'Fast Official', map: 'Ozeti'),
        ],
      },
      onWardogsDetail: (key, _) {
        if (key == inv1) return slow1.future;
        return Future.value(
          WardogsDetail(
            record: _wdRow(key2, 'Fast Official', map: 'Ozeti (Clear, midday)'),
            rules: const {'Weather': 'Clear, midday', 'Join Code': '775858'},
          ),
        );
      },
    );

    final m = model(net: net);
    m.chooseGame(wd.name);
    await pumpEventQueue();
    final r1 = m.view.firstWhere((r) => r.rec.invite == inv1);
    final r2 = m.view.firstWhere((r) => r.rec.invite == inv2);

    final ctl = DetailsController(m);
    addTearDown(ctl.dispose);

    m.select(r1);
    ctl.follow(true);
    // Switch to r2 before r1 completes
    m.select(r2);
    ctl.follow(true);
    await pumpEventQueue();

    expect(identical(ctl.row, r2), isTrue);
    expect(ctl.live?.info?.map, 'Ozeti (Clear, midday)');
    expect(r2.row.map, 'Ozeti (Clear, midday)');

    // Now r1 finishes late: r1's table row updates, but DetailsController keeps r2's details!
    slow1.complete(
      WardogsDetail(
        record: _wdRow(key1, 'Slow Community', map: 'Bakurani (Rain, afternoon)'),
        rules: const {'Weather': 'Rain, afternoon'},
      ),
    );
    await pumpEventQueue();

    expect(r1.row.map, 'Bakurani (Rain, afternoon)');
    expect(identical(ctl.row, r2), isTrue);
    expect(ctl.live?.info?.map, 'Ozeti (Clear, midday)');
    expect(ctl.live?.rule('Weather'), 'Clear, midday');
  });

  test('WARDOGS defaults to Region ascending (players desc within region) without altering other games sort', () async {
    final wd = catalog.byKey('wardogs')!;
    final net = FakeNet(
      internet: {
        wd.name: [
          _wdRow('id%7C1111', 'NA Low', players: 12, region: 'NA East'),
          _wdRow('id%7C2222', 'EU Low', players: 25, region: 'EU Central'),
          _wdRow('id%7C2223', 'EU North Mid', players: 40, region: 'EU North'),
          _wdRow('id%7C3333', 'Asia High', players: 80, region: 'Asia East'),
          _wdRow('id%7C4444', 'EU High', players: 99, region: 'EU Central'),
          _wdRow('id%7C5555', 'NA High', players: 90, region: 'NA East'),
        ],
        q3: q3Net().internet[q3]!,
      },
    );
    final m = model(net: net);

    // Other games default to Players descending
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.isWardogsGame, isFalse);
    expect(m.sortColumn, 'players');
    expect(m.sortAsc, isFalse);

    // Switching to WARDOGS uses Country/Region (`country`) ascending with populated servers first within each region
    m.chooseGame(wd.name);
    await pumpEventQueue();
    expect(m.isWardogsGame, isTrue);
    expect(m.sortColumn, 'country');
    expect(m.sortAsc, isTrue);
    expect(m.view.map((r) => r.rec.name).toList(), [
      'Asia High',
      'EU High',
      'EU Low',
      'EU North Mid',
      'NA High',
      'NA Low',
    ]);
    expect(m.geoRegions, ['All', 'Asia East', 'EU', 'NA East']);
    m.setSplitEuRegions(true);
    expect(m.geoRegions, ['All', 'Asia East', 'EU Central', 'EU North', 'NA East']);
    m.setSplitEuRegions(false);
    expect(m.modes, ['All', 'Standard', 'Limited Gear', 'Infantry Only', 'Hardcore']);

    // Clicking Country again flips region order while keeping populated servers first inside each region
    m.sortBy('country');
    expect(m.sortAsc, isFalse);
    expect(m.view.map((r) => r.rec.name).toList(), [
      'NA High',
      'NA Low',
      'EU North Mid',
      'EU High',
      'EU Low',
      'Asia High',
    ]);

    // Manual sort override for WARDOGS stays isolated from other games
    m.sortBy('latency');
    expect(m.sortColumn, 'latency');
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.sortColumn, 'players');
    expect(m.sortAsc, isFalse);
  });

  test('WARDOGS sorts server names naturally within equal region and players and in name column', () async {
    final wd = catalog.byKey('wardogs')!;
    final net = FakeNet(
      internet: {
        wd.name: [
          _wdRow('inst%7C10', 'Official #10', players: 0, region: 'EU Central'),
          _wdRow('inst%7C2', 'Official #2', players: 0, region: 'EU Central'),
          _wdRow('inst%7C11', 'Official #11', players: 0, region: 'EU Central'),
          _wdRow('inst%7C1', 'Official #1', players: 0, region: 'EU Central'),
          _wdRow('inst%7C3', 'Official #3', players: 0, region: 'EU Central'),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame(wd.name);
    await pumpEventQueue();
    expect(m.sortColumn, 'country');
    expect(m.view.map((r) => r.rec.name).toList(), [
      'Official #1',
      'Official #2',
      'Official #3',
      'Official #10',
      'Official #11',
    ]);
    m.sortBy('name');
    expect(m.view.map((r) => r.rec.name).toList(), [
      'Official #1',
      'Official #2',
      'Official #3',
      'Official #10',
      'Official #11',
    ]);
    m.sortBy('name');
    expect(m.view.map((r) => r.rec.name).toList(), [
      'Official #11',
      'Official #10',
      'Official #3',
      'Official #2',
      'Official #1',
    ]);
    m.dispose();
  });

  testWidgets('WARDOGS shows Mode + Country flags, queue (+7) 100 / 100, combinable modifier checkboxes, live Servers (N), and ignores Latency < 50', (tester) async {
    final wd = catalog.byKey('wardogs')!;
    const emptyKey = 'inst%7C93eebec3-7c0c-4a74-9bbf-002dec039f52';
    const fullKey = 'id%7Cf4767a74-e0bc-49c1-a4c2-0b732008f965';
    const comboKey = 'id%7C55555555-e0bc-49c1-a4c2-0b732008f965';
    const hcKey = 'id%7C66666666-e0bc-49c1-a4c2-0b732008f965';
    final net = FakeNet(
      internet: {
        wd.name: [
          _wdRow(fullKey, 'EU Populated', players: 100, queue: 7, region: 'EU Central', mode: 'KOTH', map: 'Ozeti'),
          _wdRow(emptyKey, 'NA Empty', players: 0, region: 'NA East', mode: 'KOTH (Hardcore)', map: 'Bakurani'),
          _wdRow(comboKey, 'BR Combo', players: 84, region: 'South America', mode: 'KOTH (Infantry Only, Limited Gear)', map: 'Sabatulo'),
          _wdRow(hcKey, 'JP All3', players: 60, region: 'Asia East', mode: 'KOTH (Hardcore, Infantry Only, Limited Gear)', map: 'Zestafona'),
        ],
        q3: q3Net().internet[q3]!,
      },
      onWardogsDetail: (key, _) async => WardogsDetail(
        record: (key.contains(fullKey)
                ? _wdRow(fullKey, 'EU Populated', players: 100, queue: 7, region: 'EU Central', mode: 'KOTH', map: 'Ozeti (Clear, midday)')
                : _wdRow(emptyKey, 'NA Empty', players: 0, region: 'NA East', mode: 'KOTH (Hardcore)', map: 'Bakurani (Clear, morning)'))
            .copyWith(gameKey: 'wardogs'),
        rules: <String, String>{
          'Region': key.contains(fullKey) ? 'EU Central' : 'NA East',
          'Mode': key.contains(fullKey) ? 'KOTH' : 'KOTH (Hardcore)',
        },
      ),
    );
    final m = model(net: net);
    // Simulate Latency < 50 set on another game before switching to WARDOGS
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.setFilters(latency: 50);
    expect(m.fLatency, 50);

    m.chooseGame(wd.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    // Latency < 50 from Q3 must NOT hide WARDOGS servers or count as narrowing!
    expect(m.view.length, 4);
    expect(m.filtersNarrowing, isFalse);
    expect(m.filtersAtReset, isTrue);

    final ui = UiSettings(m.settings)
      ..setInfo(true)
      ..setFilters(true);
    await pumpApp(tester, m, ui: ui, size: const Size(1500, 900));

    // Permanent dynamic Servers (4) count in header
    String serversHeader() {
      final h = find.byKey(const ValueKey<String>('header:Servers'));
      return tester.widget<Label>(find.descendant(of: h, matching: find.byType(Label)).first).text;
    }

    expect(serversHeader(), 'Servers (4)');

    // Mode header is back to Mode; Country header shows WARDOGS regions with 3:2 flags
    final modeHeader = find.byKey(const ValueKey<String>('header:Mode'));
    expect(find.descendant(of: modeHeader, matching: find.text('Mode')), findsAtLeastNWidgets(1));
    expect(find.descendant(of: modeHeader, matching: find.text('Region')), findsNothing);
    expect(find.byKey(const ValueKey<String>('header:Country')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('header:Location')), findsNothing);

    final list = find.byType(ServerList);
    expect(find.descendant(of: list, matching: find.text('EU Central')), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('NA East')), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('South America')), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('Asia East')), findsOneWidget);
    final listFlags = tester.widgetList<CountryFlag>(find.descendant(of: list, matching: find.byType(CountryFlag))).map((f) => f.code).toSet();
    expect(listFlags, containsAll(<String>['REG:EU', 'REG:NA', 'REG:SA', 'REG:AS']));
    final listBadges = tester.widgetList<RegionBadge>(find.descendant(of: list, matching: find.byType(RegionBadge))).map((b) => b.label).toSet();
    expect(listBadges, containsAll(<String>['EU', 'NA', 'SA', 'AS']));
    // Raw REG: prefix must never appear in UI text, TSV copy, or CSV/TXT/JSON exports.
    expect(find.textContaining('REG:'), findsNothing);
    final exportRows = buildExportRows(m, m.view);
    for (final fmt in ExportFormat.values) {
      final exported = formatCustomExport(rows: exportRows, options: ExportOptions(format: fmt));
      expect(exported, isNot(contains('REG:')), reason: 'Export $fmt must not leak REG:');
    }

    // Queue (+7) 100 / 100 shown in Players column (and plain 0 / 100 without queue)
    expect(find.descendant(of: list, matching: find.text('(+7) 100 / 100')), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('0 / 100')), findsOneWidget);

    // DetailsBand also shows (+7) 100 / 100 when selecting queued server
    await tester.tap(find.text('EU Populated'));
    await tester.pump();
    await tester.pump();
    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('(+7) 100 / 100')), findsOneWidget);

    // FilterBand shows BOTH Mode and Region dropdowns, disabled Latency, and 3 combinable modifier checkboxes
    final filters = find.byType(FilterBand);
    expect(find.descendant(of: filters, matching: find.text('Mode')), findsOneWidget);
    expect(find.descendant(of: filters, matching: find.text('Region')), findsOneWidget);
    expect(tester.widget<ChoiceBox>(find.byKey(const ValueKey<String>('filter:latency'))).enabled, isFalse);
    expect(find.byKey(const ValueKey<String>('check:Limited Gear')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('check:Infantry Only')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('check:Hardcore')), findsOneWidget);

    // Combinable modifier checkboxes update list AND live Servers (N) count immediately
    await tester.tap(find.byKey(const ValueKey<String>('check:Limited Gear')));
    await tester.pump();
    expect(m.view.map((r) => r.rec.name).toSet(), {'BR Combo', 'JP All3'});
    expect(serversHeader(), 'Servers (2)');

    await tester.tap(find.byKey(const ValueKey<String>('check:Hardcore')));
    await tester.pump();
    expect(m.view.map((r) => r.rec.name).toList(), ['JP All3']);
    expect(serversHeader(), 'Servers (1)');

    // Reset clears modifier checkboxes and restores all 4 rows + Servers (4)
    await tester.tap(find.byKey(const ValueKey<String>('filter:reset')));
    await tester.pump();
    expect(m.fWdLimitedGear, isFalse);
    expect(m.fWdInfantryOnly, isFalse);
    expect(m.fWdHardcore, isFalse);
    expect(m.view.length, 4);
    expect(serversHeader(), 'Servers (4)');

    // Mode dropdown Standard shows only modifier-free server
    m.setFilters(mode: 'Standard');
    await tester.pump();
    expect(m.view.map((r) => r.rec.name).toList(), ['EU Populated']);
    expect(serversHeader(), 'Servers (1)');
    m.resetFilters();
    await tester.pump();

    // Selecting a 0-player WARDOGS row shows "The server does not list its players." (never "Nobody is playing.")
    await tester.tap(find.text('NA Empty'));
    await tester.pump();
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('The server does not list its players.')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Nobody is playing.')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('WARDOGS - NA East')), findsNothing);

    // Switching back to Quake 3 restores enabled Latency dropdown
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(tester.widget<ChoiceBox>(find.byKey(const ValueKey<String>('filter:latency'))).enabled, isTrue);

    await tester.pumpWidget(const SizedBox());

    // Classic 2003 filter bar shows Mode, Region, disabled Latency, and 3 modifier checkboxes for WARDOGS
    final (m2003, _, _) = await pumpSkin(tester, '2003', net: net);
    m2003.chooseGame(wd.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    final classicFilters = find.byKey(const ValueKey<String>('classic-filters'));
    expect(find.descendant(of: classicFilters, matching: find.text('Mode')), findsOneWidget);
    expect(find.descendant(of: classicFilters, matching: find.text('Region')), findsOneWidget);
    expect(find.descendant(of: classicFilters, matching: find.byKey(const ValueKey<String>('check:Limited Gear'))), findsOneWidget);
    expect(find.descendant(of: classicFilters, matching: find.byKey(const ValueKey<String>('check:Infantry Only'))), findsOneWidget);
    expect(find.descendant(of: classicFilters, matching: find.byKey(const ValueKey<String>('check:Hardcore'))), findsOneWidget);
    expect(tester.widget<ChoiceBox>(find.byKey(const ValueKey<String>('filter:latency'))).enabled, isFalse);
    await settle(tester);
  });

  testWidgets('WARDOGS 2-level sidebar tree (Tier -> Region): expand/collapse, counts, filtering, restart persistence, and accordion switch', (tester) async {
    const sep = ServersModel.modSep;
    Finder key(String k) => find.byKey(ValueKey<String>(k));
    final wd = catalog.byKey('wardogs')!;

    final wdRows = <ServerRecord>[
      _wdRow('inst%7Co-euc-1', 'Official EU Central #1', players: 90, region: 'EU Central'),
      _wdRow('inst%7Co-nae-1', 'Official NA East #1', players: 70, region: 'NA East'),
      _wdRow('id%7Cc-euw-1', 'Community EU West #1', players: 100, region: 'EU West'),
      _wdRow('id%7Cc-euw-2', 'Community EU West #2', players: 64, region: 'EU West'),
      _wdRow('id%7Cc-euc-1', 'Community EU Central #1', players: 80, region: 'EU Central'),
    ];
    final q3Rows = <ServerRecord>[
      rec('Q3 OSP 1', '198.51.100.1', 27960).copyWith(folder: 'osp'),
      rec('Q3 CPMA 1', '198.51.100.2', 27960).copyWith(folder: 'cpma'),
    ];

    final settings = plat.Settings()
      ..set('games.pinned', 'wardogs,quake3')
      ..set('games.recent', '');
    final fs = plat.MemFs();
    final net = FakeNet(internet: {wd.name: wdRows, q3: q3Rows});

    final m = ServersModel(
      catalog: catalog,
      net: net,
      settings: settings,
      fs: fs,
      userDir: '/user',
      now: () => DateTime.utc(2026, 12, 23, 12, 0),
    );
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.chooseGame(wd.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));

    // Hostile/broken WARDOGS sub-paths are rejected cleanly by chosenNameOf
    expect(m.chosenNameOf('WARDOGS$sep'), isNull);
    expect(m.chosenNameOf('WARDOGS${sep}unknown'), isNull);
    expect(m.chosenNameOf('WARDOGS${sep}community$sep'), isNull);
    expect(m.chosenNameOf('WARDOGS${sep}community$sep..\\..\\Windows'), isNull);
    expect(m.chosenNameOf('WARDOGS${sep}community${sep}eu-west${sep}extra'), isNull);
    expect(m.chosenNameOf('WARDOGS${sep}community${sep}EU West'), 'WARDOGS${sep}community${sep}eu-west');
    expect(m.gameLabel('WARDOGS${sep}community${sep}eu-west'), 'WARDOGS - Community - EU West');
    expect(m.iconOf('WARDOGS${sep}community${sep}eu-west'), m.iconOf('WARDOGS'));

    await pumpApp(tester, m, size: const Size(1280, 800));
    await tester.pump();

    const offNode = 'WARDOGS${sep}official';
    const commNode = 'WARDOGS${sep}community';
    const commEu = 'WARDOGS${sep}community${sep}eu';
    const commEuWest = 'WARDOGS${sep}community${sep}eu-west';
    const commEuCentral = 'WARDOGS${sep}community${sep}eu-central';
    const offEuCentral = 'WARDOGS${sep}official${sep}eu-central';
    const offEu = 'WARDOGS${sep}official${sep}eu';
    const offNaEast = 'WARDOGS${sep}official${sep}na-east';

    // Initially collapsed; counts and hierarchy match data (splitEuRegions defaults OFF -> EU collapsed)
    expect(key('fold:WARDOGS'), findsOneWidget);
    expect(key('game:$offNode'), findsNothing);
    expect(key('game:$commNode'), findsNothing);
    expect(m.countOf('WARDOGS'), '5');
    expect(m.countOf(offNode), '2');
    expect(m.countOf(commNode), '3');
    expect(m.countOf(commEu), '3');
    expect(m.countOf(offEu), '1');
    expect(m.countOf(offNaEast), '1');

    // Click WARDOGS -> expands level 1 tiers (Official before Community)
    await tester.tap(key('game:WARDOGS'));
    await tester.pump();
    expect(m.isOpen('WARDOGS'), isTrue);
    expect(settings.get('games.open'), 'wardogs');
    expect(key('game:$offNode'), findsOneWidget);
    expect(key('game:$commNode'), findsOneWidget);
    expect(key('fold:$offNode'), findsOneWidget);
    expect(key('fold:$commNode'), findsOneWidget);
    expect(tester.getTopLeft(key('game:$commNode')).dy, greaterThan(tester.getTopLeft(key('game:$offNode')).dy));
    expect(key('game:$commEu'), findsNothing);
    expect(m.view.length, 5);
    expect(m.filtersNarrowing, isFalse);

    // Click Community -> keeps base game == 'WARDOGS', syncs fVersion == 'Community', and expands collapsed EU node
    await tester.tap(key('game:$commNode'));
    await tester.pump();
    expect(m.game, 'WARDOGS');
    expect(m.fVersion, 'Community');
    expect(m.fGeoRegion, '');
    expect(m.activeSidebarGame, commNode);
    expect(m.isOpen('WARDOGS'), isTrue);
    expect(m.isOpen(commNode), isTrue);
    expect(m.isOpen(offNode), isFalse);
    expect(settings.get('games.open'), 'wardogs,wardogs/community');
    expect(settings.get('srv.game.0'), 'WARDOGS');
    expect(settings.get('srv.f.version'), 'Community');
    expect(key('game:$commEu'), findsOneWidget);
    expect(key('game:$commEuWest'), findsNothing);
    expect(key('game:$offEuCentral'), findsNothing);
    expect(m.view.map((r) => r.rec.name).toSet(), {
      'Community EU West #1',
      'Community EU West #2',
      'Community EU Central #1',
    });
    expect(m.filtersNarrowing, isTrue);

    // Enable splitEuRegions -> sidebar and Region dropdown both split EU into EU West (2) and EU Central (1)
    m.setSplitEuRegions(true);
    await tester.pump();
    expect(m.countOf(commEuWest), '2');
    expect(m.countOf(commEuCentral), '1');
    expect(key('game:$commEuWest'), findsOneWidget);
    expect(key('game:$commEuCentral'), findsOneWidget);
    expect(key('game:$commEu'), findsNothing);
    expect(tester.getTopLeft(key('game:$commEuCentral')).dy, greaterThan(tester.getTopLeft(key('game:$commEuWest')).dy));

    // Check 2-level visual indentation (depth 2 > depth 1 > depth 0) and depth-2 region flags
    final xL0 = tester.getRect(find.descendant(of: key('game:WARDOGS'), matching: find.text('WARDOGS')).first).left;
    final xL1 = tester.getRect(find.descendant(of: key('game:$commNode'), matching: find.text('Community')).first).left;
    final xL2 = tester.getRect(find.descendant(of: key('game:$commEuWest'), matching: find.text('EU West')).first).left;
    expect(xL1, greaterThan(xL0));
    expect(xL2, greaterThan(xL1));
    expect(
      tester.widget<CountryFlag>(find.descendant(of: key('game:$commEuWest'), matching: find.byType(CountryFlag))).code,
      'REG:EU',
    );
    expect(
      tester.widget<RegionBadge>(find.descendant(of: key('game:$commEuWest'), matching: find.byType(RegionBadge))).label,
      'EU',
    );
    expect(
      tester.widget<CountryFlag>(find.descendant(of: key('game:$commEuCentral'), matching: find.byType(CountryFlag))).code,
      'REG:EU',
    );
    expect(find.descendant(of: key('game:$commNode'), matching: find.byType(CountryFlag)), findsNothing);
    expect(find.textContaining('REG:'), findsNothing);

    // Click EU West -> syncs fVersion == 'Community' and fGeoRegion == 'EU West', keeping game == 'WARDOGS'
    await tester.tap(key('game:$commEuWest'));
    await tester.pump();
    expect(m.game, 'WARDOGS');
    expect(m.fVersion, 'Community');
    expect(m.fGeoRegion, 'EU West');
    expect(m.activeSidebarGame, commEuWest);
    expect(settings.get('srv.game.0'), 'WARDOGS');
    expect(settings.get('srv.f.version'), 'Community');
    expect(settings.get('srv.f.geoRegion'), 'EU West');
    expect(settings.get('games.open'), 'wardogs,wardogs/community');
    expect(m.view.map((r) => r.rec.name).toList(), [
      'Community EU West #1',
      'Community EU West #2',
    ]);
    expect(m.filtersNarrowing, isTrue);

    // Unrelated filter (Map) is preserved when switching between WARDOGS tiers/regions in sidebar
    m.setFilters(map: 'Ozeti');
    await tester.pump();
    await tester.tap(key('game:$commEuCentral'));
    await tester.pump();
    expect(m.fMap, 'Ozeti');
    expect(m.fVersion, 'Community');
    expect(m.fGeoRegion, 'EU Central');
    expect(m.activeSidebarGame, commEuCentral);
    m.setFilters(map: '');
    await tester.tap(key('game:$commEuWest'));
    await tester.pump();

    // 2-way sync: changing bottom filter dropdowns updates sidebar active node without contradictions
    m.setFilters(version: 'Official', geoRegion: 'NA East');
    await tester.pump();
    expect(m.activeSidebarGame, offNaEast);
    expect(m.view.map((r) => r.rec.name).toList(), ['Official NA East #1']);

    // Tab switch away to Lists and back preserves non-EU WARDOGS region specificity (NA East, not North America)
    m.setTab(ServersTab.lists);
    await tester.pump();
    m.setTab(ServersTab.internet);
    await tester.pump();
    expect(m.game, 'WARDOGS');
    expect(m.fVersion, 'Official');
    expect(m.fGeoRegion, 'NA East');
    expect(m.activeSidebarGame, offNaEast);
    expect(m.view.map((r) => r.rec.name).toList(), ['Official NA East #1']);

    // Reset clears Tier/Region and returns activeSidebarGame to WARDOGS root
    m.resetFilters();
    await tester.pump();
    expect(m.activeSidebarGame, 'WARDOGS');
    expect(m.view.length, 5);

    // Re-select Community > EU West before restart persistence test
    await tester.tap(key('game:$commEuWest'));
    await tester.pump();

    // Tab switch away and back keeps WARDOGS > Community > EU West selected and open
    m.setTab(ServersTab.lists);
    await tester.pump();
    m.setTab(ServersTab.internet);
    await tester.pump();
    expect(m.game, 'WARDOGS');
    expect(m.activeSidebarGame, commEuWest);
    expect(m.isOpen('WARDOGS'), isTrue);
    expect(m.isOpen(commNode), isTrue);
    expect(key('game:$commEuWest'), findsOneWidget);
    expect(m.view.length, 2);

    // Flush cache & tear down widget tree to simulate a clean restart of reHLSW
    m.saveCache();
    m.flushCache();
    await tester.pumpWidget(const SizedBox());
    m.dispose();

    // Restart: new ServersModel with persisted Settings + cache restores WARDOGS > Community > EU West immediately
    final m2 = ServersModel(
      catalog: catalog,
      net: FakeNet(internet: {wd.name: wdRows, q3: q3Rows}),
      settings: settings,
      fs: fs,
      userDir: '/user',
      now: () => DateTime.utc(2026, 12, 23, 12, 1),
    );
    await pumpApp(tester, m2, size: const Size(1280, 800));
    await tester.pump();

    expect(m2.game, 'WARDOGS');
    expect(m2.fVersion, 'Community');
    expect(m2.fGeoRegion, 'EU West');
    expect(m2.activeSidebarGame, commEuWest);
    expect(m2.isOpen('WARDOGS'), isTrue);
    expect(m2.isOpen(commNode), isTrue);
    expect(key('game:$commNode'), findsOneWidget);
    expect(key('game:$commEuWest'), findsOneWidget);
    expect(m2.view.map((r) => r.rec.name).toList(), [
      'Community EU West #1',
      'Community EU West #2',
    ]);

    // Turning splitEuRegions OFF collapses EU West to EU in both filter and sidebar while staying highlighted
    m2.setSplitEuRegions(false);
    await tester.pump();
    expect(m2.fGeoRegion, 'EU');
    expect(m2.activeSidebarGame, commEu);
    expect(key('game:$commEu'), findsOneWidget);
    expect(m2.view.length, 3);

    // Manual chevron collapse on level 1 hides level 2 regions while level 0 stays open
    await tester.tap(key('fold:$commNode'));
    await tester.pump();
    expect(m2.isOpen('WARDOGS'), isTrue);
    expect(m2.isOpen(commNode), isFalse);
    expect(key('game:$commEu'), findsNothing);
    expect(key('game:$commNode'), findsOneWidget);

    // Accordion switch to Quake 3 Arena collapses WARDOGS and expands Q3 mods
    await tester.tap(key('game:$q3'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(m2.isOpen(q3), isTrue);
    expect(m2.isOpen('WARDOGS'), isFalse);
    expect(m2.isOpen(commNode), isFalse);
    expect(key('game:$q3${sep}osp'), findsOneWidget);
    expect(key('game:$commNode'), findsNothing);

    // Switching back to WARDOGS collapses Q3 and re-opens WARDOGS tiers
    await tester.tap(key('game:WARDOGS'));
    await tester.pump();
    expect(m2.isOpen('WARDOGS'), isTrue);
    expect(m2.isOpen(q3), isFalse);
    expect(key('game:$q3${sep}osp'), findsNothing);
    expect(key('game:$offNode'), findsOneWidget);
    expect(key('game:$commNode'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    m2.dispose();
  });

  test('legacy srv.game.0 WARDOGS tier/region path migrates cleanly into base game + fVersion + fGeoRegion', () async {
    const sep = ServersModel.modSep;
    final wd = catalog.byKey('wardogs')!;
    final wdRows = <ServerRecord>[
      _wdRow('inst%7Co-euc-1', 'Official EU Central #1', players: 90, region: 'EU Central'),
      _wdRow('id%7Cc-euw-1', 'Community EU West #1', players: 100, region: 'EU West'),
      _wdRow('id%7Cc-euc-1', 'Community EU Central #1', players: 80, region: 'EU Central'),
    ];
    final settingsSplit = plat.Settings()
      ..set('srv.game.0', 'WARDOGS${sep}community${sep}eu-west')
      ..set('srv.splitEuRegions', '1');
    final mSplit = ServersModel(
      catalog: catalog,
      net: FakeNet(internet: {wd.name: wdRows}),
      settings: settingsSplit,
      fs: plat.MemFs(),
      userDir: '/user',
    );
    await mSplit.refreshAll();
    expect(mSplit.game, 'WARDOGS');
    expect(settingsSplit.get('srv.game.0'), 'WARDOGS');
    expect(settingsSplit.get('srv.f.version'), 'Community');
    expect(settingsSplit.get('srv.f.geoRegion'), 'EU West');
    expect(mSplit.fVersion, 'Community');
    expect(mSplit.fGeoRegion, 'EU West');
    expect(mSplit.activeSidebarGame, 'WARDOGS${sep}community${sep}eu-west');
    expect(mSplit.view.map((r) => r.rec.name).toList(), ['Community EU West #1']);
    mSplit.dispose();

    // Second restart loads persisted migrated filters directly from settings
    final mSplit2 = ServersModel(
      catalog: catalog,
      net: FakeNet(internet: {wd.name: wdRows}),
      settings: settingsSplit,
      fs: plat.MemFs(),
      userDir: '/user',
    );
    await mSplit2.refreshAll();
    expect(mSplit2.game, 'WARDOGS');
    expect(mSplit2.fVersion, 'Community');
    expect(mSplit2.fGeoRegion, 'EU West');
    expect(mSplit2.activeSidebarGame, 'WARDOGS${sep}community${sep}eu-west');
    expect(mSplit2.view.map((r) => r.rec.name).toList(), ['Community EU West #1']);
    mSplit2.dispose();

    // With splitEuRegions OFF, legacy eu-west migrates and collapses to EU
    final settingsCollapsed = plat.Settings()
      ..set('srv.game.0', 'WARDOGS${sep}community${sep}eu-west')
      ..set('srv.splitEuRegions', '0');
    final mCollapsed = ServersModel(
      catalog: catalog,
      net: FakeNet(internet: {wd.name: wdRows}),
      settings: settingsCollapsed,
      fs: plat.MemFs(),
      userDir: '/user',
    );
    await mCollapsed.refreshAll();
    expect(mCollapsed.game, 'WARDOGS');
    expect(settingsCollapsed.get('srv.game.0'), 'WARDOGS');
    expect(mCollapsed.fVersion, 'Community');
    expect(mCollapsed.fGeoRegion, 'EU');
    expect(mCollapsed.activeSidebarGame, 'WARDOGS${sep}community${sep}eu');
    expect(mCollapsed.view.map((r) => r.rec.name).toSet(), {'Community EU West #1', 'Community EU Central #1'});
    mCollapsed.dispose();
  });

  testWidgets('WARDOGS IP address column and Copy IP actions show and copy Join Code while Connect keeps join URL and other games keep ip:port', (tester) async {
    final wd = catalog.byKey('wardogs')!;
    const commCode = '6ae1a887-7166-4921-b7f1-ffced8271f5f';
    const commKey = 'id%7C$commCode';
    const offInst = '0097be78-6f2e-4e69-80c1-9ed3ae523d32';
    const offKey = 'inst%7C$offInst';
    const offCode = '771643';
    const rotatedCode = '882910';

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final net = FakeNet(
      internet: {
        wd.name: [
          _wdRow(commKey, 'Community JoinCode Test', players: 90, region: 'EU Central', joinCode: commCode),
          _wdRow(offKey, 'Official JoinCode Test', players: 80, region: 'EU Central', joinCode: offCode),
        ],
        q3: [rec('Q3 Classic', '198.51.100.42', 27960)],
      },
      onWardogsDetail: (key, _) async {
        if (key.contains(offInst)) {
          return WardogsDetail(
            record: _wdRow(offKey, 'Official JoinCode Test', players: 82, region: 'EU Central', joinCode: rotatedCode),
            rules: const {'Join Code': rotatedCode},
          );
        }
        return WardogsDetail(
          record: _wdRow(commKey, 'Community JoinCode Test', players: 90, region: 'EU Central', joinCode: commCode),
          rules: const {'Join Code': commCode},
        );
      },
    );

    final m = model(net: net);
    m.chooseGame(wd.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));

    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui, size: const Size(1500, 900));

    // Table IP address column renders Join Codes immediately on snapshot load, never wardogserverlist.com
    final list = find.byType(ServerList);
    final ipHeader = find.byKey(const ValueKey<String>('header:IP address'));
    expect(find.descendant(of: ipHeader, matching: find.text('Join Code')), findsOneWidget);
    expect(find.descendant(of: ipHeader, matching: find.text('IP address')), findsNothing);
    expect(find.descendant(of: list, matching: find.text(commCode)), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text(offCode)), findsOneWidget);
    expect(find.textContaining('wardogserverlist.com'), findsNothing);

    // Sorting by Join Code header still uses the 'ip' sort key and preserves column ID
    await tester.tap(ipHeader);
    await tester.pump();
    expect(m.sortColumn, 'ip');

    // Right-click column menu shows 'Join Code' with the existing 'column:IP address' key
    await tester.tap(ipHeader, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final colMenuItem = find.byKey(const ValueKey<String>('column:IP address'));
    expect(find.descendant(of: colMenuItem, matching: find.text('Join Code')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // Clicking Preview "Copy IP address" copies the plain community Join Code
    await tester.tap(find.text('Community JoinCode Test'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('details:copy')));
    await tester.pump();
    expect(copied, commCode);
    expect(m.note, 'Copied $commCode');

    // Context menu "Copy join code" copies the plain Join Code
    copied = null;
    await tester.tap(find.descendant(of: list, matching: find.text('Community JoinCode Test')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Copy IP address'), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('row-menu:copy-code')));
    await tester.pumpAndSettle();
    expect(copied, commCode);

    // Ctrl+C copies the Join Code
    copied = null;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(copied, commCode);

    // Exports (TXT, CSV, JSON) contain the Join Code and never the wardogserverlist.com URL
    final exportRows = buildExportRows(m, m.view);
    for (final fmt in ExportFormat.values) {
      final out = formatCustomExport(rows: exportRows, options: ExportOptions(format: fmt));
      expect(out, contains(commCode), reason: '$fmt export contains community Join Code');
      expect(out, contains(offCode), reason: '$fmt export contains official Join Code');
      expect(out, isNot(contains('wardogserverlist.com')), reason: '$fmt export must not contain join URL');
    }

    // Selecting Official server updates rotated Join Code from detail response and copies the fresh Join Code
    await tester.tap(find.text('Official JoinCode Test'));
    await tester.pump();
    await tester.pump();
    expect(find.descendant(of: list, matching: find.text(rotatedCode)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('details:copy')));
    await tester.pump();
    expect(copied, rotatedCode);

    // Connect STILL launches the real wardogserverlist.com join URL unchanged
    final stubUi = _StubUi();
    final launcher = _StubLauncher();
    final join = JoinController(model: m, ui: stubUi, launcher: launcher, store: _MemStore());
    final commRow = m.view.firstWhere((r) => r.rec.name == 'Community JoinCode Test');
    final offRow = m.view.firstWhere((r) => r.rec.name == 'Official JoinCode Test');
    expect((await join.connect(commRow)).kind, 'url');
    expect((await join.connect(offRow)).kind, 'url');
    expect(launcher.opened, [
      'https://wardogserverlist.com/join?key=$commKey',
      'https://wardogserverlist.com/join?key=$offKey',
    ]);
    join.dispose();

    // Non-WARDOGS games still show 'IP address' header and show/copy ip:port unchanged
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.descendant(of: ipHeader, matching: find.text('IP address')), findsOneWidget);
    expect(find.descendant(of: ipHeader, matching: find.text('Join Code')), findsNothing);
    expect(find.descendant(of: list, matching: find.text('198.51.100.42:27960')), findsOneWidget);
    await tester.tap(find.text('Q3 Classic'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('details:copy')));
    await tester.pump();
    expect(copied, '198.51.100.42:27960');

    await tester.pumpWidget(const SizedBox());

    // Classic 2003 skin also shows 'Join Code' for WARDOGS and 'IP address' for non-WARDOGS
    final (m2003, _, _) = await pumpSkin(tester, '2003', net: net);
    m2003.chooseGame(wd.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.descendant(of: ipHeader, matching: find.text('Join Code')), findsOneWidget);
    expect(find.descendant(of: ipHeader, matching: find.text('IP address')), findsNothing);
    m2003.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.descendant(of: ipHeader, matching: find.text('IP address')), findsOneWidget);
    expect(find.descendant(of: ipHeader, matching: find.text('Join Code')), findsNothing);
    await settle(tester);
  });

  test('WARDOGS snapshot lowers queue to 0, preserves cached weather within 120 s, and resets on map rotation or expiry', () async {
    final wd = catalog.byKey('wardogs')!;
    const key1 = 'id%7Caaaa1111-e0bc-49c1-a4c2-0b732008f965';
    const inv1 = 'https://wardogserverlist.com/join?key=$key1';
    var clockNow = DateTime.utc(2026, 12, 23, 12, 0);
    final snapshotRows = <ServerRecord>[
      _wdRow(key1, 'Queue Server', players: 100, queue: 7, map: 'Ozeti', joinCode: 'aaaa1111-e0bc-49c1-a4c2-0b732008f965'),
    ];

    final net = FakeNet(
      internet: {wd.name: snapshotRows},
      onWardogsDetail: (key, _) async => WardogsDetail(
        record: _wdRow(
          key1,
          'Queue Server',
          players: 100,
          queue: 7,
          map: 'Ozeti (Rain, afternoon)',
          joinCode: 'aaaa1111-e0bc-49c1-a4c2-0b732008f965',
        ),
        rules: const <String, String>{'Weather': 'Rain, afternoon', 'ScorePeriod': '30s'},
      ),
    );
    final m = model(net: net, now: () => clockNow);
    m.chooseGame(wd.name);
    await pumpEventQueue();
    final row = m.view.single;
    expect(row.rec.queue, 7);

    // Click fetches weather + detail cvars.
    await m.fetchWardogsDetail(row);
    expect(row.rec.map, 'Ozeti (Rain, afternoon)');
    expect(row.rec.raw?['Weather'], 'Rain, afternoon');

    // Snapshot refresh 30 s later: queue drops to 0, same base map Ozeti -> cached weather & raw preserved, queue lowered to 0!
    clockNow = clockNow.add(const Duration(seconds: 30));
    net.internet[wd.name] = [
      _wdRow(key1, 'Queue Server', players: 88, queue: 0, map: 'Ozeti', joinCode: 'aaaa1111-e0bc-49c1-a4c2-0b732008f965'),
    ];
    await m.refreshAll(purge: false);
    expect(m.view.single.rec.queue, 0, reason: 'snapshot must lower queue cleanly down to 0');
    expect(m.view.single.rec.players, 88);
    expect(m.view.single.rec.map, 'Ozeti (Rain, afternoon)', reason: 'cached weather preserved while baseMap matches and age < 120 s');
    expect(m.view.single.rec.raw?['Weather'], 'Rain, afternoon');

    // Snapshot refresh after map rotates to Bakurani -> resets to bare map name and clears stale weather cvars!
    clockNow = clockNow.add(const Duration(seconds: 20));
    net.internet[wd.name] = [
      _wdRow(key1, 'Queue Server', players: 92, queue: 0, map: 'Bakurani', joinCode: 'aaaa1111-e0bc-49c1-a4c2-0b732008f965'),
    ];
    await m.refreshAll(purge: false);
    expect(m.view.single.rec.map, 'Bakurani', reason: 'map rotation resets weather suffix');
    expect(m.view.single.rec.raw, isNull);

    // Re-fetch weather for Bakurani, then expire cache (> 120 s) -> resets to bare Bakurani on snapshot refresh.
    net.onWardogsDetail = (key, _) async => WardogsDetail(
      record: _wdRow(key1, 'Queue Server', players: 92, queue: 0, map: 'Bakurani (Fog, night)', joinCode: 'aaaa1111-e0bc-49c1-a4c2-0b732008f965'),
      rules: const <String, String>{'Weather': 'Fog, night'},
    );
    await m.fetchWardogsDetail(m.view.single);
    expect(m.view.single.rec.map, 'Bakurani (Fog, night)');
    clockNow = clockNow.add(const Duration(seconds: 125));
    await m.refreshAll(purge: false);
    expect(m.view.single.rec.map, 'Bakurani', reason: 'expired cache resets to bare map name');
    expect(net.wardogsDetailCalls.where((k) => k == inv1).length, 2);
    m.dispose();
  });

  test('WARDOGS manual Quick refresh enriches populated/filtered rows, caps at 60, skips on auto:true, supports Stop, and aborts on 429', () async {
    final wd = catalog.byKey('wardogs')!;

    // 1) Large filtered list (> 25 rows): prioritizes populated rows, excludes empty rows, hard-caps at 60, skips on auto: true.
    final manyRows = <ServerRecord>[
      for (var i = 0; i < 65; i++)
        _wdRow('id%7Cpop-${i.toString().padLeft(3, '0')}', 'Pop $i', players: 10 + (i % 50), map: 'Ozeti'),
      for (var i = 0; i < 10; i++)
        _wdRow('id%7Cemp-${i.toString().padLeft(3, '0')}', 'Empty $i', players: 0, map: 'Bakurani'),
    ];
    final net1 = FakeNet(
      internet: {wd.name: manyRows},
      onWardogsDetail: (key, _) async => WardogsDetail(
        record: _wdRow(key.split('key=').last, 'Server', players: 20, map: 'Ozeti (Clear, midday)'),
        rules: const {'Weather': 'Clear, midday'},
      ),
    );
    final m1 = model(net: net1)..wardogsQuickRefreshBatchGap = Duration.zero;
    m1.chooseGame(wd.name);
    await pumpEventQueue();

    // auto: true must NEVER call wardogsDetail.
    await m1.quickRefresh(auto: true);
    expect(net1.wardogsDetailCalls, isEmpty, reason: 'auto: true must not fetch weather details');

    // Manual quickRefresh(auto: false): enriches at most 60 populated rows and 0 empty rows (since 75 > 25).
    await m1.quickRefresh(auto: false);
    expect(net1.wardogsDetailCalls.length, 60, reason: 'hard cap 60 rows per click');
    expect(net1.wardogsDetailCalls.any((k) => k.contains('emp-')), isFalse, reason: 'empty rows excluded when filtered > 25');
    m1.dispose();

    // 2) Small filtered list (<= 25 rows): empty rows ARE included after populated rows.
    final smallRows = <ServerRecord>[
      _wdRow('id%7Csmall-pop', 'Small Pop', players: 40, map: 'Ozeti'),
      _wdRow('id%7Csmall-emp', 'Small Emp', players: 0, map: 'Bakurani'),
    ];
    final net2 = FakeNet(
      internet: {wd.name: smallRows},
      onWardogsDetail: (key, _) async => WardogsDetail(
        record: _wdRow(
          key.split('key=').last,
          key.contains('pop') ? 'Small Pop' : 'Small Emp',
          players: key.contains('pop') ? 40 : 0,
          map: key.contains('pop') ? 'Ozeti (Clear, midday)' : 'Bakurani (Rain, morning)',
        ),
        rules: const {'Weather': 'Clear, midday'},
      ),
    );
    final m2 = model(net: net2)..wardogsQuickRefreshBatchGap = Duration.zero;
    m2.chooseGame(wd.name);
    await pumpEventQueue();
    await m2.quickRefresh(auto: false);
    expect(net2.wardogsDetailCalls.length, 2);
    expect(net2.wardogsDetailCalls.first, contains('small-pop'), reason: 'populated rows prioritized first');
    expect(m2.view.firstWhere((r) => r.rec.name == 'Small Emp').rec.map, 'Bakurani (Rain, morning)');
    m2.dispose();

    // 3) HTTP 429 rate-limit aborts immediately after first batch and sets status note.
    final rlRows = <ServerRecord>[
      for (var i = 0; i < 12; i++) _wdRow('id%7Crl-$i', 'RL $i', players: 50 - i, map: 'Ozeti'),
    ];
    final net3 = FakeNet(
      internet: {wd.name: rlRows},
    )..onWardogsDetailStatus = (_) => 429;
    final m3 = model(net: net3)..wardogsQuickRefreshBatchGap = Duration.zero;
    m3.chooseGame(wd.name);
    await pumpEventQueue();
    await m3.quickRefresh(auto: false);
    expect(net3.wardogsDetailCalls.length, lessThanOrEqualTo(4), reason: 'aborts immediately on 429 without starting batch 2');
    expect(m3.note, 'Weather lookup paused (rate limit).');
    m3.dispose();

    // 4) Stop refresh cancels enrichment cleanly mid-flight.
    final gate = Completer<WardogsDetail?>();
    final stopRows = <ServerRecord>[
      for (var i = 0; i < 12; i++) _wdRow('id%7Cst-$i', 'ST $i', players: 50 - i, map: 'Ozeti'),
    ];
    final net4 = FakeNet(
      internet: {wd.name: stopRows},
      onWardogsDetail: (_, _) => gate.future,
    );
    final m4 = model(net: net4)..wardogsQuickRefreshBatchGap = Duration.zero;
    m4.chooseGame(wd.name);
    await pumpEventQueue();
    final runFut = m4.quickRefresh(auto: false);
    await pumpEventQueue();
    expect(m4.scanning, isTrue);
    m4.stopRefresh();
    expect(m4.scanning, isFalse);
    gate.complete(null);
    await runFut;
    expect(net4.wardogsDetailCalls.length, lessThanOrEqualTo(4), reason: 'Stop refresh prevents subsequent batches');
    m4.dispose();
  });

  test('WARDOGS weather that arrives after Stop refresh changes no row and no cache, except for a row chosen meanwhile', () async {
    final wd = catalog.byKey('wardogs')!;
    final gates = <String, Completer<WardogsDetail?>>{};
    final net = FakeNet(
      internet: {
        wd.name: [_wdRow('id%7Cone', 'One', players: 50, map: 'Ozeti'), _wdRow('id%7Ctwo', 'Two', players: 40, map: 'Ozeti')],
      },
      onWardogsDetail: (key, _) => (gates[key.split('key=').last] = Completer<WardogsDetail?>()).future,
    );
    final m = model(net: net)..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(m.dispose);
    m.chooseGame(wd.name);
    await pumpEventQueue();
    final run = m.quickRefresh(auto: false);
    await pumpEventQueue();
    expect(gates.keys, unorderedEquals(<String>['id%7Cone', 'id%7Ctwo']));
    ListRow named(String n) => m.view.firstWhere((r) => r.rec.name == n);
    final chosen = m.fetchWardogsDetail(named('Two'));
    expect(net.wardogsDetailCalls.length, 2, reason: 'the choice waits for the lookup under way');
    m.stopRefresh();
    for (final e in gates.entries.toList()) {
      e.value.complete(WardogsDetail(record: _wdRow(e.key, '', players: 7, map: 'Ozeti (Clear, midday)'), rules: const {'Weather': 'Clear, midday'}));
    }
    await run;
    expect(await chosen, isNotNull);
    expect((named('One').rec.map, named('One').rec.players), ('Ozeti', 50));
    expect((named('Two').rec.map, named('Two').rec.players), ('Ozeti (Clear, midday)', 7));
    // nothing was cached for the stopped one: it is asked again
    unawaited(m.fetchWardogsDetail(named('One')));
    expect(net.wardogsDetailCalls.length, 3);
    gates['id%7Cone']!.complete(null);
    await pumpEventQueue();
  });

  testWidgets('WARDOGS row menu: Copy join code and Copy N join codes, the web link as server link, Traceroute off', (tester) async {
    final wd = catalog.byKey('wardogs')!;
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final m = model(
      net: FakeNet(
        internet: {
          wd.name: [_wdRow('id%7C1111', 'One', players: 9, joinCode: '1111'), _wdRow('id%7C2222', 'Two', players: 8, joinCode: '2222')],
          q3: [rec('Q3 Classic', '198.51.100.42', 27960)],
        },
      ),
    );
    m.chooseGame(wd.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(false));
    Finder key(String k) => find.byKey(ValueKey<String>(k));
    Future<void> menu(String name) async {
      await tester.tap(find.descendant(of: find.byType(ServerList), matching: find.text(name)), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
    }

    await menu('One');
    expect(find.text('Copy join code'), findsOneWidget);
    MenuShots.on = true;
    addTearDown(() => MenuShots.on = false);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await menu('One');
    expect(MenuShots.text, contains('~Traceroute...'), reason: 'no address to trace');
    await tester.tap(key('row-menu:copy-link'));
    await tester.pumpAndSettle();
    expect(copied, 'https://wardogserverlist.com/join?key=id%7C1111');

    m.selectAll();
    await tester.pump();
    await menu('One');
    expect(find.text('Copy 2 join codes'), findsOneWidget);
    await tester.tap(key('row-menu:copy-code'));
    await tester.pumpAndSettle();
    expect(copied!.split(RegExp(r'[\r\n]+')).toSet(), {'1111', '2222'});

    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await menu('Q3 Classic');
    expect(find.text('Copy IP address'), findsOneWidget);
    expect(MenuShots.text, isNot(contains('~Traceroute...')));
    await tester.tap(key('row-menu:copy-link'));
    await tester.pumpAndSettle();
    expect(copied, startsWith('rehlsw://join/198.51.100.42:27960'));
    await tester.pumpWidget(const SizedBox());
  });

  test('WARDOGS Quick refresh prioritizes Wave 0 (selected + visible 0-player rows), sets probeTarget, and force-refreshes visible viewport', () async {
    final wd = catalog.byKey('wardogs')!;
    // 70 rows total (> 25): 10 empty EU Central rows at top of view, plus 60 populated NA East rows (100/100).
    final rows = <ServerRecord>[
      for (var i = 0; i < 10; i++)
        _wdRow('id%7Ceu-emp-$i', 'EU Empty $i', players: 0, region: 'EU Central', map: 'Bakurani'),
      for (var i = 0; i < 60; i++)
        _wdRow('id%7Cna-pop-${i.toString().padLeft(2, '0')}', 'NA Pop $i', players: 100, region: 'NA East', map: 'Ozeti'),
    ];
    final calls = <(String, bool)>[];
    final seenTargets = <int>[];
    final net = FakeNet(
      internet: {wd.name: rows},
      onWardogsDetail: (key, force) async {
        calls.add((key, force));
        return WardogsDetail(
          record: _wdRow(key.split('key=').last, 'Server', players: 50, map: 'Bakurani (Clear, morning)'),
          rules: const {'Weather': 'Clear, morning'},
        );
      },
    );
    final m = model(net: net)..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(m.dispose);
    m.chooseGame(wd.name);
    await pumpEventQueue();

    // Select an off-screen row (last row) and set viewport to first 12 rows (which includes all 10 0-player EU Central rows!).
    final lastRow = m.view.last;
    m.select(lastRow);
    await pumpEventQueue();
    calls.clear();
    // Expire or clear by selecting another row only after checking selection priority on an un-enriched row:
    final targetSelected = m.view[m.view.length - 2];
    // Set viewport to rows 0..11 (12 visible rows, including all 10 empty EU Central rows).
    m.setViewport(0, 12, userScroll: false);
    // Select targetSelected via toggleSelect without triggering select()'s background fetch.
    m.toggleSelect(targetSelected);

    void trackProgress() {
      final g = m.internetList;
      if (g != null && g.scanning && g.probeTarget > 0) {
        seenTargets.add(g.probeTarget);
      }
    }

    m.progressTick.addListener(trackProgress);
    await m.quickRefresh(auto: false);
    m.progressTick.removeListener(trackProgress);

    expect(calls.length, 60, reason: 'capped at 60 rows');
    expect(seenTargets, isNotEmpty, reason: 'probeTarget must be set for N of M status');
    expect(seenTargets.first, 60);
    // Selected row comes first in Wave 0, followed by visible 0-player rows ahead of off-screen 100/100 rows.
    expect(calls.first.$1, targetSelected.rec.invite);
    final first12Keys = calls.take(12).map((c) => c.$1).toList();
    for (var i = 0; i < 10; i++) {
      expect(
        first12Keys.any((k) => k.contains('eu-emp-$i')),
        isTrue,
        reason: 'visible 0-player row eu-emp-$i must be enriched in Wave 0 even when filtered.length > 25',
      );
    }
    expect(calls.every((c) => c.$2 == true), isTrue, reason: 'expired/missing rows pass forceRefresh: true');

    // Second manual click while Wave 0 is fully cached: force-refreshes selected/visible viewport rows bounded to viewport count (5)!
    final smallSet = <ServerRecord>[
      for (var i = 0; i < 15; i++)
        _wdRow('id%7Cfresh-${i.toString().padLeft(2, '0')}', 'Fresh $i', players: 100 - i, region: 'EU Central', map: 'Bakurani'),
    ];
    net.internet[wd.name] = smallSet;
    await m.refreshAll(purge: true);
    await pumpEventQueue();
    m.setViewport(0, 5, userScroll: false);
    calls.clear();
    // First click enriches all 15 rows (5 visible + 10 buffer).
    await m.quickRefresh(auto: false);
    expect(calls.length, 15);
    calls.clear();
    // Second manual click has no un-enriched rows in Wave 0 -> force-refreshes ONLY the 5 visible viewport rows!
    await m.quickRefresh(auto: false);
    expect(calls.length, 5, reason: 'manual click when Wave 0 is cached refreshes visible viewport count only');
    expect(calls.every((c) => c.$2 == true), isTrue, reason: 'manual Wave 0 refresh forces fresh weather');
  });

  test('WARDOGS works in Lists and History: addToList, dedup, refreshEntries (rate-limited, 120s cache), refreshRow, and refreshRows', () async {
    final wd = catalog.byKey('wardogs')!;
    const k1 = 'id%7Cfav-1111';
    const k2 = 'inst%7Cfav-2222';
    const inv1 = 'https://wardogserverlist.com/join?key=$k1';
    const inv2 = 'https://wardogserverlist.com/join?key=$k2';
    var clockNow = DateTime.utc(2026, 12, 29, 12, 0);
    final detailCalls = <(String, bool)>[];

    final net = FakeNet(
      internet: {
        wd.name: [
          _wdRow(k1, 'WD Fav One', players: 30, map: 'Bakurani', joinCode: 'fav-1111'),
          _wdRow(k2, 'WD Fav Two', players: 40, map: 'Ozeti', joinCode: '771643'),
        ],
      },
      onWardogsDetail: (key, force) async {
        detailCalls.add((key, force));
        return WardogsDetail(
          record: _wdRow(
            key.split('key=').last,
            key == inv1 ? 'WD Fav One Live' : 'WD Fav Two Live',
            players: key == inv1 ? 55 : 66,
            map: key == inv1 ? 'Bakurani (Clear, morning)' : 'Ozeti (Rain, afternoon)',
            joinCode: key == inv1 ? 'fav-1111' : '771643',
          ),
          rules: const {'Weather': 'Clear, morning'},
        );
      },
    );

    final m = model(net: net, now: () => clockNow)..wardogsQuickRefreshBatchGap = Duration.zero;
    m.settings.set('servers.refreshSeconds', '30');
    addTearDown(m.dispose);
    m.chooseGame(wd.name);
    await pumpEventQueue();
    final internetRows = List<ListRow>.of(m.view);
    expect(internetRows.length, 2);

    // Add both WARDOGS servers to Favorites; verify distinct entries and isFavorite.
    expect(m.addToList(ServersModel.favorites, internetRows), 2);
    expect(m.lists.entries(ServersModel.favorites).length, 2);
    expect(m.isFavorite(internetRows[0]), isTrue);
    expect(m.isFavorite(internetRows[1]), isTrue);
    // Adding again deduplicates cleanly.
    expect(m.addToList(ServersModel.favorites, [internetRows[0]]), 0);

    // Switch to Lists tab (let tab-open refresh settle), then run manual refreshEntries(all: true) -> uses WARDOGS batch, ZERO UDP probes!
    m.setTab(ServersTab.lists);
    await pumpEventQueue();
    expect(m.view.length, 2);
    expect(m.view.map((r) => r.key).toSet(), {inv1, inv2});
    expect(net.probed, isEmpty, reason: 'tab-open refresh on WARDOGS favorites must never enter the UDP probe pool');
    detailCalls.clear();
    net.probed.clear();

    await m.refreshEntries(all: true);
    expect(net.probed, isEmpty, reason: 'WARDOGS favorites must never enter the UDP probe pool');
    expect(detailCalls.length, 2);
    expect(detailCalls.every((c) => c.$2 == true), isTrue, reason: 'manual refreshEntries(all: true) passes forceRefresh: true');
    expect(m.view.firstWhere((r) => r.key == inv1).rec.map, 'Bakurani (Clear, morning)');
    expect(m.view.firstWhere((r) => r.key == inv2).rec.map, 'Ozeti (Rain, afternoon)');

    // Background auto-refresh tick 70 s later (< 120 s WARDOGS cache TTL): ZERO network requests!
    clockNow = clockNow.add(const Duration(seconds: 70));
    detailCalls.clear();
    await m.refreshEntries(all: false);
    expect(detailCalls, isEmpty, reason: 'background auto-refresh respects 120 s WARDOGS detail cache');

    // After 130 s total (> 120 s TTL): background auto-refresh refreshes cleanly with forceRefresh: false.
    clockNow = clockNow.add(const Duration(seconds: 60));
    await m.refreshEntries(all: false);
    expect(detailCalls.length, 2);
    expect(detailCalls.every((c) => c.$2 == false), isTrue);

    // Single-row refreshRow(force: true) and multi-row refreshRows force fresh fetches.
    detailCalls.clear();
    await m.refreshRow(m.view.first, force: true);
    expect(detailCalls, [(m.view.first.key, true)]);

    detailCalls.clear();
    await m.refreshRows(m.view);
    expect(detailCalls.length, 2);
    expect(detailCalls.every((c) => c.$2 == true), isTrue);

    // History tab with WARDOGS entry refreshes cleanly without UDP probes.
    m.history.record('WARDOGS', '', 0, 0, 'WD Hist', invite: inv1, joinCode: 'fav-1111');
    m.setTab(ServersTab.history);
    await pumpEventQueue();
    detailCalls.clear();
    net.probed.clear();
    await m.refreshEntries(all: true);
    expect(net.probed, isEmpty);
    expect(detailCalls, [(inv1, true)]);
    expect(m.view.single.rec.map, 'Bakurani (Clear, morning)');
  });

  testWidgets('Desktop row menu enables Refresh and Refresh N servers for WARDOGS rows', (tester) async {
    final wd = catalog.byKey('wardogs')!;
    final calls = <(String, bool)>[];
    final m = model(
      net: FakeNet(
        internet: {
          wd.name: [
            _wdRow('id%7Crm-1', 'Refresh One', players: 10, map: 'Bakurani', joinCode: 'rm-1'),
            _wdRow('id%7Crm-2', 'Refresh Two', players: 20, map: 'Ozeti', joinCode: 'rm-2'),
          ],
        },
        onWardogsDetail: (key, force) async {
          calls.add((key, force));
          final id = key.split('key=').last;
          return WardogsDetail(
            record: _wdRow(id, id.contains('rm-1') ? 'Refresh One' : 'Refresh Two', players: 33, map: 'Bakurani (Clear, midday)'),
            rules: const {'Weather': 'Clear, midday'},
          );
        },
      ),
    )..wardogsQuickRefreshBatchGap = Duration.zero;
    m.chooseGame(wd.name);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(false));

    MenuShots.on = true;
    addTearDown(() => MenuShots.on = false);

    // Single WARDOGS row: Refresh is enabled and triggers forceRefresh: true.
    await tester.tap(find.descendant(of: find.byType(ServerList), matching: find.text('Refresh One')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(MenuShots.text, isNot(contains('~Refresh')));
    calls.clear();
    await tester.tap(find.byKey(const ValueKey<String>('row-menu:refresh')));
    await tester.pumpAndSettle();
    expect(calls, [('https://wardogserverlist.com/join?key=id%7Crm-1', true)]);

    // Multi-selected WARDOGS rows: Refresh 2 servers is enabled and refreshes both with forceRefresh: true.
    m.selectAll();
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(ServerList), matching: find.text('Refresh One')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Refresh 2 servers'), findsOneWidget);
    calls.clear();
    await tester.tap(find.byKey(const ValueKey<String>('row-menu:refresh')));
    await tester.pumpAndSettle();
    expect(calls.length, 2);
    expect(calls.every((c) => c.$2 == true), isTrue);

    await tester.pumpWidget(const SizedBox());
  });

  test('WARDOGS CoreNet map rotation does not roll back to stale core cache and _entryRow seeds from cache without evicting', () async {
    final wd = catalog.byKey('wardogs')!;
    final clock = FakeClock();
    final rawNet = FakeNetwork(clock);
    final env = QueryEnv(catalog: catalog, net: rawNet, clock: clock);
    clearWardogsDetailCache(env, clearIdMap: true);
    final coreNet = CoreNet(env);

    var wallNow = DateTime.utc(2026, 12, 29, 12, 0);
    var currentMap = 'Bakurani';
    var detailHits = 0;

    rawNet.web[wardogsUrl] = (_, _) => HttpAnswer(
      200,
      Uint8List.fromList(utf8.encode(jsonEncode({
        'data': [
          {
            'id': 'inst-rot-1',
            'serverId': 'srv-rot-1',
            'name': 'Rotation Server',
            'type': 'community',
            'region': 'eu-central',
            'players': 60,
            'maxPlayers': 100,
            'map': {'base': currentMap, 'variant': currentMap},
          },
        ],
      }))),
    );
    rawNet.web['${wardogsDetailBaseUrl}srv-rot-1'] = (_, _) {
      detailHits++;
      return HttpAnswer(
        200,
        Uint8List.fromList(utf8.encode(jsonEncode({
          'data': {
            'id': 'inst-rot-1',
            'serverId': 'srv-rot-1',
            'name': 'Rotation Server',
            'type': 'community',
            'region': 'eu-central',
            'players': 65,
            'maxPlayers': 100,
            'map': {'base': currentMap, 'variant': currentMap},
            'attributes': {'Sky': 'str:DayEarlyClear'},
          },
        }))),
      );
    };

    final m = ServersModel(
      catalog: catalog,
      net: coreNet,
      settings: plat.Settings(),
      fs: plat.MemFs(),
      userDir: '/user',
      now: () => wallNow,
    )..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(m.dispose);
    m.chooseGame(wd.name);
    await pumpEventQueue();

    // Initial click populates both core and model caches with Bakurani.
    await m.fetchWardogsDetail(m.view.single);
    expect(m.view.single.rec.map, 'Bakurani (Clear, morning)');
    expect(detailHits, 1);

    // Add to Favorites and switch to Lists tab: _entryRow seeds from cache instead of evicting it (0 extra HTTP hits!).
    m.addToList(ServersModel.favorites, [m.view.single]);
    m.setTab(ServersTab.lists);
    await pumpEventQueue();
    expect(detailHits, 1, reason: 'Favorites row seeds from valid detail cache without evicting it');
    expect(m.view.single.rec.map, 'Bakurani (Clear, morning)');
    expect(m.view.single.rec.players, 65);

    // Return to Internet, rotate map Bakurani -> Ozeti, refresh snapshot, then click row: must NOT roll back to Bakurani!
    m.setTab(ServersTab.internet);
    await pumpEventQueue();
    currentMap = 'Ozeti';
    wallNow = wallNow.add(const Duration(seconds: 20));
    await m.refreshAll(purge: false);
    expect(m.view.single.rec.map, 'Ozeti');

    await m.fetchWardogsDetail(m.view.single);
    expect(detailHits, 2, reason: 'core cache evicted on map rotation so click fetches fresh Ozeti');
    expect(m.view.single.rec.map, 'Ozeti (Clear, morning)', reason: 'must never roll back to stale Bakurani');
  });

  test('WARDOGS 429 cooldown blocks 10 s Lists retries, propagates status to coalesced callers, and enforces shared max-4 concurrency', () async {
    final wd = catalog.byKey('wardogs')!;
    var wallNow = DateTime.utc(2026, 12, 29, 12, 0);
    const k1 = 'id%7Ccool-1';
    const inv1 = 'https://wardogserverlist.com/join?key=$k1';

    final net1 = FakeNet(
      internet: {
        wd.name: [_wdRow(k1, 'Cooldown Server', players: 30, map: 'Ozeti', joinCode: 'cool-1')],
      },
    )..onWardogsDetailStatus = (_) => 429;

    final m1 = model(net: net1, now: () => wallNow)..wardogsQuickRefreshBatchGap = Duration.zero;
    m1.settings.set('servers.refreshSeconds', '10');
    addTearDown(m1.dispose);
    m1.lists.add(ServersModel.favorites, [
      ListEntry(game: 'WARDOGS', host: '', port: 0, title: 'Cooldown Server', invite: inv1, joinCode: 'cool-1'),
    ]);
    m1.setTab(ServersTab.lists);
    await pumpEventQueue();
    expect(net1.wardogsDetailCalls.length, 1);

    // Next 10 s / 20 s / 30 s auto-refresh ticks must NOT hit the 429 API during the 60 s cooldown.
    for (final step in const [15, 15, 15]) {
      wallNow = wallNow.add(Duration(seconds: step));
      await m1.refreshEntries(all: false);
    }
    expect(net1.wardogsDetailCalls.length, 1, reason: 'cooldown blocks Lists/History retry storm');

    // After 60 s cooldown expires, refresh resumes cleanly.
    net1.onWardogsDetailStatus = null;
    net1.onWardogsDetail = (_, _) async => WardogsDetail(
      record: _wdRow(k1, 'Cooldown Server', players: 44, map: 'Ozeti (Clear, midday)', joinCode: 'cool-1'),
      rules: const {'Weather': 'Clear, midday'},
    );
    wallNow = wallNow.add(const Duration(seconds: 25));
    await m1.refreshEntries(all: false);
    expect(net1.wardogsDetailCalls.length, 2);
    expect(m1.view.single.rec.map, 'Ozeti (Clear, midday)');

    // Coalesced callers across tabs both update their own ListRow AND both receive 429 status.
    final gate = Completer<WardogsDetail?>();
    final net2 = FakeNet(
      internet: {
        wd.name: [_wdRow(k1, 'Shared Server', players: 10, map: 'Bakurani', joinCode: 'cool-1')],
      },
      onWardogsDetail: (key, _) async {
        final d = await gate.future;
        return d;
      },
    );
    final m2 = model(net: net2, now: () => wallNow)..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(m2.dispose);
    m2.chooseGame(wd.name);
    await pumpEventQueue();
    final internetRow = m2.view.single;
    m2.addToList(ServersModel.favorites, [internetRow]);
    final favRow = ListRow(
      _wdRow(k1, 'Shared Server', players: 0, map: '', joinCode: 'cool-1'),
      query: const Endpoint('', 0),
      asked: false,
    );

    final fA = m2.fetchWardogsDetail(internetRow);
    final fB = m2.fetchWardogsDetail(favRow);
    expect(net2.wardogsDetailCalls.length, 1, reason: 'concurrent calls coalesce into one fetch');
    gate.complete(WardogsDetail(
      record: _wdRow(k1, 'Shared Server', players: 77, queue: 3, map: 'Bakurani (Rain, afternoon)', joinCode: 'cool-1'),
      rules: const {'Weather': 'Rain, afternoon'},
    ));
    await Future.wait([fA, fB]);
    expect(internetRow.rec.map, 'Bakurani (Rain, afternoon)');
    expect(favRow.rec.map, 'Bakurani (Rain, afternoon)', reason: 'coalesced fetch updates second ListRow too');
    expect(favRow.rec.players, 77);
    expect(favRow.rec.queue, 3);

    // Cache hit advances askedAt so refreshEntries does not re-queue fresh cached rows every 10 s.
    wallNow = wallNow.add(const Duration(seconds: 40));
    await m2.fetchWardogsDetail(favRow);
    expect(favRow.askedAt, wallNow);

    // Coalesced 429 propagates to waiting caller.
    final gate429 = Completer<void>();
    final statuses = <int>[];
    final net3 = _CustomStatusWardogsNet(
      internet: {
        wd.name: [_wdRow(k1, 'RL Shared', players: 10, map: 'Bakurani', joinCode: 'cool-1')],
      },
      handler: (key, onStatus) async {
        await gate429.future;
        onStatus?.call(429);
        return null;
      },
    );
    final m3 = model(net: net3, now: () => wallNow);
    addTearDown(m3.dispose);
    m3.chooseGame(wd.name);
    await pumpEventQueue();
    final r3 = m3.view.single;
    final p1 = m3.fetchWardogsDetail(r3, onStatus: statuses.add);
    final p2 = m3.fetchWardogsDetail(r3, onStatus: statuses.add);
    gate429.complete();
    await Future.wait([p1, p2]);
    expect(statuses, [429, 429], reason: 'both primary and coalesced callers receive 429');

    // Shared model-level concurrency gate never exceeds 4 concurrent fetches even across overlapping calls.
    var active = 0;
    var peak = 0;
    final releaseGates = <Completer<WardogsDetail?>>[];
    final net4 = FakeNet(
      internet: {
        wd.name: [
          for (var i = 0; i < 8; i++) _wdRow('id%7Cconc-$i', 'Conc $i', players: 50, map: 'Ozeti', joinCode: 'conc-$i'),
        ],
      },
      onWardogsDetail: (key, _) async {
        active++;
        if (active > peak) peak = active;
        final c = Completer<WardogsDetail?>();
        releaseGates.add(c);
        try {
          return await c.future;
        } finally {
          active--;
        }
      },
    );
    final m4 = model(net: net4)..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(m4.dispose);
    m4.chooseGame(wd.name);
    await pumpEventQueue();
    final allFuts = <Future<WardogsDetail?>>[
      for (final r in m4.view) m4.fetchWardogsDetail(r, forceRefresh: true),
    ];
    await pumpEventQueue();
    expect(peak, 4, reason: 'shared concurrency gate caps concurrent WARDOGS detail fetches at 4');
    expect(releaseGates.length, 4);
    for (var i = 0; i < 4; i++) {
      releaseGates[i].complete(null);
    }
    await pumpEventQueue();
    expect(peak, 4);
    expect(releaseGates.length, 8);
    for (var i = 4; i < 8; i++) {
      releaseGates[i].complete(null);
    }
    await Future.wait(allFuts);
    expect(peak, 4);
  });

  test('WARDOGS Quick refresh aborts on snapshot failure, force-refreshes visible rows despite no-sky/buffer misses, and cancels on tab switch', () async {
    final wd = catalog.byKey('wardogs')!;

    // M3: Snapshot failure aborts Quick refresh with 0 detail calls.
    final netFail = FakeNet(
      internet: {
        wd.name: [_wdRow('id%7Cfail-1', 'Fail One', players: 40, map: 'Ozeti')],
      },
    );
    final mFail = model(net: netFail)..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(mFail.dispose);
    mFail.chooseGame(wd.name);
    await pumpEventQueue();
    netFail.scanError = StateError('snapshot 503');
    await mFail.quickRefresh(auto: false);
    expect(netFail.wardogsDetailCalls, isEmpty, reason: 'snapshot failure must abort detail batch');

    // M4: Visible row without " (" (no sky attribute) + uncached buffer row must NOT disable manual Wave 0 force-refresh.
    final calls = <(String, bool)>[];
    final rowsM4 = <ServerRecord>[
      for (var i = 0; i < 8; i++) _wdRow('id%7Cm4-$i', 'M4 $i', players: 50 - i, map: 'Bakurani'),
    ];
    final netM4 = FakeNet(
      internet: {wd.name: rowsM4},
      onWardogsDetail: (key, force) async {
        calls.add((key, force));
        // Row 0 has no Sky attribute (map stays bare 'Bakurani' with no ' (').
        // Buffer row 6 returns 404 (null, never cached).
        if (key.contains('m4-6')) return null;
        final map = key.contains('m4-0') ? 'Bakurani' : 'Bakurani (Clear, midday)';
        return WardogsDetail(
          record: _wdRow(key.split('key=').last, 'Server', players: 40, map: map),
          rules: const {'Region': 'EU Central'},
        );
      },
    );
    final m4 = model(net: netM4)..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(m4.dispose);
    m4.chooseGame(wd.name);
    await pumpEventQueue();
    m4.setViewport(0, 3, userScroll: false);
    await m4.quickRefresh(auto: false);
    calls.clear();
    // Second manual click: all 3 visible rows are cached (row 0 has no ' (', buffer row 6 was 404/uncached).
    // All 3 visible rows MUST be force-refreshed!
    await m4.quickRefresh(auto: false);
    final forcedVisible = calls.where((c) => c.$2 && (c.$1.contains('m4-0') || c.$1.contains('m4-1') || c.$1.contains('m4-2'))).toList();
    expect(forcedVisible.length, 3, reason: 'visible rows force-refresh even when one has no sky suffix and a buffer row 404d');

    // M9: Tab switch away from Internet cancels active WARDOGS Quick refresh batch.
    final tabGate = Completer<WardogsDetail?>();
    final netTab = FakeNet(
      internet: {
        wd.name: [for (var i = 0; i < 10; i++) _wdRow('id%7Ctab-$i', 'Tab $i', players: 50, map: 'Ozeti')],
      },
      onWardogsDetail: (_, _) => tabGate.future,
    );
    final mTab = model(net: netTab)..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(mTab.dispose);
    mTab.chooseGame(wd.name);
    await pumpEventQueue();
    final qr = mTab.quickRefresh(auto: false);
    await pumpEventQueue();
    expect(mTab.scanning, isTrue);
    mTab.setTab(ServersTab.lists);
    tabGate.complete(null);
    await qr;
    expect(netTab.wardogsDetailCalls.length, lessThanOrEqualTo(4), reason: 'tab switch cancels remaining Quick refresh batches');
    expect(mTab.internetList!.scanning, isFalse);

    // M9: Tab switch away from Lists cancels active WARDOGS refreshEntries batch and does not write a rate-limit note onto the new tab.
    final listGate = Completer<void>();
    final netListsTab = _CustomStatusWardogsNet(
      internet: const {},
      handler: (key, onStatus) async {
        await listGate.future;
        onStatus?.call(429);
        return null;
      },
    );
    final mListsTab = model(net: netListsTab)..wardogsQuickRefreshBatchGap = Duration.zero;
    addTearDown(mListsTab.dispose);
    mListsTab.lists.add(ServersModel.favorites, [
      for (var i = 0; i < 8; i++)
        ListEntry(
          game: 'WARDOGS',
          host: '',
          port: 0,
          title: 'Fav RL $i',
          invite: 'https://wardogserverlist.com/join?key=id%7Cfav-rl-$i',
          joinCode: 'fav-rl-$i',
        ),
    ]);
    mListsTab.setTab(ServersTab.lists);
    await pumpEventQueue();
    mListsTab.setTab(ServersTab.internet);
    listGate.complete();
    await pumpEventQueue();
    expect(netListsTab.wardogsDetailCalls.length, lessThanOrEqualTo(4), reason: 'tab switch cancels remaining Lists WARDOGS batches');
    expect(mListsTab.note, isEmpty, reason: 'cancelled Lists batch must not write rate-limit note onto Internet tab');
  });

  test('SS14/OpenTTD favorites skip UDP probes, DetailsController updates changed rule values, and Web Lite records WARDOGS history', () async {
    // M6: SS14 and OpenTTD invite-only rows in Lists skip UDP probing and remain online.
    final net = FakeNet();
    final m = model(net: net);
    addTearDown(m.dispose);
    m.lists.add(ServersModel.favorites, [
      ListEntry(game: 'Space Station 14', host: '', port: 0, title: 'SS14 Station', invite: 'ss14://5.196.40.85:1212'),
      ListEntry(game: 'OpenTTD', host: '', port: 0, title: 'OpenTTD Co-op', invite: '+ABC123'),
    ]);
    m.setTab(ServersTab.lists);
    await pumpEventQueue();
    await m.refreshEntries(all: true);
    expect(net.probed, isEmpty, reason: 'SS14 and OpenTTD invite rows must never be UDP-probed');
    expect(m.view.length, 2);
    expect(m.view.every((r) => r.online), isTrue);

    // L16: DetailsController._onModelRowsTick updates rules when value changes with equal rule count.
    final wd = catalog.byKey('wardogs')!;
    const key = 'id%7Crule-val-1';
    final wdNet = FakeNet(
      internet: {
        wd.name: [
          _wdRow(key, 'Rule Value Test', players: 40, map: 'Bakurani (Clear, morning)', joinCode: 'rule-val-1')
              .copyWith(raw: const {'Weather': 'Clear, morning', 'Queue': '1 waiting'}),
        ],
      },
      onWardogsDetail: (_, _) async => WardogsDetail(
        record: _wdRow(key, 'Rule Value Test', players: 40, map: 'Bakurani (Clear, morning)', joinCode: 'rule-val-1')
            .copyWith(raw: const {'Weather': 'Clear, morning', 'Queue': '9 waiting'}),
        rules: const {'Weather': 'Clear, morning', 'Queue': '9 waiting'},
      ),
    );
    final mRules = model(net: wdNet);
    addTearDown(mRules.dispose);
    mRules.chooseGame(wd.name);
    await pumpEventQueue();
    final ctl = DetailsController(mRules);
    addTearDown(ctl.dispose);
    final row = mRules.view.single;
    mRules.select(row);
    ctl.follow(true);
    await pumpEventQueue();
    expect(ctl.live?.rule('Queue'), '9 waiting');
    // Mutate same-length rule value on row and bump rowsTick.
    row.rec = row.rec.copyWith(raw: const {'Weather': 'Clear, morning', 'Queue': '15 waiting'});
    mRules.rowTouched(row);
    expect(ctl.live?.rule('Queue'), '15 waiting', reason: 'same-length rule value changes must refresh DetailsController');

    // M8: Web Lite JoinController records WARDOGS joins into History with invite and joinCode.
    final webLauncher = _StubLauncher();
    final webJoin = web_join.JoinController(
      model: mRules,
      ui: _StubUi(),
      launcher: webLauncher,
      store: _MemStore(),
    );
    addTearDown(webJoin.dispose);
    final out = await webJoin.connect(row);
    expect(out.kind, 'url');
    expect(mRules.history.all.length, 1);
    expect(mRules.history.all.single.invite, row.rec.invite);
    expect(mRules.history.all.single.joinCode, 'rule-val-1');
  });
}

class _CustomStatusWardogsNet extends FakeNet {
  _CustomStatusWardogsNet({required super.internet, required this.handler});
  final Future<WardogsDetail?> Function(String key, void Function(int status)? onStatus) handler;

  @override
  Future<WardogsDetail?> wardogsDetail(
    GameDef d,
    String serverKey, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
    void Function(int seconds)? onRetryAfter,
  }) {
    wardogsDetailCalls.add(serverKey);
    return handler(serverKey, onStatus);
  }
}
