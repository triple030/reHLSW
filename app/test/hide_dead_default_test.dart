// Hide fake servers defaults to on and other filter checkboxes default to off on fresh start and Reset. Explicit toggles persist.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3Net;
import 'support.dart';

void main() {
  test('fresh profile and missing settings: hideFake is on, other filter checkboxes are off, and filtersAtReset is true', () {
    final m = model(settings: plat.Settings());
    expect(m.fNotFull, isFalse);
    expect(m.fMinPlayers, isNull);
    expect(m.fMaxPlayers, isNull);
    expect(m.fNoPassword, isFalse);
    expect(m.fNoBots, isFalse);
    expect(m.hideDead, isFalse);
    expect(m.hideFake, isTrue);
    expect(m.fWdLimitedGear, isFalse);
    expect(m.fWdInfantryOnly, isFalse);
    expect(m.fWdHardcore, isFalse);
    expect(m.scanInstalledOnly, isFalse);
    expect(m.filter.hideDead, isFalse);
    expect(m.fName, isEmpty);
    expect(m.fMap, isEmpty);
    expect(m.fVersion, isEmpty);
    expect(m.fMode, isEmpty);
    expect(m.fGeoRegion, isEmpty);
    expect(m.fLatency, 0);
    expect(m.filtersAtReset, isTrue);
    m.dispose();
  });

  test('explicit toggles persist over a restart', () {
    final s = plat.Settings()
      ..setBool('srv.hideDead', true)
      ..setBool('srv.hideFake', false);
    final m = model(settings: s);
    expect(m.hideDead, isTrue);
    expect(m.hideFake, isFalse);
    m.dispose();

    final m2 = model(settings: plat.Settings());
    m2.setFilters(dead: true, fake: false, notFull: true, minPlayers: 1, noPassword: true, noBots: true);
    final again = model(settings: m2.settings);
    expect(again.hideDead, isTrue);
    expect(again.hideFake, isFalse);
    expect(again.fNotFull, isTrue);
    expect(again.fMinPlayers, 1);
    expect(again.fNoPassword, isTrue);
    expect(again.fNoBots, isTrue);
    m2.dispose();
    again.dispose();
  });

  test('05 L9 Hide unresponsive applies on every tab when enabled; no ping counts as dead on Internet only', () {
    final m = model(settings: plat.Settings());
    for (final tab in ServersTab.values) {
      m.setTab(tab);
      expect(m.filter.hideDead, isFalse, reason: '$tab');
      expect(m.filter.noPingIsDead, tab == ServersTab.internet, reason: '$tab');
    }
    m.setFilters(dead: true);
    for (final tab in ServersTab.values) {
      m.setTab(tab);
      expect(m.filter.hideDead, isTrue, reason: '$tab');
    }
    m.dispose();
  });

  test('Reset restores hideFake on, other filter checkboxes off, and clears text/dropdown filters', () {
    final m = model(settings: plat.Settings());
    m.setFilters(
      name: 'pub',
      map: 'dm17',
      version: '1.32',
      mode: 'FFA',
      geoRegion: 'Europe',
      latency: 100,
      notFull: true,
      minPlayers: 1,
      noPassword: true,
      noBots: true,
      wdLimitedGear: true,
      wdInfantryOnly: true,
      wdHardcore: true,
      dead: true,
      fake: false,
    );
    expect(m.fGeoRegion, 'EU');
    expect(m.filtersAtReset, isFalse);
    m.resetFilters();
    expect(m.fName, isEmpty);
    expect(m.fMap, isEmpty);
    expect(m.fVersion, isEmpty);
    expect(m.fMode, isEmpty);
    expect(m.fGeoRegion, isEmpty);
    expect(m.fLatency, 0);
    expect(m.fNotFull, isFalse);
    expect(m.fMinPlayers, isNull);
    expect(m.fMaxPlayers, isNull);
    expect(m.fNoPassword, isFalse);
    expect(m.fNoBots, isFalse);
    expect(m.fWdLimitedGear, isFalse);
    expect(m.fWdInfantryOnly, isFalse);
    expect(m.fWdHardcore, isFalse);
    expect(m.hideDead, isFalse);
    expect(m.hideFake, isTrue);
    expect(m.filtersAtReset, isTrue);

    m.setTab(ServersTab.lan);
    m.setScanInstalledOnly(true);
    expect(m.filtersAtReset, isFalse);
    m.resetFilters();
    expect(m.scanInstalledOnly, isFalse);
    expect(m.filtersAtReset, isTrue);
    m.dispose();
  });

  test('Hide fake servers defaults to on, hides fake rows, persists opt-out, and resets back to on on Internet only', () async {
    final s = plat.Settings();
    final m = ServersModel(
      catalog: catalog,
      net: q3Net(),
      settings: s,
      fs: plat.MemFs(),
      userDir: '/u',
    );
    addTearDown(m.dispose);
    expect(m.hideFake, isTrue);
    expect(m.hideDead, isFalse);
    expect(m.filtersAtReset, isTrue);
    expect(m.filtersNarrowing, isFalse);

    m.chooseGame('Quake 3 Arena');
    await pumpEventQueue();
    final hiddenCount = m.view.length;
    expect(hiddenCount, 20);
    expect(m.counts.$2, greaterThan(0));

    // User explicitly unticks Hide fake servers: fakes appear immediately and opt-out persists across reloads.
    m.setFilters(fake: false);
    expect(m.hideFake, isFalse);
    expect(m.filtersAtReset, isFalse);
    expect(m.view.length, greaterThan(hiddenCount));
    expect(s.get('srv.hideFake'), '0');

    final reloaded = ServersModel(
      catalog: catalog,
      net: q3Net(),
      settings: s,
      fs: plat.MemFs(),
      userDir: '/u',
    );
    addTearDown(reloaded.dispose);
    expect(reloaded.hideFake, isFalse);
    expect(reloaded.filtersAtReset, isFalse);

    // Reset on non-Internet tab leaves Hide fake servers untouched.
    reloaded.setTab(ServersTab.lists);
    reloaded.resetFilters();
    expect(reloaded.hideFake, isFalse);

    // Reset on Internet tab restores Hide fake servers to default (on).
    reloaded.setTab(ServersTab.internet);
    reloaded.resetFilters();
    expect(reloaded.hideFake, isTrue);
    expect(reloaded.filtersAtReset, isTrue);
    expect(s.get('srv.hideFake'), '1');
  });
}
