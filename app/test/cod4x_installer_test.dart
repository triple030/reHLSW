import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/cod4x_installer.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

Uint8List _pe17() {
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
  bd.setUint32(0xACE, 0xF02C7DE8, Endian.little);
  bd.setUint32(0xACE + 4, 0xE44589FF, Endian.little);
  return buf;
}

Uint8List _stockMiles() {
  final buf = Uint8List(1024);
  final bd = ByteData.sublistView(buf);
  buf[0] = 0x4D;
  buf[1] = 0x5A;
  bd.setUint32(0x3C, 0x80, Endian.little);
  buf[0x80] = 0x50;
  buf[0x81] = 0x45;
  final m = latin1.encode('Miles Sound System AIL_startup');
  buf.setRange(0x100, 0x100 + m.length, m);
  return buf;
}

class _MapTransport implements DownloadTransport {
  _MapTransport(this.byUrl);
  final Map<String, Uint8List> byUrl;

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final b = byUrl[url];
    if (b == null) {
      return DownloadResponse(404, const <String, String>{}, const Stream<List<int>>.empty());
    }
    return DownloadResponse(
      200,
      <String, String>{'content-length': '${b.length}'},
      head ? const Stream<List<int>>.empty() : Stream<List<int>>.value(b),
    );
  }
}

class _ReadOnlyDirFs extends MemLibFs {
  _ReadOnlyDirFs(this.blockedDir);
  final String blockedDir;

  @override
  void writeAtomic(String path, List<int> bytes) {
    if (pnorm(path).startsWith('${pnorm(blockedDir)}/')) {
      throw StateError('Access is denied');
    }
    super.writeAtomic(path, bytes);
  }
}

void main() {
  const exePath = r'C:\Games\CoD4\iw3mp.exe';
  const localAppData = r'C:\Users\Alice\AppData\Local';
  const dataDir = r'C:\Users\Alice\AppData\Roaming\reHLSW';

  final shimBytes = Uint8List.fromList(latin1.encode('MZ...StartLauncher...get_mss32_version...'));
  final launcherBytes = Uint8List.fromList(latin1.encode('MZ...launcher.dll...'));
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

  test('refuses non-Windows, running iw3mp, empty process snapshot, and read-only Program Files before downloading', () async {
    final fs = _ReadOnlyDirFs(r'C:\Program Files\CoD4')
      ..put(exePath, _pe17())
      ..put(r'C:\Games\CoD4\mss32.dll', _stockMiles());
    final lib = Library(fs, dataDir);
    final entry = LibraryEntry(id: '11111111-1111-1111-1111-111111111111')
      ..title = 'Call of Duty 4'
      ..gameKey = 'callofduty4'
      ..exePath = exePath;
    lib.entries.add(entry);
    final appLib = AppLibrary(catalog, lib, fs: fs, windows: true, localAppDataPath: () => localAppData);
    final emptyTransport = _MapTransport(const <String, Uint8List>{});

    // 1. Non-Windows refused cleanly.
    final linuxInstaller = Cod4xInstaller(
      library: appLib,
      downloader: Downloader(emptyTransport),
      isWindows: false,
      localAppData: () => localAppData,
      runningNames: () => const <String>{'explorer'},
      assets: testAssets,
    );
    final rLinux = await linuxInstaller.install(entry, JobState());
    expect(rLinux.ok, isFalse);
    expect(rLinux.error, contains('Windows only'));

    // 2. Running iw3mp refused cleanly (Win32 strips .exe).
    final runningInstaller = Cod4xInstaller(
      library: appLib,
      downloader: Downloader(emptyTransport),
      isWindows: true,
      localAppData: () => localAppData,
      runningNames: () => const <String>{'explorer', 'iw3mp'},
      assets: testAssets,
    );
    final rRun = await runningInstaller.install(entry, JobState());
    expect(rRun.ok, isFalse);
    expect(rRun.error, contains('Close Call of Duty 4'));

    // 3. Empty process snapshot (Win32 Toolhelp failure) refused safely.
    final emptyProcInstaller = Cod4xInstaller(
      library: appLib,
      downloader: Downloader(emptyTransport),
      isWindows: true,
      localAppData: () => localAppData,
      runningNames: () => const <String>{},
      requireNonEmptyProcesses: true,
      assets: testAssets,
    );
    final rEmpty = await emptyProcInstaller.install(entry, JobState());
    expect(rEmpty.ok, isFalse);
    expect(rEmpty.error, contains('running processes'));

    // 4. Write-protected Program Files folder fails cleanly before downloading.
    final pfEntry = LibraryEntry(id: '22222222-2222-2222-2222-222222222222')
      ..title = 'Call of Duty 4'
      ..gameKey = 'callofduty4'
      ..exePath = r'C:\Program Files\CoD4\iw3mp.exe';
    fs.fileData['C:/Program Files/CoD4/iw3mp.exe'] = _pe17();
    fs.fileData['C:/Program Files/CoD4/mss32.dll'] = _stockMiles();
    fs.dirSet.add('C:/Program Files/CoD4');
    final pfInstaller = Cod4xInstaller(
      library: appLib,
      downloader: Downloader(emptyTransport),
      isWindows: true,
      localAppData: () => localAppData,
      runningNames: () => const <String>{'explorer'},
      assets: testAssets,
    );
    final rPf = await pfInstaller.install(pfEntry, JobState());
    expect(rPf.ok, isFalse);
    expect(rPf.protectedFolder, isTrue);
    expect(rPf.error, contains('write-protected'));
  });

  test('downloads, verifies SHA-256, commits CoD4X, updates Games version, and reversibly uninstalls', () async {
    final stock = _stockMiles();
    final stockSha = sha256Hex(stock);
    final fs = MemLibFs()
      ..put(exePath, _pe17())
      ..put(r'C:\Games\CoD4\mss32.dll', stock)
      ..put('$localAppData\\CallofDuty4MW\\players\\profiles\\Alice\\mpdata', const [1, 2, 3]);
    final lib = Library(fs, dataDir);
    final entry = LibraryEntry(id: '11111111-1111-1111-1111-111111111111')
      ..title = 'Call of Duty 4'
      ..gameKey = 'callofduty4'
      ..exePath = exePath
      ..showVersion = true;
    lib.entries.add(entry);
    final appLib = AppLibrary(catalog, lib, fs: fs, windows: true, localAppDataPath: () => localAppData);
    appLib.detectVersions();
    expect(lib.listRows().single.note, '1.7');

    final transport = _MapTransport(<String, Uint8List>{
      testAssets[0].url: shimBytes,
      testAssets[1].url: launcherBytes,
      testAssets[2].url: clientBytes,
    });
    final installer = Cod4xInstaller(
      library: appLib,
      downloader: Downloader(transport),
      isWindows: true,
      localAppData: () => localAppData,
      runningNames: () => const <String>{'explorer'},
      assets: testAssets,
    );

    final job = JobState();
    final outcome = await installer.install(entry, job);
    expect(outcome.ok, isTrue, reason: outcome.error);
    expect(job.done, isTrue);
    expect(job.problem, isNull);
    expect(lib.listRows().single.note, 'CoD4X 21.8');
    expect(installer.receiptFor(entry)?.isInstalled, isTrue);
    // No stray staging directory left behind.
    expect(fs.dirs('$dataDir\\cod4x\\stage'), isEmpty);

    // Reversible uninstall restores stock mss32.dll, deletes miles32.dll, cleans AppData DLLs, preserves mpdata, and reverts badge to 1.7!
    final un = await installer.uninstall(entry);
    expect(un.ok, isTrue, reason: un.error);
    expect(sha256Hex(fs.read(r'C:\Games\CoD4\mss32.dll', max: 1 << 20)!), stockSha);
    expect(fs.exists(r'C:\Games\CoD4\miles32.dll'), isFalse);
    expect(fs.exists('$localAppData\\CallofDuty4MW\\bin\\launcher.dll'), isFalse);
    expect(fs.exists('$localAppData\\CallofDuty4MW\\players\\profiles\\Alice\\mpdata'), isTrue);
    expect(lib.listRows().single.note, '1.7');
    expect(installer.receiptFor(entry), isNull);
  });
}
