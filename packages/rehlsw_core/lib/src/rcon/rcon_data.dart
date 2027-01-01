/// Rcon data (12-rcon R1 to R4, R20, R21): the sets of `_rcon.yml`, command templates, the password rule, which ids can be banned.
library;

import 'dart:convert';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/ip.dart';
import '../join/join_templates.dart';
import 'rcon_parse.dart';
import 'steam_id.dart';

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
    this.banTarget = 'steam_or_guid',
  }) : _knowsStatus = knowsStatus;
  final String protocol, permBanTime, banTarget;
  final int sendInterval, banTimeMult, defaultPort;
  final bool banIp, banId, banTime, banSave, utf8;
  final bool? _knowsStatus;

  /// True when ID bans take a player name or login rather than a SteamID/GUID.
  bool get isNameBanTarget => banTarget == 'gbx_login' || banTarget == 'minecraft_name' || banTarget == 'zomboid_name';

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
      banTarget: m['BanTarget'] is String && (m['BanTarget'] as String).trim().isNotEmpty
          ? (m['BanTarget'] as String).trim().toLowerCase()
          : 'steam_or_guid',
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

final RegExp _gbxLoginRx = RegExp(r'^[A-Za-z0-9._\-]{1,64}$');
final RegExp _mcNameRx = RegExp(r'^[A-Za-z0-9_]{3,16}$');
final RegExp _numericSlotRx = RegExp(r'^\d{1,5}$');
final RegExp _steam64SlotRx = RegExp(r'^\d{15,20}$');
const Set<String> _q3ReservedKickNames = {'all', 'allbots', 'allplayers'};

/// Validates an IPv4 address, IPv6 address, or CIDR subnet (`ip/prefix`).
bool isValidRconBanIpOrCidr(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return false;
  final slash = t.indexOf('/');
  if (slash < 0) {
    return parseIPv4(t) != null || parseIPv6(t) != null;
  }
  final host = t.substring(0, slash);
  final prefixStr = t.substring(slash + 1);
  if (!RegExp(r'^\d{1,3}$').hasMatch(prefixStr)) return false;
  final prefix = int.parse(prefixStr);
  if (parseIPv4(host) != null) return prefix >= 0 && prefix <= 32;
  if (parseIPv6(host) != null) return prefix >= 0 && prefix <= 128;
  return false;
}

/// Declarative per-set ban ID target validation shared across client, link, controller, and UI dialogs.
bool isValidBanIdTarget(String target, RconSet set) {
  final t = target.trim();
  if (t.isEmpty) return false;
  switch (set.banTarget) {
    case 'gbx_login':
      return _gbxLoginRx.hasMatch(t);
    case 'minecraft_name':
      return _mcNameRx.hasMatch(t);
    case 'zomboid_name':
      return t.length <= 64 &&
          !t.contains('"') &&
          !t.contains(';') &&
          !t.contains(r'\n') &&
          !t.codeUnits.any((c) => c < 32 || c == 0x7F) &&
          rconSafe(t) == t;
    default:
      return rconBannableId(t) || SteamId.tryParse(t) != null;
  }
}

/// Strict validation for server join passwords sent via `connectpassword:set`.
/// Rejects unsafe characters (and non-Latin-1 on legacy non-UTF-8 transports) instead of silently mutating the password.
String? rconServerPasswordError(String pw, {String protocol = '', bool utf8 = true}) {
  if (pw.isEmpty) return 'Enter a server password.';
  if (pw.length > 64) return 'Server password: 64 characters at most.';
  if (pw.codeUnits.any((c) => c < 32 || c == 0x7F || c == 0x22 || c == 0x3B) ||
      pw.contains(r'\n') ||
      pw.endsWith(r'\')) {
    return 'The password must not contain quotes, semicolons, control characters, or a trailing backslash.';
  }
  if (!utf8 && pw.codeUnits.any((c) => c > 0xFF)) {
    return 'The password must use Latin-1 characters only for this game.';
  }
  if ((protocol == 'Q3' || protocol == 'QW' || protocol == 'MoHAA' || protocol == 'BF3') &&
      _rconWhitespace.hasMatch(pw)) {
    return 'The password must not contain spaces for this game.';
  }
  return null;
}

/// Immutable side-effect-free RCON command plan shared across capability gating, confirmation previews, and execution.
class RconCommandPlan {
  const RconCommandPlan(
    this.wireCommands, {
    this.preview = '',
    this.sensitive = false,
    this.allowRetry = true,
    this.bestEffortTailCount = 0,
  });

  final List<String> wireCommands;
  final String preview;
  final bool sensitive;
  final bool allowRetry;

  /// Number of trailing commands (such as a separate post-ban kick) whose logical server refusal is non-fatal
  /// once the primary mutation has already succeeded.
  final int bestEffortTailCount;

  String get displayPreview => preview.isNotEmpty ? preview : wireCommands.join('; ');
  bool get isEmpty => wireCommands.isEmpty;
  bool get isNotEmpty => wireCommands.isNotEmpty;
}

/// Supported high-level quick server admin actions.
enum RconQuickAction {
  restartRound,
  restartMap,
  endWarmup,
  friendlyFireOn,
  friendlyFireOff,
  kickAllBots,
  saveWorld,
}

/// True when the game's ban command itself disconnects matching online players so a separate follow-up `kick` is redundant.
bool rconBanAutoKicks(RconSet set, {String setKey = ''}) =>
    setKey.trim().toUpperCase() == 'MINECRAFT' || set.banTarget == 'minecraft_name';

String _frostbiteBanReason(String reason) {
  final r = rconSafe(reason);
  if (r.isEmpty) return '';
  return r.length > 80 ? r.substring(0, 80).trimRight() : r;
}

List<String> _splitRconWire(String cmd) => [
      for (final one in cmd.split(r'\n'))
        if (String.fromCharCodes(one.codeUnits.where((c) => c >= 32 || c == 9)).trim().isNotEmpty)
          String.fromCharCodes(one.codeUnits.where((c) => c >= 32 || c == 9)).trim(),
    ];

bool _isValidKickSlot(String slot, RconSet set, String proto) {
  if (slot.isEmpty) return false;
  if (proto == 'GBX') return _gbxLoginRx.hasMatch(slot);
  if (proto == 'HLL') return !_rconWhitespace.hasMatch(slot) && rconSafe(slot) == slot;
  if (proto == 'WEBRCON') return rconBannableId(slot) || (!_rconWhitespace.hasMatch(slot) && rconSafe(slot) == slot);
  if (proto == 'HL2' && !set.knowsStatus) return _steam64SlotRx.hasMatch(slot) || rconBannableId(slot);
  return _numericSlotRx.hasMatch(slot);
}

bool _isValidKickName(String name, RconSet set, String proto) {
  final safe = rconSafe(name);
  if (safe.isEmpty) return false;
  if (set.banTarget == 'minecraft_name' || set.banTarget == 'zomboid_name') {
    return isValidBanIdTarget(name, set);
  }
  if (proto == 'Q3' && _q3ReservedKickNames.contains(safe.toLowerCase())) return false;
  return true;
}

/// Side-effect-free command plan for kicking [p]. Returns null if the player cannot be safely kicked.
RconCommandPlan? planRconKick(
  RconSet set,
  RconPlayer p, {
  String reason = '',
  String protocolOverride = '',
}) {
  final proto = protocolOverride.isNotEmpty ? protocolOverride : set.protocol;
  final slot = p.slot.trim();
  final r = rconSafe(reason);
  final kickReasonTpl = set.cmd('kickreason');
  if (r.isNotEmpty && kickReasonTpl.isNotEmpty) {
    final needsSlot = kickReasonTpl.contains('<PLAYERSLOT>');
    final needsName = kickReasonTpl.contains('<PLAYERNAME>');
    if (needsSlot) {
      if (slot.isNotEmpty) {
        if (!_isValidKickSlot(slot, set, proto)) return null;
        if (needsName && !_isValidKickName(p.name, set, proto)) return null;
        final cmds = _splitRconWire(rconFill(kickReasonTpl, name: p.name, slot: slot, reason: r));
        return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));
      }
      // Empty slot falls through to kickname fallback below when available.
    } else {
      if (needsName && !_isValidKickName(p.name, set, proto)) return null;
      final cmds = _splitRconWire(rconFill(kickReasonTpl, name: p.name, slot: slot, reason: r));
      return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));
    }
  }

  final tpl = set.cmd('kick');
  if (tpl.isEmpty) return null;

  String base;
  if (tpl.contains('<PLAYERSLOT>')) {
    if (slot.isEmpty) {
      final fallbackTpl = set.cmd('kickname').isNotEmpty
          ? set.cmd('kickname')
          : (((proto == 'HL' || proto == 'HL2') && set.knowsStatus) ? 'kick "<PLAYERNAME>"' : '');
      if (fallbackTpl.isEmpty || !_isValidKickName(p.name, set, proto)) return null;
      base = rconFill(fallbackTpl, name: p.name, slot: slot);
    } else {
      if (!_isValidKickSlot(slot, set, proto)) return null;
      base = rconFill(tpl, name: p.name, slot: slot);
    }
  } else {
    if (tpl.contains('<PLAYERNAME>') && !_isValidKickName(p.name, set, proto)) return null;
    base = rconFill(tpl, name: p.name, slot: slot);
  }

  if (base.isEmpty) return null;
  var full = base;
  if (r.isNotEmpty) {
    if (proto == 'HLL' || proto == 'GBX' || proto == 'BE') {
      full = '$base $r';
    } else if (proto == 'BF3' || proto == 'WEBRCON' || ((proto == 'HL' || proto == 'HL2') && set.knowsStatus)) {
      full = '$base "$r"';
    }
  }
  final cmds = _splitRconWire(full);
  return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));
}

/// Side-effect-free command plan for banning [p]. Returns `(plan, usedId)` or null if impossible.
(RconCommandPlan, bool)? planRconBan(
  RconSet set,
  RconPlayer p,
  int minutes, {
  bool kick = false,
  bool? forceIp,
  String reason = '',
  String protocolOverride = '',
  String gameKey = '',
  bool includeWrite = true,
}) {
  if (minutes < 0 || (!set.banTime && minutes != 0)) return null;
  final proto = protocolOverride.isNotEmpty ? protocolOverride : set.protocol;
  final secs = '${minutes * set.banTimeMult}';
  final time = minutes <= 0 ? set.permBanTime : (proto == 'BF3' ? 'seconds $secs' : secs);
  final effReason = proto == 'BE' && reason.trim().isEmpty ? 'Banned via reHLSW' : reason;
  final slot = p.slot.trim();
  final pid = p.id.trim();

  final isCs2UserIdBan = gameKey.trim().toLowerCase() == 'counterstrike2' &&
      pid.isEmpty &&
      _numericSlotRx.hasMatch(slot) &&
      int.parse(slot) < 65535;
  final isPbSlotBan = proto == 'PBUCON' && pid.isEmpty && _numericSlotRx.hasMatch(slot);
  final canId = set.banId &&
      set.cmd('banid').isNotEmpty &&
      (isValidBanIdTarget(pid, set) || isPbSlotBan || isCs2UserIdBan);

  final ip = p.address.split(':').first.trim();
  final canIp = set.banIp && set.cmd('banip').isNotEmpty && parseIPv4(ip) != null;

  final useId = forceIp == null ? canId : (!forceIp && canId);
  final useIp = forceIp == null ? (!useId && canIp) : (forceIp && canIp);

  if (useId) {
    final banTargetVal = pid.isNotEmpty ? pid : slot;
    final autoKick = rconBanAutoKicks(set);
    final banKickTpl = set.cmd('banidkick');
    final canCombinedKick = kick &&
        !autoKick &&
        banKickTpl.isNotEmpty &&
        (!banKickTpl.contains('<PLAYERSLOT>') || _isValidKickSlot(slot, set, proto));
    final tpl = canCombinedKick ? banKickTpl : set.cmd('banid');
    var filled = rconFill(tpl, ban: banTargetVal, slot: slot, name: p.name, time: time, reason: effReason);
    if (proto == 'BF3' && !tpl.contains('<REASON>')) {
      final fbReason = _frostbiteBanReason(reason);
      if (fbReason.isNotEmpty) filled = '$filled "$fbReason"';
    }
    final cmds = <String>[
      ..._splitRconWire(filled),
    ];
    if (includeWrite && set.banSave && set.cmd('banidwrite').isNotEmpty) {
      cmds.addAll(_splitRconWire(set.cmd('banidwrite')));
    }
    var tailKick = 0;
    if (kick && !canCombinedKick && !autoKick) {
      if (set.cmd('kick').isNotEmpty) {
        final kp = planRconKick(set, p, reason: reason, protocolOverride: proto);
        if (kp == null) return null;
        cmds.addAll(kp.wireCommands);
        tailKick = kp.wireCommands.length;
      }
    }
    return cmds.isEmpty
        ? null
        : (RconCommandPlan(cmds, preview: cmds.join('; '), bestEffortTailCount: tailKick), true);
  }

  if (useIp) {
    final autoKick = rconBanAutoKicks(set);
    final banKickTpl = set.cmd('banipkick');
    final canCombinedKick = kick &&
        !autoKick &&
        banKickTpl.isNotEmpty &&
        (!banKickTpl.contains('<PLAYERSLOT>') || _isValidKickSlot(slot, set, proto));
    final tpl = canCombinedKick ? banKickTpl : set.cmd('banip');
    var filled = rconFill(tpl, ban: ip, slot: slot, name: p.name, time: time, reason: effReason);
    if (proto == 'BF3' && !tpl.contains('<REASON>')) {
      final fbReason = _frostbiteBanReason(reason);
      if (fbReason.isNotEmpty) filled = '$filled "$fbReason"';
    }
    final cmds = <String>[
      ..._splitRconWire(filled),
    ];
    if (includeWrite && set.banSave && set.cmd('banipwrite').isNotEmpty) {
      cmds.addAll(_splitRconWire(set.cmd('banipwrite')));
    }
    var tailKick = 0;
    if (kick && !canCombinedKick && !autoKick) {
      if (set.cmd('kick').isNotEmpty) {
        final kp = planRconKick(set, p, reason: reason, protocolOverride: proto);
        if (kp == null) return null;
        cmds.addAll(kp.wireCommands);
        tailKick = kp.wireCommands.length;
      }
    }
    return cmds.isEmpty
        ? null
        : (RconCommandPlan(cmds, preview: cmds.join('; '), bestEffortTailCount: tailKick), false);
  }

  return null;
}

/// Side-effect-free command plan for manually banning an ID/login/name or IP/CIDR.
RconCommandPlan? planRconManualBan(
  RconSet set,
  String idOrIp,
  int minutes, {
  required bool byIp,
  String reason = '',
  String protocolOverride = '',
  bool includeWrite = true,
}) {
  var target = idOrIp.trim();
  if (target.isEmpty || minutes < 0 || (!set.banTime && minutes != 0)) return null;
  final proto = protocolOverride.isNotEmpty ? protocolOverride : set.protocol;
  final tpl = byIp ? set.cmd('banip') : set.cmd('banid');
  final allowed = byIp ? set.banIp : set.banId;
  if (!allowed || tpl.isEmpty) return null;
  if (byIp) {
    if (!isValidRconBanIpOrCidr(target)) return null;
  } else {
    if (!isValidBanIdTarget(target, set)) return null;
    if (proto == 'HL' && set.banTarget == 'steam_or_guid') {
      final parsedSteam = SteamId.tryParse(target);
      if (parsedSteam != null) target = parsedSteam.steam2;
    }
  }
  final secs = '${minutes * set.banTimeMult}';
  final time = minutes == 0 ? set.permBanTime : (proto == 'BF3' ? 'seconds $secs' : secs);
  final effReason = proto == 'BE' && reason.trim().isEmpty ? 'Banned via reHLSW' : reason;
  var filled = rconFill(tpl, ban: target, time: time, reason: effReason);
  if (proto == 'BF3' && !tpl.contains('<REASON>')) {
    final fbReason = _frostbiteBanReason(reason);
    if (fbReason.isNotEmpty) filled = '$filled "$fbReason"';
  }
  final cmds = <String>[
    ..._splitRconWire(filled),
  ];
  if (includeWrite && set.banSave) {
    final w = set.cmd(byIp ? 'banipwrite' : 'banidwrite');
    if (w.isNotEmpty) cmds.addAll(_splitRconWire(w));
  }
  return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));
}

/// Side-effect-free command plan for lifting an existing [RconBan].
RconCommandPlan? planRconUnban(
  RconSet set,
  RconBan b, {
  String protocolOverride = '',
  bool includeWrite = true,
}) {
  final proto = protocolOverride.isNotEmpty ? protocolOverride : set.protocol;
  final tpl = set.cmd(b.kind == 'ID' ? 'removebanid' : 'removebanip');
  if (tpl.isEmpty) return null;
  if (proto == 'BE') {
    if (!RegExp(r'^\d+$').hasMatch(b.removeKey)) return null;
    final cmds = _splitRconWire(rconFill(tpl, ban: b.removeKey));
    return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '), allowRetry: false);
  }
  final target = b.unbanTarget.trim();
  if (target.isEmpty) return null;
  final cmds = <String>[..._splitRconWire(rconFill(tpl, ban: target))];
  if (includeWrite && set.banSave) {
    final w = set.cmd(b.kind == 'ID' ? 'banidwrite' : 'banipwrite');
    if (w.isNotEmpty) cmds.addAll(_splitRconWire(w));
  }
  return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));
}

/// Side-effect-free command plan for manually unbanning an ID/login/name or IP/CIDR (for listless games like ARK/Zomboid).
RconCommandPlan? planRconManualUnban(
  RconSet set,
  String idOrIp, {
  required bool byIp,
  String protocolOverride = '',
  bool includeWrite = true,
}) {
  final proto = protocolOverride.isNotEmpty ? protocolOverride : set.protocol;
  if (proto == 'BE') return null;
  var target = idOrIp.trim();
  if (target.isEmpty) return null;
  final tpl = set.cmd(byIp ? 'removebanip' : 'removebanid');
  if (tpl.isEmpty) return null;
  if (byIp) {
    if (!isValidRconBanIpOrCidr(target)) return null;
  } else {
    if (!isValidBanIdTarget(target, set)) return null;
    if (proto == 'HL' && set.banTarget == 'steam_or_guid') {
      final parsedSteam = SteamId.tryParse(target);
      if (parsedSteam != null) target = parsedSteam.steam2;
    }
  }
  final cmds = <String>[..._splitRconWire(rconFill(tpl, ban: target))];
  if (includeWrite && set.banSave) {
    final w = set.cmd(byIp ? 'banipwrite' : 'banidwrite');
    if (w.isNotEmpty) cmds.addAll(_splitRconWire(w));
  }
  return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));
}

/// Side-effect-free command plan for sending a server announcement (`say`).
RconCommandPlan? planRconSay(RconSet set, String text) {
  final tpl = set.cmd('say');
  final clean = text.trim();
  if (tpl.isEmpty || clean.isEmpty) return null;
  final cmds = _splitRconWire(rconFill(tpl, arg: clean));
  return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));
}

/// Side-effect-free command plan for changing map.
RconCommandPlan? planRconChangeMap(
  RconSet set,
  String map, {
  bool kickAll = false,
  String? overrideCmd,
}) {
  final cleanMap = rconSafe(map);
  if (cleanMap.isEmpty) return null;
  final ov = (overrideCmd ?? '').trim().toLowerCase();
  if (ov == 'amx_map' || ov == 'sm_map') {
    final cmd = '$ov $cleanMap';
    return RconCommandPlan([cmd], preview: cmd);
  }
  final tpl = kickAll && set.cmd('changemapkick').isNotEmpty ? set.cmd('changemapkick') : set.cmd('changemap');
  if (tpl.isEmpty) return null;
  final cmds = _splitRconWire(rconFill(tpl, arg: cleanMap));
  return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));
}

/// Side-effect-free command plan for setting or clearing the server join password (`connectpassword:set/clear`).
/// Pass `null` for [newPassword] to clear the password.
RconCommandPlan? planRconServerPassword(
  RconSet set,
  String? newPassword, {
  String protocolOverride = '',
}) {
  final proto = protocolOverride.isNotEmpty ? protocolOverride : set.protocol;
  if (newPassword == null) {
    final tpl = set.cmd('connectpassword:clear');
    if (tpl.isEmpty) return null;
    final cmds = _splitRconWire(tpl);
    return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '), sensitive: true);
  }
  final tpl = set.cmd('connectpassword:set');
  if (tpl.isEmpty) return null;
  if (rconServerPasswordError(newPassword, protocol: proto, utf8: set.utf8) != null) return null;
  final rawParts = tpl.split(r'\n');
  final wire = <String>[];
  final masked = <String>[];
  for (final part in rawParts) {
    final t = part.trim();
    if (t.isEmpty) continue;
    wire.add(t.replaceAll('<ARG>', newPassword));
    masked.add(t.replaceAll('<ARG>', '****'));
  }
  if (wire.isEmpty) return null;
  return RconCommandPlan(wire, preview: masked.join('; '), sensitive: true);
}

/// Returns the A2S/query rule cvar key tracking friendly fire for the given set/game, or null if unsupported.
String? rconFriendlyFireRuleKey(
  RconSet set, {
  String protocolOverride = '',
  String gameKey = '',
  String setKey = '',
  String folder = '',
}) {
  final proto = protocolOverride.isNotEmpty ? protocolOverride : set.protocol;
  final g = gameKey.trim().toLowerCase();
  final f = folder.trim().toLowerCase();
  final sk = setKey.trim().toUpperCase();
  if (proto == 'HL' && set.knowsStatus) return 'mp_friendlyfire';
  if (proto == 'HL2' && set.knowsStatus) {
    if (g == 'left4dead' ||
        g == 'left4dead2' ||
        g == 'l4d' ||
        g == 'l4d2' ||
        g == 'garrysmod' ||
        g == 'gmod' ||
        f == 'left4dead' ||
        f == 'left4dead2' ||
        f == 'garrysmod') {
      return null;
    }
    return 'mp_friendlyfire';
  }
  if (proto == 'Q3') {
    if (sk == 'Q2' || g == 'quake2' || g == 'alienarena') return null;
    if (sk == 'COD' || sk == 'COD2' || g == 'callofduty' || g == 'callofduty_uo' || g == 'callofduty2') {
      return 'scr_friendlyfire';
    }
    if (sk == 'COD4' ||
        g.startsWith('callofduty4') ||
        g.startsWith('callofduty_waw') ||
        g.startsWith('callofduty_mw') ||
        g.startsWith('callofduty_bo')) {
      return 'scr_team_fftype';
    }
    return 'g_friendlyfire';
  }
  if (proto == 'MoHAA') return 'g_teamdamage';
  if (proto == 'BF3') return 'friendlyfire';
  return null;
}

/// Side-effect-free command plan for capability-gated Quick Actions.
RconCommandPlan? planRconQuickAction(
  RconSet set,
  RconQuickAction action, {
  String protocolOverride = '',
  String gameKey = '',
  String setKey = '',
  String currentMap = '',
  String folder = '',
}) {
  final proto = protocolOverride.isNotEmpty ? protocolOverride : set.protocol;
  final g = gameKey.trim().toLowerCase();
  final f = folder.trim().toLowerCase();
  final sk = setKey.trim().toUpperCase();

  switch (action) {
    case RconQuickAction.saveWorld:
      final cmd = set.cmd('saveworld');
      if (cmd.isEmpty) return null;
      final cmds = _splitRconWire(cmd);
      return cmds.isEmpty ? null : RconCommandPlan(cmds, preview: cmds.join('; '));

    case RconQuickAction.restartRound:
      if (proto == 'HL' &&
          set.knowsStatus &&
          (g == 'counterstrike16' || g == 'cs_cz' || g == 'cstrike' || f == 'cstrike' || f == 'czero')) {
        return const RconCommandPlan(['sv_restart 1'], preview: 'sv_restart 1');
      }
      if (proto == 'HL2' &&
          set.knowsStatus &&
          (g == 'counterstrike2' ||
              g == 'cs_source' ||
              g == 'counterstrike_go' ||
              g == 'teamfortress2' ||
              g == 'tf2' ||
              g == 'dod_source' ||
              g == 'halflife2dm' ||
              f == 'cstrike' ||
              f == 'csgo' ||
              f == 'tf' ||
              f == 'dod' ||
              f == 'hl2mp')) {
        return const RconCommandPlan(['mp_restartgame 1'], preview: 'mp_restartgame 1');
      }
      if (proto == 'Q3' &&
          (sk == 'COD' || sk == 'COD2' || sk == 'COD4' || g.startsWith('callofduty'))) {
        return const RconCommandPlan(['fast_restart'], preview: 'fast_restart');
      }
      if (proto == 'BF3') {
        if (sk == 'BFBC2' || g == 'battlefield_bc2') {
          return const RconCommandPlan(['admin.restartRound'], preview: 'admin.restartRound');
        }
        return const RconCommandPlan(['mapList.restartRound'], preview: 'mapList.restartRound');
      }
      return null;

    case RconQuickAction.restartMap:
      if (proto == 'HL' && set.knowsStatus) {
        return const RconCommandPlan(['restart'], preview: 'restart');
      }
      if (proto == 'MoHAA') {
        return const RconCommandPlan(['restart'], preview: 'restart');
      }
      if (proto == 'Q3' && sk != 'Q2' && g != 'quake2' && g != 'alienarena') {
        return const RconCommandPlan(['map_restart'], preview: 'map_restart');
      }
      if (proto == 'GBX') {
        return const RconCommandPlan(['restart'], preview: 'restart');
      }
      if (proto == 'HL2' && set.knowsStatus) {
        final m = rconSafe(currentMap);
        if (m.isEmpty || m.toLowerCase() == '<empty>') return null;
        final cmd = 'changelevel $m';
        return RconCommandPlan([cmd], preview: cmd);
      }
      return null;

    case RconQuickAction.endWarmup:
      if (proto == 'HL2' && set.knowsStatus && (g == 'counterstrike2' || g == 'counterstrike_go')) {
        return const RconCommandPlan(['mp_warmup_end'], preview: 'mp_warmup_end');
      }
      return null;

    case RconQuickAction.friendlyFireOn || RconQuickAction.friendlyFireOff:
      final on = action == RconQuickAction.friendlyFireOn;
      final ruleKey = rconFriendlyFireRuleKey(set, protocolOverride: proto, gameKey: g, setKey: sk, folder: f);
      if (ruleKey == null) return null;
      if (proto == 'BF3') {
        final cmd = 'vars.friendlyFire ${on ? 'true' : 'false'}';
        return RconCommandPlan([cmd], preview: cmd);
      }
      final cmd = '$ruleKey ${on ? '1' : '0'}';
      return RconCommandPlan([cmd], preview: cmd);

    case RconQuickAction.kickAllBots:
      if (g == 'teamfortress2' || g == 'tf2' || (proto == 'HL2' && set.knowsStatus && f == 'tf')) {
        return const RconCommandPlan(['tf_bot_kick all'], preview: 'tf_bot_kick all');
      }
      if (g == 'counterstrike2' ||
          g == 'counterstrike_go' ||
          g == 'cs_source' ||
          g == 'cs_cz' ||
          f == 'czero' ||
          (proto == 'HL2' && set.knowsStatus && (f == 'cstrike' || f == 'csgo'))) {
        return const RconCommandPlan(['bot_kick'], preview: 'bot_kick');
      }
      return null;
  }
}
