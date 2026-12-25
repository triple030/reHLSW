/// GameSpy 1 (UT99, Unreal, Battlefield 1942, UT2004 and many old games): backslash key/value lists (02-queries gs1, gs1-live, ut2004).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'family.dart';
import 'list_filter.dart';
import 'native.dart';
import 'record.dart';
import 'transport.dart';
import 'ut2004.dart';

final Uint8List gs1Info = latin1Bytes(r'\info\');
final Uint8List gs1Basic = latin1Bytes(r'\basic\');
final Uint8List gs1Status = latin1Bytes(r'\status\');
final Uint8List gs1LiveInfo = latin1Bytes('\\basic\\\\info\\\\rules\\\x00');
final Uint8List gs1LivePlayers = latin1Bytes('\\players\\\x00');

final RegExp _modRx = RegExp(r'^[A-Za-z0-9_\-]{1,32}$');

final RegExp _basicName = RegExp(r'\\gamename\\([^\\]{1,64})\\');

/// The gamename of a `\basic\` answer that carries no hostname (UT 469 sends the name only there), else null; a plain
/// token of 1 to 32 (09 N54).
String? gs1BasicName(List<int> b) {
  if (b.isEmpty || b.length > 4096 || b[0] != 0x5C) return null;
  final t = latin1Of(b);
  if (t.contains(r'\hostname\')) return null;
  final n = _basicName.firstMatch(t)?.group(1)?.trim() ?? '';
  return _modRx.hasMatch(n) ? n : null;
}

final RegExp _basicVer = RegExp(r'\\gamever\\([^\\]{1,40})\\');

/// The gamever of a `\basic\` answer that carries no hostname (Medal of Honor sends it only there, 09 N49), else null.
String? gs1BasicVersion(List<int> b) {
  if (b.isEmpty || b.length > 4096 || b[0] != 0x5C) return null;
  final t = latin1Of(b);
  if (t.contains(r'\hostname\')) return null;
  final v = _basicVer.firstMatch(t)?.group(1)?.trim() ?? '';
  return v.isEmpty ? null : v;
}

/// Base GameSpy mod names that represent the unmodified game rather than a mod.
const Set<String> _gsBaseMods = {'bf1942', 'bf2', 'bf2142', 'bfvietnam'};

/// The mod folder: gameId, gamevariant, game_id, else the first of active_mods; only a plain token of 1 to 32.
String gs1Mod(Map<String, String> kv) {
  var m = sOf(kv, 'gameId').trim();
  if (m.isEmpty) m = sOf(kv, 'gamevariant').trim();
  if (m.isEmpty) m = sOf(kv, 'game_id').trim();
  if (m.isEmpty) {
    final parts = sOf(kv, 'active_mods').split(RegExp('[; ,]')).where((x) => x.isNotEmpty);
    m = parts.isEmpty ? '' : parts.first;
  }
  if (_gsBaseMods.contains(m.toLowerCase())) return '';
  return _modRx.hasMatch(m) ? m : '';
}

/// Keys a \basic\ answer carries; a packet with only these is a late answer to the probe, not the status.
// gamerevision: UT99 469
const Set<String> _basicKeys = {'gamename', 'gamever', 'gamerevision', 'minnetver', 'location', 'queryid', 'final'};

/// A GameSpy password value: 1 or True (Unreal engines), case blind, blanks around ignored (rules 44, 44a).
bool gs1Password(String v) => v.trim() == '1' || v.trim().toLowerCase() == 'true';

bool _lateProbeAnswer(String t, Uint8List? accepted, Uint8List b) {
  if (accepted != null && bytesEqual(accepted, b)) return true;
  final kv = keyVals(t);
  if (kv.isEmpty) return false;
  return kv.keys.every((k) => _basicKeys.contains(k.toLowerCase()));
}

final RegExp _perPlayer = RegExp(
    r'^(player|playername|frags|score|ping|team|teamname|deaths|kills|skill|mesh|skin|face|ngsecret|keyhash|squad)_\d+$',
    caseSensitive: false);
final RegExp _playerField = RegExp(r'\\(playername|player|frags|score|kills|ping|team|deaths)_(\d+)\\([^\\]*)', caseSensitive: false);
final RegExp _queryIdFrag = RegExp(r'\\queryid\\(\d+)\.(\d+)', caseSensitive: false);

int _gs1FragOrder(String text, int fallback) {
  final m = _queryIdFrag.firstMatch(text);
  return m != null ? (tryInt(m.group(2)) ?? fallback) : fallback;
}

/// Tracks multi-packet GameSpy 1 responses until [need] distinct `\final\` responses have all their fragments.
class _Gs1Tracker {
  _Gs1Tracker(this.need);
  final int need;
  final Map<String, Set<int>> _frags = {};
  final Map<String, int> _totals = {};
  final List<Uint8List> _singleFinals = [];
  int _plainFinals = 0;

  bool add(Uint8List b) {
    final t = latin1Of(b);
    final hasFinal = t.contains(r'\final\');
    final m = _queryIdFrag.firstMatch(t);
    if (m != null) {
      final qid = m.group(1)!;
      final frag = tryInt(m.group(2)) ?? 1;
      final seen = _frags[qid];
      if (hasFinal && frag == 1 && seen != null && seen.contains(1) && _totals[qid] == 1) {
        // Some servers hardcode queryid 1.1 on every response; count distinct payloads as separate answers.
        if (!_singleFinals.any((p) => bytesEqual(p, b))) {
          _singleFinals.add(b);
          _plainFinals++;
        }
      } else {
        final set = _frags[qid] ??= <int>{};
        set.add(frag);
        if (hasFinal) {
          if (frag == 1 && !_singleFinals.any((p) => bytesEqual(p, b))) {
            _singleFinals.add(b);
          }
          final prev = _totals[qid];
          if (prev == null || frag > prev) _totals[qid] = frag;
        }
      }
    } else if (hasFinal) {
      if (!_singleFinals.any((p) => bytesEqual(p, b))) {
        _singleFinals.add(b);
        _plainFinals++;
      }
    }
    var done = _plainFinals;
    _totals.forEach((qid, total) {
      if ((_frags[qid]?.length ?? 0) >= total) done++;
    });
    return done >= need;
  }
}

/// Medal of Honor: Allied Assault asked without a query port (or with the game port): its status on the game port
/// (rules 46, 46a).
bool mohOnGamePort(GameDef d, int port, int queryPort) => d.key == 'moh_allied' && (queryPort == 0 || queryPort == port);

/// One GameSpy 1 value (bytes as Latin-1 characters) as text, rules 94b and 44b: Unreal Engine 1 colour codes (ESC and
/// three colour characters) go before the code page guess (their bytes read as CJK otherwise); in UTF-8 text by character.
String gs1Field(String raw) {
  if (!raw.contains('')) return rawText(raw, RawText.latin1);
  if (raw.codeUnits.every((c) => c < 0x100)) {
    try {
      return cleanUtName(utf8.decode(raw.codeUnits));
    } on FormatException {
      // not UTF-8: the codes by byte
    }
  }
  return rawText(cleanUtName(raw), RawText.latin1);
}

class Gamespy1Family extends QueryFamily {
  @override
  String get name => 'gs1';
  @override
  List<Uint8List> probes(GameDef d) => utEngine(d) ? [utInfoRequest, gs1Info, gs1Basic] : [gs1Info, gs1Basic];
  @override
  int queryPort(GameDef d, int gamePort) => switch (d.key) {
        'halo' || 'haloce' || 'avp2' => gamePort,
        'kingpin' => gamePort - 10,
        'moh_pacific' || 'moh_airborne' => gamePort + 97,
        'ravenshield' => gamePort + 1000,
        'ut2003' || 'unreal2' => gamePort + 10,
        'battlefield1942' when gamePort == 14567 => 23000,
        'vietcong' when gamePort == 5425 => 15425,
        'renegade' when gamePort == 4848 => 25300,
        _ => gamePort + 1,
      };

  /// UT2004 engine games (list source ut2k4): their masters list the native query port (game port + 1), where only the
  /// engine's own query answers; GameSpy answers on game port + 10 (the LAN ports). Both are asked, both are read.
  /// Measured: 714 listed servers, GameSpy on the listed port 0 of 12, native 9 of 12.
  static bool utEngine(GameDef d) => d.onlineSource.startsWith('ut2k4');

  /// The native info answer (0x80, answer number 0): name, map, game type, players.
  static ServerRecord? utNativeInfo(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (r.length <= 30 || r[0] != 0x80 || r[4] != 0) return null;
    try {
      final rd = ByteReader(r, 18);
      final name = utString(rd), map = utString(rd), type = utString(rd);
      final np = rd.i32le(), mp = rd.i32le();
      if (np < 0 || mp < 0 || np > 4096 || mp > 4096) return null;
      return ServerRecord(
        name: cleanUtName(name),
        game: d.name,
        players: np,
        max: mp,
        map: cleanUtName(map),
        pingMs: pingMs,
        host: from.host,
        port: from.port - 1,
        mode: cleanUtName(type),
        queryPort: from.port,
      );
    } on PacketError {
      return null;
    }
  }

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (utEngine(d) && r.isNotEmpty && r[0] == 0x80) return utNativeInfo(d, r, from, pingMs);
    final t = latin1Of(r);
    if (!t.startsWith(r'\')) return null;
    final kv = keyVals(t)..updateAll((_, v) => gs1Field(v));
    if (!kv.containsKey('hostname')) return null;
    var port = iOf(kv, 'hostport');
    if (port == 0) {
      port = switch (d.key) {
        'avp2' || 'halo' || 'haloce' => from.port,
        'kingpin' => from.port + 10,
        'moh_pacific' || 'moh_airborne' => from.port - 97,
        'ravenshield' => from.port - 1000,
        'ut2003' || 'unreal2' => from.port - 10,
        _ => from.port - 1,
      };
      if (port <= 0 || port > 65535) port = from.port;
    }
    return ServerRecord(
      name: sOf(kv, 'hostname'),
      game: d.name,
      players: iOf(kv, 'numplayers'),
      max: iOf(kv, 'maxplayers'),
      map: sOf(kv, 'mapname'),
      pingMs: pingMs,
      host: from.host,
      port: port,
      // rule 44a: "True" (UT99, Unreal) or 1
      password: gs1Password(sOf(kv, 'password')),
      folder: gs1Mod(kv),
      mode: tableMode(d, sOf(kv, 'gametype')),
      queryPort: from.port,
      version: sOf(kv, 'gamever'),
      gameKey: sOf(kv, 'gamename'),
    );
  }

  /// \status\ for the password (True or 1), the mod and the version (gamever, also of a late \basic\ answer): up to 6
  /// packets, 0.5 s each, until \final\ (rule 44); the gamename too (UT99 and Unreal send it only here or in \basic\).
  static Future<(bool, String, String, String)> extra(UdpLink udp, {Uint8List? accepted}) async {
    final kv = ciMap<String>();
    var lateVer = '', lateName = '';
    await udp.send(gs1Status);
    var skipped = 0;
    for (var i = 0; i < 6 + skipped && i < 12; i++) {
      final b = await udp.receive(500);
      if (b == null) break;
      final t = latin1Of(b);
      if (skipped < 2 && _lateProbeAnswer(t, accepted, b)) {
        skipped++;
        if (lateVer.isEmpty) lateVer = sOf(keyVals(t), 'gamever');
        if (lateName.isEmpty) lateName = gs1BasicName(b) ?? '';
        continue;
      }
      keyVals(t).forEach((k, v) => kv[k] = v);
      if (t.contains(r'\final\')) break;
    }
    final v = sOf(kv, 'password'), ver = sOf(kv, 'gamever'), name = sOf(kv, 'gamename').trim();
    return (
      gs1Password(v),
      gs1Mod(kv),
      ver.isNotEmpty ? ver : lateVer,
      _modRx.hasMatch(name) ? name : lateName,
    );
  }

  /// Sends native UT2004 rules request on [udp] and reads up to 4 rule packets for ServerVersion and GamePassword.
  static Future<(String, bool)> _utNativeVersionAndPassword(UdpLink udp) async {
    var ver = '';
    var pw = false;
    var sawPw = false;
    await udp.send(utRulesRequest);
    for (var i = 0; i < 4; i++) {
      final b = await udp.receive(i == 0 ? 350 : 90);
      if (b == null) break;
      if (b.length <= 7 || b[0] != 0x80 || b[4] != 1) continue;
      for (final (rawK, rawV) in parseUtRules(b)) {
        final k = cleanUtName(rawK).toLowerCase();
        final v = cleanUtName(rawV).trim();
        if (k == 'serverversion' && v.isNotEmpty) {
          ver = v;
        } else if (k == 'gamepassword') {
          sawPw = true;
          final vl = v.toLowerCase();
          if (vl == 'true' || vl == '1') pw = true;
        }
      }
      if (ver.isNotEmpty && sawPw) break;
    }
    return (ver, pw);
  }

  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async {
    // the default probe, with the accepted packet handed to the status reader
    final udp = await env.net.udp(ep.host, ep.port);
    if (udp == null) return null;
    try {
      final sw = Watch(env.clock);
      for (final p in probes(d)) {
        await udp.send(p);
      }
      sw.restart();
      for (var i = 0; i < probeReads; i++) {
        final buf = await udp.receive(probeWaitMs);
        if (buf == null) {
          if (i > 0) return null;
          for (final p in probes(d)) {
            await udp.send(p);
          }
          sw.restart();
          continue;
        }
        var f = parseSafe(this, d, buf, ep, sw.ms);
        if (f == null) continue;
        f = f.copyWith(queryPort: ep.port);
        // Native UT2004 answer: fetch rules on the same socket to populate ServerVersion and GamePassword.
        if (buf.isNotEmpty && buf[0] == 0x80) {
          final (utVer, utPw) = await _utNativeVersionAndPassword(udp);
          f = f.copyWith(
            version: utVer.isNotEmpty ? utVer : f.version,
            password: f.password || utPw,
          ).cleaned();
          return listKeeps(env.catalog, d, f) ? f : null;
        }
        final (pw, mod, ver, gn) = await extra(udp, accepted: buf);
        f = f
            .copyWith(
                password: f.password || pw,
                folder: f.folder.isNotEmpty ? f.folder : mod,
                version: f.version.isNotEmpty ? f.version : ver,
                gameKey: f.gameKey.isNotEmpty ? f.gameKey : gn)
            .cleaned();
        return listKeeps(env.catalog, d, f) ? f : null;
      }
      return null;
    } finally {
      udp.close();
    }
  }

  @override
  Future<void> live(LiveContext c) async {
    final d = c.d, res = c.res;
    if (mohOnGamePort(d, c.port, c.queryPortArg)) {
      final na = await nativeQuery(c.env, nativeFamilies['moh']!, d, Endpoint(c.ip, c.port));
      if (na != null) {
        res.info = na.info;
        res.players = na.players;
        res.rules = na.rules;
        return;
      }
    }
    if (d.onlineSource.startsWith('ut2k4')) {
      await _ut2004(c);
      return;
    }
    await _gamespyLive(c);
  }

  /// The GameSpy 1 details on the query port: info, rules and players.
  Future<void> _gamespyLive(LiveContext c) async {
    final d = c.d, res = c.res;
    await c.udp.send(gs1LiveInfo);
    await c.udp.send(gs1LivePlayers);
    final fa = [0];
    final tracker = _Gs1Tracker(2);
    final pk = await collect(c.udp, 700, sw: c.sw, first: fa, cancel: c.cancel, isLast: tracker.add);
    final indexed = [for (var i = 0; i < pk.length; i++) (i, latin1Of(pk[i]))];
    indexed.sort((a, b) {
      final c = _gs1FragOrder(a.$2, 1000 + a.$1).compareTo(_gs1FragOrder(b.$2, 1000 + b.$1));
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    final texts = [for (final x in indexed) x.$2];
    final all = texts.join();
    for (final t in texts) {
      if (t.contains(r'\hostname\')) {
        // rule 91: the query port it was asked on (the parser sees the game port address)
        res.info = parseSafe(this, d, latin1Bytes(t), c.ep, fa[0])?.copyWith(queryPort: c.qport);
        break;
      }
    }
    final seen = <String>{};
    for (final t in texts) {
      final parts = t.split(r'\');
      for (var i = 1; i + 1 < parts.length && res.rules.length < 512; i += 2) {
        final k = parts[i];
        if (k == 'queryid' || k == 'final' || _perPlayer.hasMatch(k) || !seen.add(k.toLowerCase())) continue;
        res.rules.add((k, gs1Field(parts[i + 1])));
      }
    }
    final dict = <int, ({String name, int score, String ping, String team, int? deaths})>{};
    for (final m in _playerField.allMatches(all)) {
      final i = tryInt(m.group(2));
      if (i == null || i < 0 || i > 4096) continue;
      final e = dict[i] ?? (name: '', score: 0, ping: '', team: '', deaths: null);
      final v = gs1Field(m.group(3)!);
      dict[i] = switch (m.group(1)!.toLowerCase()) {
        'player' || 'playername' => (name: v, score: e.score, ping: e.ping, team: e.team, deaths: e.deaths),
        'frags' || 'score' || 'kills' => (name: e.name, score: tryInt(v) ?? 0, ping: e.ping, team: e.team, deaths: e.deaths),
        'team' => (name: e.name, score: e.score, ping: e.ping, team: v, deaths: e.deaths),
        'deaths' => (name: e.name, score: e.score, ping: e.ping, team: e.team, deaths: tryInt(v)),
        _ => (name: e.name, score: e.score, ping: v, team: e.team, deaths: e.deaths),
      };
    }
    final keys = dict.keys.toList()..sort();
    for (final k in keys) {
      final p = dict[k]!;
      // 02 rule 45: team as sent (UT: 0 to 3, 255 none; named in the app), deaths a number
      if (p.name.isNotEmpty) res.players.add(PlayerInfo(p.name, p.score, p.ping, team: p.team, deaths: p.deaths));
    }
    // rule 44a: the password key may come in another packet than the host name
    if (res.info != null && gs1Password(res.rule('password') ?? '')) res.info = res.info!.copyWith(password: true);
  }

  /// UT2004 engine games: native info and rules on game port + 1; GameSpy keys from another given query port.
  Future<void> _ut2004(LiveContext c) async {
    final res = c.res;
    final nat = await c.env.net.udp(c.ip, c.port + 1);
    if (nat == null) return;
    final unreg = c.cancel?.onCancel(nat.close);
    try {
      if (c.qport != c.port + 1 && c.queryPortArg > 0) {
        await c.udp.send(gs1Status);
        final statusTracker = _Gs1Tracker(1);
        final gk = await collect(c.udp, 500, cancel: c.cancel, isLast: statusTracker.add);
        final gt = [for (final b in gk) if (b.isNotEmpty && b[0] == 0x5C) latin1Of(b)].join();
        final gp = gt.split(r'\');
        for (var i = 1; i + 1 < gp.length && res.rules.length < 512; i += 2) {
          if (gp[i] != 'queryid' && gp[i] != 'final') res.rules.add((gp[i], gp[i + 1]));
        }
      }
      if (c.isCancelled) return;
      await nat.send(utInfoRequest);
      final fa = [0];
      final pk = await collect(
        nat,
        400,
        sw: c.sw,
        first: fa,
        cancel: c.cancel,
        isLast: (x) => x.length > 30 && x[0] == 0x80,
      );
      Uint8List? dd;
      for (final x in pk) {
        if (x.length > 30 && x[0] == 0x80) {
          dd = x;
          break;
        }
      }
      if (dd == null) {
        // 06 S9a: the native port stays silent; fall back to GameSpy 1 live query on the query port
        if (c.qport > 0) {
          res.rules.clear();
          await _gamespyLive(c);
        }
        return;
      }
      try {
        final rd = ByteReader(dd, 18);
        final name = utString(rd), map = utString(rd), type = utString(rd);
        final np = rd.i32le().clamp(0, 10000), mp = rd.i32le().clamp(0, 10000);
        res.info = ServerRecord(
          name: cleanUtName(name),
          game: c.d.name,
          players: np,
          max: mp,
          map: cleanUtName(map),
          pingMs: fa[0],
          host: c.host,
          port: c.port,
          mode: cleanUtName(type),
          queryPort: c.qport,
        );
        if (!res.rules.any((kv) => kv.$1 == 'gametype')) res.rules.add(('gametype', cleanUtName(type)));
      } on PacketError {
        return;
      }
      if (c.isCancelled) return;
      await nat.send(utRulesRequest);
      final rk = await collect(nat, 600, cancel: c.cancel);
      final kvs = <(String, String)>[];
      final seenRule = <String>{};
      final muts = <String>[];
      final seenMut = <String>{};
      for (final x in rk) {
        if (x.length <= 7 || x[0] != 0x80 || x[4] != 1) continue;
        for (final pair in parseUtRules(x)) {
          final k = cleanUtName(pair.$1), v = cleanUtName(pair.$2);
          if (k.toLowerCase() == 'mutator') {
            if (v.isNotEmpty && seenMut.add(v.toLowerCase())) {
              kvs.add((k, v));
              muts.add(v);
            }
          } else if (seenRule.add(k.toLowerCase())) {
            kvs.add((k, v));
          }
        }
      }
      if (kvs.isNotEmpty) {
        res.rules.addAll(kvs);
        final sv = kvs.where((kv) => kv.$1.toLowerCase() == 'serverversion').map((kv) => kv.$2).firstOrNull;
        if (sv != null && sv.isNotEmpty) res.info = res.info!.copyWith(version: sv);
        // the lock as in the list (a real UT2004 3369 server sends it)
        final gp = kvs.where((kv) => kv.$1.toLowerCase() == 'gamepassword').map((kv) => kv.$2).firstOrNull;
        if (gp != null && gs1Password(gp)) res.info = res.info!.copyWith(password: true);
        final upperMuts = kvs.where((kv) => kv.$1 == 'Mutator').map((kv) => kv.$2).toList();
        if (upperMuts.isNotEmpty) res.rules.add(('mutators', upperMuts.join(', ')));
      }
      if (c.isCancelled) return;
      // the players (the native answer, several packets)
      await nat.send(utPlayersRequest);
      final seen = <String>{};
      for (final x in await collect(nat, 600, cancel: c.cancel)) {
        for (final p in parseUtPlayers(x)) {
          if (res.players.length < utMaxPlayers && seen.add('${p.$1}|${p.$2}|${p.$3}')) res.players.add(PlayerInfo(p.$1, p.$2, '${p.$3}'));
        }
      }
    } finally {
      unreg?.call();
      nat.close();
    }
  }
}
