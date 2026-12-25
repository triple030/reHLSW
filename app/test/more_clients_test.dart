// unezQuake (QuakeWorld), CNQ3 with CPMA, oDFe and DeFRaG (Quake 3) and ioquakezero (Quake Live) through the app's own paths: Install
// Client, the install with fake downloads that hold the file names of the real archives
// (packages/rehlsw_core/test/fixtures/more-client-zips.json), the join of the installed entry, the update look.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/io.dart' show ioChunkInflater, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'install_test.dart' show FakeDl, makeZip, sha;
import 'library_test.dart' show library;
import 'support.dart';

class _Ui implements JoinUi {
  final List<String> asked = <String>[];

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    asked.add('ask: $title');
    return 'Cancel';
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    asked.add('choose: $game (${rows.length})');
    return null;
  }

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async {
    asked.add('note: $title');
    return null;
  }

  @override
  void clipboard(String text) {}

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    asked.add('ask: $title');
    return ('Cancel', false);
  }
}

void main() {
  final zips = {
    for (final a in (jsonDecode(File('../packages/rehlsw_core/test/fixtures/more-client-zips.json').readAsStringSync()) as List).cast<Map<String, Object?>>())
      a['archive']! as String: a,
  };

  /// A zip with the file names of the real [archive]; programs start as programs do.
  List<int> zipLike(String archive) {
    final programs = (zips[archive]!['programs']! as List).cast<String>().toSet();
    return makeZip([
      for (final n in (zips[archive]!['files']! as List).cast<String>())
        (n, programs.contains(n) ? (n.endsWith('.exe') ? <int>[0x4D, 0x5A, 0x90, 0] : <int>[0x7F, 0x45, 0x4C, 0x46]) : utf8.encode('data of $n'), !programs.contains(n)),
    ]);
  }

  test('08 G24b, G24e: Install Client offers CNQ3 for Quake 3 and unezQuake for QuakeWorld, ticked as their files say', () {
    final app = library();
    final q3 = app.clientsOf('quake3').where((m) => m.steamApp == 0).toList();
    expect(q3.map((m) => m.name), ['ioquake3', 'Quake3e', 'CNQ3', 'oDFe']);
    final plan = InstallPlan(catalog.byKey('quake3')!, q3, client: 2);
    expect(plan.manifest.about, 'Engine of the CPMA team. Needs pak0 to pak8 in baseq3, see the patch data');
    expect(plan.folder, 'Quake3Arena');
    // 08 G25b: the one patch data row of this client, ticked (CNQ3 does not start without pak1 to pak8);
    // G24b, G24e: CPMA, its maps and DeFRaG are options, never ticked at the start
    expect([for (final i in plan.ticked) plan.extras[i].name], ['Patch data pak1 to pak8 (id Software)']);
    expect(plan.extras.map((e) => e.name), ['CPMA 1.53', 'CPMA maps', 'Patch data pak1 to pak8 (id Software)', 'Quake III Arena on Steam', 'Quake III Arena on GOG', 'DeFRaG 1.91.31']);
    for (final c in [0, 1, 3]) {
      final other = InstallPlan(catalog.byKey('quake3')!, q3, client: c);
      expect(other.extras.map((e) => e.name), ['Patch data pak1 to pak8 (id Software)', 'Quake III Arena on Steam', 'Quake III Arena on GOG', 'DeFRaG 1.91.31'], reason: other.manifest.name);
      expect(other.ticked, {0}, reason: other.manifest.name);
    }
    // the first client stays the preselected one
    expect(InstallPlan(catalog.byKey('quake3')!, q3).manifest.name, 'ioquake3');

    final qw = app.clientsOf('quakeworld').where((m) => m.steamApp == 0).toList();
    expect(qw.map((m) => m.name), ['ezQuake', 'nQuake', 'unezQuake']);
    final unez = InstallPlan(catalog.byKey('quakeworld')!, qw, client: 2), ez = InstallPlan(catalog.byKey('quakeworld')!, qw);
    expect(ez.manifest.name, 'ezQuake');
    expect([for (final i in unez.ticked) unez.extras[i].name], [for (final i in ez.ticked) ez.extras[i].name]);
    expect(unez.ticked, isEmpty);
  });

  test('08 G24b, G33: the CNQ3 install with CPMA and its maps leaves one folder the engine can start from', () async {
    final app = library();
    final clients = app.clientsOf('quake3').where((m) => m.steamApp == 0).toList();
    final plan = InstallPlan(catalog.byKey('quake3')!, clients, client: clients.indexWhere((m) => m.name == 'CNQ3'));
    // the patch data of id Software (08 G25b) is ticked; this install goes without it: its archive is not in the fixture.
    // CPMA and its maps are options (G24b): the user ticks them here
    plan.tick(plan.extras.indexWhere((e) => e.name.startsWith('Patch data')), false);
    plan.tick(plan.extras.indexWhere((e) => e.name == 'CPMA 1.53'), true);
    plan.tick(plan.extras.indexWhere((e) => e.name == 'CPMA maps'), true);
    final m = plan.manifest;
    final byUrl = <String, List<int>>{}, assets = <String, ReleaseAsset>{};
    for (final i in [m.client!, ...[for (final t in plan.ticked) plan.extras[t]]]) {
      final name = Uri.parse(i.url).pathSegments.last;
      final body = zipLike(name);
      byUrl['https://dl.example.test/$name'] = body;
      // the manifest pin is what the install checks: a fake body gets its own sum under the same file name
      assets[i.spec] = ReleaseAsset(url: 'https://dl.example.test/$name', size: body.length, sha256: sha(body), release: '1.53', name: name);
    }
    expect(assets.keys, hasLength(3));
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl();
    byUrl.forEach(dl.file);
    final runnable = <String>[];
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => assets[s] ?? (throw const DownloadRefused('not in this test')),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      stream: ioChunkInflater,
      newId: () => '00000000-0000-4000-8000-0000000000c3',
      runnable: runnable.add,
    );
    final job = JobState();
    final g = await runInstall(plan, '/games/${plan.folder}', env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(g!.incomplete, isFalse);
    expect([g.gameKey, g.clientName, g.exePath], ['quake3', 'CNQ3', '/games/Quake3Arena/cnq3-x64.exe']);
    expect(g.clientSource, m.source);
    expect(g.workingDirectory, '');
    expect(runnable, [g.exePath]);
    final got = fs.fileData.keys.where((p) => p.startsWith('/games/Quake3Arena/')).map((p) => p.substring('/games/Quake3Arena/'.length)).toSet();
    // the eight files of the engine archive at the top, the mod in cpma/, the 38 maps in baseq3/
    expect(got, containsAll((zips['cnq3-1.53.zip']!['files']! as List).cast<String>()));
    expect(got, containsAll((zips['cpma-1.53-nomaps.zip']!['files']! as List).cast<String>()));
    expect(got.where((p) => p.startsWith('baseq3/map_') && p.endsWith('.pk3')), hasLength(38));
    expect(got.where((p) => p.startsWith('cpma/')), hasLength(122));
    // nothing but the three archives was asked, each from the address of its spec
    expect(dl.asked.toSet(), byUrl.keys.toSet());
  });

  test('07 J1: the installed CNQ3 and unezQuake join with the arguments of their game', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user')
      ..entries.addAll([
        LibraryEntry(id: 'c3c3c3c3-0000-4000-8000-000000000001')
          ..title = 'Quake 3 Arena'
          ..path = '/mock/games/Quake3Arena'
          ..exePath = '/mock/games/Quake3Arena/cnq3-x64.exe'
          ..clientName = 'CNQ3'
          ..gameKey = 'quake3',
        LibraryEntry(id: 'c3c3c3c3-0000-4000-8000-000000000002')
          ..title = 'QuakeWorld'
          ..path = '/mock/games/QuakeWorld'
          ..exePath = '/mock/games/QuakeWorld/unezquake.exe'
          ..clientName = 'unezQuake'
          ..gameKey = 'quakeworld',
      ]);
    final app = AppLibrary(catalog, lib, fs: fs);
    final ui = _Ui(), launcher = FakeLauncher();
    final join = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: app, windows: true);
    Future<List<String>> args(String game, String folder, int port) async {
      launcher.started.clear();
      final row = ListRow(rec('server', '198.51.100.7', port, game: game).copyWith(folder: folder), query: Endpoint('198.51.100.7', port));
      final out = await join.connect(row);
      expect(out.kind, 'started', reason: '$game $folder: ${ui.asked}');
      return [launcher.started.single.file, ...launcher.started.single.args];
    }

    expect(await args('Quake 3 Arena', 'baseq3', 27960), ['/mock/games/Quake3Arena/cnq3-x64.exe', '+connect', '198.51.100.7:27960']);
    final cpma = await args('Quake 3 Arena', 'cpma', 27961);
    expect(cpma.first, '/mock/games/Quake3Arena/cnq3-x64.exe');
    expect(cpma.join(' '), endsWith('+connect 198.51.100.7:27961'));
    final qw = await args('QuakeWorld', 'qw', 27500);
    expect(qw.first, '/mock/games/QuakeWorld/unezquake.exe');
    expect(qw.join(' '), endsWith('+connect 198.51.100.7:27500'));
    expect(ui.asked, isEmpty);
  });

  test('08 G39a: CNQ3 as shipped gets no offer, an older pin gets the shipped one, never a file of another game', () async {
    final app = library();
    Future<ReleaseAsset> resolve(String s) async => ReleaseAsset(url: 'https://x.test/a', size: 1, sha256: 'b' * 64, release: 'new', name: 'a.zip');
    final cnq3 = app.clientsOf('quake3').firstWhere((m) => m.name == 'CNQ3').source;
    expect(app.shippedSpecs('quake3'), contains(cnq3));
    expect(app.shippedSpecs('quake3').where((s) => s.contains('cpma')), isEmpty);
    expect(await clientOfferFor(cnq3, '', directParts(cnq3)!.$2, app.shippedSpecs('quake3'), resolve), isNull);
    final old = 'url:https://playmorepromode.com/files/cnq3/cnq3-1.52.zip#${'c' * 64}';
    expect((await clientOfferFor(old, '', 'c' * 64, app.shippedSpecs('quake3'), resolve))!.spec, cnq3);
    expect(await clientOfferFor(old, '', 'c' * 64, app.shippedSpecs('quakeworld'), resolve), isNull);
    // ioquake3 of files.ioquake3.org keeps its own pin: the new host adds no second spec of its origin
    final io = app.clientsOf('quake3').first.source;
    expect(await clientOfferFor(io, '', directParts(io)!.$2, app.shippedSpecs('quake3'), resolve), isNull);
  });

  Future<(LibraryEntry, MemLibFs, List<String>, Set<String>)> installWith(InstallPlan plan, String release) async {
    final m = plan.manifest;
    final byUrl = <String, List<int>>{}, assets = <String, ReleaseAsset>{};
    for (final i in [m.client!, ...[for (final t in plan.ticked) plan.extras[t]]]) {
      final name = Uri.parse(i.url).pathSegments.last;
      final body = zipLike(name);
      byUrl['https://dl.example.test/$name'] = body;
      assets[i.spec] = ReleaseAsset(url: 'https://dl.example.test/$name', size: body.length, sha256: sha(body), release: release, name: name);
    }
    final fs = MemLibFs();
    final dl = FakeDl();
    byUrl.forEach(dl.file);
    final runnable = <String>[];
    final env = InstallEnv(
      fs: fs,
      library: Library(fs, '/user'),
      downloader: Downloader(dl),
      resolve: (s) async => assets[s] ?? (throw const DownloadRefused('not in this test')),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      stream: ioChunkInflater,
      newId: () => '00000000-0000-4000-8000-0000000000d4',
      runnable: runnable.add,
    );
    final job = JobState();
    final g = await runInstall(plan, '/games/${plan.folder}', env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(dl.asked.toSet(), byUrl.keys.toSet());
    final root = '/games/${plan.folder}/';
    return (g!, fs, runnable, fs.fileData.keys.where((p) => p.startsWith(root)).map((p) => p.substring(root.length)).toSet());
  }

  test('08 G24e: DeFRaG ticked by hand lands in defrag/ beside CNQ3, without the program of its tools folder', () async {
    final clients = library().clientsOf('quake3').where((m) => m.steamApp == 0).toList();
    final plan = InstallPlan(catalog.byKey('quake3')!, clients, client: clients.indexWhere((m) => m.name == 'CNQ3'));
    plan.tick(plan.extras.indexWhere((e) => e.name.startsWith('Patch data')), false);
    final defrag = plan.extras.indexWhere((e) => e.name == 'DeFRaG 1.91.31');
    expect(plan.ticked.contains(defrag), isFalse);
    plan.tick(defrag, true);
    final (g, _, runnable, got) = await installWith(plan, '1.53');
    expect([g.gameKey, g.clientName, g.exePath], ['quake3', 'CNQ3', '/games/Quake3Arena/cnq3-x64.exe']);
    expect(runnable, [g.exePath]);
    final mod = (zips['defrag_1.91.31.zip']!['files']! as List).cast<String>();
    expect(got.where((p) => p.startsWith('defrag/')).toSet(), {for (final n in mod) if (!n.endsWith('.exe')) n});
    expect(got, isNot(contains('defrag/misc/tools/DemosViewer.exe')));
  });

  test('08 G24f, G25b, G24e: Install Client offers oDFe for Quake 3 as a manual GitHub release link with patch data and DeFRaG extras', () {
    final q3 = library().clientsOf('quake3').where((m) => m.steamApp == 0).toList();
    final plan = InstallPlan(catalog.byKey('quake3')!, q3, client: q3.indexWhere((m) => m.name == 'oDFe'));
    expect(plan.manifest.about, 'Engine of the DeFRaG community. Needs pak0 to pak8 in baseq3, see the patch data');
    expect(plan.folder, 'Quake3Arena');
    expect(plan.extras.map((e) => e.name), ['Patch data pak1 to pak8 (id Software)', 'Quake III Arena on Steam', 'Quake III Arena on GOG', 'DeFRaG 1.91.31']);
    expect([for (final i in plan.ticked) plan.extras[i].name], ['Patch data pak1 to pak8 (id Software)']);
    expect(plan.manifest.client!.manual, isTrue);
    expect(plan.manifest.client!.page, 'https://github.com/Defrag-racing/oDFe/releases');
  });

  test('08 G24f, G24e: installing Quake3e with DeFRaG leaves the pinned engine at the top and the mod in defrag/ beside it', () async {
    final clients = library().clientsOf('quake3').where((m) => m.steamApp == 0).toList();
    final plan = InstallPlan(catalog.byKey('quake3')!, clients, client: clients.indexWhere((m) => m.name == 'Quake3e'));
    expect(plan.manifest.source, 'github:ec-/Quake3e/quake3e-windows-x86_64.zip@2026-10-14#33cc1017bf48de2b1256f74e063387e6e3b8507de309622a0e082c5b9b58279b');
    plan.tick(plan.extras.indexWhere((e) => e.name.startsWith('Patch data')), false);
    plan.tick(plan.extras.indexWhere((e) => e.name == 'DeFRaG 1.91.31'), true);
    final defragMod = (zips['defrag_1.91.31.zip']!['files']! as List).cast<String>();
    final q3eZip = makeZip([('quake3e.x64.exe', const <int>[0x4D, 0x5A, 0, 0], false)]);
    final defragZip = makeZip([for (final f in defragMod) (f, f.endsWith('.exe') ? const <int>[0x4D, 0x5A] : utf8.encode('d'), false)]);
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl()
      ..file('https://dl.example.test/q3e.zip', q3eZip)
      ..file('https://dl.example.test/defrag.zip', defragZip);
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => s == plan.manifest.source
          ? ReleaseAsset(url: 'https://dl.example.test/q3e.zip', size: q3eZip.length, sha256: sha(q3eZip), release: '2026-10-14', name: 'quake3e-windows-x86_64.zip')
          : ReleaseAsset(url: 'https://dl.example.test/defrag.zip', size: defragZip.length, sha256: sha(defragZip), release: '1.91.31', name: 'defrag_1.91.31.zip'),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000099',
    );
    final job = JobState();
    final g = await runInstall(plan, '/games/Quake3Arena', env, job);
    expect(job.problem, isNull, reason: job.text);
    expect([g!.gameKey, g.clientName, g.exePath], ['quake3', 'Quake3e', '/games/Quake3Arena/quake3e.x64.exe']);
    expect(fs.exists('/games/Quake3Arena/defrag/zz-defrag_vm_191.pk3'), isTrue);
    expect(fs.exists('/games/Quake3Arena/defrag/misc/tools/DemosViewer.exe'), isFalse);
  });

  test('07 J1, 08 G24f: the installed oDFe joins with +connect, a DeFRaG server with fs_game defrag', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user')
      ..entries.add(LibraryEntry(id: 'c3c3c3c3-0000-4000-8000-000000000003')
        ..title = 'Quake 3 Arena'
        ..path = '/mock/games/Quake3Arena'
        ..exePath = '/mock/games/Quake3Arena/oDFe.x64.exe'
        ..clientName = 'oDFe'
        ..gameKey = 'quake3');
    final app = AppLibrary(catalog, lib, fs: fs);
    final ui = _Ui(), launcher = FakeLauncher();
    final join = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: app, windows: true);
    Future<List<String>> args(String folder, int port) async {
      launcher.started.clear();
      final row = ListRow(rec('server', '198.51.100.8', port, game: 'Quake 3 Arena').copyWith(folder: folder), query: Endpoint('198.51.100.8', port));
      final out = await join.connect(row);
      expect(out.kind, 'started', reason: '$folder: ${ui.asked}');
      return [launcher.started.single.file, ...launcher.started.single.args];
    }

    expect(await args('baseq3', 27960), ['/mock/games/Quake3Arena/oDFe.x64.exe', '+connect', '198.51.100.8:27960']);
    final df = await args('defrag', 27961);
    expect(df.first, '/mock/games/Quake3Arena/oDFe.x64.exe');
    expect(df.join(' '), endsWith('+connect 198.51.100.8:27961'));
    expect(ui.asked, isEmpty);
  });

  test('08 G24f, G38: an older pinned Quake3e is offered the newer shipped pin, never a client of another origin', () async {
    final app = library();
    final q3e = app.clientsOf('quake3').firstWhere((m) => m.name == 'Quake3e').source;
    expect(app.shippedSpecs('quake3'), contains(q3e));
    Future<ReleaseAsset> resolve(String s) async => ReleaseAsset(url: 'https://x.test/a', size: 1, sha256: 'b' * 64, release: '2026-10-14', name: 'quake3e-windows-x86_64.zip');
    expect(await clientOfferFor(q3e, '2026-10-14', '33cc1017bf48de2b1256f74e063387e6e3b8507de309622a0e082c5b9b58279b', app.shippedSpecs('quake3'), resolve), isNull);
    final oldQ3e = 'github:ec-/Quake3e/quake3e-windows-x86_64.zip@2025-10-14#${'c' * 64}';
    expect((await clientOfferFor(oldQ3e, '2025-10-14', 'c' * 64, app.shippedSpecs('quake3'), resolve))!.spec, q3e);
    for (final m in app.clientsOf('quake3').where((m) => m.name != 'Quake3e' && m.source.isNotEmpty)) {
      expect(specOrigin(m.source), isNot(specOrigin(q3e)), reason: m.name);
    }
  });

  test('08 G24d: Install Client of Quake Live links ioquakezero as a manual GitHub release download', () {
    final app = library();
    final ql = app.clientsOf('quakelive').where((m) => m.steamApp == 0).toList();
    expect(ql.map((m) => m.name), ['ioquakezero']);
    final plan = InstallPlan(catalog.byKey('quakelive')!, ql);
    expect([plan.manifest.about, plan.extras.length, plan.manifest.available], ['Open source Quake Live engine of Quake Club', 1, false]);
    expect(plan.manifest.client!.manual, isTrue);
    expect(plan.manifest.client!.page, 'https://github.com/foressssst/quakezero/releases');
    expect(plan.chosen, isEmpty);
    final clientRow = plan.rows().firstWhere((r) => r.kind == 'client');
    expect(clientRow.size, 'manual');
    expect(clientRow.page, 'https://github.com/foressssst/quakezero/releases');
  });

  test('07 J1: the installed ioquakezero joins a Quake Live server with +connect', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user')
      ..entries.add(LibraryEntry(id: 'd4d4d4d4-0000-4000-8000-000000000001')
        ..title = 'Quake Live'
        ..path = '/mock/games/QuakeLive'
        ..exePath = '/mock/games/QuakeLive/bin/ioquakelive.x86_64.exe'
        ..clientName = 'ioquakezero'
        ..gameKey = 'quakelive');
    final app = AppLibrary(catalog, lib, fs: fs);
    final ui = _Ui(), launcher = FakeLauncher();
    final join = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: app, windows: true);
    final row = ListRow(rec('server', '198.51.100.9', 27960, game: 'Quake Live').copyWith(folder: 'baseq3'), query: const Endpoint('198.51.100.9', 27960));
    final out = await join.connect(row);
    expect(out.kind, 'started', reason: '${ui.asked}');
    expect([launcher.started.single.file, ...launcher.started.single.args], ['/mock/games/QuakeLive/bin/ioquakelive.x86_64.exe', '+connect', '198.51.100.9:27960']);
    expect(ui.asked, isEmpty);
  });
}
