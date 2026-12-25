// 08 G18a (old app GamesQuakeMods.cs): a Quake engine mod entry is titled by the old app's mod table, else the join template's, else the folder.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

const old = <String, Map<String, String>>{
  'quakeworld': {'ktx': 'KTX', 'qw': 'QuakeWorld', 'fortress': 'Team Fortress', 'ctf': 'Threewave CTF', 'arena': 'Rocket Arena', 'clanarena': 'Clan Arena', 'kombat': 'Kombat Teams', 'frogbot': 'Frogbot', 'qwdm': 'QW Deathmatch', 'hipnotic': 'Scourge of Armagon', 'rogue': 'Dissolution of Eternity', 'dopa': 'Dimension of the Past', 'mg1': 'Dimension of the Machine', 'ad': 'Arcane Dimensions', 'coop': 'Coop', 'qrack': 'Qrack', 'ra': 'Rocket Arena', 'tf': 'Team Fortress', 'mvdsv': 'MVDSV'},
  'quake2': {'ctf': 'Quake II CTF', 'xatrix': 'The Reckoning', 'rogue': 'Ground Zero', 'action': 'Action Quake 2', 'lithium': 'Lithium II', 'opentdm': 'OpenTDM', 'q2dm': 'Q2 Deathmatch', 'rocketarena': 'Rocket Arena 2', 'arena': 'Rocket Arena 2', 'jailbreak': 'Jailbreak', 'l_fire': "Loki's Minions CTF", 'dday': 'Day of Defeat (Quake 2)', 'gloom': 'Gloom', 'weaponsfactory': 'Weapons Factory', '3zb2': '3rd-Zigock Bot II', 'eraser': 'Eraser Bot', 'zaero': 'Zaero', 'baseq2r': 'Quake II Rerelease'},
  'quake3': {'missionpack': 'Team Arena', 'osp': 'OSP Tourney DM/CA/CTF', 'cpma': 'Challenge ProMode Arena', 'defrag': 'DeFRaG', 'arena': 'Rocket Arena 3', 'ra3': 'Rocket Arena 3', 'ufreeze': 'Ultra Freeze Tag', 'freeze': 'Freeze Tag', 'excessive': 'Excessive Plus', 'threewave': 'Threewave CTF', 'q3ut4': 'Urban Terror 4', 'q3ut3': 'Urban Terror 3', 'westernq3': 'Western Quake 3', 'q3f2': 'Q3 Fortress', 'truecombat': 'True Combat', 'tremulous': 'Tremulous', 'instaunlagged': 'InstaUnlagged', 'unfreeze': 'Unfreeze', 'bfp': 'Bid For Power', 'smokinguns': "Smokin' Guns", 'q3tc045': 'True Combat 0.45', 'wfa': 'Weapons Factory Arena', 'generations': 'Generations Arena', 'noghost': 'NoGhost', 'battle': 'Battle Mod', 'edawn': 'Edawn', 'thefreeze': 'The Freeze', 'q3plus': 'Q3Plus', 'promode': 'Promode', 'baseoa': 'OpenArena'},
  'quake4': {'q4max': 'Q4Max', 'q4ctf': 'Quake 4 CTF', 'xbattle': 'X-Battle', 'arena': 'Rocket Arena (Quake 4)', 'q4ra': 'Rocket Arena (Quake 4)'},
};

void main() {
  test('every mod name of the old table titles its library entry (G18a)', () {
    old.forEach((g, m) => m.forEach((f, n) {
      expect(GameFinder.quakeModName(g, f), n, reason: '$g $f');
      expect(GameFinder.quakeModName(g, f.toUpperCase()), n, reason: 'case of $g $f');
    }));
    expect(GameFinder.quakeModName('quake3', 'mymod'), isNull);
    expect(GameFinder.quakeModName('ut2004', 'cpma'), isNull);
  });
}
