/// The mode of an A2S answer from its game description (02 rule 18a): what the server names beyond its game.
library;

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/text.dart';
import 'hll.dart' show hllModeFromMap;
import 'l4d2.dart' show l4d2CanonicalMode, l4d2ModeFromKeywords;
import 'q3.dart' show Q3Text, usesCaretColorCodes;
import 'record.dart';

final Expando<(int, Set<String>)> _plainOf = Expando<(int, Set<String>)>('plain descriptions');
final Expando<(int, Map<String, Set<String>>)> _modsOf = Expando<(int, Map<String, Set<String>>)>('mod names by folder');

final RegExp _wsRx = RegExp(r'\s+');
final RegExp _parenTailRx = RegExp(r'\s*\([^)]*\)$');
final RegExp _compactRx = RegExp(r'[\s\-]+');
final RegExp _rehldsWonRx = RegExp(r'^rehldswon\b');
final RegExp _kwSplitRx = RegExp(r'[\s,]+');
final RegExp _nmrihPrefixRx = RegExp(r'^nmrih\s*:\s*', caseSensitive: false);

const Map<String, String> _kf2Modes = {
  'm:0': 'Survival',
  'm:1': 'Versus Survival',
  'm:2': 'Endless',
  'm:3': 'Weekly Outbreak',
  'm:4': 'Objective',
};

const Map<String, String> _nmrihLocModes = {
  '#nmrih_difficulty_classic': 'Classic',
  '#nmrih_difficulty_casual': 'Casual',
  '#nmrih_difficulty_nightmare': 'Nightmare',
  '#nmrih_difficulty_realism': 'Realism',
};

const Map<String, String> _nmrihPrimaryModes = {
  'objective': 'Objective',
  'survival': 'Survival',
  'extraction': 'Extraction',
  'runners': 'Runners',
  'pvp': 'PVP',
};

const Map<String, String> _nmrihDifficultyModes = {
  'classic': 'Classic',
  'casual': 'Casual',
  'nightmare': 'Nightmare',
  'realism': 'Realism',
};

const Map<String, String> _nmrihAllowModes = {
  ..._nmrihPrimaryModes,
  ..._nmrihDifficultyModes,
};

const Map<String, String> _insurgencyModes = {
  'checkpoint': 'Checkpoint',
  'push': 'Push',
  'occupy': 'Occupy',
  'firefight': 'Firefight',
  'skirmish': 'Skirmish',
  'ambush': 'Ambush',
  'hunt': 'Hunt',
  'outpost': 'Outpost',
  'conquer': 'Conquer',
  'survival': 'Survival',
  'eliminate': 'Eliminate',
  'flashpoint': 'Flashpoint',
  'strike': 'Strike',
  'infiltrate': 'Infiltrate',
  'vendetta': 'Vendetta',
  'battle': 'Battle',
  'vip': 'VIP',
  'coop': 'Co-op',
};

const Map<String, String> _l4d1Modes = {
  'coop': 'Co-op',
  'co-op': 'Co-op',
  'versus': 'Versus',
  'survival': 'Survival',
};

const Map<String, String> _rs2vAllowModes = {
  'territories': 'Territories',
  'supremacy': 'Supremacy',
  'skirmish': 'Skirmish',
  'campaign': 'Campaign',
};

const Map<String, String> _blackMesaAllowModes = {
  'deathmatch': 'Deathmatch',
  'dm': 'Deathmatch',
  'team deathmatch': 'Team Deathmatch',
  'tdm': 'Team Deathmatch',
  'co-op': 'Co-op',
  'coop': 'Co-op',
  'campaign': 'Campaign',
};

const Map<String, String> _dinoDDayFallbackModes = {
  'dm': 'Deathmatch',
  'tdm': 'Team Deathmatch',
  'cp': 'Control Point',
  'koth': 'King of the Hill',
  'obj': 'Objective',
  'fortress': 'Fortress',
  'escort': 'Escort',
  'ctf': 'Capture the Flag',
};

/// Killing Floor 2 mode from A2S keywords (`m:0`..`m:4`). Never falls back to noisy server descriptions.
String kf2ModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  for (final raw in keywords.split(',')) {
    final t = raw.trim().toLowerCase();
    final m = _kf2Modes[t];
    if (m != null) return m;
  }
  return '';
}

/// Normalizes a No More Room in Hell mode string against the known allowlist so ad spam stays out of Mode.
String nmrihNormalizeMode(String raw) {
  var t = raw.replaceAll('\u0001', '').trim();
  if (t.isEmpty) return '';
  final loc = _nmrihLocModes[t.toLowerCase()];
  if (loc != null) return loc;
  t = t.replaceFirst(_nmrihPrefixRx, '').trim();
  final loc2 = _nmrihLocModes[t.toLowerCase()];
  if (loc2 != null) return loc2;
  return _nmrihAllowModes[t.toLowerCase()] ?? '';
}

/// No More Room in Hell mode from A2S keywords, preferring gamemode tokens over difficulty tokens.
String nmrihModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  String? fallback;
  for (final raw in keywords.split(_kwSplitRx)) {
    final t = raw.trim().toLowerCase();
    if (t.isEmpty) continue;
    final primary = _nmrihPrimaryModes[t];
    if (primary != null) return primary;
    fallback ??= _nmrihDifficultyModes[t];
  }
  return fallback ?? '';
}

bool _isNmrihPrimaryMode(String normalized) => _nmrihPrimaryModes.containsValue(normalized);

/// Unified No More Room in Hell mode resolver across live A2S, feed, and list display.
/// Always prefers a primary gamemode (Objective, Survival, Extraction, Runners, PVP) over a difficulty fallback.
String nmrihMode({String mode = '', String desc = '', String keywords = ''}) {
  final mNorm = nmrihNormalizeMode(mode);
  if (_isNmrihPrimaryMode(mNorm)) return mNorm;
  final dNorm = nmrihNormalizeMode(desc);
  if (_isNmrihPrimaryMode(dNorm)) return dNorm;
  final kNorm = nmrihModeFromKeywords(keywords);
  if (_isNmrihPrimaryMode(kNorm)) return kNorm;
  if (mNorm.isNotEmpty) return mNorm;
  if (dNorm.isNotEmpty) return dNorm;
  return kNorm;
}

/// Insurgency (2014) mode from A2S keywords (`g:<mode>`).
String insurgencyModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  for (final raw in keywords.split(',')) {
    final t = raw.trim().toLowerCase();
    if (!t.startsWith('g:')) continue;
    final mode = _insurgencyModes[t.substring(2).trim()];
    if (mode != null) return mode;
  }
  return '';
}

/// Space Engineers mode from A2S keywords (`gamemodeS` -> Survival, `gamemodeC` -> Creative).
String spaceEngineersModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  for (final raw in keywords.split(_kwSplitRx)) {
    final t = raw.trim().toLowerCase();
    if (t == 'gamemodes') return 'Survival';
    if (t == 'gamemodec') return 'Creative';
  }
  return '';
}

/// Left 4 Dead 1 mode from `mp_gamemode` rule.
String l4d1ModeFromRules(String? mpGamemode) {
  if (mpGamemode == null) return '';
  return _l4d1Modes[mpGamemode.trim().toLowerCase()] ?? '';
}

/// Left 4 Dead 1 mode from A2S keywords (`coop`, `versus`, `survival`).
String l4d1ModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  for (final raw in keywords.split(_kwSplitRx)) {
    final m = _l4d1Modes[raw.trim().toLowerCase()];
    if (m != null) return m;
  }
  return '';
}

/// Rising Storm 2: Vietnam allowlisted mode so clan/ad strings do not pollute Mode.
String risingStorm2Mode(String raw) {
  final n = _norm(raw.replaceAll('\u0001', ''));
  if (n.isEmpty) return '';
  return _rs2vAllowModes[n] ?? '';
}

/// Black Mesa allowlisted mode so clan/ad strings do not pollute Mode.
String blackMesaMode(String raw) {
  final n = _norm(raw.replaceAll('\u0001', ''));
  if (n.isEmpty) return '';
  return _blackMesaAllowModes[n] ?? '';
}

/// Dino D-Day mode from `d.modes` (or fallback table) checked against description and keywords.
String dinoDDayMode(GameDef d, String rawDesc, String keywords) {
  final table = (d.modes != null && d.modes!.isNotEmpty) ? d.modes! : _dinoDDayFallbackModes;
  String? lookup(String token) {
    final l = token.trim().toLowerCase();
    if (l.isEmpty) return null;
    for (final e in table.entries) {
      if (e.key.toLowerCase() == l || e.value.toLowerCase() == l) return e.value;
    }
    return null;
  }

  final dHit = lookup(rawDesc.replaceAll('\u0001', ''));
  if (dHit != null) return dHit;
  if (keywords.isNotEmpty) {
    for (final tok in keywords.split(_kwSplitRx)) {
      final kHit = lookup(tok);
      if (kHit != null) return kHit;
    }
  }
  return '';
}

bool _isLowerAlnum(int c) => (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39);

String _norm(String s) => s.toLowerCase().replaceAll(_wsRx, ' ').trim();

/// Game names and their keywords: a description that only names a game.
Set<String> _plain(Catalog c) {
  final cached = _plainOf[c];
  if (cached != null && cached.$1 == c.generation) return cached.$2;
  final s = {
    for (final g in c.games) ...[
      _norm(g.name),
      _norm(g.name.replaceFirst(_parenTailRx, '')),
      for (final t in g.titles) _norm(t),
    ],
  }..remove('');
  _plainOf[c] = (c.generation, s);
  return s;
}

/// The mod names of the join templates by folder (any template).
Map<String, Set<String>> _mods(Catalog c) {
  final cached = _modsOf[c];
  if (cached != null && cached.$1 == c.generation) return cached.$2;
  final out = <String, Set<String>>{};
  final t = c.sections['join-templates'];
  final mods = t is Map ? t['mods'] : null;
  if (mods is Map) {
    for (final m in mods.values) {
      if (m is! Map) continue;
      m.forEach((k, v) {
        if (k is String && v is String) (out[_norm(k)] ??= <String>{}).add(_norm(v));
      });
    }
  }
  _modsOf[c] = (c.generation, out);
  return out;
}

const Map<String, String> _hllAllowModes = {
  'warfare': 'Warfare',
  'offensive': 'Offensive',
  'skirmish': 'Skirmish',
  'conquest': 'Conquest',
};

/// Hell Let Loose allowlisted mode so custom descriptions never pollute Mode.
String hllNormalizeMode(String raw) {
  final n = _norm(raw.replaceAll('\u0001', ''));
  if (n.isEmpty) return '';
  return _hllAllowModes[n] ?? '';
}

/// Left 4 Dead 2 allowlisted mode from existing mode, keywords, or description.
/// Rejects arbitrary custom server descriptions and ad spam.
String l4d2Mode(String mode, String desc, String keywords) {
  if (mode.isNotEmpty) {
    final canon = l4d2CanonicalMode(mode);
    if (canon.isNotEmpty) return canon;
  }
  final kwMode = l4d2ModeFromKeywords(keywords);
  if (kwMode.isNotEmpty) return kwMode;
  return l4d2CanonicalMode(desc.replaceAll('\u0001', ''));
}

final RegExp _uuidRx = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);
final RegExp _digitsOnlyRx = RegExp(r'^\d+$');
final RegExp _modeUrlRx = RegExp(
  r'(?:https?://|\bwww\.|\b(?:discord\.gg|discord\.me|discord\.com|t\.me/|vk\.com|linktr\.ee|tebex\.io)'
  r'|\b[a-z0-9-]+\.(?:com|net|org|gg|xyz|info|biz|tj|br|ar)\b)',
  caseSensitive: false,
);
final RegExp _ipPortRx = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}:\d{2,5}\b');
final RegExp _bareIpv4Rx = RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?$');
final RegExp _synergyVerDescRx = RegExp(r'^synergy\s+v?\d+(?:\.\d+)+(?:[.-][0-9a-z]+)*$', caseSensitive: false);
final RegExp _svenCoopVerDescRx = RegExp(r'^sven\s*co-?op\s+v?\d+(?:\.\d+)+(?:[.-][0-9a-z]+)*$', caseSensitive: false);
final RegExp _blockArtRx = RegExp(r'[\u2588\u2593\u2592\u2591]{3,}');
final RegExp _pctHexRx = RegExp(r'%([0-9A-Fa-f]{2})');

const Set<String> _spamProneModeGames = {'dayz', 'multitheftauto'};

const Map<String, String> _unturnedAllowModes = {
  'pvp': 'PvP',
  'pve': 'PvE',
};

/// Unturned PvP/PvE mode from comma-separated A2S/Steam keywords (`PVP` or `PVE`).
/// Returns empty when absent or contradictory (`PVP` and `PVE` both present).
String unturnedModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  var hasPvp = false;
  var hasPve = false;
  for (final raw in keywords.split(',')) {
    final t = raw.trim().toLowerCase();
    if (t == 'pvp') {
      hasPvp = true;
    } else if (t == 'pve') {
      hasPve = true;
    }
  }
  if (hasPvp && !hasPve) return 'PvP';
  if (hasPve && !hasPvp) return 'PvE';
  return '';
}

const Map<String, String> _vrisingAllowModes = {
  'pvp': 'PvP',
  'pve': 'PvE',
  'solo': 'Solo',
  'duo': 'Duo',
  'trio': 'Trio',
  'squad': 'Squad',
  'merciless': 'Merciless',
  'merciless pvp': 'Merciless PvP',
  'brutal': 'Brutal',
  'brutal pvp': 'Brutal PvP',
  'brutal pve': 'Brutal PvE',
  'standard': 'Standard',
  'standard pvp': 'Standard PvP',
  'standard pve': 'Standard PvE',
  'relaxed': 'Relaxed',
  'hardcore': 'Hardcore',
};

const Map<String, String> _dayzAllowModes = {
  'vanilla': 'Vanilla',
  'vanilla+': 'Vanilla+',
  'hardcore': 'Hardcore',
  '1pp': '1PP',
  '3pp': '3PP',
  'pvp': 'PvP',
  'pve': 'PvE',
  'rp': 'RP',
  'roleplay': 'Roleplay',
  'deathmatch': 'Deathmatch',
  'dm': 'Deathmatch',
  'survival': 'Survival',
  'modded': 'Modded',
};

String _decodePercent(String s) {
  if (!s.contains('%') || !_pctHexRx.hasMatch(s)) return s;
  try {
    return Uri.decodeComponent(s);
  } on ArgumentError {
    return s.replaceAllMapped(_pctHexRx, (m) {
      final v = int.tryParse(m.group(1)!, radix: 16);
      return v != null && v >= 0x20 && v < 0x7F ? String.fromCharCode(v) : m.group(0)!;
    });
  }
}

/// Cleans and validates a game mode string across A2S, feed, ASE, Teeworlds, and cached rows.
String sanitizeMode(GameDef? d, String raw) {
  if (raw.isEmpty) return '';
  final key = d?.key ?? '';
  final app = d?.steamApp ?? 0;
  var s = raw.replaceAll('\u0001', '');
  s = stripRichTextTags(s, unityBare: isUnityRichTextGame(key, appId: app));
  if (usesCaretColorCodes(d)) s = Q3Text.plain(s);
  if (key == 'arma3' || app == 107410) {
    s = _decodePercent(s);
    s = TextSafe.stripControls(s);
  }
  s = s.trim();
  if (s.isEmpty) return '';
  if (_uuidRx.hasMatch(s)) return '';
  if (_digitsOnlyRx.hasMatch(s)) return '';
  if (_modeUrlRx.hasMatch(s)) return '';
  if (_ipPortRx.hasMatch(s)) return '';
  if (_bareIpv4Rx.hasMatch(s)) return '';
  if (_blockArtRx.hasMatch(s)) return '';
  if ((key == 'synergy' || app == 17520) && _synergyVerDescRx.hasMatch(s)) return '';
  if ((key == 'svencoop' || app == 225840) && _svenCoopVerDescRx.hasMatch(s)) return '';
  if (key == 'vrising' || app == 1604030) {
    return _vrisingAllowModes[_norm(s)] ?? '';
  }
  if (key == 'dayz' || app == 221100) {
    return _dayzAllowModes[_norm(s)] ?? '';
  }
  if (key == 'unturned' || app == 304930) {
    return _unturnedAllowModes[_norm(s)] ?? '';
  }
  if (key == 'multitheftauto' && const {'mta', 'mta:sa', 'multi theft auto'}.contains(_norm(s))) {
    return '';
  }
  if (_spamProneModeGames.contains(key) && s.runes.length > 40) return '';
  return s.runes.length > 64 ? String.fromCharCodes(s.runes.take(64)) : s;
}

/// The mode of [f]: its own mode when it has one; else its description when that says more than the game: not a game
/// name or keyword, not the folder or its mod name, not the start of the game's own name ("Counter-Strike" of "Counter-Strike 1.6").
String descMode(Catalog c, GameDef d, ServerRecord f) {
  final key = d.key;
  final app = f.appId;
  final keywords = f.raw?['keywords'] ?? '';
  if (key == 'killingfloor2' || app == 232090) {
    if (f.mode.isNotEmpty) return f.mode;
    return kf2ModeFromKeywords(keywords);
  }
  if (key == 'nmrih' || app == 224260) {
    return nmrihMode(mode: f.mode, desc: f.desc, keywords: keywords);
  }
  if (key == 'insurgency' || app == 222880) {
    if (f.mode.isNotEmpty) return sanitizeMode(d, f.mode);
    final kwMode = insurgencyModeFromKeywords(keywords);
    if (kwMode.isNotEmpty) return kwMode;
  }
  if (key == 'spaceengineers' || app == 244850) {
    if (f.mode.isNotEmpty) return f.mode;
    return spaceEngineersModeFromKeywords(keywords);
  }
  if (key == 'left4dead' || app == 500) {
    if (f.mode.isNotEmpty) {
      final canon = l4d1ModeFromRules(f.mode);
      if (canon.isNotEmpty) return canon;
    }
    final kwMode = l4d1ModeFromKeywords(keywords);
    if (kwMode.isNotEmpty) return kwMode;
    return l4d1ModeFromRules(f.desc.replaceAll('\u0001', ''));
  }
  if (key == 'left4dead2' || app == 550) {
    return l4d2Mode(f.mode, f.desc, keywords);
  }
  if (key == 'hellletloose' || app == 686810) {
    final norm = hllNormalizeMode(f.mode.isNotEmpty ? f.mode : f.desc);
    if (norm.isNotEmpty) return norm;
    return f.map.isNotEmpty ? hllModeFromMap(f.map) : '';
  }
  if (key == 'risingstorm2' || app == 418460) {
    if (f.mode.isNotEmpty) return risingStorm2Mode(f.mode);
    return risingStorm2Mode(f.desc);
  }
  if (key == 'blackmesa' || app == 362890) {
    if (f.mode.isNotEmpty) return blackMesaMode(f.mode);
    return blackMesaMode(f.desc);
  }
  if (key == 'dinodday' || app == 70000) {
    if (f.mode.isNotEmpty) return f.mode;
    return dinoDDayMode(d, f.desc, keywords);
  }
  if (key == 'unturned' || app == 304930) {
    final kwMode = unturnedModeFromKeywords(keywords);
    if (kwMode.isNotEmpty) return kwMode;
    return sanitizeMode(d, f.mode);
  }
  if (f.mode.isNotEmpty) return sanitizeMode(d, f.mode);
  // Strip rich-text and caret tags before matching against game/folder names or truncating.
  var desc = f.desc.replaceAll('\u0001', '');
  desc = stripRichTextTags(desc, unityBare: isUnityRichTextGame(key, appId: app > 0 ? app : d.steamApp));
  if (usesCaretColorCodes(d) || app == 282440) desc = Q3Text.plain(desc);
  desc = desc.trim();
  final n = _norm(desc);
  if (n.isEmpty || n == _norm(f.name)) return '';
  final folder = _norm(f.folder);
  final compact = n.replaceAll(_compactRx, '');
  if (n == folder ||
      compact == 'counterstrike' ||
      _rehldsWonRx.hasMatch(n) ||
      _plain(c).contains(n) ||
      (_mods(c)[folder]?.contains(n) ?? false)) return '';
  bool matchesGameName(String name) {
    final g = _norm(name);
    return g.startsWith(n) && (g.length == n.length || !_isLowerAlnum(g.codeUnitAt(n.length)));
  }

  if (matchesGameName(d.name) || (f.game != d.name && matchesGameName(f.game))) return '';
  if ((key == 'synergy' || app == 17520) && _synergyVerDescRx.hasMatch(n)) return '';
  if ((key == 'svencoop' || app == 225840) && _svenCoopVerDescRx.hasMatch(n)) return '';
  return sanitizeMode(d, desc);
}
