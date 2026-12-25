import 'dart:convert';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

import 'golden/updates_adapter.dart' show signedList, testPub;

void main() {
  Updater makeUpdater({
    required Fs fs,
    required String program,
    Map<String, String> environment = const {},
    HttpTransport? transport,
  }) {
    return Updater(
      source: UpdateSource(updateUrl: 'https://github.com/triple030/reHLSW/releases/latest/download/update.json'),
      plain: transport ?? FakeTransport((_) => HttpAns.bytes(200, {}, utf8.encode(signedList()))),
      fs: fs,
      clock: FakeClock(),
      program: program,
      pid: 42,
      userAgent: 'reHLSW/1.0.0',
      publicKey: testPub,
      environment: environment,
    );
  }

  group('package manager detection', () {
    test('detects Flatpak via FLATPAK_ID environment variable', () {
      final fs = MemFs()..write('/home/user/rehlsw', const [1]);
      final up = makeUpdater(
        fs: fs,
        program: '/home/user/rehlsw',
        environment: const {'FLATPAK_ID': 'io.github.triple030.reHLSW'},
      );
      expect(up.isPackageManaged, isTrue);
      expect(up.canCheck, isFalse);
      expect(up.canReplace, isFalse);
    });

    test('detects Flatpak via /.flatpak-info sandbox file', () {
      final fs = MemFs()
        ..write('/.flatpak-info', utf8.encode('[Application]\nname=io.github.triple030.reHLSW\n'))
        ..write('/app/lib/rehlsw/rehlsw', const [1]);
      final up = makeUpdater(fs: fs, program: '/app/lib/rehlsw/rehlsw');
      expect(up.isPackageManaged, isTrue);
      expect(up.canCheck, isFalse);
      expect(up.canReplace, isFalse);
    });

    test('detects system package installs under /usr/bin, /usr/lib/rehlsw, and /usr/lib64/rehlsw', () {
      for (final path in const [
        '/usr/bin/rehlsw',
        '/usr/lib/rehlsw/rehlsw',
        '/usr/lib64/rehlsw/rehlsw',
      ]) {
        final fs = MemFs()
          ..write(path, const [1])
          ..write('/usr/share/rehlsw/packaged', utf8.encode('package=deb\n'));
        final up = makeUpdater(fs: fs, program: path);
        expect(up.isPackageManaged, isTrue, reason: path);
        expect(up.canCheck, isFalse, reason: path);
        expect(up.canReplace, isFalse, reason: path);
      }
    });

    test('detects /opt/rehlsw install with /usr/share/rehlsw/packaged marker', () {
      final fs = MemFs()
        ..write('/opt/rehlsw/rehlsw', const [1])
        ..write('/usr/share/rehlsw/packaged', utf8.encode('package=deb\n'));
      final up = makeUpdater(fs: fs, program: '/opt/rehlsw/rehlsw');
      expect(up.isPackageManaged, isTrue);
      expect(up.canCheck, isFalse);
      expect(up.canReplace, isFalse);
    });

    test('detects bundle-local .packaged marker beside the executable', () {
      final fs = MemFs()
        ..write('/srv/custom/rehlsw/rehlsw', const [1])
        ..write('/srv/custom/rehlsw/.packaged', utf8.encode('package=deb\n'));
      final up = makeUpdater(fs: fs, program: '/srv/custom/rehlsw/rehlsw');
      expect(up.isPackageManaged, isTrue);
      expect(up.canCheck, isFalse);
      expect(up.canReplace, isFalse);
    });

    test('portable Linux bundle in user home is not treated as package-managed even if system marker exists', () {
      final fs = MemFs()
        ..write('/home/user/reHLSW/rehlsw', const [1])
        ..write('/home/user/reHLSW/lib/libapp.so', const [1])
        ..write('/usr/share/rehlsw/packaged', utf8.encode('package=deb\n'));
      final up = makeUpdater(fs: fs, program: '/home/user/reHLSW/rehlsw');
      expect(up.isPackageManaged, isFalse);
      expect(up.isFolderProgram, isTrue);
      expect(up.canCheck, isTrue);
      expect(up.canReplace, isFalse);
    });

    test('Windows installed build is not package-managed', () {
      final fs = MemFs()
        ..write('C:/Program Files/reHLSW/rehlsw.exe', const [1])
        ..write('C:/Program Files/reHLSW/data/app.so', const [1])
        ..write('C:/Program Files/reHLSW/unins000.exe', const [1]);
      final up = makeUpdater(fs: fs, program: 'C:/Program Files/reHLSW/rehlsw.exe');
      expect(up.isPackageManaged, isFalse);
      expect(up.canCheck, isTrue);
      expect(up.canReplace, isTrue);
    });

    test('UpdateService disables automatic checks and blocks self-update installs when package-managed', () async {
      final fs = MemFs()
        ..write('/usr/lib/rehlsw/rehlsw', const [1])
        ..write('/usr/lib/rehlsw/lib/libapp.so', const [1])
        ..write('/usr/lib/rehlsw/.packaged', utf8.encode('package=deb\n'))
        ..write('/usr/share/rehlsw/packaged', utf8.encode('package=deb\n'));
      final clock = FakeClock();
      final timers = FakeTimers(clock);
      final net = FakeTransport((_) => HttpAns.bytes(200, {}, utf8.encode(signedList())));
      final offered = <UpdateInfo>[];
      final settings = <String, String>{};
      final up = makeUpdater(fs: fs, program: '/usr/lib/rehlsw/rehlsw', transport: net);
      final svc = UpdateService(
        updater: up,
        guard: UpdateGuard(fs: fs, dataDir: '/home/user/.config/rehlsw', exe: '/usr/lib/rehlsw/rehlsw', clock: clock, windows: false),
        clock: clock,
        timers: timers,
        current: '0.2.33',
        rid: 'linux-x64',
        getSetting: (k) => settings[k] ?? '',
        setSetting: (k, v) => settings[k] = v,
        gameRunning: () => false,
        launch: (_, _) async {},
        exit: () {},
        onOffer: offered.add,
      );

      svc.start();
      await timers.advance(const Duration(hours: 25));
      expect(net.sent, isEmpty);
      expect(offered, isEmpty);

      final info = UpdateInfo('1.1.0', 'https://github.com/triple030/reHLSW/releases/download/v1.1.0/rehlsw.tar.gz', 100, 'a' * 64);
      expect(await svc.install(info), UpdateFlow.failed(up.packageManagedMessage));
      expect(await svc.install(info), contains('sudo apt update && sudo apt upgrade'));
    });

    test('UpdateService.install returns package-specific instructions for Flatpak, Snap, RPM, and AppImage', () async {
      final info = UpdateInfo('1.1.0', 'https://github.com/triple030/reHLSW/releases/download/v1.1.0/rehlsw.tar.gz', 100, 'a' * 64);
      Future<String?> runInstall({
        required Fs fs,
        required String program,
        Map<String, String> environment = const {},
      }) {
        final clock = FakeClock();
        final up = makeUpdater(fs: fs, program: program, environment: environment);
        final svc = UpdateService(
          updater: up,
          guard: UpdateGuard(fs: fs, dataDir: '/home/user/.config/rehlsw', exe: program, clock: clock, windows: false),
          clock: clock,
          timers: FakeTimers(clock),
          current: '0.2.33',
          rid: 'linux-x64',
          getSetting: (_) => '',
          setSetting: (_, _) {},
          gameRunning: () => false,
          launch: (_, _) async {},
          exit: () {},
        );
        return svc.install(info);
      }

      final flatpakFs = MemFs()..write('/app/lib/rehlsw/rehlsw', const [1]);
      expect(
        await runInstall(fs: flatpakFs, program: '/app/lib/rehlsw/rehlsw', environment: const {'FLATPAK_ID': 'io.github.triple030.reHLSW'}),
        contains('flatpak update'),
      );

      final snapFs = MemFs()..write('/snap/rehlsw/1/rehlsw', const [1]);
      expect(
        await runInstall(fs: snapFs, program: '/snap/rehlsw/1/rehlsw', environment: const {'SNAP': '/snap/rehlsw/1'}),
        contains('snap refresh'),
      );

      final appImageFs = MemFs()..write('/tmp/rehlsw', const [1]);
      expect(
        await runInstall(fs: appImageFs, program: '/tmp/rehlsw', environment: const {'APPIMAGE': '/tmp/rehlsw.AppImage'}),
        contains('AppImage'),
      );

      final rpmFs = MemFs()
        ..write('/usr/lib/rehlsw/rehlsw', const [1])
        ..write('/usr/lib/rehlsw/.packaged', utf8.encode('package=rpm\n'));
      expect(
        await runInstall(fs: rpmFs, program: '/usr/lib/rehlsw/rehlsw'),
        contains('dnf upgrade'),
      );
    });

    test('detects SNAP and APPIMAGE, formats package-specific message from .packaged, and includes linux-arm64 rid', () {
      final fs = MemFs()
        ..write('/home/user/rehlsw', const [1])
        ..write('/usr/lib/rehlsw/rehlsw', const [1])
        ..write('/usr/lib/rehlsw/.packaged', utf8.encode('package=rpm\nversion=1.0.0\n'));
      final snap = makeUpdater(fs: fs, program: '/home/user/rehlsw', environment: const {'SNAP': '/snap/rehlsw/1'});
      expect(snap.isPackageManaged, isTrue);
      expect(snap.packageManagedMessage, contains('snap refresh'));

      final appImage = makeUpdater(fs: fs, program: '/home/user/rehlsw', environment: const {'APPIMAGE': '/tmp/rehlsw.AppImage'});
      expect(appImage.isPackageManaged, isTrue);
      expect(appImage.packageManagedMessage, contains('AppImage'));

      final rpm = makeUpdater(fs: fs, program: '/usr/lib/rehlsw/rehlsw');
      expect(rpm.isPackageManaged, isTrue);
      expect(rpm.packageManagedMessage, contains('dnf upgrade'));

      expect(UpdateList.rids, containsAll(['win-x64', 'linux-x64', 'linux-arm64']));
    });
  });
}
