/// Adapter of area 09-lan: the LAN server search (sweep ranges, known servers, the deep scan, the owner of an answer).
/// Hand cases are measured on the code; every case adds checks that fail on an obvious wrong implementation.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show a2sInfoRequest;
import 'package:rehlsw_core/src/query/q3.dart' show q3GetStatus;
import 'package:rehlsw_core/testing.dart';

import 'catalog_adapter.dart' show shippedCatalog;
import 'runner.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('extra check failed: $what');
}

/// Bytes as the oracle wrote them: printable ASCII as it is, the rest as \xHH.
String _esc(Uint8List b) => b.map((c) => c >= 0x20 && c < 0x7F ? String.fromCharCode(c) : '\\x${c.toRadixString(16).toUpperCase().padLeft(2, '0')}').join();

class LanAdapter extends AreaAdapter {
  @override
  String get area => '09-lan';

  @override
  Future<Object?> run(GoldenCase c) async {
    final m = c.input is Map ? c.inputMap : <String, Object?>{};
    switch (c.id) {
      case 'sweep-range':
        final res = <Object?>[];
        for (final x in (m['items']! as List).cast<Map<String, Object?>>()) {
          final h = subnetHosts(x['ip']! as String, x['mask']! as String, x['widest']! as int).toList();
          _check(!h.contains(v4Number(parseIPv4(x['ip']! as String)!)), 'own address left out');
          res.add({...x, 'count': h.length, 'first': h.isEmpty ? '' : v4Text(h.first), 'last': h.isEmpty ? '' : v4Text(h.last)});
        }
        return {'results': res};
      case 'known-servers':
        final items = (m['items']! as List).cast<String>();
        final k = LanKnown(servers: items.join(','));
        _check(k.servers.length == 3 && k.serversOf('q3').length == 2, 'the setting keeps only valid entries');
        k.rememberServers([for (var i = 0; i < 250; i++) ('q3', '10.0.${i ~/ 200}.${i % 200 + 1}', 27960)]);
        _check(k.servers.length == knownServersMax, 'at most 200');
        return {'valid': [for (final e in items) parseKnownServer(e) != null]};
      case 'deep-scan-fakes':
        return _deepScan(m);
      case 'lan-server-owner':
        return _owners(m);
    }
    return 'NO ADAPTER for case ${c.id}';
  }

  Future<Object?> _deepScan(Map<String, Object?> m) async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final ff = [0xFF, 0xFF, 0xFF, 0xFF];
    List<int> info(String name, String map, String folder, int proto) => [
          ...ff, 0x49, proto, ...latin1.encode('$name\x00$map\x00$folder\x00Counter-Strike\x00'), 10, 0, 3, 16, 0, 0x64, 0x6C, 0, 0, ...latin1.encode('1.1.2.7/Stdio\x00')
        ];
    List<int> q3(String name, String map) => [...ff, ...latin1.encode('statusResponse\n\\sv_hostname\\$name\\mapname\\$map\\protocol\\68\\sv_maxclients\\16\n')];
    final chal = [0x11, 0x22, 0x33, 0x44];
    final gs = net.udpServer('127.0.0.1', 27015)
      ..on(a2sInfoRequest, [
        [...ff, 0x41, ...chal]
      ])
      ..on([...a2sInfoRequest, ...chal], [info('LAN CS', 'de_dust2', 'cstrike', 48)]);
    final q = net.udpServer('127.0.0.2', 27960)..on(q3GetStatus, [q3('Second Address', 'q3dm17')]);
    final odd = net.udpServer('127.0.0.1', 27961)..on(q3GetStatus, [q3('Odd Port', 'q3dm6')]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final reps = [cat.byKey('halflife_steam')!, cat.byKey('quake3')!];
    final found = await clock.run(() => deepScan(env, reps, (m['hosts']! as List).cast<String>(), (m['ports']! as List).cast<int>(), skip: (m['skip']! as List).cast<String>().toSet()));
    _check(!net.sentTo.contains(const Endpoint('127.0.0.2', 27962)), 'a skipped address is not asked');
    _check(net.sentTo.where((e) => e == const Endpoint('127.0.0.1', 27015)).length == 4, 'three queries and one challenge answer');
    List<String> got(FakeUdpServer s) => [for (final b in s.got) _esc(b)]..sort();
    return {
      'found': [
        for (final (fam, l) in found)
          {
            'family': fam,
            'servers': [for (final f in l) {'host': f.host, 'port': f.port, 'name': f.name, 'map': f.map, 'folder': f.folder, 'proto': f.proto, 'version': f.version}]
          }
      ],
      'receivedAtGoldSrc': got(gs), 'receivedAtQuake3': got(q), 'receivedAtOddPort': got(odd),
    };
  }

  Object? _owners(Map<String, Object?> m) {
    final cat = shippedCatalog();
    final out = <Object?>[];
    for (final a in (m['answers']! as List).cast<Map<String, Object?>>()) {
      final fam = a['family']! as String;
      final raw = a['raw'] is Map ? (a['raw']! as Map).cast<String, String>() : null;
      final folder = a['folder'] as String? ?? '';
      final proto = a['proto'] as int? ?? 0;
      final rawAll = raw ?? (fam == 'goldsrc' ? {'protocol': '$proto', 'folder': folder} : null);
      final f = ServerRecord(
          name: raw?['hostname'] ?? 'x', game: '', players: 0, max: 16, map: raw?['mapname'] ?? '', pingMs: 5, host: '10.0.0.2', port: 27015,
          folder: folder, proto: proto, raw: rawAll == null ? null : (ciMap<String>()..addAll(rawAll)));
      final (owner, sure) = lanOwnerSure(cat, lanFamily(cat, fam), f);
      out.add({'game': owner?.key, 'sure': sure});
    }
    // extra: a sure answer replaces a guess, a guess never replaces a sure one
    final rows = LanRows();
    const base = ServerRecord(name: 'x', game: '', players: 0, max: 16, map: 'q3dm17', pingMs: 5, host: '10.0.0.9', port: 27960);
    rows.assign(cat, lanFamily(cat, 'q3'), [base.copyWith(raw: ciMap<String>()..addAll({'protocol': '68'}))]);
    rows.assign(cat, lanFamily(cat, 'q3'), [base.copyWith(map: 'mp_dome', raw: ciMap<String>()..addAll({'mapname': 'mp_dome', 'protocol': '20604'}))]);
    rows.assign(cat, lanFamily(cat, 'q3'), [base.copyWith(raw: ciMap<String>()..addAll({'protocol': '68'}))]);
    _check(rows.rows.length == 1 && rows.rows.single.map == 'mp_dome', 'one row per address, the sure one stays');
    return {'owners': out};
  }
}
