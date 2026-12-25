// 03 rules 61a, 64a (J-45): master servers the user entered are what the scans ask, and an address
// somebody typed never leaves the packet budget of a server. Fakes only, nothing on the wire.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show dpm, q3;
import 'golden/catalog_adapter.dart' show shippedData;

/// The shipped catalog with a user file.
Catalog withUser(String userText) => Catalog.build(MapCatalogFiles(shippedData(), {'games_user.yml': userText}));

class Rig {
  Rig(this.catalog) {
    wire = CountingNetwork(fake, clock);
    env = QueryEnv(catalog: catalog, net: wire, clock: clock);
  }
  final Catalog catalog;
  final FakeClock clock = FakeClock();
  late final FakeNetwork fake = FakeNetwork(clock);
  late final CountingNetwork wire;
  late final QueryEnv env;
}

/// Sends to [ip]:[port] that the program's gate held back out of [n] asked at once.
Future<int> heldBack(Rig r, String ip, int port, int n) async {
  final before = r.env.wire.waits;
  await r.clock.run(() async {
    for (var i = 0; i < n; i++) {
      await r.env.wire.take(ip, port);
    }
  });
  return r.env.wire.waits - before;
}

void main() {
  const own = '198.51.100.7';
  final servers = [for (var i = 0; i < 4; i++) Endpoint('9.9.${i + 10}.1', 27960)];

  test('03 rule 61a: a scan asks the user\'s master servers of the slot, not the built-in ones', () async {
    final r = Rig(withUser('masters:\n  dpmaster:\n    - own.example.org:27950\n    - not a host !!\n'));
    expect(r.catalog.problems, isEmpty);
    r.fake.names['own.example.org'] = own;
    dpm(r.fake, own, servers);
    for (final e in servers) {
      q3(r.fake, e.host, e.port);
    }
    final d = r.catalog.byKey('quake3')!;
    expect(d.onlineSource, 'dpmaster', reason: 'the shared Quake 3 list');
    final res = await r.clock.run(() => InternetLists(r.env).list(d));
    expect(res.rows.length, 4);
    expect(r.fake.lookups.toSet(), {'own.example.org'}, reason: 'no built-in master is asked, the broken entry goes nowhere');
    expect([for (final s in res.sources) s.name], ['own.example.org']);
    // each protocol once at the master, 5 s apart (rule 66): the master gate holds for the user's master too
    final asks = [for (final p in r.wire.sent) if (p.to.host == own) p.at];
    expect(asks.length, dpmasterProtocols.length);
    for (var i = 1; i < asks.length; i++) {
      expect(asks[i] - asks[i - 1], greaterThanOrEqualTo(5000));
    }
  });

  test('03 rule 61a: without user entries the built-in list is asked; an empty or broken slot changes nothing', () async {
    for (final user in ['', 'masters:\n  dpmaster:\n    - "!!"\n', 'masters:\n  won2:\n    - own.example.org\n']) {
      final r = Rig(withUser(user));
      final d = r.catalog.byKey('quake3')!;
      await r.clock.run(() => InternetLists(r.env).list(d));
      expect(r.fake.lookups.toSet(), {for (final m in r.catalog.masterLists['dpmaster']!) m.split('/').first}, reason: user);
    }
  });

  test('03 rule 61a: an own list of one game (dp) and a kind with its own masters (qwm) take the user\'s entries', () async {
    final dp = shippedCatalogGame((g) => g.onlineSource.startsWith('dp:'));
    final r = Rig(withUser('masters:\n  game:${dp.key}:\n    - own.example.org:27950/68\n    - noproto.example.org:27950\n  qwm:\n    - qw.example.org:27000\n'));
    await r.clock.run(() => InternetLists(r.env).list(r.catalog.byKey(dp.key)!));
    expect(r.fake.lookups.toSet(), {'own.example.org'}, reason: 'a dp entry needs its protocol (rule 63)');
    r.fake.lookups.clear();
    await r.clock.run(() => InternetLists(r.env).list(r.catalog.byKey('quakeworld')!));
    expect(r.fake.lookups.toSet(), {'qw.example.org'});
  });

  test('03 rule 61a: the address of a user master keeps the packet budget of a server; a built-in master is let through', () async {
    final r = Rig(withUser('masters:\n  dpmaster:\n    - own.example.org:27960\n'));
    r.fake.names['own.example.org'] = own;
    final d = r.catalog.byKey('quake3')!;
    await r.clock.run(() => InternetLists(r.env).list(d));
    expect(await heldBack(r, own, 27960, 40), greaterThan(0), reason: 'an address somebody typed is never outside the budget (rule 88)');
    // the same scan with the built-in list: its masters are let through
    final r2 = Rig(withUser(''));
    final first = r2.catalog.masterLists['dpmaster']!.first.split('/').first;
    r2.fake.names[first] = '198.51.100.9';
    await r2.clock.run(() => InternetLists(r2.env).list(r2.catalog.byKey('quake3')!));
    expect(await heldBack(r2, '198.51.100.9', 27950, 40), 0);
  });

  test('03 rule 63a (M-01): a game without a built-in source is scanned from its own slot, never from the shared slot of its kind', () async {
    // Elite Force II (q3) and Prey (d3) ship without a master; the user knows a community one for each
    final r = Rig(withUser('masters:\n'
        '  game:eliteforce2:\n    - own.example.org:27950/24\n    - noproto.example.org:27950\n'
        '  game:prey:\n    - prey.example.org\n'
        '  d3m:\n    - shared.example.org:27650\n'));
    expect(r.catalog.problems, isEmpty);
    final ef2 = r.catalog.byKey('eliteforce2')!, prey = r.catalog.byKey('prey')!;
    expect((ef2.onlineSource, prey.onlineSource), ('', ''));
    expect(scanSource(r.catalog, ef2), 'dp:own.example.org/27950/24', reason: 'a dp entry needs its protocol (rule 63)');
    expect(scanSource(r.catalog, prey), 'd3m:prey.example.org/27650');
    expect((hasScanSource(r.catalog, ef2), hasScanSource(r.catalog, prey), hasInternetSource(ef2)), (true, true, false));
    r.fake.names['own.example.org'] = own;
    dpm(r.fake, own, servers);
    final res = await r.clock.run(() => InternetLists(r.env).list(ef2));
    expect(r.fake.lookups.toSet(), {'own.example.org'});
    expect([for (final s in res.sources) s.name], ['own.example.org']);
    final toMaster = [for (final p in r.wire.sent) if (p.to.host == own && p.to.port == 27950) p];
    expect(toMaster, hasLength(1), reason: 'one protocol, one question');
    expect(String.fromCharCodes(toMaster.single.bytes), contains('getservers 24'));
    expect({for (final p in r.wire.sent) if (p.to.port == 27960) p.to.host}, {for (final e in servers) e.host}, reason: 'the listed servers are asked');
    expect(await heldBack(r, own, 27950, 40), greaterThan(0), reason: 'a typed address stays under the budget of a server (rule 61a)');
    r.fake.lookups.clear();
    await r.clock.run(() => InternetLists(r.env).list(prey));
    expect(r.fake.lookups.toSet(), {'prey.example.org'}, reason: 'the own slot, not the user\'s shared d3m slot');
  });

  test('03 rule 63a: without a valid own entry or a game key there is no source; a GameSpy game needs its game key', () async {
    for (final user in ['', 'masters:\n  game:eliteforce2:\n    - noproto.example.org:27950\n', 'masters:\n  game:eliteforce2:\n    - "!!"\n', 'masters:\n  game:ut3:\n    - gs.example.org\n']) {
      final r = Rig(withUser(user));
      for (final key in ['eliteforce2', 'ut3', 'prey']) {
        final d = r.catalog.byKey(key)!;
        expect(scanSource(r.catalog, d), '', reason: '$key with: $user');
        expect(hasScanSource(r.catalog, d), isFalse);
      }
      final res = await r.clock.run(() => InternetLists(r.env).list(r.catalog.byKey('eliteforce2')!));
      expect(res.note, 'There is no online master server for this game yet (LAN only).');
      expect(r.wire.sent, isEmpty);
    }
    // a game key alone asks the built-in GameSpy masters with the user's name and key; with own entries, those
    final r = Rig(withUser('masters:\n  gamekey:ut3: ut3pc:AbCdEf\n'));
    final ut3 = r.catalog.byKey('ut3')!;
    expect(scanSource(r.catalog, ut3), 'gs1:ut3pc:AbCdEf');
    expect(userGameKey(withUser('masters:\n  gamekey:ut3: "ut3pc:Ab;gs1:x"\n'), 'ut3'), '', reason: 'a key that could add a source part is none');
    // a game with a built-in source keeps it whatever its own slot holds
    final q = Rig(withUser('masters:\n  game:quake3:\n    - own.example.org:27950/68\n'));
    expect(scanSource(q.catalog, q.catalog.byKey('quake3')!), 'dpmaster');
  });

  test('03 rule 64a: Check connection asks a typed address through the program\'s gate and marks no master there', () async {
    final r = Rig(withUser(''));
    r.fake.names['typed.example.org'] = own;
    dpm(r.fake, own, servers);
    final d = r.catalog.byKey('quake3')!;
    final slot = slotFor(r.catalog, d)!;
    final out0 = r.env.traffic.packetsOut;
    for (var i = 0; i < 14; i++) {
      final res = await r.clock.run(() => testMasterEntry(r.env, d, slot, 'typed.example.org'));
      expect(res.ok, isTrue, reason: res.note);
      expect(res.count, 4);
    }
    expect(r.env.traffic.packetsOut - out0, 14, reason: 'the test counts in the traffic of the program (one request per dpmaster check)');
    expect(r.env.wire.waits, greaterThan(0), reason: '14 packets at one address in a row: the budget of a server held (12, then one a second)');
    expect(await heldBack(r, own, 27950, 40), greaterThan(0), reason: 'the tested address is no master of the program');
  });
}

/// A shipped game whose source [take] accepts.
GameDef shippedCatalogGame(bool Function(GameDef g) take) => withUser('').games.firstWhere((g) => take(g) && !g.onlineSource.contains(';'));
