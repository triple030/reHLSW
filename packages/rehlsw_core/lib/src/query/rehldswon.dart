/// reHLDSWON A2S_RULES / legacy `rules` metadata (`sv_rehldswon`, `sv_won_protocols`, `sv_won_clients`, `sv_won_baseversion`),
/// display formatting, client token mapping, and CS Beta `_gd` helpers.
library;

import '../catalog/catalog.dart';
import '../common/text.dart';
import '../join/join_args.dart'
    show JoinEntry, baseGoldSrcModFolder, goldProtocolOfEntry, isXash3dEntry, modOfLaunch, xash3dProtocolsOf;
import '../library/library_fs.dart' show pdir, pjoin;

final RegExp _legacyCounterstrikeRx = RegExp(r'\bcounterstrike\b', caseSensitive: false);
final RegExp _bareHl10Rx = RegExp(r'\bHL\s+1\.0(?![.\d])');
final RegExp _bareHl11Rx = RegExp(r'\bHL\s+1\.1(?![.\d])');
final RegExp _bareHalfLife10Rx = RegExp(r'\bHalf-Life\s+1\.0(?![.\d])', caseSensitive: false);
final RegExp _bareHalfLife11Rx = RegExp(r'\bHalf-Life\s+1\.1(?![.\d])', caseSensitive: false);
final RegExp _bareWon11Rx = RegExp(r'\bWON\s+1\.1(?![.\d])', caseSensitive: false);
final RegExp _hlParenHlRx = RegExp(r'^Half-Life\s*\(\s*HL\s+([^)]+)\s*\)$', caseSensitive: false);
final RegExp _hlParenRx = RegExp(r'^Half-Life\s*\(\s*([^)]+)\s*\)$', caseSensitive: false);
final RegExp _bareSingleEntryModRx = RegExp(
  r'^(Ricochet|Deathmatch Classic|Opposing Force)\s+v?1$',
  caseSensitive: false,
);
final RegExp _shortEngineVerRx = RegExp(r'^v?(\d+(?:\.\d+){0,2})\b', caseSensitive: false);

/// Normalizes a `sv_won_baseversion` string:
/// - Legacy Beta `Counterstrike` -> `Counter-Strike`
/// - Never emits the two-part forms of the HL, Half-Life or WON versions: they get the `.x.x` ending.
/// - Drops bare trailing ` 1` / ` v1` on classic single-entry Valve mods (`Ricochet 1`, `Deathmatch Classic 1`, `Opposing Force 1`).
String normalizeWonBaseVersion(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return '';
  s = s.replaceAll(_legacyCounterstrikeRx, 'Counter-Strike');
  s = s.replaceAll(_bareHl10Rx, 'HL 1.0.x.x');
  s = s.replaceAll(_bareHl11Rx, 'HL 1.1.x.x');
  s = s.replaceAll(_bareHalfLife10Rx, 'Half-Life 1.0.x.x');
  s = s.replaceAll(_bareHalfLife11Rx, 'Half-Life 1.1.x.x');
  s = s.replaceAll(_bareWon11Rx, 'WON 1.1.x.x');
  final mSingle = _bareSingleEntryModRx.firstMatch(s);
  if (mSingle != null) s = mSingle.group(1)!;
  return s;
}

/// Formats `sv_won_baseversion` for the Version column and Preview Version line without nested parentheses:
/// - `Half-Life (HL 1.0.x.x)` -> `Half-Life 1.0.x.x`
/// - `Half-Life (HL 1.1.1.0)` -> `Half-Life 1.1.1.0`
/// - `Half-Life (Steam)` -> `Half-Life Steam`
/// Other base versions (e.g. `Counter-Strike 1.5`, `Day of Defeat 3.1`) stay unchanged.
String formatWonBaseVersion(String raw) {
  final norm = normalizeWonBaseVersion(raw);
  if (norm.isEmpty) return '';
  final mHl = _hlParenHlRx.firstMatch(norm);
  if (mHl != null) {
    return normalizeWonBaseVersion('Half-Life ${mHl.group(1)!.trim()}');
  }
  final mPlain = _hlParenRx.firstMatch(norm);
  if (mPlain != null) {
    return normalizeWonBaseVersion('Half-Life ${mPlain.group(1)!.trim()}');
  }
  return norm;
}

/// Metadata exported by a reHLDSWON server via `FCVAR_SERVER` rules.
class RehldsWonInfo {
  const RehldsWonInfo({
    this.engineVersion = '',
    this.protocols = const [],
    this.clients = const [],
    this.baseVersion = '',
  });

  /// Value of `sv_rehldswon` (e.g. `1.0` or `1.1 (143e6ae)`).
  final String engineVersion;

  /// Accepted GoldSrc protocol numbers from `sv_won_protocols` (descending, unique).
  final List<int> protocols;

  /// Joinable client/mod short codes from `sv_won_clients` (lower-case, unique, order preserved).
  final List<String> clients;

  /// Value of `sv_won_baseversion` (e.g. `Counter-Strike 1.3`, `Counter-Strike Beta 6.1`, `Half-Life (HL 1.1.1.0)`, `Sven Co-op 3.0`).
  final String baseVersion;

  bool get isEmpty => engineVersion.isEmpty && protocols.isEmpty && clients.isEmpty && baseVersion.isEmpty;
  bool get isNotEmpty => !isEmpty;

  /// Normalized `sv_won_baseversion` displayed directly in the Game column and Preview Game row, or `''` if absent.
  String get baseVersionNormalized => normalizeWonBaseVersion(baseVersion);

  /// True when the server accepts both Steam (48) and at least one WON protocol (<= 46).
  bool get isCrossplay => protocols.contains(48) && protocols.any((p) => p <= 46);

  /// True when the server accepts only WON protocols (<= 46) and not Steam (48).
  bool get isWonOnly => protocols.isNotEmpty && !protocols.contains(48) && protocols.any((p) => p <= 46);

  /// True when the server accepts only Steam (48).
  bool get isSteamOnly => protocols.isNotEmpty && protocols.every((p) => p == 48);

  /// Mode label derived from `sv_won_protocols`: `WON/Steam`, `WON`, `Steam`, or `''`.
  String get modeLabel {
    if (isCrossplay) return 'WON/Steam';
    if (isWonOnly) return 'WON';
    if (isSteamOnly) return 'Steam';
    return '';
  }

  /// Short numeric engine version without commit hash (e.g. `1.0 (143e6ae)` -> `1.0`), or `''`.
  String get shortEngineVersion {
    final clean = cleanRehldsWonEngine(engineVersion);
    if (clean.isEmpty) return '';
    final m = _shortEngineVerRx.firstMatch(clean);
    return m != null ? m.group(1)! : clean;
  }

  /// Short engine/mode summary label for reHLDSWON servers (not used in the server list Version column,
  /// which shows the announced GoldSrc version plus `(WON/Steam)` on crossplay):
  /// `reHLDSWON <shortEngineVersion>` plus ` (<modeLabel>)` when `sv_won_protocols` is present
  /// (e.g. `reHLDSWON 1.0 (WON/Steam)`, `reHLDSWON 1.0 (WON)`, `reHLDSWON 1.0 (Steam)`, `reHLDSWON 1.0`),
  /// or `''` when `sv_rehldswon` is absent.
  String get listVersionLabel {
    final short = shortEngineVersion;
    if (short.isEmpty) return '';
    final tag = short.toLowerCase().startsWith('rehldswon') ? short : 'reHLDSWON $short';
    final mode = modeLabel;
    return mode.isNotEmpty ? '$tag ($mode)' : tag;
  }

  /// Parses `sv_rehldswon`, `sv_won_protocols`, `sv_won_clients`, and `sv_won_baseversion` from a case-insensitive rule lookup.
  /// Returns null when none of the keys is present with a non-empty value.
  static RehldsWonInfo? fromRuleLookup(String? Function(String key) rule) {
    final engine = TextSafe.clean((rule('sv_rehldswon') ?? '').trim(), 64).trim();
    final protos = parseWonProtocols(rule('sv_won_protocols'));
    final clients = parseWonClients(rule('sv_won_clients'));
    final base = TextSafe.clean((rule('sv_won_baseversion') ?? '').trim(), 96).trim();
    if (engine.isEmpty && protos.isEmpty && clients.isEmpty && base.isEmpty) return null;
    return RehldsWonInfo(engineVersion: engine, protocols: protos, clients: clients, baseVersion: base);
  }

  /// Cleans all text fields to bounded safe text.
  RehldsWonInfo cleaned() => RehldsWonInfo(
        engineVersion: TextSafe.clean(engineVersion.trim(), 64).trim(),
        protocols: List<int>.unmodifiable(protocols.where((p) => p > 0 && p < 100).take(32)),
        clients: List<String>.unmodifiable(
          clients.map((c) => TextSafe.clean(c.trim(), 24).trim().toLowerCase()).where((c) => c.isNotEmpty).take(48),
        ),
        baseVersion: TextSafe.clean(baseVersion.trim(), 96).trim(),
      );

  Map<String, Object?> toJson() => {
        if (engineVersion.isNotEmpty) 'engine': engineVersion,
        if (protocols.isNotEmpty) 'protocols': protocols,
        if (clients.isNotEmpty) 'clients': clients,
        if (baseVersion.isNotEmpty) 'base': baseVersion,
      };

  static RehldsWonInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    final engine = j['engine'] is String ? (j['engine'] as String).trim() : '';
    final base = j['base'] is String ? (j['base'] as String).trim() : '';
    final protos = <int>[];
    if (j['protocols'] is List) {
      for (final x in j['protocols'] as List) {
        if (x is int && x > 0 && x < 100 && !protos.contains(x)) protos.add(x);
      }
    }
    final clients = <String>[];
    if (j['clients'] is List) {
      for (final x in j['clients'] as List) {
        if (x is String) {
          final t = x.trim().toLowerCase();
          if (t.isNotEmpty && !clients.contains(t)) clients.add(t);
        }
      }
    }
    if (engine.isEmpty && protos.isEmpty && clients.isEmpty && base.isEmpty) return null;
    return RehldsWonInfo(engineVersion: engine, protocols: protos, clients: clients, baseVersion: base).cleaned();
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! RehldsWonInfo || engineVersion != other.engineVersion || baseVersion != other.baseVersion) return false;
    if (protocols.length != other.protocols.length || clients.length != other.clients.length) return false;
    for (var i = 0; i < protocols.length; i++) {
      if (protocols[i] != other.protocols[i]) return false;
    }
    for (var i = 0; i < clients.length; i++) {
      if (clients[i] != other.clients[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(engineVersion, baseVersion, Object.hashAll(protocols), Object.hashAll(clients));
}

/// Splits a comma-separated `sv_won_protocols` rule into unique protocol numbers (1..99), preserving order.
List<int> parseWonProtocols(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  final out = <int>[];
  final seen = <int>{};
  for (final part in raw.split(',')) {
    final t = part.trim();
    if (t.isEmpty) continue;
    final n = int.tryParse(t, radix: 10);
    if (n != null && n > 0 && n < 100 && seen.add(n)) {
      out.add(n);
      if (out.length >= 32) break;
    }
  }
  return List<int>.unmodifiable(out);
}

/// Recovers a GoldSrc protocol (31..49) when legacy `details` reported `proto == 0`.
/// Prefers the protocol field from `rules['sv_version']` (second comma-separated token),
/// falling back to the highest protocol in [rw.protocols] within 31..49.
int recoverRehldsWonProto(RehldsWonInfo? rw, [Map<String, String> rules = const <String, String>{}]) {
  String? svVersion;
  for (final e in rules.entries) {
    if (e.key.toLowerCase() == 'sv_version') {
      svVersion = e.value;
      break;
    }
  }
  if (svVersion != null && svVersion.isNotEmpty) {
    final parts = svVersion.split(',');
    if (parts.length >= 2) {
      final p = int.tryParse(parts[1].trim(), radix: 10);
      if (p != null && p >= 31 && p <= 49) return p;
    }
  }
  if (rw != null && rw.protocols.isNotEmpty) {
    var best = 0;
    for (final p in rw.protocols) {
      if (p >= 31 && p <= 49 && p > best) best = p;
    }
    if (best > 0) return best;
  }
  return 0;
}

/// Splits a comma-separated `sv_won_clients` rule into unique lower-case tokens, trimming and skipping blanks.
List<String> parseWonClients(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  final out = <String>[];
  final seen = <String>{};
  for (final part in raw.split(',')) {
    final t = TextSafe.clean(part.trim(), 24).trim().toLowerCase();
    if (t.isEmpty) continue;
    if (seen.add(t)) {
      out.add(t);
      if (out.length >= 48) break;
    }
  }
  return List<String>.unmodifiable(out);
}

/// Descriptor for a known `sv_won_clients` token.
class WonClientSpec {
  const WonClientSpec(this.token, this.label, this.joinLabel, this.protocols, {this.betaGameDir = ''});
  final String token;
  final String label;
  final String joinLabel;
  final Set<int> protocols;
  final String betaGameDir;
}

const Map<String, WonClientSpec> wonClientSpecs = {
  // Counter-Strike retail / release
  'cs16': WonClientSpec('cs16', 'CS 1.6', 'Steam CS 1.6', {48}),
  'cs15': WonClientSpec('cs15', 'CS 1.5', 'WON CS 1.5', {46}),
  'cs14': WonClientSpec('cs14', 'CS 1.4', 'WON CS 1.4', {45}),
  'cs13': WonClientSpec('cs13', 'CS 1.3', 'WON CS 1.3', {45}),
  'cs11': WonClientSpec('cs11', 'CS 1.1', 'WON CS 1.1', {43}),
  'cs10': WonClientSpec('cs10', 'CS 1.0', 'WON CS 1.0', {41, 42, 43}),
  // Counter-Strike Betas
  'b71': WonClientSpec('b71', 'Beta 7.1', 'CS Beta 7.1', {41, 42, 43, 45, 46}, betaGameDir: 'cstrk71'),
  'b70': WonClientSpec('b70', 'Beta 7.0', 'CS Beta 7.0', {41, 42, 43, 45, 46}, betaGameDir: 'cstrk70'),
  'b66': WonClientSpec('b66', 'Beta 6.6', 'CS Beta 6.6', {41, 42, 43, 45, 46}, betaGameDir: 'cstrk66'),
  'b65': WonClientSpec('b65', 'Beta 6.5', 'CS Beta 6.5', {41, 42, 43, 45, 46}, betaGameDir: 'cstrk65'),
  'b61': WonClientSpec('b61', 'Beta 6.1', 'CS Beta 6.1', {38, 39, 40}, betaGameDir: 'cstrk61'),
  'b60': WonClientSpec('b60', 'Beta 6.0', 'CS Beta 6.0', {38, 39, 40}, betaGameDir: 'cstrk60'),
  'b52': WonClientSpec('b52', 'Beta 5.2', 'CS Beta 5.2', {35, 36, 38, 39, 40}, betaGameDir: 'cstrk52'),
  'b50': WonClientSpec('b50', 'Beta 5.0', 'CS Beta 5.0', {35, 36, 38, 39, 40}, betaGameDir: 'cstrk50'),
  'b40': WonClientSpec('b40', 'Beta 4.0', 'CS Beta 4.0', {31, 35, 36, 38, 39, 40}, betaGameDir: 'cstrk40'),
  'b31': WonClientSpec('b31', 'Beta 3.1', 'CS Beta 3.1', {31, 35, 36, 38, 39, 40}, betaGameDir: 'cstrk31'),
  'b30': WonClientSpec('b30', 'Beta 3.0', 'CS Beta 3.0', {31, 35, 36, 38, 39, 40}, betaGameDir: 'cstrk30'),
  // Half-Life / stock mods
  'steam': WonClientSpec('steam', 'Steam', 'Half-Life (Steam)', {48}),
  '1.1.1.0': WonClientSpec('1.1.1.0', '1.1.1.0', 'Half-Life 1.1.1.0', {46}),
  '1.1.0.9': WonClientSpec('1.1.0.9', '1.1.0.9', 'Half-Life 1.1.0.9', {45}),
  '1.1.0.8': WonClientSpec('1.1.0.8', '1.1.0.8', 'Half-Life 1.1.0.8', {45}),
  '1.1.0.6': WonClientSpec('1.1.0.6', '1.1.0.6', 'Half-Life 1.1.0.6', {43}),
  '1.1.0.4': WonClientSpec('1.1.0.4', '1.1.0.4', 'Half-Life 1.1.0.4', {43}),
  '1.1.0.1': WonClientSpec('1.1.0.1', '1.1.0.1', 'Half-Life 1.1.0.1', {42}),
  '1.1.0.0': WonClientSpec('1.1.0.0', '1.1.0.0', 'Half-Life 1.1.0.0', {41}),
  '1.0.1.6': WonClientSpec('1.0.1.6', '1.0.1.6', 'Half-Life 1.0.1.6', {40}),
  '1.0.1.3': WonClientSpec('1.0.1.3', '1.0.1.3', 'Half-Life 1.0.1.3', {39}),
  '1.0.0.9': WonClientSpec('1.0.0.9', '1.0.0.9', 'Half-Life 1.0.0.9', {38}),
  '1.0.0.8': WonClientSpec('1.0.0.8', '1.0.0.8', 'Half-Life 1.0.0.8', {36}),
  '1.0.0.5': WonClientSpec('1.0.0.5', '1.0.0.5', 'Half-Life 1.0.0.5', {35}),
  '1.0.0.0': WonClientSpec('1.0.0.0', '1.0.0.0', 'Half-Life 1.0.0.0', {31}),
};

final Map<String, String> _labelToToken = {
  for (final s in wonClientSpecs.values) s.label.toLowerCase(): s.token,
};

final Map<String, String> _betaDirToToken = {
  for (final s in wonClientSpecs.values)
    if (s.betaGameDir.isNotEmpty) s.betaGameDir: s.token,
};

/// Human-readable label for a `sv_won_clients` token (e.g. `cs16` -> `CS 1.6`, `b61` -> `Beta 6.1`).
String wonClientLabel(String token) => wonClientSpecs[token.trim().toLowerCase()]?.label ?? token.trim();

/// Longer label for Join menus (e.g. `cs16` -> `Steam CS 1.6`, `cs15` -> `WON CS 1.5`, `b61` -> `CS Beta 6.1`).
String wonClientJoinLabel(String token) => wonClientSpecs[token.trim().toLowerCase()]?.joinLabel ?? token.trim();

/// Maps a client display label (e.g. `CS 1.6`, `Beta 6.1`) back to its `sv_won_clients` token (`cs16`, `b61`), or lower-case fallback.
String wonClientTokenOfLabel(String label) {
  final low = label.trim().toLowerCase();
  if (wonClientSpecs.containsKey(low)) return low;
  return _labelToToken[low] ?? low;
}

/// Compact protocol range text: `P31-48` for 4+ protocols, `P48, P40` for 2-3, `P46` for 1.
String formatWonProtocols(List<int> protocols) {
  if (protocols.isEmpty) return '';
  if (protocols.length == 1) return 'P${protocols.first}';
  if (protocols.length <= 3) return protocols.map((p) => 'P$p').join(', ');
  var lo = protocols.first;
  var hi = protocols.first;
  for (final p in protocols) {
    if (p < lo) lo = p;
    if (p > hi) hi = p;
  }
  return lo == hi ? 'P$lo' : 'P$lo-$hi';
}

/// Full comma-separated client labels (e.g. `CS 1.6, CS 1.5, Beta 7.1, Beta 7.0`) for tooltips and raw inspection.
String formatWonClientsFull(List<String> clients) => [for (final t in clients) wonClientLabel(t)].join(', ');

const List<(String, String)> _csReleaseOrder = [
  ('cs10', '1.0'),
  ('cs11', '1.1'),
  ('cs13', '1.3'),
  ('cs14', '1.4'),
  ('cs15', '1.5'),
  ('cs16', '1.6'),
];

const List<(String, String)> _csBetaOrder = [
  ('b30', '3.0'),
  ('b31', '3.1'),
  ('b40', '4.0'),
  ('b50', '5.0'),
  ('b52', '5.2'),
  ('b60', '6.0'),
  ('b61', '6.1'),
  ('b65', '6.5'),
  ('b66', '6.6'),
  ('b70', '7.0'),
  ('b71', '7.1'),
];

const List<String> _hlNumericOrder = [
  '1.0.0.0',
  '1.0.0.5',
  '1.0.0.8',
  '1.0.0.9',
  '1.0.1.3',
  '1.0.1.6',
  '1.1.0.0',
  '1.1.0.1',
  '1.1.0.4',
  '1.1.0.6',
  '1.1.0.8',
  '1.1.0.9',
  '1.1.1.0',
];

/// Compact, range-compressed client list for Preview and Server info:
/// - `cs16,cs15,cs14,cs13,cs11,cs10,b71,b70,b61,b52` -> `CS 1.0-1.6, Beta 7.0-7.1, 6.1, 5.2`
/// - `cs16,cs15,b71,b70,b61,b52` -> `CS 1.5-1.6, Beta 7.0-7.1, 6.1, 5.2`
/// - `cs16,cs13` -> `CS 1.6, CS 1.3`
/// - `cs16,b61` -> `CS 1.6, Beta 6.1`
/// - `steam,1.1.1.0,...,1.0.0.5` -> `Steam, HL 1.0.0.5-1.1.1.0`
String formatWonClients(List<String> clients) {
  if (clients.isEmpty) return '';
  final present = {for (final c in clients) c.trim().toLowerCase()};
  final out = <String>[];
  final consumed = <String>{};

  // 1. CS release track: compress consecutive runs (e.g. cs15+cs16 -> CS 1.5-1.6, cs10..cs16 -> CS 1.0-1.6).
  final csRuns = <List<String>>[];
  List<String>? cur;
  for (final (tok, ver) in _csReleaseOrder) {
    if (present.contains(tok)) {
      consumed.add(tok);
      (cur ??= []).add(ver);
    } else if (cur != null) {
      csRuns.add(cur);
      cur = null;
    }
  }
  if (cur != null) csRuns.add(cur);
  // Display highest release first (e.g. CS 1.6, CS 1.3) while keeping ranges low-high (CS 1.5-1.6).
  for (final run in csRuns.reversed) {
    out.add(run.length == 1 ? 'CS ${run.first}' : 'CS ${run.first}-${run.last}');
  }

  // 2. CS Beta track: compress only truly consecutive runs so gaps are never hidden
  // (e.g. b71,b70,b61,b52 -> Beta 7.0-7.1, 6.1, 5.2).
  final betaRuns = <List<String>>[];
  List<String>? curBeta;
  for (final (tok, ver) in _csBetaOrder) {
    if (present.contains(tok)) {
      consumed.add(tok);
      (curBeta ??= []).add(ver);
    } else if (curBeta != null) {
      betaRuns.add(curBeta);
      curBeta = null;
    }
  }
  if (curBeta != null) betaRuns.add(curBeta);
  var firstBeta = true;
  for (final run in betaRuns.reversed) {
    final seg = run.length == 1 ? run.first : '${run.first}-${run.last}';
    out.add(firstBeta ? 'Beta $seg' : seg);
    firstBeta = false;
  }

  // 3. Half-Life Steam + numeric versions (compress only consecutive runs).
  if (present.contains('steam')) {
    consumed.add('steam');
    out.add('Steam');
  }
  final hlRuns = <List<String>>[];
  List<String>? curHl;
  for (final ver in _hlNumericOrder) {
    if (present.contains(ver)) {
      consumed.add(ver);
      (curHl ??= []).add(ver);
    } else if (curHl != null) {
      hlRuns.add(curHl);
      curHl = null;
    }
  }
  if (curHl != null) hlRuns.add(curHl);
  var firstHl = true;
  for (final run in hlRuns.reversed) {
    final seg = run.length == 1 ? run.first : '${run.first}-${run.last}';
    out.add(firstHl ? 'HL $seg' : seg);
    firstHl = false;
  }

  // 4. Any unknown future tokens in original order.
  for (final c in clients) {
    final low = c.trim().toLowerCase();
    if (low.isNotEmpty && !consumed.contains(low)) {
      consumed.add(low);
      out.add(wonClientLabel(low));
    }
  }
  return out.join(', ');
}

/// Multi-line tooltip text for a reHLDSWON server row showing engine version, base version, mode, joinable clients, and protocol range.
String rehldsWonTooltip(RehldsWonInfo info) {
  final lines = <String>[];
  lines.add(info.engineVersion.isNotEmpty ? 'reHLDSWON ${cleanRehldsWonEngine(info.engineVersion)}' : 'reHLDSWON');
  if (info.baseVersionNormalized.isNotEmpty) {
    lines.add('Base: ${info.baseVersionNormalized}');
  }
  if (info.modeLabel.isNotEmpty) {
    lines.add('Mode: ${info.modeLabel}');
  }
  if (info.clients.isNotEmpty) {
    lines.add('Clients: ${formatWonClientsFull(info.clients)}');
  }
  if (info.protocols.isNotEmpty) {
    final summary = formatWonProtocols(info.protocols);
    final raw = info.protocols.join(', ');
    lines.add(info.protocols.length > 3 ? 'Protocols: $summary ($raw)' : 'Protocols: $summary');
  }
  return lines.join('\n');
}

final RegExp _dupReleaseTagRx = RegExp(r'^(\d+(?:\.\d+)+)\s+\(v\1(?:\.\d+)*\)$', caseSensitive: false);
final RegExp _unknownTagRx = RegExp(r'\s*\(unknown\)\s*$', caseSensitive: false);

/// Drops redundant release tags like `1.0 (v1.0.0)` -> `1.0` and placeholder `(unknown)` suffixes like
/// `1.0 (unknown)` -> `1.0`, while preserving commit hashes like `1.1 (143e6ae)`.
String cleanRehldsWonEngine(String raw) {
  final t = raw.trim().replaceFirst(_unknownTagRx, '').trim();
  final m = _dupReleaseTagRx.firstMatch(t);
  return m != null ? m.group(1)! : t;
}

/// Prefix used by the Version filter dropdown to filter by compatible client version (e.g. `Client: CS 1.6`).
const String clientFilterPrefix = 'Client: ';

/// True when a server row with optional [rehldsWon], [proto], and [folder] accepts the client token [token].
bool serverAcceptsWonClient({
  required String token,
  RehldsWonInfo? rehldsWon,
  int proto = 0,
  String folder = '',
}) {
  final t = token.trim().toLowerCase();
  if (t.isEmpty) return true;
  if (rehldsWon != null && rehldsWon.clients.isNotEmpty) {
    return rehldsWon.clients.contains(t);
  }
  final spec = wonClientSpecs[t];
  if (spec == null) return false;
  final f = folder.trim().toLowerCase();
  if (rehldsWon != null && rehldsWon.protocols.isNotEmpty) {
    if (!rehldsWon.protocols.any(spec.protocols.contains)) return false;
  } else if (proto > 0 && !spec.protocols.contains(proto)) {
    return false;
  }
  if (spec.betaGameDir.isNotEmpty) {
    return f == spec.betaGameDir;
  }
  if (t.startsWith('cs')) {
    if (f == 'cstrike') return true;
    final ver = t.substring(2);
    return f == 'cstrk$ver' || f == 'cstrike$ver';
  }
  return true;
}

final RegExp _betaDirRx = RegExp(r'\bcstr(?:k|ike)(71|70|66|65|61|60|52|50|40|31|30)\b', caseSensitive: false);
final RegExp _betaNameRx = RegExp(r'\bbeta[ _.\-]?(7\.1|7\.0|6\.6|6\.5|6\.1|6\.0|5\.2|5\.0|4\.0|3\.1|3\.0|71|70|66|65|61|60|52|50|40|31|30)\b', caseSensitive: false);
final RegExp _betaTokenRx = RegExp(r'\bb(71|70|66|65|61|60|52|50|40|31|30)\b', caseSensitive: false);

/// Returns the CS Beta gamedir (`cstrk71`, `cstrk70`, `cstrk61`, `cstrk52`, ...) if [e] is a CS Beta client, else `''`.
String csBetaGameDirForEntry(JoinEntry e) {
  final mod = modOfLaunch(e.launchOptions).toLowerCase();
  final mm = _betaDirRx.firstMatch(mod);
  if (mm != null) return 'cstrk${mm.group(1)}';

  final blob = '${e.title} ${e.note} ${e.exe.replaceAll('/', r'\')}';
  final dm = _betaDirRx.firstMatch(blob);
  if (dm != null) return 'cstrk${dm.group(1)}';

  final nm = _betaNameRx.firstMatch(blob);
  if (nm != null) return 'cstrk${nm.group(1)!.replaceAll('.', '')}';

  final lower = blob.toLowerCase();
  if (lower.contains('counter-strike') || lower.contains('counter strike') || lower.contains('cstrike') || RegExp(r'\bcs\b').hasMatch(lower)) {
    final tm = _betaTokenRx.firstMatch(blob);
    if (tm != null) return 'cstrk${tm.group(1)}';
  }
  return '';
}

final RegExp _csRelVersionRx = RegExp(r'(?:counter[- ]?strike|cs)[ _\-]?v?(1\.(?:6|5|4|3|1|0))\b', caseSensitive: false);
final RegExp _csRelFolderRx = RegExp(r'\bcstr(?:k|ike)(1[013456])\b', caseSensitive: false);
final RegExp _anyBetaVerRx = RegExp(r'\bbeta[ _.\-]?(\d+(?:\.\d+)?)\b', caseSensitive: false);

/// Infers the `sv_won_clients` token of a local library entry (e.g. `cs16`, `cs15`, `b61`, `steam`, `1.1.1.0`), or `''`.
String wonClientTokenForEntry(Catalog c, JoinEntry e, {String Function(String exe)? exeVersion}) {
  final betaDir = csBetaGameDirForEntry(e);
  if (betaDir.isNotEmpty) return _betaDirToToken[betaDir] ?? '';

  final proto = goldProtocolOfEntry(c, e, exeVersion: exeVersion);
  final mod = modOfLaunch(e.launchOptions).toLowerCase();
  final exeNorm = e.exe.replaceAll('/', r'\').toLowerCase();
  final isSteamPath = exeNorm.contains(r'\steamapps\common\');
  final blob = '${e.title} ${e.note} $exeNorm';
  final lower = blob.toLowerCase();

  final rf = _csRelFolderRx.firstMatch('$mod $exeNorm');
  if (rf != null) return 'cs${rf.group(1)}';

  final rm = _csRelVersionRx.firstMatch(blob);
  if (rm != null) {
    final digits = rm.group(1)!.replaceAll('.', '');
    if (wonClientSpecs.containsKey('cs$digits')) return 'cs$digits';
  }

  final isCs = e.gameKey == 'counterstrike16' ||
      mod == 'cstrike' ||
      exeNorm.endsWith(r'\cstrike.exe') ||
      lower.contains('counter-strike') ||
      lower.contains('counter strike');
  if (isCs) {
    // Catch older CS Betas (e.g. Beta 2.0, Beta 1.1) so they get a distinct token (`b20`, `b11`) instead of falling through.
    final ab = _anyBetaVerRx.firstMatch(blob);
    if (ab != null) return 'b${ab.group(1)!.replaceAll('.', '')}';
    if (proto == 48 || isSteamPath || e.gameKey == 'counterstrike16') return 'cs16';
    if (proto == 46) return 'cs15';
    if (proto == 45) return 'cs13';
    if (proto == 43) return 'cs11';
    if (proto == 41 || proto == 42) return 'cs10';
    return '';
  }

  // Plain Half-Life / stock mod client
  if (!isGenericHalfLifeEntry(e)) return '';
  if (proto == 48 || isSteamPath || e.gameKey == 'halflife_steam' || e.steamAppId == 70) return 'steam';
  if (e.goldVersion.isNotEmpty && wonClientSpecs.containsKey(e.goldVersion)) return e.goldVersion;
  if (proto > 0) {
    final gv = c.goldVersion(proto).replaceAll(RegExp(r'\s*\(P\d+\)$'), '').trim();
    if (wonClientSpecs.containsKey(gv)) return gv;
  }
  return '';
}

const Set<String> _genericHlKeys = {'', 'halflife', 'halflife_steam', 'halflife_won', 'halflife_xash3d'};
const Set<String> _steamGoldSrcKeys = {'halflife_steam', 'counterstrike16', 'cs_cz', 'dod_13', 'tfc'};
const List<String> _nonGenericHlMods = [
  'counter-strike',
  'counter strike',
  'day of defeat',
  'team fortress',
  'condition zero',
  'opposing force',
  'blue shift',
  'ricochet',
  'deathmatch classic',
  'natural selection',
  'sven co-op',
  'svencoop',
];

const Map<String, String> _gameKeyLockedMod = {
  'counterstrike16': 'cstrike',
  'cs_cz': 'czero',
  'tfc': 'tfc',
  'dod_13': 'dod',
};

const List<(String, String)> _titleLockedMods = [
  ('condition zero', 'czero'),
  ('counter-strike', 'cstrike'),
  ('counter strike', 'cstrike'),
  ('day of defeat', 'dod'),
  ('team fortress', 'tfc'),
  ('opposing force', 'gearbox'),
  ('blue shift', 'bshift'),
  ('ricochet', 'ricochet'),
  ('deathmatch classic', 'dmc'),
  ('natural selection', 'ns'),
  ('sven co-op', 'svencoop'),
  ('svencoop', 'svencoop'),
];

final RegExp _csFolderRx = RegExp(r'^(?:cstr(?:k|ike)(?:\d+[a-z]?)|csbeta\d+[a-z]?|cs1\d[a-z]?)$');

/// True when [folder] names a Counter-Strike mod folder (`cstrike`, `cstrk61`, `cstrk13`, `csbeta61`, etc.).
bool isCsModFolder(String folder) {
  final f = folder.trim().toLowerCase();
  return f == 'cstrike' || _csFolderRx.hasMatch(f);
}

/// Resolves the actual local GoldSrc mod folder name under `<exeDir>` for entry [e] joining a server with
/// [serverFolder].
///
/// When [dirExists] is provided, candidate folders are verified on disk under `<exeDir>` (or `e.workDir` when
/// `e.exe` is empty) so an entry never launches with a missing `-game` folder or speculative `+setinfo _gd`.
/// When [dirExists] is null, returns only what is explicitly known from [e] (explicit `-game`, Steam/retail CS
/// `cstrike`, or non-beta [serverFolder]), never fabricating an unverified CS Beta folder name.
String resolveLocalGoldSrcMod(
  JoinEntry e, {
  String serverFolder = '',
  bool Function(String dirPath)? dirExists,
}) {
  final sf = serverFolder.trim().toLowerCase();
  final rawEntryMod = modOfLaunch(e.launchOptions).trim().toLowerCase();
  final entryMod = (rawEntryMod == 'valve' && sf.isNotEmpty && sf != 'valve') ? '' : rawEntryMod;
  final betaDir = csBetaGameDirForEntry(e);
  final exeNorm = e.exe.trim().replaceAll('/', r'\');
  final exeLow = exeNorm.toLowerCase();
  final isSteamHl = exeLow.contains(r'\steamapps\common\') && exeLow.endsWith(r'\hl.exe');
  final isRetailCs = exeLow.endsWith(r'\cstrike.exe');
  final isCsEntry = betaDir.isNotEmpty ||
      isCsModFolder(entryMod) ||
      e.gameKey == 'counterstrike16' ||
      e.steamAppId == 10 ||
      isRetailCs;
  final isCsServer = isCsModFolder(sf);
  final isSteamOrRetailCs = betaDir.isEmpty &&
      (isSteamHl || e.gameKey == 'counterstrike16' || e.steamAppId == 10 || isRetailCs);

  final exeDir = exeNorm.isNotEmpty ? pdir(exeNorm) : e.workDir.trim();
  if (dirExists != null && exeDir.isNotEmpty) {
    bool exists(String mod) => mod.isNotEmpty && dirExists(pjoin(exeDir, mod));

    // 1. Explicit `-game <entryMod>` from e.launchOptions when present on disk.
    if (entryMod.isNotEmpty && exists(entryMod)) return entryMod;

    // 2. CS Beta entries: probe non-generic server folder, logical beta folder, then `cstrike`.
    if (betaDir.isNotEmpty) {
      if (sf.isNotEmpty && sf != 'cstrike' && sf != 'valve' && exists(sf)) return sf;
      if (exists(betaDir)) return betaDir;
      if (exists('cstrike')) return 'cstrike';
    }

    // 3. Server folder directly when present on disk.
    if (sf.isNotEmpty && exists(sf)) return sf;

    // 4. Counter-Strike fallback: server uses `cstrk*`/`cstrike*` (or CS entry) and local disk has `cstrike`.
    if ((isCsServer || isCsEntry) && exists('cstrike')) return 'cstrike';

    // 5. Generic GoldSrc mod fallback: versioned server folder (e.g. `dod_beta13b`, `svencoop_48`) -> base mod (`dod`, `svencoop`).
    if (sf.isNotEmpty) {
      final base = baseGoldSrcModFolder(sf);
      if (base.isNotEmpty && base != sf && exists(base)) return base;
    }

    // 6. Plain Half-Life fallback when no server folder is given.
    if (sf.isEmpty && entryMod.isEmpty && exists('valve')) return 'valve';

    return '';
  }

  // No dirExists verification (or exe-less stub): never invent an unverified beta folder name.
  if (entryMod.isNotEmpty) return entryMod;
  if (isSteamOrRetailCs && (isCsServer || isCsEntry)) return 'cstrike';
  if (betaDir.isNotEmpty) return '';
  if (sf.isNotEmpty) return sf;
  return 'valve';
}

/// Returns the mod folder [e] is locked to (e.g. `cstrike`, `cstrk61`, `dod`, `tfc`, `czero`), or `''` if generic.
String _lockedModForEntry(JoinEntry e) {
  final launchMod = modOfLaunch(e.launchOptions).trim().toLowerCase();
  if (launchMod.isNotEmpty && launchMod != 'valve') return launchMod;
  final betaDir = csBetaGameDirForEntry(e);
  if (betaDir.isNotEmpty) return betaDir;
  final keyMod = _gameKeyLockedMod[e.gameKey];
  if (keyMod != null) return keyMod;
  final exeNorm = e.exe.replaceAll('/', r'\').toLowerCase();
  if (exeNorm.endsWith(r'\cstrike.exe')) return 'cstrike';
  final lower = '${e.title} ${e.note}'.toLowerCase();
  if (_csRelVersionRx.hasMatch(lower)) return 'cstrike';
  for (final (needle, mod) in _titleLockedMods) {
    if (lower.contains(needle)) return mod;
  }
  return '';
}

bool _entryModFitsServerFolder(JoinEntry e, String serverFolder) {
  final sf = serverFolder.trim().toLowerCase();
  if (sf.isEmpty) return true;
  final locked = _lockedModForEntry(e);
  if (locked.isEmpty) return true;
  if (locked == sf) return true;
  if (isCsModFolder(locked) && isCsModFolder(sf)) return true;
  return false;
}

/// True when [e] is a plain Half-Life executable without a specific CS release, Beta, or unrelated GoldSrc mod lock,
/// meaning it can launch a GoldSrc mod matching its protocol.
bool isGenericHalfLifeEntry(JoinEntry e) {
  if (!_genericHlKeys.contains(e.gameKey)) return false;
  if (csBetaGameDirForEntry(e).isNotEmpty) return false;
  final mod = modOfLaunch(e.launchOptions).toLowerCase();
  if (mod.isNotEmpty && mod != 'valve') return false;
  final lower = '${e.title} ${e.note}'.toLowerCase();
  if (_csRelVersionRx.hasMatch(lower)) return false;
  for (final m in _nonGenericHlMods) {
    if (lower.contains(m)) return false;
  }
  return true;
}

/// True when local library entry [e] is compatible with a server advertising [rehldsWon] (or fallback [serverProto]).
bool entryCompatibleWithRehldsWon(
  Catalog c,
  JoinEntry e, {
  required RehldsWonInfo rehldsWon,
  int serverProto = 0,
  String serverFolder = '',
  String Function(String exe)? exeVersion,
}) {
  if (e.incompatible) return false;
  final xash = isXash3dEntry(e);
  final proto = goldProtocolOfEntry(c, e, exeVersion: exeVersion);
  final Set<int> entryProtos = xash
      ? xash3dProtocolsOf(e, catalog: c)
      : (() {
          final effProto = proto > 0
              ? proto
              : ((e.steamAppId > 0 || _steamGoldSrcKeys.contains(e.gameKey)) && e.goldVersion.isEmpty ? 48 : 0);
          return effProto > 0 ? <int>{effProto} : const <int>{};
        })();
  final token = wonClientTokenForEntry(c, e, exeVersion: exeVersion);

  if (rehldsWon.clients.isNotEmpty) {
    if (token.isNotEmpty && rehldsWon.clients.contains(token)) {
      if (entryProtos.isNotEmpty && rehldsWon.protocols.isNotEmpty) {
        if (xash) {
          final specProtos = wonClientSpecs[token]?.protocols;
          return rehldsWon.protocols.any(
            (p) => entryProtos.contains(p) && (specProtos == null || specProtos.contains(p) || p == 49),
          );
        }
        return rehldsWon.protocols.any(entryProtos.contains);
      }
      return true;
    }
    // Generic hl.exe or Xash3D can only join if one of its protocols matches an advertised joinable client.
    if (isGenericHalfLifeEntry(e)) {
      final clientProtos = <int>{
        for (final t in rehldsWon.clients) ...?wonClientSpecs[t]?.protocols,
      };
      final matching = entryProtos.where(clientProtos.contains);
      if (matching.isNotEmpty) {
        return rehldsWon.protocols.isEmpty || matching.any(rehldsWon.protocols.contains);
      }
      return false;
    }
    // When sv_won_clients is explicitly advertised, any entry that did not match is incompatible.
    return false;
  }

  // When sv_won_clients is absent, reject entries locked to an unrelated mod.
  if (serverFolder.trim().isNotEmpty && !_entryModFitsServerFolder(e, serverFolder)) {
    return false;
  }

  if (rehldsWon.protocols.isNotEmpty) {
    return entryProtos.isEmpty || rehldsWon.protocols.any(entryProtos.contains);
  }
  return serverProto <= 0 || entryProtos.isEmpty || entryProtos.contains(serverProto);
}
