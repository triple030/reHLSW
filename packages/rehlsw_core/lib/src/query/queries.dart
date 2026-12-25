/// The family registry and the entry points: probe and detail of one server (02-queries).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../masters/https_live.dart';
import '../masters/valve_master.dart' show altPorts;
import 'assaultcube.dart';
import 'cube.dart';
import 'd3.dart';
import 'family.dart';
import 'fivem.dart';
import 'frostbite.dart';
import 'goldsrc.dart';
import 'gs1.dart';
import 'gs3.dart';
import 'mc.dart';
import 'mcpe.dart';
import 'native.dart';
import 'nq.dart';
import 'openttd.dart';
import 'q2.dart';
import 'q3.dart';
import 'qw.dart';
import 'record.dart';
import 'redeclipse.dart';
import 'samp.dart';
import 'teeworlds.dart';
import 'template.dart';
import 'trackmania.dart';
import 'transport.dart';
import 'zandronum.dart';

/// Family name (the "family" of a game) to its object. An unknown family gets no answers.
class Families {
  Families([Clock? clock]) {
    final l = <QueryFamily>[
      GoldsrcFamily(),
      Quake3Family(),
      QuakeWorldFamily(),
      Quake2Family(),
      NetQuakeFamily(),
      IdTech4Family(),
      Gamespy1Family(),
      Gamespy3Family(),
      MinecraftJavaFamily(),
      MinecraftBedrockFamily(clock),
      ZandronumFamily(clock),
      CubeFamily(),
      AssaultCubeFamily(),
      RedEclipseFamily(),
      TeeworldsFamily(),
      OpenTtdFamily(),
      SampFamily(),
      FiveMFamily(),
      FrostbiteFamily(),
      TrackmaniaFamily(),
      TemplateFamily(),
      for (final f in nativeFamilies.values) NativeFamily(f),
    ];
    for (final f in l) {
      _all[f.name] = f;
    }
  }
  final Map<String, QueryFamily> _all = {};
  Iterable<QueryFamily> get every => _all.values;
  QueryFamily? byName(String? name) => name == null ? null : _all[name];
  QueryFamily? of(GameDef? d) => byName(d?.family);
}

/// Probes and details of servers on one environment.
class Queries {
  Queries(this.env) : families = Families(env.clock);
  final QueryEnv env;
  final Families families;

  List<Uint8List> probes(GameDef d) => families.of(d)?.probes(d) ?? const [];

  /// One answer packet through the family's parser (parse cases); null = no record.
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    final f = families.of(d);
    return f == null ? null : parseSafe(f, d, r, from, pingMs);
  }

  /// The probe of one query address (rules 81, 87): a running detail of it answers instead, a running probe is joined,
  /// else it waits for its slot.
  Future<ServerRecord?> probe(GameDef d, Endpoint ep) async {
    final f = families.of(d);
    if (f == null) return null;
    final t = env.gate.trackedAnswer(ep.host, ep.port);
    if (t is LiveResult && t.info != null) return t.info;
    final busy = env.gate.running('live', ep.host, ep.port);
    if (busy != null) {
      final r = await busy;
      if (r is LiveResult && r.info != null) return r.info;
    }
    return env.gate.share('probe', ep.host, ep.port, () async {
      await env.gate.enter(ep.host, ep.port);
      return f.probe(env, d, ep);
    });
  }

  /// The probe of one server by its game port (list rows, links): the given query port, else the family's port for
  /// the game port. Medal of Honor: Allied Assault without a query port (or with the game port) asks its status on
  /// the game port, as the detail does (rule 46a).
  Future<ServerRecord?> probeServer(GameDef d, String host, int port, {int queryPort = 0}) async {
    final ip = await env.net.resolve(host, 4000);
    if (ip == null) return null;
    final family = families.of(d);
    if (family == null) {
      if (hasHttpsLiveFallback(d)) {
        final fb = await httpsLiveFallback(env, d, host, ip, port);
        return fb?.info;
      }
      return null;
    }
    final moh = families.byName('moh');
    if (moh != null && mohOnGamePort(d, port, queryPort)) {
      final t = env.gate.trackedAnswer(ip, port);
      if (t is LiveResult && t.info != null) return t.info;
      return env.gate.share('probe', ip, port, () async {
        await env.gate.enter(ip, port);
        return defaultProbe(moh, env, d, Endpoint(ip, port));
      });
    }
    final primary = queryPort > 0 ? queryPort : family.queryPort(d, port);
    final hit = await probe(d, Endpoint(ip, primary));
    if (hit != null) {
      if (primary != port && hit.port == primary) {
        return hit.copyWith(port: port, queryPort: primary);
      }
      return hit;
    }
    if (queryPort == 0 && (d.queryPorts?.isNotEmpty ?? false)) {
      for (final altPort in altPorts(d, port)) {
        if (altPort == primary) continue;
        final alt = await probe(d, Endpoint(ip, altPort));
        if (alt != null) return alt.copyWith(port: port, queryPort: altPort);
      }
    }
    if (hasHttpsLiveFallback(d)) {
      final fb = await httpsLiveFallback(env, d, host, ip, port);
      return fb?.info;
    }
    return null;
  }

  /// The detail of one server: the host resolved once (4 s), one detail per query address at a time (joined), the slot of the gate,
  /// the family asks.
  Future<LiveResult> live(
    GameDef d,
    String host,
    int port, {
    int queryPort = 0,
    void Function(LiveResult partial)? onPartial,
    CancelToken? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) return LiveResult();
    final ip = await env.net.resolve(host, 4000);
    if (ip == null || (cancel?.isCancelled ?? false)) return LiveResult();
    final family = families.of(d);
    if (family == null) {
      if (!hasHttpsLiveFallback(d)) return LiveResult();
      final qport = queryPort > 0 ? queryPort : port;
      final t = env.gate.trackedAnswer(ip, qport);
      if (t is LiveResult && t.info != null) return t;
      return env.gate.share(
        'live',
        ip,
        qport,
        () async => (await httpsLiveFallback(env, d, host, ip, port)) ?? LiveResult(),
        cancel: cancel,
      );
    }
    final qport = queryPort > 0 ? queryPort : family.queryPort(d, port);
    final t = env.gate.trackedAnswer(ip, qport);
    if (t is LiveResult && t.info != null) return t;
    return env.gate.share(
      'live',
      ip,
      qport,
      () => _live(family, d, host, ip, port, qport, queryPort, onPartial: onPartial, cancel: cancel),
      cancel: cancel,
    );
  }

  /// One tick of the details band's tracking (06 S13): status and players, the rules when [rules]; no slot wait (the
  /// tracker keeps its own pace), its answer stands in for the other queries of the server.
  Future<LiveResult> track(
    GameDef d,
    String host,
    int port, {
    int queryPort = 0,
    bool rules = false,
    void Function(LiveResult partial)? onPartial,
    CancelToken? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) return LiveResult();
    final ip = await env.net.resolve(host, 4000);
    if (ip == null || (cancel?.isCancelled ?? false)) return LiveResult();
    final family = families.of(d);
    if (family == null) {
      if (!hasHttpsLiveFallback(d)) return LiveResult();
      final qport = queryPort > 0 ? queryPort : port;
      final res = await env.gate.share(
        'track',
        ip,
        qport,
        () async => (await httpsLiveFallback(env, d, host, ip, port)) ?? LiveResult(),
        cancel: cancel,
      );
      if (!(cancel?.isCancelled ?? false)) {
        env.gate.tracking(ip, qport, env.clock.nowMs(), res);
      }
      return res;
    }
    final qport = queryPort > 0 ? queryPort : family.queryPort(d, port);
    final res = await env.gate.share(
      'track',
      ip,
      qport,
      () => _live(family, d, host, ip, port, qport, queryPort, gated: false, rules: rules, onPartial: onPartial, cancel: cancel),
      cancel: cancel,
    );
    if (!(cancel?.isCancelled ?? false)) {
      env.gate.tracking(ip, qport, env.clock.nowMs(), res);
    }
    return res;
  }

  /// The query address of a server (tracking registers it).
  Future<Endpoint?> queryAddress(GameDef d, String host, int port, {int queryPort = 0}) async {
    final ip = await env.net.resolve(host, 4000);
    if (ip == null) return null;
    final family = families.of(d);
    if (family == null) {
      return hasHttpsLiveFallback(d) ? Endpoint(ip, queryPort > 0 ? queryPort : port) : null;
    }
    return Endpoint(ip, queryPort > 0 ? queryPort : family.queryPort(d, port));
  }

  Future<LiveResult> _live(
    QueryFamily family,
    GameDef d,
    String host,
    String ip,
    int port,
    int qport,
    int queryPort, {
    bool gated = true,
    bool rules = true,
    void Function(LiveResult partial)? onPartial,
    CancelToken? cancel,
  }) async {
    if (gated) await env.gate.enter(ip, qport);
    if (cancel?.isCancelled ?? false) return LiveResult();
    final c = LiveContext(env, d, host, ip, port, qport, queryPort, onPartial: onPartial, cancel: cancel)..rules = rules;
    c.sw = Watch(env.clock);
    try {
      if (family.usesUdp) {
        final udp = await env.net.udp(ip, qport);
        if (udp != null) {
          c.udp = udp;
          final unreg = cancel?.onCancel(udp.close);
          try {
            if (!c.isCancelled) {
              await family.live(c);
            }
          } finally {
            unreg?.call();
            udp.close();
          }
        }
      } else {
        await family.live(c);
      }
    } on PacketError {
      // a cut answer keeps what was read before it
    }
    if (c.isCancelled) return LiveResult();
    c.res.clean();
    if (c.res.info == null && hasHttpsLiveFallback(d)) {
      final fb = await httpsLiveFallback(env, d, host, ip, port);
      if (fb != null && fb.info != null) return fb;
    }
    return c.res;
  }
}
