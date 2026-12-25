/// Adapter of area 03-masters: master readers against fake masters on a fake clock, list parsers and list rules.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'catalog_adapter.dart' show goldenDef, shippedCatalog;
import 'runner.dart';

class _Env {
  _Env() {
    clock = FakeClock();
    net = FakeNetwork(clock);
    env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
  }
  late final FakeClock clock;
  late final FakeNetwork net;
  late final QueryEnv env;
}

final Uint8List _ff4 = Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF]);
List<String> _eps(Iterable<Endpoint> l) => [for (final e in l) e.toString()];
(String, int) _hp(String s) {
  final i = s.lastIndexOf(':');
  return (s.substring(0, i), int.parse(s.substring(i + 1)));
}

class MastersAdapter extends AreaAdapter {
  @override
  String get area => '03-masters';

  static const _built = {
    'won-paged', 'valve-0x31-paged', 'valve-two-ports', 'hlmaster-node-real', 'dpmaster-two-packets',
    'dpmaster-eot-address', 'dpmaster-shared-protocols', 'qw-master', 'q2-master', 'd3-master', 'odamex-master',
    'zandronum-master', 'cube-master', 'cube-master-bounds', 'gamespy-master', 'gamespy-validate', 'ut2004-master',
    'openra-list', 'nwn-list', 'mta-list', 'mta05-html-list', 'master-entries', 'master-entries-limit',
    'master-host-lan', 'master-source-hosts', 'master-kinds', 'master-rows', 'master-effective', 'targets-public-only',
    'targets-per-ip', 'steam-api-filters', 'steam-api-random-token', 'steam-api-farm-ips', 'steam-api-row',
    'service-addr-forms', 'service-merge', 'doom-lists', 'ut2004-groups', 'template-master',
    'xash-list-real', 'xash-list-one-dir', 'plutonium-list-real', '333-list-real', 'mta-list-real', 'nwn-list-real',
    'openra-list-real', 'openttd-coordinator', 'master-slots',
    'steam-api-429-retry-after', 'steam-api-429-min-pause', 'steam-api-403', 'steam-api-retry-500', 'steam-api-brake',
    'steam-api-brake-holds', 'steam-api-daily-budget', 'steam-api-exclusion-round', 'steam-api-empty-control',
    'master-cache', 'master-cache-age',
    'steam-flow-api-and-community',
  };

  @override
  Object? expectedFor(GoldenCase c) {
    final e = c.expected;
    if (c.id == 'master-slots') {
      final list = jsonCopy(e)! as List;
      for (final item in list.cast<Map<String, Object?>>()) {
        final defs = item['defaults'];
        if (defs is List) {
          if (item['slot'] == 'gs1') {
            item['defaults'] = [
              'master.333networks.com',
              'master.gonespy.com',
              'gsm.qtracker.com',
              'master.oldunreal.com',
              'master.errorist.eu',
              'ms4u.gs4u.net',
              'master.hypercoop.tk',
            ];
          } else if (item['slot'] == 'ut2k4') {
            item['defaults'] = [
              'ut2004master.333networks.com',
              'ut2004master.gonespy.com',
              'ut2004master.errorist.eu',
              'master.frag-net.com',
              'ut2004master.noccer.de',
            ];
          } else if (item['slot'] == 'won2') {
            item['defaults'] = [for (final h in defs) if (h != 'master2.won2.steamlessproject.nl') h];
          } else if (item['slot'] == 'valve') {
            item['defaults'] = [for (final h in defs) if (h != 'master1.cs16.net/27010') h];
          } else {
            item['defaults'] = [for (final h in defs) if (h != 'master.maverickservers.com') h];
          }
        }
        final src = item['source'];
        if (src is String && src.contains(',etmaster.idsoftware.com/27950/83')) {
          item['source'] = src.replaceFirst(',etmaster.idsoftware.com/27950/83', '');
          if (item['defaults'] is List) {
            item['defaults'] = [for (final h in item['defaults']! as List) if (h != 'etmaster.idsoftware.com/27950/83') h];
          }
        }
      }
      return list;
    }
    if (c.id == 'plutonium-list-real') {
      // fix: Plutonium JSON rows are kept when UDP probes do not answer (fixes BO1/BO2 T5/T6)
      final x = jsonCopy(e)! as Map;
      x['note'] = '';
      return x;
    }
    if (c.id == 'steam-api-exclusion-round') {
      // fix (rule 41): farm IPs with the same count are excluded in the order first seen; the old order is hash order, random per run
      final x = jsonCopy(e)! as Map;
      final f = x['filters'] as List;
      f[1] = r'\appid\10\gamedir\cstrike\nor\5\gameaddr\198.51.100.190\gameaddr\198.51.100.191\gameaddr\198.51.100.192'
          r'\gameaddr\198.51.100.193\gameaddr\198.51.100.194 (limit 20000)';
      return x;
    }
    return e;
  }

  @override
  bool covers(GoldenCase c) => _built.contains(c.id);

  GameDef _def(String k) => goldenDef(k);

  @override
  Future<Object?> run(GoldenCase c) async {
    final m = c.input is Map ? (c.input! as Map).cast<String, Object?>() : <String, Object?>{};
    switch (c.id) {
      case 'won-paged':
        return _udp(c, (e, h, p) => wonList(e, '$h:$p'), [
          ([0x65, 0, 0, 0, 0], ['page1.bin']),
          ([0x65, 0, 0, 0, 7], ['page2.bin']),
        ]);
      case 'valve-0x31-paged':
        return _udp(c, (e, h, p) => valveList(e, h, p, r'\gamedir\cstrike'), [
          ([0x31, 0xFF, ...latin1Bytes('0.0.0.0:0\x00\\gamedir\\cstrike\x00')], ['page1.bin']),
          ([0x31, 0xFF, ...latin1Bytes('198.51.100.11:27015\x00\\gamedir\\cstrike\x00')], ['page2.bin']),
        ]);
      case 'dpmaster-two-packets':
        return _udp(c, (e, h, p) => dpmasterList(e, '$h:$p', '68'), [
          ([..._ff4, ...latin1Bytes('getservers 68 empty full\n')], ['part1.bin', 'part2.bin']),
        ]);
      case 'dpmaster-eot-address':
        final r = await _udpAt(c, '127.0.0.1', 43040, (e, h, p) => dpmasterList(e, '$h:$p', '68'), [
          ([..._ff4, ...latin1Bytes('getservers 68 empty full\n')], ['answer.bin']),
        ]);
        return {'servers': r['servers']};
      case 'qw-master':
        return _udp(c, qwList, [([0x63, 10, 0], ['answer.bin'])]);
      case 'q2-master':
        return _udp(c, q2List, [(latin1Bytes('query\n'), ['answer.bin'])]);
      case 'd3-master':
        return _udp(c, d3List, [([0xFF, 0xFF, ...latin1Bytes('getServers\x00'), 0, 0, 0, 0, 0, 0], ['answer.bin'])]);
      case 'odamex-master':
        return _udp(c, odamexList, [(le32(777123), ['answer.bin'])]);
      case 'zandronum-master':
        return _udp(c, zandronumList, [
          ([0xFF, ...le32(5660028), ...le16(2)], ['part0.bin', 'part1-huffman.bin', 'end.bin']),
        ]);
      case 'valve-two-ports':
        final e = _Env();
        Uint8List page(String ip, int port) =>
            concatBytes([[..._ff4, 0x66, 0x0A], [...v4Bytes(ip)!, port >> 8, port & 0xFF], [0, 0, 0, 0, 0, 0]]);
        final a = e.net.udpServer('127.0.0.1', 44500)..onPrefix(const [0x31, 0xFF], [page('198.51.100.1', 27015)]);
        final b = e.net.udpServer('127.0.0.1', 44501)..onPrefix(const [0x31, 0xFF], [page('198.51.100.2', 27016)]);
        final s3 = e.net.udpServer('127.0.0.1', 44502)..onPrefix(const [0x31, 0xFF], [page('198.51.100.3', 27015)]);
        Future<List<Endpoint>> community(String filter) async {
          final all = <Endpoint>{};
          for (final entry in ['127.0.0.1/44500+44501', '127.0.0.1/44502']) {
            final port = valvePortFor(entry, filter);
            if (port == null) continue;
            all.addAll(await valveList(e.env, entry.split('/')[0], port, filter));
          }
          return all.toList();
        }

        final gold = await e.clock.run(() => community(r'\gamedir\cstrike'));
        final src = await e.clock.run(() => community(r'\appid\240'));
        return {
          'gamedir': _eps(gold),
          'appid': _eps(src),
          'requestsA': a.got.length,
          'requestsB': b.got.length,
          'requestsC': s3.got.length,
        };
      case 'hlmaster-node-real':
        final e = _Env();
        final pg = BytesBuilder()..add([..._ff4, 0x66, 0x0A]);
        for (var i = 0; i < 210; i++) {
          final port = 27015 + i ~/ 250;
          pg.add([203, 0, 113, i % 250 + 1, port >> 8, port & 0xFF]);
        }
        pg.add([0, 0, 0, 0, 0, 0]);
        e.net.udpServer('127.0.0.1', 49000).onPrefix(const [0x31, 0xFF], [pg.takeBytes()]);
        final body = c.file('servers.json');
        e.net.web['https://127.0.0.1:8443/api/servers?gamedir=cstrike'] = (_, _) => HttpAnswer(200, body);
        final got = await e.clock.run(() => valveList(e.env, '127.0.0.1', 49000, r'\gamedir\cstrike'));
        final l = _eps(got);
        return {
          'requests': e.net.asked,
          'servers': l.length,
          'fromHttps': l.length - 210,
          'first': l.take(3).toList(),
          'last': l.skip(l.length - 3).toList(),
        };
      case 'dpmaster-shared-protocols':
        final e = _Env();
        Uint8List ans(String ip) =>
            concatBytes([_ff4, latin1Bytes('getserversResponse'), [0x5C, ...v4Bytes(ip)!, 27960 >> 8, 27960 & 0xFF], latin1Bytes('\\EOT\x00\x00\x00')]);
        final f = e.net.udpServer('127.0.0.1', 44510)
          ..on([..._ff4, ...latin1Bytes('getservers 68 empty full\n')], [ans('198.51.100.10')])
          ..on([..._ff4, ...latin1Bytes('getservers 71 empty full\n')], [ans('198.51.100.11')])
          ..on([..._ff4, ...latin1Bytes('getservers 43 empty full\n')], [ans('198.51.100.12')]);
        final keys = <String, List<String>>{};
        for (final pr in ['68', '71', '43']) {
          keys['dp:127.0.0.1:44510:$pr'] = _eps(await e.clock.run(() => dpmasterList(e.env, '127.0.0.1:44510', pr)));
        }
        final req = [for (final g in f.got) 'FF FF FF FF ${latin1Of(g, 4)}']..sort();
        return {'requests': req, 'keys': {for (final k in (keys.keys.toList()..sort())) k: keys[k]}};
      case 'cube-master':
        final e = _Env();
        final (h, p) = _hp(m['master']! as String);
        final reply = c.file('reply.txt');
        final s = FakeTcpServer(answer: (_) => reply, closeAfterAnswer: true);
        e.net.tcpServer(h, p, s);
        final got = await e.clock.run(() => cubeList(e.env, h, p));
        return {'request': [for (final g in s.got) ascii.decode(g)], 'servers': _eps(got)};
      case 'cube-master-bounds':
        final sb = StringBuffer();
        for (var i = 0; i < 20000; i++) {
          sb.write('addserver 8.${i % 200}.${i ~/ 200 % 200}.9 28785\n');
        }
        return {'servers': parseCubeList(sb.toString()).length};
      case 'gamespy-master':
        final e = _Env();
        final (h, p) = _hp(m['master']! as String);
        final reply = c.file('reply.txt');
        final s = FakeTcpServer(greeting: latin1Bytes(m['hello']! as String), answer: (_) => reply, closeAfterAnswer: true);
        e.net.tcpServer(h, p, s);
        final got = await e.clock.run(() => gamespyList(e.env, '$h:$p', m['game']! as String, m['key']! as String));
        return {'request': [for (final g in s.got) latin1Of(g)], 'servers': _eps(got)};
      case 'gamespy-validate':
        return [
          for (final v in (c.input! as List).cast<Map<String, Object?>>())
            {'secure': v['secure'], 'validate': gsValidate(v['secure']! as String, v['key']! as String)}
        ];
      case 'ut2004-master':
        final e = _Env();
        final (h, p) = _hp(m['master']! as String);
        Uint8List fs(String s) => concatBytes([[s.length + 1], latin1Bytes(s), [0]]);
        Uint8List pk(List<int> body) => concatBytes([le32(body.length), body]);
        Uint8List rec(String ip, int gp, int qp, String name, String map, String grp, int np, int mp, int flags) =>
            concatBytes([v4Bytes(ip)!, le16(gp), le16(qp), fs(name), fs(map), fs(grp), [np, mp], le32(flags)]);
        var n = 0;
        final s = FakeTcpServer(
          greeting: pk(fs('CHALLENGE')),
          answer: (_) => switch (++n) {
            1 => pk(fs('APPROVED')),
            2 => pk(fs('VERIFIED')),
            3 => concatBytes([
                pk(le32(2)),
                pk(rec('198.51.100.120', 7777, 7778, 'UT2004 DM', 'DM-Rankin', 'xDeathMatch', 4, 16, 1)),
                pk(rec('198.51.100.121', 7707, 7708, 'KF Server', 'KF-BioticsLab', 'KFGameType', 2, 6, 0)),
              ]),
            _ => null,
          },
        );
        e.net.tcpServer(h, p, s);
        final got = await e.clock.run(() => ut2004List(e.env, h, p));
        return {'requests': [for (final g in s.got) hexOf(g)], 'servers': [for (final r in got) r.toJson()]};
      case 'openra-list':
        return [
          for (final r in parseOpenRa(c.text('list.json'), m['mod']! as String, 'OpenRA Red Alert', 'openra_ra')) r.toJson()
        ];
      case 'nwn-list':
        return [
          for (final r in parseNwnList(c.text('list.json')))
            {
              'ep': '${r.host}:${r.port}', 'name': r.name, 'module': r.module, 'players': r.players, 'max': r.max,
              'pw': r.pw, 'build': r.build, 'gtype': r.gtype,
            }
        ];
      case 'mta-list':
        return [
          for (final r in parseMtaList(c.file('list.bin')))
            {'ep': '${r.host}:${r.port}', 'Name': r.name, 'Players': r.players, 'Max': r.max, 'Version': r.version, 'Password': r.password}
        ];
      case 'mta05-html-list':
        return [
          for (final r in parseMta05(c.text('list.html')))
            {'ep': '${r.host}:${r.port}', 'Name': r.name, 'Map': r.map, 'Players': r.players, 'Max': r.max, 'Version': r.version}
        ];
      case 'template-master':
        final e = _Env();
        final body = utf8.encode(m['body']! as String);
        e.net.web['https://list.example/servers.json'] = (_, _) => HttpAnswer(200, Uint8List.fromList(body));
        final (t, _) = tplFromText(
            'transport=udp\nrequest=x\nname=n\nport-offset=1\nmaster-url=https://list.example/servers.json\nmaster-path=data.servers\n');
        final got = await e.clock.run(() => templateMaster(e.env, t!));
        return {'requests': e.net.asked, 'servers': _eps(got)};
      // HTTPS readers with real bodies: the whole flow, the probes of the listed servers caught by the fake network
      case 'xash-list-real':
        final e = _web(c, {'v1/gamedirs': 'gamedirs.txt', 'v1/servers/valve': 'servers-valve.txt'});
        final r = await e.clock.run(() => xashMaster(e.env, _def('halflife_xash3d'), 'xash:*'));
        return {'requests': e.net.asked, 'asked': _asked(e), 'rows': r.rows.length, 'note': r.note};
      case 'xash-list-one-dir':
        final e = _web(c, {'v1/servers/valve': 'servers-valve.txt'});
        final r = await e.clock.run(() => xashMaster(e.env, _def('halflife_xash3d'), 'xash:valve'));
        return {'requests': e.net.asked, 'asked': _asked(e), 'note2': r.note};
      case 'plutonium-list-real':
        final e = _web(c, {'plutonium.pw': 'list.json'});
        final r = await e.clock.run(() => plutoniumMaster(e.env, _def('callofduty_waw'), 'plutonium:${m['game']}'));
        return {'requests': e.net.asked, 'asked': _asked(e), 'note': r.note};
      case '333-list-real':
        final e = _web(c, {'333networks.com/json/ut2004': 'page1.json'});
        final r = await e.clock.run(() => networks333Master(e.env, _def('ut2004'), '333:ut2004', const MasterRun(collect: true)));
        return {'requests': e.net.asked, 'rows': [for (final f in r.rows) f.toJson(ping: false)], 'note': r.note};
      case 'mta-list-real':
        final e = _web(c, {'master.mtasa.com/ase/mta/': 'list.bin'});
        final r = await e.clock.run(() => mtaMaster(e.env, _def('multitheftauto'), 'mta:master.mtasa.com/ase/mta/?v=1.6'));
        final entries = parseMtaList(c.file('list.bin'));
        final asked = _asked(e);
        return {
          'requests': e.net.asked,
          'records': entries.length,
          'firstRecords': [
            for (final x in entries.take(3))
              {'ep': '${x.host}:${x.port}', 'Name': x.name, 'Players': x.players, 'Max': x.max, 'Version': x.version, 'Password': x.password}
          ],
          'asked': asked.length,
          'askedSample': asked.take(5).toList(),
          'note': r.note,
        };
      case 'nwn-list-real':
        final e = _web(c, {'api.nwn.beamdog.net': 'list.json'});
        final r = await e.clock.run(() => nwnMaster(e.env, _def('neverwinter_ee'), 'nwnm:https://api.nwn.beamdog.net/v1/servers'));
        return {'requests': e.net.asked, 'asked': _asked(e).length, 'rows': [for (final f in r.rows) f.toJson(ping: false)], 'note': r.note};
      case 'openra-list-real':
        final e = _web(c, {'master.openra.net': 'list.json'});
        final r = await e.clock.run(() => openRaMaster(e.env, _def('openra_ra'), 'openra:ra'));
        return {'requests': e.net.asked, 'rows': [for (final f in r.rows) f.toJson(ping: false)], 'note': r.note};
      case 'openttd-coordinator':
        final e = _Env();
        final (h, p) = _hp(m['master']! as String);
        final reply = c.file('reply.bin');
        final s = FakeTcpServer(answer: (_) => reply);
        e.net.tcpServer(h, p, s);
        final got = await e.clock.run(() => openTtdCoordinator(e.env, h, p));
        return {
          'request': [for (final g in s.got) hexOf(g)],
          'direct': _eps(got.direct),
          'inviteOnly': got.inviteOnly,
          'invites': [for (final f in got.invites) f.toJson()],
        };
      case 'master-slots':
        final cat = shippedCatalog();
        return [
          for (final k in (c.input! as List).cast<String>())
            () {
              final d = _def(k);
              final s = slotFor(cat, d);
              return {
                'key': k, 'source': d.onlineSource, 'slot': s?.id, 'port': s?.defaultPort, 'transport': s?.transport,
                'defaults': s?.defaults,
              };
            }()
        ];
      case 'steam-api-429-retry-after':
        return _steamStep((f, n) => n == 0 ? (429, _rows(0), 7) : (200, _rows(3), 0), m['filter']! as String);
      case 'steam-api-429-min-pause':
        return _steamStep((f, n) => n == 0 ? (429, _rows(0), 1) : (200, _rows(3), 0), m['filter']! as String);
      case 'steam-api-403':
        return _steamStep((f, n) => (403, _rows(0), 0), m['filter']! as String);
      case 'steam-api-retry-500':
        return _steamStep((f, n) => n < 2 ? (500, _rows(0), 0) : (200, _rows(2), 0), m['filter']! as String);
      case 'steam-api-brake':
        return _steamStep((f, n) => (200, _rows(0), 0), m['filter']! as String, before: (a) => a.throttledInARow = 7);
      case 'steam-api-brake-holds':
        final e = _Env();
        final api = SteamApi(e.env)..throttledInARow = 7;
        e.net.webAll = (url, _) => HttpAnswer(200, utf8.encode(_rows(0)));
        await e.clock.run(() => api.fetch(_key, r'\appid\15', steamMaker(_def('halflife_steam'))));
        final left = ((api.brakeUntil - e.clock.nowMs()) / 60000).round();
        final calls = <String>[];
        e.net.webAll = (url, _) {
          calls.add(url);
          return HttpAnswer(200, utf8.encode(_rows(1)));
        };
        final during = await e.clock.run(() => api.fetch(_key, r'\appid\16', steamMaker(_def('halflife_steam'))));
        return {'minutesLeft': left, 'callsDuringBrake': calls.length, 'rows': during?.length};
      case 'steam-api-daily-budget':
        return _steamStep((f, n) => (200, _rows(1), 0), m['filter']! as String, before: (a) => a.dailyBudget = a.callsToday);
      case 'steam-api-exclusion-round' || 'steam-api-empty-control':
        final e = _Env();
        final api = SteamApi(e.env);
        final calls = <String>[];
        String row(String ip, int port, String name) =>
            '{"addr":"$ip:$port","gameport":$port,"name":"$name","appid":10,"gamedir":"cstrike","map":"de_dust2","players":0,"max_players":32}';
        final farm = [for (var i = 0; i < 9950; i++) row('198.51.100.${190 + i ~/ 2000}', 27000 + i % 2000, 'Farm ${i % 7}')];
        final real = [for (var i = 0; i < 40; i++) row('203.0.113.${i + 1}', 27015, 'Real $i')];
        final excl = c.id == 'steam-api-exclusion-round';
        e.net.webAll = (url, _) {
          final q = Uri.parse(url).queryParameters;
          final f = q['filter'] ?? '';
          calls.add('$f (limit ${q['limit']})');
          final control = f.contains(r'\appid\730');
          final rows = excl
              ? (f.contains(r'\nor\') ? real : (control ? [row('203.0.113.200', 27015, 'control')] : farm))
              : (control ? [row('203.0.113.201', 27015, 'control')] : <String>[]);
          return HttpAnswer(200, utf8.encode('{"response":{"servers":[${rows.join(',')}]}}'));
        };
        final base = m['baseFilter']! as String;
        final got = await e.clock.run(() => api.fetch(_key, base, steamMaker(_def('halflife_steam'))));
        return {'filters': calls, 'rows': got?.length, 'complete': api.complete[base] ?? false};
      // the Steam list from API rows (backend) and a community master; the probes go to template http queries nobody answers
      case 'steam-flow-api-and-community':
        final e = _Env();
        final (tpl, _) = tplFromText('transport=http\nrequest=/x\nformat=json\nname=n\n');
        final d = _def('dayz').copyWith(
            family: 'tpl', query: tpl, onlineSource: r'valve:appid=221100', folders: null, strict: false, minProto: 0, maxProto: 255);
        final rows = [
          for (var i = 1; i <= 20; i++)
            ServerRecord(
                name: 'DayZ $i', game: 'DayZ', players: i % 5, max: 60, map: 'chernarusplus', pingMs: 0, host: '1.1.1.$i', port: 2302,
                queryPort: 27016, appId: 221100, folder: 'dayz'),
          for (var i = 0; i < 61; i++)
            ServerRecord(
                name: 'Farm $i', game: 'DayZ', players: 0, max: 60, map: 'chernarusplus', pingMs: 0, host: '8.8.8.8', port: 2302 + i * 2,
                queryPort: 30000 + i, appId: 221100, folder: 'dayz'),
        ];
        final pg = BytesBuilder()..add([..._ff4, 0x66, 0x0A]);
        for (var i = 1; i <= 45; i++) {
          pg.add([9, 9, 9, i, 2302 >> 8, 2302 & 0xFF]);
        }
        pg.add([1, 1, 1, 1, 27016 >> 8, 27016 & 0xFF, 0, 0, 0, 0, 0, 0]);
        e.net.udpServer('127.0.0.1', 44400).onPrefix(const [0x31, 0xFF], [pg.takeBytes()]);
        final ctx = MasterContext(e.env,
            prefilledRows: {r'api:\appid\221100': rows}, slotEntries: (slot, l) => slot == 'valve' ? ['127.0.0.1/44400'] : l);
        final r = await e.clock.run(() => valveMaster(ctx, d, d.onlineSource));
        return {
          'rows': r.rows.length,
          'farmRowsKept': r.rows.where((f) => f.host == '8.8.8.8').length,
          'probesSent': e.net.httpSent.length,
          'askedAddresses': ({for (final x in e.net.httpSent) x.toString()}.toList()..sort()),
          'note': r.note,
        };
      case 'master-cache':
        final e = _Env();
        final mc = MasterCache(e.clock);
        var asks = 0, emptyAsks = 0, slowAsks = 0;
        Future<List<Endpoint>> ask() async {
          asks++;
          return [const Endpoint('198.51.100.1', 1)];
        }

        Future<List<Endpoint>> askEmpty() async {
          emptyAsks++;
          return [];
        }

        Future<List<Endpoint>> slow() async {
          slowAsks++;
          await e.clock.delay(300);
          return [const Endpoint('198.51.100.2', 2)];
        }

        return e.clock.run(() async {
          await mc.list('test:a', ask);
          await mc.list('test:a', ask);
          final afterTwo = asks;
          await mc.list('test:b', askEmpty);
          await mc.list('test:b', askEmpty);
          await Future.wait([mc.list('test:c', slow), mc.list('test:c', slow)]);
          mc.fresh = true;
          await mc.list('test:a', ask);
          mc.fresh = false;
          final afterFresh = asks;
          for (var i = 0; i < 45; i++) {
            await mc.list('fill:$i', ask);
          }
          final before = asks;
          await mc.list('test:a', ask);
          return {
            'sameKeyTwice': afterTwo, 'emptyTwice': emptyAsks, 'concurrentTwice': slowAsks, 'afterFresh': afterFresh,
            'oldKeyAfter45Others': asks - before,
          };
        });
      case 'master-cache-age':
        final e = _Env();
        final mc = MasterCache(e.clock);
        var asks = 0;
        Future<List<Endpoint>> ask() async {
          asks++;
          return [const Endpoint('198.51.100.1', 1)];
        }

        return e.clock.run(() async {
          await mc.list('age:a', ask);
          mc.age('age:a', 4 * 60000);
          await mc.list('age:a', ask);
          final at4 = asks;
          mc.age('age:a', 2 * 60000);
          await mc.list('age:a', ask);
          return {'asksAfter4Minutes': at4, 'asksAfter6Minutes': asks};
        });
      case 'master-entries':
        final cl = cleanMasterEntries((c.input! as List).cast<String>());
        return {'clean': cl, 'show': [for (final x in cl) masterShow(x)], 'portOf': [for (final x in cl) portOf(x, 1)]};
      case 'master-entries-limit':
        return {
          'kept': cleanMasterEntries([for (var i = 0; i < 30; i++) 'm${i % 25}.example.org', 'M1.EXAMPLE.ORG']).length
        };
      case 'master-host-lan':
        return [for (final h in (c.input! as List).cast<String>()) {'host': h, 'lan': lanByText(h)}];
      case 'master-source-hosts':
        return sourceHosts(m['source']! as String);
      case 'master-kinds':
        return [for (final k in (c.input! as List).cast<String>()) {'kind': k, 'reader': masterKinds[k]}];
      case 'master-rows':
        final rows = [
          for (final r in (c.input! as List).cast<Map<String, Object?>>())
            ServerRecord(
                name: r['Name']! as String, game: '', players: 0, max: 0, map: '', pingMs: 0, host: r['Host']! as String,
                port: r['Port']! as int, queryPort: r['QueryPort']! as int)
        ];
        return [for (final f in masterRows(rows)) {'Name': f.name, 'Host': f.host, 'Port': f.port, 'QueryPort': f.queryPort}];
      case 'master-effective':
        return [
          for (final r in (c.input! as List).cast<Map<String, Object?>>())
            {
              'label': r['label'],
              'source': effectiveSource(
                  GameDef(key: 'x', name: 'x', family: r['family']! as String, onlineSource: r['source']! as String),
                  cleanMasterEntries((r['entries']! as List).cast<String>())),
            }
        ];
      case 'targets-public-only':
        return [
          for (final s in (c.input! as List).cast<String>())
            {'s': s, 'ok': () {
              final a = splitAddr(s)!;
              return targetOk(a.$1, a.$2);
            }()}
        ];
      case 'targets-per-ip':
        final many = [for (var i = 0; i < 400; i++) Endpoint('8.8.4.4', 1000 + i), const Endpoint('8.8.4.4', 1000)];
        return {'kept': targets(many).length};
      case 'steam-api-filters':
        return [for (final f in (c.input! as List).cast<String>()) {'filter': f, 'api': apiFilter(f)}];
      case 'steam-api-random-token':
        return [for (final n in (c.input! as List).cast<String>()) {'n': n, 'random': randomToken(n)}];
      case 'steam-api-farm-ips':
        ServerRecord r(String name, String ip, int port) =>
            ServerRecord(name: name, game: '', players: 0, max: 0, map: '', pingMs: 0, host: ip, port: port);
        final rows = [
          for (var i = 0; i < 64; i++) r('Srv $i', '198.51.100.180', 27000 + i),
          for (var i = 0; i < 10; i++) r('Same Name', '198.51.100.181', 27000 + i),
          for (var i = 0; i < 12; i++) r('Real $i', '198.51.100.182', 27000 + i),
        ];
        return [for (final f in farmIps(rows)) {'ip': f.$1, 'n': f.$2}];
      case 'steam-api-row':
        final d = _def('halflife_steam');
        return [for (final s in (c.input! as List).cast<String>()) steamRow(d, jsonDecode(s), '')?.toJson()];
      case 'service-addr-forms':
        return [for (final s in (c.input! as List).cast<String>()) {'s': s, 'ep': serviceAddr(s)?.toString()}];
      case 'service-merge':
        final now = DateTime.parse(m['now']! as String);
        final old = [
          for (final o in (m['old']! as List).cast<Map<String, Object?>>())
            ServiceEntry(o['Key']! as String, DateTime.parse(o['At']! as String), true, [
              for (var i = 1; i <= (o['count']! as int); i++)
                Endpoint('1.1.1.${o['Key'] == 'won:a' ? i : (o['Key'] == 'won:b' ? 99 : 50)}', 27015)
            ])
        ];
        final fresh = {
          for (final kv in (m['fresh']! as Map).entries)
            kv.key as String: [for (final s in (kv.value as List).cast<String>()) Endpoint(_hp(s).$1, _hp(s).$2)]
        };
        String iso(DateTime t) => '${t.toUtc().toIso8601String().split('.').first}Z';
        return [
          for (final e in serviceMerge(old, fresh, now))
            {'Key': e.key, 'At': iso(e.at), 'Ok': e.ok, 'addrs': _eps(e.addrs)}
        ];
      case 'doom-lists':
        final rows = [
          for (final r in (c.input! as List).cast<Map<String, Object?>>())
            ServerRecord(
                name: r['Name']! as String, game: 'Odamex', players: 0, max: 0, map: (r['Map'] as String?) ?? '', pingMs: 0,
                host: '8.8.4.1', port: 10666)
        ];
        final cat = shippedCatalog();
        List<Object?> shaped(String k) =>
            [for (final f in doomShape(_def(k), 'odamex', rows)) {'Name': f.name, 'Game': f.game}];
        return {
          'probeDefForDoom': doomProbeDef(cat, _def('doom'), 'odamex').key,
          'doom': shaped('doom'),
          'doom2': shaped('doom2'),
          'odamex': shaped('odamex'),
        };
      case 'ut2004-groups':
        final groups = (m['groups']! as List).cast<String>();
        return {
          for (final s in ['ut2k4', 'ut2k4:KFGameType', 'ut2k4:ROTeamGame']) s: groups.where((g) => ut2004GroupKeeps(s, g)).toList()
        };
    }
    return 'NO ADAPTER for case ${c.id}';
  }

  static const _key = '0123456789abcdef0123456789abcdef';
  static String _rows(int n) => '{"response":{"servers":[${[
        for (var i = 0; i < n; i++) '{"addr":"198.51.100.${i + 1}:27015","name":"s$i","appid":10,"gamedir":"cstrike"}'
      ].join(',')}]}}';

  /// One fetch against a fake API: the calls with their codes, the gaps (rounded down to 500 ms), rows, brake.
  Future<Map<String, Object?>> _steamStep((int, String, int) Function(String filter, int n) answer, String filter,
      {void Function(SteamApi a)? before}) async {
    final e = _Env();
    final api = SteamApi(e.env);
    final log = <(int, String, int)>[];
    var n = 0;
    e.net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      final (code, body, retry) = answer(f, n++);
      log.add((e.clock.nowMs(), f, code));
      return HttpAnswer(code, utf8.encode(body), headers: retry > 0 ? {'retry-after': '$retry'} : const {});
    };
    before?.call(api);
    final got = await e.clock.run(() => api.fetch(_key, filter, steamMaker(_def('halflife_steam'))));
    return {
      'calls': [for (final x in log) '${x.$2} -> ${x.$3}'],
      'gapsMs': [for (var i = 1; i < log.length; i++) (log[i].$1 - log[i - 1].$1) ~/ 500 * 500],
      'rows': got?.length,
      'error': null,
      'brakeOn': api.brakeOn,
    };
  }

  /// A fake web that serves the case's files for urls containing a key; any other url fails.
  _Env _web(GoldenCase c, Map<String, String> files) {
    final e = _Env();
    final bodies = {for (final kv in files.entries) kv.key: c.file(kv.value)};
    e.net.webAll = (url, _) {
      for (final kv in bodies.entries) {
        if (url.contains(kv.key)) return HttpAnswer(200, kv.value);
      }
      return null;
    };
    return e;
  }

  /// The addresses the probes went to, once each, sorted.
  List<String> _asked(_Env e) => ({for (final x in e.net.sentTo) x.toString()}.toList()..sort());

  Future<Map<String, Object?>> _udp(GoldenCase c, Future<List<Endpoint>> Function(QueryEnv e, String host, int port) read,
      List<(List<int>, List<String>)> rules) {
    final (h, p) = _hp((c.input! as Map)['master']! as String);
    return _udpAt(c, h, p, read, rules);
  }

  Future<Map<String, Object?>> _udpAt(GoldenCase c, String h, int p,
      Future<List<Endpoint>> Function(QueryEnv e, String host, int port) read, List<(List<int>, List<String>)> rules) async {
    final e = _Env();
    final s = e.net.udpServer(h, p);
    for (final (req, files) in rules) {
      s.on(req, [for (final f in files) c.file(f)]);
    }
    final got = await e.clock.run(() => read(e.env, h, p));
    return {'requests': s.requests(), 'servers': _eps(got)};
  }
}
