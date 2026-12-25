/// Tests for GitHub API rate-limit resilience: direct pinned asset bypass, in-flight deduplication,
/// HTTP 403/429 cooldown and fallback, stale cache recovery beyond 30 days, and HTTP 304 ETag updates.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, SocketException;
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

class _TestTransport implements DownloadTransport {
  final Map<String, Future<DownloadResponse?> Function(Map<String, String> headers, bool head)> routes = {};
  final List<(String url, bool head, Map<String, String> headers)> requests = [];

  int countForHost(String host) => requests.where((r) => Uri.parse(r.$1).host.toLowerCase() == host).length;

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    requests.add((url, head, Map<String, String>.from(headers)));
    final fn = routes[url];
    if (fn == null) return null;
    return fn(headers, head);
  }
}

DownloadResponse _resp(int status, List<int> body, {Map<String, String> headers = const {}, bool head = false}) {
  return DownloadResponse(
    status,
    {'content-length': '${body.length}', ...headers},
    head ? const Stream.empty() : Stream.value(body),
  );
}

String _releaseJsonBody(String tag, List<Map<String, Object?>> assets) => jsonEncode({
      'tag_name': tag,
      'published_at': '2026-12-01T00:00:00Z',
      'assets': assets,
    });

void main() {
  group('Direct pinned GitHub asset bypass', () {
    test('pinned GitHub asset with 64-hex sha256 resolves via direct HEAD with 0 api.github.com calls', () async {
      final payload = Uint8List.fromList(utf8.encode('pinned-release-archive-bytes'));
      final sha = sha256Hex(payload);
      const directUrl = 'https://github.com/org/repo/releases/download/v1.2.3/app-win64.zip';
      const cdnUrl = 'https://release-assets.githubusercontent.com/files/app-win64.zip';

      final tr = _TestTransport();
      tr.routes[directUrl] = (headers, head) async => DownloadResponse(
            302,
            {'location': cdnUrl},
            const Stream.empty(),
          );
      tr.routes[cdnUrl] = (headers, head) async => _resp(200, payload, head: head);
      // Even if api.github.com is rate-limited, pinned assets must never call it.
      tr.routes['https://api.github.com/repos/org/repo/releases/tags/v1.2.3'] = (headers, head) async =>
          _resp(403, const [], headers: {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '9999'});

      const now = 1000;
      final fs = MemLibFs();
      final resolver = ReleaseResolver(tr, fs, '/cache', nowMs: () => now);
      final spec = 'github:org/repo/app-win64.zip@v1.2.3#$sha';

      expect(isDirectPinnedSpec(spec), isTrue);
      expect(resolver.hasFreshCache(spec), isTrue);

      final asset = await resolver.resolve(spec);
      expect(asset.url, directUrl);
      expect(asset.page, 'https://github.com/org/repo/releases/tag/v1.2.3');
      expect(asset.release, 'v1.2.3');
      expect(asset.name, 'app-win64.zip');
      expect(asset.size, payload.length);
      expect(asset.sha256, sha);
      expect(asset.md5, isEmpty);
      expect(tr.countForHost('api.github.com'), 0);
      expect(tr.requests.where((r) => r.$1 == directUrl && r.$2).length, 1);

      // Second resolve within memory TTL uses cache without another HEAD.
      final cached = await resolver.resolve(spec);
      expect(cached.size, payload.length);
      expect(tr.requests.where((r) => r.$1 == directUrl).length, 1);

      // fetchToFile still verifies downloaded bytes against the pinned SHA-256.
      final check = await fetchToFile(Downloader(tr), asset, fs, '/dl/app.zip');
      expect(check, 'SHA-256');
      expect(fs.read('/dl/app.zip', max: 1024), payload);

      // Tampered payload of the same length fails checksum verification.
      tr.routes[cdnUrl] = (headers, head) async => _resp(200, utf8.encode('XXXXXX-release-archive-bytes'), head: head);
      await expectLater(
        () => fetchToFile(Downloader(tr), asset, fs, '/dl/tampered.zip'),
        throwsA(isA<DownloadRefused>().having((e) => e.kind, 'kind', DownloadFailureKind.checksumMismatch)),
      );
    });

    test('pinned GitHub asset with 64-hex sha256 resolves via Range fallback when HEAD returns 405, while 32-hex md5 is refused', () async {
      const shaPin = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      const md5Pin = '0123456789abcdef0123456789abcdef';
      const directUrl = 'https://github.com/org/repo/releases/download/v2.0/pack.zip';
      final tr = _TestTransport();
      tr.routes[directUrl] = (headers, head) async {
        if (head) return _resp(405, const [], head: true);
        expect(headers['range'], 'bytes=0-0');
        return DownloadResponse(206, {'content-range': 'bytes 0-0/4096', 'content-length': '1'}, Stream.value([0]));
      };

      final resolver = ReleaseResolver(tr, MemLibFs(), '/cache', nowMs: () => 0);
      expect(isDirectPinnedSpec('github:org/repo/pack.zip@v2.0#$md5Pin'), isFalse);
      await expectLater(
        () => resolver.resolve('github:org/repo/pack.zip@v2.0#$md5Pin'),
        throwsA(isA<DownloadRefused>()),
      );
      final asset = await resolver.resolve('github:org/repo/pack.zip@v2.0#$shaPin');
      expect(asset.size, 4096);
      expect(asset.sha256, shaPin);
      expect(asset.md5, isEmpty);
      expect(asset.release, 'v2.0');
      expect(tr.countForHost('api.github.com'), 0);
    });

    test('wildcards and unpinned GitHub specs are not treated as direct pinned specs', () {
      final sha = 'a' * 64;
      expect(isDirectPinnedSpec('url:https://archive.org/download/x/a.zip#$sha'), isTrue);
      expect(isDirectPinnedSpec('own:https://files.example.org/a.zip#$sha'), isTrue);
      expect(isDirectPinnedSpec('github:o/r/file.zip@v1#$sha'), isTrue);
      expect(isDirectPinnedSpec('github:o/r/file-*.zip@v1#$sha'), isFalse);
      expect(isDirectPinnedSpec('github:o/r/file.zip@v1'), isFalse);
      expect(isDirectPinnedSpec('github:o/r/file.zip#$sha'), isFalse);
      expect(isDirectPinnedSpec('github:o/r/file.zip'), isFalse);
    });

    test('shipped unvanquished.yml pins v0.56.2 sha256 and requires 0 api.github.com calls', () {
      final path = '${repoRoot().path}/data/gamedownloader/unvanquished.yml';
      final text = File(path).readAsStringSync();
      expect(checkManifest(text, 'unvanquished.yml'), isNull);
      for (final os in const ['windows', 'linux']) {
        final m = parseManifests(text, 'unvanquished.yml', os).single;
        expect(m.client!.ghSha, isFalse, reason: os);
        expect(isDirectPinnedSpec(m.source), isTrue, reason: '$os: ${m.source}');
      }
    });
  });

  group('In-flight request deduplication', () {
    test('concurrent resolves for the same owner/repo@tag make 1 single api.github.com call', () async {
      const apiUrl = 'https://api.github.com/repos/nQuake/distfiles/releases/latest';
      final gate = Completer<void>();
      var apiCalls = 0;

      final tr = _TestTransport();
      tr.routes[apiUrl] = (headers, head) async {
        apiCalls++;
        await gate.future;
        final body = _releaseJsonBody('v1', [
          for (var i = 0; i < 6; i++)
            {
              'name': 'pack-$i.zip',
              'size': 100 + i,
              'browser_download_url': 'https://github.com/nQuake/distfiles/releases/download/v1/pack-$i.zip',
              'digest': 'sha256:${'$i' * 64}',
            },
        ]);
        return _resp(200, utf8.encode(body), headers: {'etag': '"tag-1"'});
      };

      final resolver = ReleaseResolver(tr, MemLibFs(), '/cache', nowMs: () => 5000);
      final futures = [
        for (var i = 0; i < 6; i++) resolver.resolve('github:nQuake/distfiles/pack-$i.zip'),
      ];

      // Let all 6 futures start before completing the HTTP response.
      await Future<void>.delayed(Duration.zero);
      expect(apiCalls, 1);
      gate.complete();

      final assets = await Future.wait(futures);
      expect(apiCalls, 1);
      expect(tr.countForHost('api.github.com'), 1);
      for (var i = 0; i < 6; i++) {
        expect(assets[i].name, 'pack-$i.zip');
        expect(assets[i].size, 100 + i);
      }
    });

    test('failed in-flight request cleans up _inFlight so a later retry works', () async {
      const apiUrl = 'https://api.github.com/repos/org/flaky/releases/latest';
      final gate = Completer<void>();
      var attempt = 0;

      final tr = _TestTransport();
      tr.routes[apiUrl] = (headers, head) async {
        attempt++;
        if (attempt == 1) {
          await gate.future;
          return _resp(503, const []);
        }
        return _resp(
          200,
          utf8.encode(
            _releaseJsonBody('v2', [
              {
                'name': 'ok.zip',
                'size': 42,
                'browser_download_url': 'https://github.com/org/flaky/releases/download/v2/ok.zip',
              },
            ]),
          ),
        );
      };

      final resolver = ReleaseResolver(tr, MemLibFs(), '/cache', nowMs: () => 5000);
      final f1 = resolver.resolve('github:org/flaky/ok.zip');
      final f2 = resolver.resolve('github:org/flaky/ok.zip');
      await Future<void>.delayed(Duration.zero);
      expect(attempt, 1);
      gate.complete();

      await expectLater(f1, throwsA(isA<DownloadRefused>()));
      await expectLater(f2, throwsA(isA<DownloadRefused>()));
      expect(attempt, 1);

      final recovered = await resolver.resolve('github:org/flaky/ok.zip');
      expect(attempt, 2);
      expect(recovered.size, 42);
    });
  });

  group('HTTP 403/429 rate-limit handling, cooldown, fallback, and stale cache', () {
    test('HTTP 403 rate limit sets remoteUnavailable, triggers fallback to pinned GitHub asset, and honors cooldown', () async {
      final fallbackBytes = Uint8List.fromList(utf8.encode('pinned-fallback-archive'));
      final fallbackSha = sha256Hex(fallbackBytes);
      const rollingApi = 'https://api.github.com/repos/FWGS/xash/releases/tags/continuous';
      const otherApi = 'https://api.github.com/repos/org/other/releases/latest';
      const pinnedFallbackUrl = 'https://github.com/FWGS/xash/releases/download/v0.21/xash-win64.zip';

      var now = 1000000; // epoch ms = 1000s
      final tr = _TestTransport();
      tr.routes[rollingApi] = (headers, head) async => _resp(
            403,
            const [],
            headers: {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '1600'}, // resets in 600s = 10 min
          );
      tr.routes[otherApi] = (headers, head) async => _resp(
            200,
            utf8.encode(
              _releaseJsonBody('v9', [
                {
                  'name': 'other.zip',
                  'size': 99,
                  'browser_download_url': 'https://github.com/org/other/releases/download/v9/other.zip',
                },
              ]),
            ),
          );
      tr.routes[pinnedFallbackUrl] = (headers, head) async => _resp(200, fallbackBytes, head: head);

      final fs = MemLibFs();
      final resolver = ReleaseResolver(tr, fs, '/cache', nowMs: () => now);
      final item = ClientItem(
        name: 'Xash3D',
        url: 'https://github.com/FWGS/xash/releases/download/continuous/xash-win64.zip',
        spec: 'github:FWGS/xash/xash-win64.zip@continuous',
        fallbackUrl: pinnedFallbackUrl,
        fallbackSpec: 'github:FWGS/xash/xash-win64.zip@v0.21#$fallbackSha',
        required: true,
      );

      String? fallbackReason;
      final resolved = await resolveItemWithFallback(
        item,
        resolver.resolve,
        onFallback: (why) => fallbackReason = why,
      );

      expect(resolved.usedFallback, isTrue);
      expect(resolved.asset.url, pinnedFallbackUrl);
      expect(resolved.asset.sha256, fallbackSha);
      expect(resolved.asset.size, fallbackBytes.length);
      expect(fallbackReason, contains('resets in about 10 min'));
      expect(tr.countForHost('api.github.com'), 1);

      // During cooldown (now < 1600000), another uncached API lookup throws immediately without calling api.github.com.
      now = 1200000;
      await expectLater(
        () => resolver.resolve('github:org/other/other.zip'),
        throwsA(
          isA<DownloadRefused>()
              .having((e) => e.kind, 'kind', DownloadFailureKind.remoteUnavailable)
              .having((e) => e.message, 'message', contains('resets in about 7 min')),
        ),
      );
      expect(tr.countForHost('api.github.com'), 1);

      // Once clock passes reset time, api.github.com requests resume normally.
      now = 1601000;
      final afterReset = await resolver.resolve('github:org/other/other.zip');
      expect(afterReset.release, 'v9');
      expect(tr.countForHost('api.github.com'), 2);
    });

    test('HTTP 429 with retry-after records cooldown and returns remoteUnavailable', () async {
      const apiUrl = 'https://api.github.com/repos/org/busy/releases/latest';
      var now = 50000;
      final tr = _TestTransport();
      tr.routes[apiUrl] = (headers, head) async => _resp(429, const [], headers: {'retry-after': '120'});

      final resolver = ReleaseResolver(tr, MemLibFs(), '/cache', nowMs: () => now);
      await expectLater(
        () => resolver.resolve('github:org/busy/app.zip'),
        throwsA(
          isA<DownloadRefused>()
              .having((e) => e.kind, 'kind', DownloadFailureKind.remoteUnavailable)
              .having((e) => e.message, 'message', contains('resets in about 2 min')),
        ),
      );
      expect(tr.countForHost('api.github.com'), 1);

      // Cooldown active: second call sends 0 requests.
      now += 30000;
      await expectLater(
        () => resolver.resolve('github:org/busy/app.zip'),
        throwsA(isA<DownloadRefused>().having((e) => e.kind, 'kind', DownloadFailureKind.remoteUnavailable)),
      );
      expect(tr.countForHost('api.github.com'), 1);
    });

    test('stale cache older than 30 days is returned on 403/429, cooldown, and network outage, while preferring fresh fetch normally', () async {
      const apiUrl = 'https://api.github.com/repos/org/oldcache/releases/latest';
      final bodyV1 = _releaseJsonBody('v1', [
        {
          'name': 'app.zip',
          'size': 111,
          'browser_download_url': 'https://github.com/org/oldcache/releases/download/v1/app.zip',
        },
      ]);
      final bodyV2 = _releaseJsonBody('v2', [
        {
          'name': 'app.zip',
          'size': 222,
          'browser_download_url': 'https://github.com/org/oldcache/releases/download/v2/app.zip',
        },
      ]);

      var now = 1000;
      final fs = MemLibFs();
      var mode = 'ok-v1';
      final tr = _TestTransport();
      tr.routes[apiUrl] = (headers, head) async {
        switch (mode) {
          case 'ok-v1':
            return _resp(200, utf8.encode(bodyV1), headers: {'etag': '"e1"'});
          case 'ratelimit':
            return _resp(403, const [], headers: {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '${(now ~/ 1000) + 300}'});
          case 'offline':
            return null;
          case 'socket-error':
            throw const SocketException('Failed host lookup');
          case 'ok-v2':
            return _resp(200, utf8.encode(bodyV2), headers: {'etag': '"e2"'});
          default:
            return _resp(500, const []);
        }
      };

      // Populate cache at t = 1000.
      final r0 = ReleaseResolver(tr, fs, '/cache', nowMs: () => now);
      expect((await r0.resolve('github:org/oldcache/app.zip')).release, 'v1');
      expect(r0.hasFreshCache('github:org/oldcache/app.zip'), isTrue);

      // Advance 45 days (> 30 day releaseStaleMs).
      now += 45 * 24 * 60 * 60 * 1000;

      // 1) HTTP 403 rate limit falls back to 45-day-old cache.
      mode = 'ratelimit';
      final r1 = ReleaseResolver(tr, fs, '/cache', nowMs: () => now);
      expect(r1.hasFreshCache('github:org/oldcache/app.zip'), isFalse);
      final fromRateLimit = await r1.resolve('github:org/oldcache/app.zip');
      expect(fromRateLimit.release, 'v1');
      final callsAfterRateLimit = tr.countForHost('api.github.com');

      // 2) While in cooldown on same resolver (after memory TTL expires), returns stale cache with 0 API calls.
      now += 2 * 60 * 1000; // still inside 5-min cooldown, trigger a different key or expire mem?
      // Advance cooldown test with a second cached repo so _mem is cold for that repo while _rateLimitedUntilMs > now.
      fs.writeAtomic(
        '/cache/org_second_latest.json',
        utf8.encode(
          jsonEncode({
            'at': 1000,
            'etag': '"s1"',
            'body': _releaseJsonBody('s1', [
              {
                'name': 'second.zip',
                'size': 77,
                'browser_download_url': 'https://github.com/org/second/releases/download/s1/second.zip',
              },
            ]),
          }),
        ),
      );
      final fromCooldown = await r1.resolve('github:org/second/second.zip');
      expect(fromCooldown.release, 's1');
      expect(tr.countForHost('api.github.com'), callsAfterRateLimit);

      // 3) Network unreachable (null transport response) falls back to 45-day-old cache.
      mode = 'offline';
      final r2 = ReleaseResolver(tr, fs, '/cache', nowMs: () => now);
      expect((await r2.resolve('github:org/oldcache/app.zip')).release, 'v1');

      // 4) SocketException falls back to 45-day-old cache.
      mode = 'socket-error';
      final r3 = ReleaseResolver(tr, fs, '/cache', nowMs: () => now);
      expect((await r3.resolve('github:org/oldcache/app.zip')).release, 'v1');

      // 5) When GitHub is reachable and not rate-limited, fresh fetch wins over 45-day-old cache.
      mode = 'ok-v2';
      final r4 = ReleaseResolver(tr, fs, '/cache', nowMs: () => now);
      final fresh = await r4.resolve('github:org/oldcache/app.zip');
      expect(fresh.release, 'v2');
      expect(fresh.size, 222);
    });

    test('HTTP 304 persists updated etag header when returned', () async {
      const apiUrl = 'https://api.github.com/repos/org/etag/releases/latest';
      final body = _releaseJsonBody('v1', [
        {
          'name': 'app.zip',
          'size': 50,
          'browser_download_url': 'https://github.com/org/etag/releases/download/v1/app.zip',
        },
      ]);

      var now = 1000;
      final seenIfNoneMatch = <String?>[];
      final tr = _TestTransport();
      tr.routes[apiUrl] = (headers, head) async {
        final inm = headers['if-none-match'];
        seenIfNoneMatch.add(inm);
        if (inm == null) {
          return _resp(200, utf8.encode(body), headers: {'etag': '"e1"'});
        }
        if (inm == '"e1"') {
          return _resp(304, const [], headers: {'etag': '"e2"'});
        }
        return _resp(304, const []);
      };

      final fs = MemLibFs();
      // Initial fetch stores "e1".
      await ReleaseResolver(tr, fs, '/cache', nowMs: () => now).resolve('github:org/etag/app.zip');
      // After 2 hours, sends "e1", receives 304 with new etag "e2".
      now += 2 * 60 * 60 * 1000;
      await ReleaseResolver(tr, fs, '/cache', nowMs: () => now).resolve('github:org/etag/app.zip');
      // After another 2 hours, sends updated "e2" and receives 304 without etag (keeps "e2").
      now += 2 * 60 * 60 * 1000;
      await ReleaseResolver(tr, fs, '/cache', nowMs: () => now).resolve('github:org/etag/app.zip');
      // Verify stored cache still has "e2".
      final raw = fs.read('/cache/org_etag_latest.json', max: 65536)!;
      final stored = jsonDecode(utf8.decode(raw)) as Map<String, Object?>;
      expect(stored['etag'], '"e2"');
      expect(seenIfNoneMatch, [null, '"e1"', '"e2"']);
    });
  });
}
