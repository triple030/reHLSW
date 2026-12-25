// 03 rules 7a, 9a, 11a, 54 and 05 L0: a Valve list of many filters (valve:goldsrc) on community masters. Fake network and clock only.
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, ff4;
import 'uncovered_paths_test.dart' as up;

/// The filters of valve:goldsrc (11: gearbox and the whole list).
final int _n = valveFilters('valve:goldsrc').length;

const Endpoint m1 = Endpoint('198.51.100.1', 27010), m2 = Endpoint('198.51.100.2', 27010);

List<int> _req(String filter) => [0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00$filter\x00')];

List<int> _page(List<Endpoint> eps) {
  final b = BytesBuilder()..add([...ff4, 0x66, 0x0A]);
  for (final e in eps) {
    b.add([...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF]);
  }
  b.add([0, 0, 0, 0, 0, 0]);
  return b.takeBytes();
}

/// The filter of a 0x31 request.
String _filterOf(Uint8List b) => latin1.decode(b.sublist(2)).split('\x00')[1];

/// Two community masters under three names (two names of one address); cstrike on both, valve on the second, every other
/// filter answered with the end mark only; every listed server answers as a Half-Life (Steam) server.
(Rig, MasterContext, GameDef, Set<Endpoint>) _world() {
  final r = Rig();
  r.fake.names['ms.example.org'] = m1.host;
  r.fake.names['master1.example.org'] = m1.host;
  r.fake.names['gs.example.org'] = m2.host;
  final a = [for (var i = 1; i <= 100; i++) Endpoint('9.9.1.$i', 27015)];
  final b = [for (var i = 51; i <= 150; i++) Endpoint('9.9.1.${i > 100 ? i - 100 : i}', i > 100 ? 27016 : 27015)];
  final v = [for (var i = 1; i <= 20; i++) Endpoint('9.9.3.$i', 27015)];
  final s1 = r.fake.udpServer(m1.host, m1.port), s2 = r.fake.udpServer(m2.host, m2.port);
  for (final fl in valveFilters('valve:goldsrc')) {
    s1.on(_req(fl), [_page(fl == r'\gamedir\cstrike' ? a : const [])]);
    s2.on(_req(fl), [_page(fl == r'\gamedir\cstrike' ? b : (fl == r'\gamedir\valve' ? v : const []))]);
  }
  final all = {...a, ...b, ...v};
  for (final e in all) {
    r.fake.udpServer(e.host, e.port).onPrefix([...ff4, 0x54], [up.a2sInfo('HL ${e.host}', 'crossfire', 1, 16)]);
  }
  final ctx = MasterContext(r.env,
      slotEntries: (slot, l) => slot == 'valve' ? ['ms.example.org/27010', 'master1.example.org/27010', 'gs.example.org/27010'] : l);
  return (r, ctx, r.game('Half-Life (Steam)'), all);
}

void main() {
  test('goldsrc: two names of one master asked once per filter, cstrike first, filters at once, the gate kept (03 7a, 9a, 66)', () async {
    final (r, ctx, d, _) = _world();
    await r.clock.run(() => valveMaster(ctx, d, d.onlineSource));
    for (final m in [m1, m2]) {
      final sent = r.wire.to(m);
      final filters = [for (final p in sent) _filterOf(p.bytes)];
      print('$m: ${[for (final p in sent) p.at]} ms; ${filters.first} first');
      expect(sent.length, _n, reason: 'one request per filter');
      expect(filters.toSet().length, _n);
      expect(filters.first, r'\gamedir\cstrike');
      for (var i = 1; i < sent.length; i++) {
        expect(sent[i].at - sent[i - 1].at, greaterThanOrEqualTo(5000));
      }
      expect(sent.last.at, lessThanOrEqualTo((_n - 1) * 5000 + 1000), reason: 'filters queue at the gate, not one filter after the other');
    }
  });

  test('goldsrc: rows stream while the masters still answer; no real server lost (05 L0, 03 11a)', () async {
    final (r, ctx, d, all) = _world();
    final listed = <int>[], found = <int>[];
    var lastProgress = (0, 0);
    final res = await r.clock.run(() => valveMaster(
        ctx,
        d,
        d.onlineSource,
        MasterRun(
          listed: (rows) => listed.addAll([for (final _ in rows) r.clock.nowMs()]),
          found: (_) => found.add(r.clock.nowMs()),
          progress: (a, n) => lastProgress = (a, n),
        )));
    final mastersEnd = [...r.wire.to(m1), ...r.wire.to(m2)].map((p) => p.at).reduce((a, b) => a > b ? a : b);
    print('first listed ${listed.first} ms, first answer ${found.first} ms, masters end $mastersEnd ms, end ${r.clock.nowMs()} ms');
    expect(listed.first, lessThan(1000));
    expect(found.first, lessThan(3000));
    expect(found.first, lessThan(mastersEnd));
    expect(listed.length, all.length, reason: 'every address listed once');
    expect({for (final f in res.rows) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port)}, all);
    expect(res.rows.length, all.length);
    expect(lastProgress, (all.length, all.length));
  });

  test('a second open within 5 minutes: every list from the cache, empty answers too; nothing sent to a master (03 rule 54)', () async {
    final (r, ctx, d, all) = _world();
    final cache = ctx.cache;
    await r.clock.run(() => valveMaster(ctx, d, d.onlineSource));
    final before = r.wire.to(m1).length + r.wire.to(m2).length;
    await r.clock.run(() => r.clock.delay(60000));
    final again = MasterContext(r.env, cache: cache, slotEntries: ctx.slotEntries);
    final t0 = r.clock.nowMs();
    final listed = <int>[];
    final res = await r.clock.run(() => valveMaster(again, d, d.onlineSource, MasterRun(listed: (rows) => listed.add(r.clock.nowMs() - t0))));
    expect(r.wire.to(m1).length + r.wire.to(m2).length, before);
    expect(listed.first, lessThan(100));
    expect(res.rows.length, all.length);
  });

  test('the shipped entries through the Internet list: one name switched off is not looked up, the other name is asked', () async {
    final (r, _, d, all) = _world();
    r.fake.names['ms.cs16.net'] = m1.host;
    r.fake.names['ms.gs4u.net'] = m2.host;
    final res = await r.clock.run(() => InternetLists(r.env).list(d, off: {'ms.cs16.net'}));
    expect(r.fake.lookups.where((h) => h == 'ms.cs16.net'), isEmpty);
    expect(r.wire.to(m1), isEmpty);
    expect(r.wire.to(m2).length, _n);
    expect(res.rows.length, lessThanOrEqualTo(all.length));
    expect(res.rows, isNotEmpty);
    expect({for (final s in res.sources) s.name: s.provider}, {
      'Steam': 'no answer',
      'ms.cs16.net': 'off',
      'ms.gs4u.net': 'direct',
    });
  });

  test('a silent master is not kept: asked again on the next open (03 rule 54)', () async {
    final (r, ctx, d, _) = _world();
    r.fake.names['gs.example.org'] = '198.51.100.3';
    await r.clock.run(() => valveMaster(ctx, d, d.onlineSource));
    final n = r.wire.to(const Endpoint('198.51.100.3', 27010)).length;
    expect(n, _n);
    await r.clock.run(() => r.clock.delay(60000));
    await r.clock.run(() => valveMaster(MasterContext(r.env, cache: ctx.cache, slotEntries: ctx.slotEntries), d, d.onlineSource));
    expect(r.wire.to(const Endpoint('198.51.100.3', 27010)).length, 2 * _n);
  });
}
