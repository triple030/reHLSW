/// Hell Let Loose readable map names, lighting/variant labels, and mode inference.
library;

/// Parsed Hell Let Loose map metadata derived from an internal server map code.
class HllMapInfo {
  const HllMapInfo({
    required this.raw,
    required this.mapName,
    this.variant = '',
    this.mode = '',
  });

  final String raw;
  final String mapName;
  final String variant;
  final String mode;

  /// Table display label (e.g. `Lake Balaton`, `Lake Balaton (Dawn)`, `Mortain (Overcast)`).
  String get label => variant.isEmpty ? mapName : '$mapName ($variant)';

  /// Detail display label without nested parentheses (e.g. `Lake Balaton, Dawn (DEV_R_Dawn)`).
  String detailLabel(String originalRaw) =>
      variant.isEmpty ? '$mapName ($originalRaw)' : '$mapName, $variant ($originalRaw)';
}

/// Verified Hell Let Loose prefix table (all keys lowercase).
const Map<String, String> hllMapPrefixes = <String, String>{
  'ct': 'Carentan',
  'dev_f': 'Carentan',
  'driel': 'Driel',
  'dev_c': 'Driel',
  'elalamein': 'El Alamein',
  'dev_d': 'El Alamein',
  'dev_n': 'Elsenborn Ridge',
  'foy': 'Foy',
  'dev_b': 'Foy',
  'hill400': 'Hill 400',
  'dev_h': 'Hill 400',
  'hurtgen': 'Hurtgen Forest',
  'dev_p': 'Juno Beach',
  'kharkov': 'Kharkov',
  'dev_a': 'Kharkov',
  'kursk': 'Kursk',
  'dev_r': 'Lake Balaton',
  'mortain': 'Mortain',
  'dev_g': 'Mortain',
  'dev_z': 'Mortain',
  'omaha': 'Omaha Beach',
  'dev_l': 'Omaha Beach',
  'phl': 'Purple Heart Lane',
  'dev_k': 'Purple Heart Lane',
  'remagen': 'Remagen',
  'dev_j': 'Remagen',
  'dev_q': 'Smolensk',
  'smolensk': 'Smolensk',
  'stmarie': 'St. Marie du Mont',
  'dev_m': 'St. Marie du Mont',
  'dev_e': 'St. Marie du Mont',
  'sme': 'Sainte-Mere-Eglise',
  'dev_i': 'Sainte-Mere-Eglise',
  'stalin': 'Stalingrad',
  'dev_o': 'Tobruk',
  'utah': 'Utah Beach',
  'dev_s': 'Seelow Heights',
};

/// True when [game] names Hell Let Loose (display title or game key).
bool isHllGameName(String game) {
  final g = game.trim().toLowerCase();
  return g == 'hell let loose' || g == 'hellletloose';
}

/// True when a server belongs to Hell Let Loose by [game] name/key, [gamedir] (`hlldir`), or Steam [appId] (`686810`).
bool isHllServer(String game, {String gamedir = '', int appId = 0}) {
  if (appId == 686810) return true;
  if (game.isNotEmpty && isHllGameName(game)) return true;
  return gamedir.trim().toLowerCase() == 'hlldir';
}

String _stripMapPath(String map) {
  var s = map.trim();
  if (s.isEmpty) return '';
  final slash = s.lastIndexOf('/');
  final bslash = s.lastIndexOf('\\');
  final cut = slash > bslash ? slash : bslash;
  if (cut >= 0) s = s.substring(cut + 1);
  return s;
}

/// Parses an internal Hell Let Loose [map] code into readable map name, variant/lighting, and mode.
/// Returns null when the map prefix is not recognized.
HllMapInfo? hllMapInfo(String map) {
  final raw = _stripMapPath(map);
  if (raw.isEmpty) return null;
  final lower = raw.toLowerCase();

  // Exact DEV_R Stalingrad Skirmish collision handled before DEV_R -> Lake Balaton prefix fallback.
  if (lower == 'dev_r_day_skm') {
    return HllMapInfo(raw: raw, mapName: 'Stalingrad', variant: '', mode: 'Skirmish');
  }
  if (lower == 'dev_r_overcast_skm') {
    return HllMapInfo(raw: raw, mapName: 'Stalingrad', variant: 'Overcast', mode: 'Skirmish');
  }

  final parts = <String>[
    for (final p in lower.split('_'))
      if (p.isNotEmpty) p,
  ];
  if (parts.isEmpty) return null;

  String? mapName;
  var suffixStart = 1;
  if (parts.length >= 2 && parts[0] == 'dev') {
    mapName = hllMapPrefixes['dev_${parts[1]}'];
    suffixStart = 2;
  }
  if (mapName == null) {
    mapName = hllMapPrefixes[parts[0]];
    suffixStart = 1;
  }
  if (mapName == null) return null;

  var mode = '';
  var variant = '';
  for (var i = suffixStart; i < parts.length; i++) {
    final tok = parts[i];
    if (tok == 'blt' || tok == 'day') {
      continue;
    }
    if (tok == 'skm' || tok == 'smk' || tok == 'skirmish') {
      if (mode.isEmpty) mode = 'Skirmish';
      continue;
    }
    if (tok == 'con' || tok == 'conquest') {
      if (mode.isEmpty) mode = 'Conquest';
      continue;
    }
    if (tok == 'war' || tok == 'warfare') {
      if (mode.isEmpty) mode = 'Warfare';
      continue;
    }
    if (tok.startsWith('offensive')) {
      if (mode.isEmpty) mode = 'Offensive';
      continue;
    }
    final v = switch (tok) {
      'n' || 'night' => 'Night',
      'dawn' => 'Dawn',
      'morning' => 'Morning',
      'dusk' || 'e' || 'evening' => 'Dusk',
      'o' || 'overcast' => 'Overcast',
      'rain' => 'Rain',
      _ => '',
    };
    if (v.isNotEmpty && variant.isEmpty) {
      variant = v;
    }
  }

  return HllMapInfo(raw: raw, mapName: mapName, variant: variant, mode: mode);
}

/// Table display label for a Hell Let Loose [map], or null when unrecognized.
String? hllMapLabel(String map) => hllMapInfo(map)?.label;

/// Detail view map name for Hell Let Loose, avoiding nested parentheses and redundant duplicates.
String hllDetailMapName(String map) {
  final info = hllMapInfo(map);
  if (info == null) return map;
  final trimmed = map.trim();
  if (info.variant.isEmpty && info.mapName.toLowerCase() == trimmed.toLowerCase()) {
    return info.mapName;
  }
  return info.detailLabel(trimmed);
}

/// Fallback mode extracted from a Hell Let Loose [map] code (`Skirmish`, `Conquest`, `Offensive`, or `''`).
String hllModeFromMap(String map) => hllMapInfo(map)?.mode ?? '';
