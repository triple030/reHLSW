// Move library (08 G5, G5a, GD8e) and the folder locks of running jobs: every case fails first when its rule breaks.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

void main() {
  test('08 G5 two games whose folders share a name are refused before anything moves; both originals stay', () async {
    final fs = MemLibFs()
      ..put('/c/Games/Quake/$gameMarker', utf8.encode('quake'))
      ..put('/c/Games/Quake/id1/pak0.pak', [1, 1])
      ..put('/d/Old/quake/$gameMarker', utf8.encode('quake'))
      ..put('/d/Old/quake/id1/pak0.pak', [2, 2, 2]);
    final lib = Library(fs, '/user')
      ..entries.addAll([
        LibraryEntry(id: 'a')..path = '/c/Games/Quake',
        LibraryEntry(id: 'b')..path = '/d/Old/quake',
      ]);
    expect(checkMove(lib, '/new'), 'The folder already exists: /new/quake');
    final job = JobState();
    expect(await moveLibraryTo(lib, '/new', job), 'The folder already exists: /new/quake');
    expect(job.problem, 'The folder already exists: /new/quake');
    expect(fs.read('/c/Games/Quake/id1/pak0.pak', max: 10), [1, 1]);
    expect(fs.read('/d/Old/quake/id1/pak0.pak', max: 10), [2, 2, 2]);
    expect(fs.dirExists('/new/quake'), isFalse);
    expect((lib.byId('a')!.path, lib.byId('b')!.path), ('/c/Games/Quake', '/d/Old/quake'));
  });

  test('08 G5 two entries of one folder (a duplicate) still move together', () async {
    final fs = MemLibFs()
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/ezquake.exe', [1]);
    final lib = Library(fs, '/user')
      ..entries.addAll([
        LibraryEntry(id: 'a')..path = '/games/QW',
        LibraryEntry(id: 'b')..path = '/games/QW',
      ]);
    expect(checkMove(lib, '/new'), isNull);
    expect(await moveLibraryTo(lib, '/new', JobState()), isNull);
    expect((lib.byId('a')!.path, lib.byId('b')!.path, fs.exists('/new/QW/ezquake.exe')), ('/new/QW', '/new/QW', true));
  });

  test('08 G5 a moved program keeps its execute bit (Linux): the files whose original had one are marked again', () async {
    final fs = MemLibFs()
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/ezquake-linux-x86_64', [0x7f, 0x45, 0x4c, 0x46])
      ..put('/games/QW/qw/readme.txt', [1]);
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/QW');
    final marked = <String>[];
    final err = await moveLibraryTo(
      lib,
      '/new',
      JobState(),
      // 0x1ed = rwxr-xr-x, 0x1a4 = rw-r--r--
      modeOf: (p) => p.endsWith('ezquake-linux-x86_64') ? 0x1ed : 0x1a4,
      runnable: (files) async => marked.addAll(files),
    );
    expect(err, isNull);
    expect(marked, ['/new/QW/ezquake-linux-x86_64']);
    expect(fs.exists('/new/QW/ezquake-linux-x86_64'), isTrue);
  });

  test('08 GD8e a move never runs beside a job on one of its games, and no job starts on them while it runs', () async {
    final fs = MemLibFs()
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/id1/pak0.pak', List<int>.filled(3 << 20, 7));
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..title = 'QuakeWorld'..path = '/games/QW');

    // an update of the game holds its folder: the move is refused and touches nothing
    final update = [RunningJobs.game('quakeworld'), RunningJobs.folder('/games/QW')];
    expect(RunningJobs.take(lib, update), isTrue);
    final refused = JobState();
    expect(await moveLibraryTo(lib, '/new', refused), 'QuakeWorld is being installed or removed. Wait until it is done.');
    expect(refused.problem, 'QuakeWorld is being installed or removed. Wait until it is done.');
    expect((fs.dirExists('/new/QW'), fs.size('/games/QW/id1/pak0.pak')), (false, 3 << 20));
    RunningJobs.release(lib, update);

    // while the move runs, neither the old folder nor the new place takes a job
    final job = JobState();
    final seen = <(bool, bool)>[];
    job.addListener(() {
      if (seen.isEmpty && job.fraction > 0) {
        seen.add((RunningJobs.take(lib, [RunningJobs.folder('/games/QW')]), RunningJobs.take(lib, [RunningJobs.folder('/new/QW')])));
      }
    });
    expect(await moveLibraryTo(lib, '/new', job), isNull);
    expect(seen, [(false, false)]);
    // done: both take a job again
    expect(RunningJobs.take(lib, [RunningJobs.folder('/new/QW')]), isTrue);
  });

  test('08 GD8e a job on an install and a job on a folder inside it exclude each other, both ways', () {
    final lib = Library(MemLibFs(), '/user');
    final mod = [RunningJobs.folder(r'C:\Games\Half-Life\cstrike')];
    final install = [RunningJobs.folder(r'C:\Games\Half-Life')];
    expect(RunningJobs.take(lib, mod), isTrue);
    expect(RunningJobs.take(lib, install), isFalse);
    RunningJobs.release(lib, mod);
    expect(RunningJobs.take(lib, install), isTrue);
    expect(RunningJobs.take(lib, mod), isFalse);
    // a sibling with a longer name is no folder inside it
    expect(RunningJobs.take(lib, [RunningJobs.folder(r'C:\Games\Half-Life2')]), isTrue);
  });
}
