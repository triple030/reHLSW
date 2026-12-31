/// Live master server and Steam Web API key tester for Settings > Master Servers.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/json_bounded.dart';
import '../common/plain_failure.dart';
import '../query/family.dart';
import '../query/gate.dart';
import '../query/list_filter.dart';
import '../query/record.dart';
import '../query/transport.dart';
import 'feed_auth.dart';
import 'gamespy2_masters.dart';
import 'https_masters.dart';
import 'quake_masters.dart';
import 'slots.dart';
import 'static_feed.dart';
import 'static_feed_web.dart' if (dart.library.io) 'static_feed_io.dart' show transportUnpacksGzip;
import 'steam_api.dart';
import 'tcp_masters.dart';
import 'udp_master.dart';

/// Result of testing one master server entry or the Steam Web API key.
class MasterProbeResult {
  const MasterProbeResult({
    required this.master,
    required this.ip,
    required this.port,
    required this.ok,
    required this.count,
    required this.ms,
    this.note = '',
    this.showCount = true,
  });

  final String master;
  final String ip;
  final int port;
  final bool ok;
  final int count;
  final int ms;
  final String note;
  final bool showCount;

  /// One compact status line for the Settings > Master Servers log box.
  String formatLine() {
    final addr = ip.isNotEmpty
        ? '$master ($ip${port > 0 ? ':$port' : ''})'
        : (port > 0 ? '$master (port $port)' : master);
    final tag = ok ? '[OK]   ' : '[FAIL] ';
    if (ok) {
      if (!showCount) {
        return '$tag $addr: ${note.isNotEmpty ? note : 'reachable'}, $ms ms';
      }
      final extra = note.isNotEmpty ? ' ($note)' : '';
      return '$tag $addr: $count servers$extra, $ms ms';
    }
    return '$tag $addr: ${note.isNotEmpty ? note : 'not reachable'}, $ms ms';
  }
}

/// Validates and tests a Steam Web API key live against api.steampowered.com.
Future<MasterProbeResult> testSteamApiKey(QueryEnv env, String rawKey) async {
  final key = rawKey.trim();
  if (!RegExp(r'^[0-9A-Fa-f]{32}$').hasMatch(key)) {
    return const MasterProbeResult(
      master: 'api.steampowered.com',
      ip: '',
      port: 443,
      ok: false,
      count: 0,
      ms: 0,
      note: 'A Steam Web API key has 32 hexadecimal characters.',
      showCount: false,
    );
  }
  final t0 = env.clock.nowMs();
  final ip = await env.net.resolve('api.steampowered.com', 4000);
  if (ip == null) {
    return MasterProbeResult(
      master: 'api.steampowered.com',
      ip: '',
      port: 443,
      ok: false,
      count: 0,
      ms: env.clock.nowMs() - t0,
      note: 'DNS lookup failed',
      showCount: false,
    );
  }
  final reqStart = env.clock.nowMs();
  try {
    final r = await env.net.getUrl(
      '$steamApiUrl?key=$key&limit=1&filter=%5Cappid%5C730',
      maxBytes: 65536,
      timeoutMs: 10000,
    );
    final ms = env.clock.nowMs() - reqStart;
    if (r == null) {
      return MasterProbeResult(
        master: 'api.steampowered.com',
        ip: ip,
        port: 443,
        ok: false,
        count: 0,
        ms: ms,
        note: 'No response from Steam Web API',
        showCount: false,
      );
    }
    if (r.status == 200) {
      return MasterProbeResult(
        master: 'api.steampowered.com',
        ip: ip,
        port: 443,
        ok: true,
        count: 1,
        ms: ms,
        note: 'Key accepted by Steam',
        showCount: false,
      );
    }
    if (r.status == 403) {
      return MasterProbeResult(
        master: 'api.steampowered.com',
        ip: ip,
        port: 443,
        ok: false,
        count: 0,
        ms: ms,
        note: 'Steam rejected this key (403)',
        showCount: false,
      );
    }
    return MasterProbeResult(
      master: 'api.steampowered.com',
      ip: ip,
      port: 443,
      ok: false,
      count: 0,
      ms: ms,
      note: 'Steam answered HTTP ${r.status}',
      showCount: false,
    );
  } catch (e) {
    return MasterProbeResult(
      master: 'api.steampowered.com',
      ip: ip,
      port: 443,
      ok: false,
      count: 0,
      ms: env.clock.nowMs() - t0,
      note: 'Request failed: ${_redactSteamKey(plainFailure(e), key)}',
      showCount: false,
    );
  }
}

final RegExp _steamQueryKey = RegExp(r'([?&]key=)[^&\s"<>]+', caseSensitive: false);
final RegExp _steamHex32 = RegExp(r'\b[0-9A-Fa-f]{32}\b');

String _redactSteamKey(String text, String key) {
  var out = text.replaceAllMapped(_steamQueryKey, (m) => '${m.group(1)}****');
  if (key.isNotEmpty) {
    out = out.replaceAll(RegExp(RegExp.escape(key), caseSensitive: false), '****');
  }
  return out.replaceAll(_steamHex32, '****');
}

/// Validates and probes a static CDN feed URL by fetching `<feedUrl>/index.json.gz`.
/// Performs HTTPS GET directly without requiring a separate socket DNS lookup (works behind proxies and in browsers).
Future<MasterProbeResult> testStaticFeed(
  QueryEnv env,
  String rawUrl, {
  bool allowLocal = false,
  FeedAuth? auth,
  DateTime Function()? wallNow,
}) async {
  final base = normalizeFeedUrl(rawUrl, allowLocal: allowLocal);
  if (base == null) {
    return const MasterProbeResult(
      master: 'Feed URL',
      ip: '',
      port: 0,
      ok: false,
      count: 0,
      ms: 0,
      note: 'Feed URL must be a valid https:// address.',
      showCount: false,
    );
  }
  final uri = Uri.parse(base);
  final host = uri.host;
  final displayHost = uri.hasPort && uri.port != 443 ? '$host:${uri.port}' : host;
  final indexUrl = '$base/index.json.gz';
  if (auth != null && !auth.isConfigured && auth.isOfficialFeedUrl(indexUrl)) {
    return MasterProbeResult(
      master: displayHost,
      ip: '',
      port: 0,
      ok: false,
      count: 0,
      ms: 0,
      note: 'This build does not include credentials for the official hosted feed.',
      showCount: false,
    );
  }
  final nowFn = wallNow ?? (() => DateTime.now().toUtc());
  final signedOfficial = auth != null && auth.isConfigured && auth.isOfficialFeedUrl(indexUrl);
  final baseHeaders = <String, String>{if (!transportUnpacksGzip) 'accept-encoding': 'gzip'};
  Map<String, String> buildHeaders({int? clockOffsetSec}) {
    if (!signedOfficial) return baseHeaders;
    final localSec = nowFn().toUtc().millisecondsSinceEpoch ~/ 1000;
    return <String, String>{
      ...baseHeaders,
      ...auth.signHeaders(
        url: indexUrl,
        method: 'GET',
        nowSec: localSec,
        clockOffsetSec: clockOffsetSec,
      ),
    };
  }

  final maxBytes = transportUnpacksGzip ? 4 * 1024 * 1024 : 1024 * 1024;
  const probeTimeoutMs = 10000;
  final reqStart = env.clock.nowMs();
  try {
    var ans = await env.net.getUrl(
      indexUrl,
      maxBytes: maxBytes,
      timeoutMs: probeTimeoutMs,
      headers: buildHeaders(),
    );
    if (ans != null && ans.status == 403 && signedOfficial) {
      String? dateHeader;
      for (final e in ans.headers.entries) {
        if (e.key.toLowerCase() == 'date') {
          dateHeader = e.value;
          break;
        }
      }
      final localSec = nowFn().toUtc().millisecondsSinceEpoch ~/ 1000;
      final candidateOffset = auth.candidateClockOffsetSec(dateHeader: dateHeader, localSec: localSec);
      final elapsedMs = env.clock.nowMs() - reqStart;
      final remainingMs = probeTimeoutMs - (elapsedMs > 0 ? elapsedMs : 0);
      if (candidateOffset != null && remainingMs > 0) {
        final retryAns = await env.net.getUrl(
          indexUrl,
          maxBytes: maxBytes,
          timeoutMs: remainingMs,
          headers: buildHeaders(clockOffsetSec: candidateOffset),
        );
        if (retryAns != null && (retryAns.status == 200 || retryAns.status == 304 || retryAns.status == 404)) {
          auth.commitClockOffsetSec(candidateOffset);
        }
        ans = retryAns;
      }
    }
    final ms = env.clock.nowMs() - reqStart;
    if (ans == null) {
      return MasterProbeResult(
        master: displayHost,
        ip: '',
        port: 0,
        ok: false,
        count: 0,
        ms: ms,
        note: 'No response from feed',
        showCount: false,
      );
    }
    if (ans.status < 200 || ans.status > 299) {
      return MasterProbeResult(
        master: displayHost,
        ip: '',
        port: 0,
        ok: false,
        count: 0,
        ms: ms,
        note: 'Feed answered HTTP ${ans.status}',
        showCount: false,
      );
    }
    final body = ans.body;
    // by the first bytes only: a browser unpacks the body and leaves the content-encoding header
    final looksGzip = body.length >= 2 && body[0] == 0x1f && body[1] == 0x8b;
    final raw = looksGzip ? boundedGunzip(body, maxBytes: 4 * 1024 * 1024) : body;
    if (raw == null || raw.isEmpty) {
      return MasterProbeResult(
        master: displayHost,
        ip: '',
        port: 0,
        ok: false,
        count: 0,
        ms: ms,
        note: 'Invalid gzip payload',
        showCount: false,
      );
    }
    final doc = boundedJson(utf8.decode(raw, allowMalformed: true), maxChars: 4 * 1024 * 1024, maxDepth: 8);
    if (doc is! Map || doc['v'] != staticFeedSchemaVersion || doc['games'] is! Map) {
      return MasterProbeResult(
        master: displayHost,
        ip: '',
        port: 0,
        ok: false,
        count: 0,
        ms: ms,
        note: 'Invalid feed index',
        showCount: false,
      );
    }
    final gamesCount = (doc['games'] as Map).length;
    final gamesLabel = gamesCount == 1 ? '1 game' : '$gamesCount games';
    return MasterProbeResult(
      master: displayHost,
      ip: '',
      port: 0,
      ok: true,
      count: gamesCount,
      ms: ms,
      note: gamesLabel,
      showCount: false,
    );
  } catch (e) {
    return MasterProbeResult(
      master: displayHost,
      ip: '',
      port: 0,
      ok: false,
      count: 0,
      ms: env.clock.nowMs() - reqStart,
      note: 'Request failed: ${plainFailure(e)}',
      showCount: false,
    );
  }
}

/// Parses one master server entry ("host", "host:port", "host/port", "host/port/proto").
({String host, int port, String proto, String display}) parseMasterTarget(String rawEntry, int defaultPort) {
  final trimmed = rawEntry.trim();
  final slash = trimmed.split('/');
  final (host, parsedPort) = splitHostPort(slash[0], defaultPort);
  final port = slash.length > 1 ? portOf(trimmed, parsedPort) : parsedPort;
  final proto = slash.length >= 3 ? slash[2].trim() : '';
  final display = port > 0 && port != defaultPort ? '$host:$port' : host;
  return (host: host, port: port, proto: proto, display: display);
}

/// Queries a single master server entry live, reporting resolved IP, elapsed ms, and server count or reachability.
Future<MasterProbeResult> testMasterEntry(QueryEnv env, GameDef d, MasterSlot slot, String rawEntry) async {
  if (slot.id == 'iw4x') {
    return _testIw4xEntry(env, d, rawEntry);
  }
  final target = parseMasterTarget(rawEntry, slot.defaultPort);
  final host = target.host;
  final port = target.port;
  if (host.isEmpty) {
    return const MasterProbeResult(master: '', ip: '', port: 0, ok: false, count: 0, ms: 0, note: 'Empty master entry');
  }
  final t0 = env.clock.nowMs();
  final ip = await env.net.resolve(host, 4000);
  if (ip == null) {
    return MasterProbeResult(
      master: target.display,
      ip: '',
      port: port,
      ok: false,
      count: 0,
      ms: env.clock.nowMs() - t0,
      note: 'DNS lookup failed',
    );
  }

  // 03 rule 64a: a tested entry is an address somebody typed. Its packets pass the program's gate and count in its
  // traffic like those to any server; the test's own gates (no wait between its requests) mark nothing in the program's.
  final probeNet = _TimingNetwork(env.net, env.clock);
  final probeWire = WireGate(env.clock);
  final probeEnv = QueryEnv(
    catalog: env.catalog,
    net: probeNet,
    clock: env.clock,
    wire: probeWire,
    masters: MasterGate(env.clock, probeWire, gapMs: 500),
  );

  var count = 0;
  var answered = false;
  var note = '';
  final hostPort = port > 0 ? '$host:$port' : host;

  try {
    switch (slot.id) {
      case 'won2':
        count = (await wonList(probeEnv, hostPort)).toSet().length;
      case 'dpmaster':
        for (final pr in dpmasterProtocols) {
          final list = await dpmasterList(probeEnv, hostPort, pr);
          if (list.isNotEmpty) {
            count = list.toSet().length;
            break;
          }
        }
      case 'valve':
        count = (await valveList(probeEnv, host, port > 0 ? port : 27011, r'\gamedir\cstrike', max: 3000)).length;
      case 'ut2k4':
        final r = await ut2004Query(probeEnv, host, port > 0 ? port : 28902);
        answered = r.answered;
        count = r.servers.length;
      case 'gs1':
        final gs = await _probeGamespy(probeEnv, d, hostPort);
        answered = gs.answered;
        count = gs.count;
        note = gs.note;
      case 'gs2':
        final gs2 = await _probeGamespy2(probeEnv, d, host, port > 0 ? port : 28910);
        answered = gs2.answered;
        count = gs2.count;
        note = gs2.note;
      case 'qwm':
        count = (await qwList(probeEnv, host, port > 0 ? port : 27000)).length;
      case 'q2m':
        count = (await q2List(probeEnv, host, port > 0 ? port : 27900)).length;
      case 'd3m':
        count = (await d3List(probeEnv, host, port > 0 ? port : 27650)).length;
      case 'zanm':
        count = (await zandronumList(probeEnv, host, port > 0 ? port : 15300)).length;
      case 'cubem':
        count = (await cubeList(probeEnv, host, port > 0 ? port : 28787)).length;
      case 'ottd':
        final l = await openTtdCoordinator(probeEnv, host, port > 0 ? port : 3976);
        count = l.direct.length + l.invites.length;
      case 'odamexm':
        count = (await odamexList(probeEnv, host, port > 0 ? port : 15000)).length;
      default:
        if (target.proto.isNotEmpty) {
          count = (await dpmasterList(probeEnv, hostPort, target.proto)).length;
        } else if (d.onlineSource.startsWith('gs1:') || d.onlineSource.startsWith('gsm:')) {
          final gs = await _probeGamespy(probeEnv, d, hostPort);
          answered = gs.answered;
          count = gs.count;
          note = gs.note;
        } else if (d.family == 'q3') {
          count = (await dpmasterList(probeEnv, hostPort, '68')).length;
        } else if (d.family == 'q2') {
          count = (await q2List(probeEnv, host, port > 0 ? port : 27900)).length;
        } else if (d.family == 'qw') {
          count = (await qwList(probeEnv, host, port > 0 ? port : 27000)).length;
        } else if (d.family == 'd3') {
          count = (await d3List(probeEnv, host, port > 0 ? port : 27650)).length;
        } else if (d.family == 'goldsrc') {
          count = (await wonList(probeEnv, hostPort)).toSet().length;
        }
    }
  } catch (e) {
    note = 'error: ${plainFailure(e)}';
  }

  var ok = count > 0 || answered;
  if (!ok && note.isEmpty) {
    if (slot.transport == 'TCP' && port > 0) {
      final link = await probeNet.tcp(ip, port, 5000);
      if (link != null) {
        link.close();
        ok = true;
        note = 'reachable (TCP $port), 0 servers for this game';
      } else {
        note = 'not reachable (TCP $port)';
      }
    } else {
      note = 'no answer, or list is empty (UDP)';
    }
  } else if (count == 0 && answered && note.isEmpty) {
    note = 'reachable, 0 servers for this game';
  }

  final pingMs = probeNet.rttMs ?? (env.clock.nowMs() - t0);
  return MasterProbeResult(
    master: target.display,
    ip: ip,
    port: port,
    ok: ok,
    count: count,
    ms: pingMs,
    note: note,
  );
}

/// Measures actual first-packet UDP/TCP/HTTP round-trip latency without MasterGate sleep or UDP quiet-tail waits.
class _TimingNetwork implements Network {
  _TimingNetwork(this._inner, this._clock);
  final Network _inner;
  final Clock _clock;

  int? _rttMs;
  int? get rttMs => _rttMs;

  void _recordRtt(int sendMs, int recvMs) {
    final dt = recvMs - sendMs;
    if (dt >= 0 && (_rttMs == null || dt < _rttMs!)) {
      _rttMs = dt;
    }
  }

  @override
  Future<String?> resolve(String host, int timeoutMs) => _inner.resolve(host, timeoutMs);

  @override
  Future<UdpLink?> udp(String host, int port) async {
    final link = await _inner.udp(host, port);
    return link == null ? null : _TimingUdpLink(link, _clock, _recordRtt);
  }

  @override
  Future<BulkUdp?> bulkUdp() => _inner.bulkUdp();

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    final t0 = _clock.nowMs();
    final link = await _inner.tcp(host, port, timeoutMs);
    if (link != null) {
      _recordRtt(t0, _clock.nowMs());
    }
    return link;
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async {
    final t0 = _clock.nowMs();
    final r = await _inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);
    if (r != null) {
      _recordRtt(t0, _clock.nowMs());
    }
    return r;
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    final t0 = _clock.nowMs();
    final r = await _inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
    if (r != null) {
      _recordRtt(t0, _clock.nowMs());
    }
    return r;
  }
}

class _TimingUdpLink implements UdpLink {
  _TimingUdpLink(this._inner, this._clock, this._onRtt);
  final UdpLink _inner;
  final Clock _clock;
  final void Function(int sendMs, int recvMs) _onRtt;
  int? _lastSendMs;
  bool _gotReply = false;

  @override
  Future<void> send(List<int> data) {
    _lastSendMs = _clock.nowMs();
    _gotReply = false;
    return _inner.send(data);
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async {
    final d = await _inner.receive(timeoutMs);
    if (d != null && !_gotReply && _lastSendMs != null) {
      _gotReply = true;
      _onRtt(_lastSendMs!, _clock.nowMs());
    }
    return d;
  }

  @override
  void close() => _inner.close();
}

Future<({int count, bool answered, String note})> _probeGamespy(QueryEnv env, GameDef d, String hostPort) async {
  final src = d.onlineSource;
  final pairs = src.startsWith('gsm:')
      ? [for (final p in src.substring(4).split(';')) if (p.split(':').length == 2) p.split(':')]
      : src.startsWith('gs1:')
          ? [src.substring(4).split(':')]
          : const <List<String>>[];
  if (pairs.isEmpty || pairs.first.length < 2) {
    return (count: 0, answered: false, note: 'no GameSpy game key');
  }
  final seen = <Endpoint>{};
  var answered = false;
  for (final pr in pairs) {
    final r = await gamespyQuery(env, hostPort, pr[0], pr[1]);
    if (r.answered) answered = true;
    seen.addAll(r.servers);
  }
  return (count: seen.length, answered: answered, note: '');
}

Future<({int count, bool answered, String note})> _probeGamespy2(QueryEnv env, GameDef d, String host, int port) async {
  for (final part in splitSource(d.onlineSource)) {
    if (!part.startsWith('gs2:')) continue;
    final w = part.substring(4).split(':');
    final hasHost = w.length == 3 && w[0].isNotEmpty && w[1].isNotEmpty && w[2].isNotEmpty;
    if (!hasHost && (w.length != 2 || w[0].isEmpty || w[1].isEmpty)) continue;
    final game = hasHost ? w[1] : w[0];
    final key = hasHost ? w[2] : w[1];
    final r = await gamespy2Query(env, host, port, game, key);
    return (count: r.servers.length, answered: r.answered, note: '');
  }
  return (count: 0, answered: false, note: 'no GameSpy 2 game key');
}

Future<MasterProbeResult> _testIw4xEntry(QueryEnv env, GameDef d, String rawEntry) async {
  final trimmed = rawEntry.trim();
  if (trimmed.isEmpty) {
    return const MasterProbeResult(master: '', ip: '', port: 443, ok: false, count: 0, ms: 0, note: 'Empty master entry');
  }
  final url = trimmed.startsWith('https://') ? trimmed : 'https://$trimmed/v1/servers/iw4x?protocol=153';
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    return MasterProbeResult(master: trimmed, ip: '', port: 443, ok: false, count: 0, ms: 0, note: 'Invalid IW4x HTTPS URL');
  }
  final host = uri.host;
  final port = uri.hasPort ? uri.port : 443;
  final t0 = env.clock.nowMs();
  final ip = await env.net.resolve(host, 4000);
  if (ip == null) {
    return MasterProbeResult(master: host, ip: '', port: port, ok: false, count: 0, ms: env.clock.nowMs() - t0, note: 'DNS lookup failed');
  }
  final probeNet = _TimingNetwork(env.net, env.clock);
  final probeWire = WireGate(env.clock);
  final probeEnv = QueryEnv(
    catalog: env.catalog,
    net: probeNet,
    clock: env.clock,
    wire: probeWire,
    masters: MasterGate(env.clock, probeWire, gapMs: 500),
  );
  try {
    final res = await iw4xMaster(probeEnv, d, 'iw4x:$url', const MasterRun(collect: true));
    final ok = res.rows.isNotEmpty;
    return MasterProbeResult(
      master: host,
      ip: ip,
      port: port,
      ok: ok,
      count: res.rows.length,
      ms: probeNet.rttMs ?? (env.clock.nowMs() - t0),
      note: ok ? '' : (res.note.isNotEmpty ? res.note : 'no answer'),
    );
  } catch (e) {
    return MasterProbeResult(
      master: host,
      ip: ip,
      port: port,
      ok: false,
      count: 0,
      ms: env.clock.nowMs() - t0,
      note: 'error: ${plainFailure(e)}',
    );
  }
}
