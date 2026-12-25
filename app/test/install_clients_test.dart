// 08 G29 to G34 for EVERY shipped client: the install runs against fake downloads whose zips hold the program names of
// the real archives (packages/rehlsw_core/test/fixtures/client-zips.json); the entry it leaves starts.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart' show gameRows;
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw_core/io.dart' show ioChunkInflater, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'install_test.dart' show FakeDl, makeZip, sha;
import 'library_test.dart' show library;
import 'support.dart';

/// A ustar archive of plain files (the hostile cases are in the core's tar_test).
Uint8List tarOf(Map<String, List<int>> files) {
  final b = BytesBuilder();
  files.forEach((name, data) {
    final h = Uint8List(512);
    void put(int at, String s) => h.setRange(at, at + s.length, latin1.encode(s));
    put(0, name);
    put(100, '0000644');
    put(124, data.length.toRadixString(8).padLeft(11, '0'));
    put(136, '00000000000');
    h[156] = 0x30;
    put(257, 'ustar');
    h.fillRange(148, 156, 0x20);
    put(148, '${h.fold<int>(0, (a, x) => a + x).toRadixString(8).padLeft(6, '0')}\u0000 ');
    b
      ..add(h)
      ..add(data)
      ..add(Uint8List((512 - data.length % 512) % 512));
  });
  b.add(Uint8List(1024));
  return b.takeBytes();
}

/// Installs client [client] of [gameKey] from a zip with [entries]; the entry and what was marked runnable.
Future<(LibraryEntry?, JobState, MemLibFs, List<String>)> installOf(String gameKey, String client, List<String> entries,
    {Uint8List? archive, String archiveName = 'client.zip'}) async {
  final app = library();
  final clients = app.clientsOf(gameKey).where((m) => m.steamApp == 0).toList();
  final plan = InstallPlan(catalog.byKey(gameKey)!, clients, client: clients.indexWhere((m) => m.name == client));
  plan.ticked.clear();
  final fs = MemLibFs();
  final lib = Library(fs, '/user');
  final dl = FakeDl();
  final zip = archive ?? makeZip([for (final n in entries) (n, n.toLowerCase().endsWith('.exe') ? <int>[0x4D, 0x5A, 0, 0] : utf8.encode('x'), false)]);
  final spec = plan.manifest.source;
  dl.file('https://dl.example.test/c.zip', zip);
  final runnable = <String>[];
  final env = InstallEnv(
    fs: fs,
    library: lib,
    downloader: Downloader(dl),
    resolve: (s) async => s == spec
        ? ReleaseAsset(url: 'https://dl.example.test/c.zip', size: zip.length, sha256: sha(zip), release: 'v1', name: archiveName)
        : throw const DownloadRefused('not in this test'),
    downloadDir: '/user/downloads',
    inflate: lanInflate,
    stream: ioChunkInflater,
    newId: () => '00000000-0000-4000-8000-000000000001',
    runnable: runnable.add,
  );
  final job = JobState();
  final g = await runInstall(plan, '/games/${plan.folder}', env, job);
  return (g, job, fs, runnable);
}

void main() {
  final archives = (jsonDecode(File('../packages/rehlsw_core/test/fixtures/client-zips.json').readAsStringSync()) as List)
      .cast<Map<String, Object?>>()
      .where((a) => a['os'] == 'windows');
  final all = library().clients;

  for (final a in archives) {
    final name = a['client']! as String;
    final matches = all.where((x) => x.name == name && x.file == a['file'] && x.client != null && !x.client!.manual);
    if (matches.isEmpty) continue;
    final m = matches.first;
    test('$name: the installed entry starts its program with the client join arguments', () async {
      final (g, job, fs, runnable) = await installOf(m.games.first, name, (a['programs']! as List).cast<String>());
      expect(job.problem, isNull, reason: job.text);
      expect(g!.incomplete, isFalse);
      expect(g.gameKey, m.games.first);
      expect(g.clientName, name);
      expect(pname(g.exePath).toLowerCase(), pname(m.exe).toLowerCase());
      final folder = '/games/${InstallPlan(catalog.byKey(m.games.first)!, [m]).folder}';
      if (m.exe.contains('/')) {
        expect(g.exePath.toLowerCase(), '$folder/${m.exe}'.toLowerCase());
      }
      // G34b: the engine reads data/ from the top (Red Eclipse, Sauerbraten), else the program's folder
      expect(g.workingDirectory, m.startInInstall ? folder : '');
      expect(fs.exists(g.exePath), isTrue, reason: '${g.exePath}\n${job.text}');
      expect(runnable, [g.exePath]);
      expect(g.connectArgs, m.connect);
      if (m.options.isNotEmpty) {
        expect(g.launchOptions, contains(m.options));
      }
    });
  }

  test('an archive without the named program: no entry that cannot start, the log says what to do', () async {
    final (g, job, fs, _) = await installOf('quake3', 'Quake3e', ['readme.txt']);
    expect(g!.exePath, isEmpty);
    expect(job.text, contains('No quake3e.x64.exe in the install folder: choose the program in Options.'));
  });

  // G25a, G0c: available: no keeps a game off the " free" mark and lists it as needing the game; Install Client still
  // offers its clients (Quake 2: Game required still offers Install Client, the install window never opens empty).
  test('08 G25a G0c: a client of a game that is not free: installable, never listed as free, available as needing the game', () {
    final lib = library();
    expect(lib.clientsOf('quake2').map((m) => m.name), ['Yamagi Quake II', 'Q2PRO', 'Q2REPRO', 'Yamagi Quake II Remaster', 'AQtion']);
    expect(lib.freeClients, isNot(contains('Quake 2')));
    expect(lib.freeClients, contains('Xonotic'));
    expect(gameRows(lib).available.map((r) => r.gameKey), isNot(contains('stalker')), reason: 'no download client');
    expect(gameRows(lib).available.where((r) => r.gameKey == 'quake2').map((r) => r.version), ['']);
  });

  // 08 G29 to G33 failure paths: nothing outside the folder, nothing half, the entry stays incomplete
  for (final bad in ['../evil.exe', '/abs/evil.exe', 'C:/evil.exe', 'a/../../evil.exe']) {
    test('a client zip with $bad installs nothing outside its folder', () async {
      final (g, job, fs, _) = await installOf('quake3', 'Quake3e', ['quake3e.x64.exe', bad]);
      final outside = [for (final p in fs.fileData.keys) if (!p.startsWith('/games/') && !p.startsWith('/user/')) p];
      expect(outside, isEmpty);
      if (job.problem != null) {
        expect(g, isNull);
      }
    });
  }

  test('a download cut halfway: refused, no files, no ghost entry', () async {
    final app = library();
    final clients = app.clientsOf('quake3').where((m) => m.steamApp == 0).toList();
    final plan = InstallPlan(catalog.byKey('quake3')!, clients, client: 1)..ticked.clear();
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl();
    final zip = makeZip([('quake3e.x64.exe', <int>[0x4D, 0x5A, 0, 0], false)]);
    dl.routes['https://dl.example.test/c.zip'] =
        () => DownloadResponse(200, {'content-length': '${zip.length}'}, Stream.value(zip.sublist(0, zip.length ~/ 2)));
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => ReleaseAsset(url: 'https://dl.example.test/c.zip', size: zip.length, sha256: sha(zip), name: 'c.zip'),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000002',
    );
    final job = JobState();
    expect(await runInstall(plan, '/games/Quake3', env, job), isNull);
    expect(job.problem, contains('incomplete'));
    expect(lib.entries, isEmpty);
    expect(fs.dirExists('/games/Quake3'), isFalse);
    expect([for (final p in fs.fileData.keys) if (p.endsWith('.exe')) p], isEmpty);
  });

  // G33b: .7z archives are refused at manifest parse time and before download
  test('a 7z client is refused at manifest parse time and before download', () async {
    expect(
      () => parseManifests(
        'game: stalker\nname: OpenXRay\nexe: xrEngine.exe\nitems:\n  - name: OpenXRay\n    url: https://github.com/OpenXRay/xray-16/releases/download/v1.0/OpenXRay.Release.64-bit.7z\n    sha256: ${'a' * 64}\n    required: yes\n',
        'stalker.yml',
        'windows',
      ),
      throwsA(isA<ManifestError>()),
    );
    final m = ClientManifest()
      ..game = 'stalker'
      ..games = const ['stalker']
      ..name = 'OpenXRay'
      ..exe = 'xrEngine.exe'
      ..items.add(
        ClientItem(
          name: 'OpenXRay',
          url: 'https://github.com/OpenXRay/xray-16/releases/download/v1.0/OpenXRay.Release.64-bit.7z',
          spec: 'github:OpenXRay/xray-16/OpenXRay.Release.64-bit.7z@v1.0#${'a' * 64}',
          required: true,
        ),
      );
    final plan = InstallPlan(catalog.byKey('stalker')!, [m])..ticked.clear();
    final dl = FakeDl();
    final fs = MemLibFs();
    final env = InstallEnv(
      fs: fs,
      library: Library(fs, '/user'),
      downloader: Downloader(dl),
      resolve: (s) async => ReleaseAsset(url: 'https://dl.example.test/x.7z', size: 100, sha256: 'a' * 64, name: 'OpenXRay.Release.64-bit.7z'),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000003',
    );
    final job = JobState();
    expect(await runInstall(plan, '/games/STALKER', env, job), isNull);
    expect(job.problem, 'OpenXRay.Release.64-bit.7z: this archive format cannot be unpacked. Nothing was downloaded.');
    expect(dl.asked, isEmpty);
  });

  // G33c: a tar.gz client unpacks staged, preserves its folder layout, and starts
  test('a tar.gz client installs and starts', () async {
    final t = tarOf({'neortcw/iowolfmp.x86_64.exe': [0x4D, 0x5A, 0, 0], 'neortcw/main/a.pk3': [1, 2]});
    final gz = Uint8List.fromList(GZipCodec().encode(t));
    final (g, job, fs, _) = await installOf('rtcw', 'neoRTCW', const [], archive: gz, archiveName: 'iortcw-1.0.0.tar.gz');
    expect(job.problem, isNull, reason: job.text);
    expect(g!.exePath, '/games/ReturntoCastleWolfenstein/neortcw/iowolfmp.x86_64.exe');
    expect(fs.exists(g.exePath), isTrue);
  });

  // G29 (budgets are goals): Xonotic (1238 MB) is downloaded, its size shown first; over 2000 MB refused
  test('the download cap is the unpack limit, the size is shown before the download', () async {
    final dl = FakeDl();
    dl.routes['https://dl.example.test/x.zip'] = () => DownloadResponse(200, {'content-length': '${1238 * 1024 * 1024}'}, const Stream.empty());
    dl.routes['https://dl.example.test/y.zip'] = () => DownloadResponse(200, {'content-length': '${2001 * 1024 * 1024}'}, const Stream.empty());
    expect((await Downloader(dl).open('https://dl.example.test/x.zip'))!.status, 200);
    expect(() => Downloader(dl).open('https://dl.example.test/y.zip'), throwsA(isA<DownloadRefused>()));
    final plan = InstallPlan(catalog.byKey('xonotic')!, library().clientsOf('xonotic'))..ticked.clear();
    await plan.lookUp((s) async => ReleaseAsset(url: 'https://dl.example.test/x.zip', size: 1238 * 1024 * 1024, sha256: 'a' * 64, name: 'x.zip'));
    expect(plan.downloadLine(), 'Download: ${formatSize(1238 * 1024 * 1024)}');
  });

  // G33e: Unvanquished keeps its engine as windows-amd64.zip beside pkg/ (names of the real 0.56.2 archive)
  Uint8List unv(List<(String, List<int>, bool)> inner, {bool withInner = true}) => makeZip([
        ('unvanquished_0.56.2/README.txt', utf8.encode('x'), false),
        ('unvanquished_0.56.2/pkg/unvanquished_0.56.2.dpk', utf8.encode('dpk'), true),
        ('unvanquished_0.56.2/pkg/res-players_0.56.dpk', utf8.encode('dpk'), false),
        if (withInner) ('unvanquished_0.56.2/windows-amd64.zip', makeZip(inner), false),
        ('unvanquished_0.56.2/linux-amd64.zip', makeZip([('daemon', utf8.encode('ELF'), false)]), false),
        ('unvanquished_0.56.2/symbols_0.56.2.zip', makeZip([('x.sym', utf8.encode('x'), false)]), false),
      ]);
  const mz = <int>[0x4D, 0x5A, 0, 0];

  test('Unvanquished: the engine zip inside the release is unpacked beside pkg/ and the entry starts daemon.exe', () async {
    final zip = unv([('daemon.exe', mz, false), ('nacl_loader.exe', mz, true), ('irt_core-amd64.nexe', utf8.encode('nexe'), true), ('SDL3.dll', mz, false)]);
    final (g, job, fs, _) = await installOf('unvanquished', 'Unvanquished 0.56.2', const [], archive: zip, archiveName: 'unvanquished_0.56.2.zip');
    expect(job.problem, isNull, reason: job.text);
    expect(g!.exePath, '/games/Unvanquished/daemon.exe');
    final files = [for (final p in fs.fileData.keys) if (p.startsWith('/games/')) p]..sort();
    expect(files, [
      '/games/Unvanquished/.rehlsw-game',
      '/games/Unvanquished/README.txt',
      '/games/Unvanquished/SDL3.dll',
      '/games/Unvanquished/daemon.exe',
      '/games/Unvanquished/irt_core-amd64.nexe',
      '/games/Unvanquished/nacl_loader.exe',
      '/games/Unvanquished/pkg/res-players_0.56.dpk',
      '/games/Unvanquished/pkg/unvanquished_0.56.2.dpk',
    ]);
    expect(g.connectArgs, '+connect <ADDRPORT>');
  });

  test('Unvanquished: an inner zip that leaves the folder or is missing installs nothing', () async {
    for (final bad in ['../evil.exe', 'C:/evil.exe', 'a/../../evil.exe', 'CON.dll']) {
      final (g, job, fs, _) = await installOf('unvanquished', 'Unvanquished 0.56.2', const [], archive: unv([('daemon.exe', mz, false), (bad, mz, false)]), archiveName: 'u.zip');
      expect(job.problem, isNotNull, reason: bad);
      expect(g, isNull);
      expect([for (final p in fs.fileData.keys) if (!p.startsWith('/games/Unvanquished') && !p.startsWith('/user/')) p], isEmpty, reason: bad);
      expect([for (final p in fs.fileData.keys) if (p.endsWith('.exe')) p], isEmpty, reason: bad);
    }
    final (g, job, _, _) = await installOf('unvanquished', 'Unvanquished 0.56.2', const [], archive: unv(const [], withInner: false), archiveName: 'u.zip');
    expect(g, isNull);
    expect(job.problem, 'Unvanquished 0.56.2 (627 MB): windows-amd64.zip is not in the archive.');
  });

  // AssaultCube and Sauerbraten link official installers manually on Windows and keep 1-click tar.bz2 archives on Linux.
  for (final (key, client, page) in [
    ('assaultcube', 'AssaultCube 1.3.0.2', 'https://assault.cubers.net/download.html'),
    ('sauerbraten', 'Sauerbraten 2020 Edition', 'https://sourceforge.net/projects/sauerbraten/files/'),
  ]) {
    test('$client: manual link on Windows, pinned tar.bz2 archive on Linux', () {
      final winClients = library().clientsOf(key).where((m) => m.steamApp == 0).toList();
      final win = winClients.firstWhere((m) => m.name == client);
      expect(win.client!.manual, isTrue);
      expect(win.client!.page, page);

      final linClients = parseManifests(File('../data/gamedownloader/$key.yml').readAsStringSync(), '$key.yml', 'linux');
      final lin = linClients.firstWhere((m) => m.name == client);
      expect(lin.client!.manual, isFalse);
      expect(lin.client!.url, endsWith('.tar.bz2'));
      expect(lin.startInInstall, isTrue);
    });
  }
}
