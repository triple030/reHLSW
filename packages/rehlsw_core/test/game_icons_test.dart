// Game pictures (05 L14e): a Source game keeps its own picture in its own folder, a game without a
// shipped picture shows its parent only, never another game's.
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final c = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  final icons = GameIcons(c);
  final dir = '${Directory.current.path}/../../assets/icons/games';
  bool exists(String n) => File('$dir/$n.png').existsSync();

  test('a Source game in its own folder shows its own picture; a foreign mod in it the mod picture', () {
    expect(icons.of('Counter-Strike: Source', 'cstrike'), 'css');
    expect(icons.of('Counter-Strike: Source', 'cspromod'), 'hl2_cspromod');
    expect(icons.of('Insurgency', 'insurgency'), 'insurgency');
    expect(icons.of('Day of Defeat: Source', 'dod'), 'dods');
    expect(icons.of('Zombie Panic! Source', 'zps'), 'zombiepanic');
    expect(icons.of('Age of Chivalry', 'ageofchivalry'), 'ageofchivalry');
    expect(icons.of('Synergy', 'synergy'), 'synergy');
    expect(icons.of('No More Room in Hell', 'nmrih'), 'nmrih');
    expect(icons.shown('No More Room in Hell', 'nmrih', exists), 'nmrih');
    expect(icons.of('Automobilista 2', 'AMS2'), 'automobilista2');
    expect(icons.shown('Automobilista 2', 'AMS2', exists), 'automobilista2');
    // Half-Life keeps its mods
    expect(icons.of('Half-Life (Steam)', 'tfc'), 'hl_tfc');
    expect(icons.of('Half-Life (WON)', 'dod'), 'hl_dod');
  });

  test('parent of a game without a picture: Doom carrier Doom, Steam app and others none', () {
    expect(icons.shown('Gore: Ultimate Soldier', '', exists), '');
    expect(icons.shown('Red Alert: A Path Beyond', '', exists), '');
    expect(icons.shown('Odamex', '', exists), 'doom');
    expect(icons.shown('Zandronum', '', exists), 'doom');
    expect(icons.parentOf('7 Days to Die', exists), '');
    expect(icons.shown('Nope', '', exists), '');
  });

  test('Call of Duty MW2, Black Ops, and Black Ops II resolve to their own shipped icons', () {
    for (final (game, icon) in [
      ('Call of Duty: Modern Warfare 2', 'callofduty_mw2'),
      ('Call of Duty: Black Ops', 'callofduty_bo'),
      ('Call of Duty: Black Ops II', 'callofduty_bo2'),
    ]) {
      expect(icons.of(game), icon);
      expect(icons.shown(game, '', exists), icon);
      expect(exists(icon), isTrue, reason: '$icon.png');
    }
  });

  test('renamed GoldSrc mod folders resolve to their proper mod icons', () {
    for (final game in const <String>['Half-Life (Steam)', 'Half-Life (WON)']) {
      expect(icons.of(game, 'dod_beta13b'), 'hl_dod');
      expect(icons.of(game, 'dod_beta13b_2'), 'hl_dod');
      expect(icons.of(game, 'dod_10'), 'hl_dod');
      expect(icons.of(game, 'cstrike_13'), 'hl_csbeta');
      expect(icons.of(game, 'cstrike_13_2'), 'hl_csbeta');
      expect(icons.of(game, 'cstrike_beta71'), 'hl_csbeta');
      expect(icons.of(game, 'cstrike_beta71_2'), 'hl_csbeta');
      expect(icons.of(game, 'cstrike_15'), 'hl_cs');
      expect(icons.of(game, 'cstrike_15_2'), 'hl_cs');
      expect(icons.of(game, 'svencoop_48'), 'svencoop');
      expect(icons.of(game, 'svencoop_40b'), 'svencoop');
      expect(icons.of(game, 'action_dc'), 'hl_ahl');
      expect(icons.of(game, 'action_dc_2'), 'hl_ahl');
      expect(icons.of(game, 'si_097bsp2'), 'hl_si');
      expect(icons.of(game, 'esf_openbeta_beta13openbeta'), 'hl_esf');
      expect(icons.of(game, 'dpb_gold'), 'hl_dpb');
    }
  });

  test('Quake 3 Arena mod folders resolve to their icons with version-tail stripping', () {
    const q3 = 'Quake 3 Arena';
    for (final (folder, icon) in const <(String, String)>[
      ('cpma', 'q3_cpma'),
      ('promode', 'q3_cpma'),
      ('defrag', 'q3_defrag'),
      ('defrag-5', 'q3_defrag'),
      ('excessiveplus', 'q3_excessiveplus'),
      ('excessive', 'q3_excessiveplus'),
      ('osp', 'q3_osp'),
      ('osp103a', 'q3_osp'),
      ('threewave', 'q3_threewave'),
      ('arena', 'q3_ra3'),
      ('ra3', 'q3_ra3'),
      ('missionpack', 'q3_teamarena'),
      ('q3f', 'q3_q3f'),
      ('q3f2', 'q3_q3f'),
      ('unfreeze', 'q3_unfreeze'),
      ('q3ut3', 'urt'),
      ('q3ut4', 'urt'),
      ('baseoa', 'openarena'),
      ('smokinguns', 'smokinguns'),
      ('tremulous', 'tremulous'),
      ('baseq3', 'quake3'),
      ('noghost', 'quake3'),
    ]) {
      expect(icons.of(q3, folder), icon, reason: 'folder=$folder');
      expect(icons.shown(q3, folder, exists), icon, reason: 'shown folder=$folder');
      expect(exists(icon), isTrue, reason: '$icon.png');
    }
  });
}
