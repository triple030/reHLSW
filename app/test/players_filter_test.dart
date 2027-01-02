import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show FilterBand;
import 'package:rehlsw/ui/servers/mobile_filter_sheet.dart';
import 'package:rehlsw/ui/servers/players_filter_box.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3Net;
import 'skins_support.dart' show faces, pumpSkin, settle;
import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  group('ServersModel min/max players filter state, legacy migration, and persistence', () {
    test('persists bounds including 0, rejects invalid stored text, and clamps oversized values to 999', () {
      final fs = plat.MemFs();
      final settings = plat.Settings();
      final m = model(net: q3Net(), settings: settings, fs: fs);
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
      expect(m.filtersAtReset, isTrue);
      expect(m.activeFilterCount, 0);

      m.setFilters(minPlayers: 0, maxPlayers: 1200);
      expect(m.fMinPlayers, 0);
      expect(m.fMaxPlayers, 999);
      expect(settings.get('srv.f.minPlayers'), '0');
      expect(settings.get('srv.f.maxPlayers'), '999');
      expect(m.activeFilterCount, 1);
      expect(m.activeFilterSuffix, ' (1)');
      expect(m.filtersAtReset, isFalse);

      // Reload from settings preserves exact 0 and 999.
      final reloaded = model(net: q3Net(), settings: settings, fs: fs);
      expect(reloaded.fMinPlayers, 0);
      expect(reloaded.fMaxPlayers, 999);

      // Invalid/negative/hex stored strings normalize safely to null; oversized decimal clamps to 999.
      final badSettings = plat.Settings()
        ..ini['srv.f.minPlayers'] = '-5'
        ..ini['srv.f.maxPlayers'] = '0x10';
      final mBad = model(net: q3Net(), settings: badSettings, fs: fs);
      expect(mBad.fMinPlayers, isNull);
      expect(mBad.fMaxPlayers, isNull);

      final bigSettings = plat.Settings()
        ..ini['srv.f.minPlayers'] = '2500'
        ..ini['srv.f.maxPlayers'] = '0';
      final mBig = model(net: q3Net(), settings: bigSettings, fs: fs);
      expect(mBig.fMinPlayers, 999);
      expect(mBig.fMaxPlayers, 0);

      // Diff-only save does not overwrite another tab's unchanged filter keys.
      settings.set('srv.f.name', 'other-tab');
      m.setFilters(minPlayers: 4, clearMaxPlayers: true);
      expect(settings.get('srv.f.name'), 'other-tab');
      expect(settings.get('srv.f.minPlayers'), '4');
      expect(settings.get('srv.f.maxPlayers'), '');

      // Reset clears both bounds.
      m.resetFilters();
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
      expect(settings.get('srv.f.minPlayers'), '');
      expect(settings.get('srv.f.maxPlayers'), '');
      expect(m.filtersAtReset, isTrue);
      expect(m.activeFilterCount, 0);
    });

    test('migrates legacy srv.f.players=1 to minPlayers=1 once and does not resurrect after Reset + restart', () {
      final fs = plat.MemFs();
      final settings = plat.Settings()..setBool('srv.f.players', true);

      final m = model(net: q3Net(), settings: settings, fs: fs);
      expect(m.fMinPlayers, 1);
      expect(settings.get('srv.f.minPlayers'), '1');
      expect(settings.get('srv.f.players'), '0');
      expect(m.activeFilterCount, 1);
      expect(m.filtersAtReset, isFalse);

      // Reset clears minPlayers and keeps legacy srv.f.players=0 so next launch stays cleared.
      m.resetFilters();
      expect(m.fMinPlayers, isNull);
      expect(settings.get('srv.f.minPlayers'), '');
      expect(settings.get('srv.f.players'), '0');
      m.dispose();

      final reloaded = model(net: q3Net(), settings: settings, fs: fs);
      expect(reloaded.fMinPlayers, isNull);
      expect(reloaded.filtersAtReset, isTrue);
      reloaded.dispose();

      // Existing higher minPlayers is preserved when migrating legacy srv.f.players=1.
      final settingsHigh = plat.Settings()
        ..set('srv.f.minPlayers', '6')
        ..setBool('srv.f.players', true);
      final mHigh = model(net: q3Net(), settings: settingsHigh, fs: fs);
      expect(mHigh.fMinPlayers, 6);
      expect(settingsHigh.get('srv.f.players'), '0');
      mHigh.dispose();
    });

    test('chooseGame keeps bounds when resetFiltersOnGameSwitch is false and clears when true', () {
      final q3 = catalog.byKey('quake3')!.name;
      final hl = catalog.byKey('counterstrike16')!.name;
      final settings = plat.Settings();
      final m = model(net: q3Net(), settings: settings);
      m.chooseGame(q3);
      m.setFilters(minPlayers: 4, maxPlayers: 16);

      // Default: resetFiltersOnGameSwitch is false -> global bounds survive game switch.
      m.chooseGame(hl);
      expect(m.fMinPlayers, 4);
      expect(m.fMaxPlayers, 16);

      // Enabled: resetFiltersOnGameSwitch is true -> clears both bounds.
      settings.setBool(ServersModel.resetFiltersOnGameSwitchKey, true);
      m.chooseGame(q3);
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
    });

    test('clearing a bound invalidates narrow-only fast path and restores hidden rows', () async {
      final q3 = catalog.byKey('quake3')!.name;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[
            rec('Small', '198.51.100.1', 27960, game: q3, players: 2, max: 16),
            rec('Mid', '198.51.100.2', 27960, game: q3, players: 10, max: 16),
            rec('Big', '198.51.100.3', 27960, game: q3, players: 20, max: 32),
          ],
        },
      );
      final m = model(net: net);
      m.chooseGame(q3);
      await m.refreshAll();
      expect(m.view.map((r) => r.rec.name), containsAll(<String>['Small', 'Mid', 'Big']));

      m.setFilters(minPlayers: 8, maxPlayers: 16);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Mid']);

      // Broadening by clearing max restores Big.
      m.setFilters(clearMaxPlayers: true);
      expect(m.view.map((r) => r.rec.name), containsAll(<String>['Mid', 'Big']));
      expect(m.view.map((r) => r.rec.name), isNot(contains('Small')));

      // Broadening by clearing min restores Small.
      m.setFilters(clearMinPlayers: true);
      expect(m.view.map((r) => r.rec.name), containsAll(<String>['Small', 'Mid', 'Big']));
    });

    test('filters against anti-spoof effective humans and re-evaluates unselected rows on occupancyChanged', () async {
      final hl = catalog.byKey('counterstrike16')!.name;
      final spoofed = ServerRecord(
        name: 'Spoofed32',
        game: hl,
        players: 32,
        bots: 32,
        extraBots: 32,
        max: 32,
        map: 'de_dust2',
        pingMs: 25,
        host: '198.51.100.10',
        port: 27015,
        appId: 10,
      );
      final real = ServerRecord(
        name: 'Real10',
        game: hl,
        players: 10,
        bots: 0,
        max: 32,
        map: 'de_dust2',
        pingMs: 20,
        host: '198.51.100.11',
        port: 27015,
        appId: 10,
      );
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          hl: <ServerRecord>[spoofed, real],
        },
      );
      final m = model(net: net);
      m.setFilters(fake: false);
      m.chooseGame(hl);
      await m.refreshAll();

      // With hideFakePlayers=true (default), Spoofed32 has 0 effective humans -> excluded by 1+.
      m.setFilters(minPlayers: 1);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Real10']);

      // With max=0, Spoofed32 matches (0 effective humans) and Real10 does not.
      m.setFilters(clearMinPlayers: true, maxPlayers: 0);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Spoofed32']);

      // With hideFakePlayers=false, Spoofed32 counts as 32 humans -> excluded by max=0.
      m.setHideFakePlayers(false);
      expect(m.view, isEmpty);
      m.setHideFakePlayers(true);

      // Re-evaluate unselected row when live occupancy changes under active min/max filter.
      m.setFilters(minPlayers: 4, maxPlayers: 16);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Real10']);
      final rowReal = m.view.first;
      expect(rowReal.rec.name, 'Real10');

      // When selected, live occupancy change keeps the selected row anchored in place.
      m.select(rowReal);
      rowReal.answer(real.copyWith(players: 2), at: DateTime.utc(2026), mono: const Duration(seconds: 5));
      m.rowTouched(rowReal, occupancyChanged: true);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Real10']);

      // When unselected, live occupancy change re-evaluates and drops the out-of-range row.
      m.select(null);
      rowReal.answer(real.copyWith(players: 1), at: DateTime.utc(2026), mono: const Duration(seconds: 6));
      m.rowTouched(rowReal, occupancyChanged: true);
      expect(m.view, isEmpty);
    });
  });

  group('PlayersRangeField inline split control across Modern, Classic 2003, and Mobile', () {
    testWidgets('Modern FilterBand: 96 px band, inline Min/Max split field, no Has users playing, inverted range debounces 150 ms without swap', (t) async {
      await faces(t);
      final q3 = catalog.byKey('quake3')!.name;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[
            rec('Empty', '198.51.100.1', 27960, game: q3, players: 0, max: 16),
            rec('Small', '198.51.100.2', 27960, game: q3, players: 4, max: 16),
            rec('Mid', '198.51.100.3', 27960, game: q3, players: 12, max: 24),
            rec('Full32', '198.51.100.4', 27960, game: q3, players: 32, max: 32),
          ],
        },
      );
      final m = model(net: net);
      m.chooseGame(q3);
      await m.refreshAll();

      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: 1100,
            height: 600,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ListenableBuilder(
                listenable: m,
                builder: (context, _) => FilterBand(model: m, height: FilterBand.baseHeight(RehlswTheme.metricsOf(context))),
              ),
            ),
          ),
        ),
      );
      await t.pump();

      expect(t.getSize(_key('filter-band')).height, 96);
      expect(_key('filter:players'), findsOneWidget);
      expect(_key('players-min'), findsOneWidget);
      expect(_key('players-max'), findsOneWidget);
      expect(find.text('Has users playing'), findsNothing);
      expect(_key('filter:players-popover'), findsNothing);

      // Reset sits in the header row next to Filters toggle.
      final toggle = t.getRect(_key('filters:toggle'));
      final reset = t.getRect(_key('filter:reset'));
      expect(reset.left, greaterThan(toggle.right));
      expect((reset.center.dy - toggle.center.dy).abs(), lessThanOrEqualTo(4));

      final minEdit = find.descendant(of: _key('players-min'), matching: find.byType(EditableText));
      final maxEdit = find.descendant(of: _key('players-max'), matching: find.byType(EditableText));

      // Enter Min=4, Max=16 directly inline (digitsOnly strips non-digits).
      await t.enterText(minEdit, '4a');
      await t.pump();
      expect(m.fMinPlayers, 4);
      await t.enterText(maxEdit, '16');
      await t.pump();
      expect(m.fMaxPlayers, 16);
      expect(m.view.map((r) => r.rec.name), unorderedEquals(<String>['Mid', 'Small']));

      // Typing Min=10 then Max=5 (inverted) delays applying for 150 ms and never swaps Min/Max.
      await t.enterText(minEdit, '10');
      await t.pump();
      expect(m.fMinPlayers, 10);
      await t.enterText(maxEdit, '5');
      await t.pump();
      // Not applied yet (within 150 ms debounce).
      expect(m.fMaxPlayers, 16);
      await t.pump(const Duration(milliseconds: 200));
      expect(m.fMinPlayers, 10);
      expect(m.fMaxPlayers, 5);
      expect(m.view, isEmpty);

      // Reset button clears both bounds.
      await t.tap(_key('filter:reset'));
      await t.pump();
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
      expect(m.view, hasLength(4));

      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Classic 2003 flat 2-row filter bar (52 px) renders inline PlayersRangeField without overflow at 1080 px', (t) async {
      await faces(t);
      final q3 = catalog.byKey('quake3')!.name;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[
            rec('Empty', '198.51.100.1', 27960, game: q3, players: 0, max: 16),
            rec('Active', '198.51.100.2', 27960, game: q3, players: 6, max: 16),
          ],
        },
      );
      final (m, ui, _) = await pumpSkin(t, '2003', size: const Size(1080, 744), net: net);
      ui.setFilters(true);
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      await t.pump();

      final bar = t.getRect(_key('classic-filters'));
      expect(bar.height, lessThanOrEqualTo(54));
      expect(_key('filter:players'), findsOneWidget);
      expect(_key('players-min'), findsOneWidget);
      expect(_key('players-max'), findsOneWidget);
      expect(find.text('Has users playing'), findsNothing);
      expect(t.getRect(_key('filter:reset')).right, lessThanOrEqualTo(bar.right + 0.5));

      await t.enterText(find.descendant(of: _key('players-min'), matching: find.byType(EditableText)), '4');
      await t.pump();
      expect(m.fMinPlayers, 4);
      expect(m.fMaxPlayers, isNull);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Active']);
      expect(t.takeException(), isNull);

      await settle(t);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('MobileFilterSheet renders 40 px inline PlayersRangeField without presets or Has users playing', (t) async {
      await faces(t);
      final q3 = catalog.byKey('quake3')!.name;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[
            rec('Empty', '198.51.100.1', 27960, game: q3, players: 0, max: 16),
            rec('Mid', '198.51.100.2', 27960, game: q3, players: 10, max: 24),
            rec('Full', '198.51.100.3', 27960, game: q3, players: 32, max: 32),
          ],
        },
      );
      final m = model(net: net);
      m.chooseGame(q3);
      await m.refreshAll();

      await t.pumpWidget(
        RehlswHost(
          child: SizedBox(
            width: 375,
            height: 812,
            child: MobileFilterSheet(model: m, onClose: () {}),
          ),
        ),
      );
      await t.pump();

      expect(find.text('Has users playing'), findsNothing);
      expect(_key('mobile-filter:players'), findsOneWidget);
      expect(t.getSize(_key('mobile-filter:players')).height, 40);

      await t.ensureVisible(_key('mobile-filter:players-min'));
      await t.enterText(
        find.descendant(of: _key('mobile-filter:players-min'), matching: find.byType(EditableText)),
        '8',
      );
      await t.pump();
      await t.enterText(
        find.descendant(of: _key('mobile-filter:players-max'), matching: find.byType(EditableText)),
        '24',
      );
      await t.pump();
      expect(m.fMinPlayers, 8);
      expect(m.fMaxPlayers, 24);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Mid']);

      await t.tap(_key('mobile-filter:reset'));
      await t.pump();
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
      expect(m.view, hasLength(3));
      expect(t.takeException(), isNull);

      await t.pumpWidget(const SizedBox());
    });

    testWidgets('pending debounced Min typing on a long list is cancelled by Reset and does not overwrite it', (t) async {
      await faces(t);
      final q3 = catalog.byKey('quake3')!.name;
      final bigList = <ServerRecord>[
        for (var i = 0; i < 2050; i++)
          rec('Srv $i', '198.51.${(i ~/ 250) + 1}.${(i % 250) + 1}', 27960, game: q3, players: i % 32, max: 32),
      ];
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: bigList}));
      m.chooseGame(q3);
      await m.refreshAll();

      final range = PlayersRangeController(m);
      addTearDown(range.dispose);

      // Type '12' on a long list -> debounced (not yet committed).
      range.min.text = '12';
      range.typeMin('12');
      expect(m.fMinPlayers, isNull);

      // Reset cancels the pending timer so stale '12' never fires.
      m.resetFilters();
      await t.pump(const Duration(milliseconds: 250));
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
      expect(range.min.text, isEmpty);
    });
  });
}
