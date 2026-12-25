import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/game_data_copy.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw_core/io.dart' show IoLibFs, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'games_dialogs_test.dart' show library;
import 'install_old_look_test.dart' show host;
import 'install_test.dart' show FakeDl, makeZip, sha;
import 'support.dart' show catalog;

/// Files in memory of which one cannot be opened for reading (a locked or damaged file of the game folder).
class _NoReadFs extends MemLibFs {
  _NoReadFs(this.denied);

  /// The end of the path that fails.
  final String denied;

  @override
  LibFsReader? openRead(String path) => path.replaceAll(r'\', '/').endsWith(denied) ? null : super.openRead(path);
}

/// A folder link [at] to [target]: a symbolic link, or a junction where Windows allows no symbolic links. False when
/// neither can be made.
bool _link(String at, String target) {
  try {
    Link(at).createSync(target);
    return true;
  } on FileSystemException {
    if (!Platform.isWindows) {
      return false;
    }
  }
  return Process.runSync('cmd', ['/c', 'mklink', '/J', at, target]).exitCode == 0;
}

void main() {
  group('game-data copy during runInstall', () {
    test('CS 1.6 Xash3D copies valve/ + cstrike/ assets, preserves Xash3D 64-bit DLLs & extras.pk3, skips 32-bit Valve DLLs', () async {
      final xashZip = makeZip([
        ('xash3d.exe', const <int>[0x4D, 0x5A, 0x90, 0x00], false),
      ]);
      final csZip = makeZip([
        ('cstrike/cl_dlls/client_amd64.dll', const <int>[0x4D, 0x5A, 1, 1], false),
        ('cstrike/cl_dlls/menu_amd64.dll', const <int>[0x4D, 0x5A, 2, 2], false),
        ('cstrike/dlls/mp_amd64.dll', const <int>[0x4D, 0x5A, 3, 3], false),
        ('cstrike/dlls/yapb_amd64.dll', const <int>[0x4D, 0x5A, 4, 4], false),
        ('cstrike/extras.pk3', utf8.encode('NEW-XASH-EXTRAS'), false),
      ]);
      final ymlText = '''
game: counterstrike16
title: Counter-Strike 1.6
open-folder: yes
game-data:
  label: Counter-Strike 1.6 / Half-Life
  games: [counterstrike16, halflife_steam, halflife_won]
  require-all: [valve/halflife.wad, cstrike/liblist.gam]
  copy: [valve/, cstrike/]
  skip: [cstrike/cl_dlls/*, cstrike/dlls/*, valve/cl_dlls/*, valve/dlls/*, cstrike/extras.pk3]
clients:
  - name: CS16Client (Xash3D)
    game: counterstrike16
    exe: xash3d.exe
    options: -game cstrike -nointro -console
    items:
      - name: Xash3D FWGS (64-bit)
        url: https://github.com/FWGS/xash3d-fwgs/releases/download/v1.0/xash3d-fwgs-win32-amd64.zip
        sha256: ${sha(xashZip)}
        required: yes
      - name: CS16Client
        url: https://github.com/FWGS/cs16-client/releases/download/v1.0/CS16Client-Windows-x64.zip
        sha256: ${sha(csZip)}
        libs: yes
        only:
          - cstrike/cl_dlls/client_amd64.dll
          - cstrike/cl_dlls/menu_amd64.dll
          - cstrike/dlls/mp_amd64.dll
          - cstrike/dlls/yapb_amd64.dll
          - cstrike/extras.pk3
        default: yes
        group: Components
''';
      final clients = parseManifests(ymlText, 'counterstrike16.yml', 'windows');
      final plan = InstallPlan(catalog.byKey('counterstrike16')!, clients)
        ..copyGameData = true
        ..gameDataSource = '/mock/steam/Half-Life/cstrike';

      final dl = FakeDl()
        ..file('https://dl.example.test/xash3d-fwgs-win32-amd64.zip', xashZip)
        ..file('https://dl.example.test/CS16Client-Windows-x64.zip', csZip);

      final fs = MemLibFs()
        ..put('/mock/steam/Half-Life/hl.exe', const <int>[0x4D, 0x5A])
        ..put('/mock/steam/Half-Life/valve/halflife.wad', utf8.encode('VALVE-WAD'))
        ..put('/mock/steam/Half-Life/valve/cl_dlls/client.dll', const <int>[0x4D, 0x5A, 9, 9])
        ..put('/mock/steam/Half-Life/valve/dlls/hl.dll', const <int>[0x4D, 0x5A, 9, 9])
        ..put('/mock/steam/Half-Life/cstrike/liblist.gam', utf8.encode('game "Counter-Strike"'))
        ..put('/mock/steam/Half-Life/cstrike/maps/de_dust2.bsp', utf8.encode('DUST2'))
        ..put('/mock/steam/Half-Life/cstrike/cl_dlls/client.dll', const <int>[0x4D, 0x5A, 8, 8])
        ..put('/mock/steam/Half-Life/cstrike/dlls/mp.dll', const <int>[0x4D, 0x5A, 8, 8])
        ..put('/mock/steam/Half-Life/cstrike/extras.pk3', utf8.encode('OLD-SOURCE-EXTRAS'));

      final lib = Library(fs, '/user');
      final env = InstallEnv(
        fs: fs,
        library: lib,
        downloader: Downloader(dl),
        resolve: (spec) async {
          if (spec.contains('xash3d-fwgs')) {
            return ReleaseAsset(
              url: 'https://dl.example.test/xash3d-fwgs-win32-amd64.zip',
              size: xashZip.length,
              sha256: sha(xashZip),
              release: 'v1.0',
              name: 'xash3d-fwgs-win32-amd64.zip',
            );
          }
          return ReleaseAsset(
            url: 'https://dl.example.test/CS16Client-Windows-x64.zip',
            size: csZip.length,
            sha256: sha(csZip),
            release: 'v1.0',
            name: 'CS16Client-Windows-x64.zip',
          );
        },
        downloadDir: '/user/downloads',
        inflate: lanInflate,
        newId: () => '00000000-0000-4000-8000-000000000301',
      );

      final job = JobState();
      final entry = await runInstall(plan, '/mock/games/cs16', env, job);
      expect(job.problem, isNull, reason: job.text);
      expect(entry, isNotNull);
      expect(entry!.launchOptions, isNot(contains('-rodir')));

      // Original assets copied (resolved from direct cstrike subfolder to parent Half-Life).
      expect(utf8.decode(fs.read('/mock/games/cs16/valve/halflife.wad', max: 1024)!), 'VALVE-WAD');
      expect(utf8.decode(fs.read('/mock/games/cs16/cstrike/liblist.gam', max: 1024)!), 'game "Counter-Strike"');
      expect(utf8.decode(fs.read('/mock/games/cs16/cstrike/maps/de_dust2.bsp', max: 1024)!), 'DUST2');

      // Installed Xash3D engine binaries & extras.pk3 preserved intact.
      expect(fs.exists('/mock/games/cs16/xash3d.exe'), isTrue);
      expect(fs.exists('/mock/games/cs16/cstrike/cl_dlls/client_amd64.dll'), isTrue);
      expect(fs.exists('/mock/games/cs16/cstrike/dlls/mp_amd64.dll'), isTrue);
      expect(utf8.decode(fs.read('/mock/games/cs16/cstrike/extras.pk3', max: 1024)!), 'NEW-XASH-EXTRAS');

      // Incompatible 32-bit Valve binaries skipped.
      expect(fs.exists('/mock/games/cs16/hl.exe'), isFalse);
      expect(fs.exists('/mock/games/cs16/valve/cl_dlls/client.dll'), isFalse);
      expect(fs.exists('/mock/games/cs16/valve/dlls/hl.dll'), isFalse);
      expect(fs.exists('/mock/games/cs16/cstrike/cl_dlls/client.dll'), isFalse);
      expect(fs.exists('/mock/games/cs16/cstrike/dlls/mp.dll'), isFalse);
    });

    test('Quake 3 ioquake3 copies standalone baseq3 folder into ioquake3/baseq3 and preserves patch pk3s', () async {
      final q3Manifest = parseManifests(
        File('../data/gamedownloader/quake3.yml').readAsStringSync(),
        'quake3.yml',
        'windows',
      ).firstWhere((c) => c.name == 'ioquake3');
      final fs = MemLibFs()
        ..put('/mock/backup/MyBaseQ3/pak0.pk3', utf8.encode('ORIGINAL-PAK0'))
        ..put('/mock/backup/MyBaseQ3/pak1.pk3', utf8.encode('OLD-PAK1'))
        ..put('/mock/games/q3/ioquake3/baseq3/pak1.pk3', utf8.encode('NEW-PATCH-PAK1'));
      final job = JobState();

      final res = await copyGameDataFiles(
        fs: fs,
        spec: q3Manifest.gameData!,
        sourcePath: '/mock/backup/MyBaseQ3',
        target: '/mock/games/q3',
        job: job,
      );
      expect(res.copiedFiles, 1);
      expect(res.preservedFiles, 1);
      expect(utf8.decode(fs.read('/mock/games/q3/ioquake3/baseq3/pak0.pk3', max: 1024)!), 'ORIGINAL-PAK0');
      expect(utf8.decode(fs.read('/mock/games/q3/ioquake3/baseq3/pak1.pk3', max: 1024)!), 'NEW-PATCH-PAK1');
    });

    test('Doom Odamex copies IWAD from Steam base/ subdir and afterInstall selects -iwad doom2.wad', () async {
      final ymlText = File('../data/gamedownloader/doom.yml').readAsStringSync();
      final clients = parseManifests(ymlText, 'doom.yml', 'windows');
      final plan = InstallPlan(catalog.byKey('doom')!, clients)
        ..copyGameData = true
        ..gameDataSource = '/mock/steam/Doom 2';
      plan.ticked.clear();

      final odamexZip = makeZip([('odamex.exe', const <int>[0x4D, 0x5A, 0x90, 0x00], false)]);
      final dl = FakeDl()..file('https://dl.example.test/odamex.zip', odamexZip);
      final fs = MemLibFs()..put('/mock/steam/Doom 2/base/DOOM2.WAD', utf8.encode('IWAD-DOOM2'));
      final lib = Library(fs, '/user');
      final env = InstallEnv(
        fs: fs,
        library: lib,
        downloader: Downloader(dl),
        resolve: (_) async => ReleaseAsset(
          url: 'https://dl.example.test/odamex.zip',
          size: odamexZip.length,
          sha256: sha(odamexZip),
          release: '12.4.0',
          name: 'odamex.zip',
        ),
        downloadDir: '/user/downloads',
        inflate: lanInflate,
        newId: () => '00000000-0000-4000-8000-000000000302',
      );

      final job = JobState();
      final entry = await runInstall(plan, '/mock/games/odamex', env, job);
      expect(job.problem, isNull, reason: job.text);
      expect(entry, isNotNull);
      expect(fs.exists('/mock/games/odamex/DOOM2.WAD'), isTrue);
      expect(entry!.launchOptions.toLowerCase(), contains('-iwad doom2.wad'));
    });

    test('cancel stops copyGameDataFiles cleanly with no leftover .rehlsw-part files', () async {
      const spec = GameDataSpec(
        label: 'Quake III Arena',
        requireAll: ['baseq3/pak0.pk3'],
        copy: ['baseq3/'],
      );
      final fs = MemLibFs()..put('/mock/src/baseq3/pak0.pk3', List<int>.filled(1024, 7));
      final job = JobState()..cancel();
      await expectLater(
        copyGameDataFiles(fs: fs, spec: spec, sourcePath: '/mock/src', target: '/mock/dst', job: job),
        throwsA(isA<DownloadRefused>()),
      );
      expect(fs.fileData.keys.where((k) => k.contains('.rehlsw-part')), isEmpty);
    });
  });

  group('copyGameDataFiles limits and roll back', () {
    const q3 = GameDataSpec(label: 'Quake III Arena', requireAll: ['baseq3/pak0.pk3'], copy: ['baseq3/']);
    Matcher refused(String message, [DownloadFailureKind kind = DownloadFailureKind.other]) =>
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', message).having((e) => e.kind, 'kind', kind));
    Iterable<String> under(MemLibFs fs, String dir) => fs.fileData.keys.where((k) => k.startsWith('$dir/'));

    test('nothing to copy is refused; a folder whose files are all installed already is not', () async {
      // the marker is there, but every file of the rule is left out
      const skipAll = GameDataSpec(requireAll: ['baseq3/pak0.pk3'], copy: ['baseq3/'], skip: ['baseq3/*']);
      final fs = MemLibFs()..put('/mock/src/baseq3/pak0.pk3', [1, 2, 3]);
      await expectLater(
        copyGameDataFiles(fs: fs, spec: skipAll, sourcePath: '/mock/src', target: '/mock/dst', job: JobState()),
        refused('No game files to copy were found in /mock/src.'),
      );
      expect(fs.dirExists('/mock/dst'), isFalse);

      fs.put('/mock/dst/baseq3/PAK0.PK3', [9]);
      final res = await copyGameDataFiles(fs: fs, spec: q3, sourcePath: '/mock/src', target: '/mock/dst', job: JobState());
      expect(res.copiedFiles, 0);
      expect(res.preservedFiles, 1);
      expect(fs.read('/mock/dst/baseq3/PAK0.PK3', max: 10), [9]);
    });

    test('50000 files are copied, one more is refused before anything is written', () async {
      final fs = MemLibFs()..put('/mock/src/baseq3/pak0.pk3', const <int>[]);
      for (var i = 1; i < 50000; i++) {
        fs.put('/mock/src/baseq3/f$i.dat', const <int>[]);
      }
      final res = await copyGameDataFiles(fs: fs, spec: q3, sourcePath: '/mock/src', target: '/mock/full', job: JobState());
      expect(res.copiedFiles, 50000);
      expect(under(fs, '/mock/full'), hasLength(50000));

      fs.put('/mock/src/baseq3/one-more.dat', const <int>[]);
      await expectLater(
        copyGameDataFiles(fs: fs, spec: q3, sourcePath: '/mock/src', target: '/mock/over', job: JobState()),
        refused('The game folder has more than 50000 files to copy. Nothing was copied.'),
      );
      expect(under(fs, '/mock/over'), isEmpty);
      expect(fs.dirExists('/mock/over'), isFalse);
    });

    test('32 folders below a copied folder are walked, a 33rd is refused', () async {
      String deep(int n) => [for (var i = 1; i <= n; i++) 'd$i'].join('/');
      final fs = MemLibFs()
        ..put('/mock/src/baseq3/pak0.pk3', [1])
        ..put('/mock/src/baseq3/${deep(32)}/low.dat', [2]);
      final res = await copyGameDataFiles(fs: fs, spec: q3, sourcePath: '/mock/src', target: '/mock/ok', job: JobState());
      expect(res.copiedFiles, 2);
      expect(fs.read('/mock/ok/baseq3/${deep(32)}/low.dat', max: 10), [2]);

      fs.put('/mock/src/baseq3/${deep(33)}/lower.dat', [3]);
      await expectLater(
        copyGameDataFiles(fs: fs, spec: q3, sourcePath: '/mock/src', target: '/mock/deep', job: JobState()),
        refused('The game folder is too deep to copy. Nothing was copied.'),
      );
      expect(under(fs, '/mock/deep'), isEmpty);
    });

    test('a read error takes back the copied files and the folders made for them; files of the client stay', () async {
      final fs = _NoReadFs('maps/q3dm2.bsp')
        ..put('/mock/src/baseq3/pak0.pk3', [1, 2, 3])
        ..put('/mock/src/baseq3/maps/q3dm1.bsp', [4])
        ..put('/mock/src/baseq3/maps/q3dm2.bsp', [5])
        ..put('/mock/dst/ioquake3.exe', [0x4D, 0x5A])
        ..put('/mock/dst/baseq3/pak8.pk3', [8]);
      final before = Map<String, List<int>>.of(fs.fileData);
      final job = JobState();
      await expectLater(
        copyGameDataFiles(fs: fs, spec: q3, sourcePath: '/mock/src', target: '/mock/dst', job: job),
        refused('Could not read /mock/src/baseq3/maps/q3dm2.bsp.', DownloadFailureKind.localDisk),
      );
      expect(fs.fileData, before, reason: 'every file as before the copy');
      expect(fs.dirExists('/mock/dst/baseq3'), isTrue);
      expect(fs.dirExists('/mock/dst/baseq3/maps'), isFalse, reason: 'a folder the copy made');
      expect(job.text, contains('Removed the 2 game files copied so far.'));
    });

    test('Cancel between two files takes the first one back, with a target folder the copy made', () async {
      final fs = MemLibFs()
        ..put('/mock/src/baseq3/pak0.pk3', List<int>.filled(2048, 7))
        ..put('/mock/src/baseq3/pak1.pk3', List<int>.filled(2048, 8));
      final job = JobState();
      // Cancel is pressed while the second file is written
      job.addListener(() {
        if (fs.exists('/mock/new/baseq3/pak0.pk3') && !job.cancelled) {
          job.cancel();
        }
      });
      var clock = 0;
      await expectLater(
        copyGameDataFiles(fs: fs, spec: q3, sourcePath: '/mock/src', target: '/mock/new', job: job, clockMs: () => clock += 1000),
        refused('Cancelled.', DownloadFailureKind.cancelled),
      );
      expect(under(fs, '/mock/new'), isEmpty);
      expect(fs.dirExists('/mock/new'), isFalse);
      expect(under(fs, '/mock/src'), hasLength(2), reason: 'the source is never touched');
    });

    test('the chosen folder may be a link, a link inside it is not followed', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw-gamedata-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      // paths in the separator of this system: a link keeps its target as it is written
      String at(String rel) => '${tmp.path}${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}';
      File(at('real/baseq3/pak0.pk3'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      File(at('outside/secret.dat'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([9]);
      if (!_link(at('linked'), at('real')) || !_link(at('real/baseq3/extra'), at('outside'))) {
        markTestSkipped('this system makes no folder links here');
        return;
      }
      const fs = IoLibFs();
      expect(fs.dirExists(at('linked')), isFalse, reason: 'the file system follows no link by itself');
      final res = await copyGameDataFiles(fs: fs, spec: q3, sourcePath: at('linked'), target: at('install'), job: JobState());
      expect(res.copiedFiles, 1);
      expect(res.resolvedRoot, fs.realPath(at('real')));
      expect(File(at('install/baseq3/pak0.pk3')).readAsBytesSync(), [1, 2, 3]);
      expect(Directory(at('install/baseq3/extra')).existsSync(), isFalse);

      // a rule that names a linked folder copies nothing from it
      const extraOnly = GameDataSpec(requireAll: ['baseq3/pak0.pk3'], copy: ['baseq3/extra/']);
      await expectLater(
        copyGameDataFiles(fs: fs, spec: extraOnly, sourcePath: at('real'), target: at('other'), job: JobState()),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', startsWith('No game files to copy were found in '))),
      );
      expect(Directory(at('other')).existsSync(), isFalse);
    });
  });

  group('runInstall keeps the client when the game-data copy stops', () {
    Future<(LibraryEntry?, JobState, Library)> installOdamex(MemLibFs fs, {void Function(JobState job)? watch}) async {
      final clients = parseManifests(File('../data/gamedownloader/doom.yml').readAsStringSync(), 'doom.yml', 'windows');
      final plan = InstallPlan(catalog.byKey('doom')!, clients)
        ..copyGameData = true
        ..gameDataSource = '/mock/steam/Doom 2';
      plan.ticked.clear();
      final odamexZip = makeZip([('odamex.exe', const <int>[0x4D, 0x5A, 0x90, 0x00], false)]);
      final dl = FakeDl()..file('https://dl.example.test/odamex.zip', odamexZip);
      final lib = Library(fs, '/user');
      var clock = 0;
      final env = InstallEnv(
        fs: fs,
        library: lib,
        downloader: Downloader(dl),
        resolve: (_) async => ReleaseAsset(
          url: 'https://dl.example.test/odamex.zip',
          size: odamexZip.length,
          sha256: sha(odamexZip),
          release: '12.4.0',
          name: 'odamex.zip',
        ),
        downloadDir: '/user/downloads',
        inflate: lanInflate,
        newId: () => '00000000-0000-4000-8000-000000000303',
        clockMs: () => clock += 1000,
      );
      final job = JobState();
      watch?.call(job);
      final entry = await runInstall(plan, '/mock/games/odamex', env, job);
      return (entry, job, lib);
    }

    Iterable<String> wads(MemLibFs fs) => fs.fileData.keys.where((k) => k.startsWith('/mock/games/odamex/') && k.toLowerCase().endsWith('.wad'));

    test('a read error: the entry is written, the half copy is gone, the log says what is missing', () async {
      final fs = _NoReadFs('DOOM2.WAD')
        ..put('/mock/steam/Doom 2/base/DOOM.WAD', utf8.encode('IWAD-DOOM'))
        ..put('/mock/steam/Doom 2/base/DOOM2.WAD', utf8.encode('IWAD-DOOM2'));
      final (entry, job, lib) = await installOdamex(fs);
      expect(entry, isNotNull, reason: job.text);
      expect(lib.entries, [entry]);
      expect(entry!.incomplete, isFalse);
      expect(entry.path, '/mock/games/odamex');
      expect(fs.exists('/mock/games/odamex/odamex.exe'), isTrue);
      expect(entry.exePath, '/mock/games/odamex/odamex.exe');
      expect(wads(fs), isEmpty, reason: 'DOOM.WAD was copied before the error and is taken back');
      expect(fs.fileData.keys.where((k) => k.contains('.rehlsw-part')), isEmpty);
      expect(job.done, isTrue);
      expect(job.problem, startsWith('Could not read '));
      expect(job.problem, endsWith('DOOM2.WAD.'));
      expect(job.text, contains('Game files were not copied. The client is installed without them.'));
      expect(job.log.where((l) => l.error).map((l) => l.text), contains(job.problem));
    });

    test('Cancel during the copy: the entry is written, the copied file is gone, the job ends as cancelled', () async {
      final fs = MemLibFs()
        ..put('/mock/steam/Doom 2/base/DOOM.WAD', utf8.encode('IWAD-DOOM'))
        ..put('/mock/steam/Doom 2/base/DOOM2.WAD', utf8.encode('IWAD-DOOM2'));
      final (entry, job, lib) = await installOdamex(
        fs,
        watch: (job) => job.addListener(() {
          if (fs.exists('/mock/games/odamex/DOOM.WAD') && !job.cancelled) {
            job.cancel();
          }
        }),
      );
      expect(entry, isNotNull, reason: job.text);
      expect(lib.entries, [entry]);
      expect(entry!.incomplete, isFalse);
      expect(fs.exists('/mock/games/odamex/odamex.exe'), isTrue);
      expect(wads(fs), isEmpty);
      expect(job.problem, 'Cancelled.');
    });

    test('a copy that runs through leaves no problem', () async {
      final fs = MemLibFs()..put('/mock/steam/Doom 2/base/DOOM2.WAD', utf8.encode('IWAD-DOOM2'));
      final (entry, job, _) = await installOdamex(fs);
      expect(entry, isNotNull, reason: job.text);
      expect(job.problem, isNull);
      expect(wads(fs), ['/mock/games/odamex/DOOM2.WAD']);
    });
  });

  group('showOfficialInstall game-data UI in Modern and 2003 Retro skins', () {
    for (final look in const <String>['re', '2003']) {
      testWidgets('$look: hidden for free self-contained games (OpenTTD, Xonotic)', (t) async {
        final ctx = await host(t, look);
        final lib = library();
        for (final key in const <String>['openttd', 'xonotic']) {
          final plan = InstallPlan(lib.catalog.byKey(key)!, lib.clientsOf(key).where((m) => m.steamApp == 0).toList());
          final pending = showOfficialInstall(ctx, plan, target: '/mock/games/FreeGame', free: (_) => '10 GB free');
          await t.pumpAndSettle();
          expect(find.byKey(const ValueKey<String>('official:data-copy')), findsNothing, reason: '$look $key');
          await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
          await t.pumpAndSettle();
          expect(await pending, isNull);
        }
      });

      testWidgets('$look: checkbox + Detected picker + custom folder + validation gates Install button for CS 1.6', (t) async {
        final ctx = await host(t, look);
        final fs = MemLibFs()
          ..put('/mock/steam/Half-Life/hl.exe', [1])
          ..put('/mock/steam/Half-Life/valve/halflife.wad', [1])
          ..put('/mock/steam/Half-Life/cstrike/liblist.gam', [1])
          ..put('/mock/won/Half-Life/hl.exe', [1])
          ..put('/mock/won/Half-Life/valve/halflife.wad', [1])
          ..put('/mock/won/Half-Life/cstrike/liblist.gam', [1]);

        final lib = library();
        final coreLib = Library(fs, '/user')
          ..entries.addAll(<LibraryEntry>[
            LibraryEntry(id: 'hl-steam')
              ..gameKey = 'halflife_steam'
              ..title = 'Half-Life (Steam)'
              ..path = '/mock/steam/Half-Life'
              ..exePath = '/mock/steam/Half-Life/hl.exe',
            LibraryEntry(id: 'hl-won')
              ..gameKey = 'halflife_won'
              ..title = 'Half-Life (WON 1.1.1.0)'
              ..path = '/mock/won/Half-Life'
              ..exePath = '/mock/won/Half-Life/hl.exe',
          ]);

        final plan = InstallPlan(
          lib.catalog.byKey('counterstrike16')!,
          lib.clientsOf('counterstrike16').where((m) => m.steamApp == 0).toList(),
        );

        final pending = showOfficialInstall(
          ctx,
          plan,
          target: '/mock/games/CounterStrike16',
          free: (_) => '50 GB free',
          pickDataFolder: () async => '/mock/won/Half-Life',
          dataCandidatesFor: (m, tgt) => findGameDataCandidates(fs, coreLib, m, excludeTarget: tgt),
          validateData: (spec, src, tgt) => validateGameDataSource(fs, spec, src, target: tgt),
        );
        await t.pumpAndSettle();

        // Checkbox starts unchecked and folder controls are hidden.
        expect(find.byKey(const ValueKey<String>('official:data-copy')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('official:data-path')), findsNothing);

        // Tick checkbox -> pre-fills first detected install and shows Detected... + Browse... + Ready status.
        await t.tap(find.byKey(const ValueKey<String>('official:data-copy')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('official:data-path')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('official:data-detected')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('official:data-browse')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('official:data-status')), findsOneWidget);

        EditableText dataField() => t.widget<EditableText>(
          find.descendant(of: find.byKey(const ValueKey<String>('official:data-path')), matching: find.byType(EditableText)),
        );
        expect(dataField().controller.text, '/mock/steam/Half-Life');

        // Enter invalid folder -> Install button becomes disabled (tapping it does not close the dialog).
        await t.enterText(find.byKey(const ValueKey<String>('official:data-path')), '/mock/missing');
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey<String>('dialog-button:Install')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('dialog:official')), findsOneWidget, reason: '$look: invalid source must block Install');

        // Unticking immediately re-enables Install; re-ticking and selecting the WON install from Detected... passes validation.
        await t.tap(find.byKey(const ValueKey<String>('official:data-copy')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey<String>('official:data-copy')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey<String>('official:data-detected')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey<String>('official:data-candidate:1')));
        await t.pumpAndSettle();
        expect(dataField().controller.text, '/mock/won/Half-Life');

        // Click Install -> closes dialog and records copyGameData + chosen WON folder on plan.
        await t.tap(find.byKey(const ValueKey<String>('dialog-button:Install')));
        await t.pumpAndSettle();
        expect(await pending, '/mock/games/CounterStrike16');
        expect(plan.copyGameData, isTrue);
        expect(plan.gameDataSource, '/mock/won/Half-Life');
      });

      testWidgets('$look: a typed path asks the disk once the typing pauses, an unticked box never, Cancel drops a waiting check', (t) async {
        final ctx = await host(t, look);
        final fs = MemLibFs()
          ..put('/mock/steam/Half-Life/hl.exe', [1])
          ..put('/mock/steam/Half-Life/valve/halflife.wad', [1])
          ..put('/mock/steam/Half-Life/cstrike/liblist.gam', [1])
          ..put('/mock/won/Half-Life/valve/halflife.wad', [1])
          ..put('/mock/won/Half-Life/cstrike/liblist.gam', [1]);
        final lib = library();
        final coreLib = Library(fs, '/user')
          ..entries.add(
            LibraryEntry(id: 'hl-steam')
              ..gameKey = 'halflife_steam'
              ..title = 'Half-Life (Steam)'
              ..path = '/mock/steam/Half-Life'
              ..exePath = '/mock/steam/Half-Life/hl.exe',
          );
        final plan = InstallPlan(
          lib.catalog.byKey('counterstrike16')!,
          lib.clientsOf('counterstrike16').where((m) => m.steamApp == 0).toList(),
        );
        // every question to the disk is counted
        var searches = 0;
        final checked = <String>[];
        final pending = showOfficialInstall(
          ctx,
          plan,
          target: '/mock/games/CounterStrike16',
          free: (_) => '50 GB free',
          dataCandidatesFor: (m, tgt) {
            searches++;
            return findGameDataCandidates(fs, coreLib, m, excludeTarget: tgt);
          },
          validateData: (spec, src, tgt) {
            checked.add(src);
            return validateGameDataSource(fs, spec, src, target: tgt);
          },
        );
        await t.pumpAndSettle();
        expect(searches, 1);
        expect(checked, isEmpty, reason: 'the box is not ticked');

        Future<void> type(String key, List<String> texts) async {
          for (final text in texts) {
            await t.enterText(find.byKey(ValueKey<String>(key)), text);
            await t.pump(const Duration(milliseconds: 40));
          }
        }

        // the install folder typed key by key: the local installs are looked up once, after the pause
        await type('official:path', const <String>['/mock/games/C', '/mock/games/CS', '/mock/games/CS1', '/mock/games/CS16']);
        expect(searches, 1);
        await t.pump(officialTypingPause);
        await t.pump();
        expect(searches, 2);
        expect(checked, isEmpty);

        // ticked: the detected folder is checked once, drawing the window again asks nothing
        await t.tap(find.byKey(const ValueKey<String>('official:data-copy')));
        await t.pumpAndSettle();
        expect(checked, <String>['/mock/steam/Half-Life']);
        plan.tick(0, !plan.ticked.contains(0));
        await t.pumpAndSettle();
        expect(checked, hasLength(1));

        // the source folder typed key by key: one check, for the text the typing ended with
        await type('official:data-path', const <String>['/mock/w', '/mock/wo', '/mock/won', '/mock/won/Half-Life']);
        expect(checked, hasLength(1));
        await t.pump(officialTypingPause);
        await t.pump();
        expect(checked, <String>['/mock/steam/Half-Life', '/mock/won/Half-Life']);
        expect(searches, 2, reason: 'the install folder did not change');

        // a folder from Detected... is checked at once
        await t.tap(find.byKey(const ValueKey<String>('official:data-detected')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey<String>('official:data-candidate:0')));
        await t.pumpAndSettle();
        expect(checked, hasLength(3));
        expect(checked.last, '/mock/steam/Half-Life');

        // Cancel while a check waits: the window closes and no timer is left behind
        await type('official:data-path', const <String>['/mock/nowhere']);
        await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
        await t.pumpAndSettle();
        expect(await pending, isNull);
        expect(checked, hasLength(3));
      });
    }
  });
}
