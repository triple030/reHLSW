/// Security and performance hardening tests for Library uninstall protection, archive extraction, redirects, and SSRF checks.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'library_test.dart' show makeZip;
import 'tar_test.dart' show file;

class _StaticTransport implements DownloadTransport {
  _StaticTransport(this.byUrl);
  final Map<String, Uint8List> byUrl;
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final b = byUrl[url];
    if (b == null) return DownloadResponse(404, const {}, const Stream.empty());
    return DownloadResponse(200, {'content-length': '${b.length}'}, Stream.value(b));
  }
}

class _RedirectTransport implements DownloadTransport {
  _RedirectTransport(this.location);
  final String location;
  int cancels = 0;
  final List<String> asked = [];

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    asked.add(url);
    if (asked.length == 1) {
      return DownloadResponse(302, {'location': location}, const Stream.empty(), cancel: () => cancels++);
    }
    return DownloadResponse(200, const {'content-length': '2'}, Stream.value(const [1, 2]));
  }
}

class _EscapingRealPathFs extends MemLibFs {
  _EscapingRealPathFs(this.escapeSub, this.outsideTarget);
  final String escapeSub;
  final String outsideTarget;

  @override
  String realPath(String path) {
    final norm = pnorm(path);
    if (norm == pnorm(escapeSub) || norm.startsWith('${pnorm(escapeSub)}/')) {
      return outsideTarget;
    }
    return super.realPath(path);
  }
}

void main() {
  group('HIGH #6: shared game folder uninstall protection', () {
    test('duplicated and co-located non-mod entries protect the shared folder until the last one leaves', () async {
      final fs = MemLibFs()
        ..put('C:/Games/ioquake3/$gameMarker', utf8.encode('quake3'))
        ..put('C:/Games/ioquake3/ioquake3.exe', const [0x4D, 0x5A])
        ..put('C:/Games/ioquake3/baseq3/pak0.pk3', const [1, 2, 3]);
      final lib = Library(fs, 'C:/data');
      final orig = LibraryEntry(id: '00000000-0000-4000-8000-000000000001')
        ..title = 'Quake 3 Arena'
        ..path = 'C:/Games/ioquake3'
        ..exePath = 'C:/Games/ioquake3/ioquake3.exe';
      final dup = orig.duplicate('00000000-0000-4000-8000-000000000002')
        ..path = r'C:\Games\IOQUAKE3\'; // different case, slashes, trailing slash
      lib
        ..add(orig)
        ..add(dup);

      expect(lib.folderDeletable(orig), isFalse);
      expect(lib.folderDeletable(dup), isFalse);

      // Uninstalling the duplicate via Library.uninstall keeps folder intact and removes only dup.
      expect(lib.uninstall(dup.id), isNull);
      expect(fs.dirExists('C:/Games/ioquake3'), isTrue);
      expect(fs.exists('C:/Games/ioquake3/ioquake3.exe'), isTrue);
      expect(lib.entries.map((e) => e.id).toList(), [orig.id]);

      // Add another co-located entry and test Uninstaller.uninstall as well.
      final second = orig.duplicate('00000000-0000-4000-8000-000000000003');
      lib.add(second);
      expect(lib.folderDeletable(orig), isFalse);
      expect(await Uninstaller(lib).uninstall(second.id), isNull);
      expect(fs.dirExists('C:/Games/ioquake3'), isTrue);
      expect(lib.entries.map((e) => e.id).toList(), [orig.id]);

      // Now only orig remains: folder becomes deletable and uninstall removes it cleanly.
      expect(lib.folderDeletable(orig), isTrue);
      expect(await Uninstaller(lib).uninstall(orig.id), isNull);
      expect(fs.dirExists('C:/Games/ioquake3'), isFalse);
      expect(lib.entries, isEmpty);
    });

    test('Library.uninstall refuses to delete folder of a manual entry even with a marker', () {
      final fs = MemLibFs()
        ..put('C:/Games/CustomQ3/$gameMarker', utf8.encode('quake3'))
        ..put('C:/Games/CustomQ3/quake3.exe', const [0x4D, 0x5A]);
      final lib = Library(fs, 'C:/data');
      final manual = LibraryEntry(id: '00000000-0000-4000-8000-000000000010')
        ..title = 'Manual Q3'
        ..path = 'C:/Games/CustomQ3'
        ..manual = true;
      lib.add(manual);

      expect(lib.folderDeletable(manual), isFalse);
      expect(lib.uninstall(manual.id), isNull);
      expect(fs.dirExists('C:/Games/CustomQ3'), isTrue);
      expect(fs.exists('C:/Games/CustomQ3/quake3.exe'), isTrue);
      expect(lib.entries, isEmpty);
    });

    test('mod sharing base game folder cannot delete base folder, while base game can uninstall', () async {
      final fs = MemLibFs()
        ..put('C:/Games/Quake3/$gameMarker', utf8.encode('quake3'))
        ..put('C:/Games/Quake3/ioquake3.exe', const [0x4D, 0x5A])
        ..put('C:/Games/Quake3/cpma/pak0.pk3', const [1]);
      final lib = Library(fs, 'C:/data');
      final base = LibraryEntry(id: '00000000-0000-4000-8000-000000000020')
        ..title = 'Quake 3'
        ..path = 'C:/Games/Quake3'
        ..exePath = 'C:/Games/Quake3/ioquake3.exe';
      final mod = LibraryEntry(id: '00000000-0000-4000-8000-000000000021')
        ..title = 'CPMA'
        ..path = 'C:/Games/Quake3'
        ..exePath = 'C:/Games/Quake3/ioquake3.exe'
        ..launchOptions = '+set fs_game cpma';
      lib
        ..add(base)
        ..add(mod);

      expect(lib.folderDeletable(mod), isFalse, reason: 'mod shares folder with base entry');
      expect(lib.folderDeletable(base), isTrue, reason: 'other entry is a mod, not a distinct non-mod install');

      expect(await Uninstaller(lib).uninstall(mod.id), isNull);
      expect(fs.dirExists('C:/Games/Quake3'), isTrue);
      expect(lib.entries.map((e) => e.id).toList(), [base.id]);
    });
  });

  group('MEDIUM #13: tar duplicate-entry amplification cap', () {
    test('blocks tar with more than maxUnpackedFiles duplicate entries overwriting one path', () {
      final headerBlock = file('dup.txt', const <int>[]).$1;
      final totalEntries = maxUnpackedFiles + 5;
      final raw = Uint8List(totalEntries * 512 + 1024);
      for (var i = 0; i < totalEntries; i++) {
        raw.setRange(i * 512, (i + 1) * 512, headerBlock);
      }
      final fs = MemLibFs();
      final st = StagedFiles(fs, '/games/T');
      expect(
        () => st.addTarSource(BytesSource(raw), ClientItem(name: 'Bomb'), allowPrograms: true),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', 'Too many files.')),
      );
      expect(st.files.length, 1);
    });
  });

  group('StagedFiles.unpackInner hostile zip-slip and zip-bomb tests', () {
    test('rejects inner zip containing path traversal and removes inner zip', () {
      final innerZip = makeZip([('baseq3/ok.cfg', utf8.encode('ok'), false), ('../escape.cfg', utf8.encode('bad'), false)]);
      final outerZip = makeZip([('inner.zip', innerZip, false)]);
      final fs = MemLibFs();
      final st = StagedFiles(fs, '/games/Q');
      expect(st.addZip(outerZip, ClientItem(name: 'Outer'), lanInflate, allowPrograms: true), 1);
      expect(
        () => st.unpackInner('inner.zip', ClientItem(name: 'Outer'), lanInflate, allowPrograms: true),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('Path not safe'))),
      );
      expect(fs.exists('/games/Q.part/inner.zip'), isFalse);
      st.abort();
      expect(fs.fileData.keys.where((k) => k.startsWith('/games/Q/')), isEmpty);

      // For extras (allowPrograms: false), extraNameOk also blocks ".." components so nothing escapes.
      final fsExtra = MemLibFs();
      final stExtra = StagedFiles(fsExtra, '/games/Q2');
      expect(stExtra.addZip(outerZip, ClientItem(name: 'OuterExtra'), lanInflate), 1);
      expect(stExtra.unpackInner('inner.zip', ClientItem(name: 'OuterExtra'), lanInflate), 1);
      stExtra.commit();
      expect(fsExtra.exists('/games/Q2/baseq3/ok.cfg'), isTrue);
      expect(fsExtra.exists('/games/escape.cfg'), isFalse);
    });

    test('rejects inner zip deflate bomb and skips disguised programs when allowPrograms is false', () {
      final bombZip = makeZip([('baseq3/bomb.pk3', Uint8List(8 << 20), true)]);
      final bd = ByteData.sublistView(bombZip);
      final cd = bd.getUint32(bombZip.length - 6, Endian.little);
      bd.setUint32(cd + 24, 2 << 20, Endian.little); // lie: claims 2 MB, unpacks to 8 MB
      final outerBomb = makeZip([('payload.zip', bombZip, false)]);
      final fs = MemLibFs();
      final st = StagedFiles(fs, '/games/B');
      expect(st.addZip(outerBomb, ClientItem(name: 'BombOuter'), lanInflate), 1);
      expect(
        () => st.unpackInner('payload.zip', ClientItem(name: 'BombOuter'), (b, m) => null, stream: ioChunkInflater),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('unpacks to more'))),
      );
      expect(fs.exists('/games/B.part/payload.zip'), isFalse);

      // Disguised MZ executable inside inner zip is skipped for extras.
      final progInner = makeZip([('maps/fake.pk3', [0x4D, 0x5A, 0x90, 0x00], false), ('maps/real.pk3', utf8.encode('PK00'), false)]);
      final outerProg = makeZip([('maps.zip', progInner, false)]);
      final fs2 = MemLibFs();
      final st2 = StagedFiles(fs2, '/games/P');
      expect(st2.addZip(outerProg, ClientItem(name: 'Extras'), lanInflate), 1);
      expect(st2.unpackInner('maps.zip', ClientItem(name: 'Extras'), lanInflate), 1);
      st2.commit();
      expect(fs2.exists('/games/P/maps/fake.pk3'), isFalse);
      expect(fs2.exists('/games/P/maps/real.pk3'), isTrue);
    });
  });

  group('P0 Perf #3 and MEDIUM #15: staging writes and symlink traversal protection', () {
    test('StagedFiles.addFile writes directly into staging without per-file .tmp and commits cleanly on IoLibFs', () {
      final dir = Directory.systemTemp.createTempSync('rehlsw_stage_');
      try {
        const fs = IoLibFs();
        final target = '${dir.path}${Platform.pathSeparator}game';
        final st = StagedFiles(fs, target);
        for (var i = 0; i < 100; i++) {
          st.addFile('sub/file_$i.cfg', utf8.encode('data $i'));
        }
        expect(Directory('${st.stage}${Platform.pathSeparator}sub').listSync().any((e) => e.path.endsWith('.tmp')), isFalse);
        st.commit();
        expect(Directory(st.stage).existsSync(), isFalse);
        expect(fs.files('$target${Platform.pathSeparator}sub').length, 100);
        expect(utf8.decode(fs.read('$target${Platform.pathSeparator}sub${Platform.pathSeparator}file_42.cfg', max: 64)!), 'data 42');
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('StagedFiles.commit rejects target directory component resolving outside target', () {
      final fs = _EscapingRealPathFs('/games/Q/sub', '/outside/evil')..mkdirs('/games/Q');
      final st = StagedFiles(fs, '/games/Q');
      st.addFile('sub/a.cfg', utf8.encode('hello'));
      expect(
        st.commit,
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('leaves the install folder'))),
      );
      expect(fs.exists('/games/Q/sub/a.cfg'), isFalse);
    });

    test('IoLibFs rejects symlink directory traversal and unlinks destination file symlink before move', () {
      final dir = Directory.systemTemp.createTempSync('rehlsw_sym_');
      try {
        const fs = IoLibFs();
        final sep = Platform.pathSeparator;
        final outsideDir = Directory('${dir.path}${sep}outside')..createSync();
        final outsideFile = File('${outsideDir.path}${sep}secret.txt')..writeAsStringSync('keep-me');
        final target = '${dir.path}${sep}target';
        Directory(target).createSync();

        // 1. Directory symlink inside target pointing outside target.
        final dirLinkPath = '$target${sep}sub';
        var linksSupported = true;
        try {
          Link(dirLinkPath).createSync(outsideDir.path);
        } on FileSystemException {
          linksSupported = false;
        }
        if (linksSupported) {
          final st = StagedFiles(fs, target);
          st.addFile('sub/pwn.cfg', utf8.encode('pwned'));
          expect(st.commit, throwsA(isA<DownloadRefused>()));
          expect(File('${outsideDir.path}${sep}pwn.cfg').existsSync(), isFalse);
          Link(dirLinkPath).deleteSync();

          // 2. Existing file symlink at destination is unlinked before move, never overwriting target file.
          final dstLink = '$target${sep}linked.cfg';
          Link(dstLink).createSync(outsideFile.path);
          final st2 = StagedFiles(fs, target);
          st2.addFile('linked.cfg', utf8.encode('new-local-content'));
          st2.commit();
          expect(FileSystemEntity.isLinkSync(dstLink), isFalse);
          expect(File(dstLink).readAsStringSync(), 'new-local-content');
          expect(outsideFile.readAsStringSync(), 'keep-me');
        }
      } finally {
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('MEDIUM #14 and SSRF: malformed redirect Location and extended isOwnNetwork', () {
    test('Downloader.open turns malformed redirect Location into DownloadRefused and cancels response', () async {
      for (final badLoc in const ['http://[::1', 'http://[bad::host]/x', 'https://example.com:notaport/x']) {
        final tr = _RedirectTransport(badLoc);
        await expectLater(
          Downloader(tr).open('https://files.example/a.zip'),
          throwsA(isA<DownloadRefused>()),
          reason: badLoc,
        );
        expect(tr.cancels, 1, reason: 'response must be cancelled on invalid redirect: $badLoc');
        expect(tr.asked.length, 1);
      }
    });

    test('ReleaseResolver refuses malformed GitHub redirect Location cleanly', () async {
      final tr = _RedirectTransport('https://[::1');
      final resolver = ReleaseResolver(tr, MemLibFs(), '/cache', nowMs: () => 0);
      await expectLater(
        resolver.resolve('github:owner/repo/file.zip'),
        throwsA(isA<DownloadRefused>()),
      );
      expect(tr.cancels, 1);
    });

    test('isOwnNetwork rejects IPv6 ::, 0.0.0.0/8, CGNAT 100.64.0.0/10, and shorthand/hex/octal IPv4', () {
      for (final own in const [
        '::',
        '0:0:0:0:0:0:0:0',
        '[::]',
        '::1',
        '0.0.0.0',
        '0.1.2.3',
        '100.64.0.1',
        '100.127.255.254',
        '::ffff:100.64.0.1',
        '::ffff:0.0.0.0',
        '127.1',
        '127.0.1',
        '2130706433',
        '0x7f000001',
        '0x7f.0.0.1',
        '0177.0.0.1',
        '012.0.0.1',
        '10.1',
        '192.168.1',
        '169.254.43518',
        '0',
      ]) {
        expect(isOwnNetwork(own), isTrue, reason: own);
      }

      for (final pub in const [
        '8.8.8.8',
        '1.1.1.1',
        '100.63.255.255',
        '100.128.0.1',
        '203.0.113.5',
        '2001:db8::1',
        'github.com',
        'objects.githubusercontent.com',
      ]) {
        expect(isOwnNetwork(pub), isFalse, reason: pub);
      }
    });

    test('Downloader blocks redirects from foreign hosts to extended own-network addresses', () async {
      for (final to in const [
        'https://[::]/x',
        'https://0.1.2.3/x',
        'https://100.64.0.1/x',
        'https://127.1/x',
        'https://0x7f000001/x',
        'https://0177.0.0.1/x',
      ]) {
        final tr = _RedirectTransport(to);
        await expectLater(
          Downloader(tr).open('https://files.example/a.zip'),
          throwsA(isA<DownloadRefused>()),
          reason: to,
        );
        expect(tr.asked.length, 1, reason: to);
      }

      // Localhost test server redirecting to localhost stays allowed.
      final local = _RedirectTransport('http://127.0.0.1:8080/ok');
      final r = await Downloader(local).open('http://127.0.0.1:8080/start');
      expect(r?.status, 200);
    });

    test('isOwnNetwork, lanByText, targetOk, Downloader DNS redirect, https_masters, and IoNetwork SSRF/gzip guards', () async {
      // Extended IPv4/IPv6 ranges in isOwnNetwork.
      for (final own in const [
        '224.0.0.1',
        '239.255.255.250',
        '255.255.255.255',
        'ff02::1',
        'ff00::1',
        '::127.0.0.1',
        '::8.8.8.8',
        '2002:7f00:0001::1',
        '2002:0808:0808::1',
        '2001:0000:4136:e378:8000:63bf:3fff:fdd2',
        '64:ff9b::127.0.0.1',
        '64:ff9b::7f00:1',
        '64:ff9b:1::1',
      ]) {
        expect(isOwnNetwork(own), isTrue, reason: own);
      }

      // lanByText rejects 0.0.0.0/8 and non-canonical hex/octal/integer IPv4 while keeping 1.2.3 -> false.
      expect(lanByText('0.0.0.0'), isTrue);
      expect(lanByText('0.1.2.3'), isTrue);
      expect(lanByText('0x7f000001'), isTrue);
      expect(lanByText('0177.0.0.1'), isTrue);
      expect(lanByText('2130706433'), isTrue);
      expect(lanByText('0x08080808'), isTrue);
      expect(lanByText('1.2.3'), isFalse);
      expect(lanByText('8.8.8.8'), isFalse);

      // targetOk rejects 6to4, Teredo, and NAT64 IPv6 while keeping public unicast.
      expect(targetOk('2002:7f00:0001::1', 27015), isFalse);
      expect(targetOk('2001:0000::1', 27015), isFalse);
      expect(targetOk('64:ff9b::8.8.8.8', 27015), isFalse);
      expect(targetOk('2001:4860::1', 27015), isTrue);

      // Downloader validates redirect target DNS before following redirect.
      final trRebind = _RedirectTransport('https://rebind.example.test/file.zip');
      await expectLater(
        Downloader(trRebind, resolveHost: (_) async => const ['127.0.0.1']).open('https://files.example/a.zip'),
        throwsA(isA<DownloadRefused>()),
      );
      expect(trRebind.asked.length, 1);

      final trOk = _RedirectTransport('https://cdn.example.test/file.zip');
      final okResp = await Downloader(trOk, resolveHost: (_) async => const ['93.184.216.34']).open('https://files.example/a.zip');
      expect(okResp?.status, 200);
      expect(trOk.asked.length, 2);

      // https_masters rejects own-network / localhost / non-https source URLs without hitting the network.
      final cat = Catalog.build(MapCatalogFiles(const {}, const {}));
      final clock = FakeClock();
      final fakeNet = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: fakeNet, clock: clock);
      const dummy = GameDef(key: 'test', name: 'Test', family: 'q3');
      expect((await tribesNextMaster(env, dummy, 't2m:127.0.0.1')).rows, isEmpty);
      expect((await tribesNextMaster(env, dummy, 't2m:localhost')).rows, isEmpty);
      expect((await mtaMaster(env, dummy, 'mta:169.254.169.254/list')).rows, isEmpty);
      expect((await nwnMaster(env, dummy, 'nwnm:https://localhost/list')).rows, isEmpty);
      expect((await openMpMaster(env, dummy, 'openmp:https://127.0.0.1/servers')).rows, isEmpty);
      expect((await soldatMaster(env, dummy, 'soldat:https://[::1]/servers')).rows, isEmpty);
      expect((await bflistMaster(env, dummy, 'bflist:https://10.0.0.1/servers')).rows, isEmpty);
      expect((await iw4xMaster(env, dummy, 'iw4x:https://0x7f000001/servers')).rows, isEmpty);

      // IoNetwork blocks DNS rebinding SSRF and keeps autoUncompress disabled (gzip bomb cannot bypass maxBytes).
      final ioNet = IoNetwork(SystemClock(), lookup: (_) async => [InternetAddress('127.0.0.1')]);
      expect(await ioNet.getUrl('http://rebind.example.test/x', maxBytes: 1024, timeoutMs: 2000), isNull);
      expect(await ioNet.httpGet('rebind.example.test', 80, '/x', maxBytes: 1024, timeoutMs: 2000), isNull);

      final strictIo = IoNetwork(SystemClock(), allowOwnHttp: false);
      expect(await strictIo.getUrl('http://127.0.0.1:80/x', maxBytes: 1024, timeoutMs: 2000), isNull);

      final gzipSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => gzipSrv.close(force: true));
      final compressed = gzip.encode(List<int>.filled(64 * 1024, 0x41));
      gzipSrv.listen((req) {
        req.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        req.response.add(compressed);
        req.response.close();
      });
      // Default getUrl asks for gzip and rejects a gzip bomb exceeding maxBytes during bounded gunzip.
      final gzipBomb = await IoNetwork(SystemClock()).getUrl('http://127.0.0.1:${gzipSrv.port}/bomb', maxBytes: 2048, timeoutMs: 3000);
      expect(gzipBomb, isNull, reason: 'bounded gunzip must reject payloads expanding past maxBytes');
      // Caller-explicit accept-encoding keeps raw compressed body (e.g. StaticFeed off-thread gunzip).
      final gzipRaw = await IoNetwork(SystemClock()).getUrl(
        'http://127.0.0.1:${gzipSrv.port}/bomb',
        maxBytes: 2048,
        timeoutMs: 3000,
        headers: const {'accept-encoding': 'gzip'},
      );
      expect(gzipRaw, isNotNull);
      expect(gzipRaw!.body.length, compressed.length);
      expect(gzipRaw.headers['content-encoding'], 'gzip');

      // WinInstallerTrust rejects directories on Windows and holds regular files.
      if (Platform.isWindows) {
        final tmp = Directory.systemTemp.createTempSync('rehlsw_wintrust_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final trust = WinInstallerTrust();
        expect(trust.hold(tmp.path, null), isNull);
        expect(await trust.holdAsync(tmp.path, null), isNull);

        final f = File('${tmp.path}\\ok.bin')..writeAsBytesSync(utf8.encode('hello'));
        final h = sha256Hex(utf8.encode('hello'));
        final held1 = trust.hold(f.path, h);
        expect(held1, isNotNull);
        expect(held1!.canonicalPath.toLowerCase(), f.resolveSymbolicLinksSync().toLowerCase());
        held1.release();
        final held2 = await trust.holdAsync(f.path, h);
        expect(held2, isNotNull);
        expect(held2!.canonicalPath.toLowerCase(), f.resolveSymbolicLinksSync().toLowerCase());
        held2.release();

        // signerName must return empty string for unsigned and tampered executables (never on failed WinVerifyTrust),
        // and extract the exact certificate CN (CERT_NAME_ATTR_TYPE + szOID_COMMON_NAME) on valid signed binaries.
        expect(trust.signerName(f.path), isEmpty);
        final dotnet = File(r'C:\Program Files\dotnet\dotnet.exe');
        if (dotnet.existsSync()) {
          final signedCopy = File('${tmp.path}\\signed.exe')..writeAsBytesSync(dotnet.readAsBytesSync());
          final tampered = File('${tmp.path}\\tampered.exe');
          final bytes = signedCopy.readAsBytesSync();
          bytes[bytes.length ~/ 2] ^= 0xFF;
          tampered.writeAsBytesSync(bytes);
          final cn = trust.signerName(signedCopy.path);
          expect(cn, isNotEmpty);
          expect(trust.check(signedCopy.path, cn), isNull);
          expect(WinInstallerTrust(allowRevocationOffline: false).check(signedCopy.path, cn), isNull);
          expect(trust.signerName(tampered.path), isEmpty);
        }
      }
    });
  });

  group('Windows Mark-of-the-Web (Zone.Identifier)', () {
    test('formatZoneIdentifier emits plain ANSI CRLF with optional https HostUrl', () {
      expect(
        formatZoneIdentifier('https://github.com/ec-/Quake3e/releases/download/2026-10-14/quake3e-windows-x86_64.zip'),
        '[ZoneTransfer]\r\nZoneId=3\r\nHostUrl=https://github.com/ec-/Quake3e/releases/download/2026-10-14/quake3e-windows-x86_64.zip\r\n',
      );
      expect(formatZoneIdentifier(null), '[ZoneTransfer]\r\nZoneId=3\r\n');
      expect(formatZoneIdentifier(''), '[ZoneTransfer]\r\nZoneId=3\r\n');
      expect(formatZoneIdentifier('http://insecure.example/a.exe'), '[ZoneTransfer]\r\nZoneId=3\r\n');
      expect(formatZoneIdentifier('https://evil.example/a\r\nZoneId=0'), '[ZoneTransfer]\r\nZoneId=3\r\n');
    });

    test('IoLibFs.markDownloaded writes Zone.Identifier ADS on Windows and ignores missing/directory paths', () {
      final mem = MemLibFs()..put('/a/file.exe', const [0x4D, 0x5A]);
      mem.markDownloaded('/a/file.exe', hostUrl: 'https://example.test/file.exe');

      if (!Platform.isWindows) return;
      final dir = Directory.systemTemp.createTempSync('rehlsw_motw_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      const fs = IoLibFs();

      final withUrl = '${dir.path}\\with_url.exe';
      File(withUrl).writeAsBytesSync(const [0x4D, 0x5A, 0x90, 0x00]);
      fs.markDownloaded(withUrl, hostUrl: 'https://github.com/ec-/Quake3e/releases/download/2026-10-14/quake3e-windows-x86_64.zip');
      final ads1 = File('$withUrl:Zone.Identifier').readAsBytesSync();
      expect(ads1.take(3).toList(), isNot(const [0xEF, 0xBB, 0xBF]), reason: 'no UTF-8 BOM');
      expect(
        ascii.decode(ads1),
        '[ZoneTransfer]\r\nZoneId=3\r\nHostUrl=https://github.com/ec-/Quake3e/releases/download/2026-10-14/quake3e-windows-x86_64.zip\r\n',
      );

      final noUrl = '${dir.path}\\no_url.dll';
      File(noUrl).writeAsBytesSync(const [0x4D, 0x5A]);
      fs.markDownloaded(noUrl, hostUrl: 'http://not-https.example/x.dll');
      final ads2 = File('$noUrl:Zone.Identifier').readAsBytesSync();
      expect(ascii.decode(ads2), '[ZoneTransfer]\r\nZoneId=3\r\n');

      // Best-effort: missing files and directories must never throw.
      expect(winMarkDownloaded(withUrl, hostUrl: 'https://github.com/ec-/Quake3e/releases/download/2026-10-14/quake3e-windows-x86_64.zip'), isTrue);
      expect(winMarkDownloaded('${dir.path}\\does_not_exist.exe', hostUrl: 'https://example.test/x'), isFalse);
      expect(winMarkDownloaded(dir.path, hostUrl: 'https://example.test/x'), isFalse);
      expect(winMarkDownloaded('$withUrl:extra', hostUrl: 'https://example.test/x'), isFalse);
      fs.markDownloaded('${dir.path}\\does_not_exist.exe', hostUrl: 'https://example.test/x');
      fs.markDownloaded(dir.path, hostUrl: 'https://example.test/x');
    });
  });

  group('Archive extraction hardening (ZIP streaming, Unix symlinks, absolute paths, DEL, stage ownership)', () {
    test('placeEntry rejects absolute paths before strip/flatten and safeRelative rejects 0x7F DEL', () {
      expect(placeEntry(ClientItem(name: 'x', strip: 1), '/etc/passwd', allowPrograms: true), isNull);
      expect(placeEntry(ClientItem(name: 'x', flatten: true), '/etc/passwd', allowPrograms: true), isNull);
      expect(placeEntry(ClientItem(name: 'x', strip: 1), r'\Windows\evil.dll', allowPrograms: true), isNull);
      expect(safeRelative('baseq3/bad\x7Fname.pk3'), isFalse);
      expect(safeRelative('dir\x7F/ok.txt'), isFalse);
      expect(safeRelative('baseq3/ok.pk3'), isTrue);
    });

    test('ZIP rejects Unix symlinks (S_IFLNK) and absolute paths in sync and async extraction', () async {
      // Build a ZIP and patch externalFileAttributes upper 16 bits to S_IFLNK (0xA1FF0000).
      final symZip = Uint8List.fromList(makeZip([('baseq3/link.pk3', utf8.encode('/etc/passwd'), false)]));
      final bd = ByteData.sublistView(symZip);
      final cdOff = bd.getUint32(symZip.length - 6, Endian.little);
      bd.setUint16(cdOff + 4, (3 << 8) | 20, Endian.little); // Unix
      bd.setUint32(cdOff + 38, 0xA1FF0000, Endian.little); // S_IFLNK | 0777
      final entries = zipDirectory(symZip);
      expect(entries, isNotNull);
      expect(entries!.single.isUnixSymlink, isTrue);

      final fs1 = MemLibFs();
      expect(
        () => StagedFiles(fs1, '/games/S').addZip(symZip, ClientItem(name: 'Sym'), lanInflate, allowPrograms: true),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('Path not safe'))),
      );
      await expectLater(
        StagedFiles(MemLibFs(), '/games/S2').addZipSourceAsync(BytesSource(symZip), ClientItem(name: 'Sym'), lanInflate, allowPrograms: true),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('Path not safe'))),
      );

      final absZip = makeZip([('/etc/passwd', utf8.encode('root'), false)]);
      expect(
        () => StagedFiles(MemLibFs(), '/games/A').addZip(absZip, ClientItem(name: 'Abs', strip: 1), lanInflate, allowPrograms: true),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('Path not safe'))),
      );
      await expectLater(
        StagedFiles(MemLibFs(), '/games/A2').addZipSourceAsync(BytesSource(absZip), ClientItem(name: 'Abs', flatten: true), lanInflate, allowPrograms: true),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('Path not safe'))),
      );
    });

    test('zipReadOf enforces in-memory cap and streaming triggers on large packedSize with small uncompressed size', () async {
      // Craft a stored-block deflate stream > 1 MB that inflates to only 4 bytes (valid deflate with empty stored blocks).
      // Each empty non-final stored block is 5 bytes: 0x00, 0x00, 0x00, 0xFF, 0xFF.
      const emptyBlocks = 220000; // 1,100,000 bytes > 1 MB
      final deflateBytes = Uint8List(emptyBlocks * 5 + 9);
      for (var i = 0; i < emptyBlocks; i++) {
        final o = i * 5;
        deflateBytes[o] = 0x00;
        deflateBytes[o + 1] = 0x00;
        deflateBytes[o + 2] = 0x00;
        deflateBytes[o + 3] = 0xFF;
        deflateBytes[o + 4] = 0xFF;
      }
      final tail = emptyBlocks * 5;
      deflateBytes[tail] = 0x01; // BFINAL=1, BTYPE=00 (stored)
      deflateBytes[tail + 1] = 0x04;
      deflateBytes[tail + 2] = 0x00;
      deflateBytes[tail + 3] = 0xFB;
      deflateBytes[tail + 4] = 0xFF;
      deflateBytes[tail + 5] = 0x54; // 'T'
      deflateBytes[tail + 6] = 0x45; // 'E'
      deflateBytes[tail + 7] = 0x53; // 'S'
      deflateBytes[tail + 8] = 0x54; // 'T'

      // Wrap raw deflate payload directly into a minimal ZIP archive.
      final nameBytes = utf8.encode('small.txt');
      final out = BytesBuilder();
      void u16(int v) => out.add([v & 0xFF, (v >> 8) & 0xFF]);
      void u32(int v) => out.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
      // Local header
      u32(0x04034B50);
      u16(20);
      u16(0);
      u16(8); // deflate
      u16(0);
      u16(0);
      u32(0);
      u32(deflateBytes.length);
      u32(4); // small uncompressed size
      u16(nameBytes.length);
      u16(0);
      out.add(nameBytes);
      out.add(deflateBytes);
      final cdOffset = out.length;
      // Central directory header
      u32(0x02014B50);
      u16(20);
      u16(20);
      u16(0);
      u16(8);
      u16(0);
      u16(0);
      u32(0);
      u32(deflateBytes.length);
      u32(4);
      u16(nameBytes.length);
      u16(0);
      u16(0);
      u16(0);
      u16(0);
      u32(0);
      u32(0);
      out.add(nameBytes);
      final cdSize = out.length - cdOffset;
      // EOCD
      u32(0x06054B50);
      u16(0);
      u16(0);
      u16(1);
      u16(1);
      u32(cdSize);
      u32(cdOffset);
      u16(0);
      final bigPackedZip = out.takeBytes();

      // In-memory zipReadOf refuses packedSize exceeding maxInMemory.
      final entry = zipDirectory(bigPackedZip)!.single;
      expect(zipReadOf(BytesSource(bigPackedZip), entry, lanInflate, maxInMemory: 1 << 20), isNull);

      // addZipSource and addZipSourceAsync route through streaming (never invoking in-memory inflate).
      var inMemoryCalls = 0;
      Uint8List? failInflate(Uint8List p, int m) {
        inMemoryCalls++;
        return null;
      }

      final fs = MemLibFs();
      final st = StagedFiles(fs, '/games/StreamPacked');
      expect(
        st.addZipSource(BytesSource(bigPackedZip), ClientItem(name: 'SP'), failInflate, stream: ioChunkInflater),
        1,
      );
      expect(inMemoryCalls, 0);
      st.commit();
      expect(utf8.decode(fs.read('/games/StreamPacked/small.txt', max: 16)!), 'TEST');

      final fsAsync = MemLibFs();
      final stAsync = StagedFiles(fsAsync, '/games/StreamPackedAsync');
      expect(
        await stAsync.addZipSourceAsync(BytesSource(bigPackedZip), ClientItem(name: 'SP'), failInflate, stream: ioChunkInflater),
        1,
      );
      expect(inMemoryCalls, 0);
      await stAsync.commitAsync();
      expect(utf8.decode(fsAsync.read('/games/StreamPackedAsync/small.txt', max: 16)!), 'TEST');
    });

    test('StagedFiles refuses to delete pre-existing unowned .part folder and cleans owned stage dirs', () {
      final fs = MemLibFs()..put('/games/Q.part/user_data.txt', utf8.encode('keep'));
      expect(isOwnedStageDir(fs, '/games/Q.part'), isFalse);
      expect(
        () => StagedFiles(fs, '/games/Q'),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('not created by reHLSW'))),
      );
      expect(fs.exists('/games/Q.part/user_data.txt'), isTrue, reason: 'must never delete unowned pre-existing folder');

      // Owned leftover stage dir (has .rehlsw-stage marker) is cleaned normally.
      fs.put('/games/Owned.part/$stageOwnerMarker', const <int>[]);
      fs.put('/games/Owned.part/stale.txt', utf8.encode('old'));
      expect(isOwnedStageDir(fs, '/games/Owned.part'), isTrue);
      final st = StagedFiles(fs, '/games/Owned');
      expect(fs.exists('/games/Owned.part/stale.txt'), isFalse);
      st.addFile('fresh.txt', utf8.encode('ok'));
      expect(fs.exists('/games/Owned.part/$stageOwnerMarker'), isTrue);
      st.commit();
      expect(fs.exists('/games/Owned/fresh.txt'), isTrue);
      expect(fs.exists('/games/Owned/$stageOwnerMarker'), isFalse, reason: 'stage marker must never commit into target');
      expect(fs.dirExists('/games/Owned.part'), isFalse);
    });

    test('StagedFiles protects pre-existing unowned .undo folder in commit and commitAsync', () async {
      final fs = MemLibFs()
        ..put('/games/U/old.txt', utf8.encode('old'))
        ..put('/games/U.undo/keep.txt', utf8.encode('precious'));
      expect(isOwnedUndoDir(fs, '/games/U.undo'), isFalse);

      // Empty commit must not touch unowned .undo.
      final emptySt = StagedFiles(fs, '/games/U');
      emptySt.commit();
      expect(fs.exists('/games/U.undo/keep.txt'), isTrue);

      // Non-empty sync commit refuses to remove unowned .undo.
      final st = StagedFiles(fs, '/games/U')..addFile('old.txt', utf8.encode('new'));
      expect(
        st.commit,
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('not created by reHLSW'))),
      );
      expect(fs.exists('/games/U.undo/keep.txt'), isTrue);
      expect(utf8.decode(fs.read('/games/U/old.txt', max: 32)!), 'old');

      // Non-empty async commit also refuses to remove unowned .undo.
      final stAsync = StagedFiles(fs, '/games/U')..addFile('old.txt', utf8.encode('new2'));
      await expectLater(
        stAsync.commitAsync(),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('not created by reHLSW'))),
      );
      expect(fs.exists('/games/U.undo/keep.txt'), isTrue);

      // Owned .undo (with .rehlsw-undo marker) is cleaned normally on commit.
      fs.put('/games/U.undo/$undoOwnerMarker', const <int>[]);
      expect(isOwnedUndoDir(fs, '/games/U.undo'), isTrue);
      final stOk = StagedFiles(fs, '/games/U')..addFile('old.txt', utf8.encode('ok'));
      stOk.commit();
      expect(utf8.decode(fs.read('/games/U/old.txt', max: 32)!), 'ok');
      expect(fs.dirExists('/games/U.undo'), isFalse);
    });

    test('isOwnedStageDir and isOwnedUndoDir treat symlinks, links inside dir, and files as unowned', () {
      final fs = _LinkAwareMemFs()
        ..mkdirs('/games/EmptyLink.part')
        ..linkedDirs.add('/games/EmptyLink.part')
        ..links.add('/games/SymlinkPath.part')
        ..put('/games/FilePath.part', utf8.encode('data'));

      expect(isOwnedStageDir(fs, '/games/EmptyLink.part'), isFalse);
      expect(isOwnedStageDir(fs, '/games/SymlinkPath.part'), isFalse);
      expect(isOwnedStageDir(fs, '/games/FilePath.part'), isFalse);
      expect(isOwnedUndoDir(fs, '/games/EmptyLink.part'), isFalse);
      expect(isOwnedUndoDir(fs, '/games/SymlinkPath.part'), isFalse);
      expect(isOwnedUndoDir(fs, '/games/FilePath.part'), isFalse);

      expect(
        () => StagedFiles(fs, '/games/SymlinkPath'),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('not created by reHLSW'))),
      );
    });

    test('isSafeChildName and undo/stage deletion reject traversal and separator child names', () {
      expect(isSafeChildName('c0'), isTrue);
      expect(isSafeChildName(''), isFalse);
      expect(isSafeChildName('.'), isFalse);
      expect(isSafeChildName('..'), isFalse);
      expect(isSafeChildName('../victim'), isFalse);
      expect(isSafeChildName(r'..\victim'), isFalse);
      expect(isSafeChildName('a/b'), isFalse);
      expect(isSafeChildName(r'a\b'), isFalse);

      final inner = MemLibFs()
        ..put('/games/victim/precious.txt', utf8.encode('keep'))
        ..put('/games/G.undo/$undoOwnerMarker', const <int>[])
        ..put('/games/G.part/$stageOwnerMarker', const <int>[]);
      final fs = _HostileListingFs(
        inner,
        extraDirs: {
          '/games/G.undo': const ['../victim', r'..\victim', '..'],
          '/games/G.part': const ['../victim', r'..\victim', '.'],
        },
        extraFiles: {
          '/games/G.undo': const ['../victim/precious.txt'],
          '/games/G.part': const ['../victim/precious.txt'],
        },
      );

      tryDeleteOwnedUndoDir(fs, '/games/G.undo');
      expect(tryDeleteOwnedStageDir(fs, '/games/G.part'), isFalse);
      expect(inner.exists('/games/victim/precious.txt'), isTrue, reason: 'must never escape to sibling directory');
      expect(inner.exists('/games/G.undo/$undoOwnerMarker'), isTrue);
      expect(inner.exists('/games/G.part/$stageOwnerMarker'), isTrue);

      if (!Platform.isWindows) {
        final tmp = Directory.systemTemp.createTempSync('rehlsw_posix_bs_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        final bsFile = File('${tmp.path}/..\\victim')..writeAsStringSync('x');
        expect(bsFile.existsSync(), isTrue);
        expect(const IoLibFs().files(tmp.path), const [r'..\victim']);
      }
    });

    test('isOwnedUndoDir recognizes legacy unmarked link-free .undo/cN directories only', () {
      final fs = _LinkAwareMemFs()
        ..put('/games/Legacy.undo/c0/game.dat', utf8.encode('old'))
        ..put('/games/WithTopFile.undo/c0/game.dat', utf8.encode('old'))
        ..put('/games/WithTopFile.undo/notes.txt', utf8.encode('user'))
        ..put('/games/OtherSubdir.undo/saves/s1.sav', utf8.encode('save'))
        ..put('/games/LinkedLegacy.undo/c0/game.dat', utf8.encode('old'))
        ..linkedDirs.add('/games/LinkedLegacy.undo/c0');

      expect(isOwnedUndoDir(fs, '/games/Legacy.undo'), isTrue);
      expect(isOwnedUndoDir(fs, '/games/WithTopFile.undo'), isFalse);
      expect(isOwnedUndoDir(fs, '/games/OtherSubdir.undo'), isFalse);
      expect(isOwnedUndoDir(fs, '/games/LinkedLegacy.undo'), isFalse);
    });

    test('failed rollback marks .undo/cN with undoKeepMarker and retry plus uninstall preserve it', () async {
      final base = MemLibFs()
        ..put('/games/RollbackGame/$gameMarker', utf8.encode('quake3'))
        ..put('/games/RollbackGame/a.dat', utf8.encode('orig-a'))
        ..put('/games/RollbackGame/b.dat', utf8.encode('orig-b'));
      final failing = _FailRollbackFs(base);
      final st = StagedFiles(failing, '/games/RollbackGame')
        ..addFile('a.dat', utf8.encode('new-a'))
        ..addFile('b.dat', utf8.encode('new-b'));
      expect(
        st.commit,
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('could not be put back'))),
      );
      expect(base.exists('/games/RollbackGame.undo/$undoOwnerMarker'), isTrue);
      expect(base.exists('/games/RollbackGame.undo/c0/$undoKeepMarker'), isTrue);
      expect(utf8.decode(base.read('/games/RollbackGame.undo/c0/a.dat', max: 32)!), 'orig-a');

      // Retry commit succeeds, cleans its own c1, and preserves kept c0 + undo marker.
      final retry = StagedFiles(base, '/games/RollbackGame')
        ..addFile('a.dat', utf8.encode('fixed-a'))
        ..addFile('b.dat', utf8.encode('fixed-b'));
      retry.commit();
      expect(utf8.decode(base.read('/games/RollbackGame/a.dat', max: 32)!), 'fixed-a');
      expect(base.dirExists('/games/RollbackGame.undo/c1'), isFalse);
      expect(base.exists('/games/RollbackGame.undo/c0/$undoKeepMarker'), isTrue);
      expect(utf8.decode(base.read('/games/RollbackGame.undo/c0/a.dat', max: 32)!), 'orig-a');
      expect(base.exists('/games/RollbackGame.undo/$undoOwnerMarker'), isTrue);

      // Uninstall removes the game folder but still preserves the kept rollback originals in .undo/c0.
      final lib = Library(base, '/user')
        ..add(LibraryEntry(id: '00000000-0000-4000-8000-000000000077')
          ..title = 'RollbackGame'
          ..path = '/games/RollbackGame');
      expect(await Uninstaller(lib).uninstall('00000000-0000-4000-8000-000000000077'), isNull);
      expect(base.dirExists('/games/RollbackGame'), isFalse);
      expect(base.exists('/games/RollbackGame.undo/c0/a.dat'), isTrue);
      expect(base.exists('/games/RollbackGame.undo/c0/$undoKeepMarker'), isTrue);
      expect(base.exists('/games/RollbackGame.undo/$undoOwnerMarker'), isTrue);
    });

    test('tryDeleteOwnedStageDir deletes children first and keeps stageOwnerMarker if a file is locked', () {
      final fs = _LockedFileFs(lockedPaths: const {'/games/S.part/locked.dll'})
        ..put('/games/S.part/$stageOwnerMarker', const <int>[])
        ..put('/games/S.part/ok.txt', utf8.encode('bye'))
        ..put('/games/S.part/locked.dll', utf8.encode('busy'));

      expect(tryDeleteOwnedStageDir(fs, '/games/S.part'), isFalse);
      expect(fs.exists('/games/S.part/ok.txt'), isFalse);
      expect(fs.exists('/games/S.part/locked.dll'), isTrue);
      expect(fs.exists('/games/S.part/$stageOwnerMarker'), isTrue);
      expect(isMarkedStageDir(fs, '/games/S.part'), isTrue);

      fs.lockedPaths.clear();
      expect(tryDeleteOwnedStageDir(fs, '/games/S.part'), isTrue);
      expect(fs.dirExists('/games/S.part'), isFalse);
    });
  });

  group('RedistInstaller unpacked directory hardening', () {
    test('refuses subfolders, verifies all PE files, and holds all unpacked files during setup launch', () async {
      final cabBytes = Uint8List.fromList(utf8.encode('dx9-sfx'));
      final entry = RedistEntry(
        key: 'directx9',
        name: 'DirectX 9',
        url: 'https://download.microsoft.com/download/dx9.exe',
        sha256: sha256Hex(cabBytes),
        size: cabBytes.length,
        signer: 'Microsoft Corporation',
        check: const ['d3dx9_43.dll'],
        unpack: 'DXSETUP.exe',
      );

      // 1. Subfolder inside unpacked dir -> refused before starting DXSETUP.exe.
      {
        final fs = MemLibFs();
        final trust = MemTrust(fs, signers: {
          r'C:\r\directx9-dx9.exe': 'Microsoft Corporation',
          r'C:\r\directx9-files\DXSETUP.exe': 'Microsoft Corporation',
        });
        var setupRuns = 0;
        final inst = RedistInstaller(
          fs: fs,
          downloader: Downloader(_StaticTransport({entry.url: cabBytes})),
          trust: trust,
          start: (exe, args, ms) async {
            if (args.contains('/T:')) {
              fs.put(r'C:\r\directx9-files\DXSETUP.exe', const [0x4D, 0x5A, 0, 0]);
              fs.put(r'C:\r\directx9-files\sub\extra.dll', const [0x4D, 0x5A, 0, 0]);
              return null;
            }
            setupRuns++;
            return null;
          },
          dir: r'C:\r',
          inflate: lanInflate,
        );
        expect(await inst.run(entry), contains('unexpected folders'));
        expect(setupRuns, 0);
        expect(trust.held, isEmpty);
        expect(fs.dirExists(r'C:\r\directx9-files'), isFalse);
      }

      // 2. Unsigned/wrong-signer PE DLL beside DXSETUP.exe -> refused before starting DXSETUP.exe.
      {
        final fs = MemLibFs();
        final trust = MemTrust(fs, signers: {
          r'C:\r\directx9-dx9.exe': 'Microsoft Corporation',
          r'C:\r\directx9-files\DXSETUP.exe': 'Microsoft Corporation',
          r'C:\r\directx9-files\DSETUP.dll': 'Evil Signer',
        });
        var setupRuns = 0;
        final inst = RedistInstaller(
          fs: fs,
          downloader: Downloader(_StaticTransport({entry.url: cabBytes})),
          trust: trust,
          start: (exe, args, ms) async {
            if (args.contains('/T:')) {
              fs.put(r'C:\r\directx9-files\DXSETUP.exe', const [0x4D, 0x5A, 0, 0]);
              fs.put(r'C:\r\directx9-files\DSETUP.dll', const [0x4D, 0x5A, 0, 0]);
              return null;
            }
            setupRuns++;
            return null;
          },
          dir: r'C:\r',
          inflate: lanInflate,
        );
        expect(await inst.run(entry), 'Signed by Evil Signer, not by Microsoft Corporation.');
        expect(setupRuns, 0);
        expect(trust.held, isEmpty);
        expect(fs.dirExists(r'C:\r\directx9-files'), isFalse);
      }

      // 3. All PE files signed and non-PE .cab present -> all files held during DXSETUP.exe and released in finally.
      {
        final fs = MemLibFs();
        final trust = MemTrust(fs, signers: {
          r'C:\r\directx9-dx9.exe': 'Microsoft Corporation',
          r'C:\r\directx9-files\DXSETUP.exe': 'Microsoft Corporation',
          r'C:\r\directx9-files\DSETUP.dll': 'Microsoft Corporation',
        });
        Set<String> heldAtLaunch = const {};
        final inst = RedistInstaller(
          fs: fs,
          downloader: Downloader(_StaticTransport({entry.url: cabBytes})),
          trust: trust,
          start: (exe, args, ms) async {
            if (args.contains('/T:')) {
              fs.put(r'C:\r\directx9-files\DXSETUP.exe', const [0x4D, 0x5A, 0, 0]);
              fs.put(r'C:\r\directx9-files\DSETUP.dll', const [0x4D, 0x5A, 0, 0]);
              fs.put(r'C:\r\directx9-files\data.cab', utf8.encode('MSCFdata'));
              return null;
            }
            heldAtLaunch = Set<String>.of(trust.held);
            return null;
          },
          dir: r'C:\r',
          inflate: lanInflate,
        );
        expect(await inst.run(entry), isNull);
        expect(heldAtLaunch, containsAll([
          r'C:\r\directx9-files\DXSETUP.exe',
          r'C:\r\directx9-files\DSETUP.dll',
          r'C:\r\directx9-files\data.cab',
        ]));
        expect(trust.held, isEmpty);
        expect(fs.dirExists(r'C:\r\directx9-files'), isFalse);
      }
    });

    test('extracts and verifies a redistributable ZIP member larger than 16 MB', () async {
      final bigExe = Uint8List(17 * 1024 * 1024);
      bigExe[0] = 0x4D;
      bigExe[1] = 0x5A;
      final zipBytes = makeZip([('bigsetup.exe', bigExe, false)]);
      final entry = RedistEntry(
        key: 'oalbig',
        name: 'Big Runtime',
        url: 'https://www.openal.org/downloads/oalbig.zip',
        sha256: sha256Hex(zipBytes),
        size: zipBytes.length,
        signer: 'OpenAL',
        check: const ['OpenAL32.dll'],
        zipFile: 'bigsetup.exe',
        zipSha256: sha256Hex(bigExe),
        zipSize: bigExe.length,
      );
      final fs = MemLibFs();
      final trust = MemTrust(fs, signers: {
        r'C:\r\oalbig-bigsetup.exe': 'OpenAL',
      });
      var ran = false;
      final inst = RedistInstaller(
        fs: fs,
        downloader: Downloader(_StaticTransport({entry.url: zipBytes})),
        trust: trust,
        start: (exe, args, ms) async {
          ran = exe == r'C:\r\oalbig-bigsetup.exe';
          return null;
        },
        dir: r'C:\r',
        inflate: lanInflate,
      );
      expect(await inst.run(entry), isNull);
      expect(ran, isTrue);
    });
  });

  group('names.json corruption and lock preservation', () {
    test('corrupt names.json is backed up to names.json.bad before saving new alias', () {
      final fs = MemLibFs()..put('/user/names.json', utf8.encode('{"broken'));
      final lib = Library(fs, '/user')..load();
      expect(lib.aliases, isEmpty);

      lib.rename('00000000-0000-4000-8000-000000000001', 'My Game');
      expect(lib.saved, isTrue);
      expect(utf8.decode(fs.read('/user/names.json.bad', max: 1024)!), '{"broken');
      expect(jsonDecode(utf8.decode(fs.read('/user/names.json', max: 1024)!)), {'00000000-0000-4000-8000-000000000001': 'My Game'});
    });

    test('held names.json refuses overwrite during this run', () {
      final inner = MemLibFs()..put('/user/names.json', utf8.encode('{"id":"Keep"}'));
      final fs = _HeldNamesFs(inner);
      final lib = Library(fs, '/user')..load();
      lib.rename('00000000-0000-4000-8000-000000000002', 'New');
      expect(lib.saved, isFalse);
      expect(utf8.decode(inner.read('/user/names.json', max: 1024)!), '{"id":"Keep"}');
    });
  });
}

class _HeldNamesFs implements LibFs {
  _HeldNamesFs(this.inner);
  final MemLibFs inner;
  @override
  Uint8List? read(String path, {required int max}) => path.endsWith('names.json') ? null : inner.read(path, max: max);
  @override
  bool exists(String path) => inner.exists(path);
  @override
  bool dirExists(String path) => inner.dirExists(path);
  @override
  int? size(String path) => inner.size(path);
  @override
  Uint8List? head(String path, int max) => inner.head(path, max);
  @override
  List<String> files(String dir) => inner.files(dir);
  @override
  List<String> dirs(String dir) => inner.dirs(dir);
  @override
  void writeAtomic(String path, List<int> bytes) => inner.writeAtomic(path, bytes);
  @override
  void mkdirs(String path) => inner.mkdirs(path);
  @override
  void deleteTree(String path) => inner.deleteTree(path);
  @override
  void delete(String path) => inner.delete(path);
  @override
  LibFsWriter openWrite(String path) => inner.openWrite(path);
  @override
  LibFsReader? openRead(String path) => inner.openRead(path);
  @override
  String realPath(String path) => inner.realPath(path);
  @override
  void move(String from, String to) => inner.move(from, to);
  @override
  void markDownloaded(String path, {String? hostUrl}) => inner.markDownloaded(path, hostUrl: hostUrl);
}

class _LinkAwareMemFs extends MemLibFs implements LinkInspectFs {
  final Set<String> links = {};
  final Set<String> linkedDirs = {};

  @override
  bool isLink(String path) => links.contains(path.replaceAll(r'\', '/'));

  @override
  bool hasLinks(String dir) => linkedDirs.contains(dir.replaceAll(r'\', '/'));
}

class _HostileListingFs extends MemLibFs implements WrappingLibFs {
  _HostileListingFs(this.wrappedFs, {this.extraDirs = const {}, this.extraFiles = const {}});
  @override
  final MemLibFs wrappedFs;
  final Map<String, List<String>> extraDirs;
  final Map<String, List<String>> extraFiles;

  @override
  bool exists(String path) => wrappedFs.exists(path);
  @override
  bool dirExists(String path) => wrappedFs.dirExists(path);
  @override
  int? size(String path) => wrappedFs.size(path);
  @override
  Uint8List? read(String path, {required int max}) => wrappedFs.read(path, max: max);
  @override
  Uint8List? head(String path, int max) => wrappedFs.head(path, max);
  @override
  List<String> files(String dir) => [...wrappedFs.files(dir), ...?extraFiles[dir]];
  @override
  List<String> dirs(String dir) => [...wrappedFs.dirs(dir), ...?extraDirs[dir]];
  @override
  void writeAtomic(String path, List<int> bytes) => wrappedFs.writeAtomic(path, bytes);
  @override
  void mkdirs(String path) => wrappedFs.mkdirs(path);
  @override
  void deleteTree(String path) => wrappedFs.deleteTree(path);
  @override
  void delete(String path) => wrappedFs.delete(path);
  @override
  LibFsWriter openWrite(String path) => wrappedFs.openWrite(path);
  @override
  LibFsReader? openRead(String path) => wrappedFs.openRead(path);
  @override
  String realPath(String path) => wrappedFs.realPath(path);
  @override
  void move(String from, String to) => wrappedFs.move(from, to);
}

class _FailRollbackFs implements LibFs {
  _FailRollbackFs(this.inner);
  final MemLibFs inner;
  @override
  bool exists(String path) => inner.exists(path);
  @override
  bool dirExists(String path) => inner.dirExists(path);
  @override
  int? size(String path) => inner.size(path);
  @override
  Uint8List? read(String path, {required int max}) => inner.read(path, max: max);
  @override
  Uint8List? head(String path, int max) => inner.head(path, max);
  @override
  List<String> files(String dir) => inner.files(dir);
  @override
  List<String> dirs(String dir) => inner.dirs(dir);
  @override
  void writeAtomic(String path, List<int> bytes) => inner.writeAtomic(path, bytes);
  @override
  void mkdirs(String path) => inner.mkdirs(path);
  @override
  void deleteTree(String path) => inner.deleteTree(path);
  @override
  void delete(String path) {
    if (path == '/games/RollbackGame/a.dat') throw FileSystemException('Locked during rollback', path);
    inner.delete(path);
  }
  @override
  LibFsWriter openWrite(String path) => inner.openWrite(path);
  @override
  LibFsReader? openRead(String path) => inner.openRead(path);
  @override
  String realPath(String path) => inner.realPath(path);
  @override
  void markDownloaded(String path, {String? hostUrl}) => inner.markDownloaded(path, hostUrl: hostUrl);
  @override
  void move(String from, String to) {
    if (from == '/games/RollbackGame.part/b.dat') throw FileSystemException('Move failed', from);
    inner.move(from, to);
  }
}

class _LockedFileFs extends MemLibFs {
  _LockedFileFs({Iterable<String> lockedPaths = const []}) : lockedPaths = Set<String>.of(lockedPaths);
  final Set<String> lockedPaths;

  @override
  void delete(String path) {
    if (lockedPaths.contains(path)) throw FileSystemException('Locked', path);
    super.delete(path);
  }

  @override
  void deleteTree(String path) {
    for (final lp in lockedPaths) {
      if (lp == path || lp.startsWith('$path/')) {
        throw FileSystemException('Locked', lp);
      }
    }
    super.deleteTree(path);
  }
}
