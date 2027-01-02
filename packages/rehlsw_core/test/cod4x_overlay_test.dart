import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

Uint8List _fakePe(int cmp1, int cmp2) {
  final buf = Uint8List(0x1200);
  final bd = ByteData.sublistView(buf);
  buf[0] = 0x4D;
  buf[1] = 0x5A;
  bd.setUint32(0x3C, 0x80, Endian.little);
  buf[0x80] = 0x50;
  buf[0x81] = 0x45;
  bd.setUint16(0x80 + 6, 1, Endian.little);
  bd.setUint16(0x80 + 20, 0xE0, Endian.little);
  bd.setUint16(0x98, 0x010B, Endian.little);
  bd.setUint32(0x98 + 28, 0x00400000, Endian.little);
  const sec = 0x178;
  bd.setUint32(sec + 8, 0x1000, Endian.little);
  bd.setUint32(sec + 12, 0x00274000, Endian.little);
  bd.setUint32(sec + 16, 0x1000, Endian.little);
  bd.setUint32(sec + 20, 0x200, Endian.little);
  bd.setUint32(0xACE, cmp1, Endian.little);
  bd.setUint32(0xACE + 4, cmp2, Endian.little);
  return buf;
}

Uint8List _fakeStockMiles() {
  final buf = Uint8List(1024);
  final bd = ByteData.sublistView(buf);
  buf[0] = 0x4D;
  buf[1] = 0x5A;
  bd.setUint32(0x3C, 0x80, Endian.little);
  buf[0x80] = 0x50;
  buf[0x81] = 0x45;
  final marker = latin1.encode('Miles Sound System AIL_startup');
  buf.setRange(0x100, 0x100 + marker.length, marker);
  return buf;
}

Uint8List _fakeCod4xShim() => Uint8List.fromList(latin1.encode('MZ...StartLauncher...get_mss32_version...'));

/// Link-aware MemLibFs for testing symlink/junction rejection.
class _LinkMemFs extends MemLibFs implements LinkInspectFs {
  final Set<String> links = <String>{};

  @override
  bool isLink(String path) => links.contains(pnorm(path));

  @override
  bool hasLinks(String dir) {
    final prefix = '${pnorm(dir)}/';
    return links.any((l) => l == pnorm(dir) || l.startsWith(prefix));
  }
}

void main() {
  const exePath = r'C:\Games\CoD4\iw3mp.exe';
  const gameDir = r'C:\Games\CoD4';
  const localAppData = r'C:\Users\Alice\AppData\Local';
  const appDataCod4 = r'C:\Users\Alice\AppData\Local\CallofDuty4MW';
  const dataDir = r'C:\Users\Alice\AppData\Roaming\reHLSW';

  group('Cod4xOverlay target classification', () {
    test('classifies all 6 game-folder states plus unsupported exe and symlinks', () {
      final fs = _LinkMemFs();
      final ov = Cod4xOverlay(fs, dataDir: dataDir);
      final pe17 = _fakePe(0xF02C7DE8, 0xE44589FF);
      final stockMiles = _fakeStockMiles();

      // 1. Eligible full: stock mss32.dll, no miles32.dll.
      fs
        ..put(exePath, pe17)
        ..put(r'C:\Games\CoD4\mss32.dll', stockMiles);
      var check = ov.inspectTarget(exePath, localAppData: localAppData);
      expect(check.status, Cod4xTargetStatus.eligibleFull);
      expect(check.canInstall, isTrue);
      expect(check.assetsNeeded, hasLength(7));

      // 2. Eligible reuse miles: stock mss32.dll + identical miles32.dll (e.g. Steam verify).
      fs.put(r'C:\Games\CoD4\miles32.dll', stockMiles);
      check = ov.inspectTarget(exePath, localAppData: localAppData);
      expect(check.status, Cod4xTargetStatus.eligibleReuseMiles);
      expect(check.canInstall, isTrue);

      // 3. Refused unknown miles: stock mss32.dll + different miles32.dll.
      fs.put(r'C:\Games\CoD4\miles32.dll', Uint8List.fromList([1, 2, 3, 4]));
      check = ov.inspectTarget(exePath, localAppData: localAppData);
      expect(check.status, Cod4xTargetStatus.refusedUnknownMiles);
      expect(check.canInstall, isFalse);

      // 4. Refused broken shim: CoD4X shim mss32.dll without valid miles32.dll.
      fs
        ..put(r'C:\Games\CoD4\mss32.dll', _fakeCod4xShim())
        ..delete(r'C:\Games\CoD4\miles32.dll');
      check = ov.inspectTarget(exePath, localAppData: localAppData);
      expect(check.status, Cod4xTargetStatus.refusedBrokenShim);
      expect(check.canInstall, isFalse);

      // 5. Refused unknown mss32.dll.
      fs.put(r'C:\Games\CoD4\mss32.dll', Uint8List.fromList(latin1.encode('MZ...unknown audio wrapper...')));
      check = ov.inspectTarget(exePath, localAppData: localAppData);
      expect(check.status, Cod4xTargetStatus.refusedUnknownMss);
      expect(check.canInstall, isFalse);

      // 6. Legacy 1.6 iw3mp.exe refused.
      fs
        ..put(exePath, _fakePe(0xEBE4458B, 0x40C03313))
        ..put(r'C:\Games\CoD4\mss32.dll', stockMiles);
      check = ov.inspectTarget(exePath, localAppData: localAppData);
      expect(check.status, Cod4xTargetStatus.refusedUnsupportedExe);
      expect(check.reason, contains('1.6'));

      // 7. Symlink/junction in game dir or LocalAppData refused.
      fs.put(exePath, pe17);
      fs.links.add(pnorm(r'C:\Games\CoD4\mss32.dll'));
      check = ov.inspectTarget(exePath, localAppData: localAppData);
      expect(check.status, Cod4xTargetStatus.refusedUnsafePaths);
      fs.links.clear();

      // 8. Overlapping roots refused.
      final overlap = Cod4xOverlay(fs, dataDir: gameDir);
      expect(overlap.inspectTarget(exePath, localAppData: localAppData).status, Cod4xTargetStatus.refusedUnsafePaths);

      // 9. Newer CoD4X 21.9 in AppData is preserved without downgrade.
      fs
        ..put('$appDataCod4\\bin\\launcher.dll', const [0x4D, 0x5A])
        ..put('$appDataCod4\\bin\\cod4x_021\\cod4x_021.dll', latin1.encode('MZ...CoD4 MP 21.9...'));
      check = ov.inspectTarget(exePath, localAppData: localAppData);
      expect(check.status, Cod4xTargetStatus.eligibleFull);
      expect(check.preserveExistingAppData, isTrue);
      expect(check.assetsNeeded.map((a) => a.id), ['mss32']);
    });
  });

  group('Cod4xOverlay transaction, rollback, crash recovery, and reversible uninstall', () {
    test('rejects mismatched staged file hash before touching a single destination byte', () {
      final fs = MemLibFs()
        ..put(exePath, _fakePe(0xF02C7DE8, 0xE44589FF))
        ..put(r'C:\Games\CoD4\mss32.dll', _fakeStockMiles());
      final ov = Cod4xOverlay(fs, dataDir: dataDir);
      final staged = <String, String>{};
      for (final a in cod4xPinnedAssets) {
        final p = '$dataDir\\stage\\${a.fileName}';
        fs.put(p, Uint8List(16)); // wrong size & sha
        staged[a.id] = p;
      }
      final res = ov.commitStaged(exePath: exePath, localAppData: localAppData, stagedById: staged);
      expect(res.ok, isFalse);
      expect(res.error, contains('SHA-256'));
      expect(fs.exists(r'C:\Games\CoD4\miles32.dll'), isFalse);
      expect(ov.readReceipt(gameDir), isNull);
    });

    test('rolls back cleanly when shim write fails and recovers pending receipts on restart', () {
      final fs = MemLibFs();
      final pe17 = _fakePe(0xF02C7DE8, 0xE44589FF);
      final stockMiles = _fakeStockMiles();
      final stockSha = sha256Hex(stockMiles);
      fs
        ..put(exePath, pe17)
        ..put(r'C:\Games\CoD4\mss32.dll', stockMiles)
        // Pre-existing user files in AppData must NEVER be touched!
        ..put('$appDataCod4\\players\\profiles\\Alice\\mpdata', const [9, 8, 7])
        ..put('$appDataCod4\\players\\profiles\\Alice\\config_mp.cfg', latin1.encode('seta name "Alice"'));

      // Simulate a pending transaction crashed mid-write (miles32.dll written + launcher written + mss32.dll replaced).
      final ov = Cod4xOverlay(fs, dataDir: dataDir);
      final id = ov.installIdFor(gameDir);
      final launcherBytes = Uint8List.fromList(latin1.encode('fake-launcher'));
      final launcherSha = sha256Hex(launcherBytes);
      fs
        ..put(r'C:\Games\CoD4\miles32.dll', stockMiles)
        ..put(r'C:\Games\CoD4\mss32.dll', _fakeCod4xShim())
        ..put(r'C:\Games\CoD4\mss32.dll.tmp', const [1, 2, 3])
        ..put('$appDataCod4\\bin\\launcher.dll', launcherBytes);
      final pending = Cod4xReceipt(
        installId: id,
        state: 'pending',
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4,
        exePath: exePath,
        origIw3mpSha256: sha256Hex(pe17),
        iw3mpBackupPath: ov.iw3mpBackupPathFor(id),
        origMilesSha256: stockSha,
        milesPreexisted: false,
        shimSha256: cod4xShimAsset.sha256,
        appDataFiles: <Cod4xTrackedFile>[
          Cod4xTrackedFile(id: 'launcher', relativePath: 'bin/launcher.dll', sha256: launcherSha, createdByRehlsw: true),
        ],
      );
      fs.writeAtomic(ov.receiptPathFor(id), utf8.encode(jsonEncode(pending.toJson())));

      // Crash recovery restores stock mss32.dll, deletes miles32.dll + stray .tmp + newly created launcher.dll, preserves user profile!
      expect(ov.recoverPending(gameDir), isTrue);
      expect(sha256Hex(fs.read(r'C:\Games\CoD4\mss32.dll', max: 1 << 20)!), stockSha);
      expect(fs.exists(r'C:\Games\CoD4\miles32.dll'), isFalse);
      expect(fs.exists(r'C:\Games\CoD4\mss32.dll.tmp'), isFalse);
      expect(fs.exists('$appDataCod4\\bin\\launcher.dll'), isFalse);
      expect(fs.exists('$appDataCod4\\players\\profiles\\Alice\\mpdata'), isTrue);
      expect(fs.exists('$appDataCod4\\players\\profiles\\Alice\\config_mp.cfg'), isTrue);
      expect(ov.readReceipt(gameDir), isNull);
    });

    test('reversible uninstall restores stock mss32.dll, honors shared AppData across two installs, and offers explicit iw3mp.exe restore', () {
      final fs = MemLibFs();
      final pe17 = _fakePe(0xF02C7DE8, 0xE44589FF);
      final pe17Sha = sha256Hex(pe17);
      final stockMiles = _fakeStockMiles();
      final stockSha = sha256Hex(stockMiles);
      final launcherBytes = Uint8List.fromList(latin1.encode('launcher-v1'));
      final launcherSha = sha256Hex(launcherBytes);
      final shimBytes = _fakeCod4xShim();

      const gameDir2 = r'C:\Games\CoD4_Second';
      const exePath2 = r'C:\Games\CoD4_Second\iw3mp.exe';

      fs
        ..put(exePath, pe17)
        ..put(r'C:\Games\CoD4\miles32.dll', stockMiles)
        ..put(r'C:\Games\CoD4\mss32.dll', shimBytes)
        ..put(exePath2, pe17)
        ..put('$gameDir2\\miles32.dll', stockMiles)
        ..put('$gameDir2\\mss32.dll', shimBytes)
        ..put('$appDataCod4\\bin\\launcher.dll', launcherBytes)
        ..put('$appDataCod4\\players\\profiles\\Alice\\mpdata', const [42, 43]);

      final ov = Cod4xOverlay(fs, dataDir: dataDir);
      final id1 = ov.installIdFor(gameDir);
      final id2 = ov.installIdFor(gameDir2);
      final backup1 = ov.iw3mpBackupPathFor(id1);
      fs.put(backup1, pe17);

      // Simulate launcher.dll having replaced iw3mp.exe in install 1 with an LAA build.
      final laaPe = Uint8List.fromList(<int>[...pe17, 0xAA, 0xBB]);
      fs.put(exePath, laaPe);

      final r1 = Cod4xReceipt(
        installId: id1,
        state: 'installed',
        gameDir: gameDir,
        appDataCod4Dir: appDataCod4,
        exePath: exePath,
        origIw3mpSha256: pe17Sha,
        iw3mpBackupPath: backup1,
        origMilesSha256: stockSha,
        milesPreexisted: false,
        shimSha256: sha256Hex(shimBytes),
        appDataFiles: <Cod4xTrackedFile>[
          Cod4xTrackedFile(id: 'launcher', relativePath: 'bin/launcher.dll', sha256: launcherSha, createdByRehlsw: true),
        ],
      );
      final r2 = Cod4xReceipt(
        installId: id2,
        state: 'installed',
        gameDir: gameDir2,
        appDataCod4Dir: appDataCod4,
        exePath: exePath2,
        origIw3mpSha256: pe17Sha,
        iw3mpBackupPath: ov.iw3mpBackupPathFor(id2),
        origMilesSha256: stockSha,
        milesPreexisted: false,
        shimSha256: sha256Hex(shimBytes),
        appDataFiles: <Cod4xTrackedFile>[
          Cod4xTrackedFile(id: 'launcher', relativePath: 'bin/launcher.dll', sha256: launcherSha, createdByRehlsw: false),
        ],
      );
      fs
        ..writeAtomic(ov.receiptPathFor(id1), utf8.encode(jsonEncode(r1.toJson())))
        ..writeAtomic(ov.receiptPathFor(id2), utf8.encode(jsonEncode(r2.toJson())));

      // Uninstall install 1 while install 2 still has a shim -> AppData preserved, ownership handed over, iw3mpModified reported!
      final u1 = ov.uninstall(gameDir: gameDir, localAppData: localAppData, otherCod4GameDirs: const [gameDir2]);
      expect(u1.ok, isTrue);
      expect(u1.restoredStockMiles, isTrue);
      expect(u1.removedMilesBackup, isTrue);
      expect(u1.sharedAppDataPreserved, isTrue);
      expect(u1.iw3mpModified, isTrue);
      expect(sha256Hex(fs.read(r'C:\Games\CoD4\mss32.dll', max: 1 << 20)!), stockSha);
      expect(fs.exists(r'C:\Games\CoD4\miles32.dll'), isFalse);
      expect(fs.exists('$appDataCod4\\bin\\launcher.dll'), isTrue);
      // iw3mp.exe is NOT overwritten until user explicitly confirms restore.
      expect(sha256Hex(fs.read(exePath, max: 1 << 20)!), sha256Hex(laaPe));

      // Explicit restore restores original iw3mp.exe and cleans up the backup.
      final restoreErr = ov.restoreIw3mpBackup(
        exePath: exePath,
        backupPath: u1.iw3mpBackupPath,
        expectedSha256: u1.origIw3mpSha256,
      );
      expect(restoreErr, isNull);
      expect(sha256Hex(fs.read(exePath, max: 1 << 20)!), pe17Sha);
      expect(fs.exists(backup1), isFalse);

      // Now uninstall install 2 (last CoD4X install) -> shared AppData file IS removed via handed-over ownership, user mpdata survives!
      final u2 = ov.uninstall(gameDir: gameDir2, localAppData: localAppData, otherCod4GameDirs: const [gameDir]);
      expect(u2.ok, isTrue);
      expect(u2.sharedAppDataPreserved, isFalse);
      expect(u2.removedAppDataFiles, ['bin/launcher.dll']);
      expect(fs.exists('$appDataCod4\\bin\\launcher.dll'), isFalse);
      expect(fs.exists('$appDataCod4\\players\\profiles\\Alice\\mpdata'), isTrue);
    });

    test('full commitStaged succeeds and failure injection at every write step rolls back cleanly', () {
      final pe17 = _fakePe(0xF02C7DE8, 0xE44589FF);
      final stockMiles = _fakeStockMiles();
      final stockSha = sha256Hex(stockMiles);
      final shimBytes = _fakeCod4xShim();
      final launcherBytes = Uint8List.fromList(latin1.encode('MZ...launcher...'));
      final clientBytes = Uint8List.fromList(latin1.encode('MZ...CoD4 MP 21.8...'));

      final testAssets = <Cod4xAsset>[
        Cod4xAsset(
          id: 'mss32',
          repo: 'CoD4x-mss',
          tag: '1.0.2',
          fileName: 'mss32.dll',
          root: Cod4xAssetRoot.gameDir,
          relativePath: 'mss32.dll',
          size: shimBytes.length,
          sha256: sha256Hex(shimBytes),
          license: 'MIT',
          isDll: true,
        ),
        Cod4xAsset(
          id: 'launcher',
          repo: 'CoD4x-launcher',
          tag: '1.1.3',
          fileName: 'launcher.dll',
          root: Cod4xAssetRoot.appData,
          relativePath: 'bin/launcher.dll',
          size: launcherBytes.length,
          sha256: sha256Hex(launcherBytes),
          license: 'MIT',
          isDll: true,
        ),
        Cod4xAsset(
          id: 'cod4x_021',
          repo: 'CoD4x_Client_pub',
          tag: '21.8',
          fileName: 'cod4x_021.dll',
          root: Cod4xAssetRoot.appData,
          relativePath: 'bin/cod4x_021/cod4x_021.dll',
          size: clientBytes.length,
          sha256: sha256Hex(clientBytes),
          license: 'MIT',
          isDll: true,
        ),
      ];

      // 1. Inject failure at each write index (0=launcher, 1=cod4x_021, 2=miles32, 3=mss32 shim).
      for (var failAt = 0; failAt < 4; failAt++) {
        final fs = MemLibFs()
          ..put(exePath, pe17)
          ..put(r'C:\Games\CoD4\mss32.dll', stockMiles)
          ..put('$dataDir\\stage\\mss32.dll', shimBytes)
          ..put('$dataDir\\stage\\launcher.dll', launcherBytes)
          ..put('$dataDir\\stage\\cod4x_021.dll', clientBytes);
        var writes = 0;
        final ov = Cod4xOverlay(
          fs,
          dataDir: dataDir,
          assets: testAssets,
          writeFile: (dest, bytes) {
            if (writes++ == failAt) {
              throw StateError('injected failure at write $failAt ($dest)');
            }
            fs.writeAtomic(dest, bytes);
          },
        );
        final res = ov.commitStaged(
          exePath: exePath,
          localAppData: localAppData,
          stagedById: <String, String>{
            'mss32': '$dataDir\\stage\\mss32.dll',
            'launcher': '$dataDir\\stage\\launcher.dll',
            'cod4x_021': '$dataDir\\stage\\cod4x_021.dll',
          },
        );
        expect(res.ok, isFalse, reason: 'failAt=$failAt');
        expect(res.rolledBack, isTrue, reason: 'failAt=$failAt must roll back');
        expect(sha256Hex(fs.read(r'C:\Games\CoD4\mss32.dll', max: 1 << 20)!), stockSha, reason: 'stock mss32 intact at failAt=$failAt');
        expect(fs.exists(r'C:\Games\CoD4\miles32.dll'), isFalse, reason: 'miles32 removed at failAt=$failAt');
        expect(fs.exists('$appDataCod4\\bin\\launcher.dll'), isFalse, reason: 'launcher rolled back at failAt=$failAt');
        expect(fs.exists('$appDataCod4\\bin\\cod4x_021\\cod4x_021.dll'), isFalse, reason: 'cod4x_021 rolled back at failAt=$failAt');
        expect(ov.readReceipt(gameDir), isNull, reason: 'receipt removed at failAt=$failAt');
      }

      // 2. Clean commit succeeds, writes installed receipt, detects CoD4X 21.8 active, and never writes .rehlsw-game.
      final okFs = MemLibFs()
        ..put(exePath, pe17)
        ..put(r'C:\Games\CoD4\mss32.dll', stockMiles)
        ..put('$dataDir\\stage\\mss32.dll', shimBytes)
        ..put('$dataDir\\stage\\launcher.dll', launcherBytes)
        ..put('$dataDir\\stage\\cod4x_021.dll', clientBytes);
      final okOv = Cod4xOverlay(okFs, dataDir: dataDir, assets: testAssets);
      final okRes = okOv.commitStaged(
        exePath: exePath,
        localAppData: localAppData,
        stagedById: <String, String>{
          'mss32': '$dataDir\\stage\\mss32.dll',
          'launcher': '$dataDir\\stage\\launcher.dll',
          'cod4x_021': '$dataDir\\stage\\cod4x_021.dll',
        },
      );
      expect(okRes.ok, isTrue);
      expect(okRes.receipt?.isInstalled, isTrue);
      expect(okFs.exists(r'C:\Games\CoD4\.rehlsw-game'), isFalse);
      final detected = detectCod4Install(okFs, exePath, localAppData: localAppData);
      expect(detected.cod4xActive, isTrue);
      expect(detected.displayVersion, 'CoD4X 21.8');
    });

    test('failed AppData repair preserves pre-existing shim and crash recovery restores overwritten AppData from disk backup', () {
      const gameDir = r'C:\Games\CoD4';
      const exePath = r'C:\Games\CoD4\iw3mp.exe';
      const localAppData = r'C:\Users\Alice\AppData\Local';
      const appDataCod4 = r'C:\Users\Alice\AppData\Local\CallofDuty4MW';
      const dataDir = r'C:\Users\Alice\AppData\Roaming\reHLSW';

      final pe17 = _fakePe(0xF02C7DE8, 0xE44589FF);
      final stockMiles = _fakeStockMiles();
      final shimBytes = _fakeCod4xShim();
      final oldLauncherBytes = Uint8List.fromList(latin1.encode('MZ...old-launcher...'));
      final launcherBytes = Uint8List.fromList(latin1.encode('MZ...new-launcher...'));
      final clientBytes = Uint8List.fromList(latin1.encode('MZ...CoD4 MP 21.8...'));

      final testAssets = <Cod4xAsset>[
        Cod4xAsset(
          id: 'mss32',
          repo: 'CoD4x-mss',
          tag: '1.0.2',
          fileName: 'mss32.dll',
          root: Cod4xAssetRoot.gameDir,
          relativePath: 'mss32.dll',
          size: shimBytes.length,
          sha256: sha256Hex(shimBytes),
          license: 'MIT',
          isDll: true,
        ),
        Cod4xAsset(
          id: 'launcher',
          repo: 'CoD4x-launcher',
          tag: '1.1.3',
          fileName: 'launcher.dll',
          root: Cod4xAssetRoot.appData,
          relativePath: 'bin/launcher.dll',
          size: launcherBytes.length,
          sha256: sha256Hex(launcherBytes),
          license: 'MIT',
          isDll: true,
        ),
        Cod4xAsset(
          id: 'cod4x_021',
          repo: 'CoD4x_Client_pub',
          tag: '21.8',
          fileName: 'cod4x_021.dll',
          root: Cod4xAssetRoot.appData,
          relativePath: 'bin/cod4x_021/cod4x_021.dll',
          size: clientBytes.length,
          sha256: sha256Hex(clientBytes),
          license: 'MIT',
          isDll: true,
        ),
      ];

      // 1. Pre-existing shim + stock miles32.dll + old launcher.dll (missing cod4x_021.dll -> repairAppData).
      // Inject write failure on cod4x_021.dll: rollback must preserve pre-existing shim AND restore old launcher.dll.
      final fs = MemLibFs()
        ..put(exePath, pe17)
        ..put(r'C:\Games\CoD4\mss32.dll', shimBytes)
        ..put(r'C:\Games\CoD4\miles32.dll', stockMiles)
        ..put('$appDataCod4\\bin\\launcher.dll', oldLauncherBytes)
        ..put('$dataDir\\stage\\launcher.dll', launcherBytes)
        ..put('$dataDir\\stage\\cod4x_021.dll', clientBytes);

      final ov = Cod4xOverlay(
        fs,
        dataDir: dataDir,
        assets: testAssets,
        writeFile: (dest, bytes) {
          if (dest.endsWith('cod4x_021.dll')) {
            throw StateError('injected repair failure');
          }
          fs.writeAtomic(dest, bytes);
        },
      );
      final res = ov.commitStaged(
        exePath: exePath,
        localAppData: localAppData,
        stagedById: <String, String>{
          'launcher': '$dataDir\\stage\\launcher.dll',
          'cod4x_021': '$dataDir\\stage\\cod4x_021.dll',
        },
      );
      expect(res.ok, isFalse);
      expect(res.rolledBack, isTrue);
      expect(sha256Hex(fs.read(r'C:\Games\CoD4\mss32.dll', max: 1 << 20)!), sha256Hex(shimBytes), reason: 'pre-existing shim preserved');
      expect(sha256Hex(fs.read(r'C:\Games\CoD4\miles32.dll', max: 1 << 20)!), sha256Hex(stockMiles), reason: 'miles32 preserved');
      expect(sha256Hex(fs.read('$appDataCod4\\bin\\launcher.dll', max: 1 << 20)!), sha256Hex(oldLauncherBytes), reason: 'old launcher restored');

      // 2. Simulate hard process crash mid-repair: pending receipt + on-disk backup remain, new launcher already written.
      final id = ov.installIdFor(gameDir);
      final appDataBackup = '$dataDir\\cod4x\\backups\\$id\\appdata\\launcher.orig';
      fs
        ..put(appDataBackup, oldLauncherBytes)
        ..put('$appDataCod4\\bin\\launcher.dll', launcherBytes)
        ..put(
          ov.receiptPathFor(id),
          Uint8List.fromList(utf8.encode(jsonEncode(Cod4xReceipt(
            installId: id,
            state: 'pending',
            gameDir: gameDir,
            appDataCod4Dir: appDataCod4,
            exePath: exePath,
            origIw3mpSha256: sha256Hex(pe17),
            iw3mpBackupPath: ov.iw3mpBackupPathFor(id),
            origMilesSha256: sha256Hex(stockMiles),
            milesPreexisted: true,
            shimPreexisted: true,
            shimSha256: sha256Hex(shimBytes),
            appDataFiles: <Cod4xTrackedFile>[
              Cod4xTrackedFile(
                id: 'launcher',
                relativePath: 'bin/launcher.dll',
                sha256: sha256Hex(launcherBytes),
                createdByRehlsw: false,
                backupPath: appDataBackup,
                origSha256: sha256Hex(oldLauncherBytes),
              ),
              Cod4xTrackedFile(
                id: 'cod4x_021',
                relativePath: 'bin/cod4x_021/cod4x_021.dll',
                sha256: sha256Hex(clientBytes),
                createdByRehlsw: true,
              ),
            ],
          ).toJson()))),
        );
      final recovered = Cod4xOverlay(fs, dataDir: dataDir, assets: testAssets).recoverPending(gameDir);
      expect(recovered, isTrue);
      expect(sha256Hex(fs.read(r'C:\Games\CoD4\mss32.dll', max: 1 << 20)!), sha256Hex(shimBytes));
      expect(sha256Hex(fs.read('$appDataCod4\\bin\\launcher.dll', max: 1 << 20)!), sha256Hex(oldLauncherBytes));
      expect(fs.exists(appDataBackup), isFalse);
      expect(ov.readReceipt(gameDir), isNull);
    });

    test('uninstall keeps iw3mp.exe backup when iw3mp.exe is missing and catches write errors cleanly', () {
      const gameDir = r'C:\Games\CoD4';
      const exePath = r'C:\Games\CoD4\iw3mp.exe';
      const localAppData = r'C:\Users\Alice\AppData\Local';
      const dataDir = r'C:\Users\Alice\AppData\Roaming\reHLSW';

      final pe17 = _fakePe(0xF02C7DE8, 0xE44589FF);
      final stockMiles = _fakeStockMiles();
      final shimBytes = _fakeCod4xShim();
      final launcherBytes = Uint8List.fromList(latin1.encode('MZ...launcher...'));

      final testAssets = <Cod4xAsset>[
        Cod4xAsset(
          id: 'mss32',
          repo: 'CoD4x-mss',
          tag: '1.0.2',
          fileName: 'mss32.dll',
          root: Cod4xAssetRoot.gameDir,
          relativePath: 'mss32.dll',
          size: shimBytes.length,
          sha256: sha256Hex(shimBytes),
          license: 'MIT',
          isDll: true,
        ),
        Cod4xAsset(
          id: 'launcher',
          repo: 'CoD4x-launcher',
          tag: '1.1.3',
          fileName: 'launcher.dll',
          root: Cod4xAssetRoot.appData,
          relativePath: 'bin/launcher.dll',
          size: launcherBytes.length,
          sha256: sha256Hex(launcherBytes),
          license: 'MIT',
          isDll: true,
        ),
      ];

      final fs = MemLibFs()
        ..put(exePath, pe17)
        ..put(r'C:\Games\CoD4\mss32.dll', stockMiles)
        ..put('$dataDir\\stage\\mss32.dll', shimBytes)
        ..put('$dataDir\\stage\\launcher.dll', launcherBytes);
      final ov = Cod4xOverlay(fs, dataDir: dataDir, assets: testAssets);
      final commit = ov.commitStaged(
        exePath: exePath,
        localAppData: localAppData,
        stagedById: <String, String>{
          'mss32': '$dataDir\\stage\\mss32.dll',
          'launcher': '$dataDir\\stage\\launcher.dll',
        },
      );
      expect(commit.ok, isTrue);

      // Delete iw3mp.exe before uninstalling: backup MUST be preserved and iw3mpModified reported true.
      fs.delete(exePath);
      final un = ov.uninstall(gameDir: gameDir, localAppData: localAppData);
      expect(un.ok, isTrue);
      expect(un.iw3mpModified, isTrue);
      expect(un.iw3mpBackupPath, isNotEmpty);
      expect(fs.exists(un.iw3mpBackupPath), isTrue);

      // Restore catches write failure cleanly without throwing.
      final failingOv = Cod4xOverlay(
        fs,
        dataDir: dataDir,
        assets: testAssets,
        writeFile: (_, _) => throw StateError('disk full'),
      );
      final restoreErr = failingOv.restoreIw3mpBackup(
        exePath: exePath,
        backupPath: un.iw3mpBackupPath,
        expectedSha256: un.origIw3mpSha256,
      );
      expect(restoreErr, contains('disk full'));
    });
  });
}
