// App core audit: the cache file, program starts, system tools, the update installer, stored poison.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/new_game.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/services.dart';
import 'package:rehlsw/core/win32.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

class _MaxFs extends plat.MemFs {
  final List<int> maxes = [];
  @override
  Uint8List? read(String path, {int max = 1 << 30}) {
    maxes.add(max);
    return super.read(path, max: max);
  }
}

void main() {
  test('16 X60b audit S-40: a row of the cache file has an address as its host, nothing else (05 L27)', () {
    Object? row(String host) => recordFromJson({'host': host, 'port': 27015, 'name': 'n', 'game': 'g'});
    expect(row('8.8.4.4'), isNotNull);
    expect(row('192.168.1.5'), isNotNull, reason: 'a LAN party list of an own master');
    expect(row('2001:db8::1'), isNotNull);
    for (final h in ['1.2.3.4\nrm -rf x', 'a', 'evil.example', r'\\evil\share', '1.2.3.4 ', '01.2.3.4', '']) {
      expect(row(h), isNull, reason: h);
    }
  });

  test('16 X55 audit S-41: games_user.yml is read with its own bound, not with a gigabyte buffer (08 GD3)', () {
    final fs = _MaxFs()..write('/data/games_user.yml', utf8.encode('# mine\n'));
    const g = GameDef(key: 'hutshooter', name: 'Hut Shooter', family: 'q3', lanPorts: [29070]);
    expect(addUserGame(fs, '/data', g), isNull);
    expect(fs.maxes, isNotEmpty);
    expect(fs.maxes.every((m) => m <= 4 * 1024 * 1024 + 1), isTrue, reason: '${fs.maxes}');
  });

  test('16 X60b audit S-42: a batch file is never started with an argument the command shell would read as its own (07 J13)', () async {
    if (!Platform.isWindows) return;
    final tmp = Directory.systemTemp.createTempSync('rehlsw-audit-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final marker = File('${tmp.path}\\ran.txt');
    for (final ext in const ['bat', 'cmd', 'BAT']) {
      final f = File('${tmp.path}\\start.$ext')..writeAsStringSync('@echo off\r\nrem a game start script\r\n');
      for (final arg in ['a&echo x>"${marker.path}"', 'a|b', '100%PATH%', 'x^y', 'a<b', 'a>b', 'say "hi"', 'a!b!']) {
        final r = await IoProcessLauncher().start(LaunchSpec(f.path, ['+password', arg, '+connect', '1.2.3.4:27015'], tmp.path));
        expect(r, isNotNull, reason: '$ext $arg');
        expect(r, isNot('elevation'));
      }
    }
    expect(marker.existsSync(), isFalse);
  }, tags: const <String>['win-only']);

  test('16 X60b audit S-43: system tools are started from the system folder, never by a bare name', () {
    if (!Platform.isWindows) return;
    for (final t in const ['reg.exe', 'explorer.exe', 'rundll32.exe']) {
      final p = systemTool(t);
      expect(p.toLowerCase(), endsWith('\\${t.toLowerCase()}'), reason: p);
      expect(RegExp(r'^[A-Za-z]:\\').hasMatch(p), isTrue, reason: p);
      expect(File(p).existsSync(), isTrue, reason: p);
    }
  }, tags: const <String>['win-only']);

  test('16 X60b audit S-54: Open game folder starts Explorer by its full path too (game_actions.dart takes folderOpener)', () {
    if (!Platform.isWindows) return;
    expect(RegExp('^[A-Za-z]:').hasMatch(DesktopPlatform.current.folderOpener), isTrue, reason: DesktopPlatform.current.folderOpener);
  }, tags: const <String>['win-only']);

  test('16 X62a audit S-33: the app holds the installer of an update: the checked file or nothing (14 U22b)', () {
    if (!Platform.isWindows) return;
    final tmp = Directory.systemTemp.createTempSync('rehlsw-audit-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final f = File('${tmp.path}\\rehlsw.exe.setup.exe')..writeAsBytesSync(utf8.encode('the installer'));
    final sha = plat.sha256Hex(utf8.encode('the installer'));
    expect(AppServices.holdUpdateSetup(f.path, plat.sha256Hex(utf8.encode('another file'))), isNull);
    final held = AppServices.holdUpdateSetup(f.path, sha);
    expect(held, isNotNull);
    expect(held!.path.toLowerCase(), f.resolveSymbolicLinksSync().toLowerCase());
    // held: nobody writes or deletes it now
    expect(() => f.writeAsStringSync('swapped'), throwsA(isA<FileSystemException>()));
    expect(f.deleteSync, throwsA(isA<FileSystemException>()));
    held.release();
    f.deleteSync();
    expect(AppServices.defaultSetupHold, isNotNull, reason: 'wired by default on Windows');
  }, tags: const <String>['win-only']);

  test('16 X60b audit S-44 (08 G4): the start never looks for lost games on another computer (a share as install folder)', () {
    final fs = _DirFs();
    final lib = AppLibrary(catalog, Library(fs, '/user'), fs: fs);
    expect(lib.addLost(r'\\evil.example\share'), 0);
    expect(lib.addLost('//evil.example/share'), 0);
    expect(fs.asked, isEmpty);
    lib.addLost(r'C:\Games');
    expect(fs.asked, [r'C:\Games']);
  });

  test('16 X60b audit S-45 (08 G19c): a program without a readable icon is read once, not at every change of the library', () async {
    final tmp = Directory.systemTemp.createTempSync('rehlsw-audit-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final exe = File('${tmp.path}${Platform.pathSeparator}game.exe')..writeAsBytesSync(Uint8List(2048));
    final fs = MemLibFs();
    final cat = catalog;
    final lib = Library(fs, '/user');
    final d = cat.games.firstWhere((g) => g.key == 'quake3');
    lib.entries.add(LibraryEntry(id: 'aa11')
      ..gameKey = d.key
      ..title = d.name
      ..exePath = exe.path);
    final app = AppLibrary(cat, lib, fs: fs);
    for (var i = 0; i < 3; i++) {
      expect(await app.readProgramIcons('${tmp.path}${Platform.pathSeparator}icons', (_) => false), 0);
    }
    expect(app.programIconReads, 1);
  });

  test('Win32 HKCU read flags include RRF_NOEXPAND and scheme register/unregister round-trips cleanly', () async {
    expect(Win32.hkcuReadFlags & 0x10000000, 0x10000000, reason: 'RRF_NOEXPAND is required alongside RRF_RT_REG_EXPAND_SZ');
    expect(Win32.hkcuReadFlags & 0x00000002, 0x00000002, reason: 'RRF_RT_REG_SZ');
    expect(Win32.hkcuReadFlags & 0x00000004, 0x00000004, reason: 'RRF_RT_REG_EXPAND_SZ');
    if (!Platform.isWindows) return;
    // Only run live HKCU round-trip if rehlsw:// is not currently registered by the user.
    final probe = Process.runSync('reg', ['query', r'HKCU\Software\Classes\rehlsw\shell\open\command', '/ve']);
    if (probe.exitCode == 0) return;
    const testExe = r'C:\rehlsw-roundtrip-test\rehlsw.exe';
    try {
      expect(await Win32.registerScheme(testExe, userAction: true), isTrue);
      expect(await Win32.unregisterScheme(r'C:\other\rehlsw.exe', userAction: true), isFalse);
      expect(await Win32.unregisterScheme(testExe, userAction: false), isFalse);
      expect(await Win32.unregisterScheme(testExe, userAction: true), isTrue);
      final after = Process.runSync('reg', ['query', r'HKCU\Software\Classes\rehlsw']);
      expect(after.exitCode, isNot(0));
    } finally {
      await Win32.unregisterScheme(testExe, userAction: true);
    }
  });

  test('automatic client update checks respect update.auto == 0 while manual checkUpdates still runs', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    lib.entries.add(
      LibraryEntry(id: 'aa22')
        ..gameKey = 'quake3'
        ..title = 'ioquake3'
        ..exePath = '/games/q3/ioquake3.exe'
        ..clientSource = 'github:ioquake/ioq3/win64.zip'
        ..clientRelease = 'v1.0.0',
    );
    final requests = <String>[];
    final transport = _CountingDownloadTransport(requests);
    final manifest = ClientManifest()
      ..game = 'quake3'
      ..name = 'ioquake3'
      ..exe = 'ioquake3.exe'
      ..available = true
      ..items.add(
        ClientItem(
          name: 'ioquake3',
          spec: 'github:ioquake/ioq3/win64.zip',
          required: true,
        ),
      );
    final appLib = AppLibrary(
      catalog,
      lib,
      fs: fs,
      transport: transport,
      clients: <ClientManifest>[manifest],
    );
    final settings = plat.Settings()..set('update.auto', '0');

    expect(await appLib.checkAutomaticUpdates(enabled: settings.onUnless0('update.auto')), isFalse);
    expect(requests, isEmpty);

    // Manual update check still runs even when automatic update checks are disabled.
    await appLib.checkUpdates(force: true);
    expect(requests, isNotEmpty);

    // Enabling update.auto allows automatic client update checks when not package-managed.
    final before = requests.length;
    settings.set('update.auto', '1');
    expect(await appLib.checkAutomaticUpdates(enabled: settings.onUnless0('update.auto')), isTrue);
    expect(requests.length, greaterThanOrEqualTo(before));

    // Package-managed installs (e.g. Microsoft Store MSIX, Flatpak) never run automatic client update checks
    // even when update.auto is unset or 1.
    final managedRequests = <String>[];
    final managedLib = AppLibrary(
      catalog,
      lib,
      fs: fs,
      transport: _CountingDownloadTransport(managedRequests),
      clients: <ClientManifest>[manifest],
    );
    final msStoreFs = plat.MemFs()
      ..write(r'C:\Program Files\WindowsApps\reHLSW\rehlsw.exe', const [1])
      ..write(r'C:\Program Files\WindowsApps\reHLSW\.packaged', utf8.encode('package=msstore\n'));
    final msStoreUpdater = plat.Updater(
      source: plat.UpdateSource(updateUrl: 'https://github.com/triple030/reHLSW/releases/latest/download/update.json'),
      plain: plat.FakeTransport((_) => plat.HttpAns.bytes(200, const {}, const [])),
      fs: msStoreFs,
      clock: plat.FakeClock(),
      program: r'C:\Program Files\WindowsApps\reHLSW\rehlsw.exe',
      pid: 42,
      userAgent: 'reHLSW/1.1.0',
    );
    expect(msStoreUpdater.isPackageManaged, isTrue);

    final unsetSettings = plat.Settings();
    expect(
      await managedLib.checkAutomaticUpdates(
        enabled: !msStoreUpdater.isPackageManaged && unsetSettings.onUnless0('update.auto'),
      ),
      isFalse,
    );
    expect(
      await managedLib.checkAutomaticUpdates(
        enabled: !msStoreUpdater.isPackageManaged && settings.onUnless0('update.auto'),
      ),
      isFalse,
    );
    expect(managedRequests, isEmpty);

    // Verify main.dart gates both automatic client update timers on package-managed state and update.auto.
    final mainSrc = File('lib/main.dart').readAsStringSync();
    expect(
      mainSrc,
      contains("enabled: !services.updater.isPackageManaged && env.settings.onUnless0('update.auto')"),
    );
    expect(mainSrc, isNot(contains('Timer(const Duration(seconds: 30), () => unawaited(library.checkUpdates()))')));
    expect(mainSrc, isNot(contains('Timer.periodic(const Duration(hours: 24), (_) => unawaited(library.checkUpdates()))')));
  });
}

class _CountingDownloadTransport implements DownloadTransport {
  _CountingDownloadTransport(this.urls);
  final List<String> urls;

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const <String, String>{}, bool head = false}) async {
    urls.add(url);
    return DownloadResponse(304, const <String, String>{}, const Stream<List<int>>.empty());
  }
}

class _DirFs extends MemLibFs {
  final List<String> asked = [];
  @override
  bool dirExists(String path) {
    asked.add(path);
    return super.dirExists(path);
  }
}
