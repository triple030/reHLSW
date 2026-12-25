/// Detection of an address of unknown game (02-queries detect, rules 78 to 80): one request at a time, the first readable answer decides.
library;

import 'dart:async';
import 'dart:typed_data';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../catalog/rules.dart';
import '../common/bytes.dart';
import '../common/json_bounded.dart';
import '../common/text.dart';
import 'd3.dart';
import 'desc_mode.dart';
import 'family.dart' show parseSafe;
import 'goldsrc.dart';
import 'gs1.dart';
import 'gs3.dart';
import 'list_filter.dart' show gameSpyNamesOf;
import 'mc.dart';
import 'mcpe.dart';
import 'native.dart';
import 'nq.dart';
import 'odamex.dart';
import 'q2.dart';
import 'q3.dart';
import 'queries.dart';
import 'record.dart';
import 'trackmania.dart';
import 'transport.dart';
import 'ut2004.dart';
import 'zandronum.dart';

const int detectWaitMs = 4200, detectQueueMax = 2000;

/// A text to text table of the shipped data (`port-hints.json`, `gamespy-names.json`, rule 79, 80): flat JSON object, at most
/// 20000 entries, keys and values up to 100 characters; anything else is left out.
Map<String, String> detectTable(String? json) {
  final o = json == null ? null : boundedJson(json, maxChars: 4 << 20, maxDepth: 2);
  if (o is! Map) return const {};
  final m = <String, String>{};
  for (final e in o.entries.take(20000)) {
    final k = e.key, v = e.value;
    if (k is String && v is String && k.length <= 100 && v.length <= 100) m[k] = v;
  }
  return m;
}

/// GameSpy game names of a game (the gs1, gsm and pws parts of its source).
List<String> gameSpyNames(GameDef d) => gameSpyNamesOf(d.onlineSource);

/// The game of an Unreal Engine 2 GameSpy name (UT2004, Killing Floor and Red Orchestra all say "ut2004"): Killing
/// Floor and Red Orchestra by their game type, else UT2004; null for another name.
GameDef? ut2GameOf(Catalog c, String name, String mode) {
  if (!name.toLowerCase().startsWith('ut2')) return null;
  final mo = mode.toLowerCase();
  return c.byKey(mo.contains('kfgametype') ? 'killingfloor' : mo.contains('roteamgame') ? 'redorchestra' : 'ut2004');
}

/// The game of an A2S answer: rules, else the AppID of a valve:appid= source, else a valve:mod= source of its folder, else the folder.
GameDef? sourceDef(Catalog c, ServerRecord f) {
  final r = c.byRules(f.raw);
  if (r != null) return r;
  final v = c.games.where((g) => g.onlineSource.startsWith('valve:appid=')).toList();
  for (final g in v) {
    if (g.onlineSource == 'valve:appid=${f.appId}') return g;
  }
  // a mod listed by its folder (valve:mod=FOLDER: Dino D-Day, Nuclear Dawn, PVKII, Synergy ...)
  final fl = f.folder.toLowerCase();
  for (final g in c.games) {
    if (fl.isNotEmpty && g.onlineSource.toLowerCase() == 'valve:mod=$fl') return g;
  }
  for (final g in v) {
    if (g.folders != null && g.folders!.any((x) => x.toLowerCase() == f.folder.toLowerCase())) return g;
  }
  return null;
}

String _familyLabel(String family) => switch (family) {
      'ase' => 'All-Seeing Eye game',
      'tribes' => 'Starsiege: Tribes',
      'tribes2' => 'Tribes 2',
      'moh' => 'Medal of Honor',
      'nwn' => 'Neverwinter Nights',
      _ => family,
    };

class _Msg {
  _Msg(this.b, this.from, this.ms);
  final Uint8List b;
  final int from;
  final int ms;
}

class Detector {
  Detector(this.q, {this.portHints = const {}, this.gameSpyDisplay = const {}});
  final Queries q;

  /// data/port-hints.json: port to the step to try first.
  final Map<String, String> portHints;

  /// data/gamespy-names.json: GameSpy game name to a display name.
  final Map<String, String> gameSpyDisplay;

  Catalog get _c => q.env.catalog;
  Clock get _clock => q.env.clock;

  String _gsName(String n) {
    final l = n.toLowerCase();
    for (final e in gameSpyDisplay.entries) {
      if (e.key.toLowerCase() == l) return e.value;
    }
    return n;
  }

  static List<String> orderFor(int port, Map<String, String> hints) {
    var order = port >= 7000 && port <= 7999
        ? ['utnat', 'gs10', 'utgs', 'a2s', 'q3', 'gs1', 'qw', 'd3', 'gs3', 'java', 'mcpe', 'ase']
        : port == 19132
            ? ['mcpe', 'a2s', 'q3', 'qw', 'd3', 'gs3', 'gs1', 'utnat', 'gs10', 'utgs', 'java', 'ase']
            : (port >= 22000 && port <= 22999) || (port >= 49000 && port <= 49199)
                ? ['ase', 'a2s', 'q3', 'qw', 'd3', 'gs3', 'gs1', 'utnat', 'gs10', 'utgs', 'java', 'mcpe']
                : port >= 25565 && port <= 25575
                    ? ['java', 'a2s', 'q3', 'qw', 'd3', 'gs3', 'gs1', 'mcpe', 'utnat', 'gs10', 'utgs', 'ase']
                    : (port >= 27960 && port <= 27969) ||
                            (port >= 28960 && port <= 28969) ||
                            port == 44400 ||
                            (port >= 26000 && port <= 26010) ||
                            port == 22222
                        ? ['q3', 'a2s', 'qw', 'd3', 'gs3', 'gs1', 'utnat', 'gs10', 'utgs', 'java', 'mcpe', 'ase']
                        : ['a2s', 'q3', 'qw', 'd3', 'gs3', 'gs1', 'utnat', 'gs10', 'utgs', 'java', 'mcpe', 'ase'];
    order = [for (final k in order) ...(k == 'a2s' ? ['a2s', 'won'] : [k])];
    // Doom servers (Zandronum, Odamex) on 10666 to 10799 first
    if (port >= 10666 && port <= 10799) order = ['zan', 'odamex', ...order];
    // Classic NetQuake servers on 26000 to 26010 alongside DarkPlaces q3
    if (port >= 26000 && port <= 26010) order = ['nq', ...order];
    // TrackMania dedicated servers on game ports 2350-2351 or GBXRemote2 ports 5000-5001 first
    if ((port >= 2350 && port <= 2351) || (port >= 5000 && port <= 5001)) {
      order = ['trackmania', ...order];
    }
    const all = ['a2s', 'won', 'q3', 'qw', 'd3', 'gs3', 'mcpe', 'gs1', 'gs10', 'utnat', 'utgs', 'ase', 'tribes', 'tribes2', 'moh', 'nwn', 'java', 'trackmania', 'zan', 'odamex', 'nq'];
    order = [...order, ...all.where((k) => !order.contains(k))];
    final hint = hints['$port'];
    if (!(port >= 7000 && port <= 7999) && hint != null && order.indexOf(hint) > 0) {
      order = [hint, ...order.where((x) => x != hint)];
    }
    return order;
  }

  /// The record of an unknown server with its game name in [ServerRecord.game]; null = no answer within 4.2 s.
  /// One detection per address at a time: a second caller joins the running one (rule 87).
  Future<ServerRecord?> detect(String host, int port, {int queryPort = 0, int waitMs = detectWaitMs}) async {
    final ip = await q.env.net.resolve(host, 4000);
    if (ip == null) return null;
    // The game text of an unknown game comes from the server itself, so clean and clamp it like every other field
    final r = await q.env.gate.share('detect', ip, queryPort > 0 ? queryPort : port, () => _detect(host, ip, port, queryPort, waitMs));
    return r?.cleaned();
  }

  /// Add a game (02 rule 80a): the same pass as [detect] on the one address, every readable answer kept (one per family),
  /// each with its family; empty when none came within [waitMs].
  Future<List<(ServerRecord, String)>> detectAll(String host, int port, {int queryPort = 0, int waitMs = detectWaitMs}) async {
    final ip = await q.env.net.resolve(host, 4000);
    if (ip == null) return const [];
    final out = <(ServerRecord, String)>[];
    await q.env.gate.share('detect-all', ip, queryPort > 0 ? queryPort : port, () => _detect(host, ip, port, queryPort, waitMs, all: out));
    return [for (final (r, f) in out) (r.cleaned(), f)];
  }

  Future<ServerRecord?> _detect(String host, String ip, int port, int queryPort, int waitMs, {List<(ServerRecord, String)>? all}) async {
    var fam = '';
    void keep(ServerRecord r, String f) {
      if (all != null && all.length < 16 && !all.any((x) => x.$2 == f)) all.add((r, f));
    }

    final qp = queryPort > 0 ? queryPort : port;
    if (port > 0) await q.env.gate.enter(ip, qp);
    final net = q.env.net;
    final ua = await net.udp(ip, qp);
    if (ua == null) return null;
    final useB = port > 0 && port < 65535 && (queryPort == 0 || queryPort != port + 1);
    final useC = queryPort == 0 && port > 0 && port + 10 < 65536;
    final useD = queryPort == 0 && port > 0 && port + 123 < 65536;
    final ub = useB ? await net.udp(ip, port + 1) : null;
    final uc = useC ? await net.udp(ip, port + 10) : null;
    final ud = useD ? await net.udp(ip, port + 123) : null;
    final links = <UdpLink?>[ua, ub, uc, ud];
    final deadline = _clock.nowMs() + waitMs;
    final sentAt = List<int>.filled(4, 0);
    var done = false;
    Future<(ServerRecord, List<String>)?>? javaTask;
    final javaDef = _c.byKey('minecraft');
    Future<TrackmaniaQueryResult?>? tmTask;
    final tmDef = _c.byKey('trackmania_nf');

    Future<void> send(int i, List<int> b) async {
      final l = links[i];
      if (l == null) return;
      await l.send(b);
      sentAt[i] = _clock.nowMs();
    }

    final steps = <String, Future<void> Function()>{
      'a2s': () => send(0, a2sInfoRequest),
      'won': () => send(0, a2sDetailsRequest),
      'q3': () => send(0, q3GetStatus),
      'nq': () => send(0, nqInfoReq),
      'qw': () => send(0, q2Status),
      'd3': () => send(0, d3GetInfo),
      'gs3': () async {
        await send(0, gs3Probe);
        await send(0, gs3Challenge);
      },
      'mcpe': () => send(0, bedrockPing(_clock.nowMs())),
      'gs1': () async {
        await send(0, gs1Basic);
        await send(0, gs1Info);
      },
      'gs10': () async {
        await send(2, gs1Basic);
        await send(2, gs1Info);
      },
      'utnat': () async {
        if (ub == null) return;
        await send(1, utInfoRequest);
        await _clock.delay(120);
        await send(1, utRulesRequest);
      },
      'utgs': () async {
        await send(1, gs1Basic);
        await send(1, gs1Info);
      },
      'ase': () => send(3, nativeFamilies['ase']!.requests[0]),
      'tribes': () => send(0, nativeFamilies['tribes']!.requests[0]),
      'tribes2': () => send(0, nativeFamilies['tribes2']!.requests[0]),
      'moh': () => send(0, nativeFamilies['moh']!.requests[0]),
      'nwn': () => send(0, nativeFamilies['nwn']!.requests[0]),
      'zan': () => send(0, zanRequest(_clock.nowMs())),
      'odamex': () => send(0, odamexRequest),
      'java': () async {
        if (javaDef != null && port > 0) {
          javaTask = mcJava(q.env, javaDef, ip, port, host, timeoutMs: 2500);
        }
      },
      'trackmania': () async {
        if (tmDef != null && port > 0) {
          final tmFam = TrackmaniaFamily();
          final tmPort = queryPort > 0 ? queryPort : tmFam.queryPort(tmDef, port);
          tmTask = trackmaniaQuery(q.env, tmDef, ip, tmPort, gamePort: port, timeoutMs: 2000);
        }
      },
    };
    final order = orderFor(port, portHints);
    unawaited(() async {
      for (final s in order) {
        if (done || _clock.nowMs() >= deadline) break;
        await steps[s]!();
        final wait = s == 'a2s' ? 1100 : 280;
        final left = deadline - _clock.nowMs();
        await _clock.delay(wait < left ? wait : (left < 0 ? 0 : left));
      }
    }());

    // one queue for every socket, bounded (a flood is dropped)
    final queue = <_Msg>[];
    Completer<void>? wake;
    void push(_Msg m) {
      if (queue.length >= detectQueueMax) return;
      queue.add(m);
      final w = wake;
      wake = null;
      if (w != null && !w.isCompleted) w.complete();
    }

    for (var i = 0; i < 4; i++) {
      final l = links[i];
      if (l == null) continue;
      unawaited(() async {
        while (!done) {
          final t0 = _clock.nowMs();
          final left = deadline - t0;
          if (left <= 0) break;
          final b = await l.receive(left);
          if (b == null) {
            // A closed UDP link (e.g. Windows ICMP port-unreachable) returns null immediately without waiting.
            if (_clock.nowMs() == t0) break;
            continue;
          }
          final ms = _clock.nowMs() - sentAt[i];
          push(_Msg(b, i, ms < 1 ? 1 : ms));
        }
      }());
    }

    ServerRecord? utF;
    String? utVer;
    String? gsName;
    ServerRecord? gsInfo;
    var challenged = false;
    ServerRecord utResult() {
      final m = utF!.mode;
      final key = m.toLowerCase().contains('kfgametype') || m.toLowerCase().startsWith('kf')
          ? 'killingfloor'
          : m.toLowerCase().contains('roteamgame')
              ? 'redorchestra'
              : 'ut2004';
      return utF!.copyWith(game: _c.byKey(key)?.name ?? 'Unreal Tournament 2004', version: utVer ?? '');
    }

    final ep = Endpoint(ip, qp);
    try {
      while (true) {
        if (queue.isEmpty) {
          final left = deadline - _clock.nowMs();
          if (left <= 0) break;
          final w = wake ??= Completer<void>();
          var timedOut = false;
          await Future.any([w.future, _clock.delay(left).then((_) => timedOut = true)]);
          if (timedOut && queue.isEmpty) break;
          continue;
        }
        final m = queue.removeAt(0);
        final r = await _one(m, ip, port, qp, host, ep, links, () => challenged, () => challenged = true,
            (f) => utF = f, (v) => utVer = v, () => utF, () => utVer, utResult, (n) => gsName = n, () => gsName,
            (f) => gsInfo = f, () => gsInfo, (f) => fam = f);
        if (r != null) {
          if (all == null) return r.cleaned();
          keep(r.cleaned(), fam);
        }
      }
    } finally {
      done = true;
      for (final l in links) {
        l?.close();
      }
    }
    if (utF != null) {
      if (all == null) return utResult().cleaned();
      keep(utResult().cleaned(), 'gs1');
    }
    final jt = javaTask;
    if (jt != null) {
      final j = await jt;
      if (j != null) {
        if (all == null) return j.$1.copyWith(port: port).cleaned();
        keep(j.$1.copyWith(port: port).cleaned(), 'mc');
      }
    }
    final tt = tmTask;
    if (tt != null) {
      final tm = await tt;
      if (tm != null) {
        final byRule = _c.byRules(tm.record.raw);
        final rec = (byRule == null ? tm.record : tm.record.copyWith(game: byRule.name)).cleaned();
        if (all == null) return rec;
        keep(rec, 'trackmania');
      }
    }
    final gi = gsInfo;
    if (gi != null) {
      if (all == null) return gi.copyWith(game: gsName ?? 'Unreal engine').cleaned();
      keep(gi.copyWith(game: gsName ?? 'Unreal engine').cleaned(), 'gs1');
    }
    return null;
  }

  Future<ServerRecord?> _one(
    _Msg m,
    String ip,
    int port,
    int qp,
    String host,
    Endpoint ep,
    List<UdpLink?> links,
    bool Function() challenged,
    void Function() setChallenged,
    void Function(ServerRecord) setUt,
    void Function(String) setUtVer,
    ServerRecord? Function() utF,
    String? Function() utVer,
    ServerRecord Function() utResult,
    void Function(String) setGsName,
    String? Function() gsName,
    void Function(ServerRecord) setGsInfo,
    ServerRecord? Function() gsInfo,
    void Function(String family) fam,
  ) async {
    final b = m.b;
    final c = _c;
    final ff = b.length > 5 && b[0] == 0xFF && b[1] == 0xFF && b[2] == 0xFF && b[3] == 0xFF;
    try {
      final nfam = recognizeNative(b);
      if (nfam != null) {
        fam(nfam.family);
        final nep = Endpoint(ip, m.from == 3 ? port + 123 : qp);
        final seed = c.games.where((g) => g.family == nfam.family).firstOrNull ?? c.games.first;
        final first = nativeBuild(nfam, seed, [b, null], nep, m.ms);
        if (first?.info == null) return null;
        final fi = first!.info!;
        final game = fi.raw?['game'];
        final d = c.byRules(fi.raw) ??
            c.games.where((g) => g.family == nfam.family && game != null && g.key == game.toLowerCase()).firstOrNull ??
            seed;
        final full = nfam.requests.length > 1 ? await nativeQuery(q.env, nfam, d, nep, first: b, firstMs: m.ms) ?? first : first;
        final label = d.family == nfam.family || d != seed
            ? d.name
            : (game != null && game.isNotEmpty ? 'ASE: $game' : _familyLabel(nfam.family));
        final info = full.info ?? fi;
        return info.copyWith(
          game: d == seed && d.family != nfam.family ? label : d.name,
          queryPort: nep.port,
          port: nfam.portOffset > 0 && fi.port > 0 && fi.port != nep.port ? fi.port : port,
        );
      }
      if (b.length > 40 && b[0] == 0x1C) {
        fam('mcpe');
        final mbDef = c.byKey('minecraft_be') ?? const GameDef(key: 'minecraft_be', name: 'Minecraft Bedrock', family: 'mcpe');
        final mb = parseBedrock(mbDef, b, ep, m.ms);
        if (mb != null) return mb.copyWith(queryPort: qp, port: port > 0 ? port : mb.port);
      }
      if (b.length >= 6 && b[0] == 0x09 && !challenged()) {
        final follow = gs3ChallengeFollowup(b);
        if (follow != null) {
          setChallenged();
          await links[0]!.send(follow);
          return null;
        }
      }
      if (ff && b[4] == 0x41 && b.length >= 9 && !challenged()) {
        setChallenged();
        await links[0]!.send(concatBytes([a2sInfoRequest, b.sublist(5, 9)]));
        return null;
      }
      if (ff && b[4] == 0x49) {
        fam('goldsrc');
        var f = parseSourceInfo(c.games.first, b, ep, m.ms);
        if (f == null) return null;
        final d = sourceDef(c, f);
        if (d != null) {
          var v = d.family == 'goldsrc' && f.proto >= 35 && f.proto < 49 ? c.goldVersion(f.proto) : f.version;
          if (d.family == 'goldsrc' && isRehldsWonDesc(f.desc)) v = markRehldsWonVersion(v);
          f = f.copyWith(
            game: d.name,
            version: v,
            mode: d.match != null ? Rules.modeFrom(d.match, f.raw) ?? f.mode : f.mode,
          );
          f = f.copyWith(mode: descMode(c, d, f)); // rule 18a
        } else {
          f = f.copyWith(game: f.desc);
        }
        final gp = int.tryParse(f.raw?['gameport'] ?? '') ?? 0;
        final outPort = (gp > 0 && gp <= 65535 && gp != qp && (port == 0 || port == qp))
            ? gp
            : (port > 0 ? port : f.port);
        return f.copyWith(queryPort: qp, port: outPort);
      }
      if (ff && b[4] == 0x6D) {
        fam('goldsrc');
        final won = c.byName('Half-Life (WON)');
        final f = won == null ? null : parseDetails(won, b, ep, m.ms);
        if (f == null) return null;
        final d = c.byName(f.proto <= 46 ? 'Half-Life (WON)' : 'Half-Life (Steam)') ?? won!;
        var v = c.goldVersion(f.proto);
        if (isRehldsWonDesc(f.desc)) v = markRehldsWonVersion(v);
        final g = f.copyWith(game: d.name, version: v, queryPort: qp);
        return g.copyWith(mode: descMode(c, d, g)); // rule 18a
      }
      final t = latin1Of(b);
      if (ff && t.contains('statusResponse')) {
        fam('q3');
        final ls = t.split('\n');
        if (ls.length < 2) return null;
        final d = c.byRules(keyVals(ls[1]));
        final q3 = q.families.byName('q3')!;
        if (d == null) {
          final anyDef = c.games.where((g) => g.family == 'q3').firstOrNull;
          if (anyDef == null) return null;
          final any = q3.parse(anyDef, b, ep, m.ms);
          if (any == null) return null;
          return any.copyWith(game: any.desc.isNotEmpty ? any.desc : 'Quake 3 engine', queryPort: qp);
        }
        final f = q3.parse(d, b, ep, m.ms);
        return f?.copyWith(queryPort: qp, port: port > 0 ? port : f.port);
      }
      if (ff && b[4] == 0x6E) {
        fam('qw');
        final d = c.byKey('quakeworld');
        final f = d == null ? null : q.families.byName('qw')!.parse(d, b, ep, m.ms);
        return f?.copyWith(queryPort: qp, port: port > 0 ? port : f.port);
      }
      if (ff && t.startsWith('ÿÿÿÿprint\n')) {
        fam('q2');
        final d = c.byKey('quake2');
        final f = d == null ? null : q.families.byName('q2')!.parse(d, b, ep, m.ms);
        return f?.copyWith(queryPort: qp, port: port > 0 ? port : f.port);
      }
      if (b.length > 16 && b[0] == 0xFF && b[1] == 0xFF && (t.substring(2).startsWith('infoResponse') || t.substring(2).startsWith('infoExResponse'))) {
        fam('d3');
        final probe = c.games.where((g) => g.family == 'd3').firstOrNull;
        if (probe == null) return null;
        final f = q.families.byName('d3')!.parse(probe, b, ep, m.ms);
        if (f == null) return null;
        final kv = f.raw ?? ciMap<String>();
        final d = c.byRules(kv);
        final si = sOf(kv, 'si_version');
        return f.copyWith(
            game: d?.name ?? (si.isNotEmpty ? si : 'id Tech 4'),
            desc: si,
            queryPort: qp,
            port: port > 0 ? port : f.port);
      }
      if (b.length >= 11 && b[0] == 0x80 && b[1] == 0x00 && b[4] == 0x83) {
        final d = c.byKey('netquake');
        final f = d == null ? null : NetQuakeFamily.parsePacket(d, b, ep, m.ms);
        if (f != null) {
          fam('nq');
          return f.copyWith(queryPort: qp, port: port > 0 ? port : f.port);
        }
      }
      if (b.length > 7 && b[0] == 0x80 && b[1] == 0 && b[2] == 0 && b[3] == 0) {
        if (b[4] == 0 && b.length > 30) {
          try {
            final rd = ByteReader(b, 18);
            final name = utString(rd), map = utString(rd), type = utString(rd);
            final np = rd.i32le(), mp = rd.i32le();
            setUt(ServerRecord(
                name: cleanUtName(name),
                game: 'Unreal Tournament 2004',
                players: np,
                max: mp,
                map: cleanUtName(map),
                pingMs: m.ms,
                host: host,
                port: port > 0 ? port : qp - 1,
                mode: cleanUtName(type),
                queryPort: qp + 1));
          } on PacketError {
            // not readable
          }
        } else if (b[4] == 1) {
          final sv = parseUtRules(b).where((kv) => kv.$1 == 'ServerVersion').map((kv) => kv.$2).firstOrNull;
          if (sv != null && sv.isNotEmpty) setUtVer(sv);
        }
        fam('gs1');
        if (utF() != null && utVer() != null) return utResult();
        return null;
      }
      if (t.startsWith(r'\')) {
        final kv = keyVals(t);
        final gn = kv['gamename'];
        if (gn != null && !kv.containsKey('hostname')) setGsName(gn);
        if (kv.containsKey('hostname')) {
          final d0 = c.byKey('ut99') ?? c.games.first;
          final fromPort = m.from == 0 ? qp : m.from == 1 ? port + 1 : m.from == 2 ? port + 10 : port + 123;
          final gi = q.families.byName('gs1')!.parse(d0, b, Endpoint(ip, fromPort), m.ms);
          if (gi != null) setGsInfo(gi);
        }
        final name = gsName(), info = gsInfo();
        if (name != null && info != null) {
          var d = c.games
              .where((g) =>
                  (g.family == 'gs1' || g.family == 'gs3') && gameSpyNames(g).any((x) => x.toLowerCase() == name.toLowerCase()))
              .firstOrNull;
          d ??= ut2GameOf(c, name, info.mode);
          fam(d?.family == 'gs3' ? 'gs3' : 'gs1');
          return info.copyWith(game: d?.name ?? _gsName(name), gameKey: name);
        }
        return null;
      }
      // a coded Zandronum answer starts with 0x00 too (padding 0): not GameSpy 3, it goes on below
      final probe = b.length > 12 && b[0] == 0x00 ? c.games.where((g) => g.family == 'gs3').firstOrNull : null;
      final f = probe == null ? null : parseSafe(q.families.byName('gs3')!, probe, b, ep, m.ms);
      if (f != null) {
        fam('gs3');
        // F.E.A.R. names itself in gsgamename only
        final gn = sOf(f.raw ?? const {}, 'gamename').isNotEmpty ? sOf(f.raw ?? const {}, 'gamename') : sOf(f.raw ?? const {}, 'gsgamename');
        // the game's rules first (Battlefield Vietnam sends game_id, no gamename)
        final d = c.byRules(f.raw) ?? c.games
            .where((g) =>
                (g.family == 'gs1' || g.family == 'gs3') && gameSpyNames(g).any((x) => x.toLowerCase() == gn.toLowerCase()))
            .firstOrNull;
        // no rule, no name: the GameSpy 3 game of this LAN port, else no game (SWAT 4 and Vietcong 2 are not Armed Assault)
        // only a port of one GameSpy 3 game (UT3 and Tribes: Vengeance share 7778)
        final onPort = c.games.where((g) => g.family == 'gs3' && (g.lanPorts.contains(port) || g.lanPorts.contains(qp))).toList();
        final byPort = onPort.length == 1 ? onPort.single : null;
        return f.copyWith(game: d?.name ?? (gn.isNotEmpty ? _gsName(gn) : byPort?.name ?? 'GameSpy 3 game'), gameKey: gn, queryPort: qp);
      }
      // Zandronum (Doom): its answer is Huffman coded, the parser checks the answer code
      final zd = c.byKey('zandronum');
      if (m.from == 0 && !ff && zd != null) {
        final z = parseSafe(q.families.byName('zandronum')!, zd, b, ep, m.ms);
        fam('zandronum');
        if (z != null) return z.copyWith(game: zd.name, queryPort: qp, port: port > 0 ? port : z.port);
      }
    } on PacketError {
      return null;
    }
    return null;
  }
}
