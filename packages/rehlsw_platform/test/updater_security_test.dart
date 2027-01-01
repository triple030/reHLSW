import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

import 'golden/updates_adapter.dart' show testKey, testPub;

class _StubTransport implements HttpTransport {
  _StubTransport(this.handler);
  final Future<HttpAns> Function(HttpReq req) handler;

  @override
  Future<HttpAns> send(HttpReq req, {required Duration timeout}) => handler(req);

  @override
  void close() {}
}

String _signList(Map<String, Object?> body) {
  final raw = Uint8List.fromList(utf8.encode(jsonEncode(body)));
  final sig = signP256(raw, testKey);
  return jsonEncode(<String, Object?>{'payload': base64.encode(raw), 'sig': base64.encode(sig)});
}

void main() {
  final src = UpdateSource(
    updateUrl: 'https://github.com/triple030/reHLSW/releases/latest/download/update.json',
  );

  test('SEC-05a: Updater.download deletes partial target file on DownloadError', () async {
    final fs = MemFs()..write('/app/rehlsw.exe', <int>[1, 2, 3]);
    final clock = FakeClock(DateTime.utc(2026, 12, 11));
    final http = _StubTransport((_) async => HttpAns(
      200,
      const <String, String>{'content-length': '10'},
      Stream<Uint8List>.fromIterable(<Uint8List>[
        Uint8List.fromList(<int>[1, 2, 3]),
      ]),
    ));
    final updater = Updater(
      source: src,
      plain: http,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'test',
      publicKey: testPub,
    );
    final info = UpdateInfo(
      '1.0.1',
      'https://github.com/triple030/reHLSW/releases/download/v1.0.1/rehlsw.exe',
      10,
      c.sha256.convert(List<int>.filled(10, 1)).toString(),
    );

    await expectLater(updater.download(info), throwsA(isA<DownloadError>()));
    expect(fs.exists(updater.setupFile), isFalse);
  });

  test('SEC-05b: Updater.download enforces hard total deadline across trickle chunks', () async {
    final fs = MemFs()..write('/app/rehlsw.exe', <int>[1, 2, 3]);
    final clock = FakeClock(DateTime.utc(2026, 12, 11, 12));
    Stream<Uint8List> trickle() async* {
      for (var i = 0; i < 5; i++) {
        clock.advance(const Duration(minutes: 6));
        yield Uint8List.fromList(<int>[i]);
      }
    }

    final http = _StubTransport((_) async => HttpAns(200, const <String, String>{'content-length': '5'}, trickle()));
    final updater = Updater(
      source: src,
      plain: http,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'test',
      publicKey: testPub,
    );
    final info = UpdateInfo(
      '1.0.1',
      'https://github.com/triple030/reHLSW/releases/download/v1.0.1/rehlsw.exe',
      5,
      c.sha256.convert(<int>[0, 1, 2, 3, 4]).toString(),
    );

    await expectLater(updater.download(info), throwsA(isA<DownloadError>()));
    expect(fs.exists(updater.setupFile), isFalse);
  });

  test('SEC-05c: UpdateList.read rejects expired optional until timestamp and accepts valid until', () {
    final sha = c.sha256.convert(<int>[1, 2, 3]).toString();
    final expired = _signList(<String, Object?>{
      'schema': 1,
      'version': '1.0.1',
      'published': '2026-12-11',
      'until': '2026-12-10T00:00:00Z',
      'files': <String, Object?>{
        'win-x64': <String, Object?>{
          'url': 'https://github.com/triple030/reHLSW/releases/download/v1.0.1/setup.exe',
          'size': 3,
          'sha256': sha,
        },
      },
    });
    expect(
      () => UpdateList.read(
        expired,
        current: '1.0.0',
        rid: 'win-x64',
        publicKey: testPub,
        lastPublished: '',
        source: src,
        now: DateTime.utc(2026, 12, 11, 12),
      ),
      throwsA(isA<DataError>()),
    );

    final valid = _signList(<String, Object?>{
      'schema': 1,
      'version': '1.0.1',
      'published': '2026-12-11',
      'until': '2027-01-11T00:00:00Z',
      'files': <String, Object?>{
        'win-x64': <String, Object?>{
          'url': 'https://github.com/triple030/reHLSW/releases/download/v1.0.1/setup.exe',
          'size': 3,
          'sha256': sha,
        },
      },
    });
    final info = UpdateList.read(
      valid,
      current: '1.0.0',
      rid: 'win-x64',
      publicKey: testPub,
      lastPublished: '',
      source: src,
      now: DateTime.utc(2026, 12, 11, 12),
    );
    expect(info?.version, '1.0.1');
  });

  test('releaseTrustedKeys provisions distinct valid primary-2026 and backup-2026 P-256 keys', () {
    expect(releasePublicKey, isNotEmpty);
    expect(releaseBackupPublicKey, isNotEmpty);
    expect(releasePublicKey, isNot(equals(releaseBackupPublicKey)));
    expect(p256PublicKey(releasePublicKey), isNotNull);
    expect(p256PublicKey(releaseBackupPublicKey), isNotNull);
    expect(releaseTrustedKeys['primary-2026'], releasePublicKey);
    expect(releaseTrustedKeys['backup-2026'], releaseBackupPublicKey);
  });

  test('UpdateList supports multiple trustedKeys, backup key, keyId, and signed rotateKey', () {
    final backupKey = newP256Key();
    final backupPub = p256PublicKeyBase64(backupKey);
    final nextPrimaryKey = newP256Key();
    final nextPrimaryPub = p256PublicKeyBase64(nextPrimaryKey);
    final rogueKey = newP256Key();
    final sha = c.sha256.convert(<int>[1, 2, 3]).toString();
    final trusted = <String, String>{
      'primary-2026': testPub,
      'backup-2026': backupPub,
      'empty-slot': '',
    };
    final payloadBytes = Uint8List.fromList(utf8.encode(jsonEncode(<String, Object?>{
      'schema': 1,
      'version': '1.0.2',
      'published': '2026-12-19',
      'until': '2027-06-17T00:00:00Z',
      'rotateKey': nextPrimaryPub,
      'files': <String, Object?>{
        'win-x64': <String, Object?>{
          'url': 'https://github.com/triple030/reHLSW/releases/download/v1.0.2/rehlsw-1.0.2-setup.exe',
          'size': 3,
          'sha256': sha,
        },
      },
    })));

    // Legacy envelope without keyId signed by backup key still verifies against trustedKeys.
    final backupNoId = signedEnvelope(payloadBytes, backupKey);
    final info1 = UpdateList.read(
      backupNoId,
      current: '1.0.0',
      rid: 'win-x64',
      publicKey: testPub,
      trustedKeys: trusted,
      lastPublished: '',
      source: src,
    );
    expect(info1?.version, '1.0.2');
    expect(info1?.rotateKey, nextPrimaryPub);

    // Explicit keyId selects exact trusted key.
    final backupWithId = signedEnvelope(payloadBytes, backupKey, keyId: 'backup-2026');
    final info2 = UpdateList.read(
      backupWithId,
      current: '1.0.0',
      rid: 'win-x64',
      publicKey: testPub,
      trustedKeys: trusted,
      lastPublished: '',
      source: src,
    );
    expect(info2?.version, '1.0.2');

    // Wrong keyId (pointing at primary key while signed by backup key) is rejected.
    final wrongId = signedEnvelope(payloadBytes, backupKey, keyId: 'primary-2026');
    expect(
      () => UpdateList.read(wrongId, current: '1.0.0', rid: 'win-x64', publicKey: testPub, trustedKeys: trusted, lastPublished: '', source: src),
      throwsA(isA<DataError>()),
    );

    // Unknown keyId is rejected.
    final unknownId = signedEnvelope(payloadBytes, backupKey, keyId: 'unknown-key');
    expect(
      () => UpdateList.read(unknownId, current: '1.0.0', rid: 'win-x64', publicKey: testPub, trustedKeys: trusted, lastPublished: '', source: src),
      throwsA(isA<DataError>()),
    );

    // Untrusted key is rejected.
    final rogue = signedEnvelope(payloadBytes, rogueKey);
    expect(
      () => UpdateList.read(rogue, current: '1.0.0', rid: 'win-x64', publicKey: testPub, trustedKeys: trusted, lastPublished: '', source: src),
      throwsA(isA<DataError>()),
    );

    // Invalid rotateKey in signed payload is rejected.
    final badRotate = signedEnvelope(
      Uint8List.fromList(utf8.encode(jsonEncode(<String, Object?>{
        'schema': 1,
        'version': '1.0.2',
        'published': '2026-12-19',
        'until': '2027-06-17T00:00:00Z',
        'rotateKey': 'not-a-valid-p256-spki',
        'files': <String, Object?>{
          'win-x64': <String, Object?>{
            'url': 'https://github.com/triple030/reHLSW/releases/download/v1.0.2/rehlsw-1.0.2-setup.exe',
            'size': 3,
            'sha256': sha,
          },
        },
      }))),
      testKey,
    );
    expect(
      () => UpdateList.read(badRotate, current: '1.0.0', rid: 'win-x64', publicKey: testPub, trustedKeys: trusted, lastPublished: '', source: src),
      throwsA(isA<DataError>()),
    );
  });

  test('Updater downloads setup installer into a dedicated temp directory, not beside rehlsw.exe', () async {
    final fs = MemFs()..write('/app/rehlsw.exe', <int>[1, 2, 3]);
    final body = Uint8List.fromList(<int>[9, 8, 7, 6]);
    final http = _StubTransport((_) async => HttpAns(200, <String, String>{'content-length': '${body.length}'}, Stream<Uint8List>.value(body)));
    final updater = Updater(
      source: src,
      plain: http,
      fs: fs,
      clock: FakeClock(DateTime.utc(2026, 12, 24)),
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'test',
      publicKey: testPub,
      tempDir: '/sys-tmp',
    );
    expect(updater.setupFile, matches(RegExp(r'^/sys-tmp/rehlsw-updates/stage-1-[0-9a-f]{16}/rehlsw-update-setup\.exe$')));
    final info = UpdateInfo(
      '1.0.1',
      'https://github.com/triple030/reHLSW/releases/download/v1.0.1/rehlsw-1.0.1-setup.exe',
      body.length,
      c.sha256.convert(body).toString(),
    );
    final saved = await updater.download(info);
    expect(saved, matches(RegExp(r'^/sys-tmp/rehlsw-updates/stage-1-[0-9a-f]{16}/rehlsw-update-setup\.exe$')));
    expect(saved, updater.setupFile);
    expect(fs.exists('/app/rehlsw.exe.setup.exe'), isFalse);
    expect(fs.read(saved), body);
    await updater.cleanUp();
    expect(fs.exists(saved), isFalse);
  });

  test('Updater.download marks downloaded setup file with MOTW hostUrl before launch', () async {
    final marked = <(String, String?)>[];
    final fs = _MotwMemFs(marked)..write('/app/rehlsw.exe', <int>[1, 2, 3]);
    final body = Uint8List.fromList(<int>[0x4D, 0x5A, 0x90, 0x00]);
    final http = _StubTransport((_) async => HttpAns(200, <String, String>{'content-length': '${body.length}'}, Stream<Uint8List>.value(body)));
    final updater = Updater(
      source: src,
      plain: http,
      fs: fs,
      clock: FakeClock(DateTime.utc(2026, 12, 24)),
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'test',
      publicKey: testPub,
      tempDir: '/sys-tmp',
    );
    const url = 'https://github.com/triple030/reHLSW/releases/download/v1.0.2/rehlsw-1.0.2-setup.exe';
    final info = UpdateInfo('1.0.2', url, body.length, c.sha256.convert(body).toString());
    final saved = await updater.download(info);
    expect(marked, <(String, String?)>[(saved, url)]);
  });

  test('Updater refuses http downgrade redirects and uses unique private staging paths per download', () async {
    final fs = MemFs()..write('/app/rehlsw.exe', <int>[1, 2, 3]);
    final body = Uint8List.fromList(<int>[1, 2, 3, 4]);
    final downgradeHttp = _StubTransport((_) async => HttpAns(302, const {'location': 'http://github.com/triple030/reHLSW/setup.exe'}, const Stream.empty()));
    final uDown = Updater(
      source: src,
      plain: downgradeHttp,
      fs: fs,
      clock: FakeClock(DateTime.utc(2026, 12, 24)),
      program: '/app/rehlsw.exe',
      pid: 7,
      userAgent: 'test',
      publicKey: testPub,
      environment: const {'LOCALAPPDATA': r'C:\Users\Alice\AppData\Local', 'TEMP': r'C:\SharedTemp'},
    );
    expect(uDown.setupFile, startsWith(r'C:\Users\Alice\AppData\Local'));
    expect(uDown.setupFile, isNot(contains('SharedTemp')));
    final info = UpdateInfo('1.0.2', 'https://github.com/triple030/reHLSW/releases/download/v1.0.2/setup.exe', body.length, c.sha256.convert(body).toString());
    await expectLater(uDown.download(info), throwsA(isA<LookError>()));

    final okHttp = _StubTransport((_) async => HttpAns(200, <String, String>{'content-length': '${body.length}'}, Stream<Uint8List>.value(body)));
    final uOk = Updater(
      source: src,
      plain: okHttp,
      fs: fs,
      clock: FakeClock(DateTime.utc(2026, 12, 24)),
      program: '/app/rehlsw.exe',
      pid: 7,
      userAgent: 'test',
      publicKey: testPub,
      environment: const {'LOCALAPPDATA': r'C:\Users\Alice\AppData\Local'},
    );
    final p1 = await uOk.download(info);
    final p2 = await uOk.download(info);
    expect(p1, isNot(p2));
    await uOk.cleanUp();
    expect(fs.exists(p1), isFalse);
    expect(fs.exists(p2), isFalse);
  });

  test('UpdateList.read requires until, caps lifetime at 200 days, and ReleaseManifest.payload writes 180-day until', () {
    final sha = c.sha256.convert(<int>[1, 2, 3]).toString();
    final noUntil = _signList(<String, Object?>{
      'schema': 1,
      'version': '1.0.1',
      'published': '2026-12-11',
      'files': <String, Object?>{
        'win-x64': <String, Object?>{'url': 'https://github.com/triple030/reHLSW/releases/download/v1.0.1/setup.exe', 'size': 3, 'sha256': sha},
      },
    });
    expect(
      () => UpdateList.read(noUntil, current: '1.0.0', rid: 'win-x64', publicKey: testPub, lastPublished: '', source: src),
      throwsA(isA<DataError>().having((e) => e.message, 'm', UpdateList.noDate)),
    );

    final tooFar = _signList(<String, Object?>{
      'schema': 1,
      'version': '1.0.1',
      'published': '2026-12-11',
      'until': '2027-07-05T00:00:00Z', // 206 days > 200 days
      'files': <String, Object?>{
        'win-x64': <String, Object?>{'url': 'https://github.com/triple030/reHLSW/releases/download/v1.0.1/setup.exe', 'size': 3, 'sha256': sha},
      },
    });
    expect(
      () => UpdateList.read(tooFar, current: '1.0.0', rid: 'win-x64', publicKey: testPub, lastPublished: '', source: src),
      throwsA(isA<DataError>().having((e) => e.message, 'm', UpdateList.noDate)),
    );

    final now = DateTime.utc(2026, 12, 24, 12);
    final raw = ReleaseManifest.payload(
      version: '1.0.3',
      baseUrl: 'https://github.com/triple030/reHLSW/releases/download/v1.0.3',
      files: const {'win-x64': ('setup.exe', [1, 2, 3])},
      notes: const [],
      now: now,
    );
    final doc = jsonDecode(utf8.decode(raw)) as Map<String, Object?>;
    expect(doc['until'], '2027-06-22T12:00:00Z');
    final env = signedEnvelope(raw, testKey);
    final info = UpdateList.read(env, current: '1.0.0', rid: 'win-x64', publicKey: testPub, lastPublished: '', source: src, now: now);
    expect(info?.version, '1.0.3');
  });

  test('IoFs rejects symlinks in mkdirs, open, writeAtomic and unlinks dangling symlinks in delete', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw_iofs_sym_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    const fs = IoFs();
    final sep = Platform.pathSeparator;
    final dangling = '${dir.path}${sep}dangling.bin';
    var linksSupported = true;
    try {
      Link(dangling).createSync('${dir.path}${sep}nonexistent.target');
    } on FileSystemException {
      linksSupported = false;
    }
    if (!linksSupported) return;

    expect(() => fs.open(dangling), throwsA(isA<FsError>()));
    expect(() => fs.writeAtomic(dangling, const [1, 2]), throwsA(isA<FsError>()));
    expect(() => fs.mkdirs('$dangling${sep}child'), throwsA(isA<FsError>()));
    expect(() => fs.copy(dangling, '${dir.path}${sep}copied-dangling.bin'), throwsA(isA<FsError>()));
    expect(File('${dir.path}${sep}copied-dangling.bin').existsSync(), isFalse);

    final srcFile = File('${dir.path}${sep}real.bin')..writeAsBytesSync(const [7, 8, 9]);
    final srcLink = '${dir.path}${sep}src-link.bin';
    Link(srcLink).createSync(srcFile.path);
    final dstOut = '${dir.path}${sep}dst-out.bin';
    expect(() => fs.copy(srcLink, dstOut), throwsA(isA<FsError>()));
    expect(File(dstOut).existsSync(), isFalse);

    final realSub = Directory('${dir.path}${sep}real-sub')..createSync();
    final subFile = File('${realSub.path}${sep}inside.bin')..writeAsBytesSync(const [4, 5, 6]);
    final linkSub = '${dir.path}${sep}link-sub';
    var dirLinksSupported = true;
    try {
      Link(linkSub).createSync(realSub.path);
    } on FileSystemException {
      dirLinksSupported = false;
    }
    if (dirLinksSupported) {
      expect(() => fs.copy('$linkSub${sep}inside.bin', dstOut), throwsA(isA<FsError>()));
      expect(File(dstOut).existsSync(), isFalse);
    }

    final plainCopy = '${dir.path}${sep}plain-copy.bin';
    fs.copy(srcFile.path, plainCopy);
    expect(File(plainCopy).readAsBytesSync(), const [7, 8, 9]);
    expect(subFile.readAsBytesSync(), const [4, 5, 6]);

    fs.delete(dangling);
    expect(FileSystemEntity.typeSync(dangling, followLinks: false), FileSystemEntityType.notFound);
  });

  test('Updater uses scoped fallback temp dir, masks mode with 0700, and deletes target on Content-Length mismatch', () async {
    final fs = MemFs()..write('/app/rehlsw.exe', <int>[1, 2, 3]);
    fs.setMode('/app/rehlsw.exe', 0x1ED);
    final body = Uint8List.fromList(<int>[1, 2, 3, 4]);
    final okHttp = _StubTransport((_) async => HttpAns(200, <String, String>{'content-length': '${body.length}'}, Stream<Uint8List>.value(body)));
    final u = Updater(
      source: src,
      plain: okHttp,
      fs: fs,
      clock: FakeClock(DateTime.utc(2026, 12, 24)),
      program: '/app/rehlsw.exe',
      pid: 99,
      userAgent: 'test',
      publicKey: testPub,
      environment: const {'TMPDIR': '/shared-tmp'},
    );
    expect(u.setupFile, matches(RegExp(r'^/shared-tmp/rehlsw-updates-(u\d+|p99)/stage-99-[0-9a-f]{16}/rehlsw-update-setup\.exe$')));
    final info = UpdateInfo('1.0.2', 'https://github.com/triple030/reHLSW/releases/download/v1.0.2/setup.exe', body.length, c.sha256.convert(body).toString());
    final saved = await u.download(info);
    expect(fs.mode(saved), 0x1C0);

    final badClHttp = _StubTransport((_) async => HttpAns(200, const {'content-length': '999'}, Stream<Uint8List>.value(body)));
    final uBad = Updater(
      source: src,
      plain: badClHttp,
      fs: fs,
      clock: FakeClock(DateTime.utc(2026, 12, 24)),
      program: '/app/rehlsw.exe',
      pid: 99,
      userAgent: 'test',
      publicKey: testPub,
      tempDir: '/sys-tmp',
    );
    await expectLater(uBad.download(info), throwsA(isA<DownloadError>()));
    expect(fs.exists(uBad.setupFile), isFalse);
    expect(fs.dirExists(parentOf(uBad.setupFile)), isFalse);
  });

  test('Updater.cleanUp skips live-PID and recent stage dirs and removes dead probes', () async {
    final tmp = Directory.systemTemp.createTempSync('rehlsw-stage-clean-');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    const fs = IoFs();
    final exe = '${tmp.path}/rehlsw.exe';
    File(exe).writeAsStringSync('bin');
    final u = Updater(
      source: src,
      plain: _StubTransport((_) async => HttpAns.bytes(404, const {}, const [])),
      fs: fs,
      clock: FakeClock(DateTime.utc(2026, 12, 24)),
      program: exe,
      pid: 99999991,
      userAgent: 'test',
      publicKey: testPub,
      tempDir: tmp.path,
    );
    final base = '${tmp.path}/rehlsw-updates';
    final liveDir = Directory('$base/stage-$pid-live1234567890ab')..createSync(recursive: true);
    File('${liveDir.path}/rehlsw-update-setup.exe').writeAsBytesSync([1]);
    final recentDeadDir = Directory('$base/stage-99999992-recent12345678')..createSync(recursive: true);
    File('${recentDeadDir.path}/rehlsw-update-setup.exe').writeAsBytesSync([1]);
    final ownProbe = File('$exe.w99999991')..writeAsBytesSync(const []);
    final liveProbe = File('$exe.w$pid')..writeAsBytesSync(const []);

    await u.cleanUp();
    expect(liveDir.existsSync(), isTrue);
    expect(recentDeadDir.existsSync(), isTrue);
    expect(ownProbe.existsSync(), isFalse);
    expect(liveProbe.existsSync(), isTrue);
  });

  test('UpdateService.stop prevents timer re-arming and install cleans staged file and guard on failures', () async {
    final clock = FakeClock(DateTime.utc(2026, 12, 24));
    final timers = FakeTimers(clock);
    final fs = MemFs()
      ..write('/app/rehlsw.exe', [1])
      ..write('/app/data/app.so', [1])
      ..write('/app/unins000.exe', [1]);
    final body = Uint8List.fromList([1, 2, 3, 4]);
    final info = UpdateInfo('1.0.2', 'https://github.com/triple030/reHLSW/releases/download/v1.0.2/setup.exe', body.length, c.sha256.convert(body).toString());
    final lookCompleter = Completer<HttpAns>();
    var calls = 0;
    final net = _StubTransport((req) {
      calls++;
      if (req.url.path.endsWith('update.json')) return lookCompleter.future;
      return Future.value(HttpAns.bytes(200, {'content-length': '${body.length}'}, body));
    });
    final up = Updater(
      source: src,
      plain: net,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 12,
      userAgent: 'test',
      publicKey: testPub,
      tempDir: '/sys-tmp',
    );
    final guard = UpdateGuard(fs: fs, dataDir: '/app/profile', exe: '/app/rehlsw.exe', clock: clock, windows: true);
    final svc = UpdateService(
      updater: up,
      guard: guard,
      clock: clock,
      timers: timers,
      current: '1.0.0',
      rid: 'win-x64',
      getSetting: (_) => '',
      setSetting: (_, _) {},
      gameRunning: () => false,
      launch: (_, _) async => throw StateError('spawn failed'),
      exit: () {},
      holdSetup: (f, _) => HeldSetup(f, () {}),
    );
    svc.start();
    await timers.advance(UpdateFlow.firstLook);
    expect(calls, 1);
    svc.stop();
    lookCompleter.complete(HttpAns.bytes(404, const {}, const []));
    await Future<void>.delayed(Duration.zero);
    await timers.advance(const Duration(hours: 25));
    expect(calls, 1, reason: 'stopped service must not re-arm automatic check');

    // Launch throws: staged installer and guard state must both be cleaned up.
    final err = await svc.install(info);
    expect(err, isNotNull);
    expect(fs.exists(up.setupFile), isFalse);
    expect(fs.dirExists(parentOf(up.setupFile)), isFalse);
    expect(fs.exists(guard.stateFile), isFalse);
    expect(guard.holds, isFalse);

    // holdSetup == null on Windows: staged installer must be removed.
    final svcNoHold = UpdateService(
      updater: up,
      guard: guard,
      clock: clock,
      timers: timers,
      current: '1.0.0',
      rid: 'win-x64',
      getSetting: (_) => '',
      setSetting: (_, _) {},
      gameRunning: () => false,
      launch: (_, _) async {},
      exit: () {},
    );
    expect(await svcNoHold.install(info), contains('Installer verification hold is not available'));
    expect(fs.exists(up.setupFile), isFalse);
    expect(fs.dirExists(parentOf(up.setupFile)), isFalse);
  });

  test('UpdateFlow ETag sanitization enforces strict RFC 9110 syntax and scoped TTL/until binding', () {
    const sourceUrl = 'https://github.com/triple030/reHLSW/releases/latest/download/update.json';
    final now = DateTime.utc(2026, 12, 28, 12);
    final until = DateTime.utc(2027, 6, 20);

    expect(UpdateFlow.sanitizeEtag('"0x8DF62786B9D9873"'), '"0x8DF62786B9D9873"');
    expect(UpdateFlow.sanitizeEtag(' W/"abc-123" '), 'W/"abc-123"');
    expect(UpdateFlow.sanitizeEtag('"a|b"'), '"a|b"');
    expect(UpdateFlow.sanitizeEtag('"${'a' * 254}"'), '"${'a' * 254}"');
    expect(UpdateFlow.sanitizeEtag('W/"${'a' * 252}"'), 'W/"${'a' * 252}"');

    for (final bad in <String?>[
      null,
      '',
      '   ',
      '*',
      '""',
      'W/""',
      'w/"abc"',
      'unquoted',
      'a' * 256,
      '"a", "b"',
      '"a", *',
      '"a b"',
      '"a" "b"',
      '"abc"\r\nX-Injected: 1',
      '"abc"\r\n',
      '\n"abc"',
      '"abc"\x00',
      '"abc"\x1F',
      '"abc"\x7F',
      '"abc\u00E9"',
      '"${'a' * 255}"',
      'W/"${'a' * 253}"',
    ]) {
      expect(UpdateFlow.sanitizeEtag(bad), isNull, reason: 'bad etag: $bad');
    }

    final encoded = UpdateFlow.encodeEtag(
      currentVersion: '1.0.0',
      rid: 'win-x64',
      sourceUrl: sourceUrl,
      verifiedAt: now,
      until: until,
      rawEtag: '"ok|pipe"',
    );
    expect(encoded, isNotEmpty);
    expect(
      UpdateFlow.decodeEtag(encoded, currentVersion: '1.0.0', rid: 'win-x64', sourceUrl: sourceUrl, now: now),
      '"ok|pipe"',
    );
    expect(
      UpdateFlow.encodeEtag(
        currentVersion: '1.0.0',
        rid: 'win-x64',
        sourceUrl: sourceUrl,
        verifiedAt: now,
        until: until,
        rawEtag: '"bad"\r\nEvil: 1',
      ),
      '',
    );

    // Mismatched version, rid, or sourceUrl invalidates cached ETag.
    expect(UpdateFlow.decodeEtag(encoded, currentVersion: '1.1.0', rid: 'win-x64', sourceUrl: sourceUrl, now: now), '');
    expect(UpdateFlow.decodeEtag(encoded, currentVersion: '1.0.0', rid: 'linux-x64', sourceUrl: sourceUrl, now: now), '');
    expect(
      UpdateFlow.decodeEtag(encoded, currentVersion: '1.0.0', rid: 'win-x64', sourceUrl: 'https://other.example/update.json', now: now),
      '',
    );

    // 7-day max TTL enforcement.
    expect(
      UpdateFlow.decodeEtag(
        encoded,
        currentVersion: '1.0.0',
        rid: 'win-x64',
        sourceUrl: sourceUrl,
        now: now.add(const Duration(days: 6, hours: 23, minutes: 59, seconds: 59)),
      ),
      '"ok|pipe"',
    );
    expect(
      UpdateFlow.decodeEtag(
        encoded,
        currentVersion: '1.0.0',
        rid: 'win-x64',
        sourceUrl: sourceUrl,
        now: now.add(UpdateFlow.maxEtagAge),
      ),
      '',
    );

    // Clock rollback invalidates cached ETag.
    expect(
      UpdateFlow.decodeEtag(
        encoded,
        currentVersion: '1.0.0',
        rid: 'win-x64',
        sourceUrl: sourceUrl,
        now: now.subtract(const Duration(seconds: 1)),
      ),
      '',
    );

    // Manifest `until` expiry invalidates cached ETag even within 7-day TTL.
    final shortUntil = now.add(const Duration(hours: 2));
    final shortEncoded = UpdateFlow.encodeEtag(
      currentVersion: '1.0.0',
      rid: 'win-x64',
      sourceUrl: sourceUrl,
      verifiedAt: now,
      until: shortUntil,
      rawEtag: '"short"',
    );
    expect(
      UpdateFlow.decodeEtag(
        shortEncoded,
        currentVersion: '1.0.0',
        rid: 'win-x64',
        sourceUrl: sourceUrl,
        now: shortUntil.subtract(const Duration(seconds: 1)),
      ),
      '"short"',
    );
    expect(
      UpdateFlow.decodeEtag(
        shortEncoded,
        currentVersion: '1.0.0',
        rid: 'win-x64',
        sourceUrl: sourceUrl,
        now: shortUntil,
      ),
      '',
    );

    // Out-of-range verifiedSec / untilSec values return '' without throwing DateTime range errors.
    final srcHash = encoded.split('|')[2];
    final validVerifiedSec = now.millisecondsSinceEpoch ~/ 1000;
    for (final badRange in <String>[
      '1.0.0|win-x64|$srcHash|253402300800|0|"ok"',
      '1.0.0|win-x64|$srcHash|999999999999999|0|"ok"',
      '1.0.0|win-x64|$srcHash|99999999999999999999999|0|"ok"',
      '1.0.0|win-x64|$srcHash|0|0|"ok"',
      '1.0.0|win-x64|$srcHash|$validVerifiedSec|253402300800|"ok"',
      '1.0.0|win-x64|$srcHash|$validVerifiedSec|999999999999999|"ok"',
    ]) {
      expect(
        UpdateFlow.decodeEtag(badRange, currentVersion: '1.0.0', rid: 'win-x64', sourceUrl: sourceUrl, now: now),
        '',
        reason: 'out-of-range epoch: $badRange',
      );
    }

    // Legacy 2-part format and malformed strings are rejected.
    expect(UpdateFlow.decodeEtag('1.0.0|"ok"', currentVersion: '1.0.0', rid: 'win-x64', sourceUrl: sourceUrl, now: now), '');
    expect(UpdateFlow.decodeEtag('no-separator', currentVersion: '1.0.0', rid: 'win-x64', sourceUrl: sourceUrl, now: now), '');
    expect(keyDef('update.etag')?.kind, KeyKind.text);
    expect(keyDef('update.etag')?.def, '');
    expect(isDroppedKey('update.etag'), isFalse);
  });

  test('Updater.check forwards If-None-Match across allowed HTTPS redirects, never persists 304 ETag, retries mismatched 304, and rejects unsafe cases', () async {
    const etag = '"0x8DF62786B9D9873"';
    final fs = MemFs()..write('/app/rehlsw.exe', <int>[1, 2, 3]);
    final clock = FakeClock(DateTime.utc(2026, 12, 28, 12));
    final sent = <HttpReq>[];
    final redirectNet = _StubTransport((req) async {
      sent.add(req);
      final u = req.url.toString();
      if (u == 'https://github.com/triple030/reHLSW/releases/latest/download/update.json') {
        return HttpAns.bytes(302, const {'location': 'https://github.com/triple030/reHLSW/releases/download/v1.0.0/update.json'}, const []);
      }
      if (u == 'https://github.com/triple030/reHLSW/releases/download/v1.0.0/update.json') {
        return HttpAns.bytes(302, const {'location': 'https://release-assets.githubusercontent.com/asset/update.json?sig=1'}, const []);
      }
      return HttpAns.bytes(304, const {'ETag': etag}, const []);
    });

    final updater = Updater(
      source: src,
      plain: redirectNet,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
    );
    var looked = '';
    var etagCalls = 0;
    final res = await updater.check(
      current: '1.0.0',
      rid: 'win-x64',
      lastPublished: '',
      ifNoneMatch: etag,
      onPublished: (_) {},
      onLooked: (w) => looked = w,
      onEtag: (_, _) => etagCalls++,
    );
    expect(res, isNull);
    expect(looked, clock.now().toIso8601String());
    expect(etagCalls, 0, reason: '304 Not Modified must never overwrite stored ETag');
    expect(sent.length, 3);
    for (final req in sent) {
      expect(req.headers['If-None-Match'], etag, reason: 'missing If-None-Match on ${req.url}');
    }

    // 304 with no ETag header also succeeds without touching stored ETag.
    final noEtag304Net = _StubTransport((_) async => HttpAns.bytes(304, const {}, const []));
    final noEtag304Updater = Updater(
      source: src,
      plain: noEtag304Net,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
    );
    var noEtagCalls = 0;
    expect(
      await noEtag304Updater.check(
        current: '1.0.0',
        rid: 'win-x64',
        lastPublished: '',
        ifNoneMatch: etag,
        onPublished: (_) {},
        onLooked: (_) {},
        onEtag: (_, _) => noEtagCalls++,
      ),
      isNull,
    );
    expect(noEtagCalls, 0);

    // 304 with mismatched ETag clears cache and retries unconditionally once to verify signed 200 OK.
    final sha = c.sha256.convert(<int>[1, 2, 3]).toString();
    final sameVerList = _signList(<String, Object?>{
      'schema': 1,
      'version': '1.0.0',
      'published': '2026-12-25',
      'until': '2027-06-20T00:00:00Z',
      'files': <String, Object?>{
        'win-x64': <String, Object?>{
          'url': 'https://github.com/triple030/reHLSW/releases/download/v1.0.0/setup.exe',
          'size': 3,
          'sha256': sha,
        },
      },
    });
    final mismatchReqs = <HttpReq>[];
    final mismatchNet = _StubTransport((req) async {
      mismatchReqs.add(req);
      if (req.headers.containsKey('If-None-Match')) {
        return HttpAns.bytes(304, const {'ETag': '"different-etag"'}, const []);
      }
      return HttpAns.bytes(200, const {'ETag': '"fresh-200"'}, utf8.encode(sameVerList));
    });
    final mismatchUpdater = Updater(
      source: src,
      plain: mismatchNet,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
    );
    final mismatchEvents = <(String, DateTime?)>[];
    final mismatchRes = await mismatchUpdater.check(
      current: '1.0.0',
      rid: 'win-x64',
      lastPublished: '',
      ifNoneMatch: etag,
      onPublished: (_) {},
      onLooked: (_) {},
      onEtag: (e, u) => mismatchEvents.add((e, u)),
    );
    expect(mismatchRes, isNull);
    expect(mismatchReqs.length, 2);
    expect(mismatchReqs[0].headers['If-None-Match'], etag);
    expect(mismatchReqs[1].headers.containsKey('If-None-Match'), isFalse);
    expect(mismatchEvents, <(String, DateTime?)>[
      ('', null),
      ('"fresh-200"', DateTime.utc(2027, 6, 20)),
    ]);

    // 304 with weak-equivalent ETag matches without overwriting stored ETag.
    final weak304Net = _StubTransport((_) async => HttpAns.bytes(304, const {'ETag': 'W/$etag'}, const []));
    final weak304Updater = Updater(
      source: src,
      plain: weak304Net,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
    );
    var weakCalls = 0;
    expect(
      await weak304Updater.check(
        current: '1.0.0',
        rid: 'win-x64',
        lastPublished: '',
        ifNoneMatch: etag,
        onPublished: (_) {},
        onLooked: (_) {},
        onEtag: (_, _) => weakCalls++,
      ),
      isNull,
    );
    expect(weakCalls, 0);

    // 304 with malformed ETag clears cache and retries once; repeated 304 fails closed.
    final bad304Reqs = <HttpReq>[];
    final bad304Net = _StubTransport((req) async {
      bad304Reqs.add(req);
      return HttpAns.bytes(304, const {'ETag': '"a", "b"'}, const []);
    });
    final bad304Updater = Updater(
      source: src,
      plain: bad304Net,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
    );
    final bad304Events = <(String, DateTime?)>[];
    await expectLater(
      bad304Updater.check(
        current: '1.0.0',
        rid: 'win-x64',
        lastPublished: '',
        ifNoneMatch: etag,
        onPublished: (_) {},
        onLooked: (_) {},
        onEtag: (e, u) => bad304Events.add((e, u)),
      ),
      throwsA(isA<LookError>()),
    );
    expect(bad304Reqs.length, 2);
    expect(bad304Reqs[1].headers.containsKey('If-None-Match'), isFalse);
    expect(bad304Events, <(String, DateTime?)>[('', null)]);

    // 304 with present-but-empty or whitespace-only ETag clears cache and retries unconditionally.
    for (final emptyEtag in const <String>['', '   ']) {
      final emptyReqs = <HttpReq>[];
      final emptyNet = _StubTransport((req) async {
        emptyReqs.add(req);
        if (req.headers.containsKey('If-None-Match')) {
          return HttpAns.bytes(304, <String, String>{'ETag': emptyEtag}, const []);
        }
        return HttpAns.bytes(200, const {'ETag': '"retried-ok"'}, utf8.encode(sameVerList));
      });
      final emptyUpdater = Updater(
        source: src,
        plain: emptyNet,
        fs: fs,
        clock: clock,
        program: '/app/rehlsw.exe',
        pid: 1,
        userAgent: 'reHLSW/1.0.0',
        publicKey: testPub,
      );
      final emptyEvents = <(String, DateTime?)>[];
      final emptyRes = await emptyUpdater.check(
        current: '1.0.0',
        rid: 'win-x64',
        lastPublished: '',
        ifNoneMatch: etag,
        onPublished: (_) {},
        onLooked: (_) {},
        onEtag: (e, u) => emptyEvents.add((e, u)),
      );
      expect(emptyRes, isNull);
      expect(emptyReqs.length, 2, reason: 'empty ETag "$emptyEtag" on 304 must retry unconditionally');
      expect(emptyReqs[0].headers['If-None-Match'], etag);
      expect(emptyReqs[1].headers.containsKey('If-None-Match'), isFalse);
      expect(emptyEvents, <(String, DateTime?)>[
        ('', null),
        ('"retried-ok"', DateTime.utc(2027, 6, 20)),
      ]);
    }

    // Unsolicited 304 (no If-None-Match sent) must fail closed.
    await expectLater(
      updater.check(
        current: '1.0.0',
        rid: 'win-x64',
        lastPublished: '',
        onPublished: (_) {},
        onLooked: (_) {},
      ),
      throwsA(isA<LookError>()),
    );

    // Malicious ETag in If-None-Match is stripped before sending, and malicious response ETag is never persisted.
    final badHeaderSent = <HttpReq>[];
    final poisonNet = _StubTransport((req) async {
      badHeaderSent.add(req);
      return HttpAns.bytes(200, const {'ETag': '"evil"\r\nX-Injected: 1'}, utf8.encode(sameVerList));
    });
    final poisonUpdater = Updater(
      source: src,
      plain: poisonNet,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
    );
    var gotEtag = 'unchanged';
    await poisonUpdater.check(
      current: '1.0.0',
      rid: 'win-x64',
      lastPublished: '',
      ifNoneMatch: '"poison"\r\nX-Bad: 1',
      onPublished: (_) {},
      onLooked: (_) {},
      onEtag: (e, _) => gotEtag = e,
    );
    expect(badHeaderSent.single.headers.containsKey('If-None-Match'), isFalse);
    expect(gotEtag, '');

    // Unsigned 200 OK with valid ETag must throw DataError and never call onEtag.
    final unsignedNet = _StubTransport((_) async => HttpAns.bytes(200, const {'ETag': etag}, utf8.encode('not-signed')));
    final unsignedUpdater = Updater(
      source: src,
      plain: unsignedNet,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
    );
    var calledEtag = false;
    await expectLater(
      unsignedUpdater.check(
        current: '1.0.0',
        rid: 'win-x64',
        lastPublished: '',
        onPublished: (_) {},
        onLooked: (_) {},
        onEtag: (_, _) => calledEtag = true,
      ),
      throwsA(isA<DataError>()),
    );
    expect(calledEtag, isFalse);

    // Redirect to disallowed host is refused before forwarding If-None-Match.
    final evilSent = <HttpReq>[];
    final evilRedirectNet = _StubTransport((req) async {
      evilSent.add(req);
      return HttpAns.bytes(302, const {'location': 'https://evil.example/update.json'}, const []);
    });
    final evilUpdater = Updater(
      source: src,
      plain: evilRedirectNet,
      fs: fs,
      clock: clock,
      program: '/app/rehlsw.exe',
      pid: 1,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
    );
    await expectLater(
      evilUpdater.check(
        current: '1.0.0',
        rid: 'win-x64',
        lastPublished: '',
        ifNoneMatch: etag,
        onPublished: (_) {},
        onLooked: (_) {},
      ),
      throwsA(isA<LookError>()),
    );
    expect(evilSent.length, 1);
    expect(evilSent.single.url.host, 'github.com');
  });

  test('UpdateList.read and UpdateService reject same-day manifest version downgrade replay', () async {
    final sha = c.sha256.convert(<int>[1, 2, 3]).toString();
    String manifest(String version, String published) => _signList(<String, Object?>{
      'schema': 1,
      'version': version,
      'published': published,
      'until': '2027-06-15T00:00:00Z',
      'files': <String, Object?>{
        'win-x64': <String, Object?>{
          'url': 'https://github.com/triple030/reHLSW/releases/download/v$version/rehlsw-$version-setup.exe',
          'size': 3,
          'sha256': sha,
        },
      },
    });

    final v102 = manifest('1.0.2', '2026-12-20');
    final v101SameDay = manifest('1.0.1', '2026-12-20');
    final v103SameDay = manifest('1.0.3', '2026-12-20');
    final v104NextDay = manifest('1.0.4', '2026-12-21');

    // Direct UpdateList.read: same-day lower version throws replay, equal and higher versions succeed.
    expect(
      () => UpdateList.read(
        v101SameDay,
        current: '1.0.0',
        rid: 'win-x64',
        publicKey: testPub,
        lastPublished: '2026-12-20',
        lastVersion: '1.0.2',
        source: src,
      ),
      throwsA(isA<DataError>().having((e) => e.message, 'message', UpdateList.replay)),
    );
    expect(
      UpdateList.read(
        v102,
        current: '1.0.0',
        rid: 'win-x64',
        publicKey: testPub,
        lastPublished: '2026-12-20',
        lastVersion: '1.0.2',
        source: src,
      )?.version,
      '1.0.2',
    );
    expect(
      UpdateList.read(
        v103SameDay,
        current: '1.0.0',
        rid: 'win-x64',
        publicKey: testPub,
        lastPublished: '2026-12-20',
        lastVersion: '1.0.2',
        source: src,
      )?.version,
      '1.0.3',
    );

    // End-to-end UpdateService persists update.last_version and rejects same-day downgrade replay.
    final responses = <String>[v102, v101SameDay, v103SameDay, v104NextDay];
    var step = 0;
    final fs = MemFs()..write('/app/rehlsw.exe', <int>[1, 2, 3]);
    final clock = FakeClock(DateTime.utc(2026, 12, 20, 12));
    final timers = FakeTimers(clock);
    final settings = <String, String>{};
    final service = UpdateService(
      updater: Updater(
        source: src,
        plain: _StubTransport((_) async => HttpAns.bytes(200, const <String, String>{}, utf8.encode(responses[step++]))),
        fs: fs,
        clock: clock,
        program: '/app/rehlsw.exe',
        pid: 1,
        userAgent: 'reHLSW/1.0.0',
        publicKey: testPub,
      ),
      guard: UpdateGuard(fs: fs, dataDir: '/data', exe: '/app/rehlsw.exe', clock: clock, windows: true),
      clock: clock,
      timers: timers,
      current: '1.0.0',
      rid: 'win-x64',
      getSetting: (k) => settings[k] ?? '',
      setSetting: (k, v) => settings[k] = v,
      gameRunning: () => false,
      launch: (_, _) async {},
      exit: () {},
    );

    final r1 = await service.look(manual: true);
    expect(r1.info?.version, '1.0.2');
    expect(settings['update.published'], '2026-12-20');
    expect(settings['update.last_version'], '1.0.2');

    // Same-day replay of 1.0.1 is rejected and does not overwrite stored state.
    final r2 = await service.look(manual: true);
    expect(r2.failed, isTrue);
    expect(r2.info, isNull);
    expect(r2.message, contains(UpdateList.replay));
    expect(settings['update.last_version'], '1.0.2');

    // Same-day hotfix 1.0.3 advances update.last_version.
    final r3 = await service.look(manual: true);
    expect(r3.info?.version, '1.0.3');
    expect(settings['update.published'], '2026-12-20');
    expect(settings['update.last_version'], '1.0.3');

    // Next-day release 1.0.4 advances both update.published and update.last_version.
    final r4 = await service.look(manual: true);
    expect(r4.info?.version, '1.0.4');
    expect(settings['update.published'], '2026-12-21');
    expect(settings['update.last_version'], '1.0.4');
  });
}

class _MotwMemFs extends MemFs {
  _MotwMemFs(this.marked);
  final List<(String, String?)> marked;
  @override
  void markDownloaded(String path, {String? hostUrl}) => marked.add((path, hostUrl));
}
