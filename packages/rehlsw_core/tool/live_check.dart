// One own test server through every app path, packets saved for a replay fixture:
// probe as the game, detail, detection without the game, join arguments, fake rules, rcon.
// dart run tool/live_check.dart DATA GAMEKEY HOST PORT [qport=N] [pw=JOINPW] [rcon=RCONPW] [rconport=N] [out=DIR]
// The rcon password comes from the environment variable QA_RCON when given as rcon=env.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

/// Every link's sent and received packets, in order.
class RecNet implements Network {
  RecNet(this.inner);
  final IoNetwork inner;
  final List<Map<String, Object?>> links = [];
  @override
  Future<String?> resolve(String host, int timeoutMs) => inner.resolve(host, timeoutMs);
  @override
  Future<UdpLink?> udp(String host, int port) async {
    final l = await inner.udp(host, port);
    if (l == null) return null;
    final ev = <List<String>>[];
    links.add({'kind': 'udp', 'host': host, 'port': port, 'ev': ev});
    return _RecUdp(l, ev);
  }

  @override
  Future<BulkUdp?> bulkUdp() => inner.bulkUdp();
  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    final l = await inner.tcp(host, port, timeoutMs);
    if (l == null) return null;
    final ev = <List<String>>[];
    links.add({'kind': 'tcp', 'host': host, 'port': port, 'ev': ev});
    return _RecTcp(l, ev);
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) =>
      inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) =>
      inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);
}

class _RecUdp implements UdpLink {
  _RecUdp(this.l, this.ev);
  final UdpLink l;
  final List<List<String>> ev;
  @override
  Future<void> send(List<int> b) {
    ev.add(['o', hexOf(Uint8List.fromList(b))]);
    return l.send(b);
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async {
    final b = await l.receive(timeoutMs);
    if (b != null) ev.add(['i', hexOf(b)]);
    return b;
  }

  @override
  void close() => l.close();
}

class _RecTcp implements TcpLink {
  _RecTcp(this.l, this.ev);
  final TcpLink l;
  final List<List<String>> ev;
  @override
  Future<void> write(List<int> b) {
    ev.add(['o', hexOf(Uint8List.fromList(b))]);
    return l.write(b);
  }

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    final b = await l.read(max, timeoutMs);
    if (b != null && b.isNotEmpty) ev.add(['i', hexOf(b)]);
    return b;
  }

  @override
  void close() => l.close();
}

Map<String, Object?> rec(ServerRecord? f) => f == null
    ? {}
    : {
        'game': f.game,
        'name': f.name,
        'map': f.map,
        'players': f.players,
        'bots': f.bots,
        'max': f.max,
        'password': f.password,
        'folder': f.folder,
        'mode': f.mode,
        'version': f.version,
        'proto': f.proto,
        'port': f.port,
        'queryPort': f.queryPort,
      };

Future<void> main(List<String> a) async {
  final opt = <String, String>{for (final x in a.skip(4)) if (x.contains('=')) x.substring(0, x.indexOf('=')): x.substring(x.indexOf('=') + 1)};
  final catalog = Catalog.build(DirCatalogFiles(a[0]));
  final d = catalog.byKey(a[1]);
  if (d == null) {
    stderr.writeln('no game ${a[1]}');
    exit(2);
  }
  final host = a[2], port = int.parse(a[3]), qp = int.tryParse(opt['qport'] ?? '') ?? 0;
  final clock = SystemClock();
  final out = <String, Object?>{'game': d.key, 'host': host, 'port': port, 'qport': qp};

  // a. probe and detail as the game (pause=MS between the steps: DarkPlaces blocks a second query within 2 s)
  final pause = int.tryParse(opt['pause'] ?? '') ?? 0;
  final rp = RecNet(IoNetwork(clock));
  final qa = Queries(QueryEnv(catalog: catalog, net: rp, clock: clock));
  final p = await qa.probeServer(d, host, port, queryPort: qp);
  out['probe'] = rec(p);
  out['probeLinks'] = rp.links;
  await Future<void>.delayed(Duration(milliseconds: pause));
  final rl = RecNet(IoNetwork(clock));
  final ql = Queries(QueryEnv(catalog: catalog, net: rl, clock: clock));
  final r = await ql.live(d, host, port, queryPort: qp);
  out['live'] = rec(r.info);
  out['players'] = [for (final x in r.players) {'name': x.name, 'score': x.score, 'ping': x.ping, 'team': x.team}];
  out['rules'] = {for (final kv in r.rules) kv.$1: kv.$2};
  out['lines'] = [for (final l in detailLines(catalog, d, r)) '${l.$1}: ${l.$2}'];
  out['liveLinks'] = rl.links;
  await Future<void>.delayed(Duration(milliseconds: pause));

  // c. detection without the game (Add server by address)
  final rd = RecNet(IoNetwork(clock));
  String? data(String n) => File('${a[0]}/$n').existsSync() ? File('${a[0]}/$n').readAsStringSync() : null;
  final det = Detector(Queries(QueryEnv(catalog: catalog, net: rd, clock: clock)),
      portHints: detectTable(data('port-hints.json')), gameSpyDisplay: detectTable(data('gamespy-names.json')));
  final f = await det.detect(host, port, queryPort: qp);
  final dd = f == null ? null : catalog.byName(f.game);
  out['detect'] = rec(f);
  out['detectKey'] = dd?.key ?? '';
  out['detectShown'] = f == null || dd == null ? '' : shownGameName(catalog, dd.name, f.map);
  out['detectLinks'] = rd.links;

  // d. join arguments as the library join builds them (template with the row's folder, then the password)
  final t = JoinTemplates(catalog);
  final row = p ?? r.info;
  final folder = row?.folder ?? '';
  final pw = opt['pw'] ?? '';
  final base = t.build(d, host, port, mod: folder.isNotEmpty ? folder : t.defaultMod(d)) ?? gameJoinArgs(d, host, port);
  out['join'] = withPassword(d, base, pw);
  out['joinTemplate'] = t.rawKey(d);
  out['mod'] = t.modNameFor(d, folder);

  // I2: the fake rules over this one server
  out['fake'] = row == null ? '' : fakesOf([row.copyWith(host: host, port: port)]).values.map((e) => e.reason).join(';');

  // e. rcon
  final rpw = opt['rcon'] == 'env' ? (Platform.environment['QA_RCON'] ?? '') : (opt['rcon'] ?? '');
  if (rpw.isNotEmpty) {
    final s = rconSetFor(catalog, d);
    out['rconSet'] = s == null ? '' : '${s.$2}/${s.$1.protocol}';
    if (s != null) {
      final rport = int.tryParse(opt['rconport'] ?? '') ?? port;
      final rr = RecNet(IoNetwork(clock));
      final env = QueryEnv(catalog: catalog, net: rr, clock: clock);
      out['rconLinks'] = rr.links;
      Future<String> run(String pwx, List<String> cmds) async {
        final c = RconClient(env.net, clock, host, rport, pwx, s.$1, user: opt['rconuser'] ?? '');
        try {
          final b = StringBuffer('connect: ${(await c.connect()).trim()}\n');
          for (final k in cmds) {
            b.write('$k: ${(await c.exec(k)).trim()}\n');
          }
          return b.toString();
        } on RconError catch (e) {
          return 'RconError: $e';
        } on Object catch (e) {
          return 'error: $e';
        } finally {
          c.close();
        }
      }

      out['rconRight'] = await run(rpw, [opt['rconcmd'] ?? 'status']);
      out['rconWrong'] = await run('${rpw}x', const []);
    }
  }
  final js = const JsonEncoder.withIndent(' ').convert(out);
  if (opt['out'] != null) {
    File(opt['out']!).writeAsStringSync(js);
  }
  final short = Map.of(out)..removeWhere((k, v) => k.endsWith('Links') || k == 'rules');
  stdout.writeln(const JsonEncoder.withIndent(' ').convert(short));
}
