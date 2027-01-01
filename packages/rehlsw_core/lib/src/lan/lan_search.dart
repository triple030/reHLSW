/// The LAN server search (09-lan N49 to N51): the queries of each family to every broadcast address on the LAN ports of its games,
/// the computers of the own networks that answer a ping, remembered computers and servers.
/// The answers go to their game through [LanRows]; the deep scan (N52) is [deepScan].
library;

import 'dart:async';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/ip.dart';
import '../query/family.dart';
import '../query/goldsrc.dart' show isRehldsWonDesc, markRehldsWonVersion;
import '../query/gs1.dart' show gs1BasicName, gs1BasicVersion;
import '../query/queries.dart';
import '../query/record.dart';
import '../query/transport.dart';
import 'lan_hosts.dart';
import 'lan_scan.dart';

const int broadcastEveryMs = 10000, broadcastPortGapMs = 5;
const int pingWidest = 22, pingParallel = 512, pingParallelSubprocess = 32, pingTimeoutMs = 350, pingKeptMs = 30000;
// GoldSrc/Source client ports (clientport defaults to 27005) must never be scanned:
// sending A2S_INFO / legacy WON `details` broadcasts to 27000..27009 hits running HL/WON clients
// and spams their console (`Unknown command: T`, bogus master server responses).
const int a2sClientPortFrom = 27000, a2sClientPortTo = 27009;
const int a2sExtraFrom = 27015, a2sExtraTo = 27200, a2sExtraHostsMax = 32;
const String _loopbackHost = '127.0.0.1';
bool _isLoopbackHost(String host) => host == _loopbackHost || host.startsWith('127.');

/// N51a: every query again this many steps (0.5 s) later; a challenge answered up to twice per address.
const int lanResendSteps = 100, lanChallengesPerAddress = 2;

/// The LAN of this computer: own IPv4 networks, a ping, a socket that may send to broadcast addresses. The real one in io.dart.
abstract class LanSearchNet {
  /// Own IPv4 addresses with their masks.
  List<(String, String)> networks();

  /// True when [ip] answers an ICMP echo within [timeoutMs].
  Future<bool> ping(String ip, int timeoutMs);

  /// A socket with broadcast on.
  Future<BulkUdp?> broadcastUdp();
}

/// Optional capability for [LanSearchNet] implementations to expose a platform-appropriate ping batch size
/// (e.g. smaller chunks when ping runs as a subprocess so cancelled sweeps abort promptly).
abstract interface class LanPingBatchSized {
  int get pingBatchSize;
}

/// The broadcast addresses: 255.255.255.255 and the one of each own network.
List<String> broadcastAddresses(List<(String, String)> nets) {
  final out = <String>['255.255.255.255'];
  for (final (ip, mask) in nets) {
    final b = parseIPv4(ip), m = parseIPv4(mask);
    if (b == null || m == null) continue;
    final a = (v4Number(b) | (~v4Number(m) & 0xffffffff)) & 0xffffffff;
    final t = v4Text(a);
    if (!out.contains(t) && t != ip) out.add(t);
  }
  return out;
}

class LanSearch {
  LanSearch(
    this.env,
    this.lan, {
    LanKnown? known,
    this.listenMs = 1500,
    this.includeVpn = true,
    int? pingBatchSize,
  }) : known = known ?? LanKnown(),
       pingBatchSize = (pingBatchSize ?? (lan is LanPingBatchSized ? (lan as LanPingBatchSized).pingBatchSize : pingParallel))
           .clamp(1, pingParallel);
  final QueryEnv env;
  final LanSearchNet lan;
  final LanKnown known;
  final int listenMs;
  bool includeVpn;
  final int pingBatchSize;
  final LanRows rows = LanRows();
  List<String>? _bc;
  int _bcAt = -0x10000000000;
  List<String>? _pinged;
  int _pingAt = -0x10000000000;
  String? _netSig;
  int _networkEpoch = 0;

  /// Increments whenever [LanSearchNet.networks] changes signature.
  int get networkEpoch => _networkEpoch;

  List<(String, String)> _syncNetworks() {
    final nets = lan.networks();
    final sig = '$includeVpn|${nets.map((n) => '${n.$1}/${n.$2}').join(',')}';
    if (_netSig != null && _netSig != sig) {
      _bc = null;
      _bcAt = -0x10000000000;
      _pinged = null;
      _pingAt = -0x10000000000;
      _networkEpoch++;
    }
    _netSig = sig;
    return nets;
  }

  /// The broadcast list, read at most every 10 s (N49), invalidated immediately on network change.
  List<String> broadcasts() {
    final nets = _syncNetworks();
    final now = env.clock.nowMs();
    if (_bc == null || now - _bcAt >= broadcastEveryMs) {
      _bc = broadcastAddresses(nets);
      _bcAt = now;
    }
    return _bc!;
  }

  /// Computers of the own private networks that answer a ping (N50): each at most /22, [pingBatchSize] at a time,
  /// 350 ms each, kept 30 s unless [force] is true or networks change.
  Future<List<String>> pingSweep({bool Function()? cancelled, bool force = false}) async {
    final nets = _syncNetworks();
    final now = env.clock.nowMs();
    if (!force && _pinged != null && now - _pingAt < pingKeptMs) return _pinged!;
    // in order, each once (a set beside the list: a /22 has 1022 hosts, several nets thousands)
    final hosts = <String>[];
    final seen = <String>{};
    for (final (ip, mask) in nets) {
      // the host side of a virtual net (VirtualBox, Hyper-V, Docker) is its .1: no sweep there, the broadcast still goes
      if (lanReachableV4(ip, includeVpn: includeVpn) == null || ip.endsWith('.1')) continue;
      for (final a in subnetHosts(ip, mask, pingWidest)) {
        final t = v4Text(a);
        if (seen.add(t)) hosts.add(t);
      }
    }
    final hits = <String>[];
    var aborted = false;
    for (var i = 0; i < hosts.length; i += pingBatchSize) {
      if (cancelled?.call() ?? false) {
        aborted = true;
        break;
      }
      final end = i + pingBatchSize > hosts.length ? hosts.length : i + pingBatchSize;
      final part = hosts.sublist(i, end);
      final ok = await Future.wait([for (final h in part) lan.ping(h, pingTimeoutMs).catchError((Object _) => false)]);
      if (cancelled?.call() ?? false) {
        aborted = true;
        break;
      }
      for (var k = 0; k < part.length; k++) {
        if (ok[k]) hits.add(part[k]);
      }
    }
    if (!aborted && !(cancelled?.call() ?? false)) {
      _pinged = hits;
      _pingAt = env.clock.nowMs();
    }
    return hits;
  }

  /// One search over [games] (games with LAN ports). Returns the new
  /// rows; [found] gets each row as soon as it is known. The broadcasts go out
  /// first; when [includePingSweep] is true, the ping sweep after them adds
  /// computers a broadcast does not reach (bypassing the 30 s cache when [forcePingSweep] is true).
  /// When [includePingSweep] is false, previously cached pinged hosts are still unicast-probed with zero new pings.
  Future<List<ServerRecord>> search(
    List<GameDef> games, {
    void Function(String)? status,
    bool Function()? cancelled,
    void Function(ServerRecord row)? found,
    bool includePingSweep = true,
    bool forcePingSweep = false,
  }) async {
    final lanGames = [for (final g in games) if (g.lanPorts.isNotEmpty) g];
    if (lanGames.isEmpty) return const [];
    rows.clear();
    final fams = Families(env.clock);
    final nets = _syncNetworks();
    final bcs = broadcasts();
    final udp = await lan.broadcastUdp();
    if (udp == null) return const [];
    // a server on this computer answers from every own address: shown once, with the first own one (the LAN card)
    final nonLoopbackNets = [for (final n in nets) if (!_isLoopbackHost(n.$1)) n.$1];
    final own = nonLoopbackNets.toSet();
    final ownFirst = nonLoopbackNets.isEmpty ? null : nonLoopbackNets.first;
    String shown(String h) => own.contains(h) && ownFirst != null ? ownFirst : h;
    final byFamily = <String, List<GameDef>>{};
    for (final g in lanGames) {
      byFamily.putIfAbsent(g.family, () => []).add(g);
    }
    final raw = <String, Map<String, ServerRecord>>{};
    // loopback replies held until the scan finishes when ownFirst is known, so a 0.0.0.0:<port> server
    // answering on both ownFirst and 127.0.0.1 is shown once as ownFirst:<port>, while a loopback-only
    // server (e.g. Docker -p 127.0.0.1:...) stays as 127.0.0.1:<port>
    final loopbackRaw = <String, Map<String, ServerRecord>>{};
    final loopbackRows = LanRows();
    final loopbackAccepted = <String, (String, ServerRecord)>{};
    // the answers kept for the known servers, bound as the rows are (16 X90c): one computer answering from every
    // source port fills neither memory nor the walk of the GameSpy 1 names below
    var rawCount = 0;
    final rawPerHost = <String, int>{};
    bool keep(Map<String, ServerRecord> map, String key, String host) {
      if (map.containsKey(key)) return true;
      final n = rawPerHost[host] ?? 0;
      if (rawCount >= LanRows.maxRows || n >= LanRows.maxPerHost) return false;
      rawCount++;
      rawPerHost[host] = n + 1;
      return true;
    }

    // GameSpy 1 answers by their query address, so a basic answer names only its own info answers
    final gsByQuery = <String, Set<String>>{};
    // GameSpy 1: the basic answer holds the gamename the info answer lacks (UT 469 servers); by sender, 256 at most
    final gsNames = <String, String>{};
    final challenged = <String, int>{};
    final sw = Watch(env.clock);
    // N51b: when the last query of a family went to an address ("FAMILY|host:port") or a port's broadcast ("FAMILY|*:port")
    final sentAt = <String, int>{};
    var lastSend = 0;
    final fresh = <ServerRecord>[];
    String queryOf(ServerRecord f) => '${f.host}:${f.queryPort > 0 ? f.queryPort : f.port + 1}';
    // and the gamever the info answer lacks (Medal of Honor)
    final gsVers = <String, String>{};
    ServerRecord named(ServerRecord f) {
      final n = f.gameKey.isEmpty ? gsNames[queryOf(f)] : null;
      final v = f.version.isEmpty ? gsVers[queryOf(f)] : null;
      return n == null && v == null ? f : f.copyWith(gameKey: n ?? f.gameKey, version: v ?? f.version);
    }

    bool upgradesFallback(GameDef owner, ServerRecord prev, ServerRecord next) {
      final fam = fams.of(owner);
      return fam != null && fam.isFallbackAnswer(owner, prev) && !fam.isFallbackAnswer(owner, next);
    }

    void take(String family, ServerRecord f) {
      for (final row in rows.assign(env.catalog, lanFamily(env.catalog, family), [f], canUpgrade: upgradesFallback)) {
        fresh.removeWhere((x) => x.host == row.host && x.port == row.port);
        fresh.add(row);
        found?.call(row);
      }
    }

    void takeLoopback(String family, ServerRecord f) {
      if (loopbackRows.assign(env.catalog, lanFamily(env.catalog, family), [f], canUpgrade: upgradesFallback).isNotEmpty) {
        loopbackAccepted['${f.host}:${f.port}'] = (family, f);
      }
    }

    var open = true;
    bool isAborted() => (cancelled?.call() ?? false) || isBulkClosed(udp);
    Future<void> rx() async {
      while (open && !isAborted()) {
        try {
          final got = await udp.receive(100);
          if (got == null) {
            if (!open || isAborted()) break;
            continue;
          }
          if (!open || isAborted()) break;
          final (buf, from) = got;
          if (buf.length > deepScanMaxPacket || lanReachableV4(from.host, includeVpn: includeVpn) == null) continue;
          for (final kv in byFamily.entries) {
            final d = kv.value.first;
            final fam = fams.of(d);
            if (fam == null) continue;
            final ch = fam.challengeFor(buf);
            if (ch != null) {
              final k = '${from.host}:${from.port}';
              final n = challenged[k] ?? 0;
              if (n < lanChallengesPerAddress && (n > 0 || challenged.length < challengesPerScan)) {
                challenged[k] = n + 1;
                await udp.send(ch, from);
                sentAt['${kv.key}|$k'] = lastSend = sw.ms;
              }
              break;
            }
            if (d.family == 'gs1') {
              final name = gs1BasicName(buf);
              if (name != null) {
                final key = '${shown(from.host)}:${from.port}';
                if (gsNames.length < 256) gsNames[key] = name;
                final ver = gs1BasicVersion(buf);
                if (ver != null && gsVers.length < 256) gsVers[key] = ver;
                // an info answer that came first is named now (a sure owner replaces the guess)
                for (final rk in [...?gsByQuery[key]]) {
                  final direct = raw['gs1']?[rk];
                  final f = direct ?? loopbackRaw['gs1']?[rk];
                  if (f == null) continue;
                  if ((f.gameKey.isEmpty || f.version.isEmpty && ver != null) && queryOf(f) == key) {
                    final n = named(f);
                    if (direct != null) {
                      raw['gs1']!['${n.host}:${n.port}'] = n;
                      take('gs1', n);
                    } else {
                      loopbackRaw['gs1']!['${n.host}:${n.port}'] = n;
                      takeLoopback('gs1', n);
                    }
                  }
                }
                break;
              }
            }
            final t0 = sentAt['${kv.key}|${from.host}:${from.port}'] ?? sentAt['${kv.key}|*:${from.port}'] ?? lastSend;
            var f = parseSafe(fam, lanParseDef(d), buf, from, (sw.ms - t0).clamp(1, 1 << 30));
            if (f == null) continue;
            if (d.family == 'goldsrc') {
              if (f.proto >= 35 && f.proto < 49) {
                var v = env.catalog.goldVersion(f.proto);
                if (isRehldsWonDesc(f.desc)) v = markRehldsWonVersion(v);
                f = f.copyWith(version: v);
              }
              final gp = int.tryParse(f.raw?['gameport'] ?? '') ?? 0;
              if (gp > 0 && gp <= 65535 && gp != f.port && (f.queryPort == 0 || f.queryPort == f.port)) {
                f = f.copyWith(port: gp, queryPort: f.port);
              }
            }
            if (own.contains(f.host)) f = f.copyWith(host: shown(f.host));
            f = named(f);
            final key = '${f.host}:${f.port}';
            final deferLoopback = ownFirst != null && _isLoopbackHost(f.host);
            final map = (deferLoopback ? loopbackRaw : raw).putIfAbsent(kv.key, () => {});
            final prev = map[key];
            if (prev != null && !fam.isFallbackAnswer(d, prev) && fam.isFallbackAnswer(d, f)) break;
            if (!keep(map, key, f.host)) break;
            map[key] = f;
            if (kv.key == 'gs1') gsByQuery.putIfAbsent(queryOf(f), () => {}).add(key);
            if (deferLoopback) {
              takeLoopback(kv.key, f);
            } else {
              take(kv.key, f);
            }
            break;
          }
        } on Object {
          if (!open || isAborted()) break;
        }
      }
    }

    Future<void> ask(Iterable<String> hosts, {required bool round1}) async {
      // one step per family and port (and the known servers of a family); each step goes out again lanResendSteps later
      final steps = <(String, List<Uint8List>, List<Endpoint>)>[];
      for (final kv in byFamily.entries) {
        final probes = <Uint8List>[];
        for (final g in kv.value) {
          final fam = fams.of(g);
          for (final p in fam?.probes(g) ?? const <Uint8List>[]) {
            if (p.isNotEmpty && !probes.any((x) => bytesEqual(x, p))) probes.add(p);
          }
          if (kv.key == 'gs3' || kv.key == 'teeworlds') {
            for (final p in fam?.lastProbes(g) ?? const <Uint8List>[]) {
              if (p.isNotEmpty && !probes.any((x) => bytesEqual(x, p))) probes.add(p);
            }
          }
        }
        if (probes.isEmpty) continue;
        final ports = <int>{
          for (final g in kv.value)
            for (final p in g.lanPorts)
              if (kv.key != 'goldsrc' || p < a2sClientPortFrom || p > a2sClientPortTo) p,
        }.toList();
        if (kv.key == 'goldsrc' && hosts.length <= a2sExtraHostsMax) {
          for (var p = a2sExtraFrom; p <= a2sExtraTo; p++) {
            if (!ports.contains(p)) ports.add(p);
          }
        }
        for (final port in ports) {
          steps.add((kv.key, probes, [if (round1) for (final b in bcs) Endpoint(b, port), for (final h in hosts) Endpoint(h, port)]));
        }
        if (round1) {
          final eps = known.serversOf(kv.key).toSet();
          if (eps.isNotEmpty) steps.add((kv.key, probes, eps.toList()));
        }
      }
      Future<void> send((String, List<Uint8List>, List<Endpoint>) step) async {
        final (family, probes, targets) = step;
        for (final to in targets) {
          for (final p in probes) {
            await udp.send(p, to);
          }
          // N51b: stamped when sent, per family and address
          sentAt['$family|${bcs.contains(to.host) ? '*' : to.host}:${to.port}'] = lastSend = sw.ms;
        }
      }

      for (var i = 0; i < steps.length + lanResendSteps; i++) {
        if (isAborted()) break;
        if (i < steps.length) await send(steps[i]);
        if (i >= lanResendSteps) await send(steps[i - lanResendSteps]);
        await env.clock.delay(broadcastPortGapMs);
      }
    }

    final rxDone = rx();
    Future<List<String>>? sweep;
    try {
      // the sweep runs while the broadcasts go out (they take a couple seconds over every LAN port);
      // include this computer's own non-virtual IPv4 addresses directly so local/Docker/NAT servers that do not
      // receive UDP broadcasts are always discovered too.
      sweep = includePingSweep ? pingSweep(cancelled: cancelled, force: forcePingSweep) : null;
      status?.call('Asking the LAN');
      final round1Hosts = <String>[];
      final round1Seen = <String>{};
      void addRound1(String h) {
        if (h.isNotEmpty && round1Seen.add(h)) round1Hosts.add(h);
      }

      for (final n in nets) {
        if (!n.$1.endsWith('.1')) addRound1(n.$1);
      }
      for (final h in known.hosts) {
        addRound1(h);
      }
      addRound1(_loopbackHost);
      var cachedExtra = const <String>[];
      if (!includePingSweep && _pinged != null) {
        final extra = [for (final h in _pinged!) if (!round1Seen.contains(h)) h];
        if (round1Hosts.length + extra.length <= a2sExtraHostsMax) {
          for (final h in extra) {
            addRound1(h);
          }
        } else {
          cachedExtra = extra;
        }
      }
      await ask(round1Hosts, round1: true);
      final tmGames = byFamily['trackmania'];
      Future<void> probeTrackmania(Iterable<String> hosts, {bool includeKnown = false}) async {
        if (tmGames == null || tmGames.isEmpty || (cancelled?.call() ?? false)) return;
        final tmPorts = <int>{for (final g in tmGames) ...g.lanPorts};
        final extra = includeKnown ? known.serversOf('trackmania') : const <Endpoint>[];
        await scanTrackmaniaLan(
          env,
          tmGames.first,
          hosts,
          tmPorts,
          extra: extra,
          cancelled: cancelled,
          onFound: (f) {
            if (lanReachableV4(f.host, includeVpn: includeVpn) == null) return;
            final shownRec = own.contains(f.host) ? f.copyWith(host: shown(f.host)) : f;
            final deferLoopback = ownFirst != null && _isLoopbackHost(shownRec.host);
            final tm = (deferLoopback ? loopbackRaw : raw).putIfAbsent('trackmania', () => {});
            final tmKey = '${shownRec.host}:${shownRec.port}';
            if (!keep(tm, tmKey, shownRec.host)) return;
            tm[tmKey] = shownRec;
            if (deferLoopback) {
              takeLoopback('trackmania', shownRec);
            } else {
              take('trackmania', shownRec);
            }
          },
        );
      }

      await probeTrackmania(round1Hosts, includeKnown: true);
      if (!(cancelled?.call() ?? false)) {
        if (sweep != null) {
          status?.call('Looking for computers');
          final pinged = await sweep;
          final more = [for (final h in pinged) if (!round1Seen.contains(h)) h];
          if (more.isNotEmpty && !(cancelled?.call() ?? false)) {
            status?.call('Asking the computers');
            await ask(more, round1: false);
            await probeTrackmania(more);
          }
        } else if (cachedExtra.isNotEmpty) {
          status?.call('Asking the computers');
          await ask(cachedExtra, round1: false);
          await probeTrackmania(cachedExtra);
        }
      }
      if (!isAborted()) {
        var remaining = listenMs;
        while (remaining > 0 && !isAborted()) {
          final step = remaining > 100 ? 100 : remaining;
          await env.clock.delay(step);
          remaining -= step;
        }
      }
    } finally {
      open = false;
      await rxDone;
      udp.close();
      if (sweep != null) {
        await sweep.catchError((Object _) => const <String>[]);
      }
    }
    if (ownFirst != null && loopbackAccepted.isNotEmpty && !(cancelled?.call() ?? false)) {
      final ownPorts = <int>{
        for (final r in rows.rows)
          if (r.host == ownFirst) r.port,
      };
      for (final entry in loopbackAccepted.entries) {
        final (family, f) = entry.value;
        if (ownPorts.contains(f.port)) continue;
        raw.putIfAbsent(family, () => {})[entry.key] = f;
        take(family, f);
      }
    }
    known.rememberHosts([for (final r in rows.rows) r.host]);
    known.rememberServers([
      for (final kv in raw.entries)
        for (final f in kv.value.values) (kv.key, f.host, kv.key == 'trackmania' && f.queryPort > 0 ? f.queryPort : f.port)
    ]);
    return fresh;
  }
}
