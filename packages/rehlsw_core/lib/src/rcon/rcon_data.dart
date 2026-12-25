/// Rcon data (12-rcon R1 to R4, R20, R21): the sets of `_rcon.yml`, command templates, the password rule, which ids can be banned.
library;

import 'dart:convert';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/ip.dart';
import '../join/join_templates.dart';

/// The protocols built (R2).
const Set<String> rconBuilt = {'HL', 'HL2', 'Q3', 'QW', 'D3', 'BF', 'BF2', 'BF3', 'BE', 'HLL', 'WEBRCON', 'MoHAA', 'PBUCON', 'GBX'};

/// The text of an error that ends the session: the server closed the connection (12 R18c).
const String rconLostMessage = 'The connection to the server was lost.';

class RconError implements Exception {
  const RconError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One set of `_rcon.yml` (R1).
class RconSet {
  const RconSet({
    this.protocol = '',
    this.sendInterval = 0,
    this.banIp = false,
    this.banId = false,
    this.banTime = false,
    this.banSave = false,
    this.utf8 = false,
    this.permBanTime = '',
    this.banTimeMult = 1,
    this.commands = const {},
    this.username = false,
    this.extraPort = false,
    this.defaultPort = rconDefaultExtraPort,
    bool? knowsStatus,
  }) : _knowsStatus = knowsStatus;
  final String protocol, permBanTime;
  final int sendInterval, banTimeMult, defaultPort;
  final bool banIp, banId, banTime, banSave, utf8;
  final bool? _knowsStatus;

  /// The login takes a user name too (`bUsername`, Battlefield 1942 and Vietnam).
  final bool username;

  /// The remote console listens on a port of its own, not the game port (`bExtraPort`, Battlefield 1942 and 2; R15a).
  final bool extraPort;
  final Map<String, String> commands;
  String cmd(String k) => commands[k] ?? '';
  bool get supported => rconBuilt.contains(protocol);

  /// The protocol knows `status` and `version` (R16): Battlefield, BattlEye, PunkBuster UCON and console-only Source-wire sets know neither.
  bool get knowsStatus => _knowsStatus ?? const {'HL', 'HL2', 'Q3', 'QW', 'D3', 'MoHAA'}.contains(protocol);

  static bool _b(Object? v) => v == true || v is String && (v.toLowerCase() == 'true' || v == 'yes');
  static int _i(Object? v, int dflt, int max) {
    final n = v is int ? v : int.tryParse('$v');
    return n == null || n < 0 ? dflt : (n > max ? max : n);
  }

  /// A set from the YAML map; texts bounded.
  static RconSet fromMap(Map<dynamic, dynamic> m) {
    final c = m['Command'];
    return RconSet(
      protocol: m['RconProtocol'] is String ? (m['RconProtocol'] as String).trim() : '',
      sendInterval: _i(m['SendInterval'], 0, 10000),
      banIp: _b(m['bBanIP']),
      banId: _b(m['bBanID']),
      banTime: _b(m['bBanTime']),
      banSave: _b(m['bBanSave']),
      utf8: _b(m['bUTF8']),
      username: _b(m['bUsername']),
      extraPort: _b(m['bExtraPort']),
      defaultPort: _i(m['DefaultPort'], rconDefaultExtraPort, 65535),
      knowsStatus: m.containsKey('bKnowsStatus') ? _b(m['bKnowsStatus']) : null,
      permBanTime: m['PermBanTime'] is String ? m['PermBanTime'] as String : '${m['PermBanTime'] ?? ''}',
      banTimeMult: _i(m['BanTimeMult'], 1, 1000000),
      commands: c is Map
          ? {
              for (final e in c.entries.take(64))
                if (e.key is String && e.value is String && (e.value as String).length <= 300) e.key as String: e.value as String
            }
          : const {},
    );
  }
}

/// The rcon set of a game (R1): explicit game key first, then join-template key, then Valve Steam fallback; null = no rcon.
(RconSet, String)? rconSetFor(Catalog c, GameDef? d) {
  if (d == null) return null;
  final root = c.sections['rcon'];
  if (root is! Map) return null;
  final sets = root['sets'] is Map ? root['sets'] as Map : const <dynamic, dynamic>{};
  final games = root['games'] is Map ? root['games'] as Map : const <dynamic, dynamic>{};
  final byKey = games[d.key];
  if (byKey is String) {
    if (byKey.isEmpty || byKey == 'none') return null;
    if (sets[byKey] is Map) return (RconSet.fromMap(sets[byKey] as Map), byKey);
  }
  var hk = JoinTemplates(c).rawKey(d);
  if (hk.isEmpty && (d.onlineSource.startsWith('valve:mod=') || d.onlineSource.startsWith('valve:gamedir='))) {
    hk = 'HL2';
  }
  if (hk.isEmpty) return null;
  final k = games[hk];
  if (k is String) {
    if (k.isEmpty || k == 'none') return null;
    if (sets[k] is Map) return (RconSet.fromMap(sets[k] as Map), k);
  }
  if (sets[hk] is Map) return (RconSet.fromMap(sets[hk] as Map), hk);
  return null;
}

String noRconData(String game) => 'There is no rcon data for $game.';
String notBuilt(String p) => 'Rcon protocol $p is not supported yet.';
String notSupportedPanel(String p) =>
    'Rcon protocol $p is not supported yet. Supported: GoldSrc, Source, Quake 3, QuakeWorld, id Tech 4, Battlefield 1942, Battlefield 2, Frostbite, BattlEye, Hell Let Loose, Rust WebRCON, Medal of Honor, PunkBuster UCON, TrackMania (GBX).';

/// The rcon port of a set with `bExtraPort` until one is typed (R15a).
const int rconDefaultExtraPort = 4711;

/// Per-game default RCON port for games with `bExtraPort: true` that share a generic set (e.g. `SOURCE_RCON_CONSOLE`).
const Map<String, int> rconGameDefaultPorts = {
  'hellletloose': 27015,
  'rust': 28016,
  'postscriptum': 21114,
  'squad': 21114,
  'ark': 27020,
  'ark_evolved': 27020,
  'minecraft': 25575,
  'vrising': 25575,
  'conanexiles': 25575,
  'projectzomboid': 27015,
  'sandstorm': 27015,
  'arma2': 2306,
  'arma3': 2306,
  'dayz': 2306,
  'battlefield3': 47200,
  'battlefield4': 47200,
  'battlefield_bc2': 48888,
  'trackmania_nf': 5000,
  'trackmania_uf': 5000,
  'trackmania_eswc': 5000,
};

/// The suggested default RCON port for [gameKey] and [set].
int rconDefaultPortFor(String gameKey, RconSet set) =>
    rconGameDefaultPorts[gameKey] ?? (set.defaultPort > 0 ? set.defaultPort : rconDefaultExtraPort);

/// A typed rcon port: 1 to 65535, else null (R15a).
int? rconPortOf(String s) {
  final t = s.trim();
  if (t.isEmpty || t.length > 5 || !RegExp(r'^\d+$').hasMatch(t)) return null;
  final n = int.parse(t);
  return n < 1 || n > 65535 ? null : n;
}

/// The port rule (R15a): null = fine, else the refusal (nothing is sent).
String? rconPortError(String s) => rconPortOf(s) == null ? 'Rcon port: a number from 1 to 65535.' : null;

/// Optional external/NAT address for live log (`IP` or `IP:PORT`): null = fine, else the refusal.
String? rconAdvertiseError(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  final c = t.lastIndexOf(':');
  if (c >= 0) {
    final host = t.substring(0, c);
    final port = rconPortOf(t.substring(c + 1));
    if (parseIPv4(host) != null && port != null && t.substring(c + 1).trim() == t.substring(c + 1)) return null;
    return 'Please enter an address like 192.168.1.10:27015';
  }
  if (parseIPv4(t) != null) return null;
  return 'Please enter an address like 192.168.1.10:27015';
}

/// A value inside a command: a quote becomes an apostrophe, a control character a blank, semicolons are stripped unless
/// [allowSemicolon] is true (inside quoted admin text), trimmed, and trailing backslashes are removed so they cannot
/// escape a closing quote (R3). The two characters backslash n split a command into several (R5): inside a value the
/// backslashes before an n go (a player named `x\nrcon_password y` ran a second command when the admin kicked them).
String rconSafe(String v, {bool allowSemicolon = false}) {
  var s = String.fromCharCodes(
    v.codeUnits.where((c) => allowSemicolon || c != 0x3B).map((c) => c == 0x22 ? 0x27 : (c < 32 ? 0x20 : c)),
  ).replaceAll(_splitMark, 'n').trim();
  while (s.endsWith(r'\')) {
    s = s.substring(0, s.length - 1).trimRight();
  }
  return s;
}

/// Escapes a value for safe interpolation inside a JSON string literal (such as HLL RCON JSON payloads).
String rconJsonSafe(String v) {
  final enc = jsonEncode(rconSafe(v));
  return enc.substring(1, enc.length - 1);
}

final RegExp _splitMark = RegExp(r'\\+n');
final RegExp _rconBareToken = RegExp(r'<(ARG|PLAYERNAME|PLAYERSLOT|BAN|BANTIME|REASON)>');
final RegExp _rconToken = RegExp(r'"?<(ARG|PLAYERNAME|PLAYERSLOT|BAN|BANTIME|REASON)>"?');
final RegExp _rconWhitespace = RegExp(r'\s');

/// The bytes of a command line on the wire (Latin-1): characters outside Latin-1 become `?`
/// (avoiding an encoder exception that would include the full command line and password in its message).
List<int> rconBytes(String s) => [for (final c in s.codeUnits) c > 0xFF ? 0x3F : c];

/// A template filled in a single pass (R3): substituted values are never re-scanned for placeholders.
String rconFill(
  String tpl, {
  String arg = '',
  String name = '',
  String slot = '',
  String ban = '',
  String time = '',
  String reason = '',
}) {
  String valueOf(String? key) => switch (key) {
        'ARG' => arg,
        'PLAYERNAME' => name,
        'PLAYERSLOT' => slot,
        'BAN' => ban,
        'BANTIME' => time,
        'REASON' => reason,
        _ => '',
      };
  final isJson = tpl.contains('{') && tpl.contains('}');
  if (isJson) {
    return tpl.replaceAllMapped(_rconBareToken, (m) => rconJsonSafe(valueOf(m.group(1))));
  }
  return tpl.replaceAllMapped(_rconToken, (m) {
    final whole = m.group(0)!;
    final key = m.group(1)!;
    final leadQ = whole.startsWith('"');
    final trailQ = whole.endsWith('"');
    final quoted = leadQ && trailQ;
    final safe = rconSafe(valueOf(key), allowSemicolon: quoted && key == 'ARG');
    return '${leadQ ? '"' : ''}$safe${trailQ ? '"' : ''}';
  });
}

/// The password rule (R4): null = fine, else the refusal (nothing is sent).
/// Unquoted UDP protocols (`Q3`, `QW`, `MoHAA`) also reject whitespace because the wire format is `rcon <pw> <cmd>`.
String? rconPasswordError(String pw, {String protocol = ''}) {
  if (pw.codeUnits.any((c) => c < 32 || c == 0x22)) {
    return 'The password must not contain quotes or control characters.';
  }
  if ((protocol == 'Q3' || protocol == 'QW' || protocol == 'MoHAA') &&
      (_rconWhitespace.hasMatch(pw) || pw.codeUnits.contains(0x7F))) {
    return 'The password must not contain spaces for this game.';
  }
  return null;
}

/// Ids that are no ids (R21): such a player is banned by address.
const Set<String> rconNoIds = {'STEAM_ID_LAN', 'STEAM_ID_PENDING', 'VALVE_ID_LAN', 'VALVE_ID_PENDING', 'BOT', 'HLTV'};

/// A Steam id, BattlEye/PunkBuster GUID, Frostbite `EA_` guid or CD-key hash the server can ban (R20, R21); never a LAN, pending, bot or HLTV id.
bool rconBannableId(String id) =>
    !rconNoIds.contains(id.toUpperCase()) && RegExp(r'^(STEAM_\d+:\d+:\d+|\[U:\d+:\d+\]|\d{5,20}|(?:EA_)?[0-9a-fA-F]{32})$').hasMatch(id);
