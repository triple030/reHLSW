import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

Uint8List _fakePe32({
  int entryRva = 0x0017DB54,
  int imageBase = 0x00400000,
  String? markerAtStockOffset,
  String asciiPayload = '',
}) {
  final minSize = markerAtStockOffset != null ? (0x19B6C0 + markerAtStockOffset.length + 16) : 512 + asciiPayload.length;
  final b = Uint8List(minSize);
  final bd = ByteData.sublistView(b);
  b[0] = 0x4D; // M
  b[1] = 0x5A; // Z
  bd.setUint32(0x3C, 0x80, Endian.little);
  b[0x80] = 0x50; // P
  b[0x81] = 0x45; // E
  bd.setUint16(0x80 + 6, 1, Endian.little); // NumberOfSections
  bd.setUint16(0x80 + 20, 0xE0, Endian.little); // SizeOfOptionalHeader
  bd.setUint16(0x80 + 24, 0x010B, Endian.little); // PE32
  bd.setUint32(0x80 + 24 + 16, entryRva, Endian.little);
  bd.setUint32(0x80 + 24 + 28, imageBase, Endian.little);
  if (markerAtStockOffset != null) {
    final bytes = ascii.encode(markerAtStockOffset);
    b.setRange(0x19B6C0, 0x19B6C0 + bytes.length, bytes);
    b[0x19B6C0 + bytes.length] = 0;
  }
  if (asciiPayload.isNotEmpty) {
    final bytes = ascii.encode(asciiPayload);
    b.setRange(0x180, 0x180 + bytes.length, bytes);
  }
  return b;
}

Uint8List _fakeStockMiles() => _fakePe32(entryRva: 0x1000, asciiPayload: 'Miles Sound System AIL_startup');

Uint8List _fakeCod2xDll({String extra = '1.4.6.8'}) => _fakePe32(
      entryRva: 0x2000,
      asciiPayload: 'CoD2x $extra mss32_original.dll Failed to load mss32_original.dll master.cod2x.me',
    );

Uint8List _storedZip(List<(String name, Uint8List data)> entries) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var offset = 0;

  int crc32(Uint8List data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  for (final (name, data) in entries) {
    final nameBytes = utf8.encode(name);
    final crc = crc32(data);
    final lh = Uint8List(30 + nameBytes.length);
    final lbd = ByteData.sublistView(lh);
    lbd.setUint32(0, 0x04034B50, Endian.little);
    lbd.setUint16(4, 20, Endian.little);
    lbd.setUint32(14, crc, Endian.little);
    lbd.setUint32(18, data.length, Endian.little);
    lbd.setUint32(22, data.length, Endian.little);
    lbd.setUint16(26, nameBytes.length, Endian.little);
    lh.setRange(30, lh.length, nameBytes);
    out
      ..add(lh)
      ..add(data);

    final ch = Uint8List(46 + nameBytes.length);
    final cbd = ByteData.sublistView(ch);
    cbd.setUint32(0, 0x02014B50, Endian.little);
    cbd.setUint16(4, 20, Endian.little);
    cbd.setUint16(6, 20, Endian.little);
    cbd.setUint32(16, crc, Endian.little);
    cbd.setUint32(20, data.length, Endian.little);
    cbd.setUint32(24, data.length, Endian.little);
    cbd.setUint16(28, nameBytes.length, Endian.little);
    cbd.setUint32(42, offset, Endian.little);
    ch.setRange(46, ch.length, nameBytes);
    central.add(ch);
    offset += lh.length + data.length;
  }
  final cdBytes = central.takeBytes();
  out.add(cdBytes);
  final eocd = Uint8List(22);
  final ebd = ByteData.sublistView(eocd);
  ebd.setUint32(0, 0x06054B50, Endian.little);
  ebd.setUint16(8, entries.length, Endian.little);
  ebd.setUint16(10, entries.length, Endian.little);
  ebd.setUint32(12, cdBytes.length, Endian.little);
  ebd.setUint32(16, offset, Endian.little);
  out.add(eocd);
  return out.takeBytes();
}

class _FakeJoinUi implements JoinUi {
  _FakeJoinUi(this.answers);
  final List<(String, bool)> answers;
  final List<(String title, String text, List<String> buttons)> asked = <(String, String, List<String>)>[];

  @override
  Future<String> ask(String title, String text, List<String> buttons) async => 'Cancel';

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    asked.add((title, text, buttons));
    return answers.isNotEmpty ? answers.removeAt(0) : ('Cancel', false);
  }

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async => null;

  @override
  void clipboard(String text) {}

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
}

class _FakeLauncher implements ProcessLauncher {
  final List<LaunchSpec> started = <LaunchSpec>[];
  final List<String> opened = <String>[];

  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return null;
  }

  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return null;
  }
}

class _MemStore implements ProtectedStore {
  final Map<String, String> data = <String, String>{};
  @override
  String? read(String name) => data[name];
  @override
  void remove(String name) => data.remove(name);
  @override
  bool write(String name, String value) {
    data[name] = value;
    return true;
  }
}

class _FakeClock implements Clock {
  @override
  int nowMs() => 1000;
  @override
  Future<void> delay(int ms) async {}
}

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));

  group('CoD2 binary and CoD2x proxy detection', () {
    test('verifies Stock 1.3 PE entry VA + pc_1.3_1_1 marker and rejects 1.2/1.0/unknown', () {
      final fs = MemLibFs();
      const exe13 = r'C:\Games\CoD2_13\CoD2MP_s.exe';
      fs.writeAtomic(exe13, _fakePe32(markerAtStockOffset: 'pc_1.3_1_1'));
      fs.writeAtomic(r'C:\Games\CoD2_13\mss32.dll', _fakeStockMiles());
      final info13 = detectCod2Install(fs, exe13);
      expect(info13.exeKind, Cod2ExeKind.stock13);
      expect(info13.exeVersion, '1.3');
      expect(info13.displayVersion, '1.3');
      expect(info13.cod2xActive, isFalse);
      expect(info13.isCod2xInstallEligible, isTrue);

      // Legacy 1.2 via version.inf: displays 1.2, NEVER eligible for CoD2x install.
      const exe12 = r'C:\Games\CoD2_12\CoD2MP_s.exe';
      fs.writeAtomic(exe12, _fakePe32(entryRva: 0x111111));
      fs.writeAtomic(r'C:\Games\CoD2_12\version.inf', utf8.encode('ExtVersion=1.2\r\n'));
      final info12 = detectCod2Install(fs, exe12);
      expect(info12.exeKind, Cod2ExeKind.legacy);
      expect(info12.displayVersion, '1.2');
      expect(info12.isCod2xInstallEligible, isFalse);

      // version.inf claiming 1.3 MUST NOT bypass strict binary check.
      const exeSpoof = r'C:\Games\CoD2_spoof\CoD2MP_s.exe';
      fs.writeAtomic(exeSpoof, _fakePe32(entryRva: 0x222222));
      fs.writeAtomic(r'C:\Games\CoD2_spoof\version.inf', utf8.encode('ExtVersion=1.3\r\n'));
      final spoof = detectCod2Install(fs, exeSpoof);
      expect(spoof.exeKind, Cod2ExeKind.unknown);
      expect(spoof.isCod2xInstallEligible, isFalse);

      // Auto-updated CoD2x proxy + stock mss32_original.dll -> active CoD2x.
      fs.writeAtomic(r'C:\Games\CoD2_13\mss32_original.dll', _fakeStockMiles());
      fs.writeAtomic(r'C:\Games\CoD2_13\mss32.dll', _fakeCod2xDll(extra: '1.4.9.9'));
      final active = detectCod2Install(fs, exe13);
      expect(active.cod2xActive, isTrue);
      expect(active.displayVersion, 'CoD2x');
      expect(active.isCod2xInstallEligible, isFalse);
    });
  });

  group('CoD2x selective zip extraction', () {
    test('extracts only verified mss32.dll and rejects duplicate/tampered archives', () {
      final proxy = _fakeCod2xDll();
      final orig = _fakeStockMiles();
      final zip = _storedZip([
        ('CoD2x Installation and uninstallation manual.txt', Uint8List.fromList(utf8.encode('manual'))),
        ('mss32.dll', proxy),
        ('mss32_original.dll', orig),
      ]);
      final (out, err) = extractCod2xMssFromZip(
        zip,
        lanInflate,
        expectedSize: proxy.length,
        expectedSha256: sha256Hex(proxy),
      );
      expect(err, isNull);
      expect(out, proxy);

      // Hash mismatch rejected.
      final (badOut, badErr) = extractCod2xMssFromZip(
        zip,
        lanInflate,
        expectedSize: proxy.length,
        expectedSha256: '0' * 64,
      );
      expect(badOut, isNull);
      expect(badErr, contains('SHA-256'));

      // Duplicate mss32.dll rejected.
      final dupZip = _storedZip([('mss32.dll', proxy), ('MSS32.DLL', proxy)]);
      final (dupOut, dupErr) = extractCod2xMssFromZip(
        dupZip,
        lanInflate,
        expectedSize: proxy.length,
        expectedSha256: sha256Hex(proxy),
      );
      expect(dupOut, isNull);
      expect(dupErr, contains('duplicate'));
    });
  });

  group('CoD2x overlay commit, rollback, crash recovery, and reversible uninstall', () {
    test('installs cleanly, supports auto-updated proxy on uninstall, and cleans updater artifacts', () {
      final fs = MemLibFs();
      const exe = r'C:\Games\CoD2\CoD2MP_s.exe';
      const gameDir = r'C:\Games\CoD2';
      const dataDir = r'C:\Data\reHLSW';
      final stockMiles = _fakeStockMiles();
      final cod2xProxy = _fakeCod2xDll();
      final stagedPath = r'C:\Data\reHLSW\stage\mss32.dll';

      fs.writeAtomic(exe, _fakePe32(markerAtStockOffset: 'pc_1.3_1_1'));
      fs.writeAtomic(r'C:\Games\CoD2\mss32.dll', stockMiles);
      fs.writeAtomic(stagedPath, cod2xProxy);

      final ov = Cod2xOverlay(
        fs,
        dataDir: dataDir,
        expectedMssSize: cod2xProxy.length,
        expectedMssSha256: sha256Hex(cod2xProxy),
        expectedOrigMilesSha256: sha256Hex(stockMiles),
      );

      final check = ov.inspectTarget(exe);
      expect(check.status, Cod2xTargetStatus.eligibleFull);
      expect(check.canInstall, isTrue);

      final res = ov.commitStaged(exePath: exe, stagedMssPath: stagedPath);
      expect(res.ok, isTrue);
      expect(res.receipt?.isInstalled, isTrue);
      expect(fs.read(r'C:\Games\CoD2\mss32.dll', max: 1024 * 1024), cod2xProxy);
      expect(fs.read(r'C:\Games\CoD2\mss32_original.dll', max: 1024 * 1024), stockMiles);

      // Simulate CoD2x auto-updating mss32.dll in place + leaving updater artifacts.
      final updatedProxy = _fakeCod2xDll(extra: '1.5.0.0');
      fs.writeAtomic(r'C:\Games\CoD2\mss32.dll', updatedProxy);
      fs.writeAtomic(r'C:\Games\CoD2\mss32_old.dll', cod2xProxy);
      fs.writeAtomic(r'C:\Games\CoD2\mss32_new.dll', updatedProxy);
      // Unrelated user file with similar name must NOT be touched.
      fs.writeAtomic(r'C:\Games\CoD2\mss32_old_custom.dll', Uint8List.fromList(<int>[1, 2, 3, 4]));

      final un = ov.uninstall(gameDir: gameDir);
      expect(un.ok, isTrue);
      expect(un.restoredStockMiles, isTrue);
      expect(un.removedOriginalBackup, isTrue);
      expect(un.removedUpdaterArtifacts, containsAll(<String>['mss32_old.dll', 'mss32_new.dll']));
      expect(fs.read(r'C:\Games\CoD2\mss32.dll', max: 1024 * 1024), stockMiles);
      expect(fs.exists(r'C:\Games\CoD2\mss32_original.dll'), isFalse);
      expect(fs.exists(r'C:\Games\CoD2\mss32_old_custom.dll'), isTrue);
      expect(ov.readReceipt(gameDir), isNull);
    });

    test('rolls back cleanly if writing CoD2x mss32.dll fails mid-commit and recovers pending receipts', () {
      final fs = MemLibFs();
      const exe = r'C:\Games\CoD2\CoD2MP_s.exe';
      const gameDir = r'C:\Games\CoD2';
      const dataDir = r'C:\Data\reHLSW';
      final stockMiles = _fakeStockMiles();
      final cod2xProxy = _fakeCod2xDll();
      const stagedPath = r'C:\Data\reHLSW\stage\mss32.dll';

      fs.writeAtomic(exe, _fakePe32(markerAtStockOffset: 'pc_1.3_1_1'));
      fs.writeAtomic(r'C:\Games\CoD2\mss32.dll', stockMiles);
      fs.writeAtomic(stagedPath, cod2xProxy);

      final failOv = Cod2xOverlay(
        fs,
        dataDir: dataDir,
        expectedMssSize: cod2xProxy.length,
        expectedMssSha256: sha256Hex(cod2xProxy),
        expectedOrigMilesSha256: sha256Hex(stockMiles),
        writeFile: (dest, bytes) {
          if (dest.toLowerCase().endsWith(r'\mss32.dll')) {
            throw StateError('Simulated disk write failure');
          }
          fs.writeAtomic(dest, bytes);
        },
      );

      final failed = failOv.commitStaged(exePath: exe, stagedMssPath: stagedPath);
      expect(failed.ok, isFalse);
      expect(failed.rolledBack, isTrue);
      expect(fs.read(r'C:\Games\CoD2\mss32.dll', max: 1024 * 1024), stockMiles);
      expect(fs.exists(r'C:\Games\CoD2\mss32_original.dll'), isFalse);
      expect(failOv.readReceipt(gameDir), isNull);

      // Explicit crash recovery: pending receipt with intact proxy + backup promotes to installed.
      final id = failOv.installIdFor(gameDir);
      final receiptPath = failOv.receiptPathFor(id);
      fs.writeAtomic(r'C:\Games\CoD2\mss32_original.dll', stockMiles);
      fs.writeAtomic(r'C:\Games\CoD2\mss32.dll', cod2xProxy);
      final pending = Cod2xReceipt(
        installId: id,
        state: 'pending',
        gameDir: gameDir,
        exePath: exe,
        origMilesSha256: sha256Hex(stockMiles),
        originalPreexisted: false,
        shimSha256: sha256Hex(cod2xProxy),
        installedVersion: cod2xPinnedVersion,
      );
      fs.writeAtomic(receiptPath, utf8.encode(jsonEncode(pending.toJson())));
      expect(failOv.recoverPending(gameDir), isTrue);
      expect(failOv.readReceipt(gameDir)?.isInstalled, isTrue);

      // Explicit crash recovery: pending receipt with missing mss32.dll rolls back cleanly to stock.
      fs.delete(r'C:\Games\CoD2\mss32.dll');
      fs.writeAtomic(receiptPath, utf8.encode(jsonEncode(pending.toJson())));
      expect(failOv.recoverPending(gameDir), isTrue);
      expect(fs.read(r'C:\Games\CoD2\mss32.dll', max: 1024 * 1024), stockMiles);
      expect(fs.exists(r'C:\Games\CoD2\mss32_original.dll'), isFalse);
      expect(failOv.readReceipt(gameDir), isNull);

      // Mismatched receipt gameDir is refused by recoverPending and uninstall.
      final badReceipt = Cod2xReceipt(
        installId: id,
        state: 'pending',
        gameDir: r'C:\Other\CoD2',
        exePath: r'C:\Other\CoD2\CoD2MP_s.exe',
        origMilesSha256: sha256Hex(stockMiles),
        originalPreexisted: false,
        shimSha256: sha256Hex(cod2xProxy),
        installedVersion: cod2xPinnedVersion,
      );
      fs.writeAtomic(receiptPath, utf8.encode(jsonEncode(badReceipt.toJson())));
      expect(failOv.recoverPending(gameDir), isFalse);

      // Mismatched exePath directory (even when gameDir matches) is refused.
      final badExeDirReceipt = Cod2xReceipt(
        installId: id,
        state: 'pending',
        gameDir: gameDir,
        exePath: r'C:\Other\CoD2\CoD2MP_s.exe',
        origMilesSha256: sha256Hex(stockMiles),
        originalPreexisted: false,
        shimSha256: sha256Hex(cod2xProxy),
        installedVersion: cod2xPinnedVersion,
      );
      fs.writeAtomic(receiptPath, utf8.encode(jsonEncode(badExeDirReceipt.toJson())));
      expect(failOv.recoverPending(gameDir), isFalse);

      // Non-stock origMilesSha256 receipt is refused.
      final nonStockReceipt = Cod2xReceipt(
        installId: id,
        state: 'pending',
        gameDir: gameDir,
        exePath: exe,
        origMilesSha256: 'a' * 64,
        originalPreexisted: false,
        shimSha256: sha256Hex(cod2xProxy),
        installedVersion: cod2xPinnedVersion,
      );
      fs.writeAtomic(receiptPath, utf8.encode(jsonEncode(nonStockReceipt.toJson())));
      expect(failOv.recoverPending(gameDir), isFalse);

      // Unrecognized/oversized existing mss32.dll is NOT overwritten by rollback.
      final customDll = Uint8List.fromList(List<int>.filled(1024, 0xCC));
      fs.writeAtomic(r'C:\Games\CoD2\mss32_original.dll', stockMiles);
      fs.writeAtomic(r'C:\Games\CoD2\mss32.dll', customDll);
      fs.writeAtomic(receiptPath, utf8.encode(jsonEncode(pending.toJson())));
      expect(failOv.recoverPending(gameDir), isFalse);
      expect(fs.read(r'C:\Games\CoD2\mss32.dll', max: 1024 * 1024), customDll);
    });
  });

  group('JoinFlow CoD2 protocol 120 preflight', () {
    test('prompts 1-click Install CoD2x on Stock 1.3 and proceeds after install succeeds', () async {
      var installed = false;
      final ui = _FakeJoinUi(<(String, bool)>[('Install CoD2x', false)]);
      final launcher = _FakeLauncher();
      final flow = JoinFlow(
        catalog: cat,
        clock: _FakeClock(),
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(_MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        windows: true,
        entries: <JoinEntry>[
          const JoinEntry(id: 'c2', title: 'Call of Duty 2', gameKey: 'callofduty2', exe: r'C:\CoD2\CoD2MP_s.exe'),
        ],
        inspectCod2: (_) => Cod2InstallInfo(
          exeKind: Cod2ExeKind.stock13,
          exeVersion: '1.3',
          hasCod2xShim: installed,
          hasMilesBackup: installed,
        ),
        installCod2x: (_, _) async {
          installed = true;
          return true;
        },
      );

      final out = await flow.connect(const JoinRow(
        host: '198.51.100.10',
        port: 28960,
        game: 'Call of Duty 2',
        title: 'CoD2x Server',
        online: true,
        cod2Proto: 120,
        version: '1.4 (P120)',
      ));
      expect(out.kind, 'started');
      expect(ui.asked.length, 1);
      expect(ui.asked.single.$1, 'CoD2x required');
      expect(ui.asked.single.$3, contains('Install CoD2x'));
      expect(launcher.started.length, 1);
    });

    test('informs user Stock 1.3 + CoD2x is required on legacy 1.2 without offering 1-click install', () async {
      final ui = _FakeJoinUi(<(String, bool)>[('Cancel', false)]);
      final flow = JoinFlow(
        catalog: cat,
        clock: _FakeClock(),
        ui: ui,
        launcher: _FakeLauncher(),
        passwords: SavedPasswords(_MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        windows: true,
        entries: <JoinEntry>[
          const JoinEntry(id: 'c2', title: 'Call of Duty 2', gameKey: 'callofduty2', exe: r'C:\CoD2\CoD2MP_s.exe'),
        ],
        inspectCod2: (_) => const Cod2InstallInfo(exeKind: Cod2ExeKind.legacy, exeVersion: '1.2'),
        installCod2x: (_, _) async => true,
      );

      final out = await flow.connect(const JoinRow(
        host: '198.51.100.10',
        port: 28960,
        game: 'Call of Duty 2',
        title: 'CoD2x Server',
        online: true,
        cod2Proto: 120,
      ));
      expect(out.kind, 'cancel');
      expect(ui.asked.length, 1);
      expect(ui.asked.single.$1, 'Call of Duty 2 update required');
      expect(ui.asked.single.$2, contains('Patch 1.3'));
      expect(ui.asked.single.$3, isNot(contains('Install CoD2x')));
    });

    test('opening CoD2x GitHub page does not record a join in History', () async {
      final hist = History();
      final ui = _FakeJoinUi(<(String, bool)>[('Open CoD2x GitHub', false)]);
      final launcher = _FakeLauncher();
      final flow = JoinFlow(
        catalog: cat,
        clock: _FakeClock(),
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(_MemStore()),
        settings: <String, String>{},
        history: hist,
        log: JoinLog(),
        windows: true,
        entries: <JoinEntry>[
          const JoinEntry(id: 'c2', title: 'Call of Duty 2', gameKey: 'callofduty2', exe: r'C:\CoD2\CoD2MP_s.exe'),
        ],
        inspectCod2: (_) => const Cod2InstallInfo(exeKind: Cod2ExeKind.legacy, exeVersion: '1.2'),
      );

      final out = await flow.connect(const JoinRow(
        host: '198.51.100.10',
        port: 28960,
        game: 'Call of Duty 2',
        title: 'CoD2x Server',
        online: true,
        cod2Proto: 120,
      ));
      expect(out.kind, 'url');
      expect(out.detail, cod2xReleasePageUrl);
      expect(launcher.opened, <String>[cod2xReleasePageUrl]);
      expect(hist.all, isEmpty);
    });
  });
}
