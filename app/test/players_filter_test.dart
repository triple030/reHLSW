import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003_menu.dart' show Menu2003Box;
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
  group('playersFilterSummary formatting', () {
    test('formats unset, min-only, max-only, zero, exact, and range bounds', () {
      expect(playersFilterSummary(null, null), (text: 'All', raw: false));
      expect(playersFilterSummary(4, null), (text: '4+', raw: true));
      expect(playersFilterSummary(0, null), (text: '0+', raw: true));
      expect(playersFilterSummary(null, 16), (text: '<= 16', raw: true));
      expect(playersFilterSummary(null, 0), (text: '0', raw: true));
      expect(playersFilterSummary(10, 10), (text: '10', raw: true));
      expect(playersFilterSummary(0, 0), (text: '0', raw: true));
      expect(playersFilterSummary(4, 24), (text: '4-24', raw: true));
    });
  });

  group('ServersModel min/max players filter state and persistence', () {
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

  group('PlayersFilterBox and MobileFilterSheet widget behavior', () {
    testWidgets('Modern FilterBand popover: presets, digits-only Min/Max, Clear, Escape, and Enter', (t) async {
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
            width: 1000,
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

      expect(_key('filter:players'), findsOneWidget);
      expect(find.descendant(of: _key('filter:players'), matching: find.text('All')), findsOneWidget);

      // Open popover and immediately press Escape without focusing any input -> closes cleanly.
      await t.tap(_key('filter:players'));
      await t.pump();
      expect(_key('filter:players-popover'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(_key('filter:players-popover'), findsNothing);

      // Open popover and click preset 4-16.
      await t.tap(_key('filter:players'));
      await t.pump();
      expect(_key('filter:players-popover'), findsOneWidget);
      await t.tap(_key('players-preset:4-16'));
      await t.pump();
      expect(_key('filter:players-popover'), findsNothing);
      expect(m.fMinPlayers, 4);
      expect(m.fMaxPlayers, 16);
      expect(m.view.map((r) => r.rec.name), unorderedEquals(<String>['Mid', 'Small']));
      expect(find.descendant(of: _key('filter:players'), matching: find.text('4-16')), findsOneWidget);

      // Open popover, type non-digits + digits into Min and Max (digitsOnly strips letters).
      await t.tap(_key('filter:players'));
      await t.pump();
      final minEdit = find.descendant(of: _key('filter:players-min'), matching: find.byType(EditableText));
      final maxEdit = find.descendant(of: _key('filter:players-max'), matching: find.byType(EditableText));
      await t.enterText(minEdit, '1a0');
      await t.pump();
      expect(m.fMinPlayers, 10);

      // Typing min > max (e.g. max=5 while min=10) does not fight typing and matches 0 rows.
      await t.enterText(maxEdit, '5');
      await t.pump();
      expect(m.fMinPlayers, 10);
      expect(m.fMaxPlayers, 5);
      expect(m.view, isEmpty);

      // Escape dismisses popover.
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(_key('filter:players-popover'), findsNothing);

      // Open again and tap Clear -> resets bounds and closes.
      await t.tap(_key('filter:players'));
      await t.pump();
      await t.tap(_key('filter:players-clear'));
      await t.pump();
      expect(_key('filter:players-popover'), findsNothing);
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
      expect(m.view, hasLength(4));

      // Open again, enter Min=8 and submit via Enter -> closes cleanly.
      await t.tap(_key('filter:players'));
      await t.pump();
      await t.enterText(find.descendant(of: _key('filter:players-min'), matching: find.byType(EditableText)), '8');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(_key('filter:players-popover'), findsNothing);
      expect(m.fMinPlayers, 8);
      expect(m.fMaxPlayers, isNull);
      expect(find.descendant(of: _key('filter:players'), matching: find.text('8+')), findsOneWidget);

      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Classic 2003 filter bar renders PlayersFilterBox with Menu2003Box popover', (t) async {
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
      final (m, ui, _) = await pumpSkin(t, '2003', size: const Size(1100, 744), net: net);
      ui.setFilters(true);
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      await t.pump();

      expect(_key('filter:players'), findsOneWidget);
      await t.tap(_key('filter:players'));
      await t.pump();
      expect(find.byType(Menu2003Box), findsOneWidget);
      expect(_key('players-preset:4+'), findsOneWidget);

      await t.tap(_key('players-preset:4+'));
      await t.pump();
      expect(m.fMinPlayers, 4);
      expect(m.fMaxPlayers, isNull);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Active']);
      expect(t.takeException(), isNull);

      await settle(t);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('MobileFilterSheet renders inline Players presets and digits-only Min/Max inputs', (t) async {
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

      // Presets render as compact inline buttons side-by-side rather than full-width stacked rows.
      await t.ensureVisible(_key('mobile-filter:players-preset:1+'));
      final r1 = t.getRect(_key('mobile-filter:players-preset:1+'));
      final r4 = t.getRect(_key('mobile-filter:players-preset:4+'));
      expect(r4.top, r1.top);
      expect(r4.left, greaterThan(r1.right));

      await t.ensureVisible(_key('mobile-filter:players-preset:8-24'));
      await t.tap(_key('mobile-filter:players-preset:8-24'));
      await t.pump();
      expect(m.fMinPlayers, 8);
      expect(m.fMaxPlayers, 24);
      expect(m.view.map((r) => r.rec.name).toList(), <String>['Mid']);

      await t.ensureVisible(_key('mobile-filter:players-max'));
      await t.enterText(
        find.descendant(of: _key('mobile-filter:players-max'), matching: find.byType(EditableText)),
        '9x',
      );
      await t.pump();
      expect(m.fMaxPlayers, 9);
      expect(m.view, isEmpty);

      await t.tap(_key('mobile-filter:reset'));
      await t.pump();
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
      expect(m.view, hasLength(3));
      expect(t.takeException(), isNull);

      await t.pumpWidget(const SizedBox());
    });

    testWidgets('pending debounced Min typing on a long list is cancelled by preset click and does not overwrite it', (t) async {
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

      // Clicking preset 4-16 cancels the pending timer and applies 4-16 cleanly.
      range.applyPreset(4, 16);
      expect(m.fMinPlayers, 4);
      expect(m.fMaxPlayers, 16);

      // Advancing past debounce delay keeps 4-16 (stale '12' never fires).
      await t.pump(const Duration(milliseconds: 250));
      expect(m.fMinPlayers, 4);
      expect(m.fMaxPlayers, 16);

      // Type '9' then Reset -> pending edit is cancelled and does not overwrite Reset.
      range.min.text = '9';
      range.typeMin('9');
      m.resetFilters();
      await t.pump(const Duration(milliseconds: 250));
      expect(m.fMinPlayers, isNull);
      expect(m.fMaxPlayers, isNull);
      expect(range.min.text, isEmpty);
    });
  });
}
