/// Unit tests for SteamApi pagination order, duplicate base-page avoidance, control caching, and budget persistence hooks.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const String _key = '0123456789abcdef0123456789abcdef';

class _SimServer {
  const _SimServer(this.addr, this.name, {required this.hasPlayers, required this.linux, required this.secure});
  final String addr;
  final String name;
  final bool hasPlayers;
  final bool linux;
  final bool secure;

  Map<String, Object?> toJson() => {
        'addr': addr,
        'gameport': int.parse(addr.split(':')[1]),
        'name': name,
        'appid': 251570,
        'gamedir': '7dtd',
        'map': 'Navezgane',
        'players': hasPlayers ? 4 : 0,
        'max_players': 16,
      };
}

bool _matchesFilter(_SimServer s, String filter) {
  if (filter.contains(r'\nor\1\empty\1')) {
    if (s.hasPlayers) return false;
  } else if (filter.contains(r'\empty\1')) {
    if (!s.hasPlayers) return false;
  }
  if (filter.contains(r'\nor\1\linux\1')) {
    if (s.linux) return false;
  } else if (filter.contains(r'\linux\1')) {
    if (!s.linux) return false;
  }
  if (filter.contains(r'\nor\1\secure\1')) {
    if (s.secure) return false;
  } else if (filter.contains(r'\secure\1')) {
    if (!s.secure) return false;
  }
  final nameMatch = RegExp(r'\\name_match\\([a-z0-9]+)\*').firstMatch(filter);
  if (nameMatch != null) {
    final prefix = nameMatch.group(1)!;
    if (filter.contains(r'\nor\36')) {
      return !RegExp(r'^[a-z0-9]').hasMatch(s.name.toLowerCase());
    }
    return s.name.toLowerCase().startsWith(prefix);
  }
  return true;
}

HttpAnswer _jsonAnswer(List<Map<String, Object?>> rows) =>
    HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode({'response': {'servers': rows}}))));

void main() {
  final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  final game = cat.byKey('counterstrike2')!;

  test('splits 15k server list in 3 calls via binary bools without re-fetching base page', () async {
    final servers = <_SimServer>[
      for (var i = 0; i < 6000; i++)
        _SimServer('8.${1 + i ~/ 60000}.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Pop $i',
            hasPlayers: true, linux: i.isEven, secure: true),
      for (var i = 0; i < 9000; i++)
        _SimServer('9.${1 + i ~/ 60000}.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Empty $i',
            hasPlayers: false, linux: i.isEven, secure: true),
    ];

    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final filters = <String>[];
    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      final matched = [for (final s in servers) if (_matchesFilter(s, f)) s.toJson()];
      return _jsonAnswer(matched.take(10000).toList());
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env);
    final got = await clock.run(() => api.fetch(_key, r'\appid\251570', steamMaker(game)), limitMs: 3600000);

    expect(got, isNotNull);
    expect(got!.length, 15000);
    expect(api.complete[r'\appid\251570'], isTrue);
    expect(filters.length, 3, reason: 'base page once + empty/1 + nor empty/1');
    expect(filters.where((f) => f == r'\appid\251570').length, 1, reason: 'base filter must never be requested 3x');
    expect(filters.any((f) => f.contains(r'\name_match\')), isFalse);
  });

  test('splits 25k server list in 5 calls via empty then linux before name_match', () async {
    final servers = <_SimServer>[
      for (var i = 0; i < 7000; i++)
        _SimServer('11.1.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Pop $i',
            hasPlayers: true, linux: true, secure: true),
      for (var i = 0; i < 9000; i++)
        _SimServer('12.1.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Lin $i',
            hasPlayers: false, linux: true, secure: true),
      for (var i = 0; i < 9000; i++)
        _SimServer('13.1.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Win $i',
            hasPlayers: false, linux: false, secure: true),
    ];

    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final filters = <String>[];
    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      final matched = [for (final s in servers) if (_matchesFilter(s, f)) s.toJson()];
      return _jsonAnswer(matched.take(10000).toList());
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env);
    final got = await clock.run(() => api.fetch(_key, r'\appid\251570', steamMaker(game)), limitMs: 3600000);

    expect(got, isNotNull);
    expect(got!.length, 25000);
    expect(api.complete[r'\appid\251570'], isTrue);
    expect(filters.length, 5);
    expect(filters.any((f) => f.contains(r'\name_match\')), isFalse);
  });

  test('caches successful steamControl check for 60 seconds and re-checks after expiry', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var controlCalls = 0;
    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      if (f == steamControl) {
        controlCalls++;
        return _jsonAnswer([
          {'addr': '8.8.4.1:27015', 'gameport': 27015, 'name': 'Ctrl', 'appid': 730, 'gamedir': 'csgo', 'map': 'de_dust2', 'players': 1, 'max_players': 10},
        ]);
      }
      return _jsonAnswer(const []);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env);

    // First empty fetch fires control check.
    await clock.run(() => api.fetch(_key, r'\appid\99991', steamMaker(game)));
    expect(controlCalls, 1);

    // Subsequent empty fetches within 60 s reuse cached control result.
    await clock.run(() => api.fetch(_key, r'\appid\99992', steamMaker(game)));
    await clock.run(() => api.fetch(_key, r'\appid\99993', steamMaker(game)));
    expect(controlCalls, 1);

    // After 61 seconds, control check runs again.
    await clock.run(() async {
      await clock.delay(61000);
      await api.fetch(_key, r'\appid\99994', steamMaker(game));
    });
    expect(controlCalls, 2);
  });

  test('exposes budgetDayKey, restoreDailyBudget, and brakeUntilMs hooks', () async {
    var wall = DateTime.utc(2026, 12, 22, 18, 30);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.webAll = (_, __) => _jsonAnswer(const []);

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall)..dailyBudget = 100;

    expect(api.budgetDayKey, '2026-12-22');
    expect(api.brakeUntilMs, 0);

    // Mismatched day or negative count is ignored.
    api.restoreDailyBudget('2026-12-21', 75);
    expect(api.callsToday, 0);
    api.restoreDailyBudget('2026-12-22', -5);
    expect(api.callsToday, 0);

    // Matching UTC day restores counter and enforces dailyBudget.
    api.restoreDailyBudget('2026-12-22', 99);
    expect(api.callsToday, 99);
    api.restoreDailyBudget('2026-12-22', 10);
    expect(api.callsToday, 99, reason: 'does not lower an already higher counter');

    // Rollover to next UTC day resets counter cleanly.
    wall = DateTime.utc(2026, 12, 23, 0, 1);
    expect(api.budgetDayKey, '2026-12-23');
    expect(api.callsToday, 0);

    // Trigger emergency brake and verify brakeUntilMs reports active deadline and returns 0 once lifted.
    api.throttledInARow = steamBrakeAfter - 1;
    await clock.run(() => api.fetch(_key, r'\appid\99999', steamMaker(game)));
    expect(api.brakeOn, isTrue);
    expect(api.brakeUntilMs, greaterThan(clock.nowMs()));
    expect(api.brakeUntilMs, api.brakeUntil);

    await clock.run(() => clock.delay(steamBrakeMs + 1000), limitMs: steamBrakeMs + 60000);
    expect(api.brakeOn, isFalse);
    expect(api.brakeUntilMs, 0);
  });

  test('pads single-IP exclusion to nor/2 with sentinel IP and deduplicates inputs', () async {
    final wall = DateTime.utc(2026, 12, 22, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final filters = <String>[];
    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      return _jsonAnswer([
        _SimServer('203.0.113.10:27015', 'Real 1', hasPlayers: true, linux: true, secure: true).toJson(),
      ]);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall)
      ..loadFarms = (f) {
        if (f == r'\appid\1001') return '${wall.toIso8601String()}\n198.51.100.10\n198.51.100.10';
        if (f == r'\appid\1002') return '${wall.toIso8601String()}\n0.0.0.1';
        return null;
      };

    final r1 = await clock.run(() => api.fetch(_key, r'\appid\1001', steamMaker(game)));
    expect(r1, hasLength(1));
    expect(filters.first, r'\appid\1001\nor\2\gameaddr\198.51.100.10\gameaddr\0.0.0.1');
    expect(filters.any((f) => f.contains(r'\nor\1\gameaddr\')), isFalse);

    filters.clear();
    final r2 = await clock.run(() => api.fetch(_key, r'\appid\1002', steamMaker(game)));
    expect(r2, hasLength(1));
    expect(filters.first, r'\appid\1002\nor\2\gameaddr\0.0.0.1\gameaddr\0.0.0.2');
    expect(filters.any((f) => f.contains(r'\nor\1\gameaddr\')), isFalse);
  });

  test('does not persist farm seeds for uncapped games, but persists them for capped games', () async {
    final wall = DateTime.utc(2026, 12, 22, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final saved = <String, String>{};
    final filters = <String>[];

    // 80 servers on one hosting IP would trigger farmIps(), but total < steamCap.
    final smallRows = [
      for (var i = 0; i < 80; i++)
        _SimServer('198.51.100.55:${27000 + i}', 'Host Cluster', hasPlayers: false, linux: true, secure: true).toJson(),
    ];
    // Capped game: 9950 rows on a single farm IP followed by 25 real servers once excluded.
    final farmRows = [
      for (var i = 0; i < 9950; i++)
        _SimServer('198.51.100.90:${20000 + i}', 'Farm ${i % 5}', hasPlayers: false, linux: true, secure: true).toJson(),
    ];
    final realRows = [
      for (var i = 0; i < 25; i++)
        _SimServer('203.0.113.${i + 1}:27015', 'Real $i', hasPlayers: true, linux: true, secure: true).toJson(),
    ];

    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      if (f == r'\appid\2001') return _jsonAnswer(smallRows);
      if (f == r'\appid\2002') return _jsonAnswer(farmRows);
      if (f == r'\appid\2002\nor\2\gameaddr\198.51.100.90\gameaddr\0.0.0.1') return _jsonAnswer(realRows);
      return _jsonAnswer(const []);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall);
    api.loadFarms = (f) => saved[f];
    api.saveFarms = (f, t) => saved[f] = t;

    final small = await clock.run(() => api.fetch(_key, r'\appid\2001', steamMaker(game)));
    expect(small, hasLength(80));
    expect(api.complete[r'\appid\2001'], isTrue);
    expect(saved.containsKey(r'\appid\2001'), isFalse);

    // Repeat fetch for uncapped game stays bare without \nor\.
    final small2 = await clock.run(() => api.fetch(_key, r'\appid\2001', steamMaker(game)));
    expect(small2, hasLength(80));
    expect(filters.where((f) => f.startsWith(r'\appid\2001')).every((f) => f == r'\appid\2001'), isTrue);

    // Capped game excludes the 1 farm IP using \nor\2 + sentinel and persists the seed.
    final capped = await clock.run(() => api.fetch(_key, r'\appid\2002', steamMaker(game)), limitMs: 3600000);
    expect(capped, hasLength(9975));
    expect(api.complete[r'\appid\2002'], isTrue);
    expect(filters.contains(r'\appid\2002\nor\2\gameaddr\198.51.100.90\gameaddr\0.0.0.1'), isTrue);
    expect(filters.any((f) => f.contains(r'\nor\1\gameaddr\')), isFalse);
    expect(saved[r'\appid\2002'], isNotNull);
    expect(saved[r'\appid\2002']!.split('\n').skip(1).toList(), ['198.51.100.90']);
  });

  test('clears stale farm seed and retries bare filter when seeded round 0 returns 0 rows', () async {
    final wall = DateTime.utc(2026, 12, 22, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final saved = <String, String>{
      r'\appid\3001': '${wall.toIso8601String()}\n198.51.100.77\n198.51.100.78',
    };
    final filters = <String>[];
    final realRows = [
      for (var i = 0; i < 15; i++)
        _SimServer('203.0.113.${i + 1}:27015', 'Recovered $i', hasPlayers: true, linux: true, secure: true).toJson(),
    ];

    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      if (f == steamControl) {
        return _jsonAnswer([
          {'addr': '8.8.4.1:27015', 'gameport': 27015, 'name': 'Ctrl', 'appid': 730, 'gamedir': 'csgo', 'map': 'de_dust2', 'players': 1, 'max_players': 10},
        ]);
      }
      if (f == r'\appid\3001') return _jsonAnswer(realRows);
      // Seeded filter returns 0 rows.
      return _jsonAnswer(const []);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall);
    api.loadFarms = (f) => saved[f];
    api.saveFarms = (f, t) => saved[f] = t;

    final got = await clock.run(() => api.fetch(_key, r'\appid\3001', steamMaker(game)));
    expect(got, hasLength(15));
    expect(api.complete[r'\appid\3001'], isTrue);
    expect(filters[0], r'\appid\3001\nor\2\gameaddr\198.51.100.77\gameaddr\198.51.100.78');
    expect(filters.contains(r'\appid\3001'), isTrue);
    expect(saved[r'\appid\3001'], '');

    // Subsequent fetch uses bare filter directly without retrying the cleared seed.
    filters.clear();
    final got2 = await clock.run(() => api.fetch(_key, r'\appid\3001', steamMaker(game)));
    expect(got2, hasLength(15));
    expect(filters, [r'\appid\3001']);
  });

  test('persistent HTTP 429 and 503 activate emergency brake and respect Retry-After', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var calls = 0;
    net.webAll = (_, _) {
      calls++;
      return HttpAnswer(429, Uint8List(0));
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env);

    // 5 consecutive 429 responses without Retry-After trip the 30-minute emergency brake.
    final res = await clock.run(() => api.fetch(_key, r'\appid\10', steamMaker(game)), limitMs: 3600000);
    expect(res, isNull);
    expect(api.brakeOn, isTrue);
    expect(api.lastStop, contains('429'));
    expect(api.brakeUntil - clock.nowMs(), steamBrakeMs);
    expect(calls, 5);

    // Subsequent fetch during brake makes 0 HTTP calls.
    final during = await clock.run(() => api.fetch(_key, r'\appid\70', steamMaker(game)));
    expect(during, isNull);
    expect(calls, 5);

    // HTTP 503 with numeric Retry-After respects clamped Retry-After on brake.
    final clock2 = FakeClock();
    final net2 = FakeNetwork(clock2);
    net2.webAll = (_, _) => HttpAnswer(503, Uint8List(0), headers: const {'retry-after': '600'});
    final api2 = SteamApi(QueryEnv(catalog: cat, net: net2, clock: clock2));
    final res2 = await clock2.run(() => api2.fetch(_key, r'\appid\10', steamMaker(game)), limitMs: 3600000);
    expect(res2, isNull);
    expect(api2.brakeOn, isTrue);
    expect(api2.lastStop, contains('503'));
    expect(api2.brakeUntil - clock2.nowMs(), 600 * 1000);
  });

  test('merges priorityExcluded and disk farm seeds into one bounded nor clause, halves on HTTP 414, and honors stopping', () async {
    final wall = DateTime.utc(2026, 12, 23, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final seenUrls = <String>[];
    final seenFilters = <String>[];
    final saved = <String, String>{};

    // 220 seed IPs on disk + 60 priorityExcluded IPs would previously produce 280 IPs across two \nor\ clauses (> 8 KB -> 414).
    final seedIps = [for (var i = 1; i <= 220; i++) '198.51.${i ~/ 250}.${(i % 250) + 1}'];
    final priorityIps = [for (var i = 1; i <= 60; i++) '203.0.113.$i'];
    saved[r'\appid\221100'] = '${wall.toIso8601String()}\n${seedIps.join('\n')}';

    // Simulate a strict 3500-byte Valve URI cutoff so the first merged query hits HTTP 414 and must halve immediately.
    var saw414 = false;
    net.webAll = (url, _) {
      seenUrls.add(url);
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      seenFilters.add(f);
      if (url.length > 3500) {
        saw414 = true;
        return HttpAnswer(414, Uint8List(0));
      }
      return _jsonAnswer([
        _SimServer('91.1.2.3:27015', 'Legit DayZ', hasPlayers: true, linux: true, secure: true).toJson(),
      ]);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall);
    api.loadFarms = (f) => saved[f];
    api.saveFarms = (f, t) => saved[f] = t;

    final rows = await clock.run(
      () => api.fetch(_key, r'\appid\221100', steamMaker(game), priorityExcluded: priorityIps),
      limitMs: 3600000,
    );
    expect(rows, hasLength(1));
    expect(api.complete[r'\appid\221100'], isTrue);
    expect(saw414, isTrue);
    // Every request must contain at most ONE \nor\ clause and stay <= steamMaxFilterUrlBytes.
    for (final f in seenFilters) {
      expect(RegExp(r'\\nor\\').allMatches(f).length, lessThanOrEqualTo(1));
    }
    for (final u in seenUrls) {
      expect(u.length, lessThanOrEqualTo(steamMaxFilterUrlBytes));
    }
    // Halving succeeded in 2 calls (1 x 414 + 1 x 200), NOT 5 retry attempts with 15s backoff.
    expect(seenUrls.length, 2);
    expect(api.lastExcludedCount, greaterThan(0));
    expect(api.lastExcludedCount, lessThanOrEqualTo(100));

    // Stopping callback aborts before making any HTTP call.
    seenUrls.clear();
    final stopped = await clock.run(
      () => api.fetch(_key, r'\appid\221100', steamMaker(game), stopping: () => true),
    );
    expect(stopped, isNull);
    expect(api.lastStop, 'stopping');
    expect(seenUrls, isEmpty);
  });
}
