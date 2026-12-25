// Long jobs tell what they do, stop on Cancel at every step and end in a clean, retryable state (08 GD8c to GD8f, GD9a,
// GD9b, G5a, G5b, G29b). Fakes only: a made-up transport and an in-memory file system.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException, OSError;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart' show showRedist;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'games_dialogs_test.dart' show button, host, library;
import 'install_test.dart' show ezSpec, setup;
import 'support.dart' show catalog;

/// Memory files whose writes fail once [full] is set (a full disk), and whose deletes fail for [locked] files (a file in use).
class TroubleFs extends MemLibFs {
  bool full = false;
  String fullUnder = '';
  final Set<String> locked = <String>{};

  @override
  LibFsWriter openWrite(String path) {
    final w = super.openWrite(path);
    return full && path.replaceAll(r'\', '/').startsWith(fullUnder) ? _FullWriter(path) : w;
  }

  @override
  void delete(String path) {
    if (locked.contains(path)) {
      throw FileSystemException('Cannot delete file', path, const OSError('The process cannot access the file because it is being used by another process.', 32));
    }
    super.delete(path);
  }

  @override
  void deleteTree(String path) {
    if (locked.any((l) => l.startsWith('$path/'))) {
      throw FileSystemException('Deletion failed', path, const OSError('The directory is not empty.', 145));
    }
    super.deleteTree(path);
  }
}

class _FullWriter implements LibFsWriter {
  _FullWriter(this.path);
  final String path;
  @override
  void add(List<int> bytes) => throw FileSystemException('writeFrom failed', path, const OSError('There is not enough space on the disk.', 112));
  @override
  void close() {}
}

/// The setup of install_test on a [TroubleFs].
({InstallPlan plan, InstallEnv env, TroubleFs fs, Library lib}) troubleSetup() {
  final s = setup();
  final fs = TroubleFs();
  final lib = Library(fs, '/user');
  final env = InstallEnv(
    fs: fs,
    library: lib,
    downloader: s.env.downloader,
    resolve: s.env.resolve,
    downloadDir: s.env.downloadDir,
    inflate: s.env.inflate,
    newId: s.env.newId,
  );
  return (plan: s.plan, env: env, fs: fs, lib: lib);
}

void main() {
  test('08 GD8c Cancel stops an install whose download waits for data; the part file and the stage are removed', () async {
    final s = setup();
    final never = StreamController<List<int>>();
    s.dl.routes['https://cdn.example.test/ez.zip'] = () => DownloadResponse(200, {'content-length': '${s.assets[ezSpec]!.size}'}, never.stream);
    final job = JobState();
    final run = runInstall(s.plan, '/games/QuakeWorld', s.env, job);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(job.status, startsWith('Downloading'));
    job.cancel();
    final g = await run.timeout(const Duration(seconds: 2), onTimeout: () => fail('Cancel did not stop the download'));
    expect((g, job.problem, job.done), (null, 'Cancelled.', true));
    expect(s.fs.files('/user/downloads'), isEmpty);
    expect(s.fs.dirExists('/games/QuakeWorld.part'), isFalse);
    expect(never.hasListener, isFalse, reason: 'the download was let go');
    await never.close();
  });

  test('08 GD8d the log says the checksum before the unpack and "Unpacking NAME ..." as it starts; the status says it too', () async {
    final s = setup();
    final job = JobState();
    final statuses = <String>[];
    job.addListener(() {
      if (statuses.isEmpty || statuses.last != job.status) {
        statuses.add(job.status);
      }
    });
    await runInstall(s.plan, '/games/QuakeWorld', s.env, job);
    expect(job.problem, isNull, reason: job.text);
    final lines = [for (final l in job.log) l.text];
    final check = lines.indexOf('SHA-256 checked: ok');
    final unpack = lines.indexOf('Unpacking ezQuake ...');
    final files = lines.indexWhere((l) => l.startsWith('ezQuake (2 files'));
    expect(check >= 0 && unpack > check && files > unpack, isTrue, reason: lines.join('\n'));
    expect(statuses, contains('Unpacking ezQuake ...'));
  });

  test('08 GD8e a second install into a folder whose install runs is refused; the first goes on and ends whole', () async {
    final s = setup();
    final gate = Completer<void>();
    final client = s.dl.routes['https://cdn.example.test/ez.zip']!;
    s.dl.routes['https://cdn.example.test/ez.zip'] = () {
      final r = client();
      return DownloadResponse(r.status, r.headers, Stream.fromFuture(gate.future).asyncExpand((_) => r.body));
    };
    final first = JobState(), second = JobState();
    final a = runInstall(s.plan, '/games/QuakeWorld', s.env, first);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final b = await runInstall(s.plan, '/games/QuakeWorld', s.env, second);
    expect(b, isNull);
    expect(second.problem, 'QuakeWorld is being installed already. Wait until it is done.');
    gate.complete();
    final g = await a;
    expect(first.problem, isNull, reason: first.text);
    expect((s.lib.entries.length, g!.incomplete, s.fs.exists('/games/QuakeWorld/ezquake.exe')), (1, false, true));
    // done: the folder takes a new job again (an update over it)
    expect((RunningJobs.busy(s.lib, RunningJobs.folder('/games/QuakeWorld')), RunningJobs.busy(s.lib, RunningJobs.game('quakeworld'))), (false, false));
  });

  test('08 GD8f a full disk ends the install with a plain reason; no part file is left; a retry installs', () async {
    final s = troubleSetup();
    s.fs
      ..full = true
      ..fullUnder = '/user/downloads';
    final job = JobState();
    expect(await runInstall(s.plan, '/games/QuakeWorld', s.env, job), isNull);
    expect(job.problem, 'Could not write /user/downloads/quakeworld-ezQuake-windows-x64.zip.part: There is not enough space on the disk.');
    expect(job.log.last, (text: job.problem!, error: true));
    expect(s.fs.files('/user/downloads'), isEmpty);
    expect(s.fs.dirExists('/games/QuakeWorld.part'), isFalse);
    expect(s.fs.dirExists('/games/QuakeWorld'), isFalse);
    expect(s.lib.entries, isEmpty);
    s.fs.full = false;
    final again = JobState();
    final installed = await runInstall(s.plan, '/games/QuakeWorld', s.env, again);
    expect(installed, isNotNull, reason: again.text);
    expect((s.lib.entries.length, installed!.incomplete, s.fs.exists('/games/QuakeWorld/ezquake.exe')), (1, false, true));
  });

  test('08 GD9a a file in use stops Uninstall with a plain reason; the folder stays Uninstall-able and a retry removes it', () async {
    final fs = TroubleFs()
      ..put('/games/QuakeWorld/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QuakeWorld/a.pak', [1])
      ..put('/games/QuakeWorld/ezquake.exe', [0x4D, 0x5A])
      ..put('/games/QuakeWorld/z.pak', [2]);
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/QuakeWorld'..gameKey = 'quakeworld');
    fs.locked.add('/games/QuakeWorld/ezquake.exe');
    final log = <String>[];
    final err = await Uninstaller(lib).uninstall('a', log: log.add);
    expect(err, 'Could not delete /games/QuakeWorld/ezquake.exe: it is in use or protected. Close the game and try again.');
    expect(fs.exists('/games/QuakeWorld/$gameMarker'), isTrue, reason: 'the marker goes last: Uninstall stays possible');
    expect(lib.byId('a')!.incomplete, isTrue, reason: 'part of its files are gone: it cannot start');
    expect(lib.folderDeletable(lib.byId('a')!), isTrue);
    fs.locked.clear();
    expect(await Uninstaller(lib).uninstall('a'), isNull);
    expect((fs.dirExists('/games/QuakeWorld'), lib.byId('a')), (false, null));
  });

  test('08 GD9b Cancel of Uninstall stops between files; the entry stays as an unfinished install with its marker', () async {
    final fs = MemLibFs()..put('/games/QuakeWorld/$gameMarker', utf8.encode('quakeworld'));
    for (var i = 0; i < 500; i++) {
      fs.put('/games/QuakeWorld/maps/m$i.bsp', [i & 255]);
    }
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/QuakeWorld'..gameKey = 'quakeworld');
    final job = JobState();
    final run = Uninstaller(lib).uninstall('a', progress: (f, s) {
      if (f > 0) {
        job.cancel();
      }
    }, cancelled: () => job.cancelled);
    expect(await run, 'Cancelled.');
    expect(fs.files('/games/QuakeWorld/maps').length, inInclusiveRange(1, 499));
    expect((fs.exists('/games/QuakeWorld/$gameMarker'), lib.byId('a')?.incomplete), (true, true));
  });

  test('08 G5a a move whose copy fails removes the half copy; the original and its entry stay; a retry moves it', () async {
    final fs = TroubleFs()
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/id1/pak0.pak', [1, 2, 3])
      ..put('/games/QW/ezquake.exe', [0x4D, 0x5A]);
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/QW'..exePath = '/games/QW/ezquake.exe');
    fs
      ..full = true
      ..fullUnder = '/new/QW/id1';
    final job = JobState();
    final err = await moveLibraryTo(lib, '/new', job);
    expect(err, 'Could not write /new/QW/id1/pak0.pak: There is not enough space on the disk.');
    expect(job.problem, err);
    expect((fs.dirExists('/new/QW'), fs.exists('/games/QW/id1/pak0.pak'), lib.byId('a')!.path), (false, true, '/games/QW'));
    fs.full = false;
    expect(await moveLibraryTo(lib, '/new', JobState()), isNull);
    expect((fs.exists('/new/QW/id1/pak0.pak'), lib.byId('a')!.path), (true, '/new/QW'));
  });

  test('08 G5b a big file moves in parts: the bar moves inside it and Cancel stops it there; the original stays whole', () async {
    final fs = MemLibFs()
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/id1/pak0.pak', List<int>.filled(8 << 20, 7));
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/QW');
    final job = JobState();
    final seen = <double>{};
    job.addListener(() {
      seen.add(job.fraction);
      if (job.fraction > 0.3 && !job.cancelled) {
        job.cancel();
      }
    });
    expect(await moveLibraryTo(lib, '/new', job), 'Cancelled.');
    expect(seen.where((f) => f > 0 && f < 1).length, greaterThanOrEqualTo(2), reason: '$seen');
    expect((fs.dirExists('/new/QW'), fs.size('/games/QW/id1/pak0.pak'), lib.byId('a')!.path), (false, 8 << 20, '/games/QW'));
    expect(job.log.map((l) => l.text), contains('Moving QW to /new/QW'));
  });

  test('08 G40a an update that is cancelled or fails before its files are in leaves the game as it was: it still starts', () async {
    final s = setup();
    final g = (await runInstall(s.plan, '/games/QuakeWorld', s.env, JobState()))!;
    final before = (g.incomplete, g.exePath, g.workingDirectory, g.clientName, g.path);
    expect(before.$1, isFalse);
    const spec = 'github:QW-Group/ezquake-source/ezQuake-windows-x64.zip';
    final a = ReleaseAsset(url: 'https://dl.example.test/ez404.zip', size: 10, sha256: 'ab' * 32, release: 'v3.7', name: 'ez.zip');
    s.dl.routes['https://dl.example.test/ez404.zip'] = () => DownloadResponse(404, const {}, const Stream<List<int>>.empty());
    final up = InstallPlan(catalog.byKey('quakeworld')!, library().clientsOf('quakeworld'), update: ClientOffer(spec, a))..ticked.clear();
    up.assets[spec] = a;
    final failed = JobState();
    expect(await runInstall(up, '/games/QuakeWorld', s.env, failed, existing: g), isNull);
    expect(failed.problem, 'HTTP 404 for ez.zip');
    expect((g.incomplete, g.exePath, g.workingDirectory, g.clientName, g.path), before);
    final cancelled = JobState()..cancel();
    expect(await runInstall(up, '/games/QuakeWorld', s.env, cancelled, existing: g), isNull);
    expect((cancelled.problem, g.incomplete, s.fs.exists('/games/QuakeWorld/ezquake.exe')), ('Cancelled.', false, true));
  });

  for (final how in const <String>['Cancel', 'Escape']) {
    testWidgets('08 GD13 GD8c $how while a runtime downloads stops its download; the next runtime never starts', (t) async {
      final ctx = await host(t);
      final dx9 = library().redist['directx9']!;
      final second = RedistEntry(
        key: 'extra1',
        name: 'Extra Runtime',
        url: 'https://download.microsoft.com/download/extra1.exe',
        sha256: 'b' * 64,
        size: 1024,
        signer: 'Microsoft Corporation',
        check: const ['extra1.dll'],
        page: 'https://www.microsoft.com/download/',
      );
      final two = [dx9, second];
      final ran = <String>[];
      var stopped = false;
      final r = showRedist(
        ctx,
        'Call of Duty 4',
        two,
        install: (e, report, cancel) async {
          ran.add(e.key);
          report('Downloading...', 0.2);
          await cancel;
          stopped = true;
          return 'Cancelled.';
        },
        remember: (_) {},
      );
      await t.pumpAndSettle();
      await t.tap(button('Install'));
      await t.pump();
      expect(ran, ['directx9']);
      if (how == 'Cancel') {
        await t.tap(button('Cancel'));
      } else {
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await t.pumpAndSettle();
      expect((await r, stopped), ('cancel', true));
      expect(ran, ['directx9']);
    });
  }
}
