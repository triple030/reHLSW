/// Own dedicated servers recorded on the LAN (tool/live_check.dart): each fixture replays the real
/// packets of the probe, the detail, the detection without the game and the rcon, and checks them against the
/// server's config (the truth: name, map, slots, password, mod).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _hex(String s) => Uint8List.fromList([for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

/// The recorded links as fake servers: per request the packets that came after it.
FakeNetwork replay(FakeClock clock, List<dynamic>? links) {
  final net = FakeNetwork(clock);
  final tcp = <String, List<(List<int>?, List<int>)>>{};
  for (final l in links ?? const []) {
    final m = l as Map<String, dynamic>;
    final host = m['host'] as String, port = m['port'] as int;
    final ev = [for (final e in (m['ev'] as List).cast<List<dynamic>>()) (e[0] as String, _hex(e[1] as String))];
    final pairs = <(List<int>?, List<int>)>[];
    List<int>? out;
    var ins = <int>[];
    final udpIns = <Uint8List>[];
    void flush() {
      if (m['kind'] == 'udp') {
        if (out != null && udpIns.isNotEmpty) {
          final s = net.udpServer(host, port);
          final o = out;
          // the Zandronum query carries the time in its last 4 bytes
          if (o.length == 13 && o[0] == 0xFF && o[1] == 0xC7 && o[2] == 0 && o[3] == 0 && o[4] == 0) {
            s.onPrefix(o.sublist(0, 9), List.of(udpIns));
          } else {
            s.on(o, List.of(udpIns));
          }
        }
      } else if (out != null || ins.isNotEmpty) {
        pairs.add((out, ins));
      }
    }

    for (final (k, b) in ev) {
      if (k == 'o') {
        flush();
        out = b;
        ins = <int>[];
        udpIns.clear();
      } else {
        ins = [...ins, ...b];
        udpIns.add(b);
      }
    }
    flush();
    if (m['kind'] == 'tcp') tcp.putIfAbsent('$host:$port', () => []).addAll(pairs);
  }
  for (final e in tcp.entries) {
    final p = e.value;
    final i = e.key.lastIndexOf(':');
    final greet = p.isNotEmpty && p.first.$1 == null ? p.first.$2 : null;
    net.tcpServer(
        e.key.substring(0, i),
        int.parse(e.key.substring(i + 1)),
        FakeTcpServer(
            greeting: greet,
            answer: (got) {
              for (final x in p) {
                if (x.$1 != null && bytesEqual(Uint8List.fromList(x.$1!), got)) return x.$2.isEmpty ? null : x.$2;
              }
              return null;
            }));
  }
  return net;
}

void _same(String what, ServerRecord? f, Map<String, dynamic>? want) {
  if (want == null) return;
  expect(f, isNotNull, reason: '$what: no record');
  final got = <String, Object?>{
    'game': f!.game,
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
  };
  for (final k in want.keys) {
    expect(got[k], want[k], reason: '$what $k');
  }
}

void main() {
  final cat = shippedCatalog();
  // the detection tables as the app loads them (02 rules 79, 80)
  final hints = detectTable(File('../../data/port-hints.json').readAsStringSync());
  final gsNames = detectTable(File('../../data/gamespy-names.json').readAsStringSync());
  final dir =Directory('test/fixtures/live');
  final files = dir.existsSync() ? (dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()..sort((a, b) => a.path.compareTo(b.path))) : <File>[];
  for (final file in files) {
    final fx = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final name = file.uri.pathSegments.last;
    final exp = fx['expect'] as Map<String, dynamic>;
    final d = cat.byKey(fx['game'] as String);
    if (d == null) continue;
    final host = fx['host'] as String, port = fx['port'] as int, qp = fx['qport'] as int;
    test('$name: probe, detail, detection, join, fake rules, rcon as on the real server', () async {
      final clock = FakeClock();
      if (fx['probeLinks'] != null && exp['probe'] != null) {
        final q = Queries(QueryEnv(catalog: cat, net: replay(clock, fx['probeLinks'] as List), clock: clock));
        final p = await clock.run(() => q.probeServer(d, host, port, queryPort: qp));
        _same('probe', p, exp['probe'] as Map<String, dynamic>);
        expect(fakesOf([p!.copyWith(host: host, port: port)]), isEmpty, reason: 'I2: an own real server is no fake');
        final t = JoinTemplates(cat);
        if (exp['join'] != null) {
          final base = t.build(d, host, port, mod: p.folder.isNotEmpty ? p.folder : t.defaultMod(d)) ?? gameJoinArgs(d, host, port);
          expect(withPassword(d, base, fx['pw'] as String), exp['join'], reason: 'join');
        }
        if (exp['mod'] != null) expect(t.modNameFor(d, p.folder), exp['mod'], reason: 'mod');
        // the LAN search takes the owner from the rules of the answer (09 N54)
        if (exp['rulesKey'] != null) expect(cat.byRules(p.raw)?.key, exp['rulesKey'], reason: 'owner by rules');
      }
      if (fx['liveLinks'] != null && exp['live'] != null) {
        final q = Queries(QueryEnv(catalog: cat, net: replay(clock, fx['liveLinks'] as List), clock: clock));
        final r = await clock.run(() => q.live(d, host, port, queryPort: qp));
        _same('live', r.info, exp['live'] as Map<String, dynamic>);
        if (exp['playerNames'] != null) expect([for (final x in r.players) x.name], exp['playerNames'], reason: 'players');
        if (exp['rules'] != null) {
          for (final e in (exp['rules'] as Map<String, dynamic>).entries) {
            expect(r.rule(e.key), e.value, reason: 'rule ${e.key}');
          }
        }
        if (exp['lines'] != null) {
          final lines = [for (final l in detailLines(cat, d, r)) '${l.$1}: ${l.$2}'];
          for (final l in exp['lines'] as List) {
            expect(lines, contains(l), reason: 'detail line');
          }
        }
      }
      if (fx['detectLinks'] != null && exp['detectKey'] != null) {
        final det = Detector(Queries(QueryEnv(catalog: cat, net: replay(clock, fx['detectLinks'] as List), clock: clock)),
            portHints: hints, gameSpyDisplay: gsNames);
        final f = await clock.run(() => det.detect(host, port, queryPort: qp));
        expect(f == null ? '' : cat.byName(f.game)?.key, exp['detectKey'], reason: 'detected game');
        if (exp['detect'] != null) _same('detect', f, exp['detect'] as Map<String, dynamic>);
      }
      if (fx['rconLinks'] != null && exp['rcon'] != null) {
        final s = rconSetFor(cat, d)!;
        final rport = (fx['rconPort'] as int?) ?? 0;
        final net = replay(clock, fx['rconLinks'] as List);
        Future<String> run(String pw, List<String> cmds) async {
          final c = RconClient(net, clock, host, rport > 0 ? rport : port, pw, s.$1, user: (fx['rconUser'] as String?) ?? '');
          try {
            final b = StringBuffer(await c.connect());
            for (final k in cmds) {
              b.write(await c.exec(k));
            }
            return b.toString();
          } on RconError catch (e) {
            return 'RconError: $e';
          } finally {
            c.close();
          }
        }

        final pw = fx['rconPw'] as String;
        final cmd = fx['rconCmd'] as String;
        final right = await clock.run(() => run(pw, [if (cmd.isNotEmpty) cmd]));
        for (final x in exp['rcon'] as List) {
          expect(right, contains(x), reason: 'rcon answer');
        }
        if (exp['rconWrong'] != null) expect(await clock.run(() => run('${pw}x', const [])), exp['rconWrong'], reason: 'wrong password');
      }
    });
  }
}
