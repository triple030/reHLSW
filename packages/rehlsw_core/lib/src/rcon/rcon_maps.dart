/// Stock VPK/shipped map tables for Valve games, safe wildcard matching, and admin-mod map change detection.
library;

/// Built-in stock maps for common GoldSrc, Source, and Source 2 games (shown alongside or merged with `maps *`).
const Map<String, List<String>> rconStockMaps = {
  'cs2': [
    'de_ancient',
    'de_anubis',
    'de_dust2',
    'de_inferno',
    'de_mirage',
    'de_nuke',
    'de_overpass',
    'de_train',
    'de_vertigo',
    'cs_italy',
    'cs_office',
    'ar_baggage',
    'ar_pool_day',
    'ar_shoots',
  ],
  'csgo': [
    'de_ancient',
    'de_anubis',
    'de_cache',
    'de_cbble',
    'de_dust2',
    'de_inferno',
    'de_mirage',
    'de_nuke',
    'de_overpass',
    'de_train',
    'de_vertigo',
    'cs_agency',
    'cs_assault',
    'cs_italy',
    'cs_office',
  ],
  'css': [
    'cs_assault',
    'cs_compound',
    'cs_havana',
    'cs_italy',
    'cs_militia',
    'cs_office',
    'de_aztec',
    'de_cbble',
    'de_chateau',
    'de_dust',
    'de_dust2',
    'de_inferno',
    'de_nuke',
    'de_piranesi',
    'de_port',
    'de_prodigy',
    'de_tides',
    'de_train',
  ],
  'tf2': [
    'cp_badlands',
    'cp_dustbowl',
    'cp_gorge',
    'cp_granary',
    'cp_gravelpit',
    'cp_mountainlab',
    'cp_process_final',
    'cp_steel',
    'cp_sunshine',
    'cp_well',
    'ctf_2fort',
    'ctf_doublecross',
    'ctf_turbine',
    'koth_harvest_final',
    'koth_lakeside_final',
    'koth_viaduct',
    'pl_badwater',
    'pl_barnblitz',
    'pl_borneo',
    'pl_goldrush',
    'pl_swiftwater_final1',
    'pl_upward',
  ],
  'l4d2': [
    'c1m1_hotel',
    'c1m2_streets',
    'c1m3_mall',
    'c1m4_atrium',
    'c2m1_highway',
    'c2m2_fairgrounds',
    'c2m3_coaster',
    'c2m4_barns',
    'c2m5_concert',
    'c3m1_plankcountry',
    'c3m2_swamp',
    'c3m3_shantytown',
    'c3m4_plantation',
    'c4m1_milltown_a',
    'c4m2_sugarmill_a',
    'c4m3_sugarmill_b',
    'c4m4_milltown_b',
    'c4m5_milltown_escape',
    'c5m1_waterfront',
    'c5m2_park',
    'c5m3_cemetery',
    'c5m4_quarter',
    'c5m5_bridge',
    'c6m1_riverbank',
    'c6m2_bedlam',
    'c6m3_port',
    'c7m1_docks',
    'c7m2_barge',
    'c7m3_port',
    'c8m1_apartment',
    'c8m2_subway',
    'c8m3_sewers',
    'c8m4_interior',
    'c8m5_rooftop',
  ],
  'dods': [
    'dod_anzio',
    'dod_argentan',
    'dod_avalanche',
    'dod_colmar',
    'dod_donner',
    'dod_flash',
    'dod_jagd',
    'dod_kalt',
    'dod_palermo',
  ],
  'hl2dm': [
    'dm_lockdown',
    'dm_overwatch',
    'dm_powerhouse',
    'dm_resistance',
    'dm_runoff',
    'dm_steamlab',
    'dm_underpass',
    'halls3',
  ],
  'cs16': [
    'as_oilrig',
    'cs_747',
    'cs_assault',
    'cs_backalley',
    'cs_estate',
    'cs_havana',
    'cs_italy',
    'cs_militia',
    'cs_office',
    'cs_siege',
    'de_airstrip',
    'de_aztec',
    'de_cbble',
    'de_chateau',
    'de_dust',
    'de_dust2',
    'de_inferno',
    'de_nuke',
    'de_piranesi',
    'de_prodigy',
    'de_storm',
    'de_survivor',
    'de_torn',
    'de_train',
    'de_vertigo',
  ],
  'hl1': [
    'boot_camp',
    'bounce',
    'crossfire',
    'datacore',
    'frenzy',
    'gasworks',
    'lambda_bunker',
    'rapidcore',
    'snark_pit',
    'stalkyard',
    'subtransit',
    'undertow',
  ],
};

const Map<String, String> _gameAliases = {
  'cs2': 'cs2',
  'counterstrike2': 'cs2',
  'counter-strike 2': 'cs2',
  'csgo': 'csgo',
  'counterstrikego': 'csgo',
  'counterstrike_go': 'csgo',
  'css': 'css',
  'cs_source': 'css',
  'cstrike_source': 'css',
  'counterstrikesource': 'css',
  'counterstrike_source': 'css',
  'tf2': 'tf2',
  'tf': 'tf2',
  'teamfortress2': 'tf2',
  'l4d2': 'l4d2',
  'left4dead2': 'l4d2',
  'dods': 'dods',
  'dod_source': 'dods',
  'dodsource': 'dods',
  'hl2dm': 'hl2dm',
  'hl2mp': 'hl2dm',
  'halflife2dm': 'hl2dm',
  'cs16': 'cs16',
  'counterstrike16': 'cs16',
  'cstrike': 'cs16',
  'cs_cz': 'cs16',
  'czero': 'cs16',
  'hl1': 'hl1',
  'hl': 'hl1',
  'valve': 'hl1',
  'halflife': 'hl1',
  'halflife_steam': 'hl1',
  'halflife_won': 'hl1',
  'halflife_xash3d': 'hl1',
};

const Map<int, String> _appIdToTable = {
  730: 'cs2',
  4465480: 'csgo',
  240: 'css',
  440: 'tf2',
  550: 'l4d2',
  300: 'dods',
  320: 'hl2dm',
  10: 'cs16',
  80: 'cs16',
  70: 'hl1',
};

/// Returns true when [gameOrMod] matches an explicit stock-map alias without AppID fallback.
bool hasStockMapsForKey(String gameOrMod) => _gameAliases.containsKey(gameOrMod.trim().toLowerCase());

/// Returns stock maps for [gameOrMod] or [appId]; empty list when unknown.
List<String> stockMapsForGame(String gameOrMod, {int appId = 0}) {
  final key = _gameAliases[gameOrMod.trim().toLowerCase()] ?? _appIdToTable[appId];
  if (key == null) return const [];
  return rconStockMaps[key] ?? const [];
}

/// Combines server-reported maps with stock maps, preserving server maps first without case-insensitive duplicates.
List<String> mergeServerAndStockMaps(Iterable<String> serverMaps, {String gameOrMod = '', int appId = 0}) {
  final out = <String>[];
  final seen = <String>{};
  for (final m in serverMaps) {
    final t = m.trim();
    if (t.isNotEmpty && seen.add(t.toLowerCase())) out.add(t);
  }
  for (final m in stockMapsForGame(gameOrMod, appId: appId)) {
    if (seen.add(m.toLowerCase())) out.add(m);
  }
  return out;
}

/// Case-insensitive wildcard matcher supporting `*` (any sequence) and `?` (single character) without regex backtracking.
bool matchesMapWildcard(String candidate, String pattern) {
  final s = candidate.toLowerCase();
  final p = pattern.trim().toLowerCase();
  if (p.isEmpty || p == '*') return true;
  var si = 0;
  var pi = 0;
  var starIdx = -1;
  var matchIdx = 0;
  while (si < s.length) {
    if (pi < p.length && (p.codeUnitAt(pi) == 0x3F || p.codeUnitAt(pi) == s.codeUnitAt(si))) {
      si++;
      pi++;
    } else if (pi < p.length && p.codeUnitAt(pi) == 0x2A) {
      starIdx = pi;
      matchIdx = si;
      pi++;
    } else if (starIdx != -1) {
      pi = starIdx + 1;
      matchIdx++;
      si = matchIdx;
    } else {
      return false;
    }
  }
  while (pi < p.length && p.codeUnitAt(pi) == 0x2A) {
    pi++;
  }
  return pi == p.length;
}

/// Filters [maps] with [pattern] (`*` and `?`, case-insensitive).
List<String> filterMapsByWildcard(Iterable<String> maps, String pattern) =>
    [for (final m in maps) if (matchesMapWildcard(m, pattern)) m];

/// Detects the preferred map change command from A2S rules (`amx_map`, `sm_map`, or [defaultCommand]).
String detectMapChangeCommand(Map<String, String> rules, {String defaultCommand = 'changelevel'}) {
  var hasAmx = false;
  var hasSm = false;
  for (final e in rules.entries) {
    final k = e.key.trim().toLowerCase();
    final v = e.value.trim();
    if (v.isEmpty) continue;
    if (k == 'amxmodx_version') hasAmx = true;
    if (k == 'sourcemod_version') hasSm = true;
  }
  if (hasAmx) return 'amx_map';
  if (hasSm) return 'sm_map';
  return defaultCommand;
}
