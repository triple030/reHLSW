/// The Quake 3 family: getstatus, getinfo, colour codes, version and mode texts (02-queries q3, q3-live, q3-colours).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/int_math.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'family.dart';
import 'goldsrc.dart' show ff4;
import 'nq.dart' show NetQuakeFamily;
import 'record.dart';

final Uint8List q3GetStatus = concatBytes([ff4, latin1Bytes('getstatus\n')]);
final Uint8List q3GetInfo = concatBytes([ff4, latin1Bytes('getinfo xxx')]);

final RegExp _urtVersionRx = RegExp(r'\burt\s+(\d+(?:\.\d+)+\w?)', caseSensitive: false);
// the DarkPlaces qcstatus fields (0.8.6autobuild is 0.8.6)
final RegExp _qcVersionRx = RegExp(r'^[A-Za-z0-9_]{1,20}:(\d{1,4}(?:\.\d{1,4}){1,3})[A-Za-z0-9_.-]{0,24}:');
final RegExp _qcModeRx = RegExp(r'^([A-Za-z]{1,12}):');
/// Rule 34a: not inside a word or number, a leading v allowed, one letter after it kept when no letter or digit follows.
final RegExp _dottedVersionRx = RegExp(r'(?<![\w.])[vV]?(\d+(?:\.\d+)+(?:[a-z](?![A-Za-z0-9]))?)');
final RegExp _revVersionRx = RegExp(r'^r\d{2,6}$', caseSensitive: false);
final RegExp _digitRx = RegExp(r'\d');

/// Version of the Quake 3 family: shortversion (else the number after "urt", else the first dotted number or rNNNN revision of version) and (Pprotocol).
String q3Version(Map<String, String> kv) {
  var pr = sOf(kv, 'protocol').isNotEmpty ? sOf(kv, 'protocol') : sOf(kv, 'com_protocol');
  if (pr.length > 9) pr = pr.substring(0, 9);
  var sv = sOf(kv, 'shortversion');
  // CoD4X sends shortversion -
  if (!_digitRx.hasMatch(sv)) sv = '';
  if (sv.isEmpty) {
    final ver = sOf(kv, 'version').trim();
    var m = _urtVersionRx.firstMatch(ver);
    m ??= _dottedVersionRx.firstMatch(ver);
    if (m != null) {
      sv = m.group(1)!;
    } else if (_revVersionRx.hasMatch(ver)) {
      sv = ver;
    }
  }
  // DarkPlaces games (Xonotic) name it only in qcstatus: MODE:VERSION:...
  if (sv.isEmpty) sv = _qcVersionRx.firstMatch(sOf(kv, 'qcstatus'))?.group(1) ?? '';
  return sv.isNotEmpty
      ? (pr.isNotEmpty ? '$sv (P$pr)' : sv)
      : (pr.isNotEmpty ? 'P$pr' : '');
}

String q3ModeName(int n, String raw) {
  if (raw.isNotEmpty && tryInt(raw) == null) return raw;
  return switch (n) {
    0 => 'Free For All',
    1 => 'Tournament',
    2 => 'Single Player',
    3 => 'Team Deathmatch',
    4 => 'Capture the Flag',
    5 => 'One Flag CTF',
    6 => 'Overload',
    7 => 'Harvester',
    _ => '',
  };
}

/// True when [d] uses Quake-style caret color codes (`^0`..`^9`, `^xRGB`, `^cRGB`).
bool usesCaretColorCodes(GameDef? d) {
  if (d == null) return false;
  final fam = d.family;
  if (fam == 'q3' || fam == 'd3' || fam == 'qw' || fam == 'q2') return true;
  return d.key == 'quakelive' || d.steamApp == 282440 || d.key == 'halflife_xash3d';
}

/// The mode through the game's modes table, else the Quake 3 names; a word stays.
String q3ModeFor(GameDef d, Map<String, String> kv) {
  var raw = sOf(kv, 'g_gametype').isNotEmpty ? sOf(kv, 'g_gametype') : sOf(kv, 'gametype');
  // DarkPlaces (Xonotic) sends no g_gametype, its game type leads qcstatus (without it every server would be Free For All)
  if (raw.isEmpty) raw = _qcModeRx.firstMatch(sOf(kv, 'qcstatus'))?.group(1)?.toLowerCase() ?? '';
  raw = Q3Text.plain(raw).trim();
  if (raw.isEmpty) return '';
  final n = tryInt(raw) ?? 0;
  // rule 35b: a word not in the table stays (a mod's own game type), a number not in it gives none
  if (d.modes != null) {
    final mapped = tableMode(d, raw);
    if (mapped != raw) return mapped;
    final low = raw.toLowerCase();
    for (final e in d.modes!.entries) {
      if (e.key.toLowerCase() == low) return e.value;
    }
    return tryInt(raw) == null ? raw : '';
  }
  return q3ModeName(n, raw);
}

/// "^" and a printable character other than "^" is a colour code.
abstract final class Q3Text {
  // code units, not one letter strings: names are stripped for every row of every filter pass (05 L0); a surrogate is
  // no code (02 rule 37b: half an emoji left the text not drawable)
  static bool isCode(String t, int i) {
    if (t.codeUnitAt(i) != 0x5E || i + 1 >= t.length) return false;
    final c = t.codeUnitAt(i + 1);
    return c != 0x5E && c > 0x20 && (c < 0xD800 || c > 0xDFFF);
  }

  static bool _digit(String t, int i) => t.codeUnitAt(i) >= 0x30 && t.codeUnitAt(i) <= 0x39;

  static bool _hex(String t, int i) {
    final c = t.codeUnitAt(i) | 0x20;
    return (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66);
  }

  /// Length of the code at [i] (02 rule 37a): `^x` with 6 or 3 hex digits (ezQuake, DarkPlaces, some Quake 3 mods)
  /// 8 or 5, `^c` with 3 digits (Quake 4, rule 37c) 5, another code 2, none 0.
  static int codeLength(String t, int i) {
    if (!isCode(t, i)) return 0;
    if (t.codeUnitAt(i + 1) | 0x20 == 0x78) {
      var n = 0;
      while (n < 6 && i + 2 + n < t.length && _hex(t, i + 2 + n)) {
        n++;
      }
      if (n == 6) return 8;
      if (n >= 3) return 5;
    }
    // Quake 4: ^c and 3 digits (02 rule 37c)
    if (t.codeUnitAt(i + 1) | 0x20 == 0x63 && i + 4 < t.length && _digit(t, i + 2) && _digit(t, i + 3) && _digit(t, i + 4)) return 5;
    return 2;
  }

  static bool has(String t) {
    for (var i = t.indexOf('^'); i >= 0; i = t.indexOf('^', i + 1)) {
      if (isCode(t, i)) return true;
    }
    return false;
  }

  static String strip(String t) {
    var i = t.indexOf('^');
    if (i < 0) return t;
    final sb = StringBuffer();
    var from = 0;
    for (; i >= 0 && i < t.length; i = t.indexOf('^', i + 1)) {
      final n = codeLength(t, i);
      if (n > 0) {
        sb.write(t.substring(from, i));
        i += n - 1;
        from = i + 1;
      } else if (i == t.length - 1 && t.length > 1 && t.codeUnitAt(i - 1) != 0x5E) {
        sb.write(t.substring(from, i));
        from = t.length;
      }
    }
    if (from == 0) return t;
    sb.write(t.substring(from));
    return sb.toString();
  }

  /// The name as the Quake 3 browser draws it (02 rule 37a): a doubled code (`^^77` and the like) is cleaned once first,
  /// what is left are the colours.
  static String shown(String t) => t.contains('^^') ? strip(t) : t;

  /// The shown name without codes or control bytes: rows, details, History, titles, sorting and typing.
  static String plain(String t) => strip(shown(TextSafe.stripControls(t)));
}

bool _locked(Map<String, String> kv) =>
    iOf(kv, 'g_needpass') == 1 ||
    iOf(kv, 'needpass') == 1 ||
    iOf(kv, 'pswrd') == 1 ||
    iOf(kv, 'isPrivate') == 1 ||
    sOf(kv, 'isPrivate').trim().toLowerCase() == 'true';

/// Parses nullable Q3/CoD `sv_punkbuster` state (`true`/`false`/`null` when omitted or unknown).
bool? _q3PunkBuster(Map<String, String> kv) {
  final v = sOf(kv, 'sv_punkbuster').trim().toLowerCase();
  if (v.isEmpty) return null;
  if (v == '1' || v == 'true' || v == 'yes' || v == 'on') return true;
  if (v == '0' || v == 'false' || v == 'no' || v == 'off') return false;
  return null;
}

bool _hasQ3Header(String t, String kind) {
  final nl = t.indexOf('\n');
  var head = nl < 0 ? t : t.substring(0, nl);
  var i = 0;
  while (i < head.length && head.codeUnitAt(i) == 0xFF) {
    i++;
  }
  head = head.substring(i).trim();
  return head == kind || head.startsWith('$kind ');
}

/// Mod folder of a Quake 3 family server: fs_game, else gamename (skipping CoD and the game's own name), else game.
String _q3Folder(GameDef d, Map<String, String> kv) {
  final fs = Q3Text.plain(sOf(kv, 'fs_game')).trim();
  if (fs.isNotEmpty) return fs;
  if (!d.key.startsWith('callofduty')) {
    final gn = Q3Text.plain(sOf(kv, 'gamename')).trim();
    if (gn.isNotEmpty) {
      final gl = gn.toLowerCase();
      if (gl != d.name.toLowerCase() && gl != d.key.toLowerCase() && gl != 'darkplaces-quake') {
        return gn;
      }
    }
  }
  final g = Q3Text.plain(sOf(kv, 'game')).trim();
  if (g.isNotEmpty && g.toLowerCase() != d.name.toLowerCase()) return g;
  return '';
}

final RegExp _playerLine3 = RegExp(r'^(-?\d+)\s+(-?\d+)\s+"(.*)"');
final RegExp _playerLine4 = RegExp(r'^(-?\d+)\s+(-?\d+)\s+(-?\d+)\s+"(.*)"');
final RegExp _playerLine2 = RegExp(r'^(-?\d+)\s+"(.*)"');

/// Parses a Quake 3 statusResponse player line (3 tokens: score ping "name", 4 tokens: score ping team "name", 2 tokens: ping "name").
(String name, int score, String ping)? parseQ3PlayerLine(String ln) {
  final t = ln.trim();
  if (t.isEmpty) return null;
  var m = _playerLine3.firstMatch(t);
  if (m != null) return (m.group(3)!, TextSafe.toInt(m.group(1)), m.group(2)!);
  m = _playerLine4.firstMatch(t);
  if (m != null) return (m.group(4)!, TextSafe.toInt(m.group(1)), m.group(2)!);
  m = _playerLine2.firstMatch(t);
  if (m != null) return (m.group(2)!, 0, m.group(1)!);
  return null;
}

/// Deterministic 64-bit hex hash of sorted normalized player names when at least 2 players exist.
String q3RosterHash(List<(int, String)> players) {
  if (players.length < 2) return '';
  final names = <String>[];
  for (final (_, name) in players) {
    final norm = Q3Text.plain(name).trim().toLowerCase();
    if (norm.isNotEmpty) names.add(norm);
  }
  if (names.length < 2) return '';
  names.sort();
  var h1 = 0x811c9dc5;
  var h2 = 0x050c5d1f;
  for (final line in names) {
    for (var i = 0; i < line.length; i++) {
      final c = line.codeUnitAt(i);
      h1 = fnv32(h1, c);
      h2 = fnv32(h2, c + 0x9e);
    }
    h1 = fnv32(h1, 0x0A);
    h2 = fnv32(h2, 0xA5);
  }
  return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
}

bool _isEmptyStatus(Map<String, String> kv, int players) =>
    sOf(kv, 'sv_hostname').trim().isEmpty &&
    sOf(kv, 'hostname').trim().isEmpty &&
    sOf(kv, 'mapname').trim().isEmpty &&
    iOf(kv, 'sv_maxclients') <= 0 &&
    players <= 0;

bool _isWarforkSpec(GameDef d, int score) => (d.key == 'warfork' || d.key == 'warsow') && score == -9999;

bool _isLocalhost(String host) => host == '127.0.0.1' || host == '::1';

bool _hasBotCvars(Map<String, String> kv) =>
    iOf(kv, 'bot_minplayers') > 0 || iOf(kv, 'omnibot_enable') == 1;

final RegExp _codBotNameRx = RegExp(r'^bot\d+$', caseSensitive: false);

PlayerKind _q3RowKind(
  GameDef d, {
  required String name,
  required int score,
  required String ping,
  required String host,
}) {
  final pingInt = tryInt(ping.trim());
  if ((d.key == 'callofduty4' || d.key == 'callofduty2') && pingInt == -1 && score == 0) {
    return PlayerKind.connecting;
  }
  if (!_isWarforkSpec(d, score) && pingInt == 0 && !_isLocalhost(host)) {
    return PlayerKind.bot;
  }
  if (d.key.startsWith('callofduty') && pingInt == 999) {
    if (_codBotNameRx.hasMatch(Q3Text.plain(name).trim())) {
      return PlayerKind.bot;
    }
  }
  return PlayerKind.human;
}

/// True when live status tracking should issue a companion `getinfo` query for `g_humanplayers`.
bool usesQ3CompanionGetInfo(GameDef d) => d.key == 'callofduty4' || d.key == 'quake3';

bool _shouldQueryQ3CompanionGetInfo(GameDef d, _ParsedQ3Status parsed, String ip) {
  if (!usesQ3CompanionGetInfo(d)) return false;
  if (parsed.players.isEmpty || parsed.observedBots >= parsed.activeClients) return false;
  if (sOf(parsed.kv, 'g_humanplayers').trim().isNotEmpty) return false;
  if (d.key == 'quake3') {
    return !_isLocalhost(ip) && _hasBotCvars(parsed.kv);
  }
  return true;
}

/// Computes aggregate Q3 bot count from per-row engine bots and server cvars.
({int bots, bool botsByServer}) q3BotCount(
  Map<String, String> kv, {
  required int clients,
  required int ping0Bots,
  required bool isStatus,
  required int pingMs,
  required String host,
  int? infoHumanPlayers,
  int? infoClients,
  String? infoMap,
  int rawRowCount = -1,
}) {
  final maxClients = clients < 0 ? 0 : clients;
  final obs = isStatus ? ping0Bots.clamp(0, maxClients) : 0;
  final nonBotRows = maxClients - obs;

  int? hp;
  final hpRaw = sOf(kv, 'g_humanplayers').trim();
  if (hpRaw.isNotEmpty) {
    hp = tryInt(hpRaw);
  } else if (infoHumanPlayers != null) {
    final statusMap = Q3Text.plain(sOf(kv, 'mapname')).trim().toLowerCase();
    final iMap = (infoMap ?? '').trim().toLowerCase();
    final mapMatches = statusMap.isEmpty || iMap.isEmpty || statusMap == iMap;
    final rowTotal = rawRowCount >= 0 ? rawRowCount : maxClients;
    final rosterMatches = infoClients == null || infoClients == maxClients || infoClients == rowTotal;
    if (mapMatches && rosterMatches) {
      hp = infoHumanPlayers;
    }
  }

  final trustedHumanPlayers =
      hp != null && hp >= 0 && hp <= maxClients && (!isStatus || hp <= nonBotRows);
  final byHumanPlayers = trustedHumanPlayers ? (maxClients - hp) : 0;

  final obRaw = sOf(kv, 'omnibot_playing').trim();
  final obParsed = obRaw.isEmpty ? null : tryInt(obRaw);
  final omnibots = (obParsed != null && obParsed > 0) ? obParsed.clamp(0, maxClients) : 0;

  final bots = math.max(obs, math.max(byHumanPlayers, omnibots)).clamp(0, maxClients);
  final allPing0Remote = isStatus &&
      obs > 0 &&
      obs == maxClients &&
      (_hasBotCvars(kv) || (pingMs > 0 && !_isLocalhost(host)));
  final botsByServer = (trustedHumanPlayers && byHumanPlayers >= obs) ||
      (omnibots > 0 && omnibots >= obs) ||
      allPing0Remote;
  return (bots: bots, botsByServer: botsByServer);
}

class _ParsedQ3Status {
  const _ParsedQ3Status({
    required this.kv,
    required this.rules,
    required this.players,
    required this.activeClients,
    required this.observedBots,
  });

  final Map<String, String> kv;
  final List<(String, String)> rules;
  final List<PlayerInfo> players;
  final int activeClients;
  final int observedBots;
}

_ParsedQ3Status? _parseQ3Status(
  GameDef d,
  String text, {
  required bool includeRules,
  required String host,
}) {
  final lines = text.split('\n');
  if (lines.length < 2) return null;
  final kv = rawKeyVals(lines[1], RawText.q3);
  final players = <PlayerInfo>[];
  var observedBots = 0;
  var connecting = 0;
  for (final ln in lines.skip(2).take(1024)) {
    final pl = parseQ3PlayerLine(ln);
    if (pl == null) continue;
    final rawName = rawText(pl.$1, RawText.q3);
    final kind = _q3RowKind(d, name: rawName, score: pl.$2, ping: pl.$3, host: host);
    if (kind == PlayerKind.bot) {
      observedBots++;
    } else if (kind == PlayerKind.connecting) {
      connecting++;
    }
    players.add(PlayerInfo(rawName, pl.$2, pl.$3, kind: kind));
  }
  if (_isEmptyStatus(kv, players.length)) return null;
  final rules = includeRules
      ? <(String, String)>[
          for (final (k, v) in keyValPairs(lines[1])) (k, rawText(v, RawText.q3)),
        ]
      : const <(String, String)>[];
  return _ParsedQ3Status(
    kv: kv,
    rules: rules,
    players: players,
    activeClients: players.length - connecting,
    observedBots: observedBots,
  );
}

ServerRecord _buildQ3StatusRecord(
  GameDef d,
  _ParsedQ3Status parsed, {
  required int pingMs,
  required String host,
  required int port,
  required String resolvedHost,
  required bool includeRaw,
  int? infoHumanPlayers,
  int? infoClients,
  String? infoMap,
}) {
  final kv = parsed.kv;
  final bc = q3BotCount(
    kv,
    clients: parsed.activeClients,
    ping0Bots: parsed.observedBots,
    isStatus: true,
    pingMs: pingMs,
    host: resolvedHost,
    infoHumanPlayers: infoHumanPlayers,
    infoClients: infoClients,
    infoMap: infoMap,
    rawRowCount: parsed.players.length,
  );
  return ServerRecord(
    name: sOf(kv, 'sv_hostname').isNotEmpty ? sOf(kv, 'sv_hostname') : sOf(kv, 'hostname'),
    game: d.name,
    players: parsed.activeClients,
    max: iOf(kv, 'sv_maxclients'),
    map: Q3Text.plain(sOf(kv, 'mapname')).trim(),
    pingMs: pingMs,
    host: host,
    port: port,
    // rule 32: pswrd counts in statusResponse too
    password: _locked(kv),
    folder: _q3Folder(d, kv),
    mode: q3ModeFor(d, kv),
    bots: bc.bots,
    botsByServer: bc.botsByServer,
    version: q3Version(kv),
    raw: includeRaw ? kv : null,
    desc: includeRaw
        ? (sOf(kv, 'gamename').isNotEmpty ? sOf(kv, 'gamename') : sOf(kv, 'version'))
        : '',
    rosterHash: q3RosterHash([for (final p in parsed.players) (p.score, p.name)]),
    punkBuster: _q3PunkBuster(kv),
  );
}

class Quake3Family extends QueryFamily {
  @override
  String get name => 'q3';
  @override
  List<Uint8List> probes(GameDef d) => [d.probe == 'getinfo' ? q3GetInfo : q3GetStatus];

  /// Rule 5a: getinfo for a server silent to getstatus (Call of Duty 4 X servers answer getinfo only).
  @override
  List<Uint8List> lastProbes(GameDef d) => d.probe == 'getinfo' ? const [] : [q3GetInfo];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (d.key == 'netquake') {
      final nq = NetQuakeFamily.parsePacket(d, r, from, pingMs);
      if (nq != null) return nq;
    }
    final t = latin1Of(r);
    if (_hasQ3Header(t, 'statusResponse')) {
      final parsed = _parseQ3Status(d, t, includeRules: false, host: from.host);
      if (parsed == null) return null;
      return _buildQ3StatusRecord(
        d,
        parsed,
        pingMs: pingMs,
        host: from.host,
        port: from.port,
        resolvedHost: from.host,
        includeRaw: true,
      );
    }
    if (!_hasQ3Header(t, 'infoResponse')) return null;
    final nl = t.indexOf('\n');
    if (nl < 0) return null;
    final kv = rawKeyVals(trimEndChars(t.substring(nl + 1), '\n\x00'), RawText.q3);
    final cl = iOf(kv, 'clients');
    if (_isEmptyStatus(kv, cl)) return null;
    final hp = iOf(kv, 'hostport');
    final hasVer = sOf(kv, 'version').isNotEmpty || sOf(kv, 'shortversion').isNotEmpty || sOf(kv, 'qcstatus').isNotEmpty;
    final isIw4x = d.key == 'callofduty_mw2' || sOf(kv, 'gamename').toUpperCase().startsWith('IW4');
    final iw4xBots = isIw4x ? tryInt(sOf(kv, 'bots').trim()) : null;
    final hasIw4xBots = iw4xBots != null && iw4xBots >= 0 && iw4xBots <= 1000;
    final bc = hasIw4xBots
        ? (bots: iw4xBots, botsByServer: true)
        : q3BotCount(kv, clients: cl, ping0Bots: 0, isStatus: false, pingMs: pingMs, host: from.host);
    return ServerRecord(
      name: sOf(kv, 'hostname').isNotEmpty ? sOf(kv, 'hostname') : sOf(kv, 'sv_hostname'),
      game: d.name,
      players: cl,
      max: iOf(kv, 'sv_maxclients'),
      map: Q3Text.plain(sOf(kv, 'mapname')).trim(),
      pingMs: pingMs,
      host: from.host,
      port: hp > 0 && hp <= 65535 ? hp : from.port,
      password: _locked(kv),
      folder: _q3Folder(d, kv),
      mode: q3ModeFor(d, kv),
      bots: bc.bots,
      botsByServer: bc.botsByServer,
      playersExcludeBots: hasIw4xBots,
      version: q3Version(kv),
      raw: kv,
      desc: sOf(kv, 'gamename'),
      infoOnly: !hasVer,
      punkBuster: _q3PunkBuster(kv),
    );
  }

  @override
  Future<void> live(LiveContext c) async {
    final d = c.d, res = c.res, udp = c.udp;
    final fa = [0];
    bool isInfo(Uint8List b) {
      final s = latin1Of(b);
      return _hasQ3Header(s, 'infoResponse') && s.contains('\n');
    }

    if (d.probe == 'getinfo') {
      await udp.send(q3GetInfo);
      c.sw.restart();
      final pk2 = await collect(udp, 600, sw: c.sw, first: fa, cancel: c.cancel, isLast: isInfo);
      for (final ib in pk2) {
        if (!_hasQ3Header(latin1Of(ib), 'infoResponse')) continue;
        final inf = parseSafe(this, d, ib, c.ep, fa[0]);
        if (inf != null) {
          res.info = inf.copyWith(host: c.host, port: c.port);
          inf.raw?.forEach((k, v) => res.rules.add((k, v)));
          return;
        }
      }
      return;
    }
    await udp.send(q3GetStatus);
    c.sw.restart();
    final pk = await collect(
      udp,
      500,
      sw: c.sw,
      first: fa,
      cancel: c.cancel,
      isLast: (b) => _hasQ3Header(latin1Of(b), 'statusResponse'),
    );
    if (c.isCancelled) return;
    var ping = fa[0];
    var sawStatus = false;
    _ParsedQ3Status? parsed;
    for (final b in pk) {
      final s = latin1Of(b);
      if (_hasQ3Header(s, 'statusResponse')) {
        sawStatus = true;
        parsed = _parseQ3Status(d, s, includeRules: true, host: c.ip);
        if (parsed != null) break;
      }
    }
    if (parsed == null && sawStatus) {
      final fa2 = [0];
      await udp.send(q3GetStatus);
      c.sw.restart();
      final pk2 = await collect(
        udp,
        500,
        sw: c.sw,
        first: fa2,
        cancel: c.cancel,
        isLast: (b) => _hasQ3Header(latin1Of(b), 'statusResponse'),
      );
      if (c.isCancelled) return;
      if (fa2[0] > 0) ping = fa2[0];
      for (final b in pk2) {
        final s = latin1Of(b);
        if (_hasQ3Header(s, 'statusResponse')) {
          parsed = _parseQ3Status(d, s, includeRules: true, host: c.ip);
          if (parsed != null) break;
        }
      }
      if (parsed == null) return;
    }
    if (parsed == null) {
      fa[0] = 0;
      await udp.send(q3GetInfo);
      c.sw.restart();
      final pk2 = await collect(udp, 600, sw: c.sw, first: fa, cancel: c.cancel, isLast: isInfo);
      for (final ib in pk2) {
        if (!_hasQ3Header(latin1Of(ib), 'infoResponse')) continue;
        final inf = parseSafe(this, d, ib, c.ep, fa[0]);
        if (inf != null) {
          res.playersReceived = false;
          res.infoOnlyFallback = true;
          res.info = inf.copyWith(host: c.host, port: c.port);
          inf.raw?.forEach((k, v) => res.rules.add((k, v)));
        }
        break;
      }
      return;
    }
    int? infoHumanPlayers;
    int? infoClients;
    String? infoMap;
    if (_shouldQueryQ3CompanionGetInfo(d, parsed, c.ip) &&
        c.rules &&
        !c.isCancelled) {
      await udp.send(q3GetInfo);
      final infoPk = await collect(
        udp,
        50,
        firstMs: 250,
        cancel: c.cancel,
        isLast: isInfo,
      );
      if (!c.isCancelled) {
        for (final ib in infoPk) {
          final isText = latin1Of(ib);
          if (!_hasQ3Header(isText, 'infoResponse')) continue;
          final nl = isText.indexOf('\n');
          if (nl < 0) continue;
          final ikv = rawKeyVals(trimEndChars(isText.substring(nl + 1), '\n\x00'), RawText.q3);
          res.q3InfoKv = ikv;
          final hpRaw = sOf(ikv, 'g_humanplayers').trim();
          if (hpRaw.isNotEmpty) {
            final clRaw = sOf(ikv, 'clients').trim();
            final parsedCl = clRaw.isEmpty ? null : tryInt(clRaw);
            if (clRaw.isEmpty || parsedCl != null) {
              infoHumanPlayers = tryInt(hpRaw);
              infoClients = parsedCl;
              final mp = Q3Text.plain(sOf(ikv, 'mapname')).trim();
              infoMap = mp.isEmpty ? null : mp;
            }
          }
          break;
        }
      }
    }
    res.rules.addAll(parsed.rules);
    res.players.addAll(parsed.players);
    res.playersReceived = true;
    res.info = _buildQ3StatusRecord(
      d,
      parsed,
      pingMs: ping,
      host: c.host,
      port: c.port,
      resolvedHost: c.ip,
      includeRaw: false,
      infoHumanPlayers: infoHumanPlayers,
      infoClients: infoClients,
      infoMap: infoMap,
    );
  }
}
