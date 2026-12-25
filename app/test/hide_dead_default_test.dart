// All server-list filter checkboxes default to off on fresh start and on Reset; explicit toggles persist.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  test('fresh profile and missing settings: all filter checkboxes are off and filtersAtReset is true', () {
    final m = model(settings: plat.Settings());
    expect(m.fNotFull, isFalse);
    expect(m.fHasPlayers, isFalse);
    expect(m.fNoPassword, isFalse);
    expect(m.fNoBots, isFalse);
    expect(m.hideDead, isFalse);
    expect(m.hideFake, isFalse);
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

  test('explicitly toggled on stays on over a restart', () {
    final s = plat.Settings()
      ..setBool('srv.hideDead', true)
      ..setBool('srv.hideFake', true);
    final m = model(settings: s);
    expect(m.hideDead, isTrue);
    expect(m.hideFake, isTrue);
    m.dispose();

    final m2 = model(settings: plat.Settings());
    m2.setFilters(dead: true, fake: true, notFull: true, hasPlayers: true, noPassword: true, noBots: true);
    final again = model(settings: m2.settings);
    expect(again.hideDead, isTrue);
    expect(again.hideFake, isTrue);
    expect(again.fNotFull, isTrue);
    expect(again.fHasPlayers, isTrue);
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

  test('Reset sets all filter checkboxes off and clears text/dropdown filters', () {
    final m = model(settings: plat.Settings());
    m.setFilters(
      name: 'pub',
      map: 'dm17',
      version: '1.32',
      mode: 'FFA',
      geoRegion: 'Europe',
      latency: 100,
      notFull: true,
      hasPlayers: true,
      noPassword: true,
      noBots: true,
      wdLimitedGear: true,
      wdInfantryOnly: true,
      wdHardcore: true,
      dead: true,
      fake: true,
    );
    expect(m.filtersAtReset, isFalse);
    m.resetFilters();
    expect(m.fName, isEmpty);
    expect(m.fMap, isEmpty);
    expect(m.fVersion, isEmpty);
    expect(m.fMode, isEmpty);
    expect(m.fGeoRegion, isEmpty);
    expect(m.fLatency, 0);
    expect(m.fNotFull, isFalse);
    expect(m.fHasPlayers, isFalse);
    expect(m.fNoPassword, isFalse);
    expect(m.fNoBots, isFalse);
    expect(m.fWdLimitedGear, isFalse);
    expect(m.fWdInfantryOnly, isFalse);
    expect(m.fWdHardcore, isFalse);
    expect(m.hideDead, isFalse);
    expect(m.hideFake, isFalse);
    expect(m.filtersAtReset, isTrue);

    m.setTab(ServersTab.lan);
    m.setScanInstalledOnly(true);
    expect(m.filtersAtReset, isFalse);
    m.resetFilters();
    expect(m.scanInstalledOnly, isFalse);
    expect(m.filtersAtReset, isTrue);
    m.dispose();
  });
}
