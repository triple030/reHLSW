import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/geo_service.dart';
import 'package:rehlsw/core/queries_adapter.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/country_flag.dart';
import 'package:rehlsw/ui/servers/export_dialog.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/servers/typeahead_dropdown.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart' hide serverColumns;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  tearDown(() {
    ServerRow.setGeoLookup(null);
    GeoService.instance.setEnabled(true, syncGlobalHook: false);
  });

  group('Offline GeoIP and 3:2 flag atlas', () {
    test('loads real geoip.rgeo.gz and flags_atlas.json offline and resolves IPs', () async {
      final geo = GeoService();
      await geo.ensureLoaded(baseDir: Directory.current.parent.path, decodeAtlas: false, syncGlobalHook: false);

      expect(geo.isLoaded, isTrue);
      expect(geo.hasDatabase, isTrue);
      expect(geo.atlasMeta, isNotNull);
      expect(geo.atlasMeta!.tileWidth, 24);
      expect(geo.atlasMeta!.tileHeight, 16);

      final rectDe = geo.flagSrcRect('DE');
      expect(rectDe, isNotNull);
      expect(rectDe!.width, 24.0);
      expect(rectDe.height, 16.0);

      // Slot 250 holds the official 3:2 EU flag (col 10, row 15 -> 240, 240).
      final rectEu = geo.flagSrcRect('EU');
      expect(rectEu, const Rect.fromLTWH(240, 240, 24, 16));
      expect(geo.atlasMeta!.codes.length, 251);

      // 8.8.8.8 is US / North America; 193.99.144.80 (heise.de) is DE / EU Central.
      final us = geo.lookup('8.8.8.8');
      expect(us, isNotNull);
      expect(us!.countryCode, 'US');
      expect(us.regionLabel, 'North America');

      final de = geo.lookup('193.99.144.80');
      expect(de, isNotNull);
      expect(de!.countryCode, 'DE');
      expect(de.countryName, 'Germany');
      expect(de.regionLabel, 'EU Central');

      // Disabling offline GeoIP suppresses lookups immediately.
      geo.setEnabled(false, syncGlobalHook: false);
      expect(geo.lookup('193.99.144.80'), isNull);
    });

    test('loads shipped bundle layout data/shipped/{geo,icons} offline without repo parent paths', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw-geo-shipped-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final geoDir = Directory('${tmp.path}${Platform.pathSeparator}data${Platform.pathSeparator}shipped${Platform.pathSeparator}geo')..createSync(recursive: true);
      final iconsDir = Directory('${tmp.path}${Platform.pathSeparator}data${Platform.pathSeparator}shipped${Platform.pathSeparator}icons')..createSync(recursive: true);

      final dbBytes = OfflineGeoIp.encodeCsv('198.51.100.0,198.51.100.255,DE\n');
      File('${geoDir.path}${Platform.pathSeparator}geoip.rgeo.gz').writeAsBytesSync(gzip.encode(dbBytes));
      File('${iconsDir.path}${Platform.pathSeparator}flags_atlas.json').writeAsStringSync(
        '{"tileWidth":24,"tileHeight":16,"columns":1,"codes":{"DE":0}}',
      );

      final geo = GeoService();
      await geo.ensureLoaded(baseDir: tmp.path, decodeAtlas: false, syncGlobalHook: false);
      expect(geo.hasDatabase, isTrue);
      expect(geo.lookup('198.51.100.42')?.countryCode, 'DE');
      expect(geo.flagSrcRect('DE'), const Rect.fromLTWH(0, 0, 24, 16));
    });
  });

  group('Server columns, strict exclusions, sorting, and global region filtering', () {
    test('includes Country, Anti-Cheat, AddOns, Limits and strictly excludes Location, Ranking, and Comment', () {
      final ids = <String>[for (final c in serverColumns) c.id];
      expect(ids, containsAll(<String>['Country', 'Anti-Cheat', 'AddOns', 'Limits', 'IP address']));
      expect(ids, isNot(contains('Location')));
      expect(ids, isNot(contains('Ranking')));
      expect(ids, isNot(contains('Comment')));

      final menuLabels = <String>[
        for (final e in serverColumnMenu(ServersTab.internet, UiSettings.memory()))
          if (e.label != null) e.label!,
      ];
      expect(menuLabels, containsAll(<String>['Country', 'Anti-Cheat', 'AddOns', 'Limits', 'Fit column to content', 'Fit all columns to content']));
      expect(menuLabels, isNot(contains('Location')));
      expect(menuLabels, isNot(contains('Ranking')));
      expect(menuLabels, isNot(contains('Comment')));
    });

    test('effectiveColumnOrder splices Country for legacy srv.order and setOptionalColumnShown persists via UiSettings', () {
      var saves = 0;
      final s = plat.Settings();
      final ui = UiSettings(s, save: () => saves++);

      // Empty srv.order stays empty so default serverColumns order applies.
      expect(effectiveColumnOrder(ui), isEmpty);

      // Legacy custom srv.order with Latency splices Country right after Latency.
      s.set('srv.order', 'Servers,Game,Mode,Players,Map,Latency,Version,IP address');
      expect(
        effectiveColumnOrder(ui),
        <String>['Servers', 'Game', 'Mode', 'Players', 'Map', 'Latency', 'Country', 'Version', 'IP address'],
      );

      // Legacy custom srv.order without Latency splices Country right before Version.
      s.set('srv.order', 'Servers,Players,Map,Version,IP address');
      expect(
        effectiveColumnOrder(ui),
        <String>['Servers', 'Players', 'Map', 'Country', 'Version', 'IP address'],
      );

      // Toggling optional column without onSave callback still persists through UiSettings._set.
      saves = 0;
      setOptionalColumnShown(ui, 'Anti-Cheat', true);
      expect(enabledOptionalColumns(ui), contains('Anti-Cheat'));
      expect(saves, 1);
    });

    test('ServerFilter global geoRegion filters standard servers and harmonizes with WARDOGS regions', () {
      final deRow = ServerRow(
        name: 'Berlin CS',
        game: 'Half-Life (Steam)',
        host: '193.99.144.80',
        port: 27015,
        countryCode: 'DE',
        countryName: 'Germany',
        geoRegion: 'EU Central',
      );
      final usRow = ServerRow(
        name: 'NYC Arena',
        game: 'Quake 3 Arena',
        host: '8.8.8.8',
        port: 27960,
        countryCode: 'US',
        countryName: 'United States',
        geoRegion: 'North America',
      );
      final wdNaRow = ServerRow(
        name: 'WARDOGS NA East',
        game: 'WARDOGS',
        mode: 'KOTH',
        region: 'NA East',
        version: 'Official',
        invite: 'https://wardogserverlist.com/join?key=inst%7C1',
      );
      final wdEuRow = ServerRow(
        name: 'WARDOGS EU Central',
        game: 'WARDOGS',
        mode: 'KOTH',
        region: 'EU Central',
        version: 'Official',
        invite: 'https://wardogserverlist.com/join?key=inst%7C2',
      );

      final fEu = ServerFilter()..geoRegion = 'EU Central';
      expect(fEu.narrowing, isTrue);
      expect(fEu.match(deRow, catalog), isTrue);
      expect(fEu.match(usRow, catalog), isFalse);
      expect(fEu.match(wdEuRow, catalog), isTrue);
      expect(fEu.match(wdNaRow, catalog), isFalse);

      final fNa = ServerFilter()..geoRegion = 'North America';
      expect(fNa.match(usRow, catalog), isTrue);
      expect(fNa.match(wdNaRow, catalog), isTrue);
      expect(fNa.match(deRow, catalog), isFalse);
    });

    test('sorting works across country, anticheat, addons, and limits', () {
      final rows = <ServerRow>[
        ServerRow(
          name: 'S1',
          game: 'Half-Life (Steam)',
          host: '1.1.1.1',
          port: 27015,
          no: 0,
          countryCode: 'US',
          countryName: 'United States',
          geoRegion: 'North America',
          antiCheat: 'VAC',
          addons: 'SourceMod',
          limits: '30 min',
        ),
        ServerRow(
          name: 'S2',
          game: 'Half-Life (Steam)',
          host: '2.2.2.2',
          port: 27015,
          no: 1,
          countryCode: 'DE',
          countryName: 'Germany',
          geoRegion: 'EU Central',
          antiCheat: 'BattlEye',
          addons: 'AMX Mod X',
          limits: '20 min',
        ),
        ServerRow(
          name: 'S3',
          game: 'Half-Life (Steam)',
          host: '3.3.3.3',
          port: 27015,
          no: 2,
          countryCode: 'JP',
          countryName: 'Japan',
          geoRegion: 'Asia',
          antiCheat: 'None',
          addons: 'MetaMod',
          limits: '50 frags',
        ),
      ];

      final byCountryAsc = sortRows(rows, 'country', true, catalog);
      expect(byCountryAsc.map((r) => r.countryCode), <String>['DE', 'JP', 'US']);
      final byCountryDesc = reverseSortedByRows(byCountryAsc, (r) => r, 'country', catalog);
      expect(byCountryDesc.map((r) => r.countryCode), <String>['US', 'JP', 'DE']);

      final byAc = sortRows(rows, 'anticheat', true, catalog);
      expect(byAc.map((r) => r.antiCheat), <String>['BattlEye', 'None', 'VAC']);

      final byAddons = sortRows(rows, 'addons', true, catalog);
      expect(byAddons.map((r) => r.addons), <String>['AMX Mod X', 'MetaMod', 'SourceMod']);

      final byLimits = sortRows(rows, 'limits', true, catalog);
      expect(byLimits.map((r) => r.limits), <String>['20 min', '30 min', '50 frags']);
    });

    testWidgets('Country column shows flag separately while IP address column stays clean without flag', (t) async {
      final dbBytes = OfflineGeoIp.encodeCsv('198.51.100.0,198.51.100.255,DE\n203.0.113.0,203.0.113.255,US\n');
      final db = OfflineGeoIp.fromBytes(dbBytes);
      ServerRow.setGeoLookup(db.lookup);

      final s1 = rec(
        'Frankfurt Pub',
        '198.51.100.10',
        27015,
        game: 'Half-Life (Steam)',
      ).copyWith(raw: <String, String>{'vac': '1', 'amxmodx_version': '1.9', 'mp_timelimit': '30'});
      final s2 = rec(
        'New York Pub',
        '203.0.113.20',
        27015,
        game: 'Half-Life (Steam)',
      ).copyWith(raw: <String, String>{'vac': '0', 'mp_maxrounds': '24'});

      final m = model(
        net: FakeNet(internet: <String, List<ServerRecord>>{'Half-Life (Steam)': <ServerRecord>[s1, s2]}),
      );
      m
        ..setTab(ServersTab.internet)
        ..chooseGame('Half-Life (Steam)');
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.runAsync(() => Future<void>.delayed(Duration.zero));

      final ui = UiSettings(m.settings);
      setOptionalColumnShown(ui, 'Country', true);
      setOptionalColumnShown(ui, 'Anti-Cheat', true);
      setOptionalColumnShown(ui, 'AddOns', true);
      setOptionalColumnShown(ui, 'Limits', true);

      final ctl = ServerListController(m, ui);
      addTearDown(ctl.dispose);

      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: 1800,
            height: 400,
            child: ServerList(controller: ctl),
          ),
        ),
      );
      await t.pump();

      // Dedicated Country column renders CountryFlag widgets (2 rows = 2 flags).
      expect(find.byType(CountryFlag), findsNWidgets(2));
      expect(find.text('Germany'), findsOneWidget);
      expect(find.text('United States'), findsOneWidget);
      expect(find.text('VAC'), findsOneWidget);
      expect(find.textContaining('AMXMODX'), findsOneWidget);
      expect(find.text('30 min'), findsOneWidget);

      // IP address cell stands strictly at its own X position, separate from CountryFlag.
      final ipHeaderX = t.getTopLeft(find.byKey(const ValueKey<String>('header:IP address'))).dx;
      final ipHeaderRight = t.getTopRight(find.byKey(const ValueKey<String>('header:IP address'))).dx;
      final flagRect = t.getRect(find.byType(CountryFlag).first);
      expect(flagRect.left >= ipHeaderRight || flagRect.right <= ipHeaderX, isTrue, reason: 'Flag must NEVER render inside IP address column');

      // Auto-fit single column and all columns.
      final style = RehlswTheme.textOf(t.element(find.byType(ServerList))).list;
      ctl.fitColumnToContent('Country', style);
      expect(ui.columnWidths['Country'], isNotNull);
      ctl.fitAllColumnsToContent(style);
      expect(ui.columnWidths.keys, containsAll(<String>['Servers', 'Country', 'Anti-Cheat', 'AddOns', 'Limits']));

      // Multi-row TSV copy includes metadata columns cleanly.
      final tsv = formatServerRowsTsv(m.view, m, ctl.currentColumns());
      expect(tsv, contains('198.51.100.10:27015'));
      expect(tsv, contains('Germany'));
      expect(tsv, contains('VAC'));

      // Global region filter narrows live rows.
      m.setFilters(geoRegion: 'EU Central');
      expect(m.view.length, 1);
      expect(m.view.first.rec.host, '198.51.100.10');

      // Disabling GeoIP, switching to LAN, or switching to WARDOGS never leaves an invisible region filter active.
      GeoService.instance.setEnabled(false, syncGlobalHook: false);
      m.touched();
      expect(m.view.length, 2, reason: 'Disabled GeoIP neutralizes geoRegion filter');
      GeoService.instance.setEnabled(true, syncGlobalHook: false);
      m.touched();
      expect(m.view.length, 1);

      m.chooseGame('WARDOGS');
      expect(m.fGeoRegion, isEmpty, reason: 'chooseGame clears fGeoRegion so WARDOGS never hides rows');

      m.chooseGame('Half-Life (Steam)');
      m.resetFilters();
      expect(m.view.length, 2);

      // Live metadata updates (updateLiveMeta) immediately refresh Anti-Cheat / AddOns / Limits via _RowSig.
      final target = m.view.firstWhere((r) => r.rec.host == '203.0.113.20');
      m.updateLiveMeta(
        target,
        LiveResult()
          ..info = target.rec
          ..rules = const <(String, String)>[
            ('metamod_version', '1.21'),
            ('mp_timelimit', '45'),
          ],
      );
      await t.pump();
      expect(find.textContaining('MetaMod'), findsOneWidget);
      expect(find.textContaining('45 min'), findsOneWidget);

      // Narrowing Country column down to minColumnWidth never triggers RenderFlex overflow.
      ui.setColumnWidths(<String, double>{...ui.columnWidths, 'Country': minColumnWidth});
      await t.pump();
      expect(t.takeException(), isNull);
    });
  });

  group('WARDOGS region badges and ISO anti-collision', () {
    test('Variant B palette matches spec for every region and unknown fallback', () {
      expect(
        regionBadgeStyleFor('EU'),
        const RegionBadgeStyle(fill: Color(0xFF0E3C90), border: Color(0xFF3468C4), text: Color(0xFFFFD844)),
      );
      expect(
        regionBadgeStyleFor('NA'),
        const RegionBadgeStyle(
          fill: Color(0xFF18346C),
          rightFill: Color(0xFFB02230),
          border: Color(0xFF697286),
          text: Color(0xFFFFFFFF),
        ),
      );
      expect(
        regionBadgeStyleFor('AS'),
        const RegionBadgeStyle(fill: Color(0xFF622B8A), border: Color(0xFF9A5EC4), text: Color(0xFFFFFFFF)),
      );
      expect(
        regionBadgeStyleFor('OC'),
        const RegionBadgeStyle(fill: Color(0xFF0C6676), border: Color(0xFF3094A6), text: Color(0xFFF4FCFF)),
      );
      expect(
        regionBadgeStyleFor('SA'),
        const RegionBadgeStyle(fill: Color(0xFF107638), border: Color(0xFF32A25E), text: Color(0xFFFFE042)),
      );
      expect(
        regionBadgeStyleFor('ZA'),
        const RegionBadgeStyle(fill: Color(0xFF181C20), border: Color(0xFF289252), text: Color(0xFFF8CE38)),
      );
      expect(
        regionBadgeStyleFor('ME'),
        const RegionBadgeStyle(fill: Color(0xFF5A4632), border: Color(0xFF9C7C58), text: Color(0xFFF5EBDC)),
      );
      expect(
        regionBadgeStyleFor('XX'),
        const RegionBadgeStyle(fill: Color(0xFF2C3038), border: Color(0xFF4C525E), text: Color(0xFFC6CCD6)),
      );
    });

    testWidgets('ISO NA/SA/AS/ZA/ME resolve to atlas flags while REG:* tokens render color-coded RegionBadges without overflow', (t) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 144, 16), Paint()..color = const Color(0xFF00AA00));
      final atlas = await recorder.endRecording().toImage(144, 16);
      addTearDown(atlas.dispose);

      const meta = FlagAtlasMeta(
        tileWidth: 24,
        tileHeight: 16,
        columns: 6,
        codes: <String, int>{
          'NA': 0, // Namibia
          'SA': 1, // Saudi Arabia
          'AS': 2, // American Samoa
          'ZA': 3, // South Africa
          'ME': 4, // Montenegro
          'DE': 5, // Germany
        },
      );
      final geo = GeoService.forTest(atlas: atlas, meta: meta);
      final noAtlasGeo = GeoService.forTest();

      const collidingIso = <String>['NA', 'SA', 'AS', 'ZA', 'ME'];
      const regTokens = <String>['REG:EU', 'REG:NA', 'REG:AS', 'REG:OC', 'REG:SA', 'REG:ZA', 'REG:ME', 'REG:XX'];

      final retroColors = (UiSettings(plat.Settings())..setSkin('2003')).colors;

      // Verify across Dark, Light, and Retro (2003) palettes and 100%/125%/150% DPI + text scaling.
      for (final dpr in const <double>[1.0, 1.25, 1.5]) {
        t.view.devicePixelRatio = dpr;
        addTearDown(t.view.resetDevicePixelRatio);
        for (final colors in <RehlswColors>[RehlswColors.dark, RehlswColors.bright, retroColors]) {
          await t.pumpWidget(
            MediaQuery(
              data: MediaQueryData(devicePixelRatio: dpr, textScaler: const TextScaler.linear(1.5)),
              child: RehlswHost(
                colors: colors,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (final iso in collidingIso)
                          KeyedSubtree(
                            key: ValueKey<String>('iso:$iso'),
                            child: CountryFlag(code: iso, width: 18, height: 12, geo: geo),
                          ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (final tok in regTokens)
                          KeyedSubtree(
                            key: ValueKey<String>('reg:$tok'),
                            child: CountryFlag(code: tok, width: 18, height: 12, geo: noAtlasGeo),
                          ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (final tok in regTokens)
                          KeyedSubtree(
                            key: ValueKey<String>('side:$tok'),
                            child: CountryFlag(code: tok, width: 15, height: 10, geo: noAtlasGeo),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
          await t.pump();
          expect(t.takeException(), isNull, reason: 'No overflow at DPR $dpr');

          // Real ISO codes must NEVER render RegionBadge; they render the atlas CustomPaint tile.
          for (final iso in collidingIso) {
            final host = find.byKey(ValueKey<String>('iso:$iso'));
            expect(find.descendant(of: host, matching: find.byType(RegionBadge)), findsNothing, reason: 'ISO $iso must use atlas flag');
            expect(find.descendant(of: host, matching: find.byType(CustomPaint)), findsOneWidget, reason: 'ISO $iso must paint atlas tile');
          }

          // REG:* tokens render RegionBadge at exact 3:2 sizes (18x12 and 15x10) even without atlas loaded.
          for (final tok in regTokens) {
            final label = tok.substring(4);
            final tableHost = find.byKey(ValueKey<String>('reg:$tok'));
            final badge = t.widget<RegionBadge>(find.descendant(of: tableHost, matching: find.byType(RegionBadge)));
            expect(badge.label, label);
            expect(t.getSize(find.descendant(of: tableHost, matching: find.byType(RegionBadge))), const Size(18, 12));
            expect(find.descendant(of: tableHost, matching: find.text(label)), findsOneWidget);

            final sideHost = find.byKey(ValueKey<String>('side:$tok'));
            expect(t.getSize(find.descendant(of: sideHost, matching: find.byType(RegionBadge))), const Size(15, 10));
          }
          expect(find.textContaining('REG:'), findsNothing);
        }
      }
    });

    test('countryCellOf, TSV copy, and custom exports never leak REG: prefix even without region name', () {
      final wd = catalog.byKey('wardogs')!;
      final s1 = ServerRecord(
        host: '',
        port: 0,
        name: 'WARDOGS EU',
        game: wd.name,
        map: 'Ozeti',
        pingMs: 0,
        mode: 'KOTH',
        region: 'EU Central',
        version: 'Official',
        invite: 'https://wardogserverlist.com/join?key=inst%7C1',
        players: 80,
        max: 100,
      );
      final s2 = ServerRecord(
        host: '',
        port: 0,
        name: 'WARDOGS NA',
        game: wd.name,
        map: 'Zestafona',
        pingMs: 0,
        mode: 'KOTH',
        region: 'NA East',
        version: 'Official',
        invite: 'https://wardogserverlist.com/join?key=inst%7C2',
        players: 50,
        max: 100,
      );
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{wd.name: <ServerRecord>[s1, s2]}));
      m.chooseGame(wd.name);
      final ui = UiSettings(m.settings);
      final ctl = ServerListController(m, ui);
      addTearDown(ctl.dispose);

      final rows = <ListRow>[
        ListRow(s1, query: const Endpoint('', 0)),
        ListRow(s2, query: const Endpoint('', 0)),
        ListRow(s2.copyWith(region: '', mode: 'KOTH (na-east)'), query: const Endpoint('', 0)),
      ];
      expect(m.countryCodeOf(rows[0]), 'REG:EU');
      expect(m.countryCellOf(rows[0]), 'EU Central');
      expect(m.countryCodeOf(rows[1]), 'REG:NA');
      expect(m.countryCellOf(rows[1]), 'NA East');
      expect(m.countryCodeOf(rows[2]), 'REG:NA');
      expect(m.countryCellOf(rows[2]), 'NA East');

      final tsv = formatServerRowsTsv(rows, m, ctl.currentColumns());
      expect(tsv, contains('EU Central'));
      expect(tsv, contains('NA East'));
      expect(tsv, isNot(contains('REG:')));

      final exportedCsv = formatCustomExport(
        rows: buildExportRows(m, rows),
        options: const ExportOptions(format: ExportFormat.csv),
      );
      final exportedTxt = formatCustomExport(
        rows: buildExportRows(m, rows),
        options: const ExportOptions(format: ExportFormat.txt),
      );
      final exportedJson = formatCustomExport(
        rows: buildExportRows(m, rows),
        options: const ExportOptions(format: ExportFormat.json),
      );
      expect(exportedCsv, isNot(contains('REG:')));
      expect(exportedTxt, isNot(contains('REG:')));
      expect(exportedJson, isNot(contains('REG:')));
    });
  });

  group('A2S challenge reuse, rate limits, traffic pause, typeahead, and settings', () {
    test('GoldsrcQueryAdapter wires shared A2sChallengeCache and respects sv_max_queries_sec', () {
      final cache = A2sChallengeCache();
      final adapter = GoldsrcQueryAdapter(challengeCache: cache);
      expect(identical(adapter.goldsrcFamily.challengeCache, cache), isTrue);

      expect(adapter.pollIntervalMs(const <(String, String)>[]), 1000);
      expect(adapter.pollIntervalMs(const <(String, String)>[('sv_max_queries_sec', '0.5')]), greaterThanOrEqualTo(2000));
      expect(adapter.pollIntervalMs(const <(String, String)>[('sv_max_queries_sec', '0.25')]), greaterThanOrEqualTo(4000));
    });

    test('Minimize (no traffic) and in-game auto-pause suspend traffic cleanly', () {
      final m = model();
      expect(m.isTrafficPaused, isFalse);

      m.setMinimizedNoTraffic(true);
      expect(m.minimizedNoTraffic, isTrue);
      expect(m.isTrafficPaused, isTrue);

      m.setMinimizedNoTraffic(false);
      expect(m.isTrafficPaused, isFalse);

      m.setPlaying('Counter-Strike on 198.51.100.10:27015');
      expect(m.isTrafficPaused, isTrue);

      m.setPlaying('');
      expect(m.isTrafficPaused, isFalse);
    });

    test('TypeaheadMatcher prefix-matches and cycles repeated initial letters', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final matcher = TypeaheadMatcher(now: () => now);
      const choices = <String>['All', 'Counter-Strike', 'Counter-Strike: Source', 'Quake 2', 'Quake 3 Arena'];

      expect(matcher.onChar('c', choices, current: 'All'), 'Counter-Strike');
      now = now.add(const Duration(milliseconds: 200));
      expect(matcher.onChar('o', choices, current: 'Counter-Strike'), 'Counter-Strike');

      // After timeout, typing 'q' twice cycles Quake 2 -> Quake 3 Arena.
      now = now.add(const Duration(seconds: 2));
      expect(matcher.onChar('q', choices, current: 'All'), 'Quake 2');
      now = now.add(const Duration(milliseconds: 200));
      expect(matcher.onChar('q', choices, current: 'Quake 2'), 'Quake 3 Arena');
    });

    testWidgets('2003 Settings Interface exposes Offline GeoIP and omits removed sound alerts', (t) async {
      final s = plat.Settings();
      final ui = UiSettings(s)..setSkin('2003');
      var saved = 0;
      final ctl = SettingsController(
        ui: ui,
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        saveNow: () => saved++,
      );
      addTearDown(ctl.dispose);

      await t.pumpWidget(
        RehlswHost(
          colors: ui.colors,
          child: SizedBox(
            width: SettingsWindow.size2003.width,
            height: SettingsWindow.size2003.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('settings:geoip-enabled')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings:sound-admin')), findsNothing);
      expect(find.byKey(const ValueKey<String>('settings:sound-freeslot')), findsNothing);

      await t.tap(find.byKey(const ValueKey<String>('settings:geoip-enabled')));
      await t.pumpAndSettle();
      expect(s.getBool(GeoService.enabledSettingKey, true), isFalse);
      expect(GeoService.instance.enabled, isFalse);
      expect(saved, greaterThanOrEqualTo(1));
    });

    testWidgets('Settings Interface tab exposes System Font and Offline GeoIP without sound alerts', (t) async {
      final s = plat.Settings();
      final ui = UiSettings(s);
      var saved = 0;
      final ctl = SettingsController(
        ui: ui,
        catalog: catalog,
        fs: plat.MemFs(),
        userDir: '/user',
        saveNow: () => saved++,
      );
      addTearDown(ctl.dispose);

      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: SettingsWindow.defaultSize.width,
            height: SettingsWindow.defaultSize.height,
            child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('settings:font')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings:geoip-enabled')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings:sound-admin')), findsNothing);
      expect(find.byKey(const ValueKey<String>('settings:sound-freeslot')), findsNothing);

      await t.tap(find.byKey(const ValueKey<String>('settings:geoip-enabled')));
      await t.pumpAndSettle();
      expect(s.getBool(GeoService.enabledSettingKey, true), isFalse);
      expect(GeoService.instance.enabled, isFalse);
      expect(saved, greaterThanOrEqualTo(1));
    });
  });
}
