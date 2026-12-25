// 03 rule 9, 01 rule 41: Half-Life (Steam) asks every Half-Life mod, Sven Co-op 5 is its own game; real packets as fixtures.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

void main() {
  cssTests();
  emptyTests();
  modTests();
  steamRowTests();
  otherFamilyTests();
  gamedirTests();
  late Catalog catalog;
  late GameDef hl;
  setUpAll(() {
    catalog = Catalog.build(DirCatalogFiles('../../data'));
    hl = catalog.byKey('halflife_steam')!;
  });

  ServerRecord sven() =>
      parseSourceInfo(hl, File('test/fixtures/valve/sven5-a2s-info.bin').readAsBytesSync(), const Endpoint('203.0.113.5', 27025), 40)!;

  test('a Sven Co-op 5 answer (app 225840, protocol 17) is the game Sven Co-op everywhere, the old mod stays Half-Life (01 rule 41)', () {
    final f = sven();
    expect([f.proto, f.appId, f.folder], [17, 225840, 'svencoop']);
    final sc = catalog.byKey('svencoop')!;
    expect(sc.name, 'Sven Co-op');
    expect(listKeeps(catalog, sc, f), isTrue);
    expect(listKeeps(catalog, hl, f), isFalse, reason: 'Half-Life (Steam) keeps the old mod only (protocol 47, 48)');
    expect(catalog.byRules(f.raw)?.key, 'svencoop', reason: 'LAN, add by address, History: the rules give it to Sven Co-op');
    final old = f.copyWith(proto: 48, appId: 70);
    expect(listKeeps(catalog, hl, old), isTrue);
    expect(listKeeps(catalog, sc, old), isFalse);
    expect(apiFiltersOf(sc, 'valve:appid=225840'), [r'\appid\225840']);
    expect(apiFiltersOf(sc, 'valve:gamedir=svencoop'), [r'\appid\225840\gamedir\svencoop']);
  });

  test('legacy CS:GO answers with app 4465480 and stays in CS:GO, CS2 (app 730) stays in CS2 (01 rule 41, MV18)', () {
    final go = catalog.byKey('counterstrike_go')!, cs2 = catalog.byKey('counterstrike2')!;
    final legacy = ServerRecord(
        name: 'Legacy', game: '', players: 3, max: 20, map: 'de_dust2', pingMs: 40, host: '203.0.113.7', port: 27015, proto: 17, appId: 4465480,
        folder: 'csgo');
    expect(listKeeps(catalog, go, legacy), isTrue);
    expect(listKeeps(catalog, cs2, legacy), isFalse);
    final now = legacy.copyWith(appId: 730);
    expect(listKeeps(catalog, cs2, now), isTrue);
    expect(listKeeps(catalog, go, now), isFalse);
    expect(apiFiltersOf(go, go.onlineSource), [r'\appid\4465480']);
  });

  test('CS2 vs CS:GO classification handles modded/empty desc, versions, legacy appid 4465480, pre-2023 CS:GO and Classic Offensive', () {
    final go = catalog.byKey('counterstrike_go')!, cs2 = catalog.byKey('counterstrike2')!;

    ServerRecord rec({
      required int appId,
      String folder = 'csgo',
      String? desc = '',
      String? version = '',
      int proto = 17,
    }) {
      final raw = ciMap<String>()
        ..['appid'] = '$appId'
        ..['folder'] = folder
        ..['proto'] = '$proto';
      if (desc != null) raw['desc'] = desc;
      if (version != null) raw['version'] = version;
      return ServerRecord(
        name: 'S',
        game: '',
        players: 4,
        max: 16,
        map: 'de_mirage',
        pingMs: 30,
        host: '203.0.113.9',
        port: 27015,
        proto: proto,
        appId: appId,
        folder: folder,
        desc: desc ?? '',
        version: version ?? '',
        raw: raw,
      );
    }

    // CS2 with standard, modded, empty desc, appid 0, empty version and >= 1.100 / 2.x versions.
    final cs2Cases = [
      rec(appId: 730, desc: 'Counter-Strike 2', version: '1.42.0.2'),
      rec(appId: 730, desc: 'Retakes', version: '1.42.0.2'),
      rec(appId: 730, desc: 'Zombie Escape', version: '1.42.0.2'),
      rec(appId: 730, desc: '', version: '1.42.0.2'),
      rec(appId: 0, desc: 'Retakes', version: '1.42.0.2'),
      rec(appId: 0, desc: '', version: '1.42.0.2'),
      rec(appId: 730, desc: 'Retakes', version: ''),
      rec(appId: 730, desc: '', version: ''),
      rec(appId: 730, desc: 'Retakes', version: '1.100.0.1'),
      rec(appId: 730, desc: 'Retakes', version: '2.0.0.0'),
    ];
    for (final f in cs2Cases) {
      expect(catalog.byRules(f.raw)?.key, 'counterstrike2', reason: '${f.raw}');
      expect(listKeeps(catalog, cs2, f), isTrue, reason: '${f.raw}');
      expect(listKeeps(catalog, go, f), isFalse, reason: '${f.raw}');
    }

    // CS:GO legacy (appid 4465480) stays CS:GO with standard/modded desc, 1.99.9.9, spoofed 1.42.0.2, or missing desc/version.
    final csgoLegacyCases = [
      rec(appId: 4465480, desc: 'Counter-Strike: Global Offensive', version: '1.38.8.1'),
      rec(appId: 4465480, desc: 'Retakes', version: '1.38.8.1'),
      rec(appId: 4465480, desc: 'Zombie Escape', version: '1.99.9.9'),
      rec(appId: 4465480, desc: 'Retakes', version: '1.42.0.2'),
      rec(appId: 4465480, desc: null, version: null),
    ];
    for (final f in csgoLegacyCases) {
      expect(catalog.byRules(f.raw)?.key, 'counterstrike_go', reason: '${f.raw}');
      expect(listKeeps(catalog, go, f), isTrue, reason: '${f.raw}');
      expect(listKeeps(catalog, cs2, f), isFalse, reason: '${f.raw}');
    }

    // Pre-2023 CS:GO on appid 730 (and appid 0) with CS:GO or modded desc classifies as CS:GO, passes counterstrike_go, and is rejected by CS2.
    final pre2023Cases = [
      rec(appId: 730, desc: 'Counter-Strike: Global Offensive', version: '1.35.3.104'),
      rec(appId: 730, desc: 'Retakes', version: '1.35.3.104'),
      rec(appId: 730, desc: 'Counter-Strike: Global Offensive', version: '1.38.8.1'),
      rec(appId: 730, desc: 'Zombie Escape', version: '1.38.8.1'),
      rec(appId: 730, desc: 'Counter-Strike: Global Offensive', version: '1.99.9.9'),
      rec(appId: 730, desc: 'Retakes', version: '1.99.9.9'),
      rec(appId: 0, desc: 'Retakes', version: '1.38.8.1'),
    ];
    for (final f in pre2023Cases) {
      expect(catalog.byRules(f.raw)?.key, 'counterstrike_go', reason: '${f.raw}');
      expect(listKeeps(catalog, go, f), isTrue, reason: '${f.raw}');
      expect(listKeeps(catalog, cs2, f), isFalse, reason: '${f.raw}');
    }

    // Classic Offensive (appid 730, folder csco) belongs to neither CS:GO nor CS2.
    final csco = rec(appId: 730, folder: 'csco', desc: 'Classic Offensive', version: '30.00.0.0');
    expect(catalog.byRules(csco.raw), isNull);
    expect(listKeeps(catalog, cs2, csco), isFalse);
    expect(listKeeps(catalog, go, csco), isFalse);
  });

  test('valveMaster admits legacy CS:GO appid 730 classified as counterstrike_go while CS2 rejects it', () async {
    final r = Rig();
    r.fake.names['gs.example.org'] = '198.51.100.2';
    const srv = Endpoint('9.9.8.1', 27015);
    final page = _page([srv]);
    r.fake.udpServer('198.51.100.2', 27011).onPrefix([0x31], [page]);
    final a2s = [
      ...ff4, 0x49, 17,
      ...utf8.encode('Legacy CSGO 730\x00de_mirage\x00csgo\x00Counter-Strike: Global Offensive\x00'),
      730 & 0xFF, (730 >> 8) & 0xFF,
      8, 16, 0, 0x64, 0x6C, 0, 1,
      ...utf8.encode('1.38.8.1\x00'),
    ];
    r.fake.udpServer(srv.host, srv.port).onPrefix([...ff4, 0x54], [a2s]);
    final ctx = MasterContext(r.env, slotEntries: (slot, l) => slot == 'valve' ? ['gs.example.org/27010+27011'] : l);

    final go = r.game('Counter-Strike: Global Offensive');
    final cs2 = r.game('Counter-Strike 2');
    final goRes = await r.clock.run(() => valveMaster(ctx, go, go.onlineSource));
    expect(goRes.rows.map((x) => x.name), ['Legacy CSGO 730']);
    final cs2Res = await r.clock.run(() => valveMaster(MasterContext(r.env, slotEntries: ctx.slotEntries), cs2, cs2.onlineSource));
    expect(cs2Res.rows, isEmpty);
  });

  test('a Source answer under a GoldSrc folder stays out: Day of Defeat: Source (app 300, folder dod)', () {
    final f = sven().copyWith(appId: 300, folder: 'dod');
    expect(listKeeps(catalog, hl, f), isFalse);
    expect(listKeeps(catalog, hl, sven().copyWith(appId: 225840, folder: 'dod')), isFalse);
    expect(listKeeps(catalog, catalog.byKey('halflife_won')!, sven()), isFalse, reason: 'WON keeps its protocol range');
  });

  test('an old Counter-Strike: Source (v34, Source SDK Base app 215) stays in its list (01 rule 41)', () {
    final css = catalog.byKey('cs_source')!;
    final f = parseSourceInfo(css, File('test/fixtures/valve/css-v34-a2s-info.bin').readAsBytesSync(), const Endpoint('203.0.113.6', 27016), 40)!;
    expect([f.proto, f.appId, f.folder, f.version], [7, 215, 'cstrike', '1.0.0.34 (P7)']);
    expect(listKeeps(catalog, css, f), isTrue);
    expect(listKeeps(catalog, catalog.byKey('counterstrike2')!, f), isFalse, reason: 'another folder');
    expect(listKeeps(catalog, catalog.byKey('halflife2dm')!, f.copyWith(folder: 'hl2mp')), isFalse, reason: 'a game without folders keeps its own app only');
  });

  test('valve:goldsrc asks Opposing Force and the whole list of the community masters (03 rule 9)', () {
    final fl = valveFilters('valve:goldsrc');
    expect(fl.first, r'\gamedir\cstrike');
    expect(fl, containsAll([r'\gamedir\gearbox', r'\gamedir\svencoop', r'\gamedir\ns', '']));
    expect(fl.last, '', reason: 'the whole list last: it adds the mods no folder names');
  });

  test('the Web API asks every Half-Life mod by app 70, each filter once (03 rule 9)', () {
    final api = apiFilters(valveFilters('valve:goldsrc'));
    expect(api.where((x) => x == r'\appid\70').length, 1);
    expect(api, isNot(contains(r'\gamedir\ns')), reason: 'the Web API lists nothing for a folder without its app');
    expect(api, isNot(contains('')), reason: 'an empty filter would ask every Steam server');
    expect(api.where((x) => x.contains('225840')), isEmpty, reason: 'Sven Co-op 5 is its own game; the old mod runs on app 70');
    expect(api, contains(r'\appid\50\gamedir\gearbox'));
    expect(apiFilters([r'\appid\440']), [r'\appid\440']);
  });
}

/// One community master lists two Counter-Strike: Source servers: a Steam one (app 240) and a v34 (app 215, the real packet).
Future<MasterResult> _cssWorld() async {
  final r = Rig();
  r.fake.names['gs.example.org'] = '198.51.100.2';
  final steam = const Endpoint('9.9.4.1', 27015), v34 = const Endpoint('9.9.4.2', 27016);
  final page = BytesBuilder()..add([...ff4, 0x66, 0x0A]);
  for (final e in [steam, v34]) {
    page.add([...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF]);
  }
  page.add([0, 0, 0, 0, 0, 0]);
  r.fake.udpServer('198.51.100.2', 27011).onPrefix([0x31], [page.takeBytes()]);
  final info = [...ff4, 0x49, 17, ...utf8.encode('Steam CSS\x00de_dust2\x00cstrike\x00Counter-Strike: Source\x00'), 240, 0, 1, 32, 0, 0x64, 0x6C, 0, 0];
  r.fake.udpServer(steam.host, steam.port).onPrefix([...ff4, 0x54], [info]);
  r.fake.udpServer(v34.host, v34.port).onPrefix([...ff4, 0x54], [File('test/fixtures/valve/css-v34-a2s-info.bin').readAsBytesSync()]);
  final ctx = MasterContext(r.env, slotEntries: (slot, l) => slot == 'valve' ? ['gs.example.org/27010+27011'] : l);
  final d = r.game('Counter-Strike: Source');
  return r.clock.run(() => valveMaster(ctx, d, d.onlineSource));
}

void cssTests() {
  test('valve:appid=240 without the Web API keeps the v34 server of the community list (01 rule 41, 03 rule 10)', () async {
    final res = await _cssWorld();
    expect({for (final f in res.rows) f.appId}, {240, 215});
  });
}

void emptyTests() {
  Future<MasterResult> run(bool answers) async {
    final r = Rig();
    r.fake.names['gs.example.org'] = '198.51.100.2';
    if (answers) r.fake.udpServer('198.51.100.2', 27011).onPrefix([0x31], [[...ff4, 0x66, 0x0A, 0, 0, 0, 0, 0, 0]]);
    final ctx = MasterContext(r.env, slotEntries: (slot, l) => slot == 'valve' ? ['gs.example.org/27010+27011'] : l);
    final d = r.game('Dystopia');
    return r.clock.run(() => valveMaster(ctx, d, d.onlineSource));
  }

  test('a Valve master that answers with the end page only: no servers listed, not "did not answer" (03 rule 11c)', () async {
    expect((await run(true)).note, 'No servers listed for Dystopia.');
    expect((await run(false)).note, 'The Valve master server did not answer. Try again.');
  });
}

void modTests() {
  test('a Source mod with its own Steam app: the Web API asks that app too, the community masters do not (03 rule 9)', () {
    final c = Catalog.build(DirCatalogFiles('../../data'));
    final d = c.byKey('dystopia')!;
    final api = apiFiltersOf(d, d.onlineSource);
    expect(api, contains(r'\appid\17580'), reason: 'measured with a key 2026-12-02: 12 rows, 0 under the SDK base filters');
    expect(api, containsAll(apiFilters(valveFilters(d.onlineSource))));
    expect(valveFilters(d.onlineSource), isNot(contains(r'\appid\17580')), reason: 'gs4u answers an unknown app with its whole list');
    final noAppMod = GameDef(key: 'somemod', name: 'Some Mod', family: 'goldsrc', onlineSource: 'valve:mod=somemod');
    expect(apiFiltersOf(noAppMod, noAppMod.onlineSource), apiFilters(valveFilters(noAppMod.onlineSource)), reason: 'no Steam app named');
    final tf = c.byKey('teamfortress2')!;
    expect(apiFiltersOf(tf, tf.onlineSource), [r'\appid\440']);
  });
}

void steamRowTests() {
  test('a Web API row of a non GoldSrc app with version 1.1.x keeps protocol 0 (03 rule 40)', () {
    final c = Catalog.build(DirCatalogFiles('../../data'));
    final d = c.byKey('projectzomboid')!;
    final f = steamRow(d, {'addr': '203.0.113.7:16261', 'gameport': 16261, 'appid': 108600, 'gamedir': 'zomboid', 'version': '1.1.0.0'}, '')!;
    expect([f.proto, f.version], [0, '1.1.0.0']);
    expect(listKeeps(c, d, f), isTrue);
    final hl = steamRow(c.byKey('halflife_steam')!, {'addr': '203.0.113.8:27015', 'appid': 10, 'gamedir': 'cstrike', 'version': '1.1.2.7/Stdio'}, '')!;
    expect(hl.proto, 48);
  });
}

void otherFamilyTests() {
  test('a q3 game with a Valve part: a junk community list is judged by A2S and dropped, not all asked (03 rule 10, AI12)', () async {
    final r = Rig();
    r.fake.names['gs.example.org'] = '198.51.100.2';
    final junk = [for (var i = 1; i <= 120; i++) Endpoint('9.9.5.$i', 27015)];
    final page = BytesBuilder()..add([...ff4, 0x66, 0x0A]);
    for (final e in junk) {
      page.add([...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF]);
    }
    page.add([0, 0, 0, 0, 0, 0]);
    r.fake.udpServer('198.51.100.2', 27011).onPrefix([0x31], [page.takeBytes()]);
    final info = [...ff4, 0x49, 48, ...utf8.encode('CS\x00de_dust2\x00cstrike\x00Counter-Strike\x00'), 10, 0, 1, 32, 0, 0x64, 0x6C, 0, 0];
    for (final e in junk) {
      r.fake.udpServer(e.host, e.port).onPrefix([...ff4, 0x54], [info]);
    }
    final ctx = MasterContext(r.env, slotEntries: (slot, l) => slot == 'valve' ? ['gs.example.org/27010+27011'] : l);
    final d = r.game('Warfork').copyWith(onlineSource: 'valve:appid=671610');
    final res = await r.clock.run(() => valveMaster(ctx, d, d.onlineSource));
    expect(res.rows, isEmpty);
    expect(res.note, 'No servers listed for Warfork without a Steam Web API key. Add a free key in Settings > Master Servers > Steam (all games).');
    expect(junk.where((e) => r.wire.to(e).isNotEmpty).length, lessThanOrEqualTo(steamSampleSize), reason: 'only the sample is asked');
  });
}

List<int> _page(List<Endpoint> eps) {
  final b = BytesBuilder()..add([...ff4, 0x66, 0x0A]);
  for (final e in eps) {
    b.add([...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF]);
  }
  b.add([0, 0, 0, 0, 0, 0]);
  return b.takeBytes();
}

List<int> _info(String dir, int app) =>
    [...ff4, 0x49, 17, ...utf8.encode('S\x00m\x00$dir\x00G\x00'), app & 0xFF, app >> 8, 1, 8, 0, 0x64, 0x6C, 0, 0];

void gamedirTests() {
  test('an appid game with folders and no key: the community masters are asked app and folder too; a junk app list is dropped, the folder list kept (03 rule 10c)', () async {
    final r = Rig();
    r.fake.names['gs.example.org'] = '198.51.100.2';
    final junk = [for (var i = 1; i <= 60; i++) Endpoint('9.9.6.$i', 27015)];
    final real = [for (var i = 1; i <= 3; i++) Endpoint('9.9.7.$i', 27015)];
    final m = r.fake.udpServer('198.51.100.2', 27011);
    m.on([0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00\\appid\\550\\gamedir\\left4dead2\x00')], [_page(real)]);
    m.on([0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00\\appid\\550\x00')], [_page(junk)]);
    for (final e in junk) {
      r.fake.udpServer(e.host, e.port).onPrefix([...ff4, 0x54], [_info('cstrike', 240)]);
    }
    for (final e in real) {
      r.fake.udpServer(e.host, e.port).onPrefix([...ff4, 0x54], [_info('left4dead2', 550)]);
    }
    final ctx = MasterContext(r.env, slotEntries: (slot, l) => slot == 'valve' ? ['gs.example.org/27010+27011'] : l);
    final d = r.game('Left 4 Dead 2');
    final res = await r.clock.run(() => valveMaster(ctx, d, d.onlineSource));
    expect({for (final f in res.rows) Endpoint(f.host, f.port)}, real.toSet());
  });

  test('a general list that holds some of the game: the folder list stands, the general list is not asked whole (03 rule 10c)', () async {
    final r = Rig();
    r.fake.names['gs.example.org'] = '198.51.100.2';
    final real = [for (var i = 1; i <= 8; i++) Endpoint('9.9.7.$i', 27015)];
    final other = [for (var i = 1; i <= 52; i++) Endpoint('9.9.6.$i', 27015)];
    final m = r.fake.udpServer('198.51.100.2', 27011);
    m.on([0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00\\appid\\550\\gamedir\\left4dead2\x00')], [_page(real)]);
    m.on([0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00\\appid\\550\x00')], [_page([...other, ...real])]);
    for (final e in other) {
      r.fake.udpServer(e.host, e.port).onPrefix([...ff4, 0x54], [_info('cstrike', 240)]);
    }
    for (final e in real) {
      r.fake.udpServer(e.host, e.port).onPrefix([...ff4, 0x54], [_info('left4dead2', 550)]);
    }
    final ctx = MasterContext(r.env, random: Random(1), slotEntries: (slot, l) => slot == 'valve' ? ['gs.example.org/27010+27011'] : l);
    final d = r.game('Left 4 Dead 2');
    final res = await r.clock.run(() => valveMaster(ctx, d, d.onlineSource));
    expect({for (final f in res.rows) Endpoint(f.host, f.port)}, real.toSet());
    expect(other.where((e) => r.wire.to(e).isNotEmpty).length, lessThanOrEqualTo(steamSampleSize), reason: 'only the sample');
  });
}
