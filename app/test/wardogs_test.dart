import 'dart:async';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey, SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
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
import 'package:rehlsw_core/rehlsw_core.dart';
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
          _wdRow('id%7C3333', 'Asia High', players: 80, region: 'Asia East'),
          _wdRow('id%7C4444', 'EU High', players: 99, region: 'EU Central'),
          _wdRow('id%7C5555', 'NA High', players: 90, region: 'NA East'),
        ],
        q3: q3Net().internet[q3]!,
      },
    );
    final m = model(net: net);

    // Other games keep Latency ascending as default
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.isWardogsGame, isFalse);
    expect(m.sortColumn, 'latency');
    expect(m.sortAsc, isTrue);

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
      'NA High',
      'NA Low',
    ]);
    expect(m.geoRegions, ['All', 'Asia East', 'EU Central', 'NA East']);
    expect(m.modes, ['All', 'Standard', 'Limited Gear', 'Infantry Only', 'Hardcore']);

    // Clicking Country again flips region order while keeping populated servers first inside each region
    m.sortBy('country');
    expect(m.sortAsc, isFalse);
    expect(m.view.map((r) => r.rec.name).toList(), [
      'NA High',
      'NA Low',
      'EU High',
      'EU Low',
      'Asia High',
    ]);

    // Manual sort override for WARDOGS stays isolated from other games
    m.sortBy('players');
    expect(m.sortColumn, 'players');
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.sortColumn, 'latency');
    expect(m.sortAsc, isTrue);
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
    const commEuWest = 'WARDOGS${sep}community${sep}eu-west';
    const commEuCentral = 'WARDOGS${sep}community${sep}eu-central';
    const offEuCentral = 'WARDOGS${sep}official${sep}eu-central';

    // Initially collapsed; counts and hierarchy match data
    expect(key('fold:WARDOGS'), findsOneWidget);
    expect(key('game:$offNode'), findsNothing);
    expect(key('game:$commNode'), findsNothing);
    expect(m.countOf('WARDOGS'), '5');
    expect(m.countOf(offNode), '2');
    expect(m.countOf(commNode), '3');
    expect(m.countOf(commEuWest), '2');
    expect(m.countOf(commEuCentral), '1');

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
    expect(key('game:$commEuWest'), findsNothing);
    expect(m.view.length, 5);
    expect(m.filtersNarrowing, isFalse);

    // Click Community -> filters table to 3 community servers and expands level 2 regions (EU West before EU Central)
    await tester.tap(key('game:$commNode'));
    await tester.pump();
    expect(m.game, commNode);
    expect(m.isOpen('WARDOGS'), isTrue);
    expect(m.isOpen(commNode), isTrue);
    expect(m.isOpen(offNode), isFalse);
    expect(settings.get('games.open'), 'wardogs,wardogs/community');
    expect(settings.get('srv.game.0'), commNode);
    expect(key('game:$commEuWest'), findsOneWidget);
    expect(key('game:$commEuCentral'), findsOneWidget);
    expect(key('game:$offEuCentral'), findsNothing);
    expect(tester.getTopLeft(key('game:$commEuCentral')).dy, greaterThan(tester.getTopLeft(key('game:$commEuWest')).dy));
    expect(m.view.map((r) => r.rec.name).toSet(), {
      'Community EU West #1',
      'Community EU West #2',
      'Community EU Central #1',
    });
    expect(m.filtersNarrowing, isFalse);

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

    // Click EU West -> filters table to 2 community EU West servers and persists full ancestor chain
    await tester.tap(key('game:$commEuWest'));
    await tester.pump();
    expect(m.game, commEuWest);
    expect(settings.get('srv.game.0'), commEuWest);
    expect(settings.get('games.open'), 'wardogs,wardogs/community');
    expect(m.view.map((r) => r.rec.name).toList(), [
      'Community EU West #1',
      'Community EU West #2',
    ]);
    expect(m.filtersNarrowing, isFalse);

    // Tab switch away and back keeps WARDOGS > Community > EU West selected and open
    m.setTab(ServersTab.lists);
    await tester.pump();
    m.setTab(ServersTab.internet);
    await tester.pump();
    expect(m.game, commEuWest);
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

    expect(m2.game, commEuWest);
    expect(m2.isOpen('WARDOGS'), isTrue);
    expect(m2.isOpen(commNode), isTrue);
    expect(key('game:$commNode'), findsOneWidget);
    expect(key('game:$commEuWest'), findsOneWidget);
    expect(m2.view.map((r) => r.rec.name).toList(), [
      'Community EU West #1',
      'Community EU West #2',
    ]);

    // Manual chevron collapse on level 1 hides level 2 regions while level 0 stays open
    await tester.tap(key('fold:$commNode'));
    await tester.pump();
    expect(m2.isOpen('WARDOGS'), isTrue);
    expect(m2.isOpen(commNode), isFalse);
    expect(key('game:$commEuWest'), findsNothing);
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
}
