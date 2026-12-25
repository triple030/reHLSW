import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/launch.dart';
import 'package:rehlsw/core/linux_runner.dart';
import 'package:rehlsw/core/linux_shared_libs.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;

const List<int> _elfHeader = <int>[0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
const List<int> _appImageType2Header = <int>[0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0, 0x41, 0x49, 0x02, 0, 0, 0, 0, 0];
const List<int> _appImageType1Header = <int>[0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0, 0x41, 0x49, 0x01, 0, 0, 0, 0, 0];
final List<int> _shebangHeader = '#!/bin/sh\nexec foo'.codeUnits;

class _FakeLinuxFs extends LinuxRunnerFs {
  _FakeLinuxFs({Set<String>? files, Set<String>? dirs, Set<String>? executables})
      : files = <String>{...?files},
        dirs = <String>{...?dirs},
        executables = <String>{...?executables};

  final Set<String> files;
  final Set<String> dirs;
  final Set<String> executables;

  @override
  bool fileExists(String path) => files.contains(path);

  @override
  bool isExecutable(String path) => executables.contains(path);

  @override
  bool dirExists(String path) => dirs.contains(path);

  @override
  List<String> listDirs(String path) {
    final prefix = path.endsWith('/') ? path : '$path/';
    return <String>[
      for (final d in dirs)
        if (d.startsWith(prefix) && !d.substring(prefix.length).contains('/')) d.substring(prefix.length),
    ];
  }

  @override
  List<String> listFiles(String path) => const <String>[];

  @override
  String? readText(String path, {int maxBytes = 4096}) => null;
}

class _FakeProcess implements Process {
  _FakeProcess(this.pid);

  @override
  final int pid;

  @override
  Future<int> get exitCode => Completer<int>().future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();
}

class _FakeLddProcess implements Process {
  _FakeLddProcess({required this.exitCodeValue, this.stdoutText = ''});

  final int exitCodeValue;
  final String stdoutText;

  @override
  int get pid => 999;

  @override
  Future<int> get exitCode => Future<int>.value(exitCodeValue);

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => Stream<List<int>>.value(stdoutText.codeUnits);
}

void main() {
  group('ELF, AppImage, and script detection', () {
    test('detects native ELF headers and rejects scripts, AppImages, and Wine/Proton paths', () {
      expect(isElfMagic(_elfHeader), isTrue);
      expect(isElfMagic(_shebangHeader), isFalse);
      expect(isElfMagic(const <int>[0x4D, 0x5A, 0x90, 0x00]), isFalse);
      expect(isElfMagic(const <int>[0x7F, 0x45]), isFalse);

      expect(isAppImageHeader(_appImageType1Header), isTrue);
      expect(isAppImageHeader(_appImageType2Header), isTrue);
      expect(isAppImageHeader(_elfHeader), isFalse);

      expect(isInspectableNativeElf('/opt/game/ioquake3.x86_64', _elfHeader), isTrue);
      expect(isInspectableNativeElf('/opt/game/start.sh', _shebangHeader), isFalse);
      expect(isInspectableNativeElf('/opt/game/start', _shebangHeader), isFalse);
      expect(isInspectableNativeElf('/opt/game/Game.AppImage', _elfHeader), isFalse);
      expect(isInspectableNativeElf('/opt/game/game_bundle', _appImageType2Header), isFalse);
      expect(isInspectableNativeElf('/opt/game/game.exe', _elfHeader), isFalse);
      expect(isInspectableNativeElf('/usr/bin/wine', _elfHeader), isFalse);
      expect(isInspectableNativeElf('/home/user/.local/bin/umu-run', _elfHeader), isFalse);
      expect(isInspectableNativeElf('/home/user/.steam/proton', _elfHeader), isFalse);
      expect(isInspectableNativeElf('/opt/game/ioquake3', null), isFalse);
    });
  });

  group('ldd output parsing', () {
    test('extracts single and multiple missing libs and ignores linux-vdso and resolved entries', () {
      const lddOut = '''
\tlinux-vdso.so.1 (0x00007ffd5a3f9000)
\tlibSDL2-2.0.so.0 => /usr/lib/x86_64-linux-gnu/libSDL2-2.0.so.0 (0x00007f9a1c200000)
\tlibSDL2_image-2.0.so.0 => not found
\tlibgtk-x11-2.0.so.0 => not found
\tlibSDL2_image-2.0.so.0 => not found
\tlinux-gate.so.1 => not found
\tlibm.so.6 => /lib/x86_64-linux-gnu/libm.so.6 (0x00007f9a1c000000)
\t/lib64/ld-linux-x86-64.so.2 (0x00007f9a1c500000)
''';
      expect(
        parseLddMissingLibs(lddOut),
        <String>['libSDL2_image-2.0.so.0', 'libgtk-x11-2.0.so.0'],
      );
    });

    test('returns empty list when all libs resolve or binary is static', () {
      const okOut = '''
\tlinux-vdso.so.1 (0x00007ffd5a3f9000)
\tlibc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x00007f9a1be00000)
''';
      expect(parseLddMissingLibs(okOut), isEmpty);
      expect(parseLddMissingLibs('\tnot a dynamic executable\n'), isEmpty);
      expect(parseLddMissingLibs('\tstatically linked\n'), isEmpty);
    });
  });

  group('stderr missing shared library parsing', () {
    test('extracts glibc and musl missing shared library names cleanly', () {
      const glibcStderr =
          '/opt/games/oa/openarena.x86_64: error while loading shared libraries: libSDL2_image-2.0.so.0: cannot open shared object file: No such file or directory\n';
      expect(parseMissingSharedLibsFromStderr(glibcStderr), <String>['libSDL2_image-2.0.so.0']);

      const multiStderr = '''
./et.x86: error while loading shared libraries: libgtk-x11-2.0.so.0: cannot open shared object file: No such file or directory
./et.x86: error while loading shared libraries: libSDL2_image-2.0.so.0: cannot open shared object file: No such file or directory
./et.x86: error while loading shared libraries: libgtk-x11-2.0.so.0: cannot open shared object file: No such file or directory
''';
      expect(
        parseMissingSharedLibsFromStderr(multiStderr),
        <String>['libgtk-x11-2.0.so.0', 'libSDL2_image-2.0.so.0'],
      );

      const muslStderr = 'Error loading shared library libopenal.so.1: No such file or directory (needed by /opt/game/bin)\n';
      expect(parseMissingSharedLibsFromStderr(muslStderr), <String>['libopenal.so.1']);

      expect(parseMissingSharedLibsFromStderr('ALSA lib pcm.c:2664 warning\n'), isEmpty);
    });
  });

  group('User-facing error message formatting', () {
    test('formats single and multiple missing libs with and without Proton/Windows hint', () {
      expect(
        formatMissingSharedLibsError(const <String>['libSDL2_image-2.0.so.0']),
        'Cannot start game: missing shared library libSDL2_image-2.0.so.0. Install the system package that provides this library.',
      );
      expect(
        formatMissingSharedLibsError(
          const <String>['libSDL2_image-2.0.so.0', 'libgtk-x11-2.0.so.0'],
          protonAvailable: true,
        ),
        'Cannot start game: missing shared libraries libSDL2_image-2.0.so.0, libgtk-x11-2.0.so.0. Install the system packages that provide these libraries, or use Proton with the Windows build.',
      );
      expect(
        formatMissingSharedLibsError(
          const <String>['libSDL2_image-2.0.so.0'],
          hasWindowsBuild: true,
        ),
        'Cannot start game: missing shared library libSDL2_image-2.0.so.0. Install the system package that provides this library, or use Proton with the Windows build.',
      );
      expect(
        formatMissingSharedLibsError(const <String>['a.so', 'b.so', 'c.so', 'd.so', 'e.so', 'f.so', 'g.so']),
        contains('a.so, b.so, c.so, d.so, e.so (and 2 more)'),
      );
      expect(formatMissingSharedLibsError(const <String>[]), '');
    });
  });

  group('IoProcessLauncher Linux pre-launch shared library integration', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('rehlsw_linux_libs_');
    });

    tearDown(() {
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
    });

    test('blocks native ELF launch with missing libs and reports Proton hint when Proton is present', () async {
      final bin = File('${tmp.path}${Platform.pathSeparator}game.x86_64')..writeAsBytesSync(_elfHeader);
      var started = false;
      var lddCalls = 0;

      final protonRunner = LinuxRunner(
        fs: _FakeLinuxFs(
          dirs: <String>{'/runners', '/runners/GE-Proton10-1'},
          files: <String>{'/runners/GE-Proton10-1/proton'},
        ),
        runnersDir: '/runners',
        environment: const <String, String>{},
      );
      final launcher = IoProcessLauncher(
        isLinux: true,
        linuxRunner: protonRunner,
        sharedLibCheck: LinuxSharedLibCheck(
          runLdd: (path, {workingDirectory, environment, includeParentEnvironment = true, timeout = defaultLddTimeout}) async {
            lddCalls++;
            return const LddOutput(
              exitCode: 0,
              stdout: '\tlinux-vdso.so.1 (0x0)\n\tlibSDL2_image-2.0.so.0 => not found\n',
            );
          },
        ),
        startProcess: (exe, args, {workingDirectory, environment, includeParentEnvironment = true, runInShell = false, mode = ProcessStartMode.normal}) async {
          started = true;
          return _FakeProcess(42);
        },
      );

      // Test both Launch (runPlan) and direct launcher.start (used by JoinFlow Connect).
      final entry = LibraryEntry(id: '00000000-0000-4000-8000-000000000201')
        ..title = 'Quake 3 Arena'
        ..gameKey = 'quake3'
        ..exePath = bin.path;
      final appLib = library(entries: <LibraryEntry>[entry]);
      final plan = launchPlanOf(appLib, entry, windows: false);
      final err = await runPlan(launcher, plan, windows: false);

      expect(lddCalls, 1);
      expect(started, isFalse);
      expect(err, isNotNull);
      expect(err, contains('libSDL2_image-2.0.so.0'));
      expect(err, contains('Proton'));
    });

    test('skips ldd for shell scripts and AppImages and launches normally', () async {
      final script = File('${tmp.path}${Platform.pathSeparator}launch.sh')..writeAsBytesSync(_shebangHeader);
      final appImage = File('${tmp.path}${Platform.pathSeparator}client.AppImage')..writeAsBytesSync(_appImageType2Header);
      var lddCalls = 0;
      final launched = <String>[];

      final launcher = IoProcessLauncher(
        isLinux: true,
        sharedLibCheck: LinuxSharedLibCheck(
          runLdd: (path, {workingDirectory, environment, includeParentEnvironment = true, timeout = defaultLddTimeout}) async {
            lddCalls++;
            return const LddOutput(exitCode: 0, stdout: '\tlibfake.so.0 => not found\n');
          },
        ),
        startProcess: (exe, args, {workingDirectory, environment, includeParentEnvironment = true, runInShell = false, mode = ProcessStartMode.normal}) async {
          launched.add(exe);
          return _FakeProcess(100 + launched.length);
        },
      );

      expect(await launcher.start(LaunchSpec(script.path, const <String>[], tmp.path)), isNull);
      expect(await launcher.start(LaunchSpec(appImage.path, const <String>[], tmp.path)), isNull);
      expect(lddCalls, 0);
      expect(launched, <String>[script.path, appImage.path]);
    });

    test('proceeds to launch native ELF when all libraries resolve or when ldd is unavailable', () async {
      final bin = File('${tmp.path}${Platform.pathSeparator}ioquake3')..writeAsBytesSync(_elfHeader);
      var started = 0;

      final okLauncher = IoProcessLauncher(
        isLinux: true,
        sharedLibCheck: LinuxSharedLibCheck(
          runLdd: (path, {workingDirectory, environment, includeParentEnvironment = true, timeout = defaultLddTimeout}) async =>
              const LddOutput(exitCode: 0, stdout: '\tlibc.so.6 => /lib/libc.so.6 (0x0)\n'),
        ),
        startProcess: (exe, args, {workingDirectory, environment, includeParentEnvironment = true, runInShell = false, mode = ProcessStartMode.normal}) async {
          started++;
          return _FakeProcess(200);
        },
      );
      expect(await okLauncher.start(LaunchSpec(bin.path, const <String>[], tmp.path)), isNull);

      final noLddLauncher = IoProcessLauncher(
        isLinux: true,
        sharedLibCheck: LinuxSharedLibCheck(
          runLdd: (path, {workingDirectory, environment, includeParentEnvironment = true, timeout = defaultLddTimeout}) async => null,
        ),
        startProcess: (exe, args, {workingDirectory, environment, includeParentEnvironment = true, runInShell = false, mode = ProcessStartMode.normal}) async {
          started++;
          return _FakeProcess(201);
        },
      );
      expect(await noLddLauncher.start(LaunchSpec(bin.path, const <String>[], tmp.path)), isNull);
      expect(started, 2);
    });

    test('default Linux shared-lib check routes ldd through IoProcessLauncher startProcess with LC_ALL=C', () async {
      final bin = File('${tmp.path}${Platform.pathSeparator}engine.x86_64')..writeAsBytesSync(_elfHeader);
      final calls = <(String, List<String>, Map<String, String>?)>[];

      final launcher = IoProcessLauncher(
        isLinux: true,
        startProcess: (exe, args, {workingDirectory, environment, includeParentEnvironment = true, runInShell = false, mode = ProcessStartMode.normal}) async {
          calls.add((exe, args, environment));
          if (exe == 'ldd') {
            return _FakeLddProcess(
              exitCodeValue: 0,
              stdoutText: '\tlibSDL2_mixer-2.0.so.0 => not found\n',
            );
          }
          return _FakeProcess(300);
        },
      );

      final err = await launcher.start(LaunchSpec(bin.path, const <String>[], tmp.path));
      expect(calls, hasLength(1));
      expect(calls.single.$1, 'ldd');
      expect(calls.single.$2, <String>[bin.path]);
      expect(calls.single.$3?['LC_ALL'], 'C');
      expect(err, contains('libSDL2_mixer-2.0.so.0'));
    });
  });
}
