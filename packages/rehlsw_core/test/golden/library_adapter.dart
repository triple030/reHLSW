/// Adapter of area 08-library: entries, titles, versions, recognition, Steam, manifests, downloads, icons, redistributables.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'catalog_adapter.dart' show shippedCatalog;
import 'pe_build.dart';
import 'runner.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('extra check failed: $what');
}

/// Pixels of a PNG (8 bit RGBA, filter 0 rows, as the test icons and encodePng write them).
(int, int, Uint8List) decodePng(Uint8List png) {
  final bd = ByteData.sublistView(png);
  var p = 8, w = 0, h = 0;
  final idat = BytesBuilder();
  while (p + 8 <= png.length) {
    final len = bd.getUint32(p);
    final type = String.fromCharCodes(png.sublist(p + 4, p + 8));
    if (type == 'IHDR') {
      w = bd.getUint32(p + 8);
      h = bd.getUint32(p + 12);
    } else if (type == 'IDAT') {
      idat.add(png.sublist(p + 8, p + 8 + len));
    }
    p += 12 + len;
  }
  final raw = Uint8List.fromList(ZLibCodec().decode(idat.takeBytes()));
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    if (raw[y * (w * 4 + 1)] != 0) throw StateError('filter');
    out.setRange(y * w * 4, (y + 1) * w * 4, raw, y * (w * 4 + 1) + 1);
  }
  return (w, h, out);
}

String centre(ProgramIcon i) {
  final (w, h, px) = decodePng(i.png);
  final o = 4 * ((h ~/ 2) * w + w ~/ 2);
  String hx(int v) => v.toRadixString(16).toUpperCase().padLeft(2, '0');
  return '#${hx(px[o])}${hx(px[o + 1])}${hx(px[o + 2])} alpha ${px[o + 3]}';
}

Uint8List iconFile(String name) => File('${repoRoot().path}/packages/rehlsw_core/test/fixtures/iconexe/$name.ico').readAsBytesSync();

/// A file with only a version resource string, as the oracle wrote them.
Uint8List versionExe(String version) {
  final b = BytesBuilder()..add(Uint8List(64));
  for (final c in 'FileVersion\x00'.codeUnits) {
    b.add([c, 0]);
  }
  while (b.length % 4 != 0) {
    b.addByte(0);
  }
  for (final c in '$version\x00'.codeUnits) {
    b.add([c, 0]);
  }
  return b.takeBytes();
}

/// HTTP served from memory: path -> handler; redirects and ranges as a server sends them.
class MemTransport implements DownloadTransport {
  MemTransport(this.routes);
  final Map<String, DownloadResponse Function(Map<String, String> headers)> routes;
  final List<String> asked = [];
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    asked.add(url);
    final r = routes[url];
    return r?.call(headers);
  }
}

DownloadResponse answer(int status, List<int> body, {Map<String, String> headers = const {}, bool sizeHeader = true}) =>
    DownloadResponse(status, {if (sizeHeader) 'content-length': '${body.length}', ...headers}, Stream.value(body));

class LibraryAdapter extends AreaAdapter {
  @override
  String get area => '08-library';

  @override
  String? skipReason(GoldenCase c) => c.id == 'redist-trust' && !Platform.isWindows
      ? 'needs Windows (WinVerifyTrust)'
      : c.id == 'redist-trust' && !File(r'C:\Program Files\dotnet\dotnet.exe').existsSync()
          ? 'needs the signed sample dotnet.exe'
          : null;

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    if (c.id == 'pe-icon') {
      // fix G20: the largest entry up to 64 px whatever the order (hand case pe-icon-order)
      ((e! as Map)['icons'] as List)[1] = {'program': 'big-first', 'extracted': true, 'width': 48, 'height': 48, 'centerPixel': '#0000FF alpha 255'};
    }
    if (c.id == 'manifests-shipped') {
      // Join fix: Doom 3 client password uses +set password instead of server cvar +g_password.
      for (final m in ((e! as Map)['manifests'] as List).cast<Map<String, Object?>>()) {
        if (m['file'] == 'doom3.yml') {
          for (final os in const ['windows', 'linux']) {
            for (final cl in (m[os]! as List).cast<Map<String, Object?>>()) {
              if (cl['connect'] == '+g_password <PASSWORD> +connect <ADDRPORT>') {
                cl['connect'] = '+set password <PASSWORD> +connect <ADDRPORT>';
              }
            }
          }
        }
      }
    }
    return e;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final cat = shippedCatalog();
    final inp = c.input is Map ? c.inputMap : const <String, Object?>{};
    switch (c.id) {
      case 'client-update-offer':
        return _offers(inp);
      case 'client-update-origin':
        return {'origins': [for (final s in (inp['specs']! as List).cast<String>()) specOrigin(s)]};
      case 'download-specs':
        final hosts = (inp['allowedDirectHosts']! as List).cast<String>();
        _check(hosts.join(',') == directHosts.join(','), 'allowed hosts');
        return {
          'specs': [
            for (final u in (inp['urls']! as List).cast<Map<String, Object?>>())
              fetchSpecFromUrl(u['url']! as String, sha256: u['sha256']! as String, md5: u['md5']! as String)
          ]
        };
      case 'download-transport':
        return _transport(c);
      case 'extra-names':
        return {'allowed': [for (final n in (inp['entries']! as List).cast<String>()) extraNameOk(n)]};
      case 'extra-paths':
        return _paths(inp);
      case 'goldsrc-version':
        return _gold(cat);
      case 'library-entry':
        return _entry();
      case 'manifest-checks':
        return _manifestChecks();
      case 'manifests-shipped':
        return _shipped();
      case 'pe-icon':
        return _peIcon();
      case 'pe-icon-order':
        final i = extractPeIcon(buildPe(iconFile('big-first')))!;
        return {'width': i.width, 'height': i.height, 'centerPixel': centre(i)};
      case 'recognize-program':
        final f = GameFinder(cat, MemLibFs());
        return {'games': [for (final p in (inp['paths']! as List).cast<String>()) f.defForExe(p)?.key]};
      case 'redist-catalog':
        final m = readRedistCatalog(File('${repoRoot().path}/data/redist/redist.yml').readAsStringSync());
        final keys = m.keys.toList()..sort();
        _check(readRedistCatalog('evil:\n  name: x\n  url: http://evil.example/a.exe\n  sha256: ${'a' * 64}\n  size: 1\n  signer: x\n  check: a.dll\n').isEmpty,
            'http and foreign hosts refused');
        return {
          'entries': [
            for (final k in keys)
              {
                'key': k,
                'name': m[k]!.name,
                'url': m[k]!.url,
                'size': m[k]!.size,
                'sha256': m[k]!.sha256,
                'signer': m[k]!.signer,
                'check': m[k]!.check,
                'zipFile': m[k]!.zipFile,
                'unpack': m[k]!.unpack,
              }
          ]
        };
      case 'redist-present':
        return _present(inp);
      case 'redist-trust':
        return _trust();
      case 'shown-titles':
        return _titles(inp);
      case 'games-list-rows':
        return _listRows(inp);
      case 'version-notes':
        return _listRows(inp, choose: true);
      case 'starts-using-steam':
        return {'belowSteamApps': [for (final p in (inp['programs']! as List).cast<String>()) inSteamApps(p)]};
      case 'steam-libraries':
        return _steam(inp);
      case 'steam-run-urls':
        return {
          'urls': [for (final x in (inp['calls']! as List).cast<Map<String, Object?>>()) steamGameUrl(x['app']! as int, x['options']! as String)],
          'goldSrcModApps': goldSrcApps,
        };
      case 'uninstall-marker':
        return _uninstall();
      case 'version-ini':
        final fs = MemLibFs();
        final v = GameVersions(fs);
        String put(String name, String text) {
          fs.put('C:/v/$name', utf8.encode(text));
          return 'C:/v/$name';
        }

        return {
          'fromBuild': [for (final t in (inp['buildIni']! as List).cast<String>()) v.fromBuild(put('Build.ini', t))],
          'fromManifest': [for (final t in (inp['manifestIni']! as List).cast<String>()) v.fromManifest(put('Manifest.ini', t))],
          'missingFile': v.fromBuild('C:/none/Build.ini'),
        };
      case 'version-rules':
        return _versionRules();
    }
    return 'NO ADAPTER for case ${c.id}';
  }

  Future<Object?> _offers(Map<String, Object?> inp) async {
    final out = <Object?>[];
    for (final x in (inp['cases']! as List).cast<Map<String, Object?>>()) {
      final installed = x['installed']! as String;
      Future<ReleaseAsset> resolve(String spec) async =>
          ReleaseAsset(url: 'https://github.com/x', size: 1, sha256: (x['newestSha'] as String?) ?? '', release: (x['newestRelease'] as String?) ?? '', name: 'a.zip');
      final o = await clientOfferFor(installed, (x['installedRelease'] as String?) ?? '', (x['installedSha'] as String?) ?? '',
          ((x['shippedSpecs'] as List?) ?? const []).cast<String>(), resolve);
      final pinned = installed.contains('@') || installed.startsWith('url:');
      out.add(o == null ? false : (pinned ? o.spec : true));
    }
    // the schedule: once an hour unless forced, 3 at a time, 40 s per look
    var now = 0;
    var running = 0, most = 0;
    final u = ClientUpdates(
        nowMs: () => now,
        resolve: (s) async {
          running++;
          if (running > most) most = running;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          running--;
          return const ReleaseAsset(url: 'https://github.com/x', size: 1, sha256: 'bb', name: 'a');
        });
    final list = [for (var i = 0; i < 10; i++) ClientCheck('$i', 'github:o/r$i/a.zip', '', 'aa', const [])];
    _check(await u.check(list) && u.found.length == 10 && u.maxRunning == 3 && most == 3, '3 at a time');
    now = 59 * 60000;
    _check(!await u.check(list), 'not again within the hour');
    _check(await u.check(list, force: true), 'forced');
    now = 2 * 3600000;
    _check(await u.check(list), 'after an hour');
    final slow = ClientUpdates(nowMs: () => 0, lookupMs: 20, resolve: (s) => Completer<ReleaseAsset>().future);
    _check(await slow.check(list.take(1).toList()) && slow.found.isEmpty, 'a look that does not end is bounded');
    return {'offered': out, 'checks': 'at most once an hour (unless forced), 3 at a time, 40 s per lookup, never on the UI thread'};
  }

  Future<Object?> _transport(GoldenCase c) async {
    final body = utf8.encode('client archive bytes');
    // the real transport against a local HTTP server (the program only reaches GitHub and the allowed hosts)
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var bigBodyRead = false;
    srv.listen((rq) async {
      final p = rq.uri.path;
      final rs = rq.response;
      try {
        if (p == '/ok') {
          final range = rq.headers.value('range');
          if (range != null) {
            final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
            final a = int.parse(m.group(1)!), b = int.parse(m.group(2)!);
            rs.statusCode = 206;
            rs.add(body.sublist(a, b + 1));
          } else {
            rs.add(body);
          }
        } else if (p == '/more') {
          rs.statusCode = 206;
          rs.add(body);
        } else if (p == '/big') {
          rs.contentLength = maxDownloadBytes + 1; // the cap of G29 (2000 MB)
          rs.add([0]);
          await rs.flush();
          bigBodyRead = true;
          await Future<void>.delayed(const Duration(seconds: 2));
          (await rs.detachSocket(writeHeaders: false)).destroy();
          return;
        } else if (p.startsWith('/r')) {
          final n = int.parse(p.substring(2));
          rs.statusCode = 302;
          rs.headers.set('location', n <= 1 ? '/ok' : '/r${n - 1}');
        } else {
          rs.statusCode = 404;
        }
        await rs.close();
      } on Object {
        // client went away
      }
    });
    final base = 'http://127.0.0.1:${srv.port}';
    final d = Downloader(IoDownloadTransport());
    Future<Map<String, Object?>> opened(String path) async {
      try {
        final r = await d.open('$base$path');
        if (r == null) return {'error': 'no connection'};
        return {'status': r.status, 'body': utf8.decode(await Downloader.readAll(r, 1 << 20))};
      } on DownloadRefused catch (e) {
        return {'error': 'InvalidDataException: ${e.message}'};
      }
    }

    String? txt(Uint8List? b) => b == null ? null : utf8.decode(b);
    final res = <String, Object?>{};
    try {
      res['opened'] = {
        'ok': await opened('/ok'),
        'biggerThanAllowed': await opened('/big'),
        'fiveRedirects': await opened('/r5'),
        'sixRedirects': await opened('/r6'),
        'notFound': await opened('/missing'),
      };
      _check(bigBodyRead, 'the big file sent its header');
      final mem = MemTransport({'https://x/a': (h) => answer(206, body)});
      res['ranges'] = {
        'exact': txt(await d.range('$base/ok', 7, 13)),
        'serverSendsMore': txt(await d.range('$base/more', 7, 13)),
        'serverIgnoresRange': txt(await Downloader(MemTransport({'$base/ok': (h) => answer(200, body)})).range('$base/ok', 7, 13)),
        'overFourMegabytes': txt(await Downloader(mem).range('https://x/a', 0, 4 * 1024 * 1024)),
      };
      _check(mem.asked.isEmpty, 'a part over 4 MB is not asked');
      // https never goes to http on a redirect
      final down = Downloader(MemTransport({
        'https://a.example/f': (h) => answer(302, const [], headers: {'location': 'http://a.example/f'}),
      }));
      var refused = false;
      try {
        await down.open('https://a.example/f');
      } on DownloadRefused {
        refused = true;
      }
      _check(refused, 'https to http refused');
      // no length header: counted while reading
      var counted = false;
      try {
        final r = await Downloader(MemTransport({'https://a/f': (h) => answer(200, Uint8List(100), sizeHeader: false)}), maxBytes: 50).open('https://a/f');
        await Downloader.readAll(r!, 50);
      } on DownloadRefused {
        counted = true;
      }
      _check(counted, 'size counted while reading');
    } finally {
      await srv.close(force: true);
    }
    final h = DownloadHash()..add(body);
    h.close();
    String got(String g) => g == h.sha256 ? 'sha256 of the file' : g == h.md5 ? 'md5 of the file' : g;
    Map<String, Object?> v(String sha, String md5) {
      final (check, g) = verifyDigest(h.sha256, h.md5, ReleaseAsset(url: '', size: body.length, sha256: sha, md5: md5, name: 'a'));
      return {'check': check, 'got': got(g)};
    }

    _check(h.sha256 == sha256Hex(body), 'hasher in parts');
    res['verified'] = {
      'sha256Right': v(h.sha256, ''),
      'sha256Wrong': v('0' * 64, ''),
      'md5Right': v('', h.md5),
      'md5Wrong': v('', '0' * 32),
      'sha256WinsOverMd5': v('0' * 64, h.md5),
      'none': v('', ''),
    };
    final fs = MemLibFs()
      ..put(r'C:\G\Busy\x.txt', [1])
      ..put(r'C:\G\Mine\.rehlsw-game', utf8.encode('quake3'))
      ..put(r'C:\G\Mine\baseq3\pak0.pk3', [1]);
    res['targets'] = {
      'empty': checkInstallTarget(fs, '', 'Quake3'),
      'relative': checkInstallTarget(fs, r'Games\x', 'Quake3'),
      'foreignFiles': checkInstallTarget(fs, r'C:\G', 'Busy'),
      'ownMarker': checkInstallTarget(fs, r'C:\G', 'Mine'),
      'fresh': checkInstallTarget(fs, r'C:\G', 'Fresh'),
    };
    return res;
  }

  Object? _paths(Map<String, Object?> inp) {
    ClientItem item(String what) => switch (what) {
          'strip 1' => ClientItem(name: 'x', strip: 1),
          'strip deeper than the entry' => ClientItem(name: 'x', strip: 2),
          'into' => ClientItem(name: 'x', into: 'ioquake3/'),
          'only a folder' || 'only a folder, inside' => ClientItem(name: 'x', only: const ['baseq3/']),
          'only a file, spelling of the manifest' => ClientItem(name: 'x', only: const ['id1/PAK0.PAK']),
          'flatten' => ClientItem(name: 'x', flatten: true),
          _ => ClientItem(name: 'x'),
        };
    _check(placeEntry(ClientItem(name: 'x'), '../evil.pk3') == null && placeEntry(ClientItem(name: 'x', into: 'a/'), 'b/../../x.pk3') == null && !safeRelative('../evil.pk3') && !safeRelative('a//b'), 'unsafe places caught later');
    return {
      'placed': [
        for (final e in (inp['entries']! as List).cast<Map<String, Object?>>())
          {'what': e['what'], 'place': placeEntry(item(e['what']! as String), e['entry']! as String, allowPrograms: e['allowPrograms']! as bool)}
      ]
    };
  }

  Object? _gold(Catalog cat) {
    final fs = MemLibFs()
      ..put(r'C:\gsv\steam\hl.exe', versionExe('1, 1, 1, 1'))
      ..put(r'C:\gsv\steam\valve\steam.inf', utf8.encode('PatchVersion=1.1.2.2\nProductName=valve\n'))
      ..put(r'C:\gsv\cs\cstrike.exe', versionExe('1, 0, 0, 5'))
      ..put(r'C:\gsv\hl\hl.exe', versionExe('1, 0, 0, 5'))
      ..put(r'C:\gsv\cs2\cstrike.exe', versionExe('1, 0, 0, 3'))
      ..put(r'C:\gsv\won\hl.exe', versionExe('1, 1, 1, 0'))
      ..put(r'C:\gsv\inf\hl.exe', [0, 1, 2])
      ..put(r'C:\gsv\inf\sierra.inf', utf8.encode('Version=1.0.0.0\nPatchVersion=1.0.1.6\n'));
    final v = GameVersions(fs, catalog: cat);
    final exes = [r'C:\gsv\steam\hl.exe', r'C:\gsv\cs\cstrike.exe', r'C:\gsv\hl\hl.exe', r'C:\gsv\cs2\cstrike.exe', r'C:\gsv\won\hl.exe'];
    _check(v.goldVersionOf(r'C:\gsv\inf\hl.exe') == '1.0.1.6', 'sierra.inf PatchVersion');
    _check(v.protocolOfGame('1.1.1.0', r'C:\gsv\steam\hl.exe') == 46, 'set by hand wins');
    _check(v.protocolOfExe(r'D:\Steam\steamapps\common\Half-Life\hl.exe') == 48, 'Steam install is 48');
    return {
      'results': [for (final e in exes) {'version': v.goldVersionOf(e), 'protocol': v.protocolOfExe(e)}]
    };
  }

  Object? _entry() {
    final e = LibraryEntry(id: '00000000-0000-0000-0000-000000000001', installedOn: DateTime(2026, 11, 20, 18));
    final fs = MemLibFs();
    final lib = Library(fs, r'C:\data')..entries.add(e..title = 'Quake 3 Arena');
    lib.save();
    final again = Library(fs, r'C:\data')..load();
    _check(again.entries.single.title == 'Quake 3 Arena' && jsonEncode(again.entries.single.toJson()) == jsonEncode(e.toJson()), 'save and load');
    fs.put(r'C:\data\library.json', utf8.encode('[{"Id":"x"},{"Id":"00000000-0000-0000-0000-000000000002","Title":${jsonEncode('t' * 5000)},"SteamAppId":-5}, 7]'));
    again.load();
    _check(again.entries.length == 1 && again.entries.single.title.length == 200 && again.entries.single.steamAppId == 0, 'hostile file bounded');
    fs.put(r'C:\data\library.json', utf8.encode('{broken'));
    again.load();
    _check(again.entries.isEmpty, 'broken file: empty list');
    final copy = e.duplicate('00000000-0000-0000-0000-000000000003');
    _check(copy.title == 'Quake 3 Arena (copy)' && copy.id.endsWith('3'), 'duplicate');
    e.title = '';
    return {'json': e.toJson()};
  }

  static const String _shaB = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  static const String _ok =
      'game: quake3\nname: Test\nexe: test.exe\nitems:\n  - name: Client\n    url: https://github.com/owner/repo/releases/download/v1.0/client.zip\n    sha256: $_shaB\n    required: yes\n';

  Object? _manifestChecks() {
    final bad = <(String, String)>[
      ('valid minimal', _ok),
      ('no required item', _ok.replaceAll('    required: yes\n', '')),
      ('two required items', '$_ok  - name: Second\n    url: https://github.com/owner/repo/releases/download/v1.0/b.zip\n    sha256: $_shaB\n    required: yes\n'),
      ('http url', _ok.replaceAll('https://github.com', 'http://github.com')),
      ('foreign host', _ok.replaceAll('https://github.com/owner/repo/releases/download/v1.0/client.zip', 'https://evil.example/client.zip')),
      (
        'direct host without checksum',
        _ok
            .replaceAll('https://github.com/owner/repo/releases/download/v1.0/client.zip', 'https://files.ioquake3.org/client.zip')
            .replaceAll('    sha256: $_shaB\n', ''),
      ),
      (
        'direct host with sha256',
        _ok
            .replaceAll('https://github.com/owner/repo/releases/download/v1.0/client.zip', 'https://files.ioquake3.org/client.zip')
            .replaceAll('    sha256: $_shaB\n', '    sha256: ${'a' * 64}\n')
      ),
      ('bad sha256', _ok.replaceAll('    sha256: $_shaB\n', '    sha256: xyz\n')),
      ('exe with path', _ok.replaceAll('exe: test.exe', r'exe: ..\evil.exe')),
      ('connect without ADDRPORT', '${_ok}connect: +connect\n'),
      ('connect with ADDRPORT', '${_ok}connect: +connect <ADDRPORT>\n'),
      ('options not starting with dash', '${_ok}options: rm -rf\n'),
      ('bad game key', _ok.replaceAll('game: quake3', 'game: ../q3')),
      ('only path with ..', '$_ok    only:\n      - ../x/\n'),
      ('41 items', _ok + [for (var i = 0; i < 40; i++) '  - name: E$i\n    url: https://github.com/owner/repo/releases/download/v1.0/e$i.zip\n    sha256: $_shaB\n'].join()),
      ('over 64 KB', '$_ok# ${'x' * (66 * 1024)}\n'),
      ('not a map', '- a\n- b\n'),
      ('steam app', 'game: quake3\nname: On Steam\nsteam: 2200\n'),
      ('preset prefix wrong', '${_ok}preset-prefix: exec\n'),
      ('manual item without allowed page', '$_ok  - name: Manual\n    manual: yes\n    page: https://evil.example/x\n'),
    ];
    // static pin and installer/archive hardening checks
    _check(checkManifest(_ok.replaceAll('    sha256: $_shaB\n', '    sha256: github\n'), 'x.yml') != null, 'sha256: github rejected');
    _check(checkManifest(_ok.replaceAll('    sha256: $_shaB\n', ''), 'x.yml') != null, 'missing sha256 rejected');
    _check(checkManifest(_ok.replaceAll('/releases/download/v1.0/', '/releases/latest/download/'), 'x.yml') != null, 'latest url rejected');
    for (final tag in const ['continuous', 'nightly', 'latest', 'latest-build']) {
      _check(checkManifest(_ok.replaceAll('/releases/download/v1.0/', '/releases/download/$tag/'), 'x.yml') != null, 'rolling tag $tag rejected');
    }
    _check(checkManifest(_ok.replaceAll('client.zip', 'client.7z'), 'x.yml') != null, '.7z rejected');
    _check(checkManifest('${_ok}    installer: yes\n', 'x.yml') != null, 'installer: yes rejected');
    // a client field wins over the file level; at most 12 clients
    final two = parseManifests(
        'game: quake3\nname: Base\nexe: a.exe\nclients:\n  - name: One\n    items:\n      - name: C\n        url: https://github.com/o/r/releases/download/v1.0/c.zip\n        sha256: $_shaB\n        required: yes\n  - name: Two\n    exe: b.exe\n    items:\n      - name: C\n        url: https://github.com/o/r/releases/download/v1.0/d.zip\n        sha256: $_shaB\n        required: yes\nextras:\n  - name: E\n    url: https://github.com/o/r/releases/download/v1.0/e.zip\n    sha256: $_shaB\n',
        'x.yml',
        'windows');
    _check(two.length == 2 && two[0].exe == 'a.exe' && two[1].exe == 'b.exe' && two[1].extras.length == 1 && two[1].name == 'Two', 'clients and extras');
    final thirteen = 'game: quake3\nclients:\n${[for (var i = 0; i < 13; i++) '  - name: C$i\n'].join()}';
    _check(checkManifest(thirteen, 'x.yml') == 'Too many clients.', '12 clients');
    return {
      'results': [for (final (w, t) in bad) {'what': w, 'check': checkManifest(t, 'test.yml')}]
    };
  }

  Object? _shipped() {
    final dir = Directory('${repoRoot().path}/data/gamedownloader');
    final files = [for (final f in dir.listSync().whereType<File>()) if (f.path.endsWith('.yml')) f]..sort((a, b) => a.path.compareTo(b.path));
    Object sum(String text, String name, String os) {
      try {
        return [
          for (final m in parseManifests(text, name, os))
            {
              'name': m.name,
              'games': m.games,
              'supported': m.supported,
              'exe': m.exe,
              'connect': m.connect,
              'servers': m.servers,
              'steamApp': m.steamApp,
              'client': m.client?.spec,
              'extras': m.extras.length,
            }
        ];
      } on Object catch (e) {
        return 'error: $e';
      }
    }

    // Shipped manifests are read-only: same-name user files (broken or valid) never override them.
    final src = _MapSource({for (final f in files) pname(f.path): f.readAsStringSync()}, own: {'quake3.yml': 'game: [broken'});
    final problems = <String>[];
    final all = loadManifests(src, 'windows', problems: problems);
    _check(problems.isEmpty && clientsFor(all, 'quake3').isNotEmpty, 'broken same-name own file ignored');
    final own = loadManifests(_MapSource(src.files, own: {'quake3.yml': '${_ok.replaceAll('name: Test', 'name: Mine')}order: 0\n'}), 'windows');
    _check(!clientsFor(own, 'quake3').any((m) => m.name == 'Mine') && clientsFor(own, 'quake3').any((m) => m.name == 'ioquake3'), 'valid same-name own file ignored');
    return {
      'manifests': [
        for (final f in files)
          {
            'file': pname(f.path),
            'check': checkManifest(f.readAsStringSync(), pname(f.path)),
            'windows': sum(f.readAsStringSync(), pname(f.path), 'windows'),
            'linux': sum(f.readAsStringSync(), pname(f.path), 'linux'),
          }
      ]
    };
  }

  Object? _peIcon() {
    final icons = [
      for (final n in ['small-first', 'big-first', 'dib-only'])
        () {
          final i = extractPeIcon(buildPe(iconFile(n)));
          return i == null
              ? {'program': n, 'extracted': false}
              : {'program': n, 'extracted': true, 'width': i.width, 'height': i.height, 'centerPixel': centre(i)};
        }()
    ];
    final prog = buildPe(iconFile('small-first'));
    _check(extractPeIcon(buildPe(null)) == null, 'a program without icons');
    _check(chooseIconEntry(const [(256, 32, 1), (128, 32, 2)]) == 2 && chooseIconEntry(const [(32, 8, 1), (32, 32, 2), (16, 32, 3)]) == 2, 'choice rules');
    return {
      'icons': icons,
      'textFile': extractPeIcon(Uint8List.fromList(utf8.encode('just text ' * 100))) != null,
      'cutProgram': extractPeIcon(prog.sublist(0, 4096)) != null,
      'missingFile': (MemLibFs().read('C:/none.exe', max: maxPeIconFile)) != null,
    };
  }

  Object? _present(Map<String, Object?> inp) {
    final fs = MemLibFs();
    for (final f in (inp['files']! as List).cast<String>()) {
      fs.put('C:/R/$f', const [0]);
    }
    final ch = RedistCheck(fs, systemDir: 'C:/R/sys', sxsDir: 'C:/R/WinSxS');
    final cat = readRedistCatalog(File('${repoRoot().path}/data/redist/redist.yml').readAsStringSync());
    _check(ch.missing(cat, ['openal', 'vcrun2005', 'directx9'], 'C:/R/game').map((e) => e.key).join(',') == 'directx9', 'missing');
    _check(RedistCheck(fs, systemDir: '', sxsDir: '', windows: false).missing(cat, ['directx9'], '').isEmpty, 'none elsewhere');
    return {'found': [for (final i in (inp['items']! as List).cast<String>()) ch.found(i, 'C:/R/game')]};
  }

  Object? _trust() {
    final dir = Directory.systemTemp.createTempSync('rehlsw_trust_');
    try {
      final signed = '${dir.path}\\signed.exe', tampered = '${dir.path}\\tampered.exe', unsigned = '${dir.path}\\unsigned.exe';
      File(r'C:\Program Files\dotnet\dotnet.exe').copySync(signed);
      final b = File(signed).readAsBytesSync();
      b[b.length ~/ 2] ^= 0xFF;
      File(tampered).writeAsBytesSync(b);
      File(unsigned).writeAsBytesSync(buildPe(iconFile('dib-only')));
      final t = WinInstallerTrust();
      final name = t.signerName(signed);
      final held = '${dir.path}\\held.exe';
      File(held).writeAsBytesSync(utf8.encode('installer bytes'));
      final h = t.hold(held, sha256Hex(utf8.encode('installer bytes')));
      String attempt(void Function() f) {
        try {
          f();
          return 'allowed';
        } on FileSystemException {
          return 'refused (IOException)';
        }
      }

      final whileHeld = {
        'held': h != null,
        'write': attempt(() => File(held).writeAsBytesSync([1])),
        'delete': attempt(() => File(held).deleteSync()),
        'rename': attempt(() => File(held).renameSync('$held.x')),
        'read': attempt(() => File(held).readAsBytesSync()),
      };
      h?.release();
      _check(attempt(() => File(held).writeAsBytesSync([1])) == 'allowed', 'released');
      return {
        'trust': {
          'signedRightSigner': t.check(signed, name),
          'signedOtherSigner': t.check(signed, 'Creative Labs Inc') != null,
          'tampered': t.check(tampered, name) != null,
          'unsigned': t.check(unsigned, name) != null,
          'signerName': name,
        },
        'reasons': [t.check(signed, 'Creative Labs Inc'), t.check(tampered, name), t.check(unsigned, name)],
        'whileHeld': whileHeld,
        'wrongChecksumHeld': t.hold(held, '0' * 64) != null,
        'missingHeld': t.hold('${dir.path}\\missing.exe', null) != null,
      };
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } on Object {
        // left for the system
      }
    }
  }

  Object? _listRows(Map<String, Object?> inp, {bool choose = false}) {
    var n = 0;
    final lib = Library(MemLibFs(), 'C:/d');
    for (final x in (inp['entries']! as List).cast<Map<String, Object?>>()) {
      lib.entries.add(LibraryEntry(id: '00000000-0000-0000-0000-${(++n).toString().padLeft(12, '0')}')
        ..title = x['title']! as String
        ..gameKey = x['gameKey']! as String
        ..exePath = (x['exe'] as String?) ?? ''
        ..launchOptions = (x['options'] as String?) ?? ''
        ..steamAppId = (x['steamApp'] as int?) ?? 0
        ..buildVersion = x['build'] as String?
        ..customVersion = (x['custom'] as String?) ?? ''
        ..clientName = (x['client'] as String?) ?? ''
        ..listed = x['listed'] as bool?);
    }
    String line(String title, String note) => note.isEmpty ? title : '$title | $note';
    return {
      'rows': [for (final r in lib.listRows()) line(r.title, r.note)],
      // 07 J14, 08 G6e: Choose a version names each install as the Games list does
      if (choose) 'choose': [for (final e in libraryJoinEntries(lib)) line(e.title, e.note)],
    };
  }

  Object? _titles(Map<String, Object?> inp) {
    var n = 0;
    LibraryEntry g(String t) => LibraryEntry(id: '00000000-0000-0000-0000-${(++n).toString().padLeft(12, '0')}')..title = t;
    final lib = Library(MemLibFs(), 'C:/d');
    final titles = (inp['titles']! as List).cast<String>();
    final won = g('Half-Life (WON 1.1.1.0)'), steam = g('Half-Life (Steam)'), q = g('Quake 3 Arena');
    final shown = [won, steam, q];
    final renamed = g('Half-Life (WON 1.1.1.0)');
    lib.aliases[renamed.id] = 'My HL (WON)';
    _check(lib.shownTitle(renamed) == 'My HL (WON)' && lib.versionNote(renamed, [...shown, renamed]) == '', 'a renamed entry keeps its name');
    final retail = g('Counter-Strike 1.5 retail (WON 1.1.1.0)');
    _check(lib.versionNote(retail, [retail]) == 'WON 1.1.1.0 retail', 'retail note always');
    return {
      'shown': [for (final t in titles) lib.shownTitle(g(t))],
      'notes': [for (final e in shown) lib.versionNote(e, shown)],
      'aloneNote': lib.versionNote(won, [won]),
    };
  }

  Object? _steam(Map<String, Object?> inp) {
    const root = r'C:\S\steam', lib2 = r'D:\L2';
    final fs = MemLibFs()
      ..mkdirs('$root\\steamapps')
      ..mkdirs('$lib2\\steamapps');
    final vdf = (inp['libraryfolders']! as String).replaceAll('<steam>', root.replaceAll(r'\', r'\\')).replaceAll('<lib2>', lib2.replaceAll(r'\', r'\\'));
    fs.put('$root\\steamapps\\libraryfolders.vdf', utf8.encode(vdf));
    final acf = inp['appmanifest']! as String;
    fs.put('$lib2\\steamapps\\appmanifest_70.acf', utf8.encode(acf));
    fs.put('$lib2\\steamapps\\appmanifest_10.acf', utf8.encode(acf.replaceAll('"70"', '"10"').replaceAll('"4"', '"2"')));
    fs.put('$lib2\\steamapps\\appmanifest_20.acf', utf8.encode(acf.replaceAll('"70"', '"20"').replaceAll('"Half-Life"', r'"..\x"')));
    final s = SteamLibrary(fs, registry: MapRegistry({r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': root}));
    _check(s.root() == root, 'root from the registry');
    final apps = s.installed();
    _check(apps.length == 1 && apps.single.id == 70 && apps.single.dir == r'D:\L2\steamapps\common\Half-Life', 'installed apps (bit 4, plain installdir)');
    final linux = SteamLibrary(MemLibFs()..mkdirs('/home/u/.local/share/Steam/steamapps'), home: '/home/u', windows: false);
    _check(linux.root() == '/home/u/.local/share/Steam', 'Linux folder');
    return {
      'libraries': [for (final l in s.libraries(root)) l.replaceAll(root, '<steam>').replaceAll(lib2, '<lib2>')],
      'fields': {for (final k in ['appid', 'name', 'StateFlags', 'installdir']) k: acfField(acf, k), 'missing': acfField(acf, 'buildid')},
    };
  }

  Object? _uninstall() {
    final fs = MemLibFs()
      ..put('Games/ioquake3/.rehlsw-game', utf8.encode('quake3'))
      ..put('Games/ioquake3/ioq3.exe', [1])
      ..put('C:/Games/Quake3/quake3.exe', [1]);
    final lib = Library(fs, 'C:/data');
    final a = LibraryEntry(id: '00000000-0000-0000-0000-00000000000a')..path = 'Games/ioquake3';
    final b = LibraryEntry(id: '00000000-0000-0000-0000-00000000000b')
      ..path = 'C:/Games/Quake3'
      ..manual = true;
    lib
      ..add(a)
      ..add(b);
    lib.uninstall(a.id);
    lib.remove(b.id);
    final short = LibraryEntry(id: '00000000-0000-0000-0000-00000000000c')..path = 'C:/x';
    fs.put('C:/x/.rehlsw-game', [1]);
    _check(!lib.folderDeletable(short), 'short paths never');
    fs.put('C:/R/Games/lost/.rehlsw-game', utf8.encode('quake3'));
    _check(lib.lostFolders('C:/R/Games').single == ('C:/R/Games/lost', 'quake3'), 'lost list');
    return {
      'deleted': [for (final p in ['Games/ioquake3', 'C:/Games/Quake3']) if (!fs.dirExists(p) && !fs.exists('$p/ioq3.exe') && !fs.exists('$p/quake3.exe')) p],
      'kept': [for (final p in ['Games/ioquake3', 'C:/Games/Quake3']) if (fs.dirExists(p)) p],
      'libraryEntriesLeft': lib.entries.length,
    };
  }

  Object? _versionRules() {
    final fs = MemLibFs()
      ..put('C:/u4/Build.ini', utf8.encode('[BuildVersion]\nLabel=UT2004_v3374_x\n'))
      ..put('C:/u9/Engine.dll', [...ascii.encode('MZ v475 junk\x00'), for (final c in 'no longer allowed since Unreal Tournament v469\x00'.codeUnits) ...[c, 0]])
      ..put('C:/q/Quake3.exe', latin1.encode('MZ\x00 Q3 1.32 \x00'))
      ..put('C:/qn/Quake3.exe', latin1.encode('nothing'))
      ..put('C:/qb/Quake3.exe', latin1.encode('${'x' * (17 * 1024 * 1024)} Q3 1.32 '));
    final v = GameVersions(fs);
    return {
      'versions': [
        v.detect('ut2004', 'C:/u4/UT2004.exe'),
        v.detect('ut99', 'C:/u9/UnrealTournament.exe'),
        v.detect('quake3', 'C:/q/Quake3.exe'),
        v.detect('quake3', 'C:/qn/Quake3.exe'),
        v.detect('quake3', 'C:/qb/Quake3.exe'),
        v.detect('nogame', 'x.exe'),
      ]
    };
  }
}

class _MapSource implements ManifestSource {
  _MapSource(this.files, {Map<String, String> own = const {}}) : ownFiles = own;
  final Map<String, String> files, ownFiles;
  @override
  List<String> shippedNames() => files.keys.toList();
  @override
  String? shipped(String name) => files[name];
  @override
  String? own(String name) => ownFiles[name];
}
