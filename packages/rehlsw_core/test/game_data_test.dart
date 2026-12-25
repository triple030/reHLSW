import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

/// Files in memory with folder links as the disk has them: a link is no folder of its own, its real path is its target.
class _LinkFs extends MemLibFs {
  final Map<String, String> links = <String, String>{};

  @override
  bool dirExists(String path) => !links.containsKey(path) && super.dirExists(path);

  @override
  String realPath(String path) => links[path] ?? super.realPath(path);
}

void main() {
  final root = repoRoot().path;
  final manifestDir = Directory('$root/data/gamedownloader');

  group('shipped manifests game-data declarations', () {
    const commercialManifests = <String>[
      'counterstrike16.yml',
      'crysis.yml',
      'doom.yml',
      'doom3.yml',
      'eliteforce.yml',
      'jediacademy.yml',
      'jk2.yml',
      'mohaa.yml',
      'netquake.yml',
      'quake2.yml',
      'quake3.yml',
      'quakeworld.yml',
      'rtcw.yml',
      'valve_hl.yml',
    ];
    const freeManifests = <String>[
      'assaultcube.yml',
      'etlegacy.yml',
      'openarena.yml',
      'openttd.yml',
      'warsow.yml',
      'xonotic.yml',
    ];

    test('every commercial-data client manifest declares valid game-data on Windows and Linux', () {
      for (final file in commercialManifests) {
        final text = File('${manifestDir.path}/$file').readAsStringSync();
        expect(checkManifest(text, file), isNull, reason: file);
        for (final os in const <String>['windows', 'linux']) {
          final list = parseManifests(text, file, os);
          expect(list, isNotEmpty, reason: '$file $os');
          for (final m in list.where((c) => c.supported && c.steamApp == 0)) {
            expect(m.gameData, isNotNull, reason: '$file $os ${m.name}');
            expect(m.gameData!.hasRequirements, isTrue, reason: '$file $os ${m.name}');
            expect(m.gameData!.copy, isNotEmpty, reason: '$file $os ${m.name}');
          }
        }
      }
    });

    test('free self-contained game manifests do not declare game-data', () {
      for (final file in freeManifests) {
        final text = File('${manifestDir.path}/$file').readAsStringSync();
        for (final os in const <String>['windows', 'linux']) {
          for (final m in parseManifests(text, file, os)) {
            expect(m.gameData, isNull, reason: '$file $os ${m.name}');
          }
        }
      }
    });

    test('per-client game-data overrides merge cleanly with file-level defaults', () {
      final q3Win = parseManifests(File('${manifestDir.path}/quake3.yml').readAsStringSync(), 'quake3.yml', 'windows');
      final ioq3 = q3Win.firstWhere((c) => c.name == 'ioquake3');
      final q3e = q3Win.firstWhere((c) => c.name == 'Quake3e');
      expect(ioq3.gameData!.into, 'ioquake3/');
      expect(ioq3.gameData!.requireAll, ['baseq3/pak0.pk3']);
      expect(q3e.gameData!.into, isEmpty);
      expect(q3e.gameData!.requireAll, ['baseq3/pak0.pk3']);

      final rtcwWin = parseManifests(File('${manifestDir.path}/rtcw.yml').readAsStringSync(), 'rtcw.yml', 'windows');
      final rtcwLin = parseManifests(File('${manifestDir.path}/rtcw.yml').readAsStringSync(), 'rtcw.yml', 'linux');
      expect(rtcwWin.firstWhere((c) => c.name == 'ioRTCW').gameData!.into, 'iortcw-1.51c-win-x64/');
      expect(rtcwLin.firstWhere((c) => c.name == 'ioRTCW').gameData!.into, 'iortcw-1.51c-linux-x86_64/');
      expect(rtcwWin.firstWhere((c) => c.name == 'neoRTCW').gameData!.into, isEmpty);

      final q2Win = parseManifests(File('${manifestDir.path}/quake2.yml').readAsStringSync(), 'quake2.yml', 'windows');
      expect(q2Win.firstWhere((c) => c.name == 'Q2REPRO').gameData!.subdirs, ['rerelease']);
      expect(q2Win.firstWhere((c) => c.name == 'Yamagi Quake II').gameData!.subdirs, isEmpty);
    });

    test('rejects invalid game-data fields in checkManifest', () {
      const base =
          'game: quake3\nname: Test\nexe: test.exe\nitems:\n  - name: Client\n    url: https://github.com/o/r/releases/latest/download/c.zip\n    required: yes\n';
      expect(checkManifest('${base}game-data:\n  require-all: [../evil.pk3]\n  copy: [baseq3/]\n', 't.yml'), isNotNull);
      expect(checkManifest('${base}game-data:\n  require-all: [baseq3/pak0.pk3]\n  copy: [../baseq3/]\n', 't.yml'), isNotNull);
      expect(checkManifest('${base}game-data:\n  copy: [baseq3/]\n', 't.yml'), isNotNull);
      expect(checkManifest('${base}game-data:\n  require-all: [baseq3/pak0.pk3]\n', 't.yml'), isNotNull);
      expect(checkManifest('${base}game-data:\n  require-all: [baseq3/pak0.pk3]\n  copy: [baseq3/]\n  into: ../escape/\n', 't.yml'), isNotNull);
    });
  });

  group('validateGameDataSource', () {
    const csSpec = GameDataSpec(
      label: 'Counter-Strike 1.6 / Half-Life',
      games: ['counterstrike16', 'halflife_steam', 'halflife_won'],
      requireAll: ['valve/halflife.wad', 'cstrike/liblist.gam'],
      copy: ['valve/', 'cstrike/'],
      skip: ['cstrike/cl_dlls/*', 'cstrike/dlls/*', 'valve/cl_dlls/*', 'valve/dlls/*', 'cstrike/extras.pk3'],
    );
    const q3Spec = GameDataSpec(
      label: 'Quake III Arena',
      games: ['quake3'],
      requireAll: ['baseq3/pak0.pk3'],
      copy: ['baseq3/'],
    );
    const doomSpec = GameDataSpec(
      label: 'Doom / Doom II',
      games: ['doom', 'doom2'],
      requireAny: ['doom2.wad', 'doom.wad', 'plutonia.wad'],
      copy: ['*.wad'],
      subdirs: ['base', 'rerelease'],
    );

    test('validates root folder and resolves direct cstrike subfolder to parent', () {
      final fs = MemLibFs()
        ..put('C:/Steam/Half-Life/valve/halflife.wad', [1])
        ..put('C:/Steam/Half-Life/cstrike/liblist.gam', [2]);

      final rootOk = validateGameDataSource(fs, csSpec, 'C:/Steam/Half-Life', target: 'C:/Games/CS16');
      expect(rootOk.valid, isTrue);
      expect(rootOk.resolvedRoot, 'C:/Steam/Half-Life');
      expect(rootOk.mappedPrefix, isEmpty);
      expect(rootOk.found, ['valve/halflife.wad', 'cstrike/liblist.gam']);

      final subOk = validateGameDataSource(fs, csSpec, 'C:/Steam/Half-Life/cstrike', target: 'C:/Games/CS16');
      expect(subOk.valid, isTrue);
      expect(subOk.resolvedRoot, 'C:/Steam/Half-Life');
      expect(subOk.mappedPrefix, isEmpty);
    });

    test('accepts direct baseq3 subfolder both under game root and as standalone folder', () {
      final fs = MemLibFs()
        ..put('D:/Quake3/baseq3/pak0.pk3', [1])
        ..put('D:/Backup/MyQ3Assets/PAK0.PK3', [2]);

      final fromChild = validateGameDataSource(fs, q3Spec, 'D:/Quake3/baseq3', target: 'C:/Games/Q3');
      expect(fromChild.valid, isTrue);
      expect(fromChild.resolvedRoot, 'D:/Quake3');
      expect(fromChild.mappedPrefix, isEmpty);

      final standalone = validateGameDataSource(fs, q3Spec, 'D:/Backup/MyQ3Assets', target: 'C:/Games/Q3');
      expect(standalone.valid, isTrue);
      expect(standalone.resolvedRoot, 'D:/Backup/MyQ3Assets');
      expect(standalone.mappedPrefix, 'baseq3/');
    });

    test('supports require-any and subdir auto-resolution for Doom', () {
      final fs = MemLibFs()..put('C:/Steam/Doom 2/base/DOOM2.WAD', [1]);
      final check = validateGameDataSource(fs, doomSpec, 'C:/Steam/Doom 2', target: 'C:/Games/Odamex');
      expect(check.valid, isTrue);
      expect(check.resolvedRoot, 'C:/Steam/Doom 2/base');
      expect(check.found, ['DOOM2.WAD']);
    });

    test('reports exact missing files and rejects invalid or overlapping paths', () {
      final fs = MemLibFs()
        ..put('C:/OnlyHL/valve/halflife.wad', [1])
        ..put('C:/Games/CS16/valve/halflife.wad', [1])
        ..put('C:/Games/CS16/cstrike/liblist.gam', [2]);
      fs.aliases['C:/SHORT~1'] = 'C:/Games/CS16';

      expect(validateGameDataSource(fs, csSpec, '').valid, isFalse);
      expect(validateGameDataSource(fs, csSpec, 'relative/hl').valid, isFalse);
      expect(validateGameDataSource(fs, csSpec, 'C:/NoSuchDir').error, 'Folder does not exist.');

      final missingCs = validateGameDataSource(fs, csSpec, 'C:/OnlyHL');
      expect(missingCs.valid, isFalse);
      expect(missingCs.missing, ['cstrike/liblist.gam']);
      expect(missingCs.error, 'Missing required file: cstrike/liblist.gam');

      // Same folder, parent/child, and realPath alias overlap are all rejected.
      expect(validateGameDataSource(fs, csSpec, 'C:/Games/CS16', target: 'C:/Games/CS16').valid, isFalse);
      expect(validateGameDataSource(fs, csSpec, 'C:/Games/CS16', target: 'C:/Games/CS16/sub').valid, isFalse);
      expect(validateGameDataSource(fs, csSpec, 'C:/Games/CS16/cstrike', target: 'C:/Games/CS16').valid, isFalse);
      expect(validateGameDataSource(fs, csSpec, 'C:/SHORT~1', target: 'C:/Games/CS16').valid, isFalse);
    });

    test('accepts a drive root, with either separator, and a data folder that lies right under one', () {
      // the memory file system keeps no entry for a bare drive: the root is named here as a real disk has it
      final fs = MemLibFs()
        ..put('D:/baseq3/pak0.pk3', [1])
        ..put('E:/pak0.pk3', [2])
        ..dirSet.addAll(['D:', 'E:']);

      for (final root in const <String>['D:/', r'D:\', 'D://']) {
        final check = validateGameDataSource(fs, q3Spec, root, target: 'C:/Games/Q3');
        expect(check.valid, isTrue, reason: '$root: ${check.error}');
        expect(check.resolvedRoot, root.substring(0, 3), reason: root);
        expect(check.mappedPrefix, isEmpty, reason: root);
      }
      // D:/baseq3 picked: its parent is the drive root, not the bare drive
      final child = validateGameDataSource(fs, q3Spec, 'D:/baseq3', target: 'C:/Games/Q3');
      expect(child.valid, isTrue);
      expect(child.resolvedRoot, 'D:/');
      // a whole drive of pak files: the root itself is the data folder
      final flat = validateGameDataSource(fs, q3Spec, r'E:\', target: 'C:/Games/Q3');
      expect(flat.valid, isTrue);
      expect(flat.resolvedRoot, r'E:\');
      expect(flat.mappedPrefix, 'baseq3/');

      // a drive letter without its separator is no full path
      expect(validateGameDataSource(fs, q3Spec, 'D:', target: 'C:/Games/Q3').error, 'Give the full path of a folder.');
      // an install folder on the same drive lies inside the root
      final inside = validateGameDataSource(fs, q3Spec, 'D:/', target: 'D:/Games/Q3');
      expect(inside.valid, isFalse);
      expect(inside.error, 'Source folder cannot be the same as or inside the install folder.');
    });

    test('a chosen folder that is a link is read where it leads to; a link to nothing is no folder', () {
      final fs = _LinkFs()
        ..put('D:/Games/Quake3/baseq3/pak0.pk3', [1])
        ..links['C:/Quake3'] = 'D:/Games/Quake3'
        ..links['C:/Dead'] = 'D:/Gone';

      expect(fs.dirExists('C:/Quake3'), isFalse, reason: 'the file system follows no link by itself');
      final check = validateGameDataSource(fs, q3Spec, 'C:/Quake3/', target: 'C:/Games/Q3');
      expect(check.valid, isTrue, reason: check.error);
      expect(check.resolvedRoot, 'D:/Games/Quake3');
      expect(validateGameDataSource(fs, q3Spec, 'C:/Dead', target: 'C:/Games/Q3').error, 'Folder does not exist.');
      // the install folder inside the folder the link leads to is refused like any other overlap
      final inside = validateGameDataSource(fs, q3Spec, 'C:/Quake3', target: 'D:/Games/Quake3/ioquake3');
      expect(inside.valid, isFalse);
      expect(inside.error, 'Source folder cannot be the same as or inside the install folder.');
    });

    test('two Unix folders that differ in case only are two folders; drive and UNC paths compare without case', () {
      final fs = MemLibFs()
        ..put('/home/u/Games/Quake3/baseq3/pak0.pk3', [1])
        ..put('/home/u/games/quake3/readme.txt', [2])
        ..put('C:/Games/Quake3/baseq3/pak0.pk3', [3]);

      expect(pathsOverlap(fs, '/home/u/Games/Quake3', '/home/u/games/quake3'), isFalse);
      expect(pathsOverlap(fs, '/home/u/Games/Quake3', '/home/u/Games/Quake3'), isTrue);
      expect(pathsOverlap(fs, '/home/u/Games/Quake3/', '/home/u/Games/Quake3/baseq3'), isTrue);
      expect(pathsOverlap(fs, '/home/u/Games/Quake3/baseq3', '/home/u/Games/Quake3'), isTrue);
      expect(pathsOverlap(fs, '/home/u/Games/Quake3', '/home/u/Games/Quake3e'), isFalse);
      expect(pathsOverlap(fs, 'C:/Games/Quake3', 'c:/games/quake3'), isTrue);
      expect(pathsOverlap(fs, r'C:\Games\Quake3', 'c:/GAMES/quake3/baseq3'), isTrue);
      expect(pathsOverlap(fs, '//nas/Games/Quake3', r'\\NAS\games\quake3\baseq3'), isTrue);

      final other = validateGameDataSource(fs, q3Spec, '/home/u/Games/Quake3', target: '/home/u/games/quake3');
      expect(other.valid, isTrue, reason: other.error);
      expect(validateGameDataSource(fs, q3Spec, '/home/u/Games/Quake3', target: '/home/u/Games/Quake3').valid, isFalse);
      expect(validateGameDataSource(fs, q3Spec, 'C:/Games/Quake3', target: 'c:/games/quake3').valid, isFalse);
    });
  });

  group('findGameDataCandidates', () {
    test('discovers ALL matching installs (Steam + WON) deduplicated by real path', () {
      final csManifest = parseManifests(
        File('${manifestDir.path}/counterstrike16.yml').readAsStringSync(),
        'counterstrike16.yml',
        'windows',
      ).single;

      final fs = MemLibFs()
        ..put('C:/Steam/Half-Life/hl.exe', [1])
        ..put('C:/Steam/Half-Life/valve/halflife.wad', [1])
        ..put('C:/Steam/Half-Life/cstrike/liblist.gam', [1])
        ..put('D:/WON/Half-Life/hl.exe', [1])
        ..put('D:/WON/Half-Life/valve/halflife.wad', [1])
        ..put('D:/WON/Half-Life/cstrike/liblist.gam', [1])
        ..put('E:/OnlyHL/hl.exe', [1])
        ..put('E:/OnlyHL/valve/halflife.wad', [1]);

      final lib = Library(fs, 'C:/data')
        ..entries.addAll(<LibraryEntry>[
          LibraryEntry(id: 'hl-steam')
            ..gameKey = 'halflife_steam'
            ..title = 'Half-Life (Steam)'
            ..path = 'C:/Steam/Half-Life'
            ..exePath = 'C:/Steam/Half-Life/hl.exe',
          LibraryEntry(id: 'hl-won')
            ..gameKey = 'halflife_won'
            ..title = 'Half-Life (WON 1.1.1.0)'
            ..path = 'D:/WON/Half-Life'
            ..exePath = 'D:/WON/Half-Life/hl.exe',
          LibraryEntry(id: 'hl-steam-dup')
            ..gameKey = 'counterstrike16'
            ..title = 'Counter-Strike 1.6'
            ..path = 'C:/Steam/Half-Life'
            ..exePath = 'C:/Steam/Half-Life/hl.exe',
          LibraryEntry(id: 'hl-no-cs')
            ..gameKey = 'halflife_won'
            ..title = 'Half-Life only'
            ..path = 'E:/OnlyHL'
            ..exePath = 'E:/OnlyHL/hl.exe',
        ]);

      final cands = findGameDataCandidates(fs, lib, csManifest, excludeTarget: 'C:/Games/CounterStrike16');
      expect(cands.map((c) => c.path).toList(), ['C:/Steam/Half-Life', 'D:/WON/Half-Life']);
      expect(cands[0].label, contains('Half-Life'));
      expect(cands[1].label, contains('WON'));
    });

    test('keeps two Unix installs whose folders differ in case only, and one of two spellings of a drive folder', () {
      final q3Manifest = parseManifests(
        File('${manifestDir.path}/quake3.yml').readAsStringSync(),
        'quake3.yml',
        'linux',
      ).firstWhere((c) => c.gameData != null);

      LibraryEntry entry(String id, String path) => LibraryEntry(id: id)
        ..gameKey = 'quake3'
        ..title = 'Quake 3 Arena'
        ..path = path;

      final unix = MemLibFs()
        ..put('/games/Q3/baseq3/pak0.pk3', [1])
        ..put('/games/q3/baseq3/pak0.pk3', [2]);
      final unixLib = Library(unix, '/data')..entries.addAll([entry('a', '/games/Q3'), entry('b', '/games/q3')]);
      expect(findGameDataCandidates(unix, unixLib, q3Manifest).map((c) => c.path).toList(), ['/games/Q3', '/games/q3']);

      final win = MemLibFs()..put('C:/Games/Q3/baseq3/pak0.pk3', [1]);
      final winLib = Library(win, 'C:/data')..entries.addAll([entry('a', 'C:/Games/Q3'), entry('b', 'c:/games/q3')]);
      // the memory file system finds a path in its own spelling only: one install stands for both spellings
      win.aliases['c:/games/q3'] = 'C:/Games/Q3';
      expect(findGameDataCandidates(win, winLib, q3Manifest).map((c) => c.path).toList(), ['C:/Games/Q3']);
    });
  });

  group('shouldSkipGameDataFile', () {
    test('blocks executables, DLLs, SOs, internal markers, and explicit skip globs', () {
      const skip = <String>['cstrike/cl_dlls/*', 'cstrike/dlls/*', 'cstrike/extras.pk3'];
      expect(shouldSkipGameDataFile('hl.exe', skip), isTrue);
      expect(shouldSkipGameDataFile('cstrike/cl_dlls/client.dll', skip), isTrue);
      expect(shouldSkipGameDataFile('cstrike/cl_dlls/anything.dat', skip), isTrue);
      expect(shouldSkipGameDataFile('cstrike/dlls/mp.so', skip), isTrue);
      expect(shouldSkipGameDataFile('cstrike/dlls/libfoo.so.1', skip), isTrue);
      expect(shouldSkipGameDataFile('cstrike/extras.pk3', skip), isTrue);
      expect(shouldSkipGameDataFile('.rehlsw-game', skip), isTrue);

      expect(shouldSkipGameDataFile('valve/halflife.wad', skip), isFalse);
      expect(shouldSkipGameDataFile('cstrike/liblist.gam', skip), isFalse);
      expect(shouldSkipGameDataFile('cstrike/maps/de_dust2.bsp', skip), isFalse);
    });
  });
}
