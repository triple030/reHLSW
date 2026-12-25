import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

class _MapTransport implements DownloadTransport {
  _MapTransport(this.routes);
  final Map<String, DownloadResponse Function()> routes;
  final List<String> asked = [];

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    asked.add(url);
    return routes[url]?.call();
  }
}

class _RangeFallbackTransport implements DownloadTransport {
  final List<(String url, bool head, Map<String, String> headers)> calls = [];

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    calls.add((url, head, headers));
    if (head) {
      return DownloadResponse(405, const {'allow': 'GET'}, const Stream<List<int>>.empty());
    }
    if (headers['range'] == 'bytes=0-0') {
      return DownloadResponse(
        206,
        const {'content-length': '1', 'content-range': 'bytes 0-0/11250350'},
        Stream<List<int>>.value(Uint8List.fromList(const [0x50])),
      );
    }
    return DownloadResponse(500, const {}, const Stream<List<int>>.empty());
  }
}

void main() {
  test('Half-Life and Counter-Strike icon rules: Steam black-orange, WON red-silver, CS <= 1.3 beta icon, CS >= 1.4 CS icon', () {
    final catalog = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
    final icons = GameIcons(catalog);

    // Half-Life Steam vs WON
    expect(icons.of('Half-Life (Steam)'), 'hl_steam');
    expect(icons.of('Half-Life (Steam)', 'valve'), 'hl_steam');
    expect(icons.of('Half-Life (WON)'), 'hl');
    expect(icons.of('Half-Life (WON)', 'valve'), 'hl');

    // Counter-Strike 1.4+ (including 1.5, 1.6)
    for (final folder in ['cstrike', 'cstrike14', 'cs14', 'cstrike15', 'cs15']) {
      expect(icons.of('Half-Life (WON)', folder), 'hl_cs', reason: 'WON $folder');
      expect(icons.of('Half-Life (Steam)', folder), 'hl_cs', reason: 'Steam $folder');
    }

    // Counter-Strike <= 1.3 (all betas + 1.0, 1.1, 1.2, 1.3)
    for (final folder in ['cstrike_beta', 'csbeta', 'cstrk52', 'cstrk61', 'cstrk65', 'cstrk70', 'cstrk71', 'cstrk10', 'cstrk10r', 'cstrk11', 'cstrike11', 'cs10', 'cs11', 'cstrk12', 'cstrike13', 'cstrk13', 'cs13']) {
      expect(icons.of('Half-Life (WON)', folder), 'hl_csbeta', reason: 'WON $folder');
      expect(icons.of('Half-Life (Steam)', folder), 'hl_csbeta', reason: 'Steam $folder');
    }

    // Other WON mods
    expect(icons.of('Half-Life (WON)', 'dmc'), 'hl_dmc');
    expect(icons.of('Half-Life (WON)', 'svencoop'), 'svencoop');
    expect(icons.of('Half-Life (WON)', 'ricochet'), 'ricochet');
  });

  test('ReleaseResolver._direct falls back to 1-byte Range GET when CDN rejects HEAD with 405 (OpenTTD)', () async {
    final tr = _RangeFallbackTransport();
    final resolver = ReleaseResolver(tr, MemLibFs(), '/cache', nowMs: () => 1000);
    const spec =
        'url:https://cdn.openttd.org/openttd-releases/15.3/openttd-15.3-windows-win64.zip#61c0a6a43d81008c7ff4330fb56351bbf66a980cdad041f1d0e08b51f2eeb34c';
    final asset = await resolver.resolve(spec);
    expect(asset.size, 11250350);
    expect(asset.name, 'openttd-15.3-windows-win64.zip');
    expect(asset.release, 'v15.3');
    expect(tr.calls.length, 2);
    expect(tr.calls[0].$2, isTrue);
    expect(tr.calls[1].$2, isFalse);
    expect(tr.calls[1].$3['range'], 'bytes=0-0');
  });

  test('every shipped gamedownloader client resolves to a valid non-exe https source page URL', () {
    final dir = Directory('${Directory.current.path}/../../data/gamedownloader');
    final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.yml')).toList()..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);
    for (final os in const ['windows', 'linux']) {
      for (final f in files) {
        final name = f.uri.pathSegments.last;
        final clients = parseManifests(f.readAsStringSync(), name, os).where((c) => c.supported).toList();
        for (final c in clients) {
          final page = c.client?.page ?? (c.steamApp > 0 ? c.storePage : specPage(c.source));
          expect(page, isNotNull, reason: '$os / $name / ${c.name}');
          expect(page, startsWith('https://'), reason: '$os / $name / ${c.name}');
          expect(page!.endsWith('.exe') || page.endsWith('.zip') || page.endsWith('.7z'), isFalse, reason: '$os / $name / ${c.name}: $page');
        }
      }
    }
  });

  test('ReleaseResolver follows 301 redirects strictly within https://api.github.com and refuses cross-host redirects', () async {
    const body = '{"tag_name":"v3.0.1","published_at":"2026-01-02T00:00:00Z","assets":[{"name":"ioquakelive-windows-x64.zip","size":1234,"browser_download_url":"https://github.com/foressssst/quakezero/releases/download/v3.0.1/ioquakelive-windows-x64.zip","digest":"sha256:d5de5752890a3dce6f9d3cf6b9cd5df4de49ff12264304300fcfd102a7c7a8f8"}]}';
    final tr = _MapTransport({
      'https://api.github.com/repos/foressssst/ioquakezero/releases/tags/v3.0.1': () => DownloadResponse(
        301,
        const {'location': 'https://api.github.com/repositories/1458256541/releases/tags/v3.0.1'},
        const Stream<List<int>>.empty(),
      ),
      'https://api.github.com/repositories/1458256541/releases/tags/v3.0.1': () => DownloadResponse(
        200,
        const {'content-type': 'application/json'},
        Stream<List<int>>.value(utf8.encode(body)),
      ),
    });
    final resolver = ReleaseResolver(tr, MemLibFs(), '/cache', nowMs: () => 1000);
    final asset = await resolver.resolve('github:foressssst/ioquakezero/ioquakelive-windows-x64.zip@v3.0.1');
    expect(asset.name, 'ioquakelive-windows-x64.zip');
    expect(asset.size, 1234);
    expect(asset.release, 'v3.0.1');
    expect(tr.asked, [
      'https://api.github.com/repos/foressssst/ioquakezero/releases/tags/v3.0.1',
      'https://api.github.com/repositories/1458256541/releases/tags/v3.0.1',
    ]);

    final evil = _MapTransport({
      'https://api.github.com/repos/o/r/releases/latest': () => DownloadResponse(
        301,
        const {'location': 'https://evil.example.test/releases/latest'},
        const Stream<List<int>>.empty(),
      ),
    });
    final evilResolver = ReleaseResolver(evil, MemLibFs(), '/cache', nowMs: () => 1000);
    await expectLater(
      evilResolver.resolve('github:o/r/a.zip'),
      throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'GitHub redirected outside api.github.com.')),
    );
    expect(evil.asked, ['https://api.github.com/repos/o/r/releases/latest']);

    final loop = _MapTransport({
      'https://api.github.com/repos/o/loop/releases/latest': () => DownloadResponse(
        301,
        const {'location': 'https://api.github.com/repos/o/loop/releases/latest'},
        const Stream<List<int>>.empty(),
      ),
    });
    final loopResolver = ReleaseResolver(loop, MemLibFs(), '/cache', nowMs: () => 1000);
    await expectLater(
      loopResolver.resolve('github:o/loop/a.zip'),
      throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'GitHub answered 301.')),
    );
    expect(loop.asked.length, 4);
  });
}
