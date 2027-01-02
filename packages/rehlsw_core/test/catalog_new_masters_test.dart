// 03 rule 20e: games and masters added after the probe (each master answered).
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  String src(String k) => cat.byKey(k)!.onlineSource;

  test('new games: family and own master', () {
    expect(cat.problems, isEmpty);
    expect((cat.byKey('alienarena')!.family, src('alienarena')), ('q2', 'q2m:master2.alienarena.org/27900'));
    expect((cat.byKey('openarena')!.family, src('openarena')), ('q3', 'dp:dpmaster.deathmask.net/27950/71'));
    expect((cat.byKey('unvanquished')!.family, src('unvanquished')), ('q3', 'dp:master.unvanquished.net/27950/86'));
    expect((cat.byKey('smokinguns')!.family, src('smokinguns')), ('q3', 'dp:master.smokin-guns.org/27950/68'));
    expect((cat.byKey('q3rally')!.family, src('q3rally')), ('q3', 'dp:dpmaster.deathmask.net/27950/Q3Rally 71'));
    expect((cat.byKey('netquake')!.family, src('netquake')), ('nq', 'quakeone:https://master.quakeone.com/raw/FTE-Quake.txt;dp:dpmaster.deathmask.net/27950/DarkPlaces-Quake 3'));
  });

  test('more masters: Quake 4, QuakeWorld, Enemy Territory, Call of Duty, Jedi Academy', () {
    expect(src('quake4'), 'd3m:master.quakehub.net/27650');
    expect(src('quakeworld'), endsWith(',master.quakeworld.nu/27000'));
    expect(src('wolfenstein_et'), endsWith(',master0.etmaster.net/27950/84,master0.etmaster.net/27950/82'));
    for (final (k, port) in [('callofduty', 20510), ('callofduty_uo', 20610), ('callofduty2', 20710), ('callofduty4', 20810)]) {
      expect(src(k), contains('master.cod.pm/$port/'), reason: k);
    }
    for (final proto in const <int>[118, 115, 117, 120, 119]) {
      expect(src('callofduty2'), contains('cod2master.activision.com/20710/$proto'));
      expect(src('callofduty2'), contains('master.cod.pm/20710/$proto'));
      expect(src('callofduty2'), contains('master.cod2x.me/20710/$proto'));
    }
    final cod2Entries = src('callofduty2').replaceFirst('dp:', '').split(',');
    expect(cod2Entries.length, 15);
    expect(cod2Entries.toSet().length, 15);
    expect(src('jediacademy'), endsWith(',master.jk2mv.org/29060/26,master.jk2mv.org/29060/25'));
  });

  // Own icons for the free standalone games: each shows its own picture, taken from
  // its official release or repository (docs/reference/DATA-ORIGINS.md); NetQuake and Halo CE keep their parent's
  test('new games show their own picture (GameIcons.shown)', () {
    final icons = GameIcons(cat);
    bool exists(String n) => File('../../assets/icons/games/$n.png').existsSync();
    String shown(String k) => icons.shown(cat.byKey(k)!.name, '', exists);
    for (final k in ['openarena', 'q3rally', 'unvanquished', 'smokinguns', 'alienarena', 'assaultcube', 'redeclipse', 'teeworlds']) {
      expect(shown(k), k);
    }
    expect((shown('netquake'), shown('haloce')), ('q1', 'halo'));
  });

  test('LAN port 27910: a Quake 2 server stays Quake 2, an Alien Arena server (folder arena) is Alien Arena', () {
    ServerRecord q2(String folder) =>
        ServerRecord(name: 'x', game: '', players: 0, max: 16, map: 'q2dm1', pingMs: 1, host: '192.168.1.9', port: 27910, folder: folder, proto: 34);
    final group = lanFamily(cat, 'q2');
    expect(lanOwnerSure(cat, group, q2('baseq2')).$1?.key, 'quake2');
    expect(lanOwnerSure(cat, group, q2('openffa')).$1?.key, 'quake2');
    expect(lanOwnerSure(cat, group, q2('arena')).$1?.key, 'alienarena');
  });
}
