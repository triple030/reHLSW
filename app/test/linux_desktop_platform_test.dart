import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/ui/window/native_window.dart';

void main() {
  group('LinuxDesktopPlatform df -Pk parser and freeBytes', () {
    test('parses standard POSIX df -Pk output', () {
      const out = 'Filesystem     1024-blocks      Used Available Capacity Mounted on\n'
          '/dev/nvme0n1p2   490000000 120000000 345000000      26% /\n';
      expect(LinuxDesktopPlatform.parseDfPkOutput(out), 345000000 * 1024);
    });

    test('parses df -Pk output with spaces in filesystem and mount point', () {
      const out = 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
          '//nas/game share 500000 100000 400000 20% /mnt/My Games/Half-Life\n';
      expect(LinuxDesktopPlatform.parseDfPkOutput(out), 400000 * 1024);
    });

    test('handles dash capacity, zero blocks, and negative available blocks', () {
      const zeroOut = 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
          'none 0 0 0 - /proc\n';
      expect(LinuxDesktopPlatform.parseDfPkOutput(zeroOut), 0);

      const negOut = 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
          '/dev/sda1 1000 1050 -50 105% /var\n';
      expect(LinuxDesktopPlatform.parseDfPkOutput(negOut), 0);
    });

    test('returns null on empty, header-only, malformed, or overflowing output', () {
      expect(LinuxDesktopPlatform.parseDfPkOutput(''), isNull);
      expect(
        LinuxDesktopPlatform.parseDfPkOutput('Filesystem 1024-blocks Used Available Capacity Mounted on\n'),
        isNull,
      );
      expect(
        LinuxDesktopPlatform.parseDfPkOutput('Filesystem 1024-blocks\ngarbage line\n'),
        isNull,
      );
      const overflowOut = 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
          '/dev/sda1 99999999999999999 0 99999999999999999 0% /\n';
      expect(LinuxDesktopPlatform.parseDfPkOutput(overflowOut), isNull);
    });

    test('existingDirFor walks up nonexistent child paths to nearest existing directory', () {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_df_walk_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final nested = '${tmp.path}/missing_a/missing_b/game.exe';
      expect(LinuxDesktopPlatform.existingDirFor(nested), tmp.path);
      expect(LinuxDesktopPlatform.existingDirFor(tmp.path), tmp.path);
      expect(LinuxDesktopPlatform.existingDirFor(''), isNull);
    });

    test('freeBytesOf invokes df -Pk on nearest existing dir and handles errors', () {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_df_run_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      String? calledExe;
      List<String>? calledArgs;
      final bytes = LinuxDesktopPlatform.freeBytesOf(
        '${tmp.path}/nonexistent/sub/file.bin',
        runSync: (exe, args) {
          calledExe = exe;
          calledArgs = args;
          return ProcessResult(
            1,
            0,
            'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
                '/dev/sda1 2000 500 1500 25% /\n',
            '',
          );
        },
      );
      expect(calledExe, 'df');
      expect(calledArgs, <String>['-Pk', '--', tmp.path]);
      expect(bytes, 1500 * 1024);

      expect(
        LinuxDesktopPlatform.freeBytesOf(
          tmp.path,
          runSync: (_, _) => ProcessResult(1, 1, '', 'df: error'),
        ),
        isNull,
      );
      expect(
        LinuxDesktopPlatform.freeBytesOf(
          tmp.path,
          runSync: (_, _) => throw const ProcessException('df', <String>[]),
        ),
        isNull,
      );
    });
  });

  group('LinuxDesktopPlatform file/folder dialog detection and kdialog fallback', () {
    test('detectDialogTool prefers zenity over kdialog and falls back when zenity is missing', () {
      final env = <String, String>{'PATH': '/custom/bin:/usr/bin'};
      expect(
        LinuxDesktopPlatform.detectDialogTool(
          environment: env,
          isExecutable: (p) => p == '/usr/bin/zenity' || p == '/usr/bin/kdialog',
        ),
        LinuxDialogTool.zenity,
      );
      expect(
        LinuxDesktopPlatform.detectDialogTool(
          environment: env,
          isExecutable: (p) => p == '/usr/bin/kdialog',
        ),
        LinuxDialogTool.kdialog,
      );
      expect(
        LinuxDesktopPlatform.detectDialogTool(
          environment: env,
          isExecutable: (_) => false,
        ),
        isNull,
      );
    });

    test('builds proper kdialog arguments for open, save, image, and folder dialogs', () {
      expect(
        LinuxDesktopPlatform.kdialogOpenArgs('Choose game'),
        <String>['--title', 'Choose game', '--getopenfilename'],
      );
      expect(
        LinuxDesktopPlatform.kdialogOpenArgs('Import', folder: '/tmp/lists'),
        <String>['--title', 'Import', '--getopenfilename', '/tmp/lists'],
      );
      expect(
        LinuxDesktopPlatform.kdialogOpenArgs('Import', folder: '-weird'),
        <String>['--title', 'Import', '--getopenfilename', './-weird'],
      );
      expect(
        LinuxDesktopPlatform.kdialogOpenArgs(
          'Choose icon',
          filter: 'Images (*.png *.jpg *.jpeg *.bmp *.ico *.webp)',
        ),
        <String>[
          '--title',
          'Choose icon',
          '--getopenfilename',
          '.',
          'Images (*.png *.jpg *.jpeg *.bmp *.ico *.webp)',
        ],
      );
      expect(
        LinuxDesktopPlatform.kdialogSaveArgs('Export', folder: '/tmp/out/', defaultName: 'history.txt'),
        <String>['--title', 'Export', '--getsavefilename', '/tmp/out/history.txt'],
      );
      expect(
        LinuxDesktopPlatform.kdialogSaveArgs('Export', folder: '/tmp/out', defaultName: 'history.txt'),
        <String>['--title', 'Export', '--getsavefilename', '/tmp/out/history.txt'],
      );
      expect(
        LinuxDesktopPlatform.kdialogFolderArgs('Pick folder'),
        <String>['--title', 'Pick folder', '--getexistingdirectory'],
      );
    });

    test('converts Win32 null-delimited and plain filters for zenity and kdialog', () {
      const winFilter =
          'Server lists (*.txt;*.csv;*.json)\u0000*.txt;*.csv;*.json\u0000All files\u0000*.*\u0000\u0000';
      expect(
        LinuxDesktopPlatform.zenityOpenArgs('Import a list', folder: '/tmp/lists', fileFilter: winFilter),
        <String>[
          '--file-selection',
          '--title=Import a list',
          '--filename=/tmp/lists/',
          '--file-filter=Server lists | *.txt *.csv *.json',
          '--file-filter=All files | *',
        ],
      );
      expect(
        LinuxDesktopPlatform.kdialogOpenArgs('Import a list', filter: winFilter),
        <String>[
          '--title',
          'Import a list',
          '--getopenfilename',
          '.',
          'Server lists (*.txt *.csv *.json)\nAll files (*)',
        ],
      );
      expect(
        LinuxDesktopPlatform.kdialogOpenArgs('Import a list', folder: '/tmp/lists', filter: winFilter),
        <String>[
          '--title',
          'Import a list',
          '--getopenfilename',
          '/tmp/lists',
          'Server lists (*.txt *.csv *.json)\nAll files (*)',
        ],
      );
      expect(
        LinuxDesktopPlatform.zenityOpenArgs('Images', fileFilter: 'Images (*.png *.jpg)'),
        <String>['--file-selection', '--title=Images', '--file-filter=Images | *.png *.jpg'],
      );
      expect(
        LinuxDesktopPlatform.kdialogOpenArgs('Images', filter: 'Images | *.png *.jpg'),
        <String>['--title', 'Images', '--getopenfilename', '.', 'Images (*.png *.jpg)'],
      );
    });

    test('builds proper zenity arguments for open, save, and folder dialogs', () {
      expect(
        LinuxDesktopPlatform.zenityOpenArgs('Import', folder: '/tmp/lists/'),
        <String>['--file-selection', '--title=Import', '--filename=/tmp/lists/'],
      );
      expect(
        LinuxDesktopPlatform.zenitySaveArgs('Export', folder: '/tmp/out', defaultName: 'list.txt'),
        <String>[
          '--file-selection',
          '--save',
          '--confirm-overwrite',
          '--title=Export',
          '--filename=/tmp/out/list.txt',
        ],
      );
      expect(
        LinuxDesktopPlatform.zenityFolderArgs('Pick folder'),
        <String>['--file-selection', '--directory', '--title=Pick folder'],
      );
    });

    test('runFileDialog starts the tool by the absolute path it was found at', () async {
      const env = <String, String>{'PATH': 'bin:.:/opt/tools/bin:/usr/bin'};
      Future<List<String>> started(Set<String> there, {bool zenityFails = false}) async {
        final calls = <String>[];
        await LinuxDesktopPlatform.runFileDialog(
          zenityArgs: LinuxDesktopPlatform.zenityOpenArgs('Pick'),
          kdialogArgs: LinuxDesktopPlatform.kdialogOpenArgs('Pick'),
          environment: env,
          isExecutable: there.contains,
          runProcess: (exe, args) async {
            calls.add(exe);
            if (zenityFails && exe.endsWith('zenity')) {
              throw const ProcessException('zenity', <String>[]);
            }
            return ProcessResult(1, 0, '/home/user/hl.exe\n', '');
          },
        );
        return calls;
      }

      expect(await started({'/opt/tools/bin/zenity', '/usr/bin/kdialog'}), <String>['/opt/tools/bin/zenity']);
      expect(await started({'/usr/local/bin/zenity'}), <String>['/usr/local/bin/zenity']);
      expect(await started({'/opt/tools/bin/kdialog'}), <String>['/opt/tools/bin/kdialog']);
      expect(
        await started({'/opt/tools/bin/zenity', '/usr/bin/kdialog'}, zenityFails: true),
        <String>['/opt/tools/bin/zenity', '/usr/bin/kdialog'],
      );
      expect(await started({'bin/zenity', './zenity'}), isEmpty, reason: 'a relative folder of PATH is not looked into');
    });

    test('runFileDialog returns null on zenity cancel without invoking kdialog', () async {
      final calls = <String>[];
      final res = await LinuxDesktopPlatform.runFileDialog(
        isExecutable: (_) => false,
        tool: LinuxDialogTool.zenity,
        zenityArgs: LinuxDesktopPlatform.zenityOpenArgs('Pick'),
        kdialogArgs: LinuxDesktopPlatform.kdialogOpenArgs('Pick'),
        runProcess: (exe, args) async {
          calls.add(exe);
          return ProcessResult(1, 1, '', '');
        },
      );
      expect(res, isNull);
      expect(calls, <String>['zenity']);
    });

    test('runFileDialog falls back to kdialog when zenity fails to spawn', () async {
      final calls = <String>[];
      final res = await LinuxDesktopPlatform.runFileDialog(
        isExecutable: (_) => false,
        tool: LinuxDialogTool.zenity,
        zenityArgs: LinuxDesktopPlatform.zenityOpenArgs('Pick'),
        kdialogArgs: LinuxDesktopPlatform.kdialogOpenArgs('Pick'),
        runProcess: (exe, args) async {
          calls.add(exe);
          if (exe == 'zenity') {
            throw const ProcessException('zenity', <String>[]);
          }
          return ProcessResult(2, 0, '/home/user/hl.exe\n', '');
        },
      );
      expect(res, '/home/user/hl.exe');
      expect(calls, <String>['zenity', 'kdialog']);
    });

    test('runFileDialog handles kdialog selection and cancellation cleanly', () async {
      final picked = await LinuxDesktopPlatform.runFileDialog(
        isExecutable: (_) => false,
        tool: LinuxDialogTool.kdialog,
        zenityArgs: LinuxDesktopPlatform.zenityFolderArgs('Folder'),
        kdialogArgs: LinuxDesktopPlatform.kdialogFolderArgs('Folder'),
        runProcess: (exe, args) async {
          expect(exe, 'kdialog');
          expect(args, <String>['--title', 'Folder', '--getexistingdirectory']);
          return ProcessResult(3, 0, '/home/user/games\n', '');
        },
      );
      expect(picked, '/home/user/games');

      final cancelled = await LinuxDesktopPlatform.runFileDialog(
        tool: LinuxDialogTool.kdialog,
        zenityArgs: LinuxDesktopPlatform.zenityFolderArgs('Folder'),
        kdialogArgs: LinuxDesktopPlatform.kdialogFolderArgs('Folder'),
        runProcess: (_, _) async => ProcessResult(4, 1, '', ''),
      );
      expect(cancelled, isNull);
    });

    test('runFileDialog sanitizes child process environment via linuxChildProcessEnv', () async {
      Map<String, String>? capturedEnv;
      bool? capturedIncludeParent;
      final picked = await LinuxDesktopPlatform.runFileDialog(
        isExecutable: (_) => false,
        tool: LinuxDialogTool.zenity,
        zenityArgs: LinuxDesktopPlatform.zenityOpenArgs('Pick'),
        kdialogArgs: LinuxDesktopPlatform.kdialogOpenArgs('Pick'),
        isLinux: true,
        environment: const <String, String>{
          'HOME': '/home/tester',
          'DISPLAY': ':0',
          'LIBGL_ALWAYS_SOFTWARE': '1',
          'REHLSW_INJECTED_SW_GL': '1',
          'REHLSW_NO_IMPELLER': '1',
        },
        runProcessWithEnv: (exe, args, {environment, includeParentEnvironment = true}) async {
          expect(exe, 'zenity');
          capturedEnv = environment;
          capturedIncludeParent = includeParentEnvironment;
          return ProcessResult(5, 0, '/home/tester/list.txt\n', '');
        },
      );
      expect(picked, '/home/tester/list.txt');
      expect(capturedIncludeParent, isFalse);
      expect(capturedEnv, isNotNull);
      expect(capturedEnv!['HOME'], '/home/tester');
      expect(capturedEnv!.containsKey('LIBGL_ALWAYS_SOFTWARE'), isFalse);
      expect(capturedEnv!.containsKey('REHLSW_INJECTED_SW_GL'), isFalse);
      expect(capturedEnv!.containsKey('REHLSW_NO_IMPELLER'), isFalse);

      bool? normalIncludeParent;
      await LinuxDesktopPlatform.runFileDialog(
        tool: LinuxDialogTool.zenity,
        zenityArgs: LinuxDesktopPlatform.zenityOpenArgs('Pick'),
        kdialogArgs: LinuxDesktopPlatform.kdialogOpenArgs('Pick'),
        isLinux: true,
        environment: const <String, String>{'HOME': '/home/tester'},
        runProcessWithEnv: (exe, args, {environment, includeParentEnvironment = true}) async {
          normalIncludeParent = includeParentEnvironment;
          return ProcessResult(6, 1, '', '');
        },
      );
      expect(normalIncludeParent, isTrue);
    });
  });

  group('LinuxDesktopPlatform xdg-user-dir desktopDir resolution', () {
    test('prefers existing xdg-user-dir DESKTOP directory over HOME/Desktop', () {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_xdg_desk_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final localized = Directory('${tmp.path}/Schreibtisch')..createSync();
      Directory('${tmp.path}/Desktop').createSync();

      final resolved = LinuxDesktopPlatform.resolveDesktopDir(
        home: tmp.path,
        dirOf: Directory.new,
        queryXdgDesktop: () => localized.path,
      );
      expect(resolved, localized.path);
    });

    test('falls back to HOME/Desktop when xdg-user-dir fails, returns HOME, or points to missing dir', () {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_xdg_fallback_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final desk = Directory('${tmp.path}/Desktop')..createSync();

      expect(
        LinuxDesktopPlatform.resolveDesktopDir(
          home: tmp.path,
          dirOf: Directory.new,
          queryXdgDesktop: () => null,
        ),
        desk.path,
      );
      expect(
        LinuxDesktopPlatform.resolveDesktopDir(
          home: tmp.path,
          dirOf: Directory.new,
          queryXdgDesktop: () => tmp.path,
        ),
        desk.path,
      );
      expect(
        LinuxDesktopPlatform.resolveDesktopDir(
          home: tmp.path,
          dirOf: Directory.new,
          queryXdgDesktop: () => '${tmp.path}/MissingDesktop',
        ),
        desk.path,
      );
    });
  });

  group('LinuxDesktopPlatform deep link XDG registration', () {
    test('builds valid desktop entry and normalizes scheme case', () {
      final entry = LinuxDesktopPlatform.buildDeepLinkDesktopEntry('ReHLSW', '/opt/rehlsw/rehlsw');
      expect(
        entry,
        '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=reHLSW\n'
        'Exec="/opt/rehlsw/rehlsw" %u\n'
        'NoDisplay=true\n'
        'Terminal=false\n'
        'MimeType=x-scheme-handler/rehlsw;\n',
      );

      final withSpaces = LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', '/home/user/My Games/rehlsw');
      expect(withSpaces, contains('Exec="/home/user/My Games/rehlsw" %u'));
    });

    test('rejects invalid schemes and injection payloads in scheme or exePath', () {
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('', '/opt/rehlsw'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('1bad', '/opt/rehlsw'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('-bad', '/opt/rehlsw'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw;evil', '/opt/rehlsw'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw\nExec=evil', '/opt/rehlsw'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw/foo', '/opt/rehlsw'), isNull);

      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', 'relative/rehlsw'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', '/opt/rehlsw" && id'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', r'/opt/$(id)/rehlsw'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', '/opt/`id`/rehlsw'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', '/opt/rehlsw;id'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', '/opt/rehlsw\nName=Evil'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', '/opt/rehlsw%u'), isNull);
      expect(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', r'/opt/rehlsw\evil'), isNull);
    });

    test('writes desktop entry, calls xdg-mime default, and unregisters cleanly', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_xdg_reg_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final env = <String, String>{'HOME': tmp.path};

      String? calledExe;
      List<String>? calledArgs;
      final ok = await LinuxDesktopPlatform.registerLinuxDeepLink(
        'rehlsw',
        '/opt/rehlsw/rehlsw',
        environment: env,
        runProcess: (exe, args) async {
          calledExe = exe;
          calledArgs = args;
          return ProcessResult(10, 0, '', '');
        },
      );
      expect(ok, isTrue);
      expect(calledExe, 'xdg-mime');
      expect(
        calledArgs,
        <String>['default', 'rehlsw-url-handler.desktop', 'x-scheme-handler/rehlsw'],
      );

      final desktopFile = File('${tmp.path}/.local/share/applications/rehlsw-url-handler.desktop');
      expect(desktopFile.existsSync(), isTrue);
      expect(desktopFile.readAsStringSync(), contains('MimeType=x-scheme-handler/rehlsw;'));

      // Unregister ignores a different executable path.
      expect(
        await LinuxDesktopPlatform.unregisterLinuxDeepLink('/other/rehlsw', environment: env),
        isFalse,
      );
      expect(desktopFile.existsSync(), isTrue);

      // Unregister removes the file when the executable path matches.
      expect(
        await LinuxDesktopPlatform.unregisterLinuxDeepLink('/opt/rehlsw/rehlsw', environment: env),
        isTrue,
      );
      expect(desktopFile.existsSync(), isFalse);
    });

    test('registerLinuxDeepLink is non-fatal when xdg-mime is missing or fails', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_xdg_fail_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final env = <String, String>{'XDG_DATA_HOME': tmp.path};

      final failed = await LinuxDesktopPlatform.registerLinuxDeepLink(
        'rehlsw',
        '/opt/rehlsw/rehlsw',
        environment: env,
        runProcess: (_, _) async => throw const ProcessException('xdg-mime', <String>[]),
      );
      expect(failed, isFalse);
      expect(File('${tmp.path}/applications/rehlsw-url-handler.desktop').existsSync(), isFalse);
    });

    test('registerLinuxDeepLink writes atomically without temp leftovers and refuses symlink targets', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_xdg_atomic_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final env = <String, String>{'XDG_DATA_HOME': tmp.path};
      final appsDir = Directory('${tmp.path}/applications')..createSync(recursive: true);
      final desktopPath = '${appsDir.path}/rehlsw-url-handler.desktop';

      // Initial write and atomic update leave only the target .desktop file (no leftover .tmp files).
      expect(
        await LinuxDesktopPlatform.registerLinuxDeepLink(
          'rehlsw',
          '/opt/rehlsw-v1/rehlsw',
          environment: env,
          runProcess: (_, _) async => ProcessResult(11, 0, '', ''),
        ),
        isTrue,
      );
      expect(
        await LinuxDesktopPlatform.registerLinuxDeepLink(
          'rehlsw',
          '/opt/rehlsw-v2/rehlsw',
          environment: env,
          runProcess: (_, _) async => ProcessResult(12, 0, '', ''),
        ),
        isTrue,
      );
      expect(File(desktopPath).readAsStringSync(), contains('Exec="/opt/rehlsw-v2/rehlsw" %u'));
      expect(
        appsDir.listSync().map((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last).toList(),
        <String>['rehlsw-url-handler.desktop'],
      );

      // Refuses symlink targets without overwriting or calling xdg-mime.
      var xdgCalled = false;
      final refused = await LinuxDesktopPlatform.registerLinuxDeepLink(
        'rehlsw',
        '/opt/rehlsw-v3/rehlsw',
        environment: env,
        entityTypeOf: (p) => p == desktopPath ? FileSystemEntityType.link : FileSystemEntity.typeSync(p, followLinks: false),
        runProcess: (_, _) async {
          xdgCalled = true;
          return ProcessResult(13, 0, '', '');
        },
      );
      expect(refused, isFalse);
      expect(xdgCalled, isFalse);
      expect(File(desktopPath).readAsStringSync(), contains('Exec="/opt/rehlsw-v2/rehlsw" %u'));

      // Unregister also refuses symlink targets.
      expect(
        await LinuxDesktopPlatform.unregisterLinuxDeepLink(
          '/opt/rehlsw-v2/rehlsw',
          environment: env,
          entityTypeOf: (p) => p == desktopPath ? FileSystemEntityType.link : FileSystemEntity.typeSync(p, followLinks: false),
        ),
        isFalse,
      );
      expect(File(desktopPath).existsSync(), isTrue);
    });

    test('gates registerDeepLink and unregisterDeepLink on explicit opt-in, Flatpak, and .packaged marker', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_xdg_guard_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final env = <String, String>{'XDG_DATA_HOME': tmp.path};
      final desktopPath = '${tmp.path}/applications/rehlsw-url-handler.desktop';

      // Non-explicit (startup) call does nothing.
      expect(
        await LinuxDesktopPlatform.registerLinuxDeepLink(
          'rehlsw',
          '/opt/rehlsw/rehlsw',
          userAction: false,
          environment: env,
        ),
        isFalse,
      );
      expect(File(desktopPath).existsSync(), isFalse);

      // Flatpak environment skips writing.
      expect(
        await LinuxDesktopPlatform.registerLinuxDeepLink(
          'rehlsw',
          '/app/bin/rehlsw',
          environment: <String, String>{...env, 'FLATPAK_ID': 'io.github.rehlsw'},
        ),
        isFalse,
      );
      expect(File(desktopPath).existsSync(), isFalse);

      // .packaged marker beside executable skips writing and deleting.
      expect(
        await LinuxDesktopPlatform.registerLinuxDeepLink(
          'rehlsw',
          '/usr/lib/rehlsw/rehlsw',
          environment: env,
          fileExists: (p) => p == '/usr/lib/rehlsw/.packaged',
        ),
        isFalse,
      );
      expect(File(desktopPath).existsSync(), isFalse);

      // Even if a desktop file already existed, packaged/Flatpak/non-explicit unregister skips deleting it.
      File(desktopPath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', '/usr/lib/rehlsw/rehlsw')!);
      expect(
        await LinuxDesktopPlatform.unregisterLinuxDeepLink(
          '/usr/lib/rehlsw/rehlsw',
          userAction: false,
          environment: env,
        ),
        isFalse,
      );
      expect(
        await LinuxDesktopPlatform.unregisterLinuxDeepLink(
          '/usr/lib/rehlsw/rehlsw',
          environment: <String, String>{...env, 'FLATPAK_ID': 'io.github.rehlsw'},
        ),
        isFalse,
      );
      expect(
        await LinuxDesktopPlatform.unregisterLinuxDeepLink(
          '/usr/lib/rehlsw/rehlsw',
          environment: env,
          fileExists: (p) => p == '/usr/lib/rehlsw/.packaged',
        ),
        isFalse,
      );
      expect(File(desktopPath).existsSync(), isTrue);
    });
  });

  group('Native GTK3 portal file dialog bridge and fallback', () {
    test('extensionsFromFilter extracts lowercase extensions from Win32 and Linux filters', () {
      const winFilter = 'Server lists (*.txt;*.csv;*.json)\u0000*.txt;*.csv;*.json\u0000All files\u0000*.*\u0000\u0000';
      expect(LinuxDesktopPlatform.extensionsFromFilter(winFilter), <String>['txt', 'csv', 'json']);
      expect(
        LinuxDesktopPlatform.extensionsFromFilter('Images | *.PNG *.jpg *.webp'),
        <String>['png', 'jpg', 'webp'],
      );
      expect(LinuxDesktopPlatform.extensionsFromFilter(null), isEmpty);
    });

    test('pickWithNativeFallback returns native selection, honors native cancel, and falls back only when unsupported', () async {
      var fallbackCalls = 0;
      final selected = await LinuxDesktopPlatform.pickWithNativeFallback(
        mode: 'open',
        title: 'Choose',
        zenityArgs: const <String>[],
        kdialogArgs: const <String>[],
        nativeDialog: ({required mode, required title, initialDir, defaultName, extensions = const []}) async =>
            '/home/user/picked.exe',
        fallbackDialog: () async {
          fallbackCalls++;
          return '/fallback';
        },
      );
      expect(selected, '/home/user/picked.exe');
      expect(fallbackCalls, 0);

      // User cancel on native dialog must NOT trigger fallback dialog.
      final cancelled = await LinuxDesktopPlatform.pickWithNativeFallback(
        mode: 'open',
        title: 'Choose',
        zenityArgs: const <String>[],
        kdialogArgs: const <String>[],
        nativeDialog: ({required mode, required title, initialDir, defaultName, extensions = const []}) async => null,
        fallbackDialog: () async {
          fallbackCalls++;
          return '/fallback';
        },
      );
      expect(cancelled, isNull);
      expect(fallbackCalls, 0);

      // Unsupported native dialog falls back to zenity/kdialog.
      final fellBack = await LinuxDesktopPlatform.pickWithNativeFallback(
        mode: 'folder',
        title: 'Folder',
        zenityArgs: const <String>[],
        kdialogArgs: const <String>[],
        nativeDialog: ({required mode, required title, initialDir, defaultName, extensions = const []}) async =>
            throw const NativeFileDialogUnsupported('missing'),
        fallbackDialog: () async {
          fallbackCalls++;
          return '/home/user/games';
        },
      );
      expect(fellBack, '/home/user/games');
      expect(fallbackCalls, 1);

      // Unwired DesktopPlatform.nativeFileDialog falls back without throwing.
      final prevNative = DesktopPlatform.nativeFileDialog;
      addTearDown(() => DesktopPlatform.nativeFileDialog = prevNative);
      DesktopPlatform.nativeFileDialog = null;
      final unwired = await LinuxDesktopPlatform.pickWithNativeFallback(
        mode: 'open',
        title: 'Unwired',
        zenityArgs: const <String>[],
        kdialogArgs: const <String>[],
        fallbackDialog: () async {
          fallbackCalls++;
          return '/home/user/unwired';
        },
      );
      expect(unwired, '/home/user/unwired');
      expect(fallbackCalls, 2);
    });

    test('NativeWindow.fileDialog invokes rehlsw/window channel and throws NativeFileDialogUnsupported on plugin errors', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('rehlsw/window');
      MethodCall? seen;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        seen = call;
        if (call.method == 'fileDialog') {
          final args = call.arguments as Map<Object?, Object?>;
          if (args['title'] == 'Cancel') return null;
          if (args['title'] == 'Unsupported') throw PlatformException(code: 'UNSUPPORTED');
          return '/home/user/map.txt';
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      });

      final path = await NativeWindow.instance.fileDialog(
        mode: 'open',
        title: 'Open file',
        initialDir: '/home/user',
        extensions: const <String>['txt', 'csv'],
      );
      expect(path, '/home/user/map.txt');
      expect(seen?.method, 'fileDialog');
      expect(seen?.arguments, <String, Object>{
        'mode': 'open',
        'title': 'Open file',
        'initialDir': '/home/user',
        'extensions': <String>['txt', 'csv'],
      });

      expect(await NativeWindow.instance.fileDialog(mode: 'open', title: 'Cancel'), isNull);
      await expectLater(
        NativeWindow.instance.fileDialog(mode: 'open', title: 'Unsupported'),
        throwsA(isA<NativeFileDialogUnsupported>()),
      );
    });

    test('isLinuxDeepLinkRegistered detects actual .desktop state without modifying files', () {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_xdg_read_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final env = <String, String>{'XDG_DATA_HOME': tmp.path};
      final desktopPath = '${tmp.path}/applications/rehlsw-url-handler.desktop';

      expect(LinuxDesktopPlatform.isLinuxDeepLinkRegistered('/opt/rehlsw/rehlsw', environment: env), isFalse);

      File(desktopPath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(LinuxDesktopPlatform.buildDeepLinkDesktopEntry('rehlsw', '/opt/rehlsw/rehlsw')!);
      expect(LinuxDesktopPlatform.isLinuxDeepLinkRegistered('/opt/rehlsw/rehlsw', environment: env), isTrue);
      expect(LinuxDesktopPlatform.isLinuxDeepLinkRegistered('/opt/other/rehlsw', environment: env), isFalse);

      // Flatpak and .packaged installs report externally managed registration.
      expect(
        LinuxDesktopPlatform.isLinuxDeepLinkRegistered(
          '/app/bin/rehlsw',
          environment: <String, String>{...env, 'FLATPAK_ID': 'io.github.rehlsw'},
        ),
        isTrue,
      );
      expect(
        LinuxDesktopPlatform.isLinuxDeepLinkRegistered(
          '/usr/lib/rehlsw/rehlsw',
          environment: env,
          fileExists: (p) => p == '/usr/lib/rehlsw/.packaged',
        ),
        isTrue,
      );
    });

    test('registerLinuxDeepLink rolls back .desktop file when xdg-mime fails', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_xdg_rollback_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final env = <String, String>{'XDG_DATA_HOME': tmp.path};
      final desktopPath = '${tmp.path}/applications/rehlsw-url-handler.desktop';

      final ok = await LinuxDesktopPlatform.registerLinuxDeepLink(
        'rehlsw',
        '/opt/rehlsw/rehlsw',
        userAction: true,
        environment: env,
        runProcess: (_, _) async => ProcessResult(1, 1, '', 'xdg-mime failed'),
      );
      expect(ok, isFalse);
      expect(File(desktopPath).existsSync(), isFalse);
      expect(LinuxDesktopPlatform.isLinuxDeepLinkRegistered('/opt/rehlsw/rehlsw', environment: env), isFalse);
    });
  });
}
