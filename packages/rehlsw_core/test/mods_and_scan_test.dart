import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

void main() {
  late Catalog catalog;
  late JoinTemplates templates;

  setUpAll(() {
    catalog = Catalog.build(DirCatalogFiles('../../data'));
    templates = JoinTemplates(catalog);
  });

  test('Shipped catalog with expanded mod tables and templates builds with zero problems', () {
    expect(catalog.problems, isEmpty);
  });

  test('KF, Serious Sam, and OPF templates and param lists work, URL mode keeps extra args', () {
    final kf = catalog.byKey('killingfloor')!;
    expect(templates.has(kf), isTrue);
    expect(templates.build(kf, '1.2.3.4', 7777, extra: '-windowed'), equals(['1.2.3.4:7777', '-windowed']));

    final ss = catalog.byKey('serioussam')!;
    expect(templates.has(ss), isTrue);
    expect(templates.build(ss, '1.2.3.4', 25600, password: 'pw'), equals(['+password', 'pw', '+connect', '1.2.3.4:25600']));

    final opf = catalog.byKey('opflashpoint')!;
    expect(templates.params(opf).map((p) => p.name), contains('No splash'));

    final ut2004 = catalog.byKey('ut2004')!;
    expect(
      templates.build(ut2004, '1.2.3.4', 7777, password: 'sec', player: 'PlayerOne', extra: '-software'),
      equals(['1.2.3.4:7777?Name=PlayerOne?password=sec', '-software']),
    );
  });

  test('modNameFor resolves human-readable mod and mode names across games', () {
    expect(templates.modNameFor(catalog.byKey('ut2004'), 'xDeathMatch'), 'Death Match');
    expect(templates.modNameFor(catalog.byKey('ut2004'), 'ONSOnslaughtGame'), 'Onslaught');
    expect(templates.modNameFor(catalog.byKey('ut2004'), 'Freon'), 'Freon');
    expect(templates.modNameFor(catalog.byKey('quake3'), 'cpma'), 'Challenge Pro Mode Arena');
    expect(templates.modNameFor(catalog.byKey('quake3'), 'osp'), 'Orange Smoothie Productions');
    expect(templates.modNameFor(catalog.byKey('battlefield2'), 'pr'), 'Project Reality');
    expect(templates.modNameFor(catalog.byKey('wolfenstein_et'), 'etpro'), 'ET Pro');
    expect(templates.modNameFor(catalog.byKey('callofduty4'), 'mods/promod'), 'ProMod');
    expect(templates.modNameFor(catalog.byKey('halflife2dm'), 'cstrike'), 'Counter-Strike: Source');
    expect(templates.modNameFor(catalog.byKey('ut2004'), 'UnknownCustomMode'), 'UnknownCustomMode');
  });

  test('GameFinder resolves non-exe proof to exe, Uninstall InstallLocation, and Quake mod folders', () {
    final fs = MemLibFs()
      ..writeAtomic(r'C:\Steam\steam.exe', Uint8List(4))
      ..writeAtomic(r'C:\Steam\SteamApps\half-life.gcf', Uint8List(4))
      ..writeAtomic(r'C:\Games\ioq3\ioquake3.x86.exe', Uint8List(4))
      ..writeAtomic(r'C:\Games\Q3\Quake3.exe', Uint8List(4))
      ..writeAtomic(r'C:\Games\Q3\baseq3\pak0.pk3', Uint8List(4))
      ..writeAtomic(r'C:\Games\Q3\cpma\z-cpma-pak153.pk3', Uint8List(4))
      ..writeAtomic(r'C:\Games\Q3\osp\zz-osp-pak3.pk3', Uint8List(4))
      ..writeAtomic(r'C:\Games\Q3\empty\readme.txt', Uint8List(4))
      ..writeAtomic(r'C:\Games\QW\ezquake.exe', Uint8List(4))
      ..writeAtomic(r'C:\Games\QW\id1\pak0.pak', Uint8List(4))
      ..writeAtomic(r'C:\Games\QW\ezquake\ezquake.pk3', Uint8List(4))
      ..writeAtomic(r'C:\Games\QW\qw\ktx.pk3', Uint8List(4))
      ..writeAtomic(r'C:\Games\QW\fortress\pak0.pak', Uint8List(4));

    final reg = MapRegistry({
      r'HKEY_LOCAL_MACHINE\Software\Valve\Steam|InstallPath': r'C:\Steam',
      r'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\ioquake3_is1|InstallLocation': r'C:\Games\ioq3',
      r'HKEY_LOCAL_MACHINE\SOFTWARE\Id\Quake III Arena|INSTALLPATH': r'C:\Games\Q3',
    });

    expect(
      readRegistryPath(reg, r'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\ioquake3_is1'),
      r'C:\Games\ioq3',
    );

    final finder = GameFinder(catalog, fs, registry: reg);
    final found = finder.findAll();
    // Proof file half-life.gcf must yield steam.exe, never the .gcf file.
    expect(found.any((f) => f.exe.toLowerCase().endsWith('.gcf')), isFalse);
    expect(found.any((f) => f.exe == r'C:\Games\Q3\Quake3.exe'), isTrue);

    final q3 = catalog.byKey('quake3')!;
    expect(finder.quakeModFolders(r'C:\Games\Q3\Quake3.exe', q3), equals(['cpma', 'osp']));
    expect(
      finder.quakeEntries(r'C:\Games\Q3\Quake3.exe', q3),
      equals([
        ('Quake 3 Arena', ''),
        ('Challenge ProMode Arena', '+set fs_game cpma'),
        ('OSP Tourney DM/CA/CTF', '+set fs_game osp'),
      ]),
    );
    expect(finder.addQuestion(q3, r'C:\Games\Q3\Quake3.exe'), contains('Mods too: cpma, osp'));

    final qw = catalog.byKey('quakeworld')!;
    expect(finder.quakeModFolders(r'C:\Games\QW\ezquake.exe', qw), equals(['fortress']));
  });

  test('Quake 3 family extracts mod folder from fs_game, gamename, and game in parse and live', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final queries = Queries(QueryEnv(catalog: catalog, net: net, clock: clock));
    final q3Fam = queries.families.byName('q3')!;
    const ep = Endpoint('203.0.113.20', 27960);

    Uint8List pkt(String body) => Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode(body)]);

    ServerRecord parseStatus(String gameKey, String kv) =>
        q3Fam.parse(catalog.byKey(gameKey)!, pkt('statusResponse\n$kv\n'), ep, 15)!;
    ServerRecord parseInfo(String gameKey, String kv) =>
        q3Fam.parse(catalog.byKey(gameKey)!, pkt('infoResponse\n$kv'), ep, 15)!;

    // statusResponse: gamename when fs_game is absent
    for (final mod in const ['cpma', 'osp', 'excessiveplus', 'baseq3']) {
      final r = parseStatus('quake3', '\\sv_hostname\\Q3\\mapname\\q3dm6\\sv_maxclients\\16\\gamename\\$mod');
      expect(r.folder, mod, reason: 'statusResponse gamename=$mod');
    }

    // statusResponse: fs_game wins over gamename
    expect(
      parseStatus('quake3', r'\sv_hostname\Q3\mapname\q3dm6\sv_maxclients\16\fs_game\defrag\gamename\baseq3').folder,
      'defrag',
    );

    // statusResponse: Q3 colour codes stripped from gamename
    expect(
      parseStatus('rtcw', r'\sv_hostname\Wolf\mapname\mp_beach\sv_maxclients\16\gamename\^7rtcw^1Pub').folder,
      'rtcwPub',
    );

    // infoResponse: game field for Q3 and CoD MW3
    expect(
      parseInfo('quake3', r'\hostname\Q3 CPMA\mapname\cpm22\sv_maxclients\12\clients\4\game\cpma').folder,
      'cpma',
    );
    expect(
      parseInfo('callofduty_mw3', r'\hostname\MW3\mapname\mp_dome\sv_maxclients\18\clients\5\gamename\IW5\game\mods/_jugg_v5').folder,
      'mods/_jugg_v5',
    );

    // gamename skipped on CoD, Warfork, Warsow, Xonotic, Nexuiz
    expect(parseStatus('callofduty', r'\sv_hostname\CoD\mapname\mp_carentan\sv_maxclients\16\gamename\Call of Duty').folder, '');
    expect(parseInfo('callofduty_mw2', r'\hostname\MW2\mapname\mp_rust\sv_maxclients\18\clients\2\gamename\IW4').folder, '');
    expect(parseInfo('callofduty_bo', r'\hostname\BO\mapname\mp_nuked\sv_maxclients\18\clients\2\gamename\T5').folder, '');
    expect(parseInfo('callofduty_bo2', r'\hostname\BO2\mapname\mp_nuketown\sv_maxclients\18\clients\2\gamename\T6').folder, '');
    expect(parseStatus('warfork', r'\sv_hostname\WF\mapname\wfdm1\sv_maxclients\16\gamename\Warfork').folder, '');
    expect(parseStatus('warsow', r'\sv_hostname\WSW\mapname\wdm1\sv_maxclients\16\gamename\Warsow').folder, '');
    expect(parseStatus('xonotic', r'\sv_hostname\Xon\mapname\boil\sv_maxclients\16\gamename\Xonotic').folder, '');
    expect(parseStatus('nexuiz', r'\sv_hostname\Nex\mapname\aggressor\sv_maxclients\16\gamename\DarkPlaces-Quake').folder, '');

    // live(): statusResponse extracts gamename into folder
    final liveClock = FakeClock();
    final liveNet = FakeNetwork(liveClock);
    liveNet.udpServer('203.0.113.21', 27960).onPrefix(
      pkt('getstatus'),
      [pkt('statusResponse\n\\sv_hostname\\CPMA Live\\mapname\\cpm3a\\sv_maxclients\\16\\gamename\\cpma\\protocol\\68\n')],
    );
    final liveQueries = Queries(QueryEnv(catalog: catalog, net: liveNet, clock: liveClock));
    final live = await liveClock.run(() => liveQueries.live(catalog.byKey('quake3')!, '203.0.113.21', 27960));
    expect(live.info?.folder, 'cpma');
  });

  test('gameCell expands Quake 3 family mod folders and keeps base folders plain', () {
    String cell(String game, String folder) =>
        gameCell(ServerRow(name: 'srv', game: game, players: '4 / 16', folder: folder), catalog);

    expect(cell('Quake 3 Arena', 'cpma'), 'Quake 3 Arena - Challenge Pro Mode Arena');
    expect(cell('Quake 3 Arena', 'osp'), 'Quake 3 Arena - Orange Smoothie Productions');
    expect(cell('Quake 3 Arena', 'defrag'), 'Quake 3 Arena - DeFRAG');
    expect(cell('Quake 3 Arena', 'q3f'), 'Quake 3 Arena - Quake 3 Fortress');
    expect(cell('Quake 3 Arena', 'q3plus'), 'Quake 3 Arena - Q3Plus');
    expect(cell('Quake 3 Arena', 'ra3'), 'Quake 3 Arena - Rocket Arena 3');
    expect(cell('Quake 3 Arena', 'baseq3'), 'Quake 3 Arena');
    expect(cell('Quake 3 Arena', ''), 'Quake 3 Arena');
    expect(cell('Wolfenstein - Enemy Territory', 'etpro'), 'Wolfenstein - Enemy Territory - ET Pro');
    expect(cell('Wolfenstein - Enemy Territory', 'etmain'), 'Wolfenstein - Enemy Territory');
    expect(cell('Return to Castle Wolfenstein', 'rtcwPub'), 'Return to Castle Wolfenstein - rtcwPub');
    expect(cell('Return to Castle Wolfenstein', 'main'), 'Return to Castle Wolfenstein');
    expect(cell('Urban Terror', 'q3urt43'), 'Urban Terror');
    expect(cell('OpenArena', 'baseoa'), 'OpenArena');
  });

  test('hasModName, liblist version 1 stripping, and TFC version detection', () {
    expect(templates.hasModName('ricochet'), isTrue);
    expect(templates.hasModName('dmc'), isTrue);
    expect(templates.hasModName('gearbox'), isTrue);
    expect(templates.hasModName('tfc'), isTrue);
    expect(templates.hasModName('unknown_custom_mod'), isFalse);
    expect(templates.modDisplay('ricochet', proto: 48), 'Ricochet');

    final fs = MemLibFs()
      ..put(
        r'C:\Games\HL1110\ricochet\liblist.gam',
        utf8.encode('game "Ricochet"\nversion "1"\n'),
      )
      ..put(
        r'C:\Games\HL1110\dmc\liblist.gam',
        utf8.encode('game "Deathmatch Classic"\nversion "1"\n'),
      )
      ..put(
        r'C:\Games\HL1110\gearbox\liblist.gam',
        utf8.encode('game "Opposing Force"\nversion "v1"\n'),
      )
      ..put(
        r'C:\Games\HL1110\custommod\liblist.gam',
        utf8.encode('game "Custom Mod"\nversion "1"\n'),
      )
      ..put(
        r'C:\Games\HL1110\custommod2\liblist.gam',
        utf8.encode('game "Custom Mod"\nversion "2.1"\n'),
      )
      ..put(
        r'C:\Games\HL1110\tfc\liblist.gam',
        utf8.encode('game "Team Fortress"\nversion "1.5"\n'),
      )
      ..put(
        r'C:\Games\HL1016\tfc\liblist.gam',
        utf8.encode('game "Team Fortress"\nversion "1"\n'),
      )
      ..put(
        r'C:\Steam\Half-Life\tfc\liblist.gam',
        utf8.encode('game "Team Fortress"\nversion "1"\n'),
      )
      ..put(
        r'C:\Steam\Half-Life\ricochet\liblist.gam',
        utf8.encode('game "Ricochet"\nversion "1"\n'),
      );

    final finder = GameFinder(catalog, fs);
    final won = catalog.byKey('halflife_won')!;
    final steam = catalog.byKey('halflife_steam')!;

    // Bare placeholder version "1" / "v1" is omitted in liblist titles; real versions stay.
    expect(finder.readLiblistTitle(r'C:\Games\HL1110\ricochet\liblist.gam'), 'Ricochet');
    expect(finder.readLiblistTitle(r'C:\Games\HL1110\dmc\liblist.gam'), 'Deathmatch Classic');
    expect(finder.readLiblistTitle(r'C:\Games\HL1110\gearbox\liblist.gam'), 'Opposing Force');
    expect(finder.readLiblistTitle(r'C:\Games\HL1110\custommod\liblist.gam'), 'Custom Mod');
    expect(finder.readLiblistTitle(r'C:\Games\HL1110\custommod2\liblist.gam'), 'Custom Mod 2.1');

    // Ricochet never gets a " 1" suffix on WON or Steam.
    expect(finder.goldModTitle('ricochet', won, '1.1.1.0', hlDir: r'C:\Games\HL1110'), 'Ricochet (WON 1.1.1.0)');
    expect(finder.goldModTitle('ricochet', steam, '', hlDir: r'C:\Steam\Half-Life'), 'Ricochet (Steam)');
    expect(finder.goldModTitle('custommod', won, '1.1.1.0', hlDir: r'C:\Games\HL1110'), 'Custom Mod (WON 1.1.1.0)');

    // TFC picks up 1.5 from liblist.gam, 1.0 for WON HL 1.0.x.x with version "1", and stays plain without a real version.
    expect(finder.goldModTitle('tfc', won, '1.1.1.0', hlDir: r'C:\Games\HL1110'), 'Team Fortress Classic 1.5 (WON 1.1.1.0)');
    expect(finder.goldModTitle('tfc', won, '1.0.1.6', hlDir: r'C:\Games\HL1016'), 'Team Fortress Classic 1.0 (WON 1.0.1.6)');
    expect(finder.goldModTitle('tfc', steam, '', hlDir: r'C:\Steam\Half-Life'), 'Team Fortress Classic (Steam)');
    expect(finder.goldModTitle('tfc', won, '1.1.1.0'), 'Team Fortress Classic (WON 1.1.1.0)');
  });
}
