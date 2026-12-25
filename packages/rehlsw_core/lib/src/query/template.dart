/// Query templates: a protocol as data, udp, tcp or http, kv or json answers (02-queries tpl).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/json_bounded.dart';
import '../common/text.dart';
import 'family.dart';
import 'record.dart';
import 'transport.dart';

const List<String> tplFieldNames = ['name', 'map', 'players', 'max', 'password', 'mode', 'version'];
const int tplMaxAnswer = 65536, tplMaxKeys = 400, tplMaxBytes = 64;

/// \xNN \0 \n \r \t \\ resolved; null for a bad escape or more than 64 bytes.
Uint8List? tplUnescape(String? s0) {
  final s = s0 ?? '';
  final l = BytesBuilder();
  for (var i = 0; i < s.length; i++) {
    if (s[i] != r'\') {
      l.add(utf8.encode(s[i]));
    } else {
      if (++i >= s.length) return null;
      switch (s[i]) {
        case '0':
          l.addByte(0);
        case 'n':
          l.addByte(10);
        case 'r':
          l.addByte(13);
        case 't':
          l.addByte(9);
        case r'\':
          l.addByte(0x5C);
        case 'x':
          if (i + 2 >= s.length) return null;
          final h = s.substring(i + 1, i + 3);
          if (!RegExp(r'^[0-9A-Fa-f]{2}$').hasMatch(h)) return null;
          l.addByte(int.parse(h, radix: 16));
          i += 2;
        default:
          return null;
      }
    }
    if (l.length > tplMaxBytes) return null;
  }
  return l.length <= tplMaxBytes ? l.takeBytes() : null;
}

final RegExp _keyRx = RegExp(r'^[A-Za-z0-9_.\-\[\]]{1,60}$');
final RegExp _pathRx = RegExp(r'^/[A-Za-z0-9_.~/%?=&\-]{0,100}$');

/// null = ok, else the error text.
String? tplValidate(QueryTemplateDef? t) {
  if (t == null) return 'No query template.';
  if (!const ['udp', 'tcp', 'http'].contains(t.transport)) return 'transport must be udp, tcp or http.';
  if (!const ['kv', 'json'].contains(t.format)) return 'format must be kv or json.';
  if (t.transport == 'http') {
    if (t.request.contains('\n') || !_pathRx.hasMatch(t.request)) return 'For http, request is a path like /status.json';
  } else if (tplUnescape(t.request) == null) {
    return r'request: at most 64 bytes, escapes \xNN \0 \n \r \t \\ only.';
  }
  if (tplUnescape(t.header) == null) return 'header: bad escape or longer than 64 bytes.';
  if (t.portOffset < -1000 || t.portOffset > 1000) return 'port-offset must be between -1000 and 1000.';
  if (t.format == 'kv' && !const [r'\', 'nul', 'newline', ';', ',', '|', '=', '/'].contains(t.delim)) {
    return r'delimiter: \  nul  newline  ;  ,  |  =  or /';
  }
  for (final kv in t.fields.entries) {
    if (!tplFieldNames.contains(kv.key) || kv.value.contains('\n') || !_keyRx.hasMatch(kv.value)) {
      return 'bad field mapping: ${kv.key}';
    }
  }
  if (!t.fields.containsKey('name') && !t.fields.containsKey('map')) {
    return 'Map at least name or map to a field of the answer.';
  }
  if (t.masterUrl.isNotEmpty) {
    final u = Uri.tryParse(t.masterUrl);
    if (u == null ||
        !u.isAbsolute ||
        (u.scheme != 'http' && u.scheme != 'https') ||
        u.host.isEmpty ||
        t.masterUrl.length > 300 ||
        u.userInfo.isNotEmpty) {
      return 'master-url must be an http(s) address without login.';
    }
    if (t.masterPath.isNotEmpty && !RegExp(r'^[A-Za-z0-9_.\-]{1,100}$').hasMatch(t.masterPath)) {
      return 'master-path: dotted name like data.servers';
    }
  }
  return null;
}

/// The text form "key = value" per line; returns the template or the error.
(QueryTemplateDef?, String?) tplFromText(String? text) {
  var t = const QueryTemplateDef();
  final fields = <String, String>{};
  for (final raw in (text ?? '').split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line[0] == '#') continue;
    final e = line.indexOf('=');
    if (e <= 0) return (null, "Line without '=': $line");
    final k = line.substring(0, e).trim().toLowerCase();
    var v = line.substring(e + 1).trim();
    final hc = v.startsWith('#') ? 0 : v.indexOf(' #');
    if (hc >= 0) v = v.substring(0, hc).trim();
    switch (k) {
      case 'transport':
        t = t.copyWith(transport: v.toLowerCase());
      case 'request':
        t = t.copyWith(request: v);
      case 'header':
        t = t.copyWith(header: v);
      case 'format':
        t = t.copyWith(format: v.toLowerCase());
      case 'delimiter':
        final lv = v.toLowerCase();
        t = t.copyWith(delim: lv == 'nul' || lv == 'newline' ? lv : v);
      case 'master-url':
        t = t.copyWith(masterUrl: v);
      case 'master-path':
        t = t.copyWith(masterPath: v);
      case 'port-offset':
        final o = tryInt(v);
        if (o == null) return (null, 'port-offset must be a number.');
        t = t.copyWith(portOffset: o);
      default:
        if (tplFieldNames.contains(k)) {
          if (v.isNotEmpty) fields[k] = v;
        } else {
          return (null, 'Unknown key: $k');
        }
    }
  }
  t = t.copyWith(fields: fields);
  final err = tplValidate(t);
  return err == null ? (t, null) : (null, err);
}

String tplToText(QueryTemplateDef t) {
  final sb = StringBuffer('transport = ${t.transport}\nrequest = ${t.request}\nport-offset = ${t.portOffset}\n'
      'header = ${t.header}\nformat = ${t.format}\ndelimiter = ${t.delim}\n');
  for (final f in tplFieldNames) {
    sb.write('$f = ${t.fields[f] ?? ''}\n');
  }
  sb.write('master-url = ${t.masterUrl}\nmaster-path = ${t.masterPath}\n');
  return sb.toString();
}

/// The answer as a flat key/value map (kv split, or dotted json paths up to depth 4, arrays as their count).
Map<String, String> tplFlatten(QueryTemplateDef t, Uint8List? r0) {
  final res = ciMap<String>();
  var r = r0;
  if (r == null || r.isEmpty || r.length > tplMaxAnswer) return res;
  final hdr = tplUnescape(t.header) ?? Uint8List(0);
  if (hdr.isNotEmpty) {
    if (!startsWithBytes(r, hdr)) return res;
    r = Uint8List.sublistView(r, hdr.length);
  }
  if (t.format == 'json') {
    final doc = boundedJson(utf8.decode(r, allowMalformed: true), maxChars: tplMaxAnswer, maxDepth: 64);
    void walk(Object? e, String p, int depth) {
      if (depth > 4 || res.length > tplMaxKeys) return;
      if (e is Map) {
        for (final kv in e.entries) {
          walk(kv.value, p.isEmpty ? '${kv.key}' : '$p.${kv.key}', depth + 1);
        }
      } else if (e is List) {
        res[p] = '${e.length}';
      } else if (e is String) {
        res[p] = e;
      } else if (e is bool) {
        res[p] = e ? 'true' : 'false';
      } else if (e is num) {
        res[p] = '$e';
      }
    }

    if (doc != null) walk(doc, '', 0);
    return res;
  }
  final s = utf8.decode(r, allowMalformed: true);
  final dl = switch (t.delim) { 'nul' => '\x00', 'newline' => '\n', final x => x.isEmpty ? r'\' : x[0] };
  final parts = s.split(dl);
  var i = parts.isNotEmpty && parts[0].isEmpty ? 1 : 0;
  for (; i + 1 < parts.length && res.length < tplMaxKeys; i += 2) {
    final k = trimChars(parts[i], '\r\n\x00 ');
    if (k.isNotEmpty && k.length <= 60) res[k] = TextSafe.clean(trimChars(parts[i + 1], '\r\n\x00'), 200);
  }
  return res;
}

ServerRecord? tplParse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
  final t = d.family == 'tpl' ? d.query : null;
  if (t == null) return null;
  final kv = tplFlatten(t, r);
  if (kv.isEmpty) return null;
  String f(String n) {
    final k = t.fields[n];
    return k == null ? '' : (kv[k] ?? '');
  }

  int n(String x) => tryInt(f(x).trim()) ?? 0;
  final pw = f('password').trim().toLowerCase();
  if (f('name').isEmpty && f('map').isEmpty) return null;
  var gp = from.port - t.portOffset;
  if (gp < 1) gp = 1;
  if (gp > 65535) gp = 65535;
  return ServerRecord(
    name: TextSafe.clean(f('name'), 100),
    game: d.name,
    players: n('players'),
    max: n('max'),
    map: TextSafe.clean(f('map'), 60),
    pingMs: pingMs,
    host: from.host,
    port: gp,
    password: pw == '1' || pw == 'true' || pw == 'yes' || pw == 'on',
    mode: TextSafe.clean(f('mode'), 40),
    queryPort: from.port,
    version: TextSafe.clean(f('version'), 40),
  );
}

/// One query round: udp first packet, tcp until 1.2 s of silence, http GET; 3 s in all.
Future<(Uint8List?, int)> tplQuery(QueryEnv env, QueryTemplateDef t, Endpoint ep) async {
  final clock = env.clock;
  final sw = Watch(clock);
  final until = clock.nowMs() + 3000;
  if (t.transport == 'udp') {
    final req = tplUnescape(t.request) ?? Uint8List(0);
    final u = await env.net.udp(ep.host, ep.port);
    if (u == null) return (null, 0);
    try {
      await u.send(req);
      final p = await u.receive(3000);
      return (p, sw.ms);
    } finally {
      u.close();
    }
  }
  if (t.transport == 'tcp') {
    final req = tplUnescape(t.request) ?? Uint8List(0);
    final c = await env.net.tcp(ep.host, ep.port, 3000);
    if (c == null) return (null, 0);
    try {
      final conn = sw.ms;
      if (req.isNotEmpty) await c.write(req);
      final buf = BytesBuilder();
      while (buf.length < tplMaxAnswer) {
        final left = until - clock.nowMs();
        if (left <= 0) break;
        final k = await c.read(tplMaxAnswer - buf.length, left < 1200 ? left : 1200);
        if (k == null || k.isEmpty) break;
        buf.add(k);
      }
      return (buf.isEmpty ? null : buf.takeBytes(), conn);
    } finally {
      c.close();
    }
  }
  final a = await env.net.httpGet(ep.host, ep.port, t.request, maxBytes: tplMaxAnswer, timeoutMs: 3000);
  if (a == null || a.status < 200 || a.status > 299 || a.body.isEmpty) return (null, 0);
  return (a.body, sw.ms);
}

class TemplateFamily extends QueryFamily {
  @override
  String get name => 'tpl';
  @override
  bool get usesUdp => false;
  @override
  List<Uint8List> probes(GameDef d) {
    final t = d.family == 'tpl' ? d.query : null;
    if (t == null || t.transport != 'udp') return const [];
    final b = tplUnescape(t.request);
    return b != null && b.isNotEmpty ? [b] : const [];
  }

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => tplParse(d, r, from, pingMs);
  @override
  int queryPort(GameDef d, int gamePort) => gamePort + (d.query?.portOffset ?? 0);

  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async {
    final t = d.query;
    if (t != null && t.transport != 'udp') {
      final (b, ms) = await tplQuery(env, t, ep);
      if (b == null) return null;
      return parseSafe(this, d, b, ep, ms)?.copyWith(queryPort: ep.port);
    }
    return defaultProbe(this, env, d, ep);
  }

  @override
  Future<void> live(LiveContext c) async {
    final t = c.d.query;
    if (t == null) return;
    final qep = Endpoint(c.ip, c.qport);
    final (buf, ms) = await tplQuery(c.env, t, qep);
    if (buf == null) return;
    c.res.info = parseSafe(this, c.d, buf, qep, ms);
    tplFlatten(t, buf).forEach((k, v) => c.res.rules.add((k, v)));
  }
}
