/// Tests for manifest fallback-url / fallback-url-linux validation and automatic fallback resolution/download.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException, SocketException;
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

class _RouteTransport implements DownloadTransport {
  final Map<String, Future<DownloadResponse?> Function(Map<String, String> headers, bool head)> routes = {};
  final List<String> asked = [];

  void okBytes(String url, List<int> body) {
    routes[url] = (headers, head) async => DownloadResponse(
          200,
          {'content-length': '${body.length}'},
          head ? const Stream.empty() : Stream.value(body),
        );
  }

  void status(String url, int code) {
    routes[url] = (headers, head) async => DownloadResponse(code, const {}, const Stream.empty());
  }

  void jsonOk(String url, Map<String, Object?> payload) {
    final bytes = utf8.encode(jsonEncode(payload));
    okBytes(url, bytes);
  }

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    asked.add(url);
    final fn = routes[url];
    if (fn == null) return null;
    return fn(headers, head);
  }
}

class _FailingDiskFs extends MemLibFs {
  _FailingDiskFs(this.failOnWritePath);
  final String failOnWritePath;

  @override
  LibFsWriter openWrite(String path) {
    if (path.contains(failOnWritePath)) {
      throw FileSystemException('No space left on device', path);
    }
    return super.openWrite(path);
  }
}

const String _shaA = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const String _shaB = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const String _shaC = 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';

String _baseManifest({
  String itemExtra = '',
  String extraItem = '',
  String exeLinux = 'app',
}) =>
    '''
game: quake3
name: TestClient
exe: app.exe
${exeLinux.isNotEmpty ? 'exe-linux: $exeLinux\n' : ''}items:
  - name: TestClient
    url: https://github.com/org/repo/releases/download/v2.0.0/app-win64.zip
    sha256: $_shaC
$itemExtra$extraItem''';

void main() {
  group('Manifest fallback-url parsing and security validation', () {
    test('parses valid GitHub and allowed direct fallback-url on client and extra items', () {
      final text = _baseManifest(
        itemExtra: '''
    fallback-url: https://archive.org/download/testclient/app-win64.zip
    fallback-sha256: $_shaA
    url-linux: https://github.com/org/repo/releases/download/v2.0.0/app-linux64.tar.gz
    sha256-linux: $_shaC
    fallback-url-linux: https://github.com/org/repo/releases/download/v1.0.0/app-linux64.tar.gz
    fallback-sha256-linux: $_shaA
    required: yes
''',
        extraItem: '''
  - name: MapPack
    url: https://github.com/org/maps/releases/download/v1.0/maps.zip
    sha256: $_shaC
    fallback-url: https://archive.org/download/testmaps/maps.zip
    fallback-sha256: $_shaB
''',
      );

      expect(checkManifest(text, 'test.yml'), isNull);

      final win = parseManifests(text, 'test.yml', 'windows').single;
      final winClient = win.client!;
      expect(winClient.hasFallback, isTrue);
      expect(winClient.fallbackUrl, 'https://archive.org/download/testclient/app-win64.zip');
      expect(winClient.fallbackSpec, 'url:https://archive.org/download/testclient/app-win64.zip#$_shaA');
      expect(winClient.fallbackGhSha, isFalse);
      expect(win.fallbackSource, winClient.fallbackSpec);

      final winExtra = win.extras.single;
      expect(winExtra.hasFallback, isTrue);
      expect(winExtra.fallbackSpec, 'url:https://archive.org/download/testmaps/maps.zip#$_shaB');

      final lin = parseManifests(text, 'test.yml', 'linux').single;
      final linClient = lin.client!;
      expect(linClient.hasFallback, isTrue);
      expect(linClient.fallbackUrl, 'https://github.com/org/repo/releases/download/v1.0.0/app-linux64.tar.gz');
      expect(linClient.fallbackSpec, 'github:org/repo/app-linux64.tar.gz@v1.0.0#$_shaA');
      expect(linClient.fallbackGhSha, isFalse);

      // Cross-platform extra inherits fallback-url on Linux.
      final linExtra = lin.extras.single;
      expect(linExtra.hasFallback, isTrue);
      expect(linExtra.fallbackSpec, 'url:https://archive.org/download/testmaps/maps.zip#$_shaB');
    });

    test('Linux per-OS item does not inherit Windows fallback-url when fallback-url-linux is omitted', () {
      final text = _baseManifest(
        itemExtra: '''
    fallback-url: https://archive.org/download/testclient/app-win64.zip
    fallback-sha256: $_shaA
    url-linux: https://github.com/org/repo/releases/download/v2.0.0/app-linux64.tar.gz
    sha256-linux: $_shaC
    required: yes
''',
      );
      final win = parseManifests(text, 'test.yml', 'windows').single;
      expect(win.client!.hasFallback, isTrue);
      final lin = parseManifests(text, 'test.yml', 'linux').single;
      expect(lin.client!.hasFallback, isFalse);
      expect(lin.client!.fallbackUrl, isEmpty);
      expect(lin.client!.fallbackSpec, isEmpty);
    });

    test('Linux Proton/Wine Windows fallback client inherits Windows fallback-url', () {
      final text = _baseManifest(
        exeLinux: '',
        itemExtra: '''
    fallback-url: https://archive.org/download/testclient/app-win64.zip
    fallback-sha256: $_shaA
    required: yes
''',
      );
      final lin = parseManifests(text, 'test.yml', 'linux').single;
      expect(lin.windowsFallback, isTrue);
      expect(lin.client!.hasFallback, isTrue);
      expect(lin.client!.fallbackSpec, 'url:https://archive.org/download/testclient/app-win64.zip#$_shaA');
    });

    test('rejects unsafe schemes, disallowed hosts, missing SHA-256 on direct hosts, and unsupported archives', () {
      final badCases = <String, String>{
        'plain http': '''
    fallback-url: http://archive.org/download/testclient/app-win64.zip
    fallback-sha256: $_shaA
    required: yes
''',
        'ftp scheme': '''
    fallback-url: ftp://archive.org/download/testclient/app-win64.zip
    fallback-sha256: $_shaA
    required: yes
''',
        'file scheme': '''
    fallback-url: file:///C:/temp/app.zip
    fallback-sha256: $_shaA
    required: yes
''',
        'javascript scheme': '''
    fallback-url: javascript:alert(1)
    fallback-sha256: $_shaA
    required: yes
''',
        'disallowed host': '''
    fallback-url: https://evil.example/app-win64.zip
    fallback-sha256: $_shaA
    required: yes
''',
        'direct host without sha256': '''
    fallback-url: https://archive.org/download/testclient/app-win64.zip
    required: yes
''',
        'invalid sha256 length (md5 rejected)': '''
    fallback-url: https://archive.org/download/testclient/app-win64.zip
    fallback-sha256: 0123456789abcdef0123456789abcdef
    required: yes
''',
        'github sha256 on direct host': '''
    fallback-url: https://archive.org/download/testclient/app-win64.zip
    fallback-sha256: github
    required: yes
''',
        'github sha256 on latest url': '''
    fallback-url: https://github.com/org/repo/releases/latest/download/app-win64.zip
    fallback-sha256: github
    required: yes
''',
        'rar archive rejected': '''
    fallback-url: https://github.com/org/repo/releases/download/v1.0/app-win64.rar
    fallback-sha256: $_shaA
    required: yes
''',
        'tar.zst archive rejected': '''
    fallback-url: https://archive.org/download/testclient/app-win64.tar.zst
    fallback-sha256: $_shaA
    required: yes
''',
        'fallback-sha256 without fallback-url': '''
    fallback-sha256: $_shaA
    required: yes
''',
      };

      for (final entry in badCases.entries) {
        final text = _baseManifest(exeLinux: '', itemExtra: entry.value);
        expect(
          () => parseManifests(text, 'bad.yml', 'windows'),
          throwsA(isA<ManifestError>()),
          reason: 'Case should fail: ${entry.key}',
        );
      }
    });

    test('validates fallback-url-linux security rules on Linux and via checkManifest', () {
      final badLinux = _baseManifest(
        itemExtra: '''
    url-linux: https://github.com/org/repo/releases/download/v2.0.0/app-linux64.tar.gz
    sha256-linux: $_shaC
    fallback-url-linux: https://archive.org/download/testclient/app-linux64.tar.gz
    required: yes
''',
      );
      expect(
        () => parseManifests(badLinux, 'bad-linux.yml', 'linux'),
        throwsA(isA<ManifestError>()),
      );
      expect(checkManifest(badLinux, 'bad-linux.yml'), isNotNull);

      final bad7zFallback = _baseManifest(
        exeLinux: '',
        itemExtra: '''
    fallback-url: https://github.com/org/repo/releases/download/v1.0/app-win64.7z
    fallback-sha256: $_shaA
    required: yes
''',
      );
      expect(
        () => parseManifests(bad7zFallback, 'bad-7z.yml', 'windows'),
        throwsA(isA<ManifestError>()),
      );

      final badLinuxArchive = _baseManifest(
        itemExtra: '''
    url-linux: https://github.com/org/repo/releases/download/v2.0.0/app-linux64.tar.gz
    sha256-linux: $_shaC
    fallback-url-linux: https://archive.org/download/testclient/app-linux64.tar.zst
    fallback-sha256-linux: $_shaA
    required: yes
''',
      );
      expect(
        () => parseManifests(badLinuxArchive, 'bad-linux-zst.yml', 'linux'),
        throwsA(isA<ManifestError>()),
      );
    });

    test('enforces own manifest rules for fallback-url', () {
      const ownGood = '''
game: mygame
name: MyClient
exe: mygame.exe
items:
  - name: MyClient
    url: https://cdn.mygame.example/client-v2.zip
    sha256: $_shaA
    fallback-url: https://mirror.mygame.example/client-v1.zip
    fallback-sha256: $_shaB
    required: yes
''';
      final parsed = parseManifests(ownGood, 'own-mygame.yml', 'windows', own: true).single;
      expect(parsed.client!.fallbackSpec, 'own:https://mirror.mygame.example/client-v1.zip#$_shaB');

      const ownNoSha = '''
game: mygame
name: MyClient
exe: mygame.exe
items:
  - name: MyClient
    url: https://cdn.mygame.example/client-v2.zip
    sha256: $_shaA
    fallback-url: https://mirror.mygame.example/client-v1.zip
    required: yes
''';
      expect(
        () => parseManifests(ownNoSha, 'own-mygame.yml', 'windows', own: true),
        throwsA(isA<ManifestError>()),
      );

      const ownLocalhost = '''
game: mygame
name: MyClient
exe: mygame.exe
items:
  - name: MyClient
    url: https://cdn.mygame.example/client-v2.zip
    sha256: $_shaA
    fallback-url: https://localhost/client-v1.zip
    fallback-sha256: $_shaB
    required: yes
''';
      expect(
        () => parseManifests(ownLocalhost, 'own-mygame.yml', 'windows', own: true),
        throwsA(isA<ManifestError>()),
      );

      const ownForbiddenField = '''
game: mygame
name: MyClient
exe: mygame.exe
items:
  - name: MyClient
    url: https://cdn.mygame.example/client-v2.zip
    sha256: $_shaA
    fallback-url: https://mirror.mygame.example/client-v1.zip
    fallback-sha256: $_shaB
    installer: yes
    required: yes
''';
      expect(
        () => parseManifests(ownForbiddenField, 'own-mygame.yml', 'windows', own: true),
        throwsA(isA<ManifestError>()),
      );

      const own7zFallback = '''
game: mygame
name: MyClient
exe: mygame.exe
items:
  - name: MyClient
    url: https://cdn.mygame.example/client-v2.zip
    sha256: $_shaA
    fallback-url: https://mirror.mygame.example/client-v1.7z
    fallback-sha256: $_shaB
    required: yes
''';
      expect(
        () => parseManifests(own7zFallback, 'own-mygame.yml', 'windows', own: true),
        throwsA(isA<ManifestError>()),
      );

      const own7zPrimary = '''
game: mygame
name: MyClient
exe: mygame.exe
items:
  - name: MyClient
    url: https://cdn.mygame.example/client-v2.7z
    sha256: $_shaA
    required: yes
''';
      expect(
        () => parseManifests(own7zPrimary, 'own-mygame.yml', 'windows', own: true),
        throwsA(isA<ManifestError>()),
      );
    });
  });

  group('Automatic fallback download and release resolution', () {
    final primaryBytes = Uint8List.fromList(utf8.encode('primary-payload-bytes'));
    final fallbackBytes = Uint8List.fromList(utf8.encode('fallback-payload-bytes'));
    final primarySha = sha256Hex(primaryBytes);
    final fallbackSha = sha256Hex(fallbackBytes);

    const primaryUrl = 'https://archive.org/download/pkg/primary.zip';
    const fallbackUrl = 'https://cdn.openttd.org/pkg/fallback.zip';
    final primarySpec = 'url:$primaryUrl#$primarySha';
    final fallbackSpec = 'url:$fallbackUrl#$fallbackSha';

    test('primary succeeds -> fallback is never touched', () async {
      final tr = _RouteTransport()
        ..okBytes(primaryUrl, primaryBytes)
        ..okBytes(fallbackUrl, fallbackBytes);
      final fs = MemLibFs();
      final resolver = ReleaseResolver(tr, fs, '/cache', nowMs: () => 0);
      final item = ClientItem(
        name: 'Client',
        url: primaryUrl,
        spec: primarySpec,
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );

      var fallbackCalled = false;
      final res = await fetchItemToFileWithFallback(
        Downloader(tr),
        item,
        resolver.resolve,
        fs,
        '/dl/client.zip',
        onFallback: (_, _) => fallbackCalled = true,
      );

      expect(res.usedFallback, isFalse);
      expect(res.spec, primarySpec);
      expect(res.check, 'SHA-256');
      expect(fallbackCalled, isFalse);
      expect(tr.asked.any((u) => u.contains('cdn.openttd.org')), isFalse);
      expect(fs.read('/dl/client.zip', max: 1024), primaryBytes);
    });

    test('primary HTTP 404 on resolve -> falls back and verifies SHA-256', () async {
      final tr = _RouteTransport()
        ..status(primaryUrl, 404)
        ..okBytes(fallbackUrl, fallbackBytes);
      final fs = MemLibFs();
      final resolver = ReleaseResolver(tr, fs, '/cache', nowMs: () => 0);
      final item = ClientItem(
        name: 'Client',
        url: primaryUrl,
        spec: primarySpec,
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );

      String? reason;
      final res = await fetchItemToFileWithFallback(
        Downloader(tr),
        item,
        resolver.resolve,
        fs,
        '/dl/client.zip',
        onFallback: (why, _) => reason = why,
      );

      expect(res.usedFallback, isTrue);
      expect(res.spec, fallbackSpec);
      expect(res.check, 'SHA-256');
      expect(reason, contains('404'));
      expect(fs.read('/dl/client.zip', max: 1024), fallbackBytes);
    });

    test('primary HTTP 404/410/503 on GET after successful resolve -> falls back cleanly', () async {
      for (final statusCode in const [404, 410, 503]) {
        final tr = _RouteTransport()
          ..routes[primaryUrl] = (headers, head) async {
            if (head) {
              return DownloadResponse(200, {'content-length': '${primaryBytes.length}'}, const Stream.empty());
            }
            return DownloadResponse(statusCode, const {}, const Stream.empty());
          }
          ..okBytes(fallbackUrl, fallbackBytes);
        final fs = MemLibFs();
        final resolver = ReleaseResolver(tr, fs, '/cache', nowMs: () => 0);
        final item = ClientItem(
          name: 'Client',
          url: primaryUrl,
          spec: primarySpec,
          fallbackUrl: fallbackUrl,
          fallbackSpec: fallbackSpec,
          required: true,
        );

        final res = await fetchItemToFileWithFallback(
          Downloader(tr),
          item,
          resolver.resolve,
          fs,
          '/dl/client-$statusCode.zip',
        );

        expect(res.usedFallback, isTrue, reason: 'HTTP $statusCode should trigger fallback');
        expect(res.check, 'SHA-256');
        expect(fs.read('/dl/client-$statusCode.zip', max: 1024), fallbackBytes);
      }
    });

    test('missing rolling GitHub release asset -> falls back cleanly with SHA-256 check', () async {
      const ghApi = 'https://api.github.com/repos/org/repo/releases/tags/continuous';
      final tr = _RouteTransport()
        ..jsonOk(ghApi, {
          'tag_name': 'continuous',
          'published_at': '2026-12-01T00:00:00Z',
          'assets': [
            {
              'name': 'unrelated-other-asset.zip',
              'size': 10,
              'browser_download_url': 'https://github.com/org/repo/releases/download/continuous/unrelated-other-asset.zip',
            },
          ],
        })
        ..okBytes(fallbackUrl, fallbackBytes);
      final fs = MemLibFs();
      final resolver = ReleaseResolver(tr, fs, '/cache', nowMs: () => 0);
      final item = ClientItem(
        name: 'RollingClient',
        url: 'https://github.com/org/repo/releases/download/continuous/app-win64.zip',
        spec: 'github:org/repo/app-win64.zip@continuous',
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );

      final res = await fetchItemToFileWithFallback(
        Downloader(tr),
        item,
        resolver.resolve,
        fs,
        '/dl/rolling.zip',
      );

      expect(res.usedFallback, isTrue);
      expect(res.spec, fallbackSpec);
      expect(res.check, 'SHA-256');
      expect(fs.read('/dl/rolling.zip', max: 1024), fallbackBytes);
    });

    test('primary idle timeout and network errors -> fall back cleanly', () async {
      // 1) Idle timeout during body stream
      final stallCtrl = StreamController<List<int>>();
      addTearDown(stallCtrl.close);
      final trTimeout = _RouteTransport()
        ..routes[primaryUrl] = (headers, head) async {
          if (head) {
            return DownloadResponse(200, {'content-length': '${primaryBytes.length}'}, const Stream.empty());
          }
          return DownloadResponse(200, {'content-length': '${primaryBytes.length}'}, stallCtrl.stream);
        }
        ..okBytes(fallbackUrl, fallbackBytes);
      final fs1 = MemLibFs();
      final item = ClientItem(
        name: 'Client',
        url: primaryUrl,
        spec: primarySpec,
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );
      final r1 = await fetchItemToFileWithFallback(
        Downloader(trTimeout),
        item,
        ReleaseResolver(trTimeout, fs1, '/cache', nowMs: () => 0).resolve,
        fs1,
        '/dl/timeout.zip',
        idle: const Duration(milliseconds: 30),
      );
      expect(r1.usedFallback, isTrue);
      expect(r1.check, 'SHA-256');
      expect(fs1.read('/dl/timeout.zip', max: 1024), fallbackBytes);

      // 2) DNS / TCP SocketException during resolve
      final trDns = _RouteTransport();
      trDns.routes[primaryUrl] = (headers, head) async => throw const SocketException('Failed host lookup');
      trDns.okBytes(fallbackUrl, fallbackBytes);
      final fs2 = MemLibFs();
      final r2 = await fetchItemToFileWithFallback(
        Downloader(trDns),
        item,
        ReleaseResolver(trDns, fs2, '/cache', nowMs: () => 0).resolve,
        fs2,
        '/dl/dns.zip',
      );
      expect(r2.usedFallback, isTrue);
      expect(r2.check, 'SHA-256');
      expect(fs2.read('/dl/dns.zip', max: 1024), fallbackBytes);
    });

    test('fallback bytes with wrong SHA-256 fail loud', () async {
      final tamperedFallback = Uint8List.fromList(utf8.encode('tampered-payload-bytes'));
      final tr = _RouteTransport()
        ..status(primaryUrl, 404)
        ..okBytes(fallbackUrl, tamperedFallback);
      final fs = MemLibFs();
      final item = ClientItem(
        name: 'Client',
        url: primaryUrl,
        spec: primarySpec,
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );

      await expectLater(
        () => fetchItemToFileWithFallback(
          Downloader(tr),
          item,
          ReleaseResolver(tr, fs, '/cache', nowMs: () => 0).resolve,
          fs,
          '/dl/bad-fb.zip',
        ),
        throwsA(
          isA<DownloadRefused>()
              .having((e) => e.kind, 'kind', DownloadFailureKind.checksumMismatch)
              .having((e) => e.message, 'message', contains('differs from the announced one')),
        ),
      );
      expect(fs.exists('/dl/bad-fb.zip'), isFalse);
    });

    test('primary SHA-256 mismatch -> fails immediately and NEVER touches fallback', () async {
      final tamperedPrimary = Uint8List.fromList(utf8.encode('tampered-primary-data'));
      expect(tamperedPrimary.length, primaryBytes.length);
      final tr = _RouteTransport()
        ..okBytes(primaryUrl, tamperedPrimary)
        ..okBytes(fallbackUrl, fallbackBytes);
      final fs = MemLibFs();
      final item = ClientItem(
        name: 'Client',
        url: primaryUrl,
        spec: primarySpec,
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );

      var fallbackCalled = false;
      await expectLater(
        () => fetchItemToFileWithFallback(
          Downloader(tr),
          item,
          ReleaseResolver(tr, fs, '/cache', nowMs: () => 0).resolve,
          fs,
          '/dl/tampered.zip',
          onFallback: (_, _) => fallbackCalled = true,
        ),
        throwsA(
          isA<DownloadRefused>()
              .having((e) => e.kind, 'kind', DownloadFailureKind.checksumMismatch)
              .having((e) => e.message, 'message', contains('differs from the announced one')),
        ),
      );

      expect(fallbackCalled, isFalse);
      expect(tr.asked.any((u) => u.contains('cdn.openttd.org')), isFalse);
      expect(fs.exists('/dl/tampered.zip'), isFalse);
    });

    test('primary GitHub release digest mismatch against manifest -> fails immediately and NEVER falls back', () async {
      const ghApi = 'https://api.github.com/repos/org/repo/releases/tags/v1.0';
      final tr = _RouteTransport()
        ..jsonOk(ghApi, {
          'tag_name': 'v1.0',
          'assets': [
            {
              'name': 'app.zip',
              'size': primaryBytes.length,
              'browser_download_url': 'https://github.com/org/repo/releases/download/v1.0/app.zip',
              'digest': 'sha256:$_shaB',
            },
          ],
        })
        ..okBytes(fallbackUrl, fallbackBytes);
      final fs = MemLibFs();
      final item = ClientItem(
        name: 'PinnedClient',
        url: 'https://github.com/org/repo/releases/download/v1.0/app*.zip',
        spec: 'github:org/repo/app*.zip@v1.0#$_shaA',
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );

      await expectLater(
        () => fetchItemToFileWithFallback(
          Downloader(tr),
          item,
          ReleaseResolver(tr, fs, '/cache', nowMs: () => 0).resolve,
          fs,
          '/dl/gh-mismatch.zip',
        ),
        throwsA(
          isA<DownloadRefused>().having((e) => e.kind, 'kind', DownloadFailureKind.checksumMismatch),
        ),
      );
      expect(tr.asked.any((u) => u.contains('cdn.openttd.org')), isFalse);
    });

    test('user cancel -> aborts immediately and NEVER touches fallback', () async {
      final cancel = Completer<void>();
      final slowBody = StreamController<List<int>>();
      addTearDown(slowBody.close);

      final tr = _RouteTransport()
        ..routes[primaryUrl] = (headers, head) async {
          if (head) {
            return DownloadResponse(200, {'content-length': '${primaryBytes.length}'}, const Stream.empty());
          }
          // Cancel while primary body is in flight.
          Timer(const Duration(milliseconds: 10), () {
            if (!cancel.isCompleted) cancel.complete();
          });
          return DownloadResponse(200, {'content-length': '${primaryBytes.length}'}, slowBody.stream);
        }
        ..okBytes(fallbackUrl, fallbackBytes);
      final fs = MemLibFs();
      final item = ClientItem(
        name: 'Client',
        url: primaryUrl,
        spec: primarySpec,
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );

      var fallbackCalled = false;
      await expectLater(
        () => fetchItemToFileWithFallback(
          Downloader(tr),
          item,
          ReleaseResolver(tr, fs, '/cache', nowMs: () => 0).resolve,
          fs,
          '/dl/cancel.zip',
          cancel: cancel.future,
          onFallback: (_, _) => fallbackCalled = true,
        ),
        throwsA(
          isA<DownloadRefused>()
              .having((e) => e.kind, 'kind', DownloadFailureKind.cancelled)
              .having((e) => e.message, 'message', 'Cancelled.'),
        ),
      );
      expect(fallbackCalled, isFalse);
      expect(tr.asked.any((u) => u.contains('cdn.openttd.org')), isFalse);
    });

    test('local disk error -> fails immediately and NEVER touches fallback', () async {
      final tr = _RouteTransport()
        ..okBytes(primaryUrl, primaryBytes)
        ..okBytes(fallbackUrl, fallbackBytes);
      final fs = _FailingDiskFs('diskfull.zip');
      final item = ClientItem(
        name: 'Client',
        url: primaryUrl,
        spec: primarySpec,
        fallbackUrl: fallbackUrl,
        fallbackSpec: fallbackSpec,
        required: true,
      );

      var fallbackCalled = false;
      await expectLater(
        () => fetchItemToFileWithFallback(
          Downloader(tr),
          item,
          ReleaseResolver(tr, fs, '/cache', nowMs: () => 0).resolve,
          fs,
          '/dl/diskfull.zip',
          onFallback: (_, _) => fallbackCalled = true,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(fallbackCalled, isFalse);
      expect(tr.asked.any((u) => u.contains('cdn.openttd.org')), isFalse);
    });
  });
}
