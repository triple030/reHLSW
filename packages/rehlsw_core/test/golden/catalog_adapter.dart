/// Adapter of area 01-game-catalog.
library;

import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'runner.dart';

/// The shipped data folder files as a map (read once).
Map<String, String> shippedData() {
  final root = '${repoRoot().path}/data';
  final m = <String, String>{};
  for (final sub in ['games', 'redist']) {
    for (final f in Directory('$root/$sub').listSync().whereType<File>()) {
      m['$sub/${f.uri.pathSegments.last}'] = f.readAsStringSync();
    }
  }
  return m;
}

Catalog? _shipped;
Catalog shippedCatalog() => _shipped ??= Catalog.build(DirCatalogFiles('${repoRoot().path}/data'));

/// Looks up [key] in the shipped catalog, falling back to minimal synthetic defs for
/// protocol-test games removed from the shipped catalog (e.g. Minecraft, TS3, DayZ).
GameDef goldenDef(String key) =>
    shippedCatalog().byKey(key) ??
    switch (key) {
      'minecraft' => const GameDef(key: 'minecraft', name: 'Minecraft: Java Edition', family: 'mc'),
      'minecraft_be' => const GameDef(key: 'minecraft_be', name: 'Minecraft: Bedrock Edition', family: 'mcpe'),
      'teamspeak3' => const GameDef(key: 'teamspeak3', name: 'TeamSpeak 3', family: 'ts3'),
      'dayz' => const GameDef(key: 'dayz', name: 'DayZ', family: 'goldsrc', steamApp: 221100, onlineSource: 'valve:appid=221100', queryPorts: ['+1', '+3', '27016']),
      'rust' => const GameDef(key: 'rust', name: 'Rust', family: 'goldsrc', steamApp: 252490, onlineSource: 'valve:appid=252490'),
      'ark_evolved' => const GameDef(key: 'ark_evolved', name: 'ARK: Survival Evolved', family: 'goldsrc', steamApp: 346110, onlineSource: 'valve:appid=346110', folders: ['ark_survival_evolved']),
      _ => throw StateError('Unknown golden game key: $key'),
    };

Map<String, String> facts(Object? m) {
  final f = ciMap<String>();
  if (m is Map) m.forEach((k, v) => f['$k'] = '$v');
  return f;
}

Object? yTree(YNode n) => switch (n) {
      YMap m => [for (final i in m.items) [i.key, yTree(i.value)]],
      YList l => {'list': [for (final i in l.items) yTree(i)]},
      YScalar s => s.quoted ? {'quoted': s.value} : s.value,
    };

Map<String, Object?> pick(GameDef g) => {
      'Key': g.key, 'Name': g.name, 'Family': g.family, 'lanPorts': g.lanPorts, 'titles': g.titles,
      'join': g.joinArgs, 'source': g.onlineSource, 'folders': g.folders, 'minProto': g.minProto,
      'maxProto': g.maxProto, 'template': g.templateKey, 'Icon': g.icon, 'steam': g.steamApp,
      'Priority': g.priority, 'Probe': g.probe, 'queryPorts': g.queryPorts, 'Strict': g.strict,
      'Versions': g.versions, 'Builds': g.builds,
    };

List<Object?> probs(List<FileProblem> p) => [for (final x in p) {'line': x.line, 'col': x.col, 'detail': x.detail}];

Map<String, Object?> strip(Map<String, Object?> e) => {
      for (final kv in e.entries)
        if (!kv.key.startsWith('_')) kv.key: kv.value
    };

/// Keys of shipped games without a query block (fix of rule 5: no family).
Set<String> noQueryGames() {
  final out = <String>{};
  shippedData().forEach((name, text) {
    if (!name.startsWith('games/') || name.contains('/_') || name.endsWith('index.yml')) return;
    final root = Yaml.parse(text, name);
    if (root is! YMap) return;
    final games = root.get('games');
    if (games is! YMap) return;
    for (final g in games.items) {
      if (g.value is YMap && (g.value as YMap).get('query') == null) out.add(g.key);
    }
  });
  return out;
}

/// Games added after the oracle recording (key: family, source kind); their entries are checked by hand cases (savage: 02 rule 60a).
const Map<String, (String, String)> addedSinceOracle = {
  'savage': ('savage', '(none)'),
  'counterstrike16': ('goldsrc', 'valve'),
  'svencoop': ('goldsrc', 'valve'), // Sven Co-op 5, its own game (01 rule 41)
  // 03 rule 20e: games with a live master that the catalog lacked
  'alienarena': ('q2', 'q2m'),
  'netquake': ('nq', 'dp'),
  'q3rally': ('q3', 'dp'),
  'openarena': ('q3', 'dp'),
  'smokinguns': ('q3', 'dp'),
  'unvanquished': ('q3', 'dp'),
  // 03 rule 37b, 02 rules 61a to 61c: new query families
  'assaultcube': ('acube', 'cubem'),
  'redeclipse': ('recl', 'cubem'),
  'teeworlds': ('teeworlds', 'ddnet'),
  'haloce': ('gs1', 'gs2'), // 03 rule 27h
  // Classics and modern dedicated-server games added
  'callofduty_mw2': ('q3', 'dp'),
  'callofduty_bo': ('q3', 'plutonium'),
  'callofduty_bo2': ('q3', 'plutonium'),
  'battlefield3': ('frostbite', '(none)'),
  'battlefield4': ('frostbite', '(none)'),
  'battlefield_bc2': ('frostbite', '(none)'),
  'left4dead': ('goldsrc', 'valve'),
  'redorchestra2': ('goldsrc', 'valve'),
  'cs_cz': ('goldsrc', 'valve'),
  'dod_13': ('goldsrc', 'valve'),
  'tfc': ('goldsrc', 'valve'),
  'samp': ('samp', 'openmp'),
  'soldat': ('', '(none)'),
  'trackmania_eswc': ('trackmania', '(none)'),
  'trackmania_nf': ('trackmania', '(none)'),
  'trackmania_uf': ('trackmania', '(none)'),
  'flatout2': ('gs1', 'gs1'),
  'ravenshield': ('gs1', 'gs1'),
  'fivem': ('fivem', '(none)'),
  'redm': ('fivem', '(none)'),
  'wardogs': ('', 'wardogs'),
  'nmrih': ('goldsrc', 'valve'),
  'automobilista2': ('goldsrc', 'valve'),
  'openra_ca': ('', 'openra'),
  'openra_hv': ('', 'openra'),
  'ss14': ('', 'ss14'),
  'luanti': ('', 'luanti'),
  'openrct2': ('', 'openrct2'),
};

/// Games given a new list source after the oracle (03 rules 27a to 27f): (old kind, new first kind).
const Map<String, (String, String)> newSources = {
  'arma2': ('gsm', 'valve'),
  'avp2': ('gsm', 'avp2m'),
  'opflashpoint': ('gsm', 'pws'),
  'renegade': ('gs1', 'w3d'),
  // 03 rule 20c: games that had no list and have a live master
  'callofduty_uo': ('(none)', 'dp'),
  'nexuiz': ('(none)', 'dp'),
  'eliteforce': ('(none)', 'dp'),
  'soldierfortune2': ('(none)', 'dp'),
  'quake4': ('(none)', 'd3m'), // 03 rule 20e
  'crysis': ('(none)', 'crymp'), // 03 rule 27g
  'tribes2': ('(none)', 't2m'), // 03 rule 37a
  'halo': ('(none)', 'gs2'), // 03 rule 27h
};

/// Appid games given their game folder (03 rule 10c).
const Map<String, String> appFolders = {
  '7daystodie': '7DTD', 'ark_evolved': 'ark_survival_evolved', 'avorion': 'avorion', 'blackmesa': 'bms',
  'insurgency': 'insurgency', 'killingfloor2': 'kf2', 'projectzomboid': 'zomboid', 'quakelive': 'baseq3', 'risingstorm2': 'RS2',
  'sonsoftheforest': 'sotf', 'unturned': 'Unturned', 'valheim': 'valheim',
};

/// Games given a modes table after the oracle (02 rule 51a).
const Set<String> bfModes = {'battlefield1942', 'battlefield2', 'battlefield2142', 'bfvietnam'};

class CatalogAdapter extends AreaAdapter {
  @override
  String get area => '01-game-catalog';

  (List<FileProblem>, List<Map<String, Object?>>) check(String file, String text) {
    final c = shippedCatalog();
    final known = {for (final g in c.games) g.key.toLowerCase()};
    final entries = <Map<String, Object?>>[];
    final problems = <FileProblem>[];
    readGameText(file, text, entries, problems, FileReadState(), known);
    return (problems, entries);
  }

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    final nq = noQueryGames();
    switch (c.id) {
      case 'catalog-summary':
        // fix rule 5: games without a query block have no family
        final m = e! as Map<String, Object?>;
        final fam = m['families']! as Map<String, Object?>;
        final gold = (fam['goldsrc']! as List).where((k) => !nq.contains(k)).toList();
        fam['goldsrc'] = gold;
        fam[''] = [for (final k in m['keys']! as List) if (nq.contains(k)) k];
        m['families'] = {for (final k in (fam.keys.toList()..sort())) k: fam[k]};
      case 'q3-status-et':
        break;
      case 'keys-rename-table':
        // TeamSpeak 3 alias removed.
        (e! as Map<String, Object?>).remove('ts3');
      case 'check-unknown-field':
        // Join fixes added top-level `steam-exe` field for SP/MP split Steam games.
        final probsList = (e! as Map<String, Object?>)['problems']! as List;
        final first = probsList.first as Map<String, Object?>;
        first['detail'] = (first['detail']! as String).replaceFirst('steam, title', 'steam, steam-exe, title');
      case 'merge-source-append-same-kind':
        // Dead protocol 83 removed from wolfenstein_et.yml.
        final m = e! as Map<String, Object?>;
        for (final k in const ['before', 'after']) {
          final b = m[k]! as Map<String, Object?>;
          b['source'] = (b['source']! as String).replaceFirst(',etmaster.idsoftware.com/27950/83', '');
        }
      case 'merge-plus-fields' || 'merge-versions-plus':
        // Half-Life (Steam) uses valve:gamedir=valve;valve:appid=70 instead of valve:goldsrc.
        final hlSrc = shippedCatalog().byKey('halflife_steam')!.onlineSource;
        final m = e! as Map<String, Object?>;
        for (final k in const ['before', 'after']) {
          final b = m[k]! as Map<String, Object?>;
          if (b['source'] == 'valve:goldsrc') b['source'] = hlSrc;
        }
    }
    if (c.id == 'catalog-summary') {
      // games added after the oracle (checked by their own cases): in the shipped order
      final m = e! as Map<String, Object?>;
      final old = (m['keys']! as List).cast<String>().toSet();
      final keys = [for (final g in shippedCatalog().games) if (old.contains(g.key) || addedSinceOracle.containsKey(g.key)) g.key];
      m['keys'] = keys;
      m['count'] = keys.length;
      final fam = m['families']! as Map<String, Object?>;
      final order = {for (final (i, g) in shippedCatalog().games.indexed) g.key: i};
      final kept = order.keys.toSet();
      for (final fk in fam.keys.toList()) {
        final list = [for (final k in (fam[fk]! as List).cast<String>()) if (kept.contains(k)) k]
          ..sort((x, y) => (order[x] ?? 0).compareTo(order[y] ?? 0));
        if (list.isEmpty) {
          fam.remove(fk);
        } else {
          fam[fk] = list;
        }
      }
      for (final a in addedSinceOracle.entries) {
        if (!kept.contains(a.key)) continue;
        fam[a.value.$1] = [...(fam[a.value.$1] as List?) ?? const [], a.key]..sort((x, y) => (order[x] ?? 0).compareTo(order[y] ?? 0));
      }
      m['families'] = {for (final k in (fam.keys.toList()..sort())) k: fam[k]};
      final recomputedSrc = <String, int>{};
      for (final g in shippedCatalog().games) {
        final k = g.onlineSource.isEmpty ? '(none)' : g.onlineSource.split(';').first.split(':').first;
        recomputedSrc[k] = (recomputedSrc[k] ?? 0) + 1;
      }
      m['sourceKinds'] = {for (final k in (recomputedSrc.keys.toList()..sort())) k: recomputedSrc[k]};
    }
    if (c.id == 'catalog-summary') {
      // data fix (03 rules 27a to 27f): list sources of old games after GameSpy
      final m = e! as Map<String, Object?>;
      final fam = m['families']! as Map<String, Object?>;
      final order = [for (final g in shippedCatalog().games) g.key];
      fam['gs3'] = [for (final k in fam['gs3']! as List) if (k != 'arma2') k];
      fam['goldsrc'] = [...fam['goldsrc']! as List, 'arma2']..sort((a, b) => order.indexOf(a! as String).compareTo(order.indexOf(b! as String)));
    }
    if (c.id == 'master-lists') {
      // data fix (03 rules 27a, 27e): the PowerServer and W3D Hub lists; dead masters removed
      final m = e! as Map<String, Object?>;
      m['dpmaster'] = [for (final h in (m['dpmaster']! as List)) if (h != 'master.maverickservers.com') h];
      m['won2'] = [for (final h in (m['won2']! as List)) if (h != 'master2.won2.steamlessproject.nl') h];
      m['steam'] = [for (final h in (m['steam']! as List)) if (h != 'master1.cs16.net/27010') h];
      m['gamespy'] = [
        'master.333networks.com',
        'master.gonespy.com',
        'gsm.qtracker.com',
        'master.oldunreal.com',
        'master.errorist.eu',
        'ms4u.gs4u.net',
        'master.hypercoop.tk',
      ];
      m['gamespy-skip'] = ['ms4u.gs4u.net/unreal'];
      m['ut2k4'] = [
        'ut2004master.333networks.com',
        'ut2004master.gonespy.com',
        'ut2004master.errorist.eu',
        'master.frag-net.com',
        'ut2004master.noccer.de',
      ];
      m['powerserver'] = ['master.ofpisnotdead.com'];
      m['w3dhub'] = ['https://gsh.w3dhub.com/listings/getAll/v2?statusLevel=2'];
      m['gamespy2'] = ['hosthpc.com/28910']; // rule 27h
    }
    return e;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final id = c.id;
    final cat = shippedCatalog();
    final input = c.input;
    if (id == 'catalog-effective') {
      final exp = (jsonDecode(c.text('catalog.json')) as List)
          .where((g) => cat.byKey((g as Map)['Key']! as String) != null)
          .toList();
      final nq = noQueryGames();
      final et = jsonDecode(File('${c.dir.parent.path}/et-modes/case.json').readAsStringSync()) as Map;
      final etModes = (et['expected'] as Map)['modes'];
      for (final g in exp.cast<Map<String, Object?>>()) {
        if (nq.contains(g['Key'])) g['Family'] = ''; // fix rule 5
        if (g['Key'] == 'wolfenstein_et') g['Modes'] = etModes; // data fix rule 42 (et-modes)
        // data fix (02 rule 51a): the Battlefield modes tables
        if (bfModes.contains(g['Key'])) g['Modes'] = cat.byKey(g['Key']! as String)!.modes;
        // data fix (09 N54): Battlefield Vietnam on LAN port 23000 too, sure by its rule game_id
        // data fix (02 rule 35a): RtCW modes and the rules of iortcw servers
        if (g['Key'] == 'rtcw') {
          g['Modes'] = {'5': 'Objective', '6': 'Stopwatch', '7': 'Checkpoint', '8': 'Capture and Hold'};
          g['Match'] = [
            {'version': 'Wolf.*'},
            {'version': 'iortcw.*'},
            {'gamename': 'wolfmp'},
            {'com_gamename': 'wolfmp'}
          ];
        }
        // data fix (02 rule 35b): the Call of Duty modes table
        if (g['Key'] == 'callofduty') {
          g['Modes'] = {'dm': 'Deathmatch', 'tdm': 'Team Deathmatch', 'sd': 'Search and Destroy', 're': 'Retrieval', 'bel': 'Behind Enemy Lines'};
        }
        if (g['Key'] == 'callofduty2') {
          g['Modes'] = {'dm': 'Deathmatch', 'tdm': 'Team Deathmatch', 'sd': 'Search and Destroy', 'ctf': 'Capture the Flag', 'hq': 'Headquarters'};
        }
        // data fix (02 rule 80, live GameSpy 3 answers): rules of games that send no gamename
        if (const {'fear', 'battlefront', 'battlefront2', 'battlefield2', 'battlefield2142', 'painkiller', 'doom3', 'quake3', 'neverwinter', 'neverwinter_ee', 'neverwinter2'}.contains(g['Key'])) {
          final s = cat.byKey(g['Key']! as String)!.toJson();
          g['Match'] = s['Match'];
          g['Priority'] = s['Priority'];
        }
        // data fix (02 rule 35b, live CoD4X server): the Call of Duty 4 modes table and CoD4X protocol match
        if (g['Key'] == 'callofduty_uo') g['Modes'] = cat.byKey('callofduty_uo')!.modes; // live 1.51 server
        if (g['Key'] == 'callofduty4') {
          g['Modes'] = {
            'dm': 'Free-for-all',
            'war': 'Team Deathmatch',
            'sd': 'Search and Destroy',
            'dom': 'Domination',
            'koth': 'Headquarters',
            'sab': 'Sabotage',
            'surv': 'Survival',
            'cj': 'CodJumper',
            'ftag': 'Freeze Tag',
            'deathrun': 'Deathrun',
            'hns': 'Hide and Seek',
            'sr': 'Speedrun',
            'oitc': 'One in the Chamber',
            'gg': 'Gun Game',
          };
          g['Match'] = cat.byKey('callofduty4')!.toJson()['Match'];
        }
        if (g['Key'] == 'callofduty_waw') {
          g['Modes'] = cat.byKey('callofduty_waw')!.modes;
          g['Match'] = cat.byKey('callofduty_waw')!.toJson()['Match'];
        }
        if (g['Key'] == 'callofduty_mw3') {
          g['Modes'] = cat.byKey('callofduty_mw3')!.modes;
        }
        if (g['Key'] == 'cs_source') {
          g['Folders'] = cat.byKey('cs_source')!.folders;
        }
        // data fix (02 rule 35b, public servers): the Xonotic modes of the qcstatus game type
        if (g['Key'] == 'xonotic') g['Modes'] = cat.byKey('xonotic')!.modes;
        // data fix (02 rule 35b, public servers): the Soldier of Fortune II modes
        if (g['Key'] == 'soldierfortune2') g['Modes'] = cat.byKey('soldierfortune2')!.modes;
        // data fix: modes added for Q3-family, Unreal, Frostbite, MoH, KF1, and Dino D-Day; Halo display title and keywords
        if (const {
          'jediknight2',
          'jediacademy',
          'padman',
          'eliteforce2',
          'warfork',
          'warsow',
          'dinodday',
          'killingfloor',
          'battlefield3',
          'battlefield4',
          'battlefield_bc2',
          'ut3',
          'ut2003',
          'moh_allied',
          'moh_pacific',
        }.contains(g['Key'])) {
          g['Modes'] = cat.byKey(g['Key']! as String)!.modes;
        }
        if (const {'odamex', 'zandronum', 'quakeworld'}.contains(g['Key'])) {
          g['Titles'] = cat.byKey(g['Key']! as String)!.titles;
        }
        if (g['Key'] == 'moh_airborne') {
          g['JoinArgs'] = cat.byKey('moh_airborne')!.toJson()['JoinArgs'];
        }
        if (g['Key'] == 'halo') {
          final h = cat.byKey('halo')!;
          g['Name'] = h.name;
          g['Titles'] = h.titles;
        }
        // data fix (03 rules 27a to 27f): list sources of old games after GameSpy
        if (newSources.containsKey(g['Key'])) {
          final s = cat.byKey(g['Key']! as String)!.toJson();
          for (final f in const ['OnlineSource', 'Family', 'QueryPorts']) {
            g[f] = s[f];
          }
        }
        // data fix (03 sources): the masters list Rust's game port, its query port is +10, +1 or +2
        if (g['Key'] == 'rust') g['QueryPorts'] = ['+10', '+1', '+2'];
        // data fix (01 rule 41): legacy CS:GO servers answer with their own app 4465480, not 730
        if (g['Key'] == 'counterstrike_go') {
          g['OnlineSource'] = 'valve:appid=4465480';
          g['Match'] = cat.byKey('counterstrike_go')!.toJson()['Match'];
        }
        if (g['Key'] == 'counterstrike2') {
          g['Match'] = cat.byKey('counterstrike2')!.toJson()['Match'];
        }
        // data fix: Arma 2 OA Steam AppID (33930), CoD4X master, Q2 community master
        if (g['Key'] == 'arma2') g['SteamApp'] = 33930;
        if (g['Key'] == 'callofduty4') g['OnlineSource'] = cat.byKey('callofduty4')!.onlineSource;
        if (g['Key'] == 'quake2') g['OnlineSource'] = cat.byKey('quake2')!.onlineSource;
        // data fix (Dec 2026 OpenSpy shutdown): bflist.io for classic BF titles, playbf2 GS2 for BF2, swat4stats for SWAT 4
        if (const {'battlefield1942', 'bfvietnam', 'battlefield2', 'battlefield2142', 'swat4'}.contains(g['Key'])) {
          g['OnlineSource'] = cat.byKey(g['Key']! as String)!.onlineSource;
        }
        if (g['Key'] == 'hellletloose') {
          g['LanPorts'] = cat.byKey('hellletloose')!.lanPorts;
          g['QueryPorts'] = cat.byKey('hellletloose')!.queryPorts;
        }
        if (g['Key'] == 'empyrion') g['QueryPorts'] = ['+1'];
        if (g['Key'] == 'ark_evolved') g['QueryPorts'] = ['+4', '+1', '27015', '+2'];
        if (g['Key'] == 'killingfloor2') g['QueryPorts'] = ['+19238', '+10', '+1'];
        if (g['Key'] == 'risingstorm2') g['QueryPorts'] = ['+10', '+19238', '+1'];
        if (g['Key'] == 'valheim') g['QueryPorts'] = ['+1'];
        if (g['Key'] == 'sonsoftheforest') g['QueryPorts'] = ['+1', '+18250'];
        // data fix (03 rule 10c): the game folder of appid games, asked on the community masters with the app
        if (appFolders.containsKey(g['Key'])) g['Folders'] = [appFolders[g['Key']]];
        // data fix (09 N49): a second Quake 2 or QuakeWorld server on the next ports
        if (g['Key'] == 'quake2') g['LanPorts'] = [27910, 27911, 27912, 27913, 27914, 27915];
        if (g['Key'] == 'quakeworld') g['LanPorts'] = [27500, 27501, 27502, 27503, 27504, 27505];
        // data fix (09 N49a): LAN ports of five games the old app never searched on the LAN
        const lan = {'unreal': 7778, 'vietcong': 15425, 'vietcong2': 19967, 'painkiller': 3455, 'swat4': 10481};
        if (lan.containsKey(g['Key'])) g['LanPorts'] = [lan[g['Key']]];
        // data fix (08 G16b): Quake3-UrT.exe names Urban Terror, not Quake 3
        if (g['Key'] == 'urbanterror') g['Titles'] = ['urban terror', 'urbanterror', 'quake3-urt'];
        // data fix (08 G16c): ioquakelive.x86_64.exe of ioquakezero names Quake Live
        if (g['Key'] == 'quakelive') g['Titles'] = ['quake live', 'ioquakelive'];
        if (g['Key'] == 'bfvietnam') {
          g['LanPorts'] = [22000, 23000];
          g['Match'] = [
            {'game_id': 'bfvietnam'}
          ];
        }
        if (g['Key'] == 'halflife_steam') {
          final hl = cat.byKey('halflife_steam')!;
          g['Titles'] = hl.titles;
          g['Names'] = hl.names;
          g['OnlineSource'] = hl.onlineSource;
        }
        if (g['Key'] == 'halflife_won') {
          g['Names'] = cat.byKey('halflife_won')!.names;
        }
        // data fix (07 J1g): QuakeWorld starts straight into the console (+set cl_onload console) instead of main menu
        if (g['Key'] == 'quakeworld') g['JoinArgs'] = ['+set', 'cl_onload', 'console', '+connect', '<ADDRPORT>'];
        // data fix (reachable download pages): zdoom.org and odamex.net replaced with GitHub Releases
        if (const {'doom', 'doom2', 'odamex'}.contains(g['Key'])) {
          g['Download'] = cat.byKey(g['Key']! as String)!.download;
        }
        const manualOnlySteam = {'conanexiles', 'postscriptum', 'sandstorm', 'squad', 'theforest'};
        if (manualOnlySteam.contains(g['Key'])) {
          final s = cat.byKey(g['Key']! as String)!.toJson();
          for (final f in const [
            'Name', 'Titles', 'OnlineSource', 'JoinArgs', 'QueryPorts', 'Folders',
            'Match', 'Strict', 'PasswordMode', 'SteamRun',
          ]) {
            if (s.containsKey(f)) {
              g[f] = s[f];
            } else {
              g.remove(f);
            }
          }
        }
        // Data fix (join audit): per-game password-mode, steam-run, anti-cheat, steam-exe, steam AppID cleanup,
        // verified join args, query-ports, lan-ports, and Source mod folders/keywords.
        const auditedJoinKeys = {
          '7daystodie', 'ark_evolved', 'dayz', 'projectzomboid', 'rust', 'unturned', 'valheim',
          'arma2', 'arma3', 'mordhau', 'barotrauma', 'killingfloor2', 'natselection2', 'spaceengineers',
          'hellletloose', 'risingstorm2', 'vrising',
          'fistfulfrags', 'zombiepanic', 'fortressforever', 'garrysmod',
          'callofduty_waw', 'callofduty_mw3', 'crysis', 'doom', 'doom2', 'quake2', 'renegade', 'doom3',
          'callofduty', 'callofduty_uo', 'callofduty2', 'callofduty4', 'rtcw', 'jediacademy', 'jediknight2',
          'fear', 'postal2', 'kingpin', 'neverwinter_ee', 'stalker',
          // All-Games audit fixes: protocols, lan-ports, join args, dead masters/demos cleanup
          'minecraft_be', 'ut3', 'moh_pacific', 'serioussam', 'battlefront2', 'tribes', 'nightfire',
          'warfork', 'warsow', 'moh_allied', 'wolfenstein_et', 'avp2', 'unreal2', 'battlefield2142',
        };
        if (auditedJoinKeys.contains(g['Key'])) {
          final s = cat.byKey(g['Key']! as String)!.toJson();
          for (final f in const [
            'JoinArgs', 'TemplateKey', 'SteamApp', 'LanPorts', 'QueryPorts', 'Folders', 'Titles',
            'PasswordMode', 'SteamRun', 'AntiCheat', 'ConnectPort', 'SteamExe', 'MaxProto', 'OnlineSource', 'Priority',
          ]) {
            if (s.containsKey(f)) {
              g[f] = s[f];
            } else {
              g.remove(f);
            }
          }
        }
      }
      final order = {for (final (i, g) in cat.games.indexed) g.key: i};
      exp.sort((a, b) => (order[(a as Map)['Key']] ?? 0).compareTo(order[(b as Map)['Key']] ?? 0));
      final d = jsonDiff(exp, [for (final g in cat.games) if (!addedSinceOracle.containsKey(g.key)) g.toJson()]);
      if (d != null) return 'DIFF $d';
      return c.expected;
    }
    if (id == 'catalog-summary') {
      final fam = <String, List<String>>{};
      for (final g in cat.games) {
        (fam[g.family] ??= []).add(g.key);
      }
      final src = <String, int>{};
      for (final g in cat.games) {
        final k = g.onlineSource.isEmpty ? '(none)' : g.onlineSource.split(';').first.split(':').first;
        src[k] = (src[k] ?? 0) + 1;
      }
      return {
        'count': cat.games.length,
        'families': {for (final k in (fam.keys.toList()..sort())) k: fam[k]},
        'sourceKinds': {for (final k in (src.keys.toList()..sort())) k: src[k]},
        'keys': [for (final g in cat.games) g.key],
      };
    }
    if (id == 'master-lists') return cat.masterLists;
    if (id == 'shipped-files-clean') return {'problems': probs(cat.problems)};
    if (id == 'et-modes') return {'modes': cat.byKey('wolfenstein_et')?.modes, 'problems': probs(cat.problems)};
    if (id == 'yaml-limits') return {'maxBytes': Yaml.maxBytes, 'maxDepth': Yaml.maxDepth, 'maxNodes': Yaml.maxNodes};
    if (id.startsWith('yaml-')) {
      final text = (input! as Map)['text'] as String;
      try {
        final t = yTree(Yaml.parse(text, 't.yml'));
        return (c.expected is Map && (c.expected! as Map).containsKey('error')) ? {'error': null} : t;
      } on YamlError catch (e) {
        return {'error': e.detail, 'line': e.line, 'col': e.col};
      }
    }
    if (id.startsWith('check-')) {
      final m = input! as Map;
      final (p, e) = check(m['file'] as String, m['text'] as String);
      return {'problems': probs(p), 'entries': [for (final x in e) strip(x)]};
    }
    if (id.startsWith('merge-')) {
      final m = input! as Map;
      final base = cat.byKey(m['game'] as String)!;
      final (p, e) = check('games_user.yml', m['user'] as String);
      final merged = Catalog.fromEntry(base, e.first);
      return {'problems': probs(p), 'before': pick(base), 'after': pick(merged)};
    }
    if (id == 'keys-renamed') {
      return [for (final k in input! as List) {'k': k, 'norm': GameKeys.norm(k as String)}];
    }
    if (id == 'keys-rename-table') {
      final keys = GameKeys.renamed.keys.toList()..sort();
      return {for (final k in keys) k: GameKeys.renamed[k]};
    }
    if (id == 'keys-valid-new') {
      return [for (final k in input! as List) {'k': k, 'valid': GameKeys.validNew(k as String)}];
    }
    if (id == 'rules-match') {
      final m = input! as Map;
      final f = facts(m['facts']);
      return [
        for (final r in m['rules'] as List) {'label': (r as Map)['label'], 'match': Rules.matches(r['rule'], f)}
      ];
    }
    if (id == 'rules-mode-from') {
      final m = input! as Map;
      return {'mode': Rules.modeFrom(m['rule'], facts(m['facts']))};
    }
    if (id == 'rules-names') {
      final m = input! as Map;
      final f = facts(m['facts']);
      return [for (final n in m['names'] as List) {'label': (n as Map)['label'], 'name': Rules.name(n['names'], f)}];
    }
    if (id == 'identify-by-rules') {
      return [
        for (final r in input! as List) {'label': (r as Map)['label'], 'game': cat.byRules(facts(r['facts']))?.key}
      ];
    }
    if (id == 'identify-table') {
      return [
        for (final r in c.expected! as List)
          {
            'rule': (r as Map)['rule'],
            'facts': r['facts'],
            'game': r['game'],
            'got': cat.byRules(facts(r['facts']))?.key,
          }
      ];
    }
    if (id == 'list-filter') {
      return [
        for (final r in input! as List)
          {
            'label': (r as Map)['label'],
            'keep': listKeeps(
                cat,
                goldenDef(r['key'] as String),
                ServerRecord(
                  name: 'x',
                  game: '',
                  players: 0,
                  max: 0,
                  map: '',
                  pingMs: 0,
                  host: '198.51.100.1',
                  port: 27015,
                  folder: r['folder'] as String,
                  proto: r['proto'] as int,
                  appId: r['appid'] as int,
                  raw: r['raw'] == null ? null : _pairs(r['raw'] as List),
                )),
          }
      ];
    }
    if (id == 'field-fetch') return [for (final f in input! as List) {'f': f, 'valid': FetchSpec.isValid(f as String)}];
    if (id == 'field-config') {
      return [for (final f in input! as List) {'c': f, 'valid': GameConfigProgram.valid(f as String)}];
    }
    if (id == 'field-redist-keys') return cat.redistKeys.toList()..sort();
    if (id == 'goldsrc-versions') return {for (var p = 34; p <= 50; p++) '$p': cat.goldVersion(p)};
    if (id == 'index-names') {
      final p = <FileProblem>[];
      final names = indexNames((input! as Map)['text'] as String, 'usergames/index.yml', p);
      return {'names': names, 'problems': probs(p), 'max': maxIndexFiles};
    }
    if (id == 'sections-merge') {
      final m = jsonCopy(input)! as Map;
      final into = (m['into'] as Map).cast<String, Object?>();
      mergeSections(into, (m['from'] as Map).cast<String, Object?>());
      return into;
    }
    if (id == 'emit-user-game') {
      final g = (input! as Map)['game'] as Map;
      final def = GameDef(
        key: g['Key'] as String,
        name: g['Name'] as String,
        family: g['Family'] as String,
        lanPorts: (g['lanPorts'] as List).cast<int>(),
        titles: (g['titles'] as List).cast<String>(),
        joinArgs: (g['join'] as List).cast<String>(),
        onlineSource: g['source'] as String,
        folders: (g['folders'] as List?)?.cast<String>(),
        minProto: g['minProto'] as int,
        maxProto: g['maxProto'] as int,
        templateKey: g['template'] as String,
        icon: g['Icon'] as String?,
        steamApp: g['steam'] as int,
      );
      return {'text': emitGame(def)};
    }
    if (id == 'user-files-merge') {
      final files = ((input! as Map)['files'] as Map).cast<String, String>();
      final uc = Catalog.build(MapCatalogFiles(shippedData(), files));
      final hut = uc.byKey('hutmod');
      final won2 = cleanMasterEntries(uc.userMasters['won2'] ?? const []);
      return {
        'hutmod': hut == null ? null : pick(hut),
        'quake3': pick(uc.byKey('quake3')!),
        'arkPresent': uc.byKey('ark_evolved') != null,
        'ghostPresent': uc.byKey('ghost') != null,
        'userMastersWon2': won2.isNotEmpty ? won2 : uc.masterLists['won2'],
        'problems': [
          for (final x in uc.problems)
            {'file': x.file.split('/').last, 'line': x.line, 'col': x.col, 'detail': x.detail}
        ],
      };
    }
    return 'NO ADAPTER for case $id';
  }

  static String inputFile(GoldenCase c) => (c.input! as Map)['file'] as String;

  static Map<String, String> _pairs(List<Object?> l) {
    final m = ciMap<String>();
    for (var i = 0; i + 1 < l.length; i += 2) {
      m['${l[i]}'] = '${l[i + 1]}';
    }
    return m;
  }
}
