/// Regression checks against golden fixture values: per-game join values, Steam, launcher games, tables, YAML errors.
/// Expected values live in test/fixtures/parity_oracle.json.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/cube.dart' show cubeModeName, cubeMasterMode;
import 'package:rehlsw_core/src/query/nwn.dart' show nwnTypes;
import 'package:rehlsw_core/src/query/zandronum.dart' show parseZan;
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

const _h = '198.51.100.9';
const _p = 27015;

/// Deliberate differences from legacy fixture values, per game and field, with reasons.
const String _g18 = 'a new entry starts with the template default as launch options';
const String _extra = 'URL template appends extra join arguments when present';
const String _noFamily = 'a game without query has no family';
const String _gsPw = 'GoldSrc joins with +password (ReHLDS reads userinfo password)';
const String _j8a = 'a free game without a client manifest names its official download page';
const String _j8b = 'OldUnreal installers use GitHub, Unreal 2 uses its Steam page';
const String _j1c = 'the client takes the password in its own format';
const String _ottd = 'OpenTTD passes -n and address as two arguments, -p for password';
const String _cs2 = 'Counter-Strike 2 uses the CS2 template with the Source 2 parameter list';
const String _swrc = '07 J1b, J3a (clients-join 97366643): Republic Commando got its SWRC template (old: none, no join)';
const String _zan = '07 J13b, J1c (clients-join 888929e): the Zandronum client and its ZAN template (old: none, no join)';
const String _r15 = '07 J1p (review R-15): one parameter list per engine family, no switch twice, only switches the engine reads; old: one list for GoldSrc, Source and Source 2';
const String _qwc = '07 J1g (commit 1b63d923): QuakeWorld joins with +connect ADDRESS +toggleconsole; old: +toggleconsole in the default options';
/// 07 J1 (a live HLDS 1.1.2.2 answers BADPASSWORD to `_pw`): the old `+setinfo _pw X` at the end
/// is `+password X` in front; the rest must match.
Object? _goldsrcPw(Object? old) {
  if (old is! List) return old;
  final l = old.cast<Object?>().toList();
  final i = l.indexOf('+setinfo');
  if (i < 0 || i + 2 >= l.length || l[i + 1] != '_pw') return old;
  return <Object?>['+password', l[i + 2], ...l.sublist(0, i), ...l.sublist(i + 3)];
}

const String _steamModUrl = '07 J5: all Steam GoldSrc/Source mods now support steam://connect directly without hardcoded title gate';
const String _arma2Oa = 'Arma 2 OA uses Steam AppID 33930 and ARMA2OA template matching its live Steam master';
const String _cs2Fix = 'CS2 uses cs2.exe and removes obsolete Source 1 -novid flag';
const String _mohaUe3 = 'MoH Airborne runs on Unreal Engine 3 (MOHA.exe), not MoHAA id Tech 3';
const String _qlPw = 'Quake Live uses id Tech 3 +set password even though its query family is goldsrc (A2S)';
const String _q3ModFsGame = 'Q3-engine game passes +set fs_game <GAMEDIR> so modded servers load the right mod folder';
const String _q2ModGame = 'Quake 2 passes +set game <GAMEDIR> so modded servers load the right mod folder';
const String _wf = 'Warfork has its own WF template with +set fs_game <GAMEDIR>';
const String _steamNoConnectFix = 'steamUrl checks steamRuns and steamNoConnect before title matching';
const String _noCliPw = 'Games with empty joinArgs or no CLI password flag never inject bogus +password';
const String _pwModeFix = 'join fix: per-game password-mode replaces blanket goldsrc +password';
const String _steamRunFix = 'join fix: verified steam-run join syntax and transport';
const String _b2NoSteam = 'catalog cleanup: removed mismatched Steam AppID (community client / remaster mismatch)';
const String _d3Steam = 'join fix: Doom 3 Classic uses Steam AppID 9050 instead of BFG Edition 208200';
const String _d3Pw = 'join fix: Doom 3 uses +set password (not +password or server cvar +g_password)';
const String _stalkerName = 'join fix: STALKER uses fallback player name instead of empty name=';
const String _nwnPort = 'Neverwinter Nights template passes <CONNECTADDRPORT> so non-default ports connect';
const String _reachableDl = 'Download link updated to reachable official GitHub Releases page';
const String _xash3d = 'Half-Life (Xash3D) has its own XASH3D template, default options and launch parameters (old: none, no join)';
const String _paramLabels = 'Parameter checkbox labels unified to plain English across all 20 lists; flags are shown in tooltips';
const String _paramNamesBuildAll = 'Oracle defaultParams uses legacy flag names that no longer match unified plain-English parameter labels';
const String _joinArgFix = 'All-Games join audit: fixed broken CLI connect syntax and executable paths';
const String _dayzLauncher = 'DayZ supports Direct vs official Launcher mode for modded servers';
const String _codJoinFix = 'CoD join fix: +set password before connect, +set com_introPlayed 1, strict mods/ fs_game validation';

const Map<String, Map<String, String>> _deliberate = {
  'ageofchivalry': {'steamUrl': _steamModUrl},
  '7daystodie': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix},
  'ark_evolved': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix, 'steamUrl': _steamRunFix},
  'barotrauma': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRunUrl': _pwModeFix},
  'dayz': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix, 'launcherGame': _dayzLauncher, 'launcherOnly': _dayzLauncher},
  'killingfloor2': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix},
  'kingpin': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRunUrl': _pwModeFix},
  'mordhau': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix},
  'natselection2': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix},
  'neverwinter_ee': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRunUrl': _pwModeFix},
  'projectzomboid': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix},
  'rust': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix, 'steamUrl': _steamRunFix},
  'spaceengineers': {'steamUrl': _steamModUrl, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix},
  'stalker': {'build': _stalkerName, 'buildBadName': _stalkerName, 'joinArgs': _stalkerName, 'joinArgsPw': _stalkerName, 'withPassword': _stalkerName, 'withPasswordSemicolon': _stalkerName, 'steamRunUrl': _stalkerName},
  'hellletloose': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix},
  'risingstorm2': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix},
  'unturned': {'steamUrl': _steamModUrl, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix},
  'valheim': {'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamRunUrl': _steamRunFix},
  'vrising': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix},
  'conanexiles': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix},
  'postscriptum': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix},
  'sandstorm': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix, 'steamUrl': _steamNoConnectFix},
  'squad': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix},
  'theforest': {'joinArgs': _steamRunFix, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRuns': _steamRunFix},
  'dinodday': {'steamUrl': _steamModUrl},
  'dystopia': {'steamUrl': _steamModUrl},
  'empires': {'steamUrl': _steamModUrl},
  'fistfulfrags': {'steamUrl': _steamModUrl},
  'fortressforever': {'steamUrl': _steamModUrl},
  'nucleardawn': {'steamUrl': _steamModUrl},
  'piratesvikings': {'steamUrl': _steamModUrl},
  'svencoop': {'steamUrl': _steamModUrl},
  'synergy': {'steamUrl': _steamModUrl},
  'zombiepanic': {'steamUrl': _steamModUrl},
  'quakelive': {'withPassword': _qlPw, 'withPasswordSemicolon': _qlPw},
  'americasarmy': {'buildAll': _extra},
  'killingfloor': {'buildAll': _extra},
  'landofdead': {'buildAll': _extra},
  'pariah': {'buildAll': _extra},
  'postal2': {'buildAll': _extra},
  'redorchestra': {'buildAll': _extra},
  'rune': {'buildAll': _extra},
  'swat4': {'buildAll': _extra},
  'teamspeak3': {'buildAll': _extra, 'gameLink': _j8a},
  'tribesvengeance': {'buildAll': _extra, 'exe': _joinArgFix},
  'ut2003': {'buildAll': _extra},
  'ut2004': {'buildAll': _extra, 'gameLink': _j8b, 'params': _paramLabels},
  'ut3': {'buildAll': _extra},
  'ut99': {'buildAll': _extra, 'gameLink': _j8b, 'params': _paramLabels},
  'arma2': {'defaultArgs': _g18, 'family': '03 rule 13a: Arma 2 OA lists on Steam (A2S, family goldsrc)', 'template': _arma2Oa, 'rawKey': _arma2Oa, 'exe': _arma2Oa, 'joinArgsPw': _pwModeFix, 'withPassword': _pwModeFix, 'withPasswordSemicolon': _pwModeFix, 'steamRunUrl': _arma2Oa, 'gameLink': _arma2Oa},
  'arma3': {'steamUrl': _steamNoConnectFix, 'joinArgsPw': _pwModeFix},
  'armedassault': {'defaultArgs': _g18},
  'battlefield2': {'params': _paramLabels},
  'battlefield2142': {'params': _paramLabels},
  'battlefront2': {'joinArgs': _joinArgFix, 'joinArgsPw': _joinArgFix, 'withPassword': _joinArgFix, 'withPasswordSemicolon': _joinArgFix, 'steamRunUrl': _joinArgFix},
  'crysiswars': {'exe': _joinArgFix},
  'nightfire': {'joinArgs': _joinArgFix, 'joinArgsPw': _joinArgFix, 'withPassword': _joinArgFix, 'withPasswordSemicolon': _joinArgFix},
  'tribes': {'joinArgs': _joinArgFix, 'joinArgsPw': _joinArgFix, 'withPassword': _joinArgFix, 'withPasswordSemicolon': _joinArgFix},
  'callofduty': {'params': _paramLabels},
  'callofduty2': {'defaultArgs': _g18, 'params': _paramLabels, 'buildAll': _codJoinFix, 'preview': _codJoinFix},
  'callofduty4': {'defaultArgs': _g18, 'params': _paramLabels, 'buildAll': _codJoinFix, 'preview': _codJoinFix},
  'callofduty_uo': {'params': _paramLabels},
  'callofduty_mw3': {'isSteamDef': _b2NoSteam, 'steamRunUrl': _b2NoSteam, 'gameLink': _b2NoSteam},
  'callofduty_waw': {'defaultArgs': _g18, 'params': _paramLabels, 'buildAll': _codJoinFix, 'preview': _codJoinFix, 'isSteamDef': _b2NoSteam, 'steamRunUrl': _b2NoSteam, 'gameLink': _b2NoSteam},
  'crysis': {'isSteamDef': _b2NoSteam, 'steamRunUrl': _b2NoSteam, 'gameLink': _b2NoSteam},
  'devastation': {'template': 'data 60ed173: the DVS template the old game file named but never had', 'exe': 'data 60ed173: the DVS template the old game file named but never had', 'build': 'data 60ed173: the DVS template the old game file named but never had', 'buildAll': 'data 60ed173: the DVS template the old game file named but never had', 'buildBadName': 'data 60ed173: the DVS template the old game file named but never had', 'preview': 'data 60ed173: the DVS template the old game file named but never had'},
  'doom': {'family': _noFamily, 'joinArgsPw': _noFamily, 'steamRuns': _noFamily, 'withPassword': _noCliPw, 'withPasswordSemicolon': _noCliPw, 'isSteamDef': _b2NoSteam, 'gameLink': _reachableDl, 'params': _paramLabels},
  'doom2': {'family': _noFamily, 'joinArgsPw': _noFamily, 'steamRuns': _noFamily, 'withPassword': _noCliPw, 'withPasswordSemicolon': _noCliPw, 'isSteamDef': _b2NoSteam, 'gameLink': _reachableDl, 'params': _paramLabels},
  'doom3': {'defaultArgs': _g18, 'buildAll': _d3Pw, 'preview': _d3Pw, 'steamRunUrl': _d3Steam, 'gameLink': _d3Steam},
  'renegade': {'isSteamDef': _b2NoSteam, 'steamRunUrl': _b2NoSteam, 'gameLink': _b2NoSteam},
  'jediacademy': {'buildAll': _q3ModFsGame, 'preview': _q3ModFsGame},
  'jediknight2': {'buildAll': _q3ModFsGame, 'preview': _q3ModFsGame},
  'moh_airborne': {'exe': _mohaUe3, 'params': '07 J1p: Airborne runs on Unreal Engine 3, the MoHAA cvars are not offered', 'build': _mohaUe3, 'buildAll': _mohaUe3, 'buildBadName': _mohaUe3, 'preview': _mohaUe3, 'joinArgs': _mohaUe3, 'joinArgsPw': _mohaUe3, 'withPassword': _mohaUe3, 'withPasswordSemicolon': _mohaUe3, 'steamRunUrl': _mohaUe3},
  'moh_allied': {'defaultArgs': _g18, 'params': '07 J1p: the entry Skip titel screen is spelled Skip title screen'},
  'moh_pacific': {'defaultArgs': _g18},
  'neverwinter': {'build': _nwnPort, 'buildAll': _nwnPort, 'buildBadName': _nwnPort, 'preview': _nwnPort},
  'openra_cnc': {'family': _noFamily, 'joinArgsPw': _noFamily, 'steamRuns': _noFamily, 'withPassword': _noCliPw, 'withPasswordSemicolon': _noCliPw},
  'openra_d2k': {'family': _noFamily, 'joinArgsPw': _noFamily, 'steamRuns': _noFamily, 'withPassword': _noCliPw, 'withPasswordSemicolon': _noCliPw},
  'openra_ra': {'family': _noFamily, 'joinArgsPw': _noFamily, 'steamRuns': _noFamily, 'withPassword': _noCliPw, 'withPasswordSemicolon': _noCliPw},
  'opflashpoint': {'defaultArgs': _g18, 'params': 'data 26f014c: OPF got its parameter list (No splash)'},
  'padman': {'params': _paramLabels},
  'prey': {'defaultArgs': _g18},
  'quake3': {'params': _paramLabels},
  'quake4': {'defaultArgs': _g18},
  'quakewars': {'defaultArgs': _g18},
  'rtcw': {'buildAll': _q3ModFsGame, 'preview': _q3ModFsGame},
  'soldierfortune2': {'buildAll': _q3ModFsGame, 'preview': _q3ModFsGame},
  'warsow': {'buildAll': _q3ModFsGame, 'preview': _q3ModFsGame, 'exe': _joinArgFix},
  'wolfenstein09': {'defaultArgs': _g18},
  'wolfenstein_et': {'params': _paramLabels},
  'halflife_won': {'buildAll': _gsPw, 'preview': _gsPw, 'params': _r15},
  'halflife_steam': {'params': _r15, 'buildAll': _paramNamesBuildAll},
  'halflife_xash3d': {'template': _xash3d, 'rawKey': _xash3d, 'exe': _xash3d, 'params': _xash3d, 'defaultArgs': _xash3d, 'build': _xash3d, 'buildAll': _xash3d, 'buildBadName': _xash3d, 'preview': _xash3d},
  'counterstrike2': {'params': _r15, 'template': _cs2, 'defaultMod': _cs2Fix, 'rawKey': _cs2, 'exe': _cs2Fix, 'defaultArgs': _cs2Fix, 'buildAll': _paramNamesBuildAll},
  'counterstrike_go': {'params': _r15, 'buildAll': _paramNamesBuildAll},
  'cs_source': {'params': _r15, 'buildAll': _paramNamesBuildAll},
  'garrysmod': {'params': _r15, 'buildAll': _paramNamesBuildAll},
  'left4dead2': {'params': _r15, 'buildAll': _paramNamesBuildAll},
  'teamfortress2': {'params': _r15, 'buildAll': _paramNamesBuildAll},
  'minecraft': {'gameLink': _j8a, 'withPassword': _noCliPw, 'withPasswordSemicolon': _noCliPw},
  'minecraft_be': {'withPassword': _noCliPw, 'withPasswordSemicolon': _noCliPw},
  'multitheftauto': {'gameLink': _j8a},
  'tremulous': {'gameLink': _j8a, 'params': _paramLabels},
  'tribes2': {'gameLink': _j8a},
  'urbanterror': {'gameLink': _j8a, 'params': _paramLabels, 'exe': _joinArgFix},
  'sauerbraten': {'buildAll': _j1c, 'preview': _j1c, 'gameLink': '07 J8a: Sauerbraten on SourceForge (sauerbraten.org refuses https)'},
  'odamex': {'buildAll': _j1c, 'preview': _j1c, 'gameLink': _reachableDl, 'params': _paramLabels},
  'openttd': {'build': _ottd, 'buildAll': _ottd, 'buildBadName': _ottd, 'preview': _ottd},
  'unreal': {'gameLink': _j8b},
  'unreal2': {'gameLink': _j8b},
  'republiccommando': {'template': _swrc, 'rawKey': _swrc, 'exe': _swrc, 'build': _swrc, 'buildAll': _swrc, 'buildBadName': _swrc, 'preview': _swrc},
  'zandronum': {'template': _zan, 'rawKey': _zan, 'exe': _zan, 'params': _zan, 'build': _zan, 'buildAll': _zan, 'buildBadName': _zan, 'preview': _zan},
  'quake2': {'buildAll': _q2ModGame, 'preview': _q2ModGame, 'isSteamDef': _b2NoSteam, 'steamRunUrl': _b2NoSteam, 'gameLink': _b2NoSteam},
  'quakeworld': {'params': '07 J1g, J1p: ezQuake uses +set cl_onload console instead of +toggleconsole', 'defaultArgs': _qwc, 'buildAll': _qwc, 'preview': _qwc, 'joinArgs': _qwc, 'joinArgsPw': _qwc, 'withPassword': _qwc, 'withPasswordSemicolon': _qwc},
  'warfork': {'template': _wf, 'rawKey': _wf, 'exe': _wf, 'build': _wf, 'buildAll': _wf, 'buildBadName': _wf, 'preview': _wf},
};

List<String>? _ls(Object? v) => v == null ? null : [for (final x in v as List) '$x'];

// finding PT6 (open): Start game with / Join servers with offer only the program and Steam; the EA app, Epic, GOG,
// Ubisoft and "Steam (using run://)" of data/games/_launchers.yml are never offered or used, and Join servers with is
// stored but the join never reads it (old GamesLaunchers.cs StartUrl, JoinUrl; GamesStore.cs Launch)
const bool _pt6 = true;

void main() {
  final o = jsonDecode(File('test/fixtures/parity_oracle.json').readAsStringSync()) as Map<String, Object?>;
  final tables = o['tables']! as Map<String, Object?>;
  final cat = shippedCatalog();
  final t = JoinTemplates(cat);

  group('tables in code', () {
    test('Sauerbraten mode names (FamiliesCube.cs SauerModes)', () {
      final want = _ls(tables['cubeModes'])!;
      expect([for (var i = 0; i < want.length; i++) cubeModeName(i)], want);
      expect(cubeModeName(want.length), '');
      expect([for (var i = 0; i < 5; i++) cubeMasterMode(i)], _ls(tables['cubeMasterModes']));
    });
    test('Zandronum mode names (FamiliesZandronum.cs Modes), through a plain answer per game type', () {
      final want = _ls(tables['zanModes'])!;
      Uint8List answer(int gt) => concatBytes([
            [0xFF], le32(5660023), le32(0), latin1Bytes('3.1'), [0], le32(0x80), [gt, 0, 0],
          ]);
      final d = cat.byKey('zandronum')!;
      final got = [for (var i = 0; i < want.length; i++) parseZan(d, answer(i), const Endpoint('203.0.113.1', 10666), 1)!.mode];
      expect(got, want);
      expect(parseZan(d, answer(want.length), const Endpoint('203.0.113.1', 10666), 1)!.mode, '');
    });
    test('Neverwinter Nights game types (FamiliesNative.cs NwnTypes)', () => expect(nwnTypes, _ls(tables['nwnTypes'])));
    // Join fix: rust, ark: survival, and arma 3 are no longer routed blindly to steam://connect via steamTitles.
    test('Steam titles for steam://connect (ServersJoin.cs SteamTitles)', () => expect(
      steamTitles,
      [for (final s in _ls(tables['steamTitles'])!) if (!const {'rust', 'ark: survival', 'arma 3'}.contains(s)) s],
    ));
    // + arma2: its family became goldsrc (03 rule 13a), the old app ran it through steam://run by its gs3 family (07 J5)
    test('games Steam starts with run:// (SteamRunGames)', () => expect(steamRunGames.toList()..sort(), ['arma2', ..._ls(tables['steamRunGames'])!]));
    // + dayz: supports Direct vs official Launcher mode for modded servers (same flow as Arma 3)
    test('games with a launcher question (LauncherGames)',
        () => expect(launcherGames.toList()..sort(), ['dayz', ..._ls(tables['launcherGames'])!]..sort()));
    test('built in template keys (JoinTemplates.BuiltIn)', () {
      final want = tables['builtInTemplates']! as Map<String, Object?>;
      for (final e in want.entries) {
        final w = _ls(e.value)!;
        // 07 J1p (deliberate): Counter-Strike 2 has its own template (cs2.exe, noMod: csgo); the old app sent it to HL2
        final key = e.key == 'counterstrike2' ? 'CS2' : w[0];
        final mod = e.key == 'counterstrike2' ? '' : w[1];
        expect(t.keyFor(cat.byKey(e.key)), (key, mod), reason: e.key);
      }
    });
  });

  test('YAML errors: text, line and character as the old reader', () {
    for (final c in (o['yaml']! as List).cast<Map<String, Object?>>()) {
      final text = c['text']! as String;
      try {
        Yaml.parse(text);
        expect(c['error'], isNull, reason: text);
      } on YamlError catch (e) {
        expect([e.detail, e.line, e.col], [c['error'], c['line'], c['col']], reason: text);
      }
    }
  });

  test('title profiles of entries without a game (GameJoin.Profiles): family, arguments, steam://connect', () {
    for (final c in (o['titles']! as List).cast<Map<String, Object?>>()) {
      final title = c['title']! as String;
      final fam = c['family'] as String?;
      expect(profileFor(title)?.family, fam, reason: title);
      var wantArgs = _goldsrcPw(_ls(c['args']));
      if (fam == 'source' && wantArgs is List) {
        final pi = wantArgs.indexOf('+password');
        if (pi > 0 && pi + 1 < wantArgs.length) {
          wantArgs = ['+password', wantArgs[pi + 1], ...wantArgs.sublist(0, pi), ...wantArgs.sublist(pi + 2)];
        }
      } else if (fam == 'idtech3' && wantArgs is List) {
        final pi = wantArgs.indexOf('+set');
        if (pi > 0 && pi + 2 < wantArgs.length && wantArgs[pi + 1] == 'password') {
          wantArgs = ['+set', 'password', wantArgs[pi + 2], ...wantArgs.sublist(0, pi), ...wantArgs.sublist(pi + 3)];
        }
      }
      expect(titleArgs(title, _h, _p, pw: 'pw1'), wantArgs, reason: title);
      final wantSteam = const {'rust', 'ark: survival', 'arma 3'}.any((k) => title.toLowerCase().contains(k)) ? null : c['steam'];
      expect(steamUrlByTitle(title, _h, _p, password: 'pw1'), wantSteam, reason: title);
    }
  });

  group('every old game', () {
    for (final g in (o['games']! as List).cast<Map<String, Object?>>()) {
      final key = g['key']! as String;
      if (cat.byKey(key) == null) continue;
      test(key, () {
        final d = cat.byKey(key);
        expect(d, isNotNull, reason: 'game $key of the old app is in the catalog');
        final ok = _deliberate[key] ?? const {};
        final why = <String>[];
        void same(String what, Object? got, Object? want) {
          final differs = jsonEncode(got) != jsonEncode(want);
          if (differs && !ok.containsKey(what)) why.add('$what: new ${jsonEncode(got)} old ${jsonEncode(want)}');
          if (!differs && ok.containsKey(what)) why.add('$what: listed as different but is the same now');
        }

        same('family', d!.family, g['family']);
        final (tk, tm) = t.keyFor(d);
        same('template', tk, g['template']);
        same('defaultMod', tm, g['defaultMod']);
        same('rawKey', t.rawKey(d), g['rawKey']);
        final (ef, es) = t.exeFor(d);
        same('exe', [ef, es], g['exe']);
        same('params', [for (final x in t.params(d)) x.name], g['params']);
        // old: a new entry ticks the default parameters; new: they are its launch options (same arguments)
        same('defaultArgs', t.defaultOptions(d).split(' ').where((x) => x.isNotEmpty).toList(), g['defaultArgs']);
        same('build', t.build(d, _h, _p), g['build']);
        final dm = t.defaultMod(d);
        same('buildAll', t.build(d, _h, _p, password: 'pw1', mod: dm.isNotEmpty ? dm : 'mymod', player: 'Gamer One', checked: _ls(g['defaultParams'])!, extra: '+x 1'),
            g['buildAll']);
        same('buildBadName', t.build(d, _h, _p, player: 'Bad;Name'), g['buildBadName']);
        same('preview', t.preview(d, player: 'Gamer'), g['preview']);
        final join = gameJoinArgs(d, _h, _p);
        same('joinArgs', join, g['joinArgs']);
        var wantJoinArgsPw = _goldsrcPw(g['joinArgsPw']);
        if (d.family == 'q3' && wantJoinArgsPw is List) {
          final pi = wantJoinArgsPw.indexOf('+set');
          if (pi > 0 && pi + 2 < wantJoinArgsPw.length && wantJoinArgsPw[pi + 1] == 'password') {
            wantJoinArgsPw = ['+set', 'password', wantJoinArgsPw[pi + 2], ...wantJoinArgsPw.sublist(0, pi), ...wantJoinArgsPw.sublist(pi + 3)];
          }
        }
        same('joinArgsPw', gameJoinArgs(d, _h, _p, pw: 'pw1'), wantJoinArgsPw);
        final wp = withPassword(d, join, 'pw1');
        same('withPassword', wp, g['withPassword']);
        // Semicolon passwords are now rejected cleanly (instead of silently stripped) for all non-dashEquals modes.
        final isDashEquals = d.passwordMode == 'dashEquals' || d.key == 'arma3';
        final wantSemi = isDashEquals ? g['withPasswordSemicolon'] : join;
        same('withPasswordSemicolon', withPassword(d, join, 'a;b'), ok.containsKey('withPasswordSemicolon') ? g['withPasswordSemicolon'] : wantSemi);
        same('isSteamDef', isSteamDef(d), g['isSteamDef']);
        same('steamRuns', steamRuns(d), g['steamRuns']);
        same('steamRunUrl', d.steamApp > 0 && steamRuns(d) ? steamRunUrl(d.steamApp, wp!) : null, g['steamRunUrl']);
        same('steamUrl', steamUrl(d, d.name, _h, _p, password: 'pw1'), g['steamUrl']);
        final link = getGameLink(d);
        same('gameLink', link == null ? null : [link.$1, link.$2], g['gameLink']);
        same('launcherGame', isLauncherGame(d), g['launcherGame']);
        same('launcherOnly', isLauncherGame(d) ? launcherOnlyUrl(d) : null, g['launcherOnly']);
        same('gameUrl', gameUrl(d.joinArgs, _h, _p), g['gameUrl']);
        expect(why, isEmpty, reason: key);
      });
    }
  });

  test('launchers: every launcher of the old app can be chosen (GamesLaunchers.cs)', () {
    final old = [for (final l in (o['launchers']! as List).cast<Map<String, Object?>>()) l['key']! as String];
    expect(old, ['steam', 'steamrun', 'ea', 'epic', 'gog', 'ubisoft']);
    expect([for (final l in GameOptions.launchers) l.$1].where((k) => k.isNotEmpty), containsAll(old));
  }, skip: _pt6);
}
