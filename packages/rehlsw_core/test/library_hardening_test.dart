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
      fs.markDownloaded('${dir.path}\\does_not_exist.exe', hostUrl: 'https://example.test/x');
      fs.markDownloaded(dir.path, hostUrl: 'https://example.test/x');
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
  });
}
