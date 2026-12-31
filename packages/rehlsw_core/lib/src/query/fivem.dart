/// FiveM / Cfx.re HTTP JSON query protocol (`/dynamic.json`, `/info.json`, `/players.json`).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/json_bounded.dart';
import '../common/text.dart';
import 'family.dart';
import 'q3.dart';
import 'record.dart';

const int fivemMaxBytes = 512 * 1024, fivemTimeoutMs = 3000;

/// Parses FiveM `/dynamic.json` into a [ServerRecord].
ServerRecord? parseFiveMDynamic(GameDef d, String body, Endpoint from, int pingMs) {
  final doc = boundedJson(body, maxChars: fivemMaxBytes, maxDepth: 6);
  if (doc is! Map) return null;
  String s(String k, int max) => doc[k] is String ? TextSafe.clean(Q3Text.strip(doc[k] as String), max) : '';
  int n(String k) {
    final v = doc[k];
    if (v is int) return v;
    if (v is String) return tryInt(v) ?? 0;
    return 0;
  }

  final name = s('hostname', 160);
  if (name.isEmpty && doc['clients'] == null && doc['sv_maxclients'] == null) return null;
  return ServerRecord(
    name: name,
    game: d.name,
    players: n('clients'),
    max: n('sv_maxclients'),
    map: s('mapname', 64),
    mode: s('gametype', 64),
    pingMs: pingMs,
    host: from.host,
    port: from.port,
    queryPort: from.port,
  );
}

/// Parses FiveM `/players.json` array into [PlayerInfo] rows.
List<PlayerInfo> _parseFiveMPlayersList(List<Object?> doc) {
  final out = <PlayerInfo>[];
  for (final item in doc.take(1024)) {
    if (item is! Map) continue;
    final name = item['name'] is String ? TextSafe.clean(Q3Text.strip(item['name'] as String), 64) : '';
    final ping = item['ping'] is int ? item['ping'] as int : 0;
    if (name.isNotEmpty) out.add(PlayerInfo(name, 0, ping > 0 ? '${ping}ms' : ''));
  }
  return out;
}

List<PlayerInfo> parseFiveMPlayers(String body) {
  final doc = boundedJson(body, maxChars: fivemMaxBytes, maxDepth: 6);
  return doc is List ? _parseFiveMPlayersList(doc) : const [];
}

/// Parses FiveM `/info.json` vars and metadata into (rules, version).
(List<(String, String)>, String) parseFiveMInfo(String body) {
  final doc = boundedJson(body, maxChars: fivemMaxBytes, maxDepth: 8);
  if (doc is! Map) return (const [], '');
  final rules = <(String, String)>[];
  final ver = doc['version'] is String ? TextSafe.clean(doc['version'] as String, 64) : '';
  if (ver.isNotEmpty) rules.add(('version', ver));
  final res = doc['resources'];
  if (res is List) rules.add(('resources', '${res.length}'));
  final vars = doc['vars'];
  if (vars is Map) {
    for (final e in vars.entries.take(128)) {
      final k = TextSafe.clean('${e.key}', 64);
      final v = TextSafe.clean('${e.value}', 200);
      if (k.isNotEmpty && !k.toLowerCase().contains('banner') && !k.toLowerCase().contains('icon')) {
        rules.add((k, v));
      }
    }
  }
  return (rules, ver);
}

class FiveMFamily extends QueryFamily {
  @override
  String get name => 'fivem';

  @override
  bool get usesUdp => false;

  @override
  List<Uint8List> probes(GameDef d) => const [];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) =>
      parseFiveMDynamic(d, utf8.decode(r, allowMalformed: true), from, pingMs);

  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async {
    final t0 = env.clock.nowMs();
    final a = await env.net.httpGet(ep.host, ep.port, '/dynamic.json', maxBytes: fivemMaxBytes, timeoutMs: fivemTimeoutMs);
    if (a == null || a.status < 200 || a.status > 299) return null;
    final ms = env.clock.nowMs() - t0;
    return parseFiveMDynamic(d, utf8.decode(a.body, allowMalformed: true), ep, ms < 1 ? 1 : ms)?.cleaned();
  }

  @override
  Future<void> live(LiveContext c) async {
    final ep = Endpoint(c.ip, c.qport);
    final t0 = c.env.clock.nowMs();
    final dynResp = await c.env.net.httpGet(ep.host, ep.port, '/dynamic.json', maxBytes: fivemMaxBytes, timeoutMs: fivemTimeoutMs);
    if (dynResp == null || dynResp.status < 200 || dynResp.status > 299) return;
    final ms = c.env.clock.nowMs() - t0;
    var info = parseFiveMDynamic(c.d, utf8.decode(dynResp.body, allowMalformed: true), ep, ms < 1 ? 1 : ms);
    if (info == null) return;

    final infoResp = await c.env.net.httpGet(ep.host, ep.port, '/info.json', maxBytes: fivemMaxBytes, timeoutMs: fivemTimeoutMs);
    if (infoResp != null && infoResp.status >= 200 && infoResp.status <= 299) {
      final (rules, ver) = parseFiveMInfo(utf8.decode(infoResp.body, allowMalformed: true));
      c.res.rules.addAll(rules);
      if (ver.isNotEmpty) info = info.copyWith(version: ver);
    }

    final plResp = await c.env.net.httpGet(ep.host, ep.port, '/players.json', maxBytes: fivemMaxBytes, timeoutMs: fivemTimeoutMs);
    if (plResp != null && plResp.status >= 200 && plResp.status <= 299) {
      final plDoc = boundedJson(utf8.decode(plResp.body, allowMalformed: true), maxChars: fivemMaxBytes, maxDepth: 6);
      if (plDoc is List) {
        c.res.players = _parseFiveMPlayersList(plDoc);
        c.res.playersReceived = true;
      }
    } else if (info.players == 0) {
      c.res.playersReceived = true;
    }
    c.res.info = info.cleaned();
  }
}
