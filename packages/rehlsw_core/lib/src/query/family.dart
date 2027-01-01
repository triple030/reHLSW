/// What one query family has to know (02-queries rule 3): requests, parser, query port, probe, detail.
library;

import 'dart:typed_data';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/debug_log.dart';
import '../filter/fake_rules.dart';
import 'gate.dart';
import 'list_filter.dart';
import 'record.dart';
import 'transport.dart';

/// Everything a query needs from outside: the catalog, the network, the clock, the gates (rules 81, 87 to 90).
/// [net] is the given network behind the [WireGate]: every query, master and rcon packet passes it.
class QueryEnv {
  QueryEnv({required this.catalog, required Network net, required this.clock, QueryGate? gate, WireGate? wire, MasterGate? masters, List<String> Function(String host)? trustedPins})
      : raw = net is GatedNetwork ? net.inner : net,
        gate = gate ?? QueryGate(clock),
        wire = wire ?? (net is GatedNetwork ? net.wire : WireGate(clock)),
        trustedPins = trustedPins ?? _none {
    this.net = net is GatedNetwork ? net : GatedNetwork(net, this.wire);
    this.masters = masters ?? MasterGate(clock, this.wire);
  }
  final Catalog catalog;

  /// The network as given (platform parts that need its own type).
  final Network raw;
  late final Network net;
  final Clock clock;
  final QueryGate gate;
  final WireGate wire;
  late final MasterGate masters;

  /// 03 rule 35: the certificate pins the user trusts for a host (`trusted-certs.txt`); none by default.
  final List<String> Function(String host) trustedPins;
  static List<String> _none(String host) => const [];

  /// F7: the answers of this session per server (mirror notes); the recheck marks into them.
  late final MirrorNotes mirrors = MirrorNotes(clock);

  /// Bytes and packets of this environment (03 rule 70).
  Traffic get traffic => (net as GatedNetwork).traffic;
}

/// Per-query live diagnostics emitted when [DebugLog.enabled].
class LiveDiag {
  const LiveDiag({
    required this.game,
    required this.host,
    required this.port,
    required this.ok,
    required this.rttMs,
    required this.reportedPingMs,
    this.gateWaitMs = 0,
    this.localPort = 0,
    this.chal = 'none',
    this.burstPkts = 0,
    this.rxTypes = const <int>[],
    this.players = 0,
    this.maxPlayers = 0,
    this.bots = 0,
    this.namedPlayers = 0,
    this.blankPlayers = 0,
    this.cvars = 0,
    this.rawMap = '',
    this.mode = '',
    this.keywords = '',
    this.partialWithoutInfo = false,
  });

  final String game;
  final String host;
  final int port;
  final bool ok;
  final int rttMs;
  final int reportedPingMs;
  final int gateWaitMs;
  final int localPort;
  final String chal;
  final int burstPkts;
  final List<int> rxTypes;
  final int players;
  final int maxPlayers;
  final int bots;
  final int namedPlayers;
  final int blankPlayers;
  final int cvars;
  final String rawMap;
  final String mode;
  final String keywords;
  final bool partialWithoutInfo;

  String format({bool includeGoldsrcFields = true}) {
    final status = ok ? 'ok' : 'miss';
    final mapSafe = DebugLog.safeVal('map', rawMap, maxLen: 48);
    final modeSafe = DebugLog.safeVal('mode', mode, maxLen: 40);
    final kwPart = keywords.isEmpty ? '' : ' keywords=${DebugLog.safeVal('keywords', keywords, maxLen: 60)}';
    final partialPart = partialWithoutInfo ? ' partial_without_info=true' : '';
    if (!includeGoldsrcFields) {
      return 'game=$game $host:$port $status rttMs=$rttMs reportedPingMs=$reportedPingMs '
          'info=${ok ? 'yes' : 'no'} chal=$chal players=$players/$maxPlayers bots=$bots '
          'namedPlayers=$namedPlayers blankPlayers=$blankPlayers cvars=$cvars '
          'rawMap=$mapSafe mode=$modeSafe$partialPart';
    }
    final rxStr = rxTypes.isEmpty
        ? 'none'
        : [for (final t in rxTypes) '0x${t.toRadixString(16).padLeft(2, '0')}'].join(',');
    return 'game=$game $host:$port lport=$localPort $status rttMs=$rttMs reportedPingMs=$reportedPingMs '
        'gateWaitMs=$gateWaitMs info=${ok ? 'yes' : 'no'} chal=$chal burstPkts=$burstPkts '
        'rxTypes=$rxStr players=$players/$maxPlayers bots=$bots '
        'namedPlayers=$namedPlayers blankPlayers=$blankPlayers cvars=$cvars '
        'rawMap=$mapSafe mode=$modeSafe$kwPart$partialPart';
  }
}

/// What the detail of a family gets: game, address, ports, the result to fill, a socket to the query port (UDP families).
class LiveContext {
  LiveContext(
    this.env,
    this.d,
    this.host,
    this.ip,
    this.port,
    this.qport,
    this.queryPortArg, {
    this.onPartial,
    this.onDiag,
    this.cancel,
  });
  final QueryEnv env;
  final GameDef d;
  final String host, ip;
  final int port, qport, queryPortArg;
  final LiveResult res = LiveResult();
  final void Function(LiveResult partial)? onPartial;
  final void Function(LiveDiag diag)? onDiag;
  final CancelToken? cancel;
  late UdpLink udp;

  /// The rules (cvars) too; a tracking tick leaves them out where the protocol asks them apart (06 S13).
  bool rules = true;

  bool get isCancelled => cancel?.isCancelled ?? false;

  /// The game port address: parsed records carry it.
  Endpoint get ep => Endpoint(ip, port);
  late Watch sw;
}

/// A GameSpy mode through the game's `modes` table, case blind; a value not in it stays as sent (02 rule 51a).
String tableMode(GameDef d, String raw) {
  final t = d.modes;
  if (t == null || raw.isEmpty) return raw;
  final l = raw.toLowerCase();
  for (final e in t.entries) {
    if (e.key.toLowerCase() == l) return e.value;
  }
  return raw;
}

/// The game to parse a LAN answer with before its owner is known: GameSpy modes stay raw (the owner's table names them).
GameDef lanParseDef(GameDef d) => d.family == 'gs1' || d.family == 'gs3' ? d.copyWith(modes: null) : d;

abstract class QueryFamily {
  String get name;
  List<Uint8List> probes(GameDef d);

  /// Per-endpoint probes for families whose request embeds the target address (e.g. SA-MP).
  List<Uint8List> probesFor(GameDef d, Endpoint ep) => probes(d);

  /// Time-aware per-endpoint probes (allows reusing cached per-endpoint challenge tokens).
  List<Uint8List> probesForAt(GameDef d, Endpoint ep, int nowMs) => probesFor(d, ep);

  /// One answer as a record; null = not this family's answer. May throw [PacketError] (caught by [parseSafe]).
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs);
  int queryPort(GameDef d, int gamePort) => gamePort;
  bool get usesUdp => true;

  /// True when servers of this family may reply with a challenge requiring a follow-up datagram.
  bool get mayChallenge => false;

  /// The packet to send when [answer] is a challenge.
  Uint8List? challengeFor(Uint8List answer) => null;

  /// Endpoint-aware challenge handler (updates per-endpoint challenge cache when present).
  Uint8List? challengeForEndpoint(Uint8List answer, Endpoint ep, int nowMs) => challengeFor(answer);

  /// Called when an endpoint fails to answer a round so stale cached challenges can be invalidated.
  void onEndpointSilent(Endpoint ep) {}

  /// Requests for a server silent to [probes] twice (02 rule 5a); none by default.
  List<Uint8List> lastProbes(GameDef d) => const [];

  /// What finishing adds without the network.
  ServerRecord quickFinish(QueryEnv env, GameDef d, ServerRecord f) => f;

  /// Completes a parsed record (version table, password query).
  Future<ServerRecord> finish(QueryEnv env, GameDef d, ServerRecord f, UdpLink link) async => quickFinish(env, d, f);

  /// True when a kept probe answer is degraded and should be held as a fallback while waiting for a richer reply
  /// (for example legacy 0x6D details with proto 0 while an A2S_INFO challenge and 0x49 reply are still in flight).
  bool isFallbackAnswer(GameDef d, ServerRecord f) => false;

  /// The list probe of one server (rules 5 to 8); null = no row.
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) => defaultProbe(this, env, d, ep);

  /// The detail of one server.
  Future<void> live(LiveContext c) async {}
}

/// Parse with every packet error caught: a short, cut or foreign packet gives no record (rule 85).
ServerRecord? parseSafe(QueryFamily f, GameDef d, Uint8List r, Endpoint from, int pingMs) {
  try {
    return f.parse(d, r, from, pingMs)?.cleaned();
  } on PacketError {
    return null;
  }
}

const int probeWaitMs = 1500, probeFallbackWaitMs = 350, probeReads = 4;

/// Send every request, wait 1.5 s, once more when nothing came; up to 4 packets, a challenge is answered; the first
/// packet the list keeps is the answer (rule 5b: one it does not keep ends nothing, the next may be kept).
Future<ServerRecord?> defaultProbe(QueryFamily fam, QueryEnv env, GameDef d, Endpoint ep, {bool finish = true}) async {
  final udp = await env.net.udp(ep.host, ep.port);
  if (udp == null) return null;
  final timed = udp is TimedUdpLink ? udp as TimedUdpLink : null;
  try {
    final sw = Watch(env.clock);
    for (final p in fam.probesFor(d, ep)) {
      await udp.send(p);
    }
    sw.restart();
    var last = false;
    ServerRecord? fallback;
    for (var i = 0; i < probeReads; i++) {
      final waitMs = fallback != null ? probeFallbackWaitMs : probeWaitMs;
      final Uint8List? buf;
      final int rxAt;
      if (timed != null) {
        final m = await timed.receiveTimed(waitMs);
        buf = m?.$1;
        rxAt = m?.$2 ?? 0;
      } else {
        buf = await udp.receive(waitMs);
        rxAt = 0;
      }
      if (buf == null) {
        if (fallback != null) return fallback;
        // rule 5a: silent twice, the family's last requests once
        final more = i > 0 && !last ? fam.lastProbes(d) : const <Uint8List>[];
        if (i > 0 && more.isEmpty) return null;
        last = i > 0;
        for (final p in i > 0 ? more : fam.probesFor(d, ep)) {
          await udp.send(p);
        }
        sw.restart();
        continue;
      }
      final ch = fam.challengeFor(buf);
      if (ch != null) {
        await udp.send(ch);
        sw.restart();
        continue;
      }
      final rawPing = timed != null ? (rxAt - sw.startMs) : sw.ms;
      final pingMs = rawPing < 1 ? 1 : rawPing;
      var f = parseSafe(fam, d, buf, ep, pingMs);
      if (f != null) {
        f = f.copyWith(queryPort: ep.port);
        if (finish) f = (await fam.finish(env, d, f, udp)).cleaned();
        // rule 5b: a crossplay HLDS answers details as WON and A2S_INFO as Steam; the Steam answer comes second
        if (listKeeps(env.catalog, d, f)) {
          final canUpgrade = fam.probesFor(d, ep).length > 1 || fam.mayChallenge;
          if (!canUpgrade || !fam.isFallbackAnswer(d, f)) return f;
          fallback ??= f;
          if (!last) {
            final more = fam.lastProbes(d);
            if (more.isNotEmpty) {
              last = true;
              for (final p in more) {
                await udp.send(p);
              }
              sw.restart();
            }
          }
        }
      }
    }
    return fallback;
  } finally {
    udp.close();
  }
}

/// Collects packets: [firstMs] (default 1800) for the first, then [quietMs] of silence ends; at most [max] (default 32, bounded).
Future<List<Uint8List>> collect(
  UdpLink udp,
  int quietMs, {
  bool Function(Uint8List b)? isLast,
  Watch? sw,
  List<int>? first,
  int firstMs = 1800,
  int max = 32,
  CancelToken? cancel,
}) async {
  final timed = udp is TimedUdpLink ? udp as TimedUdpLink : null;
  final l = <Uint8List>[];
  while (l.length < max) {
    if (cancel?.isCancelled ?? false) break;
    final waitMs = l.isEmpty ? firstMs : quietMs;
    final Uint8List? b;
    final int rxAt;
    if (timed != null) {
      final m = await timed.receiveTimed(waitMs);
      b = m?.$1;
      rxAt = m?.$2 ?? 0;
    } else {
      b = await udp.receive(waitMs);
      rxAt = 0;
    }
    if (b == null || (cancel?.isCancelled ?? false)) break;
    if (l.isEmpty && first != null && sw != null) {
      final rawPing = timed != null ? (rxAt - sw.startMs) : sw.ms;
      first[0] = rawPing < 1 ? 1 : rawPing;
    }
    l.add(b);
    if (isLast != null && isLast(b)) break;
  }
  return l;
}
