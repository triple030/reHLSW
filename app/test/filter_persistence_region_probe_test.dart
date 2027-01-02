import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/geo_service.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const String _cs16 = 'Counter-Strike 1.6';
const String _l4d2 = 'Left 4 Dead 2';
const String _q3 = 'Quake 3 Arena';

class _RegionAwareFakeNet extends FakeNet {
  _RegionAwareFakeNet({super.internet});

  final List<Endpoint> lastRequeryEndpoints = <Endpoint>[];
  int? probeTargetDuringScan;
  ServersModel? observeModel;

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
    scans++;
    lastOff = off;
    lastSource = d.onlineSource;
    lastScanCancelled = cancelled;
    lastProbeHost = probeHost;
    final all = List<ServerRecord>.of(internet[d.name] ?? const <ServerRecord>[]);
    listed?.call(all);
    probeTargetDuringScan = observeModel?.internetList?.probeTarget;
    final unprobed = <String>{};
    final out = <ServerRecord>[];
    var asked = 0;
    var answered = 0;
    for (final f in all) {
      if (probeHost == null || probeHost(f.host)) {
        asked++;
        final live = f.copyWith(pingMs: f.pingMs > 0 ? f.pingMs : 28);
        answered++;
        found?.call(live);
        out.add(live);
      } else {
        unprobed.add('${f.host.toLowerCase()}:${f.port}');
        out.add(f.copyWith(pingMs: 0));
      }
    }
    progress?.call(asked, answered);
    return InternetResult(out, unprobedKeys: unprobed);
  }

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    lastRequeryEndpoints
      ..clear()
      ..addAll(eps);
    return super.requery(d, eps, progress: progress, found: found, cancelled: cancelled);
  }
}

void main() {
  late OfflineGeoIp geoDb;

  setUp(() {
    geoDb = OfflineGeoIp.fromBytes(
      OfflineGeoIp.encodeCsv(
        '8.8.1.0,8.8.1.255,DE\n'
        '9.9.1.0,9.9.1.255,US\n'
        '5.5.1.0,5.5.1.255,RU\n'
        '5.5.2.0,5.5.2.255,UA\n'
        '5.5.3.0,5.5.3.255,BY\n',
      ),
    );
    ServerRow.setGeoLookup(geoDb.lookup);
    GeoService.instance.setEnabled(true, syncGlobalHook: false);
  });

  tearDown(() {
    Lang.debugAsked = null;
    ServerRow.setGeoLookup(null);
    GeoService.instance.setEnabled(true, syncGlobalHook: false);
  });

  test('filter persistence keeps global filters across game switches and restart, resets game-specific filters, and isolates L4D2 Official', () {
    final fs = plat.MemFs();
    final store = plat.SettingsStore(fs: fs, dir: '/u');
    final settings = store.load();
    final m = ServersModel(
      catalog: catalog,
      net: FakeNet(),
      settings: settings,
      fs: fs,
      userDir: '/u',
      save: store.saveNow,
    );
    addTearDown(m.dispose);

    m.chooseGame(_cs16);
    m.setFilters(
      name: 'loki',
      map: 'de_dust2',
      mode: 'Classic',
      version: '1.1.2.7',
      geoRegion: 'EU',
      latency: 100,
      notFull: true,
      minPlayers: 1,
      noPassword: true,
      dead: true,
      fake: true,
      noBots: true,
    );

    // Switch from CS 1.6 to L4D2: global filters stay, game-specific filters clear.
    m.chooseGame(_l4d2);
    expect(m.fGeoRegion, 'EU');
    expect(m.fLatency, 100);
    expect(m.fNotFull, isTrue);
    expect(m.fMinPlayers, 1);
    expect(m.fNoPassword, isTrue);
    expect(m.hideDead, isTrue);
    expect(m.hideFake, isTrue);
    expect(m.fNoBots, isTrue);
    expect(m.fName, isEmpty);
    expect(m.fMap, isEmpty);
    expect(m.fMode, isEmpty);
    expect(m.fVersion, isEmpty);
    expect(m.fL4d2Official, isFalse);

    // Enable L4D2 Official Valve servers, then switch to Quake 3 Arena: L4D2 flag clears without affecting No bots.
    m.setFilters(l4d2Official: true, name: 'valve');
    expect(m.fL4d2Official, isTrue);
    m.chooseGame(_q3);
    expect(m.fL4d2Official, isFalse);
    expect(m.fName, isEmpty);
    expect(m.fGeoRegion, 'EU');
    expect(m.fLatency, 100);
    expect(m.fNotFull, isTrue);
    expect(m.fMinPlayers, 1);
    expect(m.fNoPassword, isTrue);
    expect(m.hideDead, isTrue);
    expect(m.hideFake, isTrue);
    expect(m.fNoBots, isTrue);

    // Reload from persisted settings.json: global filters survive restart.
    final reloaded = ServersModel(
      catalog: catalog,
      net: FakeNet(),
      settings: plat.SettingsStore(fs: fs, dir: '/u').load(),
      fs: fs,
      userDir: '/u',
    );
    addTearDown(reloaded.dispose);
    expect(reloaded.fGeoRegion, 'EU');
    expect(reloaded.fLatency, 100);
    expect(reloaded.fNotFull, isTrue);
    expect(reloaded.fMinPlayers, 1);
    expect(reloaded.fNoPassword, isTrue);
    expect(reloaded.hideDead, isTrue);
    expect(reloaded.hideFake, isTrue);
    expect(reloaded.fNoBots, isTrue);
    expect(reloaded.fL4d2Official, isFalse);

    // Reset clears all user filters back to defaults (hideFake stays true on Internet).
    reloaded.resetFilters();
    expect(reloaded.fGeoRegion, isEmpty);
    expect(reloaded.fLatency, 0);
    expect(reloaded.fNotFull, isFalse);
    expect(reloaded.fMinPlayers, isNull);
    expect(reloaded.fNoPassword, isFalse);
    expect(reloaded.hideDead, isFalse);
    expect(reloaded.hideFake, isTrue);
    expect(reloaded.fNoBots, isFalse);
    expect(reloaded.filtersAtReset, isTrue);
  });

  test('resetFiltersOnGameSwitch defaults false and resets all filters including default hideFake when enabled', () {
    final fs = plat.MemFs();
    final store = plat.SettingsStore(fs: fs, dir: '/u');
    final settings = store.load();
    final m = ServersModel(
      catalog: catalog,
      net: FakeNet(),
      settings: settings,
      fs: fs,
      userDir: '/u',
      save: store.saveNow,
    );
    addTearDown(m.dispose);

    expect(m.resetFiltersOnGameSwitch, isFalse);
    m.chooseGame(_cs16);
    m.setFilters(
      name: 'pub',
      map: 'de_dust2',
      mode: 'Classic',
      version: '1.1.2.7',
      geoRegion: 'EU',
      latency: 100,
      notFull: true,
      minPlayers: 1,
      noPassword: true,
      noBots: true,
      dead: true,
      fake: false,
    );

    // Default false: switching games keeps global filters and clears only game-specific fields.
    m.chooseGame(_q3);
    expect(m.fGeoRegion, 'EU');
    expect(m.fLatency, 100);
    expect(m.fNotFull, isTrue);
    expect(m.fMinPlayers, 1);
    expect(m.fNoPassword, isTrue);
    expect(m.fNoBots, isTrue);
    expect(m.hideDead, isTrue);
    expect(m.hideFake, isFalse);
    expect(m.fName, isEmpty);
    expect(m.fMap, isEmpty);
    expect(m.fMode, isEmpty);
    expect(m.fVersion, isEmpty);

    // Enable setting and persist: reload confirms true.
    m.setResetFiltersOnGameSwitch(true);
    expect(m.resetFiltersOnGameSwitch, isTrue);
    final reloaded = ServersModel(
      catalog: catalog,
      net: FakeNet(),
      settings: plat.SettingsStore(fs: fs, dir: '/u').load(),
      fs: fs,
      userDir: '/u',
      save: store.saveNow,
    );
    addTearDown(reloaded.dispose);
    expect(reloaded.resetFiltersOnGameSwitch, isTrue);

    // Set every filter (including hideFake: false and text fields), then switch games: all reset to defaults with hideFake: true.
    reloaded.setFilters(
      name: 'arena',
      map: 'q3dm17',
      mode: 'FFA',
      version: '1.32',
      geoRegion: 'EU',
      geoCountry: 'Germany',
      latency: 150,
      notFull: true,
      minPlayers: 1,
      noPassword: true,
      noBots: true,
      dead: true,
      fake: false,
    );
    reloaded.chooseGame(_cs16);
    expect(reloaded.fName, isEmpty);
    expect(reloaded.fMap, isEmpty);
    expect(reloaded.fMode, isEmpty);
    expect(reloaded.fVersion, isEmpty);
    expect(reloaded.fGeoRegion, isEmpty);
    expect(reloaded.fGeoCountry, isEmpty);
    expect(reloaded.fLatency, 0);
    expect(reloaded.fNotFull, isFalse);
    expect(reloaded.fMinPlayers, isNull);
    expect(reloaded.fNoPassword, isFalse);
    expect(reloaded.fNoBots, isFalse);
    expect(reloaded.hideDead, isFalse);
    expect(reloaded.hideFake, isTrue);
    expect(reloaded.filtersAtReset, isTrue);

    // On a non-Internet tab, switching games also clears scanInstalledOnly and leaves filtersAtReset true.
    reloaded.setTab(ServersTab.lan);
    reloaded.setScanInstalledOnly(true);
    reloaded.setFilters(minPlayers: 1, latency: 50);
    reloaded.chooseGame(_q3);
    expect(reloaded.scanInstalledOnly, isFalse);
    expect(reloaded.fMinPlayers, isNull);
    expect(reloaded.fLatency, 0);
    expect(reloaded.filtersAtReset, isTrue);
  });

  testWidgets('active filter indicator appears on Filters header and Change filters button when expanded and collapsed', (t) async {
    final m = model(net: FakeNet());
    m.chooseGame(_q3);
    final ui = UiSettings(m.settings)
      ..setFilters(true)
      ..setInfo(false)
      ..setRcon(false);
    final asked = <String>[];
    Lang.debugAsked = asked;
    await pumpApp(t, m, ui: ui, size: const Size(1280, 800));
    await t.pump();

    Finder toggleLabel(String text) => find.descendant(
      of: find.byKey(const ValueKey<String>('filters:toggle')),
      matching: find.byWidgetPredicate((w) => w is Label && w.text == text),
    );
    Finder buttonLabel(String text) => find.descendant(
      of: find.byKey(const ValueKey<String>('button:filters')),
      matching: find.byWidgetPredicate((w) => w is Label && w.text == text),
    );

    // Default state (hideFake true): no suffix.
    expect(toggleLabel('Filters'), findsOneWidget);
    expect(buttonLabel('Change filters'), findsOneWidget);

    // Unticking Hide fake servers alone does not add a narrowing suffix.
    m.setFilters(fake: false);
    await t.pump();
    expect(toggleLabel('Filters'), findsOneWidget);
    expect(buttonLabel('Change filters'), findsOneWidget);

    // Only Region EU active: both show (EU).
    m.setFilters(geoRegion: 'EU');
    await t.pump();
    expect(toggleLabel('Filters (EU)'), findsOneWidget);
    expect(buttonLabel('Change filters (EU)'), findsOneWidget);
    // Built suffix strings never leak into Lang.tr().
    expect(asked, isNot(contains('Filters (EU)')));
    expect(asked, isNot(contains('Change filters (EU)')));
    expect(asked, contains('Filters'));
    expect(asked, contains('Change filters'));

    // Collapse Filters drawer: Change filters button still shows (EU).
    ui.setFilters(false);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('filters:toggle')), findsNothing);
    expect(buttonLabel('Change filters (EU)'), findsOneWidget);

    // Add a second narrowing filter: shows (2) when collapsed and expanded.
    m.setFilters(minPlayers: 1);
    await t.pump();
    expect(buttonLabel('Change filters (2)'), findsOneWidget);
    ui.setFilters(true);
    await t.pump();
    expect(toggleLabel('Filters (2)'), findsOneWidget);
    expect(buttonLabel('Change filters (2)'), findsOneWidget);

    // Only North America active: compact (NA) label.
    m.setFilters(clearMinPlayers: true, geoRegion: 'North America');
    await t.pump();
    expect(toggleLabel('Filters (NA)'), findsOneWidget);
    expect(buttonLabel('Change filters (NA)'), findsOneWidget);

    // Only Russia / East active: compact (RU/East) label.
    m.setFilters(geoRegion: 'Russia / East');
    await t.pump();
    expect(m.activeFilterIndicator, 'RU/East');
    expect(toggleLabel('Filters (RU/East)'), findsOneWidget);
    expect(buttonLabel('Change filters (RU/East)'), findsOneWidget);

    // SkinButton.label remains the base key so existing predicates keep working.
    final btn = t.widget<SkinButton>(find.byKey(const ValueKey<String>('button:filters')));
    expect(btn.label, 'Change filters');
    expect(btn.suffix, ' (RU/East)');

    // Reset clears both indicators.
    m.resetFilters();
    await t.pump();
    expect(toggleLabel('Filters'), findsOneWidget);
    expect(buttonLabel('Change filters'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('region-filtered scan sets probeTarget, keeps out-of-region rows online/unprobed, and triggers viewport refresh on region change', () async {
    final rows = <ServerRecord>[
      rec('EU Alpha', '8.8.1.10', 27960, game: _q3, ping: 0),
      rec('EU Bravo', '8.8.1.11', 27960, game: _q3, ping: 0),
      rec('NA Alpha', '9.9.1.10', 27960, game: _q3, ping: 0),
      rec('NA Bravo', '9.9.1.11', 27960, game: _q3, ping: 0),
      rec('RU Moscow', '5.5.1.10', 27960, game: _q3, ping: 0),
      rec('UA Kyiv', '5.5.2.10', 27960, game: _q3, ping: 0),
      rec('BY Minsk', '5.5.3.10', 27960, game: _q3, ping: 0),
    ];
    final net = _RegionAwareFakeNet(internet: <String, List<ServerRecord>>{_q3: rows});
    final m = model(net: net)..geoLookupOverride = geoDb.lookup;
    net.observeModel = m;
    addTearDown(m.dispose);

    m.setFilters(geoRegion: 'EU');
    m.chooseGame(_q3);
    await Future<void>.delayed(Duration.zero);

    expect(net.lastProbeHost, isNotNull);
    expect(net.lastProbeHost!('8.8.1.10'), isTrue);
    expect(net.lastProbeHost!('9.9.1.10'), isFalse);
    expect(net.lastProbeHost!('5.5.1.10'), isFalse);
    expect(net.lastProbeHost!('5.5.2.10'), isFalse);
    expect(net.lastProbeHost!('5.5.3.10'), isFalse);
    expect(net.lastProbeHost!('198.51.100.1'), isFalse);
    expect(net.probeTargetDuringScan, 2);

    // View shows only the 2 EU servers (excluding NA and RU/UA/BY), while all 7 stay in the list without out-of-region marked silent.
    expect(m.view.length, 2);
    expect(m.view.map((r) => r.rec.host).toSet(), <String>{'8.8.1.10', '8.8.1.11'});
    expect(m.internetList!.rows.length, 7);
    final naRows = m.internetList!.rows.where((r) => r.rec.host.startsWith('9.9.')).toList();
    expect(naRows.length, 2);
    for (final r in naRows) {
      expect(r.online, isTrue, reason: 'unprobed out-of-region server must not be marked silent');
      expect(r.consecutiveSilent, 0);
    }

    // Switching Region to Russia / East shows RU/UA/BY rows and quick refresh probes only those IPs.
    m.setFilters(geoRegion: 'Russia / East');
    await Future<void>.delayed(Duration.zero);
    expect(m.view.map((r) => r.rec.host).toSet(), <String>{'5.5.1.10', '5.5.2.10', '5.5.3.10'});
    await m.quickRefresh();
    expect(net.lastRequeryEndpoints.map((e) => e.host).toSet(), <String>{'5.5.1.10', '5.5.2.10', '5.5.3.10'});

    // Switching Region back to All reveals all 7 rows and triggers viewport refresh for unprobed visible rows.
    final vpBefore = net.viewportRequeries;
    m.setFilters(geoRegion: '');
    await Future<void>.delayed(Duration.zero);
    expect(m.view.length, 7);
    expect(net.viewportRequeries, greaterThan(vpBefore));
    expect(
      net.lastViewportEndpoints.map((e) => e.host),
      containsAll(<String>['9.9.1.10', '9.9.1.11']),
    );

    // Quick refresh with Region NA probes only NA servers.
    m.setFilters(geoRegion: 'North America');
    await Future<void>.delayed(Duration.zero);
    await m.quickRefresh();
    expect(net.lastRequeryEndpoints.map((e) => e.host).toSet(), <String>{'9.9.1.10', '9.9.1.11'});

    // Quick refresh with Region Oceania (0 matching rows) sends 0 probes instead of falling back to all rows.
    final reqBefore = net.requeries;
    m.setFilters(geoRegion: 'Oceania');
    await Future<void>.delayed(Duration.zero);
    await m.quickRefresh();
    expect(net.requeries, reqBefore);
  });
}
