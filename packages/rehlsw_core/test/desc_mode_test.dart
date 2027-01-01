/// 02 rule 18a: the mode of an A2S answer from its description (the Steam browser shows it as Game).
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/desc_mode.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final c = shippedCatalog();
  ServerRecord rec(String game, String desc, {String folder = 'valve', String mode = ''}) => ServerRecord(
        name: 'x', game: game, players: 0, max: 32, map: 'crossfire', pingMs: 30, host: '198.51.100.1', port: 27015, //
        folder: folder, desc: desc, mode: mode);
  String hl(String desc, {String folder = 'valve'}) => descMode(c, c.byKey('halflife_steam')!, rec('Half-Life (Steam)', desc, folder: folder));

  test('a description beyond the game is the mode (Half-Life servers of the Steam browser)', () {
    expect(hl('BaseQ.fr | Team DM'), 'BaseQ.fr | Team DM');
    expect(hl('BaseQ.fr | Crossfire 24/7'), 'BaseQ.fr | Crossfire 24/7');
    expect(hl('Hosted by STRONG-HOST.DE'), 'Hosted by STRONG-HOST.DE');
    expect(hl('AG FFA', folder: 'ag'), 'AG FFA');
    expect(hl('Zombie Escape', folder: 'cstrike'), 'Zombie Escape');
    expect(hl('\u0001\u0001\u0001\u0001FRAGLIMIT.RU', folder: 'cstrike'), 'FRAGLIMIT.RU', reason: 'live 2026-12-03: notice markers before the text');
  });

  test('a description that only names the game, a mod or the folder is no mode', () {
    expect(hl('Half-Life'), '');
    expect(hl('half-life '), '', reason: 'case and blanks');
    expect(hl('Counter-Strike', folder: 'cstrike'), '');
    expect(hl('Day of Defeat', folder: 'dod'), '');
    expect(hl('valve'), '');
    expect(hl(''), '');
    final cs = c.byKey('counterstrike16')!;
    expect(descMode(c, cs, rec(cs.name, 'Counter-Strike', folder: 'cstrike')), '', reason: 'the start of the game name');
    final tf2 = c.byKey('teamfortress2')!;
    expect(descMode(c, tf2, rec(tf2.name, 'Team Fortress', folder: 'tf')), '');
  });

  test('Garry\'s Mod: the description is its game mode', () {
    final g = c.byKey('garrysmod')!;
    expect(descMode(c, g, rec(g.name, 'Trouble in Terrorist Town', folder: 'garrysmod')), 'Trouble in Terrorist Town');
    expect(descMode(c, g, rec(g.name, 'Sandbox', folder: 'garrysmod')), 'Sandbox');
  });

  test('a mode of a modeFrom rule stays; the description is cut at 64 characters', () {
    final d = c.byKey('halflife_steam')!;
    expect(descMode(c, d, rec(d.name, 'BaseQ.fr | Team DM', mode: 'Deathmatch')), 'Deathmatch');
    final long = 'x' * 70;
    expect(descMode(c, d, rec(d.name, long)), 'x' * 64);
    expect(descMode(c, d, rec(d.name, '${'a' * 63}\u{1F600}b')).runes.length, 64, reason: 'never inside a character');
  });

  test('generic guard drops description equal to server name', () {
    final d = c.byKey('halflife_steam')!;
    final same = const ServerRecord(
      name: 'My Cool Server',
      game: 'Half-Life (Steam)',
      players: 0,
      max: 16,
      map: 'crossfire',
      pingMs: 20,
      host: '198.51.100.1',
      port: 27015,
      folder: 'valve',
      desc: 'My Cool Server',
    );
    expect(descMode(c, d, same), '');
  });

  test('KF2, NMRiH, Space Engineers, L4D1, RS2V, Black Mesa, Dino D-Day mode extraction', () {
    expect(kf2ModeFromKeywords('b:0,m:0,d:2'), 'Survival');
    expect(kf2ModeFromKeywords('b:0,m:1'), 'Versus Survival');
    expect(kf2ModeFromKeywords('m:2,w:5'), 'Endless');
    expect(kf2ModeFromKeywords('m:3'), 'Weekly Outbreak');
    expect(kf2ModeFromKeywords('m:4'), 'Objective');
    expect(kf2ModeFromKeywords('b:0'), '');

    final kf2 = c.byKey('killingfloor2')!;
    expect(descMode(c, kf2, rec(kf2.name, 'Some Clan Ad', folder: 'killingfloor2')), '');

    expect(nmrihNormalizeMode('#NMRiH_Difficulty_Classic'), 'Classic');
    expect(nmrihNormalizeMode('#NMRiH_Difficulty_Nightmare'), 'Nightmare');
    expect(nmrihNormalizeMode('NMRiH: Objective'), 'Objective');
    expect(nmrihNormalizeMode('NMRIH: Survival'), 'Survival');
    expect(nmrihNormalizeMode('Visit discord.gg/spam'), '');
    final nmrih = c.byKey('nmrih')!;
    expect(descMode(c, nmrih, rec(nmrih.name, '#NMRiH_Difficulty_Realism', folder: 'nmrih')), 'Realism');
    expect(descMode(c, nmrih, rec(nmrih.name, 'Free VIP Shop', folder: 'nmrih')), '');

    expect(spaceEngineersModeFromKeywords('gamemodeS,mods:4'), 'Survival');
    expect(spaceEngineersModeFromKeywords('gamemodeC,mods:0'), 'Creative');
    expect(spaceEngineersModeFromKeywords('mods:2'), '');

    expect(l4d1ModeFromKeywords('versus,empty'), 'Versus');
    expect(l4d1ModeFromKeywords('survival'), 'Survival');
    expect(l4d1ModeFromKeywords('coop'), 'Co-op');
    expect(l4d1ModeFromRules('versus'), 'Versus');
    final l4d1 = c.byKey('left4dead')!;
    expect(descMode(c, l4d1, rec(l4d1.name, 'Clan Ad Spam', folder: 'left4dead')), '');

    expect(risingStorm2Mode('Territories'), 'Territories');
    expect(risingStorm2Mode('Supremacy'), 'Supremacy');
    expect(risingStorm2Mode('Random Clan Ad'), '');
    final rs2 = c.byKey('risingstorm2')!;
    expect(descMode(c, rs2, rec(rs2.name, 'Campaign', folder: 'rs2')), 'Campaign');
    expect(descMode(c, rs2, rec(rs2.name, '24/7 Discord Clan', folder: 'rs2')), '');

    expect(blackMesaMode('Team Deathmatch'), 'Team Deathmatch');
    expect(blackMesaMode('Deathmatch'), 'Deathmatch');
    expect(blackMesaMode('Clan Ad Server'), '');
    final bms = c.byKey('blackmesa')!;
    expect(descMode(c, bms, rec(bms.name, 'Co-op', folder: 'bms')), 'Co-op');
    expect(descMode(c, bms, rec(bms.name, 'My Ad', folder: 'bms')), '');

    final ddd = c.byKey('dinodday')!;
    expect(dinoDDayMode(ddd, 'dm', ''), isNotEmpty);
    expect(dinoDDayMode(ddd, '', 'tdm'), isNotEmpty);
    expect(dinoDDayMode(ddd, 'Clan Ad', ''), '');

    final l4d2 = c.byKey('left4dead2')!;
    expect(descMode(c, l4d2, rec(l4d2.name, 'AAA\u59dc\u4e1d\u513f\u6279\u53d1', folder: 'left4dead2')), '');
    expect(descMode(c, l4d2, rec(l4d2.name, '\u5343\u604b\uff0a\u4e07\u82b1', folder: 'left4dead2')), '');
    expect(descMode(c, l4d2, rec(l4d2.name, '\u751f\u5b58\u4e4b\u65c5 3', folder: 'left4dead2')), '');
    expect(descMode(c, l4d2, rec(l4d2.name, '\u751f\u5b58\u4e4b\u65c53', folder: 'left4dead2')), '');
    expect(descMode(c, l4d2, rec(l4d2.name, 'Random Custom Ad', folder: 'left4dead2')), '');
    expect(descMode(c, l4d2, rec(l4d2.name, 'Co-op', folder: 'left4dead2')), 'Coop');
    expect(descMode(c, l4d2, rec(l4d2.name, 'Versus', folder: 'left4dead2')), 'Versus');
    expect(descMode(c, l4d2, rec(l4d2.name, 'Realism Versus', folder: 'left4dead2')), 'Realism Versus');
    expect(
      descMode(
        c,
        l4d2,
        const ServerRecord(
          name: 'L4D2',
          game: 'Left 4 Dead 2',
          players: 4,
          max: 8,
          map: 'c1m1_hotel',
          pingMs: 25,
          host: '198.51.100.2',
          port: 27015,
          folder: 'left4dead2',
          desc: 'AAA\u59dc\u4e1d\u513f\u6279\u53d1',
          appId: 550,
          raw: {'keywords': 'secure,versus'},
        ),
      ),
      'Versus',
    );

    final hll = c.byKey('hellletloose')!;
    expect(descMode(c, hll, rec(hll.name, 'Custom Clan Promo', folder: 'hlldir')), '');
    expect(descMode(c, hll, rec(hll.name, 'Warfare', folder: 'hlldir')), 'Warfare');

    // Unturned derives PvP/PvE from keywords and rejects promotional desc/mode strings.
    final ut = c.byKey('unturned')!;
    expect(unturnedModeFromKeywords('PVE,CHn,NRM,2Pp,WSy,F2P,BEy'), 'PvE');
    expect(unturnedModeFromKeywords('PVP,CHy,EZY,2Pp,BEy'), 'PvP');
    expect(unturnedModeFromKeywords('PVP,PVE,BEy'), '');
    expect(unturnedModeFromKeywords('PVE_Custom,BEy'), '');
    expect(
      descMode(
        c,
        ut,
        const ServerRecord(
          name: 'Unturned Pub',
          game: 'Unturned',
          players: 10,
          max: 24,
          map: 'PEI',
          pingMs: 25,
          host: '198.51.100.3',
          port: 27015,
          folder: 'unturned',
          desc: 'Custom Slogan Promo Kits',
          appId: 304930,
          raw: {'keywords': 'PVP,CHy,NRM,2Pp,BEy'},
        ),
      ),
      'PvP',
    );
    expect(descMode(c, ut, rec(ut.name, 'Custom Slogan Promo Kits', folder: 'unturned')), '');
    expect(descMode(c, ut, rec(ut.name, 'Ignored', folder: 'unturned', mode: 'PVE')), 'PvE');
    expect(descMode(c, ut, rec(ut.name, 'Ignored', folder: 'unturned', mode: 'Promo Slogan')), '');

    final utFeed = decodeFeedRow(ut, {
      'a': '93.184.216.34:27015',
      'n': 'Unturned Feed',
      'm': 'Washington',
      'g': 'unturned',
      'i': 304930,
      'd': 'Custom Slogan',
      't': 'Custom Slogan',
      'k': 'PVE,CHn,NRM,2Pp,BEy',
    });
    expect(utFeed?.mode, 'PvE');
  });

  test('Insurgency g: keywords, NMRiH keywords, Synergy/Sven Co-op version desc suppression, bare IPv4 rejection', () {
    final ins = c.byKey('insurgency')!;
    expect(insurgencyModeFromKeywords('g:checkpoint,p:custom,battleye'), 'Checkpoint');
    expect(insurgencyModeFromKeywords('g:push,p:nwi/pvp_sustained,noff'), 'Push');
    expect(insurgencyModeFromKeywords('g:firefight'), 'Firefight');
    expect(insurgencyModeFromKeywords('g:vendetta'), 'Vendetta');
    expect(insurgencyModeFromKeywords('battleye,noff'), '');
    expect(
      descMode(
        c,
        ins,
        const ServerRecord(
          name: 'Ins 2014',
          game: 'Insurgency',
          players: 10,
          max: 32,
          map: 'sinjar',
          pingMs: 25,
          host: '198.51.100.10',
          port: 27015,
          folder: 'insurgency',
          desc: 'Insurgency',
          appId: 222880,
          raw: {'keywords': 'g:occupy,battleye,noff'},
        ),
      ),
      'Occupy',
    );

    final nmrih = c.byKey('nmrih')!;
    expect(nmrihModeFromKeywords('objective,classic,ff:off'), 'Objective');
    expect(nmrihModeFromKeywords('classic,survival,ff:on'), 'Survival');
    expect(nmrihModeFromKeywords('nightmare,ff:off'), 'Nightmare');
    expect(nmrihModeFromKeywords('ff:off,custom'), '');
    expect(
      descMode(
        c,
        nmrih,
        const ServerRecord(
          name: 'NMRiH Server',
          game: 'No More Room in Hell',
          players: 6,
          max: 8,
          map: 'nmo_broadway',
          pingMs: 30,
          host: '198.51.100.11',
          port: 27015,
          folder: 'nmrih',
          desc: 'No More Room in Hell',
          appId: 224260,
          raw: {'keywords': 'objective,classic,ff:off'},
        ),
      ),
      'Objective',
    );
    // Primary gamemode in keywords wins over difficulty-only description consistently across descMode and static feed.
    expect(
      descMode(
        c,
        nmrih,
        const ServerRecord(
          name: 'NMRiH Precedence',
          game: 'No More Room in Hell',
          players: 4,
          max: 8,
          map: 'nmo_broadway',
          pingMs: 30,
          host: '198.51.100.12',
          port: 27015,
          folder: 'nmrih',
          desc: '#NMRiH_Difficulty_Classic',
          appId: 224260,
          raw: {'keywords': 'objective,classic,ff:off'},
        ),
      ),
      'Objective',
    );
    expect(
      decodeFeedRow(nmrih, {
        'a': '93.184.216.34:27015',
        'n': 'NMRiH Precedence',
        'm': 'nmo_broadway',
        'g': 'nmrih',
        'i': 224260,
        'd': '#NMRiH_Difficulty_Classic',
        'k': 'objective,classic,ff:off',
      })?.mode,
      'Objective',
    );

    final syn = c.byKey('synergy')!;
    expect(descMode(c, syn, rec(syn.name, 'Synergy 26.12.2', folder: 'synergy')), '');
    expect(descMode(c, syn, rec(syn.name, 'Synergy', folder: 'synergy', mode: 'Synergy 26.12.1')), '');
    expect(descMode(c, syn, rec(syn.name, 'Half-Life 2 Coop', folder: 'synergy')), 'Half-Life 2 Coop');

    final sven = c.byKey('svencoop')!;
    expect(descMode(c, sven, rec(sven.name, 'Sven Co-op 5.26', folder: 'svencoop')), '');
    expect(descMode(c, sven, rec(sven.name, 'Sven Co-op', folder: 'svencoop', mode: 'Sven Co-op 5.26')), '');
    expect(descMode(c, sven, rec(sven.name, 'Survival Horror', folder: 'svencoop')), 'Survival Horror');

    expect(hl('95.173.174.194', folder: 'cstrike'), '');
    expect(sanitizeMode(c.byKey('halflife_steam'), '95.173.174.194'), '');
  });
}
