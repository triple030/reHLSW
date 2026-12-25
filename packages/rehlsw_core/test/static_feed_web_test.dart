// The static feed behind a browser: fetch() unpacks a gzip answer itself and still shows `content-encoding: gzip`.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const String _base = 'https://lists.example.org/v1';
const Map<String, String> _gzipHeader = {'content-encoding': 'gzip', 'etag': '"w1"'};

void main() {
  final now = DateTime.utc(2026, 12, 22, 15);
  final game = GameDef(key: 'counterstrike16', name: 'Counter-Strike', family: 'goldsrc');
  late FakeNetwork net;
  late FakeClock clock;
  late QueryEnv env;
  late List<Map<String, String>> asked;

  void answer(List<int> body, {Map<String, String> headers = _gzipHeader}) => net.webAll = (_, h) {
        asked.add(Map.of(h));
        return HttpAnswer(200, Uint8List.fromList(body), headers: headers);
      };

  setUp(() {
    clock = FakeClock();
    net = FakeNetwork(clock);
    env = QueryEnv(catalog: Catalog.build(MapCatalogFiles(const {})), net: net, clock: clock);
    asked = [];
  });

  String feedJson(int rows) => encodeStaticFeedJson(gameKey: game.key, updated: now, rows: [
        for (var i = 0; i < rows; i++)
          ServerRecord(name: 'Server $i', game: game.name, players: 1, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.${i + 1}', port: 27015),
      ]);

  String banTsv(int lines) => '$banListVersion\n'
      '${[for (var i = 0; i < lines; i++) '8.8.${i ~/ 250}.${i % 250 + 1}\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tev\n'].join()}';

  test('an unpacked feed under a gzip header is read, not unpacked again', () async {
    answer(utf8.encode(feedJson(3)));
    final feed = StaticFeed(env, wallNow: () => now);
    expect((await feed.fetch(_base, game))?.length, 3, reason: feed.lastStop);
  });

  test('in a browser an unpacked feed may pass the packed cap, up to the unpacked one', () async {
    final body = utf8.encode(feedJson(50));
    answer(body);
    final feed = StaticFeed(env, wallNow: () => now, maxCompressedBytes: 500, transportUnpacks: true);
    expect(body.length, greaterThan(500));
    expect((await feed.fetch(_base, game))?.length, 50, reason: feed.lastStop);

    final small = StaticFeed(env, wallNow: () => now, maxCompressedBytes: 500, maxDecompressedBytes: body.length - 1, transportUnpacks: true);
    expect(await small.fetch(_base, game), isNull);
  });

  test('a packed feed keeps the packed cap in a browser too', () async {
    final body = gzipJsonBytes(feedJson(50));
    answer(body);
    final feed = StaticFeed(env, wallNow: () => now, maxCompressedBytes: body.length - 1, transportUnpacks: true);
    expect(await feed.fetch(_base, game), isNull);
    expect(feed.lastStop, 'empty or oversized feed');
  });

  test('a desktop transport is never asked for more than the packed cap', () async {
    answer(utf8.encode(feedJson(50)));
    final feed = StaticFeed(env, wallNow: () => now, maxCompressedBytes: 500);
    expect(await feed.fetch(_base, game), isNull);
  });

  test('an unpacked ban list past the packed cap is read in a browser', () async {
    final tsv = banTsv(20000);
    expect(tsv.length, greaterThan(staticFeedBanListMaxCompressedBytes));
    answer(utf8.encode(tsv));
    final feed = StaticFeed(env, wallNow: () => now, transportUnpacks: true);
    final got = await feed.fetchBanList(_base);
    expect(got == tsv, isTrue, reason: '${feed.lastStop} (${got?.length} of ${tsv.length} characters)');

    answer(utf8.encode(banTsv(80000)));
    feed.clearCache();
    expect(await feed.fetchBanList(_base), isNull, reason: 'past the unpacked cap');
  });

  test('accept-encoding is asked for on desktop only', () async {
    answer(utf8.encode(feedJson(1)));
    await StaticFeed(env, wallNow: () => now).fetch(_base, game);
    await StaticFeed(env, wallNow: () => now, transportUnpacks: true).fetch(_base, game);
    answer(utf8.encode(banTsv(1)));
    await StaticFeed(env, wallNow: () => now).fetchBanList(_base);
    await StaticFeed(env, wallNow: () => now, transportUnpacks: true).fetchBanList(_base);
    expect([for (final h in asked) h['accept-encoding']], ['gzip', null, 'gzip', null]);
  });

  test('the feed test of the Sources window reads an unpacked index under a gzip header', () async {
    net.names['lists.example.org'] = '93.184.216.34';
    answer(utf8.encode(jsonEncode({'v': 1, 'updated': '2026-12-22T15:00:00Z', 'games': {'counterstrike16': {'count': 10}}})));
    final r = await testStaticFeed(env, _base);
    expect(r.ok, isTrue, reason: r.note);
  });

  group('no answer', () {
    var at = now;

    setUp(() => at = now);

    StaticFeed web() => StaticFeed(env, wallNow: () => at, transportUnpacks: true);

    test('for the ban list never stops the game lists in a browser', () async {
      net.webAll = (url, _) => url.contains('banlist') ? null : HttpAnswer(200, Uint8List.fromList(utf8.encode(feedJson(2))));
      final feed = web();
      expect(await feed.fetchBanList(_base), isNull);
      expect((await feed.fetch(_base, game))?.length, 2, reason: feed.lastStop);

      final desktop = StaticFeed(env, wallNow: () => at, transportUnpacks: false);
      expect(await desktop.fetchBanList(_base), isNull);
      expect(await desktop.fetch(_base, game), isNull, reason: 'the desktop keeps its host backoff');
    });

    test('for a game list rests the host 10 s in a browser, 5 min on the desktop', () async {
      net.webAll = (_, _) => null;
      final feed = web(), desktop = StaticFeed(env, wallNow: () => at, transportUnpacks: false);
      expect(await feed.fetch(_base, game), isNull);
      expect(await desktop.fetch(_base, game), isNull);
      answer(utf8.encode(feedJson(1)));

      at = now.add(const Duration(seconds: 9));
      expect(await feed.fetch(_base, game), isNull);
      expect(feed.lastStop, 'feed temporarily unavailable');
      at = now.add(const Duration(seconds: 11));
      expect((await feed.fetch(_base, game))?.length, 1);
      expect(await desktop.fetch(_base, game), isNull);
      at = now.add(const Duration(minutes: 5, seconds: 1));
      expect((await desktop.fetch(_base, game))?.length, 1);
    });

    test('while the host rests a browser keeps the rows it has, up to their age limit', () async {
      answer(utf8.encode(feedJson(3)));
      final feed = web();
      expect((await feed.fetch(_base, game))?.length, 3);
      net.webAll = (_, _) => HttpAnswer(503, Uint8List(0));
      expect(await feed.fetch(_base, game, forceRefresh: true), isNull);
      expect((await feed.fetch(_base, game, forceRefresh: true))?.length, 3);
      expect(feed.lastStop, '');

      at = now.add(const Duration(hours: 25));
      expect(await feed.fetch(_base, game, forceRefresh: true), isNull);
      expect(await feed.fetch(_base, game, forceRefresh: true), isNull, reason: 'past the age limit');
    });
  });

  group('an answer that is overtaken', () {
    late List<Completer<HttpAnswer?>> held;
    late StaticFeed feed;
    HttpAnswer rows(int n) => HttpAnswer(200, Uint8List.fromList(utf8.encode(feedJson(n))), headers: _gzipHeader);
    HttpAnswer banned(int n) => HttpAnswer(200, Uint8List.fromList(utf8.encode(banTsv(n))));
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    setUp(() {
      held = [];
      feed = StaticFeed(QueryEnv(catalog: env.catalog, net: _StepNetwork(clock, held), clock: clock), wallNow: () => now, transportUnpacks: true);
    });

    test('by a newer request never replaces its rows in the cache', () async {
      final old = feed.fetch(_base, game, forceRefresh: true);
      await settle();
      final fresh = feed.fetch(_base, game, forceRefresh: true);
      await settle();
      expect(held, hasLength(2));
      held[1].complete(rows(2));
      expect((await fresh)?.length, 2);
      held[0].complete(rows(5));
      await old;
      expect((await feed.fetch(_base, game))?.length, 2);
      expect(held, hasLength(2), reason: 'out of the cache');
    });

    test('by clearCache is not kept', () async {
      final old = feed.fetch(_base, game);
      await settle();
      feed.clearCache();
      held[0].complete(rows(5));
      await old;
      final next = feed.fetch(_base, game);
      await settle();
      expect(held, hasLength(2), reason: 'asked again');
      held[1].complete(rows(1));
      expect((await next)?.length, 1);
    });

    test('by clearCache is not kept for the ban list either', () async {
      final old = feed.fetchBanList(_base);
      await settle();
      feed.clearCache();
      held[0].complete(banned(3));
      await old;
      final next = feed.fetchBanList(_base);
      await settle();
      expect(held, hasLength(2));
      held[1].complete(banned(1));
      expect(await next, banTsv(1));
    });
  });

  test('a called off fetch calls off its request', () async {
    final held = _HeldNetwork(net);
    final feed = StaticFeed(QueryEnv(catalog: env.catalog, net: held, clock: env.clock), wallNow: () => now, transportUnpacks: true);
    var stop = false;
    final got = await clock.run(() async {
      final f = feed.fetch(_base, game, cancelled: () => stop);
      await clock.delay(300);
      expect(held.token?.isCancelled, isFalse);
      stop = true;
      return f;
    });
    expect(got, isNull);
    expect(feed.lastStop, 'cancelled');
    expect(held.token?.isCancelled, isTrue);
  }, timeout: const Timeout(Duration(seconds: 5)));
}

/// A network that answers when the test says so.
class _StepNetwork extends FakeNetwork {
  _StepNetwork(super.clock, this.held);
  final List<Completer<HttpAnswer?>> held;

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) {
    final c = Completer<HttpAnswer?>();
    held.add(c);
    return c.future;
  }
}

/// A network whose request ends only when it is called off.
class _HeldNetwork implements Network, CancellableHttp {
  _HeldNetwork(this.inner);
  final FakeNetwork inner;
  CancelToken? token;

  @override
  Future<HttpAnswer?> getUrlCancellable(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers, CancelToken? cancel}) {
    token = cancel;
    final done = Completer<HttpAnswer?>();
    cancel?.onCancel(() => done.complete(null));
    return done.future;
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) =>
      inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);

  @override
  Future<String?> resolve(String host, int timeoutMs) => inner.resolve(host, timeoutMs);

  @override
  Future<UdpLink?> udp(String host, int port) => inner.udp(host, port);

  @override
  Future<BulkUdp?> bulkUdp() => inner.bulkUdp();

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) => inner.tcp(host, port, timeoutMs);

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) =>
      inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);
}
