/// Master readers over HTTPS (03-masters): Xash3D FWGS, Plutonium, 333networks, MTA:SA, NWN EE, OpenRA; the listed servers are probed.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import '../catalog/game_def.dart';
import '../common/debug_log.dart';
import '../common/ip.dart' show isOwnNetwork;
import '../common/json_bounded.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import '../join/join_args.dart' show safeJoinHost;
import '../join/join_templates.dart' show validSs14JoinUrl, validWardogsJoinUrl;
import '../query/bulk.dart';
import '../query/family.dart';
import '../query/nwn.dart';
import '../query/q3.dart';
import '../query/queries.dart';
import '../query/record.dart';
import '../query/transport.dart';
import 'https_live.dart';
import 'lists.dart';
import 'udp_master.dart';

/// What a reader gives: the rows and a short note for the user when it got nothing.
class MasterResult {
  const MasterResult(this.rows, [this.note = '', this.unprobedKeys = const <String>{}]);
  final List<ServerRecord> rows;
  final String note;

  /// Lowercased `host:port` keys of mega-feed rows intentionally not probed during the initial scan.
  final Set<String> unprobedKeys;
}

/// How a reader runs: [collect] = backend mode (the master answer only, no server is asked); [limit] rows at most.
class MasterRun {
  const MasterRun({this.collect = false, this.limit = 100000, this.progress, this.listed, this.found, this.cancelled});
  final bool collect;
  final int limit;

  /// Servers asked and answered while the listed servers are asked.
  final ProbeProgress? progress;

  /// 05 L0 streaming: the rows of a source list as soon as it is there (fields the source has), then each answer.
  final ListSink? listed;
  final RowSink? found;

  /// Optional cancellation check polled while probing.
  final bool Function()? cancelled;
}

/// The part of a source after its kind ("xash:valve" -> "valve").
String sourceArg(String source) {
  final i = source.indexOf(':');
  return i < 0 ? '' : source.substring(i + 1);
}

/// Rows of listed addresses before any answer (05 L0 streaming): the address only, asked on it.
List<ServerRecord> pendingRows(GameDef d, Iterable<Endpoint> eps) => [
      for (final e in eps) ServerRecord(name: '', game: d.name, players: 0, max: 0, map: '', pingMs: 0, host: e.host, port: e.port, queryPort: e.port),
    ];

/// The listed servers asked with the game's query (rule 4): targets only (rule 56), [limit] at most; nothing in backend mode.
Future<List<ServerRecord>> probeListed(
  QueryEnv env,
  GameDef d,
  Iterable<Endpoint> eps,
  MasterRun run, {
  Set<Endpoint>? emptyEps,
}) async {
  if (run.collect || (run.cancelled?.call() ?? false)) return [];
  final all = targets(eps).take(run.limit).toList();
  if (all.isEmpty) return [];
  return probeList(
    Queries(env),
    d,
    all,
    progress: run.progress,
    found: run.found,
    cancelled: run.cancelled,
    emptyEps: emptyEps,
  );
}

/// Fetches an HTTPS master URL and logs status/bytes/ms when [DebugLog.enabled].
Future<HttpAnswer?> _masterGet(
  QueryEnv env,
  GameDef d,
  String source,
  String url, {
  required int maxBytes,
  required int timeoutMs,
  Map<String, String>? headers,
}) async {
  final startMs = DebugLog.enabled ? env.clock.nowMs() : 0;
  try {
    final ans = await env.net.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
    if (DebugLog.enabled) {
      final ms = env.clock.nowMs() - startMs;
      if (ans == null) {
        DebugLog.log('master', 'http game=${d.key} source=$source status=no_answer bytes=0 ms=$ms');
      } else {
        DebugLog.log('master', 'http game=${d.key} source=$source status=${ans.status} bytes=${ans.body.length} ms=$ms');
      }
    }
    return ans;
  } on Object catch (e) {
    if (DebugLog.enabled) {
      DebugLog.log('master', 'http game=${d.key} source=$source status=err bytes=0 ms=${env.clock.nowMs() - startMs} err=$e');
    }
    rethrow;
  }
}

/// The first https address of a master list of the catalog, else [dflt].
String _listUrl(QueryEnv env, String list, String dflt) {
  for (final u in env.catalog.masterLists[list] ?? const <String>[]) {
    if (u.startsWith('https://')) return u;
  }
  return dflt;
}

/// True when [host] refers to localhost or an own/private network address.
bool isOwnMasterHost(String host) {
  var h = host.toLowerCase();
  while (h.endsWith('.')) {
    h = h.substring(0, h.length - 1);
  }
  return h.isEmpty || h == 'localhost' || h.endsWith('.localhost') || isOwnNetwork(h);
}

bool _https(String url) {
  final u = Uri.tryParse(url);
  return u != null && u.scheme == 'https' && u.host.isNotEmpty && u.userInfo.isEmpty && !isOwnMasterHost(u.host);
}

// Xash3D FWGS (rule 36).

const String xashBase = 'https://raw.githubusercontent.com/FWGS/server-list/gh-pages/v1/';
final RegExp _xashDir = RegExp(r'^[a-z0-9_]{1,32}$'), _xashHost = RegExp(r'^[A-Za-z0-9.\-]{1,100}$');
final RegExp _wsRx = RegExp(r'\s+'), _portDigitsRx = RegExp(r'^\d{1,5}$');
final RegExp _json333GameRx = RegExp(r'^[A-Za-z0-9_\-]{1,40}$');
final RegExp _ddnetAddrRx = RegExp(r'^tw-0\.([67])\+udp://(\d{1,3}(?:\.\d{1,3}){3}):(\d{1,5})$');
const int xashFileMax = 999999, xashIndexLines = 200, xashDirs = 32, xashLines = 10000, xashNames = 64;

Future<MasterResult> xashMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final dir = sourceArg(source);
  if (dir != '*' && !_xashDir.hasMatch(dir)) return const MasterResult([], 'The Xash list needs a game folder (xash:valve) or xash:*.');
  var base = _listUrl(env, 'xash', xashBase);
  if (!base.endsWith('/')) base = '$base/';
  if (!_https(base)) return const MasterResult([], 'The Xash list address must be https.');
  Future<String?> read(String path) async {
    final a = await env.net.getUrl('$base$path', maxBytes: xashFileMax, timeoutMs: 15000);
    if (a == null || a.status < 200 || a.status > 299) return null;
    return ascii.decode(a.body, allowInvalid: true);
  }

  final dirs = <String>[];
  if (dir == '*') {
    final idx = await read('gamedirs');
    if (idx == null) return const MasterResult([], 'The Xash list could not be read.');
    for (final line in idx.split('\n').take(xashIndexLines)) {
      final w = line.trim().split(_wsRx).where((x) => x.isNotEmpty).toList();
      if (w.isEmpty || w[0].startsWith('#') || !_xashDir.hasMatch(w[0]) || (w.length >= 3 && w[2] == '0')) continue;
      if (dirs.length < xashDirs) dirs.add(w[0]);
    }
  } else {
    dirs.add(dir);
  }
  if (run.cancelled?.call() ?? false) return const MasterResult([]);
  final eps = <Endpoint>[];
  final toResolve = <(String, int)>[];
  final texts = await Future.wait([for (final x in dirs) read('servers/$x')]);
  if (run.cancelled?.call() ?? false) return const MasterResult([]);
  for (final text in texts) {
    if (text == null) continue;
    for (final line in text.split('\n').take(xashLines)) {
      final p = line.trim().split(_wsRx).where((x) => x.isNotEmpty).toList();
      if (p.length < 2 || (p[0] != 'ip' && p[0] != 'gs')) continue;
      final a = p[1];
      final c = a.lastIndexOf(':');
      final host = c > 0 ? a.substring(0, c) : a;
      final port = c > 0 ? (_portDigitsRx.hasMatch(a.substring(c + 1)) ? int.parse(a.substring(c + 1)) : -1) : 27015;
      if (port < 1 || port > 65535 || host.length > 100) continue;
      if (v4Bytes(host) != null) {
        eps.add(Endpoint(host, port));
        continue;
      }
      if (host.contains(':') || host.contains('[')) continue;
      if (toResolve.length >= xashNames || !_xashHost.hasMatch(host)) continue;
      toResolve.add((host, port));
    }
  }
  if (toResolve.isNotEmpty && !(run.cancelled?.call() ?? false)) {
    final resolveDeadline = env.clock.nowMs() + 10000;
    var next = 0;
    Future<void> resolveWorker() async {
      while (next < toResolve.length && !(run.cancelled?.call() ?? false)) {
        final left = resolveDeadline - env.clock.nowMs();
        if (left <= 0) break;
        final (host, port) = toResolve[next++];
        final timeout = left < 3000 ? left : 3000;
        final ip = await env.net.resolve(host, timeout);
        if (run.cancelled?.call() ?? false) break;
        if (ip != null && v4Bytes(ip) != null) eps.add(Endpoint(ip, port));
      }
    }

    const resolveParallel = 8;
    final workers = toResolve.length < resolveParallel ? toResolve.length : resolveParallel;
    await Future.wait([for (var i = 0; i < workers; i++) resolveWorker()]);
  }
  if (run.cancelled?.call() ?? false) return const MasterResult([]);
  if (eps.isEmpty) return const MasterResult([], 'The Xash list has no servers of this game right now.');
  final rows = await probeListed(env, d, eps.toSet(), run);
  return MasterResult(rows, rows.isEmpty ? 'The list named servers but none answered.' : '');
}

// TribesNext (Tribes 2, rule 37a).

const int tribesNextMax = 65536, tribesNextLines = 2000;

/// One `ip:port` a line; public IPv4 only, at most [tribesNextLines] lines.
List<Endpoint> parseTribesNext(String text) {
  final out = <Endpoint>[];
  for (final line in text.split('\n').take(tribesNextLines)) {
    final t = line.trim();
    final c = t.lastIndexOf(':');
    if (c <= 0) continue;
    final ip = t.substring(0, c), port = int.tryParse(t.substring(c + 1));
    if (v4Bytes(ip) != null && publicV4(ip) && port != null && port > 0 && port < 65536) out.add(Endpoint(ip, port));
  }
  return out;
}

/// The TribesNext list of `t2m:HOST`: HTTPS GET /list, the servers asked with the game's query.
Future<MasterResult> tribesNextMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final host = sourceArg(source);
  final url = 'https://$host/list';
  if (!_xashHost.hasMatch(host) || !_https(url)) return const MasterResult([], 'The TribesNext list needs a host (t2m:master.tribesnext.com).');
  final a = await env.net.getUrl(url, maxBytes: tribesNextMax, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The TribesNext list could not be read.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The TribesNext list answered ${a.status}.');
  final eps = parseTribesNext(ascii.decode(a.body, allowInvalid: true));
  if (eps.isEmpty) return const MasterResult([], 'The TribesNext list has no servers right now.');
  if (!run.collect) run.listed?.call(pendingRows(d, eps));
  final rows = await probeListed(env, d, eps, run);
  return MasterResult(rows, rows.isEmpty ? 'The list named servers but none answered.' : '');
}

// Plutonium (rule 37).

const String plutoniumUrl = 'https://plutonium.pw/api/servers';

final RegExp _bareProtoVerRx = RegExp(r'^P\d+$');

ServerRecord _enrichJsonVersion(ServerRecord live, Map<String, ServerRecord> byAddr) {
  final lver = live.version.trim();
  if (lver.isNotEmpty && !_bareProtoVerRx.hasMatch(lver)) return live;
  final qp = live.queryPort > 0 ? live.queryPort : live.port;
  final j = byAddr['${live.host}:$qp'] ?? byAddr['${live.host}:${live.port}'];
  if (j == null) return live;
  final jver = j.version.trim();
  if (jver.isEmpty || _bareProtoVerRx.hasMatch(jver)) return live;
  final merged = lver.isEmpty ? jver : '$jver ($lver)';
  return live.copyWith(version: merged);
}

Future<MasterResult> plutoniumMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final game = sourceArg(source);
  final url = _listUrl(env, 'plutonium', plutoniumUrl);
  if (!_https(url)) return const MasterResult([], 'The Plutonium list address must be https.');
  final a = await _masterGet(env, d, 'plutonium', url, maxBytes: 8000000, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The Plutonium list could not be read.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The Plutonium list answered ${a.status}.');
  final body = utf8.decode(a.body, allowMalformed: true);
  final doc = boundedJson(body, maxChars: 8000000, maxDepth: 16);
  if (doc is! List) return const MasterResult([], 'The Plutonium list could not be read.');
  final games = plutoniumGameSlugs(game);
  final jsonRows = <ServerRecord>[];
  final seen = <String>{};
  for (final e in doc.take(20000)) {
    if (jsonRows.length >= run.limit) break;
    if (e is! Map) continue;
    final rec = parsePlutoniumEntry(e, game, d, games: games);
    if (rec != null && seen.add('${rec.host}:${rec.port}')) jsonRows.add(rec);
  }
  if (jsonRows.isEmpty) return const MasterResult([], 'The Plutonium list has no servers of this game right now.');
  if (!run.collect) run.listed?.call(jsonRows);
  final byAddr = <String, ServerRecord>{for (final r in jsonRows) '${r.host}:${r.port}': r};
  final probeRun = run.found == null
      ? run
      : MasterRun(
          collect: run.collect,
          limit: run.limit,
          progress: run.progress,
          listed: run.listed,
          found: (f) => run.found!(_enrichJsonVersion(f, byAddr)),
          cancelled: run.cancelled,
        );
  final asked = [
    for (final f in await probeListed(env, d, [for (final r in jsonRows) Endpoint(r.host, r.port)], probeRun))
      _enrichJsonVersion(f, byAddr),
  ];
  final got = {for (final f in asked) '${f.host}:${f.port}'};
  final byQp = {for (final f in asked) '${f.host}:${f.queryPort > 0 ? f.queryPort : f.port}'};
  final rows = [
    ...asked,
    for (final r in jsonRows)
      if (!got.contains('${r.host}:${r.port}') && !byQp.contains('${r.host}:${r.port}')) r,
  ];
  return MasterResult(rows, rows.isEmpty ? 'The list named servers but none answered.' : '');
}

// 333networks (rule 27).

const int json333PerPage = 1000, json333Pages = 80, json333Parallel = 6, json333PageMax = 4000000;

/// Unescapes HTML angle-bracket entities emitted by 333networks' JSON endpoint.
String _unescape333(String s) {
  if (!s.contains('&')) return s;
  final cut = s.length > TextSafe.maxIn ? s.substring(0, TextSafe.maxIn) : s;
  return cut.replaceAll('&lt;', '<').replaceAll('&gt;', '>');
}

/// Like [json333], also reporting whether 333networks answered with a valid JSON list.
Future<({List<ServerRecord> rows, bool answered})> json333Query(QueryEnv env, GameDef d, String gamename, [MasterRun run = const MasterRun()]) async {
  final res = <ServerRecord>[];
  var answered = false;
  ({int total, int count}) parse(HttpAnswer? a) {
    if (a == null || a.status < 200 || a.status > 299) return (total: 0, count: 0);
    final doc = boundedJson(utf8.decode(a.body, allowMalformed: true), maxChars: json333PageMax, maxDepth: 16);
    if (doc is! List) return (total: 0, count: 0);
    if (doc.isEmpty) {
      answered = true;
      return (total: 0, count: 0);
    }
    if (doc[0] is! List) return (total: 0, count: 0);
    answered = true;
    final list = doc[0] as List;
    final t = doc.length > 1 && doc[1] is Map ? (doc[1] as Map)['total'] : null;
    final total = t is int && t > 0 && t < 1 << 31 ? t : 0;
    for (final e in list) {
      if (e is! Map) continue;
      String sx(String k, int max) => e[k] is String ? TextSafe.clean(_unescape333(e[k] as String), max) : '';
      int ix(String k) => e[k] is int && (e[k] as int).abs() < 1 << 31 ? e[k] as int : 0;
      final ip = sx('ip', 64);
      final hp = ix('hostport'), qp = ix('queryport');
      if (v4Bytes(ip) == null || hp < 1 || hp > 65535 || qp < 0 || qp > 65535) continue;
      if (res.length >= udpMasterCap) break;
      final name = sx('hostname', 120);
      res.add(ServerRecord(
        name: name.isNotEmpty ? name : ip,
        game: d.name,
        players: ix('numplayers').clamp(0, 9999),
        max: ix('maxplayers').clamp(0, 9999),
        map: sx('mapname', 64),
        pingMs: 0,
        host: ip,
        port: hp,
        mode: sx('gametype', 64),
        queryPort: qp,
      ));
    }
    return (total: total, count: list.length);
  }

  String url(int page) => 'https://master.333networks.com/json/$gamename?r=$json333PerPage${page > 1 ? '&p=$page' : ''}';
  if (_json333GameRx.hasMatch(gamename) && !(run.cancelled?.call() ?? false)) {
    final page1 = parse(await env.net.getUrl(url(1), maxBytes: json333PageMax, timeoutMs: 15000));
    final pages = page1.count > 0 && page1.total > page1.count
        ? ((page1.total + page1.count - 1) ~/ page1.count).clamp(1, json333Pages)
        : 1;
    if (pages > 1 && res.length < udpMasterCap) {
      var next = 2;
      final workers = (pages - 1) < json333Parallel ? (pages - 1) : json333Parallel;
      Future<void> worker() async {
        while (next <= pages && res.length < udpMasterCap && !(run.cancelled?.call() ?? false)) {
          final p = next++;
          parse(await env.net.getUrl(url(p), maxBytes: json333PageMax, timeoutMs: 15000));
        }
      }

      await Future.wait([for (var i = 0; i < workers; i++) worker()]);
    }
  }
  final rows = masterRows(res);
  final out = run.collect ? rows : await pingRows(env, rows, cancelled: run.cancelled);
  return (rows: out, answered: answered);
}

/// The 333networks JSON of a game name: rows as the master gave them (rule 59 applied); pinged with \info\ unless [run] collects.
Future<List<ServerRecord>> json333(QueryEnv env, GameDef d, String gamename, [MasterRun run = const MasterRun()]) async =>
    (await json333Query(env, d, gamename, run)).rows;

/// One \info\ ping per row on its query port (0 = game port + 1): 64 at a time, 1.2 s each; the ping is set when anything answers.
/// [cancelled] stops the workers; rows not pinged keep ping 0.
Future<List<ServerRecord>> pingRows(QueryEnv env, List<ServerRecord> list, {bool Function()? cancelled}) async {
  final out = List.of(list);
  var next = 0;
  Future<void> worker() async {
    while (next < out.length && !(cancelled?.call() ?? false)) {
      final i = next++;
      final f = out[i];
      final qp = f.queryPort > 0 ? f.queryPort : f.port + 1;
      if (v4Bytes(f.host) == null || qp > 65535) continue;
      final udp = await env.net.udp(f.host, qp);
      if (udp == null) continue;
      try {
        final w = Watch(env.clock);
        await udp.send(latin1.encode(r'\info\'));
        final b = await udp.receive(1200);
        if (b != null) out[i] = f.copyWith(pingMs: w.ms < 1 ? 1 : w.ms);
      } finally {
        udp.close();
      }
    }
  }

  await Future.wait([for (var i = 0; i < 64; i++) worker()]);
  return out;
}

Future<MasterResult> networks333Master(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final rows = await json333(env, d, sourceArg(source).split(':').first, run);
  return MasterResult(rows.take(run.limit).toList(), rows.isEmpty ? 'The 333networks master server has no servers for this game.' : '');
}

// MTA:SA (rule 33).

Future<MasterResult> mtaMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final url = 'https://${sourceArg(source)}';
  if (!_https(url)) return const MasterResult([], 'The MTA master address is not valid.');
  final a = await env.net.getUrl(url, maxBytes: 4000000, timeoutMs: 15000);
  if (a == null || a.status < 200 || a.status > 299) return const MasterResult([], 'The MTA master server did not answer.');
  final entries = parseMtaList(a.body);
  if (entries.isEmpty) return const MasterResult([], 'The MTA master list could not be read.');
  final byQuery = <Endpoint, MtaEntry>{};
  for (final e in entries) {
    final qp = e.port + 123;
    if (qp < 65536) byQuery.putIfAbsent(Endpoint(e.host, qp), () => e);
  }
  final qeps = targets(byQuery.keys).take(run.limit).toList();
  if (!run.collect && qeps.isNotEmpty) {
    run.listed?.call([
      for (final qp in qeps)
        ServerRecord(
          name: byQuery[qp]!.name,
          game: d.name,
          players: byQuery[qp]!.players,
          max: byQuery[qp]!.max,
          map: '',
          pingMs: 0,
          host: qp.host,
          port: byQuery[qp]!.port,
          password: byQuery[qp]!.password,
          version: byQuery[qp]!.version,
          queryPort: qp.port,
        ),
    ]);
  }
  final rows = await probeListed(env, d, qeps, run);
  return MasterResult(rows, rows.isEmpty ? 'The master server listed servers but none answered.' : '');
}

// NWN EE (rule 32).

Future<MasterResult> nwnMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final url = sourceArg(source);
  if (!url.toLowerCase().startsWith('https://') || !_https(url)) {
    return const MasterResult([], 'The master address must start with https://');
  }
  final a = await env.net.getUrl(url, maxBytes: 4 * 1024 * 1024, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The NWN master server did not answer.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The NWN master server answered ${a.status}.');
  final list = parseNwnList(utf8.decode(a.body, allowMalformed: true));
  if (list.isEmpty) return const MasterResult([], 'The NWN master list is empty.');
  final asked = await probeListed(env, d, [for (final x in list) Endpoint(x.host, x.port)], run);
  final have = {for (final f in asked) '${f.host}:${f.port}'};
  final rows = [
    ...asked,
    for (final x in list)
      if (!have.contains('${x.host}:${x.port}'))
        ServerRecord(
          name: x.name.isNotEmpty ? x.name : x.module,
          game: d.name,
          players: x.players,
          max: x.max,
          map: x.module,
          pingMs: 0,
          host: x.host,
          port: x.port,
          password: x.pw,
          mode: x.gtype >= 0 && x.gtype < nwnTypes.length ? nwnTypes[x.gtype] : '',
          queryPort: x.port,
          version: x.build,
        ),
  ];
  return MasterResult(rows);
}

// OpenRA (rule 31).

const String openRaUrl = 'https://master.openra.net/games?type=json';

Future<MasterResult> openRaMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final mod = sourceArg(source);
  final lists = env.catalog.masterLists['openra'] ?? const <String>[];
  var url = lists.isNotEmpty ? lists.first : openRaUrl;
  if (!url.contains('/')) url = 'https://$url/games?type=json';
  if (!_https(url)) return const MasterResult([], 'The OpenRA list address must be https.');
  final a = await env.net.getUrl(url, maxBytes: 2000000, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The OpenRA list could not be read.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The OpenRA list answered ${a.status}.');
  final rows = parseOpenRa(utf8.decode(a.body, allowMalformed: true), mod, d.name, d.key).take(run.limit).toList();
  return MasterResult(rows, rows.isEmpty ? 'The OpenRA list has no games of this mod right now.' : '');
}

// DDNet master (Teeworlds, rule 37b).

const String ddnetUrl = 'https://master1.ddnet.org/ddnet/15/servers.json';
const int ddnetMax = 8000000, ddnetEntries = 6000;

/// One server of the DDNet list: the 0.6 address (asked with the Teeworlds query) or, without one, the 0.7 address; its row.
class DdnetServer {
  const DdnetServer(this.address, this.query, this.row);
  final Endpoint address;

  /// True for a 0.6 address (the query of the family answers there).
  final bool query;
  final ServerRecord row;
}

/// The servers of the DDNet list: public IPv4 addresses `tw-0.6+udp://` (first) or `tw-0.7+udp://`; name, map, clients,
/// max, password, game type and version from the list; bounded (8 MB, depth 10, 6000 servers).
List<DdnetServer> parseDdnet(String json, String gameName) {
  final out = <DdnetServer>[];
  if (json.length > ddnetMax) return out;
  final doc = boundedJson(json, maxChars: ddnetMax, maxDepth: 10);
  final list = doc is Map ? doc['servers'] : null;
  if (list is! List) return out;
  var seen = 0;
  final have = <Endpoint>{};
  for (final e in list) {
    if (++seen > ddnetEntries) break;
    if (e is! Map || e['addresses'] is! List || e['info'] is! Map) continue;
    Endpoint? six, seven;
    for (final a in (e['addresses'] as List).take(8)) {
      if (a is! String) continue;
      final m = _ddnetAddrRx.firstMatch(a);
      if (m == null) continue;
      final ip = m.group(2)!, port = int.parse(m.group(3)!);
      if (v4Bytes(ip) == null || !publicV4(ip) || port < 1 || port > 65535) continue;
      if (m.group(1) == '6') {
        six ??= Endpoint(ip, port);
      } else {
        seven ??= Endpoint(ip, port);
      }
    }
    final ep = six ?? seven;
    if (ep == null || !have.add(ep)) continue;
    final info = e['info'] as Map;
    String s(Object? v, int max) => v is String ? TextSafe.clean(v, max) : '';
    int n(Object? v) => v is int && v >= 0 && v <= 1024 ? v : 0;
    final map = info['map'] is Map ? s((info['map'] as Map)['name'], 64) : '';
    final clients = info['clients'] is List ? (info['clients'] as List).length : 0;
    final rawMode = s(info['game_type'], 32);
    final mode = RegExp(r'^\d+$').hasMatch(rawMode) ? '' : rawMode;
    out.add(DdnetServer(
        ep,
        six != null,
        ServerRecord(
          name: s(info['name'], 120),
          game: gameName,
          players: clients > 1024 ? 1024 : clients,
          max: n(info['max_clients']),
          map: map,
          pingMs: 0,
          host: ep.host,
          port: ep.port,
          password: info['passworded'] == true,
          mode: mode,
          version: s(info['version'], 32),
          queryPort: ep.port,
        )));
  }
  return out;
}

/// The DDNet list of `ddnet:`: the 0.6 addresses asked with the Teeworlds query, the others and the silent ones shown as
/// the list gives them (it holds only servers that registered within the last minute).
Future<MasterResult> ddnetMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final url = _listUrl(env, 'ddnet', ddnetUrl);
  if (!_https(url)) return const MasterResult([], 'The DDNet list address must be https.');
  final a = await _masterGet(env, d, 'ddnet', url, maxBytes: ddnetMax, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The DDNet list could not be read.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The DDNet list answered ${a.status}.');
  final list = parseDdnet(utf8.decode(a.body, allowMalformed: true), d.name).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The DDNet list has no servers right now.');
  if (!run.collect) run.listed?.call([for (final x in list) x.row]);
  final byAddr = <String, ServerRecord>{for (final x in list) '${x.address}': x.row};
  ServerRecord mergeCounts(ServerRecord f) {
    final j = byAddr['${f.host}:${f.port}'];
    if (j != null && j.max > f.max) {
      return f.copyWith(players: j.players, max: j.max);
    }
    return f;
  }
  final probeRun = run.found == null
      ? run
      : MasterRun(
          collect: run.collect,
          limit: run.limit,
          progress: run.progress,
          listed: run.listed,
          found: (f) => run.found!(mergeCounts(f)),
          cancelled: run.cancelled,
        );
  final asked = [
    for (final f in await probeListed(env, d, [for (final x in list) if (x.query) x.address], probeRun))
      mergeCounts(f),
  ];
  final got = {for (final f in asked) '${f.host}:${f.port}'};
  return MasterResult([...asked, for (final x in list) if (!got.contains('${x.address}')) x.row]);
}

// open.mp / SA-MP HTTPS server list (`openmp:`).
const String openMpUrl = 'https://api.open.mp/servers';
const int openMpMax = 8 * 1024 * 1024, openMpEntries = 5000;

/// Parses the open.mp `/servers` JSON array into [ServerRecord] rows.
List<ServerRecord> parseOpenMp(String json, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > openMpMax) return out;
  final doc = boundedJson(json, maxChars: openMpMax, maxDepth: 8);
  if (doc is! List) return out;
  final have = <String>{};
  var seen = 0;
  for (final item in doc) {
    if (++seen > openMpEntries) break;
    if (item is! Map) continue;
    final core = item['core'] is Map ? item['core'] as Map : item;
    final rawIp = core['ip'] is String ? core['ip'] as String : (item['ip'] is String ? item['ip'] as String : '');
    final addr = splitAddr(rawIp.trim());
    if (addr == null || v4Bytes(addr.$1) == null || !publicV4(addr.$1) || addr.$2 < 1 || addr.$2 > 65535) continue;
    if (!have.add('${addr.$1}:${addr.$2}')) continue;
    String s(Object? v, int max) => v is String ? TextSafe.clean(v, max) : '';
    String sColor(Object? v, int max) =>
        v is String ? TextSafe.clean(stripSampColorTags(rawText(v, RawText.latin1)), max) : '';
    int n(Object? v) => v is int && v >= 0 && v <= 10000 ? v : 0;
    String firstNonEmpty(List<Object?> vals, int max) {
      for (final v in vals) {
        final cleaned = sColor(v, max).trim();
        if (cleaned.isNotEmpty) return cleaned;
      }
      return '';
    }
    final ru = item['ru'] is Map ? item['ru'] as Map : null;
    out.add(ServerRecord(
      name: sColor(core['hn'], 128),
      game: gameName,
      players: n(core['pc']),
      max: n(core['pm']),
      map: firstNonEmpty([ru?['mapname'], core['mapname'], item['mapname']], 64),
      mode: sColor(core['gm'], 64),
      password: core['pa'] == true,
      version: s(core['vn'], 32),
      pingMs: 0,
      host: addr.$1,
      port: addr.$2,
      queryPort: addr.$2,
    ));
  }
  return out;
}

/// Fetches the open.mp server list and probes listed SA-MP/open.mp servers.
Future<MasterResult> openMpMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.startsWith('https://') ? arg : _listUrl(env, 'openmp', openMpUrl);
  if (!_https(url)) return const MasterResult([], 'The open.mp list address must be https.');
  final a = await _masterGet(env, d, 'openmp', url, maxBytes: openMpMax, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The open.mp server list could not be read.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The open.mp server list answered ${a.status}.');
  final list = parseOpenMp(utf8.decode(a.body, allowMalformed: true), d.name).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The open.mp server list has no servers right now.');
  if (!run.collect) run.listed?.call(list);
  final asked = await probeListed(env, d, [for (final x in list) Endpoint(x.host, x.port)], run);
  final got = {for (final f in asked) '${f.host}:${f.port}'};
  return MasterResult([...asked, for (final x in list) if (!got.contains('${x.host}:${x.port}')) x]);
}

// Soldat HTTPS server list (`soldat:`).
const String soldatUrl = 'https://api.soldat.pl/v0/servers';
const int soldatMax = 2 * 1024 * 1024, soldatEntries = 2000;

/// Parses the Soldat `/v0/servers` JSON object into [ServerRecord] rows.
List<ServerRecord> parseSoldat(String json, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > soldatMax) return out;
  final doc = boundedJson(json, maxChars: soldatMax, maxDepth: 8);
  if (doc is! Map || doc['Servers'] is! List) return out;
  final have = <String>{};
  var seen = 0;
  for (final item in doc['Servers'] as List) {
    if (++seen > soldatEntries) break;
    if (item is! Map) continue;
    final ip = item['IP'], port = item['Port'];
    if (ip is! String || v4Bytes(ip) == null || !publicV4(ip) || port is! int || port < 1 || port > 65535) continue;
    if (!have.add('$ip:$port')) continue;
    String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
    int n(Object? v) => v is int && v >= 0 && v <= 1000 ? v : 0;
    final name = s(item['Name'], 128);
    final acRaw = item['AC'];
    final acStr = acRaw is bool ? '$acRaw' : s(acRaw, 16);
    final raw = acStr.isEmpty ? null : (ciMap<String>()..['anticheat'] = acStr);
    out.add(ServerRecord(
      name: name.isNotEmpty ? name : '$ip:$port',
      game: gameName,
      players: n(item['NumPlayers']),
      max: n(item['MaxPlayers']),
      bots: n(item['NumBots']),
      botsByServer: true,
      map: s(item['CurrentMap'], 64),
      mode: s(item['GameStyle'], 32),
      password: item['Private'] == true,
      version: s(item['Version'], 24),
      pingMs: 0,
      host: ip,
      port: port,
      queryPort: port,
      raw: raw,
    ));
  }
  return out;
}

/// Fetches the Soldat lobby server list.
Future<MasterResult> soldatMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.startsWith('https://') ? arg : _listUrl(env, 'soldat', soldatUrl);
  if (!_https(url)) return const MasterResult([], 'The Soldat server list address must be https.');
  final a = await _masterGet(env, d, 'soldat', url, maxBytes: soldatMax, timeoutMs: 12000);
  if (a == null) return const MasterResult([], 'The Soldat server list did not answer.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The Soldat server list answered ${a.status}.');
  final list = parseSoldat(utf8.decode(a.body, allowMalformed: true), d.name).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The Soldat server list has no servers right now.');
  return MasterResult(list);
}

// QuakeOne classic NetQuake server list (`quakeone:`).
const String quakeOneUrl = 'https://master.quakeone.com/raw/FTE-Quake.txt';

/// Parses `IP:PORT [Hostname]` lines from `master.quakeone.com/raw/*.txt`.
List<(Endpoint, String)> parseQuakeOne(String text) {
  final out = <(Endpoint, String)>[];
  final seen = <String>{};
  for (final raw in text.split('\n').take(1000)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final sp = line.indexOf(' ');
    final addrText = sp < 0 ? line : line.substring(0, sp);
    final name = sp < 0 ? '' : TextSafe.clean(line.substring(sp + 1), 120).trim();
    final addr = splitAddr(addrText);
    if (addr == null || v4Bytes(addr.$1) == null || !publicV4(addr.$1) || addr.$2 < 1 || addr.$2 > 65535) continue;
    if (seen.add('${addr.$1}:${addr.$2}')) out.add((Endpoint(addr.$1, addr.$2), name));
  }
  return out;
}

/// Fetches the QuakeOne classic NetQuake server list and probes each server with the NQ UDP protocol.
Future<MasterResult> quakeOneMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.startsWith('https://') ? arg : _listUrl(env, 'quakeone', quakeOneUrl);
  if (!_https(url)) return const MasterResult([], 'The QuakeOne master address must be https.');
  final a = await env.net.getUrl(url, maxBytes: 512 * 1024, timeoutMs: 12000);
  if (a == null) return const MasterResult([], 'The QuakeOne master server did not answer.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The QuakeOne master server answered ${a.status}.');
  final list = parseQuakeOne(utf8.decode(a.body, allowMalformed: true)).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The QuakeOne master server has no servers right now.');
  final asked = await probeListed(env, d, [for (final x in list) x.$1], run);
  return MasterResult(asked, asked.isEmpty ? 'The QuakeOne master listed servers but none answered.' : '');
}

// SWAT 4 Stats HTTPS server list (`swat4:`).
const String swat4Url = 'https://swat4stats.com/api/servers/';
const int swat4Max = 2 * 1024 * 1024, swat4Entries = 1000;

/// Parses the swat4stats.com `/api/servers/` JSON list into [ServerRecord] rows.
List<ServerRecord> parseSwat4(String json, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > swat4Max) return out;
  final doc = boundedJson(json, maxChars: swat4Max, maxDepth: 8);
  if (doc is! List) return out;
  final have = <String>{};
  var seen = 0;
  for (final item in doc) {
    if (++seen > swat4Entries) break;
    if (item is! Map) continue;
    final ip = item['ip'], port = item['port'];
    if (ip is! String || v4Bytes(ip) == null || !publicV4(ip) || port is! int || port < 1 || port > 65535) continue;
    if (!have.add('$ip:$port')) continue;
    final st = item['status'] is Map ? item['status'] as Map : const <Object?, Object?>{};
    String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
    int n(Object? v) => v is int && v >= 0 && v <= 256 ? v : 0;
    final cleanName = s(st['hostname_clean'] ?? item['name_clean'] ?? st['hostname'] ?? item['hostname'], 128);
    final gn = s(st['gamename'], 24);
    final gv = s(st['gamever'], 24);
    final gnl = gn.toLowerCase();
    final ver = (gnl == 'swat 4' || gnl == 'swat4')
        ? gv
        : (gn.isNotEmpty && gv.isNotEmpty ? '$gn $gv' : (gv.isNotEmpty ? gv : gn));
    final qp = port < 65535 ? port + 1 : port;
    out.add(ServerRecord(
      name: cleanName.isNotEmpty ? cleanName : '$ip:$port',
      game: gameName,
      players: n(st['player_num']),
      max: n(st['player_max']),
      map: s(st['mapname'], 64),
      mode: s(st['gametype'], 32),
      password: st['passworded'] == true,
      version: ver,
      pingMs: 0,
      host: ip,
      port: port,
      queryPort: qp,
    ));
  }
  return out;
}

/// Fetches the SWAT 4 Stats server list, probes live GS3 query ports, and keeps silent entries from the list.
Future<MasterResult> swat4Master(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.startsWith('https://') ? arg : _listUrl(env, 'swat4', swat4Url);
  if (!_https(url)) return const MasterResult([], 'The SWAT 4 server list address must be https.');
  final a = await _masterGet(env, d, 'swat4', url, maxBytes: swat4Max, timeoutMs: 12000);
  if (a == null) return const MasterResult([], 'The SWAT 4 server list did not answer.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The SWAT 4 server list answered ${a.status}.');
  final list = parseSwat4(utf8.decode(a.body, allowMalformed: true), d.name).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The SWAT 4 server list has no servers right now.');
  if (!run.collect) run.listed?.call(list);
  final asked = await probeListed(env, d, [for (final x in list) Endpoint(x.host, x.queryPort)], run);
  final got = {for (final f in asked) '${f.host}:${f.port}'};
  final byQp = {for (final f in asked) '${f.host}:${f.queryPort}'};
  return MasterResult([
    ...asked,
    for (final x in list)
      if (!got.contains('${x.host}:${x.port}') && !byQp.contains('${x.host}:${x.queryPort}')) x,
  ]);
}

// bflist.io HTTPS server list (`bflist:<game>`, e.g. bf1942, bfvietnam, bf2, bf2142).
const String bflistBaseUrl = 'https://api.bflist.io/v2/';
const int bflistMax = 4 * 1024 * 1024, bflistPages = 6, bflistEntries = 600;

/// Builds the bflist.io v2 servers URL from a game slug (`bf2`) or an explicit https URL.
String bflistUrlFor(String arg) {
  final t = arg.trim();
  if (t.startsWith('https://')) return t;
  if (!RegExp(r'^[A-Za-z0-9_\-]{1,32}$').hasMatch(t)) return '';
  return '$bflistBaseUrl$t/servers?perPage=100';
}

/// Parses one page of the bflist.io v2 JSON response into [ServerRecord] rows and pagination metadata.
({List<ServerRecord> servers, String cursor, String lastKey, bool hasMore}) parseBflistPage(String json, GameDef d) {
  final out = <ServerRecord>[];
  if (json.length > bflistMax) return (servers: out, cursor: '', lastKey: '', hasMore: false);
  final doc = boundedJson(json, maxChars: bflistMax, maxDepth: 12);
  if (doc is! Map) return (servers: out, cursor: '', lastKey: '', hasMore: false);
  final list = doc['servers'];
  if (list is! List) return (servers: out, cursor: '', lastKey: '', hasMore: false);
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : (v is num ? TextSafe.clean('$v', max).trim() : '');
  int n(Object? v) => (v is int ? v : (v is String ? tryInt(v) ?? 0 : 0)).clamp(0, 1000);
  var lastKey = '';
  for (final e in list.take(bflistEntries)) {
    if (e is! Map) continue;
    final ip = e['ip'];
    final port = e['port'];
    if (ip is String && port is int && port >= 1 && port <= 65535) {
      lastKey = '$ip:$port';
    }
    if (ip is! String || v4Bytes(ip) == null || !publicV4(ip) || port is! int || port < 1 || port > 65535) continue;
    final qRaw = e['queryPort'];
    final qp = qRaw is int && qRaw >= 1 && qRaw <= 65535 ? qRaw : port;
    final name = s(e['name'], 120);
    final gt = s(e['gameType'], 32);
    final mode = gt.isEmpty ? '' : tableMode(d, gt);
    var bots = 0;
    final pl = e['players'];
    if (pl is List) {
      for (final p in pl.take(256)) {
        if (p is! Map) continue;
        final tag = p['tag'];
        if (p['aibot'] == true || (tag is String && tag.toUpperCase().startsWith('BOT'))) bots++;
      }
    }
    out.add(ServerRecord(
      name: name.isNotEmpty ? name : '$ip:$port',
      game: d.name,
      players: n(e['numPlayers']),
      max: n(e['maxPlayers']),
      bots: bots.clamp(0, 1000),
      map: s(e['mapName'], 64),
      mode: mode,
      password: e['password'] == true,
      version: s(e['gameVersion'], 24),
      pingMs: 0,
      host: ip,
      port: port,
      queryPort: qp,
    ));
  }
  final rawCur = doc['cursor'] is String ? (doc['cursor'] as String).trim() : '';
  final cur = rawCur.length <= 512 ? rawCur : '';
  return (servers: out, cursor: cur, lastKey: lastKey, hasMore: doc['hasMore'] == true);
}

/// Parses one bflist.io v2 page into [ServerRecord] rows.
List<ServerRecord> parseBflist(String json, GameDef d) => parseBflistPage(json, d).servers;

/// Fetches all pages from bflist.io for [source], probes live query ports, and keeps silent entries from the list.
Future<MasterResult> bflistMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final baseUrl = bflistUrlFor(sourceArg(source));
  if (!_https(baseUrl)) return const MasterResult([], 'The bflist.io server list address must be https.');
  final list = <ServerRecord>[];
  final seen = <String>{};
  var url = baseUrl;
  var firstOk = false;
  var firstStatus = 0;
  for (var page = 0; page < bflistPages && list.length < run.limit && !(run.cancelled?.call() ?? false); page++) {
    final a = await env.net.getUrl(url, maxBytes: bflistMax, timeoutMs: 12000);
    if (a == null) {
      if (page == 0) return const MasterResult([], 'The bflist.io server list did not answer.');
      break;
    }
    if (a.status < 200 || a.status > 299) {
      if (page == 0) firstStatus = a.status;
      break;
    }
    firstOk = true;
    final parsed = parseBflistPage(utf8.decode(a.body, allowMalformed: true), d);
    var added = 0;
    for (final r in parsed.servers) {
      if (list.length >= run.limit) break;
      if (seen.add('${r.host}:${r.port}')) {
        list.add(r);
        added++;
      }
    }
    if (!parsed.hasMore || parsed.cursor.isEmpty || parsed.cursor.length > 512 || parsed.lastKey.isEmpty || added == 0) break;
    final sep = baseUrl.contains('?') ? '&' : '?';
    url = '$baseUrl${sep}cursor=${Uri.encodeQueryComponent(parsed.cursor)}&after=${Uri.encodeQueryComponent(parsed.lastKey)}';
  }
  if (!firstOk) {
    return MasterResult([], firstStatus > 0 ? 'The bflist.io server list answered $firstStatus.' : 'The bflist.io server list did not answer.');
  }
  if (list.isEmpty) return const MasterResult([], 'The bflist.io server list has no servers right now.');
  if (!run.collect) run.listed?.call(list);
  final asked = await probeListed(env, d, [for (final x in list) Endpoint(x.host, x.queryPort)], run);
  final got = {for (final f in asked) '${f.host}:${f.port}'};
  final byQp = {for (final f in asked) '${f.host}:${f.queryPort}'};
  return MasterResult([
    ...asked,
    for (final x in list)
      if (!got.contains('${x.host}:${x.port}') && !byQp.contains('${x.host}:${x.queryPort}')) x,
  ]);
}

// IW4x (Call of Duty: Modern Warfare 2) HTTPS JSON server list (`iw4x:`).
const String iw4xUrl = 'https://master.iw4x.io/v1/servers/iw4x?protocol=153';
const int iw4xMax = 4 * 1024 * 1024, iw4xEntries = 5000;

/// Parses the IW4x `/v1/servers/iw4x` JSON object into [ServerRecord] rows.
List<ServerRecord> parseIw4x(String json, GameDef d) {
  final out = <ServerRecord>[];
  if (json.length > iw4xMax) return out;
  final doc = boundedJson(json, maxChars: iw4xMax, maxDepth: 16);
  if (doc is! Map || doc['servers'] is! List) return out;
  final have = <String>{};
  var seen = 0;
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  int n(Object? v) => (v is int ? v : (v is String ? tryInt(v) ?? 0 : 0)).clamp(0, 1000);
  for (final item in doc['servers'] as List) {
    if (++seen > iw4xEntries) break;
    if (item is! Map) continue;
    final ip = item['ip'], port = item['port'];
    if (ip is! String || v4Bytes(ip) == null || !publicV4(ip) || port is! int || port < 1 || port > 65535) continue;
    if (!have.add('$ip:$port')) continue;
    final rawHost = item['hostname'] is String ? Q3Text.strip(rawText(item['hostname'] as String, RawText.q3)) : '';
    final name = TextSafe.clean(rawHost, 128).trim();
    final gt = s(item['gametype'], 32);
    final gtDisplay = s(item['gametype_display'], 48);
    final mapped = gt.isNotEmpty && d.modes != null ? tableMode(d, gt) : '';
    final mode = (mapped.isNotEmpty && mapped != gt) ? mapped : (gtDisplay.isNotEmpty ? gtDisplay : gt);
    final protoRaw = item['protocol'];
    final proto = protoRaw is int && protoRaw > 0 && protoRaw < 100000 ? protoRaw : 0;
    final ver = s(item['version'], 24);
    final version = ver.isNotEmpty ? ver : (proto > 0 ? 'P$proto' : '');
    final priv = item['isPrivate'];
    final locked = priv == 1 || priv == true || item['password'] == true;
    final rawBots = item['bots'];
    final parsedBots = rawBots is int ? rawBots : (rawBots is String ? tryInt(rawBots.trim()) : null);
    final hasBots = parsedBots != null && parsedBots >= 0 && parsedBots <= 1000;
    out.add(ServerRecord(
      name: name.isNotEmpty ? name : '$ip:$port',
      game: d.name,
      players: n(item['clients']),
      max: n(item['sv_maxclients']),
      bots: hasBots ? parsedBots : 0,
      botsByServer: hasBots,
      playersExcludeBots: true,
      map: s(item['mapname'], 64),
      folder: s(item['fs_game'], 64),
      mode: mode,
      password: locked,
      proto: proto,
      version: version,
      desc: s(item['gamename'], 32),
      pingMs: 0,
      host: ip,
      port: port,
      queryPort: port,
    ));
  }
  return out;
}

/// Fetches the IW4x HTTPS JSON server list, probes live servers, and keeps silent entries from the list.
Future<MasterResult> iw4xMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.startsWith('https://') ? arg : _listUrl(env, 'iw4x', iw4xUrl);
  if (!_https(url)) return const MasterResult([], 'The IW4x server list address must be https.');
  final a = await env.net.getUrl(url, maxBytes: iw4xMax, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The IW4x server list did not answer.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The IW4x server list answered ${a.status}.');
  final list = parseIw4x(utf8.decode(a.body, allowMalformed: true), d).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The IW4x server list has no servers right now.');
  if (!run.collect) run.listed?.call(list);
  final byAddr = <String, ServerRecord>{for (final x in list) '${x.host}:${x.port}': x};
  final probeRun = run.found == null
      ? run
      : MasterRun(
          collect: run.collect,
          limit: run.limit,
          progress: run.progress,
          listed: run.listed,
          found: (f) => run.found!(_enrichJsonVersion(f, byAddr)),
          cancelled: run.cancelled,
        );
  final asked = [
    for (final f in await probeListed(env, d, [for (final x in list) Endpoint(x.host, x.port)], probeRun))
      _enrichJsonVersion(f, byAddr),
  ];
  final got = {for (final f in asked) '${f.host}:${f.port}'};
  final byQp = {for (final f in asked) '${f.host}:${f.queryPort > 0 ? f.queryPort : f.port}'};
  return MasterResult([
    ...asked,
    for (final x in list)
      if (!got.contains('${x.host}:${x.port}') && !byQp.contains('${x.host}:${x.port}')) x,
  ]);
}

// WARDOGS HTTPS JSON snapshot (`wardogs:`) and on-click server detail lookup.
const String wardogsUrl = 'https://api.wardogservers.com/v1/snapshot';
const String wardogsDetailBaseUrl = 'https://api.wardogservers.com/v1/servers/';
const int wardogsMax = 4 * 1024 * 1024, wardogsEntries = 5000;
const int wardogsDetailMax = 256 * 1024;
const int wardogsDetailTimeoutMs = 8000;
const int wardogsDetailCacheTtlMs = 120 * 1000;
const int wardogsDetailCacheMax = 256;
const int _wardogsCanonicalIdsMax = 5000;
final RegExp _wardogsIdRx = RegExp(r'^[A-Za-z0-9._\-]{1,128}$');
final RegExp _wardogsJoinKeyRx = RegExp(
  r'^https://wardogserverlist\.com/join\?key=(id|inst)%7C([A-Za-z0-9._\-]{1,128})$',
);
final RegExp _wardogsSkyRx = RegExp(r'^(Day|Night)(Start|Early|Late|End)?([A-Z][A-Za-z]*)$');
final RegExp _wardogsWorldPathRx = RegExp(r'/Worlds/([A-Za-z0-9_\-]+)/');
final RegExp _wardogsAttrPrefixRx = RegExp(r'^(?:str|int|int64|float|bool):', caseSensitive: false);
final RegExp _wardogsTrailingZerosRx = RegExp(r'(\.\d*?[1-9])0+$|\.0+$');
final Expando<Map<String, ({String etag, List<ServerRecord> rows})>> _wardogsEtagCache =
    Expando<Map<String, ({String etag, List<ServerRecord> rows})>>('wardogsEtagCache');
final Expando<LinkedHashMap<String, ({int atMs, WardogsDetail detail})>> _wardogsDetailCache =
    Expando<LinkedHashMap<String, ({int atMs, WardogsDetail detail})>>('wardogsDetailCache');
final Expando<Map<String, Completer<({WardogsDetail? detail, int? status, int? retryAfterSec})>>>
    _wardogsDetailInFlight =
    Expando<Map<String, Completer<({WardogsDetail? detail, int? status, int? retryAfterSec})>>>('wardogsDetailInFlight');
final LinkedHashMap<String, String> _wardogsCanonicalIds = LinkedHashMap<String, String>();

/// Parsed detail response from `GET https://api.wardogservers.com/v1/servers/{serverId}`.
class WardogsDetail {
  const WardogsDetail({required this.record, required this.rules});

  final ServerRecord record;

  /// Clean server attributes for the Details band (no `str:`/`float:`/`int:` prefixes).
  final Map<String, String> rules;

  String get map => record.map;
  int get players => record.players;
  int get maxPlayers => record.max;
  bool get locked => record.password;

  /// Converts this detail payload into a [LiveResult] for the Details band.
  LiveResult toLiveResult() => LiveResult()
    ..info = record
    ..rules = [for (final e in rules.entries) (e.key, e.value)];
}

bool _validWardogsDetailSegment(String s) =>
    _wardogsIdRx.hasMatch(s) && s != '.' && s != '..' && !s.contains('..');

void _rememberWardogsCanonicalId(String instanceId, String serverId) {
  if (!_validWardogsDetailSegment(instanceId)) return;
  if (!_validWardogsDetailSegment(serverId) || serverId == instanceId) {
    _wardogsCanonicalIds.remove(instanceId);
    return;
  }
  _wardogsCanonicalIds.remove(instanceId);
  _wardogsCanonicalIds[instanceId] = serverId;
  while (_wardogsCanonicalIds.length > _wardogsCanonicalIdsMax) {
    _wardogsCanonicalIds.remove(_wardogsCanonicalIds.keys.first);
  }
}

({String primary, String fallback}) _resolveWardogsDetailIds(String serverKey) {
  final trimmed = serverKey.trim();
  if (trimmed.isEmpty) return (primary: '', fallback: '');
  if (trimmed.startsWith('https://') || trimmed.startsWith('http://')) {
    if (!validWardogsJoinUrl(trimmed)) return (primary: '', fallback: '');
    final m = _wardogsJoinKeyRx.firstMatch(trimmed);
    if (m == null) return (primary: '', fallback: '');
    final kind = m.group(1)!;
    final rawId = m.group(2)!;
    if (!_validWardogsDetailSegment(rawId)) return (primary: '', fallback: '');
    if (kind == 'inst') {
      final canonical = _wardogsCanonicalIds[rawId];
      if (canonical != null && canonical != rawId && _validWardogsDetailSegment(canonical)) {
        return (primary: canonical, fallback: rawId);
      }
    }
    return (primary: rawId, fallback: '');
  }
  if (!_validWardogsDetailSegment(trimmed)) return (primary: '', fallback: '');
  final canonical = _wardogsCanonicalIds[trimmed];
  if (canonical != null && canonical != trimmed && _validWardogsDetailSegment(canonical)) {
    return (primary: canonical, fallback: trimmed);
  }
  return (primary: trimmed, fallback: '');
}

/// Returns the detail endpoint ID for a WARDOGS invite URL (`id%7C...` or `inst%7C...`) or raw server ID.
/// For official servers (`inst%7C<id>`), returns the canonical numeric `serverId` when known from the snapshot,
/// otherwise falls back to `<id>` (which `/v1/servers/{serverId}` also accepts).
String wardogsServerDetailId(String serverKey) => _resolveWardogsDetailIds(serverKey).primary;

/// Returns the copyable WARDOGS Join Code for a server row: explicit [joinCode] when valid,
/// else extracted from a valid `wardogserverlist.com/join?key=...` [invite] URL.
String wardogsJoinCodeOf(String joinCode, String invite) {
  final clean = TextSafe.clean(joinCode, 128).trim();
  if (clean.isNotEmpty && _validWardogsDetailSegment(clean)) return clean;
  return wardogsServerDetailId(invite);
}

bool _allowedWardogsDetailUrl(String url) {
  final u = Uri.tryParse(url);
  return u != null &&
      u.scheme == 'https' &&
      u.host.toLowerCase() == 'api.wardogservers.com' &&
      !u.hasPort &&
      u.userInfo.isEmpty &&
      u.path.startsWith('/v1/servers/') &&
      !u.hasQuery &&
      !u.hasFragment;
}

/// Clears the in-memory WARDOGS detail cache for [env] (and optionally the learned canonical ID map).
void clearWardogsDetailCache(QueryEnv env, {bool clearIdMap = false}) {
  _wardogsDetailCache[env]?.clear();
  if (clearIdMap) _wardogsCanonicalIds.clear();
}

/// Evicts cached detail entries for one WARDOGS [serverKey] in [env] so the next lookup fetches fresh data.
void evictWardogsDetailCache(QueryEnv env, String serverKey) {
  final cache = _wardogsDetailCache[env];
  if (cache == null || cache.isEmpty) return;
  final resolved = _resolveWardogsDetailIds(serverKey);
  if (resolved.primary.isNotEmpty) cache.remove(resolved.primary);
  if (resolved.fallback.isNotEmpty) cache.remove(resolved.fallback);
}

int? _parseRetryAfterSeconds(String? raw, DateTime? nowUtc) {
  final t = (raw ?? '').trim();
  if (t.isEmpty) return null;
  final secs = tryInt(t);
  if (secs != null) {
    return secs <= 0 ? null : secs.clamp(1, 600);
  }
  final parsed = _parseHttpDateUtc(t);
  if (parsed == null) return null;
  final diff = parsed.difference(nowUtc ?? DateTime.now().toUtc()).inSeconds;
  return diff <= 0 ? null : diff.clamp(1, 600);
}

DateTime? _parseHttpDateUtc(String raw) {
  const months = <String, int>{
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };
  final m = RegExp(
    r'^[A-Za-z]{3},\s+(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})\s+GMT$',
    caseSensitive: false,
  ).firstMatch(raw.trim());
  if (m == null) return null;
  final day = tryInt(m.group(1)), mon = months[m.group(2)!.toLowerCase()], year = tryInt(m.group(3));
  final hh = tryInt(m.group(4)), mm = tryInt(m.group(5)), ss = tryInt(m.group(6));
  if (day == null || mon == null || year == null || hh == null || mm == null || ss == null) return null;
  if (day < 1 || day > 31 || hh > 23 || mm > 59 || ss > 59) return null;
  return DateTime.utc(year, mon, day, hh, mm, ss);
}

/// In-game display names for WARDOGS map variants and Unreal world names.
const Map<String, String> _wardogsMapNames = {
  'bakurani': 'Bakurani',
  'kavkazi': 'Bakurani',
  'madrid': 'Ozeti',
  'europe': 'Ozeti',
  'ozeti': 'Ozeti',
  'detroit': 'Zestafona',
  'northamerica': 'Zestafona',
  'zestafona': 'Zestafona',
  'moscow': 'Sabatulo',
  'russia': 'Sabatulo',
  'sabatulo': 'Sabatulo',
};

/// Human-readable display names for WARDOGS API region slugs (`/v1/regions`).
const Map<String, String> _wardogsRegionNames = {
  'asia-central': 'Asia Central',
  'asia-east': 'Asia East',
  'asia-se': 'Asia SE',
  'asia-west': 'Asia West',
  'eu-central': 'EU Central',
  'eu-east': 'EU East',
  'eu-north': 'EU North',
  'eu-south': 'EU South',
  'eu-west': 'EU West',
  'middle-east': 'Middle East',
  'na-central': 'NA Central',
  'na-east': 'NA East',
  'na-north': 'NA North',
  'na-west': 'NA West',
  'oceania': 'Oceania',
  'south-africa': 'South Africa',
  'south-america': 'South America',
};

/// Prefix marking a synthetic geographic region badge token (`REG:EU`, `REG:NA`, ...)
/// so region badges never collide with ISO-3166-1 alpha-2 country codes (`NA`, `SA`, `AS`, `ZA`, `ME`).
const String regionBadgePrefix = 'REG:';

/// True when [code] is a synthetic region badge token (`REG:<code>`).
bool isRegionBadgeCode(String code) => code.trim().toUpperCase().startsWith(regionBadgePrefix);

/// Extracts the 2-letter uppercase region badge label (e.g. `EU`, `NA`) from [code], or `''`.
String regionBadgeLabelOf(String code) {
  final norm = code.trim().toUpperCase();
  if (!norm.startsWith(regionBadgePrefix)) return '';
  final rest = norm.substring(regionBadgePrefix.length).trim();
  return rest.length == 2 ? rest : '';
}

/// Canonical WARDOGS region slug to synthetic region badge token mapping.
const Map<String, String> _wardogsRegionFlags = {
  'eu-central': 'REG:EU',
  'eu-west': 'REG:EU',
  'eu-east': 'REG:EU',
  'eu-south': 'REG:EU',
  'eu-north': 'REG:EU',
  'na-east': 'REG:NA',
  'na-west': 'REG:NA',
  'na-central': 'REG:NA',
  'na-north': 'REG:NA',
  'south-america': 'REG:SA',
  'south-africa': 'REG:ZA',
  'oceania': 'REG:OC',
  'asia-east': 'REG:AS',
  'asia-se': 'REG:AS',
  'asia-central': 'REG:AS',
  'asia-west': 'REG:AS',
  'middle-east': 'REG:ME',
};

/// Canonical ordered WARDOGS mode modifiers.
const List<String> wardogsModifierOrder = <String>['Hardcore', 'Infantry Only', 'Limited Gear'];

const Set<String> _wardogsNonRegionSlugs = <String>{
  'koth',
  'standard',
  'hardcore',
  'infantry',
  'infantry-only',
  'limited-gear',
  'conquest',
  'koth-hardcore',
  'koth-infantry',
  'koth-infantry-only',
  'koth-limited-gear',
};

const Set<String> _wardogsRegionAcronyms = {
  'eu',
  'na',
  'sa',
  'se',
  'sw',
  'ne',
  'nw',
  'us',
  'uk',
  'au',
  'nz',
  'me',
  'ap',
};

final RegExp _wardogsSlugSepRx = RegExp(r'[\-_\s]+');
final RegExp _wardogsOldModeRegionRx = RegExp(r'\(([A-Za-z0-9][A-Za-z0-9_\-\s]{0,31})\)\s*$');
final RegExp _wardogsRegionSafeRx = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');

/// Returns `'official'` or `'community'` for a WARDOGS server row, falling back to invite key prefix.
String wardogsTierOf(String version, String invite) {
  final v = version.trim().toLowerCase();
  if (v == 'official') return 'official';
  if (v == 'community') return 'community';
  if (invite.contains('key=inst%7C') || invite.contains('key=inst|')) return 'official';
  if (invite.contains('key=id%7C') || invite.contains('key=id|')) return 'community';
  return '';
}

/// Normalizes a WARDOGS region slug or display label (e.g. `'EU West'` -> `'eu-west'`).
/// Also extracts the region from legacy cached modes such as `'KOTH (eu-west)'`, while ignoring
/// mode/modifier labels such as `'KOTH'` or `'KOTH (Hardcore)'`.
String wardogsRegionKeyOf(String regionOrMode) {
  final clean = TextSafe.clean(regionOrMode, 64).trim();
  if (clean.isEmpty) return '';
  final m = _wardogsOldModeRegionRx.firstMatch(clean);
  final raw = (m != null ? m.group(1)! : clean).trim().toLowerCase();
  if (raw.isEmpty || raw.contains(',')) return '';
  final parts = [for (final p in raw.split(_wardogsSlugSepRx)) if (p.isNotEmpty) p];
  if (parts.isEmpty) return '';
  final slug = parts.join('-');
  if (_wardogsNonRegionSlugs.contains(slug)) return '';
  return _wardogsRegionSafeRx.hasMatch(slug) ? slug : '';
}

/// Returns the synthetic region badge token (`REG:EU`, `REG:NA`, `REG:AS`, `REG:OC`,
/// `REG:SA`, `REG:ZA`, `REG:ME`) for a WARDOGS region slug or display label, or `''` if unknown.
String wardogsRegionFlagCode(String regionKeyOrLabel) {
  final key = wardogsRegionKeyOf(regionKeyOrLabel);
  if (key.isEmpty) return '';
  final exact = _wardogsRegionFlags[key];
  if (exact != null) return exact;
  if (key == 'eu' || key == 'europe' || key.startsWith('eu-')) return 'REG:EU';
  if (key == 'na' || key == 'north-america' || key.startsWith('na-')) return 'REG:NA';
  if (key == 'asia' || key == 'as' || key.startsWith('asia-') || key.startsWith('as-')) return 'REG:AS';
  if (key == 'oceania' || key == 'oc' || key.startsWith('oceania-') || key.startsWith('oc-')) return 'REG:OC';
  if (key == 'south-america' || key == 'sa' || key.startsWith('south-america-') || key.startsWith('sa-')) {
    return 'REG:SA';
  }
  if (key == 'south-africa' || key == 'za' || key.startsWith('south-africa-') || key.startsWith('za-')) {
    return 'REG:ZA';
  }
  if (key == 'middle-east' || key == 'me' || key.startsWith('middle-east-') || key.startsWith('me-')) {
    return 'REG:ME';
  }
  return '';
}

/// Formats a WARDOGS region slug or label (e.g. `eu-central` or `EU Central` -> `EU Central`, `asia-se` -> `Asia SE`).
String formatWardogsRegion(String raw) {
  final clean = TextSafe.clean(raw, 48).trim();
  if (clean.isEmpty) return '';
  final key = clean.toLowerCase();
  final known = _wardogsRegionNames[key];
  if (known != null) return known;
  final parts = [for (final p in key.split(_wardogsSlugSepRx)) if (p.isNotEmpty) p];
  if (parts.isEmpty) return clean;
  final slug = parts.join('-');
  final bySlug = _wardogsRegionNames[slug];
  if (bySlug != null) return bySlug;
  return [
    for (final p in parts)
      if (_wardogsRegionAcronyms.contains(p)) p.toUpperCase() else p[0].toUpperCase() + p.substring(1),
  ].join(' ');
}

/// Formats a WARDOGS `attributes.Sky` value (e.g. `str:DayLateRain` -> `Rain, afternoon`).
String formatWardogsSky(String raw) {
  var s = TextSafe.clean(raw, 64).trim();
  if (s.startsWith('str:')) s = s.substring(4).trim();
  if (s.isEmpty) return '';
  final m = _wardogsSkyRx.firstMatch(s);
  if (m == null) return '';
  final period = m.group(1)!;
  final slot = m.group(2) ?? '';
  final rawWeather = m.group(3)!;
  final weather = switch (rawWeather) {
    'Clear' => 'Clear',
    'Gray' => 'Overcast',
    'Fog' || 'GrayFog' => 'Fog',
    'Rain' => 'Rain',
    _ => '',
  };
  if (weather.isEmpty) return '';
  final time = period == 'Night'
      ? 'night'
      : switch (slot) {
          'Start' || 'Early' => 'morning',
          'Late' || 'End' => 'afternoon',
          _ => 'midday',
        };
  return '$weather, $time';
}

String? _normalizeWardogsModifier(String raw) {
  final s = TextSafe.clean(raw, 48).trim().toLowerCase();
  if (s.isEmpty) return null;
  final compact = s.replaceAll(RegExp(r'[\s_\-]+'), '');
  if (compact == 'limitedgear' || compact == 'kothlimitedgear') return 'Limited Gear';
  if (compact == 'infantryonly' || compact == 'kothinfantryonly') return 'Infantry Only';
  if (compact == 'hardcore' || compact == 'kothhardcore') return 'Hardcore';
  return null;
}

/// Extracts normalized, deduplicated WARDOGS modifiers from `item['mode']` and `item['rulesets']`
/// in fixed canonical order (`Hardcore`, `Infantry Only`, `Limited Gear`).
List<String> wardogsModifiersOf(Object? rawMode, Object? rawRulesets) {
  final found = <String>{};
  void take(Object? v) {
    if (v is! String) return;
    final norm = _normalizeWardogsModifier(v);
    if (norm != null) found.add(norm);
  }

  if (rawMode is Map && rawMode['modifiers'] is List) {
    for (final m in (rawMode['modifiers'] as List).take(16)) {
      take(m);
    }
  }
  if (rawRulesets is List) {
    for (final r in rawRulesets.take(16)) {
      take(r);
    }
  }
  return <String>[
    for (final m in wardogsModifierOrder)
      if (found.contains(m)) m,
  ];
}

/// Extracts normalized WARDOGS modifiers from a formatted [ServerRecord.mode] string
/// (e.g. `'KOTH (Hardcore, Limited Gear)'` -> `['Hardcore', 'Limited Gear']`).
List<String> wardogsModifiersFromMode(String mode) {
  final clean = TextSafe.clean(mode, 64).trim();
  if (clean.isEmpty) return const <String>[];
  final found = <String>{};
  final open = clean.indexOf('(');
  final close = clean.lastIndexOf(')');
  if (open >= 0 && close > open) {
    final inside = clean.substring(open + 1, close);
    for (final part in inside.split(',')) {
      final norm = _normalizeWardogsModifier(part);
      if (norm != null) found.add(norm);
    }
  } else {
    final norm = _normalizeWardogsModifier(clean);
    if (norm != null) found.add(norm);
  }
  if (found.isEmpty) return const <String>[];
  return <String>[
    for (final m in wardogsModifierOrder)
      if (found.contains(m)) m,
  ];
}

String _wardogsModeLabel(Object? rawMode, Object? rawRulesets) {
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  var gameMode = '';
  var experience = '';
  if (rawMode is Map) {
    gameMode = s(rawMode['gameMode'], 40);
    experience = s(rawMode['experience'], 64);
  } else if (rawMode is String) {
    gameMode = s(rawMode, 40);
  }
  final modifiers = wardogsModifiersOf(rawMode, rawRulesets);
  var baseMode = '';
  if (gameMode.isNotEmpty && gameMode != 'GM_Session_C') {
    baseMode = gameMode;
  } else if (experience.toUpperCase().contains('KOTH') || gameMode == 'GM_Session_C') {
    baseMode = 'KOTH';
  } else if (experience.isNotEmpty) {
    baseMode = experience;
  }
  if (modifiers.isEmpty) {
    return baseMode;
  }
  if (baseMode.isEmpty) {
    return modifiers.join(', ');
  }
  return '$baseMode (${modifiers.join(', ')})';
}

String _wardogsDisplayMap(String raw) {
  if (raw.isEmpty) return '';
  return _wardogsMapNames[raw.toLowerCase()] ?? raw;
}

String _wardogsRawSkyFromItem(Map<dynamic, dynamic> item) {
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  final rawMap = item['map'];
  final attrs = item['attributes'];
  var rawSky = s(
    item['sky'] ??
        (rawMap is Map ? rawMap['sky'] : null) ??
        (attrs is Map ? (attrs['Sky'] ?? attrs['sky']) : null),
    64,
  );
  if (rawSky.toLowerCase().startsWith('str:')) {
    rawSky = rawSky.substring(4).trim();
  }
  return rawSky;
}

String _wardogsSkyFromItem(Map<dynamic, dynamic> item) {
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  final rawMap = item['map'];
  final rawSky = _wardogsRawSkyFromItem(item);
  if (rawSky.isNotEmpty) {
    final formatted = formatWardogsSky(rawSky);
    if (formatted.isNotEmpty) return formatted;
  }
  if (rawMap is Map) {
    final weather = s(rawMap['weather'], 24);
    final tod = s(rawMap['timeOfDay'], 24);
    if (weather.isNotEmpty && tod.isNotEmpty) return '$weather, $tod';
    if (weather.isNotEmpty) return weather;
    if (tod.isNotEmpty) return tod;
  }
  return '';
}

String _wardogsMapLabel(Object? rawMap, [String sky = '']) {
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  var mapName = '';
  if (rawMap is String) {
    mapName = _wardogsDisplayMap(s(rawMap, 48));
  } else if (rawMap is Map) {
    final variant = s(rawMap['variant'], 48);
    final path = s(rawMap['path'], 120);
    final base = s(rawMap['base'], 48);
    if (variant.isNotEmpty) {
      mapName = _wardogsDisplayMap(variant);
    } else {
      final pathWorld = _wardogsWorldPathRx.firstMatch(path)?.group(1) ?? '';
      mapName = _wardogsDisplayMap(pathWorld.isNotEmpty ? pathWorld : base);
    }
  }
  if (mapName.isEmpty) return '';
  if (sky.isEmpty) return TextSafe.clean(mapName, 64);
  return TextSafe.clean('$mapName ($sky)', 64);
}

ServerRecord? _parseWardogsItem(Map<dynamic, dynamic> item, String gameName) {
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  int n(Object? v) => (v is int ? v : (v is String ? tryInt(v) ?? 0 : 0)).clamp(0, 1000);
  final typeRaw = s(item['type'], 24).toLowerCase();
  final serverId = s(item['serverId'], 128);
  final id = s(item['id'], 128);
  if (id.isNotEmpty) {
    _rememberWardogsCanonicalId(id, serverId);
  }
  String invite;
  if (typeRaw == 'community' && _wardogsIdRx.hasMatch(serverId)) {
    invite = 'https://wardogserverlist.com/join?key=id%7C${Uri.encodeQueryComponent(serverId)}';
  } else if (_wardogsIdRx.hasMatch(id)) {
    invite = 'https://wardogserverlist.com/join?key=inst%7C${Uri.encodeQueryComponent(id)}';
  } else if (_wardogsIdRx.hasMatch(serverId)) {
    invite = 'https://wardogserverlist.com/join?key=id%7C${Uri.encodeQueryComponent(serverId)}';
  } else {
    return null;
  }
  if (!validWardogsJoinUrl(invite)) return null;
  var name = s(item['name'], 120);
  if (name.isEmpty) name = s(item['nativeName'], 120);
  if (name.isEmpty) name = serverId.isNotEmpty ? serverId : id;
  final map = _wardogsMapLabel(item['map'], _wardogsSkyFromItem(item));
  final region = formatWardogsRegion(s(item['region'], 32));
  final mode = _wardogsModeLabel(item['mode'], item['rulesets']);
  var queueWaiting = 0;
  final rawQueue = item['queue'];
  if (rawQueue is Map) {
    final w = rawQueue['waiting'];
    if (w is int) {
      queueWaiting = w.clamp(0, 999);
    } else if (w is String) {
      queueWaiting = (tryInt(w.trim()) ?? 0).clamp(0, 999);
    }
  }
  final version = switch (typeRaw) {
    'community' => 'Community',
    'official' => 'Official',
    '' => '',
    _ => typeRaw[0].toUpperCase() + typeRaw.substring(1),
  };
  final joinCode = _validWardogsDetailSegment(serverId)
      ? serverId
      : (_validWardogsDetailSegment(id) ? id : '');
  final rawSky = _wardogsRawSkyFromItem(item);
  return ServerRecord(
    name: name,
    game: gameName,
    gameKey: 'wardogs',
    players: n(item['players']),
    max: n(item['maxPlayers']),
    map: map,
    mode: mode,
    region: region,
    queue: queueWaiting,
    password: item['passwordProtected'] == true,
    version: version,
    invite: invite,
    joinCode: joinCode,
    pingMs: 0,
    host: '',
    port: 0,
    queryPort: 0,
    raw: rawSky.isEmpty ? null : <String, String>{'wardogs_sky': rawSky},
  );
}

String _cleanWardogsAttr(Object? raw, {int max = 160}) {
  if (raw == null) return '';
  var s = raw is String ? raw : '$raw';
  s = TextSafe.clean(s, max).trim();
  final isFloat = s.toLowerCase().startsWith('float:');
  s = s.replaceFirst(_wardogsAttrPrefixRx, '').trim();
  if (isFloat && RegExp(r'^-?\d+\.\d+$').hasMatch(s)) {
    s = s.replaceFirstMapped(_wardogsTrailingZerosRx, (m) => m.group(1) ?? '');
  }
  return s;
}

String _formatWardogsRange(Object? raw) {
  if (raw is! Map) return '';
  int? parseBound(Object? v) => v is int ? v : (v is String ? tryInt(v.trim()) : null);
  final lo = parseBound(raw['min']);
  final hi = parseBound(raw['max']);
  if (lo == null && hi == null) return '';
  final minVal = lo ?? 0;
  final maxVal = hi ?? 0;
  if (minVal <= 0 && maxVal <= 0) return 'Any';
  if (minVal > 0 && maxVal <= 0) return '$minVal+';
  if (minVal <= 0 && maxVal > 0) return '0 - $maxVal';
  return '$minVal - $maxVal';
}

Map<String, String> _parseWardogsRules(Map<dynamic, dynamic> item) {
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  final rules = <String, String>{};
  void put(String k, String v) {
    final clean = TextSafe.clean(v, 200).trim();
    if (clean.isNotEmpty) rules[k] = clean;
  }

  final attrs = item['attributes'] is Map ? item['attributes'] as Map : const <dynamic, dynamic>{};
  final weather = _wardogsSkyFromItem(item);
  if (weather.isNotEmpty) put('Weather', weather);

  final region = formatWardogsRegion(s(item['region'], 32));
  if (region.isNotEmpty) put('Region', region);

  final modeBase = _wardogsModeLabel(item['mode'], item['rulesets']);
  if (modeBase.isNotEmpty) put('Mode', modeBase);

  final rawMode = item['mode'];
  var experience = rawMode is Map ? s(rawMode['experience'], 128) : '';
  if (experience.isEmpty) experience = _cleanWardogsAttr(attrs['Experience'], max: 128);
  if (experience.isNotEmpty) put('Experience', experience);

  if (rawMode is Map && rawMode['modifiers'] is List) {
    final mods = [
      for (final m in (rawMode['modifiers'] as List).take(8))
        if (s(m, 48).isNotEmpty) s(m, 48),
    ];
    if (mods.isNotEmpty) put('Modifiers', mods.join(', '));
  }

  if (item['rulesets'] is List) {
    final rs = [
      for (final r in (item['rulesets'] as List).take(8))
        if (s(r, 48).isNotEmpty) s(r, 48),
    ];
    if (rs.isNotEmpty) put('Rulesets', rs.join(', '));
  }

  final scorePeriod = _cleanWardogsAttr(attrs['ScorePeriod'], max: 32);
  if (scorePeriod.isNotEmpty) put('ScorePeriod', '${scorePeriod}s');

  final queue = item['queue'];
  if (queue is Map) {
    final waiting = queue['waiting'] is int ? (queue['waiting'] as int).clamp(0, 10000) : null;
    final full = queue['full'] == true;
    if (waiting != null) {
      put('Queue', full ? '$waiting waiting (full)' : '$waiting waiting');
    } else if (full) {
      put('Queue', 'Full');
    }
  }

  final build = item['build'];
  var cl = build is Map ? _cleanWardogsAttr(build['changelist'], max: 32) : '';
  var cfg = build is Map ? _cleanWardogsAttr(build['configuration'], max: 32) : '';
  if (cl.isEmpty) cl = _cleanWardogsAttr(attrs['CL'], max: 32);
  if (cfg.isEmpty) cfg = _cleanWardogsAttr(attrs['BuildConfiguration'], max: 32);
  if (cl.isNotEmpty && cfg.isNotEmpty) {
    put('Build', 'CL $cl ($cfg)');
  } else if (cl.isNotEmpty) {
    put('Build', 'CL $cl');
  } else if (cfg.isNotEmpty) {
    put('Build', cfg);
  }

  final level = _formatWardogsRange(item['level']);
  if (level.isNotEmpty) put('Level', level);

  final cash = _formatWardogsRange(item['cash']);
  if (cash.isNotEmpty) put('Cash', cash);

  final progression = _cleanWardogsAttr(attrs['PERSIST_PROGRESSION'], max: 16).toLowerCase();
  if (progression == 'true') {
    put('Progression', 'Persistent');
  } else if (progression == 'false') {
    put('Progression', 'Off');
  }

  final maxSpec = _cleanWardogsAttr(attrs['MaxSpectators'], max: 16);
  if (maxSpec.isNotEmpty) put('Max Spectators', maxSpec);

  final joinCode = s(item['serverId'], 128);
  if (joinCode.isNotEmpty) put('Join Code', joinCode);

  return rules;
}

bool _wardogsDetailMatchesRequested(
  String requestedPrimary,
  String requestedFallback,
  String respId,
  String respServerId,
) {
  final req = <String>{
    if (requestedPrimary.isNotEmpty) requestedPrimary.toLowerCase(),
    if (requestedFallback.isNotEmpty) requestedFallback.toLowerCase(),
  };
  if (req.isEmpty) return false;
  if (respId.isNotEmpty && req.contains(respId.toLowerCase())) return true;
  if (respServerId.isNotEmpty && req.contains(respServerId.toLowerCase())) return true;
  return false;
}

WardogsDetail? _parseWardogsDetailChecked(
  String json,
  String gameName, {
  String? expectedPrimary,
  String? expectedFallback,
}) {
  if (json.length > wardogsMax) return null;
  final doc = boundedJson(json, maxChars: wardogsMax, maxDepth: 12);
  if (doc is! Map) return null;
  final item = doc['data'] is Map ? doc['data'] as Map : doc;
  if (expectedPrimary != null) {
    String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
    final respId = s(item['id'], 128);
    final respServerId = s(item['serverId'], 128);
    if (!_wardogsDetailMatchesRequested(expectedPrimary, expectedFallback ?? '', respId, respServerId)) {
      return null;
    }
  }
  final rec = _parseWardogsItem(item, gameName);
  if (rec == null) return null;
  final rules = _parseWardogsRules(item);
  final rawSky = _wardogsRawSkyFromItem(item);
  final recRaw = rawSky.isEmpty
      ? rules
      : <String, String>{...rules, 'wardogs_sky': rawSky};
  return WardogsDetail(
    record: recRaw.isEmpty ? rec : rec.copyWith(raw: recRaw),
    rules: rules,
  );
}

/// Parses a single WARDOGS `/v1/servers/{serverId}` detail JSON payload (including `attributes.Sky` and clean rules).
WardogsDetail? parseWardogsDetail(String json, String gameName) => _parseWardogsDetailChecked(json, gameName);

/// Fetches live details for one WARDOGS server from `GET https://api.wardogservers.com/v1/servers/{serverId}`.
/// Enforces strict host allowlist (`api.wardogservers.com`), 8 s timeout, response-ID verification, singleflight
/// coalescing (including when [forceRefresh] is true), and a 120 s in-memory cache per server ID.
/// Returns null on invalid key, identity mismatch, network error, or non-2xx response.
Future<WardogsDetail?> wardogsServerDetail(
  QueryEnv env,
  String serverKey, {
  String gameName = 'WARDOGS',
  bool forceRefresh = false,
  void Function(int status)? onStatus,
  void Function(int seconds)? onRetryAfter,
  DateTime Function()? wallNow,
}) async {
  final resolved = _resolveWardogsDetailIds(serverKey);
  final primary = resolved.primary;
  final fallback = resolved.fallback;
  if (primary.isEmpty) return null;

  final cache = _wardogsDetailCache[env] ??= LinkedHashMap<String, ({int atMs, WardogsDetail detail})>();
  final nowMs = env.clock.nowMs();

  WardogsDetail? cacheHit(String k) {
    if (k.isEmpty) return null;
    final entry = cache[k];
    if (entry == null) return null;
    final age = nowMs - entry.atMs;
    if (age < 0 || age >= wardogsDetailCacheTtlMs) {
      cache.remove(k);
      return null;
    }
    cache.remove(k);
    cache[k] = entry;
    return entry.detail;
  }

  if (!forceRefresh) {
    final hit = cacheHit(primary) ?? cacheHit(fallback);
    if (hit != null) return hit;
  }

  final inFlight =
      _wardogsDetailInFlight[env] ??= <String, Completer<({WardogsDetail? detail, int? status, int? retryAfterSec})>>{};
  final existing = inFlight[primary];
  if (existing != null) {
    final shared = await existing.future;
    if (shared.status != null) onStatus?.call(shared.status!);
    if (shared.retryAfterSec != null) onRetryAfter?.call(shared.retryAfterSec!);
    return shared.detail;
  }

  Future<({WardogsDetail? detail, int? status, int? retryAfterSec})> load() async {
    try {
      Future<HttpAnswer?> getId(String id) async {
        final url = '$wardogsDetailBaseUrl${Uri.encodeComponent(id)}';
        if (!_allowedWardogsDetailUrl(url)) return null;
        return env.net.getUrl(
          url,
          maxBytes: wardogsDetailMax,
          timeoutMs: wardogsDetailTimeoutMs,
          headers: const {'accept': 'application/json'},
        );
      }

      var answer = await getId(primary);
      if ((answer == null || answer.status == 404) && fallback.isNotEmpty && fallback != primary) {
        answer = await getId(fallback);
      }
      if (answer == null) {
        return const (detail: null, status: null, retryAfterSec: null);
      }
      final retryAfter = (answer.status == 429 || answer.status == 503)
          ? _parseRetryAfterSeconds(answer.headers['retry-after'], wallNow?.call().toUtc())
          : null;
      if (answer.status < 200 || answer.status > 299) {
        return (detail: null, status: answer.status, retryAfterSec: retryAfter);
      }
      final detail = _parseWardogsDetailChecked(
        utf8.decode(answer.body, allowMalformed: true),
        gameName,
        expectedPrimary: primary,
        expectedFallback: fallback,
      );
      if (detail == null) {
        return (detail: null, status: answer.status, retryAfterSec: null);
      }

      final storedAt = env.clock.nowMs();
      void put(String k) {
        if (k.isEmpty) return;
        cache.remove(k);
        cache[k] = (atMs: storedAt, detail: detail);
        while (cache.length > wardogsDetailCacheMax) {
          cache.remove(cache.keys.first);
        }
      }

      put(primary);
      put(fallback);
      return (detail: detail, status: answer.status, retryAfterSec: null);
    } on Object {
      return const (detail: null, status: null, retryAfterSec: null);
    }
  }

  final done = Completer<({WardogsDetail? detail, int? status, int? retryAfterSec})>();
  inFlight[primary] = done;
  ({WardogsDetail? detail, int? status, int? retryAfterSec}) result =
      const (detail: null, status: null, retryAfterSec: null);
  try {
    result = await load();
    done.complete(result);
  } on Object {
    if (!done.isCompleted) {
      done.complete(const (detail: null, status: null, retryAfterSec: null));
    }
  } finally {
    if (identical(inFlight[primary], done)) {
      inFlight.remove(primary);
    }
  }
  if (result.status != null) onStatus?.call(result.status!);
  if (result.retryAfterSec != null) onRetryAfter?.call(result.retryAfterSec!);
  return result.detail;
}

/// Parses the WARDOGS `/v1/snapshot` JSON payload into invite-only [ServerRecord] rows.
List<ServerRecord> parseWardogs(String json, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > wardogsMax) return out;
  final doc = boundedJson(json, maxChars: wardogsMax, maxDepth: 12);
  List<dynamic>? list;
  if (doc is Map) {
    final data = doc['data'];
    if (data is List) {
      list = data;
    } else if (doc['servers'] is List) {
      list = doc['servers'] as List;
    } else if (data is Map && data['servers'] is List) {
      list = data['servers'] as List;
    }
  }
  if (list == null) return out;
  final have = <String>{};
  var seen = 0;
  for (final item in list) {
    if (++seen > wardogsEntries) break;
    if (item is! Map) continue;
    final rec = _parseWardogsItem(item, gameName);
    if (rec != null && have.add(rec.invite)) out.add(rec);
  }
  return out;
}

/// Fetches the WARDOGS snapshot server list (supports ETag / 304 caching per [env]).
Future<MasterResult> wardogsMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.isEmpty ? _listUrl(env, 'wardogs', wardogsUrl) : arg;
  if (!_https(url)) return const MasterResult([], 'The WARDOGS server list address must be https.');
  final cache = _wardogsEtagCache[env] ??= <String, ({String etag, List<ServerRecord> rows})>{};
  final cached = cache[url];
  final headers = <String, String>{
    'accept': 'application/json',
    if (cached != null && cached.etag.isNotEmpty) 'if-none-match': cached.etag,
  };
  final a = await _masterGet(env, d, 'wardogs', url, maxBytes: wardogsMax, timeoutMs: 15000, headers: headers);
  if (a == null) return const MasterResult([], 'The WARDOGS server list did not answer.');
  if (a.status == 304 && cached != null) {
    final rows = cached.rows.take(run.limit).toList();
    return MasterResult(rows, rows.isEmpty ? 'The WARDOGS server list has no servers right now.' : '');
  }
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The WARDOGS server list answered ${a.status}.');
  final parsed = parseWardogs(utf8.decode(a.body, allowMalformed: true), d.name);
  final etag = (a.headers['etag'] ?? '').trim();
  if (etag.isNotEmpty) {
    if (cache.length >= 8) cache.clear();
    cache[url] = (etag: etag, rows: parsed);
  }
  final rows = parsed.take(run.limit).toList();
  if (rows.isEmpty) return const MasterResult([], 'The WARDOGS server list has no servers right now.');
  return MasterResult(rows);
}

// Space Station 14 Hub HTTPS JSON server list (`ss14:`).
const String ss14Url = 'https://hub.spacestation14.com/api/servers';
const int ss14Max = 4 * 1024 * 1024, ss14Entries = 5000;

const Map<String, String> _ss14RegionNames = {
  'eu_w': 'EU West',
  'eu_e': 'EU East',
  'am_n_e': 'NA East',
  'am_n_c': 'NA Central',
  'am_n_w': 'NA West',
  'am_s_e': 'SA East',
  'am_s_w': 'SA West',
  'as_e': 'Asia East',
  'as_se': 'Asia SE',
  'oc': 'Oceania',
};

String _ss14RegionOfTags(Object? rawTags) {
  if (rawTags is! List) return '';
  for (final t in rawTags.take(32)) {
    if (t is! String) continue;
    final lower = t.trim().toLowerCase();
    if (!lower.startsWith('region:')) continue;
    final slug = lower.substring(7).trim();
    if (slug.isEmpty) continue;
    final known = _ss14RegionNames[slug];
    if (known != null) return known;
  }
  return '';
}

/// Parses the Space Station 14 Hub `/api/servers` JSON array into [ServerRecord] rows.
List<ServerRecord> parseSs14(String json, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > ss14Max) return out;
  final doc = boundedJson(json, maxChars: ss14Max, maxDepth: 10);
  if (doc is! List) return out;
  final have = <String>{};
  var seen = 0;
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  int n(Object? v, int hi) => (v is int ? v : (v is String ? tryInt(v) ?? 0 : 0)).clamp(0, hi);
  for (final item in doc) {
    if (++seen > ss14Entries) break;
    if (item is! Map) continue;
    final rawAddr = item['address'];
    if (rawAddr is! String) continue;
    final addr = rawAddr.trim();
    if (!validSs14JoinUrl(addr)) continue;
    final uri = Uri.tryParse(addr);
    if (uri == null || uri.host.isEmpty || lanByText(uri.host) == true) continue;
    final normKey = addr.toLowerCase().replaceFirst(RegExp(r'/$'), '');
    if (!have.add(normKey)) continue;
    final st = item['statusData'] is Map ? item['statusData'] as Map : const <Object?, Object?>{};
    final name = s(st['name'], 120);
    final rawTags = st['tags'];
    final tagsList = rawTags is List
        ? [for (final t in rawTags.take(16)) if (t is String && s(t, 32).isNotEmpty) s(t, 32)]
        : const <String>[];
    final raw = <String, String>{
      'source': 'SS14 Hub (HTTPS)',
      'address': addr,
      if (s(st['preset'], 64).isNotEmpty) 'preset': s(st['preset'], 64),
      if (st['run_level'] is int) 'run_level': '${st['run_level']}',
      if (st['round_id'] is int) 'round_id': '${st['round_id']}',
      if (st['soft_max_players'] is int) 'soft_max_players': '${st['soft_max_players']}',
      if (s(st['round_start_time'], 40).isNotEmpty) 'round_start_time': s(st['round_start_time'], 40),
      if (tagsList.isNotEmpty) 'tags': tagsList.join(', '),
      if (st['panic_bunker'] is bool) 'panic_bunker': '${st['panic_bunker']}',
      if (st['baby_jail'] is bool) 'baby_jail': '${st['baby_jail']}',
    };
    out.add(ServerRecord(
      name: name.isNotEmpty ? name : uri.host,
      game: gameName,
      gameKey: 'ss14',
      players: n(st['players'], 10000),
      max: n(st['soft_max_players'], 10000),
      map: s(st['map'], 64),
      mode: s(st['preset'], 64),
      region: _ss14RegionOfTags(rawTags),
      queue: n(st['queue'], 999),
      invite: addr,
      pingMs: 0,
      host: '',
      port: 0,
      queryPort: 0,
      raw: raw,
    ));
  }
  return out;
}

/// Fetches the Space Station 14 Hub server list.
Future<MasterResult> ss14Master(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.startsWith('https://') ? arg : _listUrl(env, 'ss14', ss14Url);
  if (!_https(url)) return const MasterResult([], 'The Space Station 14 server list address must be https.');
  final a = await _masterGet(env, d, 'ss14', url, maxBytes: ss14Max, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The Space Station 14 server list did not answer.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The Space Station 14 server list answered ${a.status}.');
  final list = parseSs14(utf8.decode(a.body, allowMalformed: true), d.name).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The Space Station 14 server list has no servers right now.');
  return MasterResult(list);
}

// Luanti (formerly Minetest) HTTPS JSON server list (`luanti:`).
const String luantiUrl = 'https://servers.luanti.org/list';
const int luantiMax = 8 * 1024 * 1024, luantiEntries = 5000;

bool _luantiHostOk(String addr) {
  if (addr.isEmpty || addr.length > 100) return false;
  if (v4Bytes(addr) != null) return publicV4(addr);
  return safeJoinHost(addr) && addr.contains('.') && lanByText(addr) != true;
}

/// Parses the Luanti `/list` JSON payload into [ServerRecord] rows.
List<ServerRecord> parseLuanti(String json, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > luantiMax) return out;
  final doc = boundedJson(json, maxChars: luantiMax, maxDepth: 10);
  if (doc is! Map || doc['list'] is! List) return out;
  final have = <String>{};
  var seen = 0;
  String s(Object? v, int max) => v is String ? TextSafe.clean(v, max).trim() : '';
  int n(Object? v, int hi) => (v is int ? v : (v is String ? tryInt(v) ?? 0 : 0)).clamp(0, hi);
  for (final item in doc['list'] as List) {
    if (++seen > luantiEntries) break;
    if (item is! Map) continue;
    final rawAddr = item['address'];
    final port = item['port'];
    if (rawAddr is! String || port is! int || port < 1 || port > 65535) continue;
    final addr = rawAddr.trim();
    if (!_luantiHostOk(addr)) continue;
    if (!have.add('${addr.toLowerCase()}:$port')) continue;
    final name = s(item['name'], 120);
    final gameId = s(item['gameid'], 64);
    final gameIdLow = gameId.toLowerCase();
    final mode = (gameIdLow == 'luanti' || gameIdLow == 'minetest') ? '' : gameId;
    out.add(ServerRecord(
      name: name.isNotEmpty ? name : '$addr:$port',
      game: gameName,
      gameKey: 'luanti',
      players: n(item['clients'], 10000),
      max: n(item['clients_max'], 10000),
      map: s(item['mapgen'], 64),
      mode: mode,
      password: item['password'] == true,
      version: s(item['version'], 40),
      desc: s(item['description'], 200),
      pingMs: 0,
      host: addr,
      port: port,
      queryPort: port,
    ));
  }
  return out;
}

/// Fetches the Luanti HTTPS server list.
Future<MasterResult> luantiMaster(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.startsWith('https://') ? arg : _listUrl(env, 'luanti', luantiUrl);
  if (!_https(url)) return const MasterResult([], 'The Luanti server list address must be https.');
  final a = await _masterGet(env, d, 'luanti', url, maxBytes: luantiMax, timeoutMs: 15000);
  if (a == null) return const MasterResult([], 'The Luanti server list did not answer.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The Luanti server list answered ${a.status}.');
  final list = parseLuanti(utf8.decode(a.body, allowMalformed: true), d.name).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The Luanti server list has no servers right now.');
  return MasterResult(list);
}

// OpenRCT2 HTTPS JSON server list (`openrct2:`).
const String openRct2Url = 'https://servers.openrct2.io/';
const int openRct2Max = 4 * 1024 * 1024, openRct2Entries = 2000;
final RegExp _openRct2FmtRx = RegExp(r'\{[A-Z0-9_]{1,24}\}');

/// Strips OpenRCT2 inline color and formatting tokens such as `{YELLOW}` or `{TOPAZ}`.
String stripOpenRct2Format(String text) => text.replaceAll(_openRct2FmtRx, '').replaceAll(RegExp(r'\s+'), ' ').trim();

String _openRct2FirstPublicV4(Object? ipField) {
  if (ipField is Map && ipField['v4'] is List) {
    for (final v in (ipField['v4'] as List).take(8)) {
      if (v is String && v4Bytes(v.trim()) != null && publicV4(v.trim())) {
        return v.trim();
      }
    }
  }
  return '';
}

/// Parses the OpenRCT2 master server JSON payload (`{"servers":[...]}`) into [ServerRecord] rows.
List<ServerRecord> parseOpenRct2(String json, String gameName) {
  final out = <ServerRecord>[];
  if (json.length > openRct2Max) return out;
  final doc = boundedJson(json, maxChars: openRct2Max, maxDepth: 10);
  if (doc is! Map || doc['servers'] is! List) return out;
  final have = <String>{};
  var seen = 0;
  String s(Object? v, int max) => v is String ? TextSafe.clean(stripOpenRct2Format(v), max).trim() : '';
  int n(Object? v, int hi) => (v is int ? v : (v is String ? tryInt(v) ?? 0 : 0)).clamp(0, hi);
  for (final item in doc['servers'] as List) {
    if (++seen > openRct2Entries) break;
    if (item is! Map) continue;
    final ip = _openRct2FirstPublicV4(item['ip']);
    final port = item['port'];
    if (ip.isEmpty || port is! int || port < 1 || port > 65535) continue;
    if (!have.add('$ip:$port')) continue;
    final name = s(item['name'], 120);
    var map = '';
    final gi = item['gameInfo'];
    if (gi is Map && gi['mapSize'] is Map) {
      final ms = gi['mapSize'] as Map;
      final mx = ms['x'], my = ms['y'];
      if (mx is int && my is int && mx > 0 && my > 0 && mx <= 9999 && my <= 9999) {
        map = '${mx}x$my';
      }
    }
    out.add(ServerRecord(
      name: name.isNotEmpty ? name : '$ip:$port',
      game: gameName,
      gameKey: 'openrct2',
      players: n(item['players'], 1000),
      max: n(item['maxPlayers'], 1000),
      map: map,
      password: item['requiresPassword'] == true,
      version: item['version'] is String ? TextSafe.clean(item['version'] as String, 40).trim() : '',
      desc: s(item['description'], 200),
      pingMs: 0,
      host: ip,
      port: port,
      queryPort: port,
    ));
  }
  return out;
}

/// Fetches the OpenRCT2 HTTPS JSON server list.
Future<MasterResult> openRct2Master(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final arg = sourceArg(source).trim();
  final url = arg.startsWith('https://') ? arg : _listUrl(env, 'openrct2', openRct2Url);
  if (!_https(url)) return const MasterResult([], 'The OpenRCT2 server list address must be https.');
  final a = await _masterGet(env, d, 'openrct2', url, maxBytes: openRct2Max, timeoutMs: 15000, headers: const {'accept': 'application/json'});
  if (a == null) return const MasterResult([], 'The OpenRCT2 server list did not answer.');
  if (a.status < 200 || a.status > 299) return MasterResult([], 'The OpenRCT2 server list answered ${a.status}.');
  final list = parseOpenRct2(utf8.decode(a.body, allowMalformed: true), d.name).take(run.limit).toList();
  if (list.isEmpty) return const MasterResult([], 'The OpenRCT2 server list has no servers right now.');
  return MasterResult(list);
}
