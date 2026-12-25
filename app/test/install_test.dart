// Games dialogs logic (08 GD3, GD5, GD8, GD11, G5, G7, G29 to G34, G40): install plan, staged install against a fake
// transport (nothing leaves this computer), move library, duplicate, new game. Every case fails first when its rule breaks.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart' show duplicateEntry;
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/new_game.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/dialog_old.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart' show showTextDialog;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_core/io.dart' show lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'install_old_look_test.dart' show host;
import 'library_test.dart' show library;
import 'px2003_test.dart' show loadFaces;
import 'support.dart';

Uint8List makeZip(List<(String, List<int>, bool)> files) {
  final out = BytesBuilder(), cd = BytesBuilder();
  for (final (name, data, deflate) in files) {
    final packed = deflate ? ZLibCodec(raw: true).encode(data) : data;
    final nb = utf8.encode(name);
    final off = out.length;
    final h = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(8, deflate ? 8 : 0, Endian.little)
      ..setUint32(18, packed.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, nb.length, Endian.little);
    out
      ..add(h.buffer.asUint8List())
      ..add(nb)
      ..add(packed);
    final c = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(10, deflate ? 8 : 0, Endian.little)
      ..setUint32(20, packed.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, nb.length, Endian.little)
      ..setUint32(42, off, Endian.little);
    cd
      ..add(c.buffer.asUint8List())
      ..add(nb);
  }
  final cdBytes = cd.takeBytes();
  final e = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, files.length, Endian.little)
    ..setUint16(10, files.length, Endian.little)
    ..setUint32(12, cdBytes.length, Endian.little)
    ..setUint32(16, out.length, Endian.little);
  out
    ..add(cdBytes)
    ..add(e.buffer.asUint8List());
  return out.takeBytes();
}

/// HTTP from a table (urls on made-up hosts); redirects as answers with a location.
class FakeDl implements DownloadTransport {
  final Map<String, DownloadResponse Function()> routes = {};
  final List<String> asked = [];

  void file(String url, List<int> body, {int? length}) =>
      routes[url] = () => DownloadResponse(200, {'content-length': '${length ?? body.length}'}, Stream.value(body));

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    asked.add(url);
    return routes[url]?.call();
  }
}

String sha(List<int> b) => sha256Hex(Uint8List.fromList(b));

final String ezSpec = library().clientsOf('quakeworld').first.source;
const String hudSpec = 'github:nQuake/distfiles/non-gpl.zip';
const String texSpec = 'github:nQuake/distfiles/textures.zip';

({InstallPlan plan, InstallEnv env, FakeDl dl, MemLibFs fs, Library lib, Map<String, ReleaseAsset> assets}) setup({bool badSum = false}) {
  final app = library();
  final d = catalog.byKey('quakeworld')!;
  final ezBase = app.clientsOf('quakeworld').first;
  final ezWithExtras = ClientManifest()
    ..game = ezBase.game
    ..games = ezBase.games
    ..name = ezBase.name
    ..exe = ezBase.exe
    ..presetFile = ezBase.presetFile
    ..fallbackFile = ezBase.fallbackFile
    ..fallbackUnless = ezBase.fallbackUnless
    ..preset.addAll(ezBase.preset)
    ..items.addAll([
      ezBase.client!,
      ClientItem(name: 'HUDs and skins', url: 'https://github.com/nQuake/distfiles/releases/latest/download/non-gpl.zip', spec: hudSpec, group: 'Add-ons'),
      ClientItem(name: 'Textures', url: 'https://github.com/nQuake/distfiles/releases/latest/download/textures.zip', spec: texSpec, group: 'Add-ons'),
    ]);
  final plan = InstallPlan(d, [ezWithExtras]);
  final fs = MemLibFs();
  final lib = Library(fs, '/user');
  final dl = FakeDl();
  final client = makeZip([('ezquake.exe', [0x4D, 0x5A, 1, 2, 3], false), ('ezquake/configs/a.cfg', utf8.encode('bind'), true)]);
  final hud = makeZip([('ezquake/hud/x.txt', utf8.encode('hud'), true), ('evil.exe', [0x4D, 0x5A], false)]);
  final assets = <String, ReleaseAsset>{
    ezSpec: ReleaseAsset(url: 'https://dl.example.test/ez.zip', size: client.length, sha256: badSum ? 'ab' * 32 : sha(client), release: 'v3.6.5', name: 'ezQuake-windows-x64.zip'),
    hudSpec: ReleaseAsset(url: 'https://dl.example.test/gpl.zip', size: hud.length, sha256: sha(hud), release: 'v1', name: 'gpl.zip'),
  };
  // the client answers after one redirect (G29: at most 5, https only)
  dl.routes['https://dl.example.test/ez.zip'] = () => DownloadResponse(302, {'location': 'https://cdn.example.test/ez.zip'}, const Stream.empty());
  dl.file('https://cdn.example.test/ez.zip', client);
  dl.file('https://dl.example.test/gpl.zip', hud);
  var n = 0;
  final env = InstallEnv(
    fs: fs,
    library: lib,
    downloader: Downloader(dl),
    resolve: (s) async => assets[s] ?? (throw const DownloadRefused('The release has no file textures.zip.')),
    downloadDir: '/user/downloads',
    inflate: lanInflate,
    newId: () => '00000000-0000-4000-8000-00000000000${n++}',
  );
  plan.ticked
    ..clear()
    ..add(plan.extras.indexWhere((e) => e.spec == hudSpec));
  return (plan: plan, env: env, dl: dl, fs: fs, lib: lib, assets: assets);
}

void main() {
  test('GD5 options: client choice, add-ons and game data in groups, the defaults ticked, sizes after the lookup', () async {
    final app = library();
    final qwPlan = InstallPlan(catalog.byKey('quakeworld')!, app.clientsOf('quakeworld'));
    final qwRows = qwPlan.rows();
    expect([for (final r in qwRows) if (r.kind == 'heading') r.text], ['CLIENT', 'QUAKE DATA']);
    expect([for (final r in qwRows) if (r.kind == 'client') '${r.text}:${r.checked}'], ['ezQuake:true', 'nQuake:false', 'unezQuake:false']);
    expect(qwRows.where((r) => r.kind == 'note').first.text, 'Looking up the newest release ...');

    final plan = InstallPlan(catalog.byKey('quake3')!, app.clientsOf('quake3'));
    final rows = plan.rows();
    expect([for (final r in rows) if (r.kind == 'heading') r.text], ['CLIENT', 'GAME DATA', 'DEFRAG']);
    final ticked = [for (final r in rows) if (r.kind == 'extra' && r.checked) r.text];
    expect(ticked, ['Patch data pak1 to pak8 (id Software)']);
    plan.tick(plan.extras.indexWhere((e) => e.name.startsWith('DeFRaG')), true);
    expect(plan.downloadLine(), 'Download: reading the sizes from the releases ...');
    expect(headingText('Install to', ''), 'INSTALL TO:');
    await plan.lookUp((s) async => ReleaseAsset(url: 'https://x.test/$s', size: 3 << 20, sha256: 'a' * 64, release: 'v1', name: 'f.zip', published: '2026-01-02'), diskOf: (_, a) async => a.size * 2);
    expect(plan.downloadLine(), 'Download: ${formatSize(9 << 20)}');
    // a dead link makes its row unavailable and unticked
    await plan.lookUp((s) async => s.contains('defrag') ? throw const DownloadRefused('gone') : ReleaseAsset(url: 'https://x.test/', size: 1, sha256: 'a' * 64, name: 'f.zip'));
    final dead = plan.rows().firstWhere((r) => r.text.startsWith('DeFRaG'));
    expect((dead.checked, dead.enabled, dead.size), (false, false, 'not available'));
  });

  test('GD5 another client brings its own extras, ticks reset to its defaults', () {
    final plan = InstallPlan(catalog.byKey('quake3')!, library().clientsOf('quake3'));
    plan.tick(plan.extras.indexWhere((e) => e.name.startsWith('DeFRaG')), true);
    plan.chooseClient(2);
    expect(plan.manifest.name, 'CNQ3');
    expect([for (final e in plan.extras) e.name], contains('CPMA 1.53'));
    expect(plan.chosen.map((e) => e.name), isNot(contains('DeFRaG 1.91.31')));
  });

  test('G29 to G34: the client and a ticked extra downloaded, checked, staged and moved in; marker and entry written', () async {
    final s = setup();
    final job = JobState();
    final g = await runInstall(s.plan, '/games/QuakeWorld', s.env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(g, isNotNull);
    expect(s.fs.exists('/games/QuakeWorld/ezquake.exe'), isTrue);
    expect(s.fs.exists('/games/QuakeWorld/ezquake/hud/x.txt'), isTrue);
    // an extra never brings a program (G32)
    expect(s.fs.exists('/games/QuakeWorld/evil.exe'), isFalse);
    expect(utf8.decode(s.fs.read('/games/QuakeWorld/$gameMarker', max: 100)!), 'quakeworld');
    expect(s.dl.asked, contains('https://cdn.example.test/ez.zip'));
    expect((g!.incomplete, g.exePath, g.clientSource, g.clientRelease, g.clientSha), (false, '/games/QuakeWorld/ezquake.exe', ezSpec, 'v3.6.5', s.assets[ezSpec]!.sha256));
    expect(s.lib.entries.single.id, g.id);
    expect(job.log.map((l) => l.text), containsAll(<String>['SHA-256 checked: ok', 'Installed.', 'Source: official release']));
    expect(s.fs.files('/user/downloads'), isEmpty);
    expect(job.status, 'Installed.');
  });

  test('GD8b the log names the source and each download while it runs, not only at the end', () async {
    final s = setup();
    final job = JobState();
    List<String>? whileDownloading;
    job.addListener(() {
      if (whileDownloading == null && job.status.startsWith('Downloading')) {
        whileDownloading = [for (final l in job.log) l.text];
      }
    });
    await runInstall(s.plan, '/games/QuakeWorld', s.env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(whileDownloading, isNotNull);
    expect(whileDownloading, contains('Source: official release'));
    final host = Uri.parse(s.assets[ezSpec]!.url).host;
    expect(whileDownloading!.any((l) => l.startsWith('Downloading ezQuake (') && l.endsWith('from $host')), isTrue,
        reason: '$whileDownloading');
    expect(job.log.last.text, 'Installed.');
  });

  test('G29: a checksum that differs stops the install; nothing is moved in, no ghost entry or empty folder stays', () async {
    final s = setup(badSum: true);
    final job = JobState();
    final g = await runInstall(s.plan, '/games/QuakeWorld', s.env, job);
    expect(g, isNull);
    expect(job.problem, contains('differs from the announced one'));
    expect(job.log.last.error, isTrue);
    expect(s.fs.exists('/games/QuakeWorld/ezquake.exe'), isFalse);
    expect(s.fs.dirExists('/games/QuakeWorld.part'), isFalse);
    expect(s.fs.dirExists('/games/QuakeWorld'), isFalse);
    expect(s.lib.entries, isEmpty);
    expect(s.lib.lostFolders('/games'), isEmpty);
  });

  test('a failed resolve or cancel before commit rolls back the ghost entry and marker without touching existing files', () async {
    // Failed resolve on a fresh folder removes entry and empty folder
    final s = setup();
    final failEnv = InstallEnv(
      fs: s.fs,
      library: s.lib,
      downloader: Downloader(s.dl),
      resolve: (_) async => throw const DownloadRefused('GitHub answered 301.'),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000010',
    );
    final job = JobState();
    expect(await runInstall(s.plan, '/games/QuakeWorld', failEnv, job), isNull);
    expect(job.problem, 'GitHub answered 301.');
    expect(s.lib.entries, isEmpty);
    expect(s.fs.dirExists('/games/QuakeWorld'), isFalse);
    expect(s.lib.lostFolders('/games'), isEmpty);

    // Failed open-folder install leaves existing user files untouched
    final s2 = setup();
    s2.plan.manifest.openFolder = true;
    s2.fs.put('/games/QuakeWorld/id1/pak0.pak', [1, 2, 3]);
    final failEnv2 = InstallEnv(
      fs: s2.fs,
      library: s2.lib,
      downloader: Downloader(s2.dl),
      resolve: (_) async => throw const DownloadRefused('GitHub does not answer.'),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000011',
    );
    expect(await runInstall(s2.plan, '/games/QuakeWorld', failEnv2, JobState()), isNull);
    expect(s2.lib.entries, isEmpty);
    expect(s2.fs.exists('/games/QuakeWorld/id1/pak0.pak'), isTrue);
    expect(s2.fs.exists('/games/QuakeWorld/$gameMarker'), isFalse);
  });

  test('library entry and marker are deferred until commit: invisible during EULA/download and absent on cancel or unpack error', () async {
    // 1) During EULA and when EULA is declined: zero entry, zero folder/marker
    final s1 = setup();
    final eulaClient = ClientManifest()
      ..game = 'quakeworld'
      ..games = const ['quakeworld']
      ..name = 'ezQuake'
      ..exe = 'ezquake.exe'
      ..items.add(ClientItem(name: 'ezQuake', spec: ezSpec, required: true, eula: 'https://github.com/example/eula'));
    final plan1 = InstallPlan(catalog.byKey('quakeworld')!, [eulaClient]);
    var entriesDuringEula = -1;
    var dirDuringEula = true;
    final env1 = InstallEnv(
      fs: s1.fs,
      library: s1.lib,
      downloader: Downloader(s1.dl),
      resolve: (spec) async => s1.assets[spec]!,
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000020',
      eula: (_) async {
        entriesDuringEula = s1.lib.entries.length;
        dirDuringEula = s1.fs.dirExists('/games/QuakeWorld');
        return false;
      },
    );
    expect(await runInstall(plan1, '/games/QuakeWorld', env1, JobState()), isNull);
    expect((entriesDuringEula, dirDuringEula), (0, false));
    expect((s1.lib.entries.length, s1.fs.dirExists('/games/QuakeWorld')), (0, false));

    // 2) While downloading and when cancelled mid-download: zero entry, zero folder/marker
    final s2 = setup();
    s2.plan.ticked.clear();
    final gate = Completer<void>();
    final orig = s2.dl.routes['https://cdn.example.test/ez.zip']!;
    s2.dl.routes['https://cdn.example.test/ez.zip'] = () {
      final r = orig();
      return DownloadResponse(r.status, r.headers, Stream<void>.fromFuture(gate.future).asyncExpand((_) => r.body));
    };
    final job2 = JobState();
    final running = runInstall(s2.plan, '/games/QuakeWorld', s2.env, job2);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(s2.lib.entries, isEmpty, reason: 'must not appear in MY GAMES while downloading');
    expect(s2.fs.dirExists('/games/QuakeWorld'), isFalse, reason: 'must not write folder/marker while downloading');
    job2.cancel();
    gate.complete();
    expect(await running, isNull);
    expect((s2.lib.entries.length, s2.fs.dirExists('/games/QuakeWorld'), s2.lib.lostFolders('/games').length), (0, false, 0));

    // 3) Failure during unpack (corrupt zip): zero entry, zero folder/marker
    final s3 = setup();
    s3.plan.ticked.clear();
    final corrupt = utf8.encode('not-a-valid-zip');
    s3.assets[ezSpec] = ReleaseAsset(url: 'https://dl.example.test/bad.zip', size: corrupt.length, sha256: sha(corrupt), release: 'v1', name: 'bad.zip');
    s3.dl.file('https://dl.example.test/bad.zip', corrupt);
    final job3 = JobState();
    expect(await runInstall(s3.plan, '/games/QuakeWorld', s3.env, job3), isNull);
    expect((s3.lib.entries.length, s3.fs.dirExists('/games/QuakeWorld'), s3.fs.dirExists('/games/QuakeWorld.part'), s3.lib.lostFolders('/games').length), (0, false, false, 0));
  });

  test('G31: a folder with foreign files is refused before anything is downloaded', () async {
    final s = setup();
    s.fs.put('/games/QuakeWorld/mine.txt', utf8.encode('x'));
    final job = JobState();
    expect(await runInstall(s.plan, '/games/QuakeWorld', s.env, job), isNull);
    expect(job.problem, 'The folder QuakeWorld already has other files. Choose another folder.');
    expect(s.dl.asked, isEmpty);
    expect(s.lib.entries, isEmpty);
  });

  test('GD8: an extra without its release file is logged red and skipped, the install goes on', () async {
    final s = setup();
    s.plan.ticked.add(s.plan.extras.indexWhere((e) => e.spec == texSpec));
    final job = JobState();
    expect(await runInstall(s.plan, '/games/QuakeWorld', s.env, job), isNotNull);
    expect(job.log.where((l) => l.error).map((l) => l.text), ['Textures: The release has no file textures.zip.', '  (skipping)']);
  });

  test('GD8 Cancel stops the install and cleans up the ghost entry', () async {
    final s = setup();
    final job = JobState()..cancel();
    expect(await runInstall(s.plan, '/games/QuakeWorld', s.env, job), isNull);
    expect(job.problem, 'Cancelled.');
    expect(s.fs.exists('/games/QuakeWorld/ezquake.exe'), isFalse);
    expect(s.fs.dirExists('/games/QuakeWorld'), isFalse);
    expect(s.lib.entries, isEmpty);
  });

  test('G40 Update to X: the newer client installed over the folder, the user\'s own files stay', () async {
    final s = setup();
    final g = (await runInstall(s.plan, '/games/QuakeWorld', s.env, JobState()))!;
    s.fs.put('/games/QuakeWorld/qw/mine.cfg', utf8.encode('own'));
    final newer = makeZip([('ezquake.exe', [0x4D, 0x5A, 9], false)]);
    final spec = ezSpec;
    final a = ReleaseAsset(url: 'https://dl.example.test/ez2.zip', size: newer.length, sha256: sha(newer), release: 'v3.7', name: 'ez.zip');
    s.dl.file('https://dl.example.test/ez2.zip', newer);
    final up = InstallPlan(catalog.byKey('quakeworld')!, library().clientsOf('quakeworld'), update: ClientOffer(spec, a))..ticked.clear();
    up.assets[spec] = a;
    final job = JobState();
    expect(await runInstall(up, '/games/QuakeWorld', s.env, job, existing: g), isNotNull, reason: job.text);
    expect(s.fs.read('/games/QuakeWorld/ezquake.exe', max: 10), [0x4D, 0x5A, 9]);
    expect(s.fs.exists('/games/QuakeWorld/qw/mine.cfg'), isTrue);
    expect((s.lib.entries.length, g.clientRelease), (1, 'v3.7'));
  });

  test('G5 Move library: only marked games move, the place checked first, paths follow', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    fs
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/ezquake.exe', [1, 2, 3])
      ..put('/other/Q3/quake3.exe', [4]);
    lib.entries.addAll([
      LibraryEntry(id: 'a')
        ..title = 'QuakeWorld'
        ..path = '/games/QW'
        ..exePath = '/games/QW/ezquake.exe',
      LibraryEntry(id: 'b')
        ..title = 'Quake 3 Arena'
        ..path = '/other/Q3'
        ..exePath = '/other/Q3/quake3.exe'
        ..manual = true,
    ]);
    expect(movableGames(lib).map((e) => e.id), ['a']);
    expect(checkMove(lib, ''), 'Please choose a folder.');
    expect(checkMove(lib, '/games/QW/sub'), 'The new folder is inside the game folder of QuakeWorld.');
    final job = JobState();
    expect(await moveLibraryTo(lib, '/new', job), isNull);
    expect(fs.read('/new/QW/ezquake.exe', max: 10), [1, 2, 3]);
    expect(fs.dirExists('/games/QW'), isFalse);
    expect((lib.byId('a')!.path, lib.byId('a')!.exePath, lib.byId('b')!.path), ('/new/QW', '/new/QW/ezquake.exe', '/other/Q3'));
    expect(job.done, isTrue);
  });

  test('G3 an install into a folder that had files already (open-folder) leaves no marker: Uninstall never deletes that folder', () async {
    final s = setup();
    s.plan.manifest.openFolder = true;
    s.fs.put('/games/QuakeWorld/id1/pak1.pak', [7, 7]);
    final job = JobState();
    final g = await runInstall(s.plan, '/games/QuakeWorld', s.env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(s.fs.exists('/games/QuakeWorld/ezquake.exe'), isTrue);
    expect(s.fs.exists('/games/QuakeWorld/$gameMarker'), isFalse);
    expect(job.text, contains('Uninstall will not delete'));
    expect(uninstalls(s.lib, g!), isFalse);
    expect(s.lib.uninstall(g.id), isNull);
    expect(s.fs.read('/games/QuakeWorld/id1/pak1.pak', max: 10), [7, 7]);

    // a new folder is reHLSW's own, open-folder or not
    final n = setup();
    n.plan.manifest.openFolder = true;
    final own = await runInstall(n.plan, '/games/QuakeWorld', n.env, JobState());
    expect((n.fs.exists('/games/QuakeWorld/$gameMarker'), uninstalls(n.lib, own!)), (true, true));
  });

  test('G5 move keeps empty folders; a tree deeper than the walk moves nothing', () async {
    final fs = MemLibFs()
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/id1/pak0.pak', [1])
      ..mkdirs('/games/QW/qw/screenshots');
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/QW');
    expect(await moveLibraryTo(lib, '/new', JobState()), isNull);
    expect((fs.dirExists('/new/QW/qw/screenshots'), fs.exists('/new/QW/id1/pak0.pak'), fs.dirExists('/games/QW')), (true, true, false));

    final deep = MemLibFs()..put('/games/D/$gameMarker', utf8.encode('quakeworld'));
    deep.put('/games/D/${List.filled(70, 'x').join('/')}/f.bin', [1]);
    final lib2 = Library(deep, '/user')..entries.add(LibraryEntry(id: 'd')..path = '/games/D');
    final job = JobState();
    expect(await moveLibraryTo(lib2, '/new', job), contains('too deep'));
    expect((deep.dirExists('/games/D'), deep.dirExists('/new/D'), lib2.byId('d')!.path), (true, false, '/games/D'));
    expect(job.problem, contains('too deep'));
  });

  test('G5 move preserves verified dest and saves updated paths when deleting old src fails', () async {
    final fs = _FailDeleteTreeFs('/games/QW')
      ..put('/games/QW/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QW/ezquake.exe', [1, 2, 3, 4])
      ..put('/games/QW/id1/pak0.pak', [5, 6, 7]);
    final lib = Library(fs, '/user')
      ..entries.add(
        LibraryEntry(id: 'a')
          ..title = 'QuakeWorld'
          ..path = '/games/QW'
          ..exePath = '/games/QW/ezquake.exe',
      );
    final job = JobState();
    expect(await moveLibraryTo(lib, '/new', job), isNull);
    // Verified dest copy MUST NOT be deleted when src cleanup throws!
    expect(fs.read('/new/QW/ezquake.exe', max: 10), [1, 2, 3, 4]);
    expect(fs.read('/new/QW/id1/pak0.pak', max: 10), [5, 6, 7]);
    expect(lib.byId('a')!.path, '/new/QW');
    expect(lib.byId('a')!.exePath, '/new/QW/ezquake.exe');
    expect(job.log.any((l) => l.error && l.text.contains('could not be removed')), isTrue);
  });

  test('G7 Duplicate: same program and options, title + (copy), a new id', () {
    final lib = Library(MemLibFs(), '/user');
    final e = LibraryEntry(id: '11111111-2222-4333-8444-555555555555')
      ..title = 'Half-Life'
      ..exePath = r'C:\HL\hl.exe'
      ..launchOptions = '-game dod';
    lib.entries.add(e);
    final c = duplicateEntry(lib, e, '11111111-2222-4333-8444-666666666666');
    expect((c.id, c.title, c.exePath, c.launchOptions, lib.entries.length), ('11111111-2222-4333-8444-666666666666', 'Half-Life (copy)', r'C:\HL\hl.exe', '-game dod', 2));
    expect(e.title, 'Half-Life');
  });

  test('G2, G3: only a folder with the marker is uninstalled; a hand added game only leaves the list', () {
    final fs = MemLibFs()..put('/games/QuakeWorld/$gameMarker', utf8.encode('quakeworld'));
    final lib = Library(fs, '/user');
    final mine = LibraryEntry(id: 'a')..path = '/games/QuakeWorld';
    final hand = LibraryEntry(id: 'b')
      ..path = '/other/Q3'
      ..manual = true;
    expect((uninstalls(lib, mine), uninstalls(lib, hand)), (true, false));
  });

  test('GD3 New game: checked fields, a readable key, the block for games_user.yml', () {
    String? why(String name, {int fam = 0, int type = 0, String masters = '', String extra = '', String ports = '27015', String join = '+connect <ADDRPORT>'}) =>
        newGameDef(catalog, name: name, family: fam, masterType: type, masters: masters, extra: extra, ports: ports, join: join).$2;
    expect(why(''), 'Please enter a name.');
    expect(why('Quake 3 Arena'), 'A game with this name already exists.');
    expect(why('My Mod', ports: '0'), 'Ports: up to 4 numbers between 1 and 65535.');
    expect(why('My Mod', join: '+connect'), 'Join arguments must contain <ADDRPORT> (or <IP>).');
    expect(why('My Mod', fam: 1), 'Enter at least one master server as host/port/protocol.');
    expect(why('My Mod', type: 1, extra: 'abc'), 'Steam AppID: digits only.');
    final (g, err) = newGameDef(catalog, name: 'My Q3 Mod', family: 1, masterType: 0, masters: 'master.example.org/27950/68', extra: '', ports: '27960', join: '+connect <ADDRPORT>');
    expect(err, isNull);
    expect((g!.key, g.family, g.onlineSource, g.lanPorts.join(',')), ('myq3mod', 'q3', 'dp:master.example.org/27950/68', '27960'));
    final text = upsertGameText('', g).text!;
    expect(text, contains('games:\n  myq3mod:\n    title: My Q3 Mod'));
    // 01 rule 31: a new key is no old key (an old key is read as today's game: "TF2" would become Team Fortress 2)
    for (final n in ['TF2', 'CSS', 'Q3']) {
      final (o, _) = newGameDef(catalog, name: n, family: 0, masterType: 0, masters: '', extra: '', ports: '27015', join: '+connect <ADDRPORT>');
      expect(GameKeys.validNew(o!.key), isTrue, reason: '$n gave ${o.key}');
      expect(GameKeys.norm(o.key), o.key);
    }
  });

  test('GD3 New game: games_user.yml is replaced whole (temporary file, then move), never cut by a failed write', () {
    final (g, _) = newGameDef(catalog, name: 'My Q3 Mod', family: 1, masterType: 0, masters: 'master.example.org/27950/68', extra: '', ports: '27960', join: '+connect <ADDRPORT>');
    final fs = _TornFs()..files['/data/games_user.yml'] = Uint8List.fromList(utf8.encode('games:\n  old:\n    title: Old\n'));
    expect(addUserGame(fs, '/data', g!), isNull);
    expect(fs.direct, isEmpty, reason: 'the file itself is never written in place');
    expect(utf8.decode(fs.files['/data/games_user.yml']!), allOf(contains('old:'), contains('myq3mod:')));
    // a write that fails half way leaves the old file as it was
    final before = utf8.decode(fs.files['/data/games_user.yml']!);
    fs.failWrites = true;
    final (g2, _) = newGameDef(catalog, name: 'Other Mod', family: 1, masterType: 0, masters: 'master.example.org/27950/68', extra: '', ports: '27961', join: '+connect <ADDRPORT>');
    expect(addUserGame(fs, '/data', g2!), isNotNull);
    expect(utf8.decode(fs.files['/data/games_user.yml']!), before);
    fs
      ..failWrites = false
      ..files['/data/games_user.yml'] = Uint8List(4 * 1024 * 1024 + 1);
    expect(addUserGame(fs, '/data', g2), 'games_user.yml is larger than 4 MB.');
    // a file that is there but cannot be read (locked) is never replaced by the new game alone
    const old = 'games:\n  old:\n    title: Old\n';
    fs
      ..files['/data/games_user.yml'] = Uint8List.fromList(utf8.encode(old))
      ..failReads = true;
    expect(addUserGame(fs, '/data', g2), isNotNull);
    expect(utf8.decode(fs.files['/data/games_user.yml']!), old);
  });

  test('formatTransferRate and formatDownloadProgress use plain B/KB/MB/GB units', () {
    const kb = 1024;
    const mb = 1 << 20;
    const gb = 1 << 30;
    expect(formatTransferRate(0), '0 B/s');
    expect(formatTransferRate(-5), '0 B/s');
    expect(formatTransferRate(double.nan), '0 B/s');
    expect(formatTransferRate(double.infinity), '0 B/s');
    expect(formatTransferRate(512), '512 B/s');
    expect(formatTransferRate(128 * kb.toDouble()), '128 KB/s');
    expect(formatTransferRate(8.2 * mb), '8.2 MB/s');
    expect(formatTransferRate(1.5 * gb), '1.5 GB/s');

    expect(formatDownloadProgress((12.4 * mb).round(), 45 * mb, bytesPerSecond: 8.2 * mb), '12.4 / 45.0 MB (8.2 MB/s)');
    expect(formatDownloadProgress((1.2 * mb).round(), 45 * mb), '1.2 / 45.0 MB');
    expect(formatDownloadProgress(256 * kb, 512 * kb, bytesPerSecond: 128 * kb.toDouble()), '256 / 512 KB (128 KB/s)');
    expect(formatDownloadProgress((1.25 * gb).round(), (1.5 * gb).round(), bytesPerSecond: 12.5 * mb), '1.25 / 1.50 GB (12.5 MB/s)');
    expect(formatDownloadProgress(120, 512, bytesPerSecond: 500), '120 / 512 B (500 B/s)');
    expect(formatDownloadProgress((12.4 * mb).round(), 0, bytesPerSecond: 8.2 * mb), '12.4 MB (8.2 MB/s)');
    expect(formatDownloadProgress(512 * kb, 0), '512 KB');
  });

  test('TransferMeter throttles updates, waits for rate to settle, smooths over rolling window, and emits first and last chunk', () {
    const mb = 1 << 20;
    var now = 1000;
    final meter = TransferMeter(nowMs: () => now);
    const total = 45 * mb;

    // First chunk emits immediately without a transfer rate.
    final first = meter.record(1 * mb, total: total);
    expect(first, isNotNull);
    expect(first!.bytesPerSecond, isNull);
    expect(first.detail, '1.0 / 45.0 MB');

    // Chunks inside the 200 ms throttle interval are skipped.
    now = 1050;
    expect(meter.record(2 * mb, total: total), isNull);

    // At 200 ms elapsed (< 250 ms min settle), emits bytes without rate.
    now = 1200;
    final early = meter.record(3 * mb, total: total);
    expect(early, isNotNull);
    expect(early!.bytesPerSecond, isNull);
    expect(early.detail, '3.0 / 45.0 MB');

    // At 400 ms elapsed (>= 250 ms), rate settles to (5 - 1) MB / 0.4 s = 10.0 MB/s.
    now = 1400;
    final settled = meter.record(5 * mb, total: total);
    expect(settled, isNotNull);
    expect(settled!.detail, '5.0 / 45.0 MB (10.0 MB/s)');

    // Constant 10 MB/s for 2 seconds stays at 10.0 MB/s.
    for (var step = 1; step <= 10; step++) {
      now = 1400 + step * 200;
      meter.record((5 + step * 2) * mb, total: total);
    }
    // Rate drops to 2 MB/s over the next 2 seconds (25 MB -> 29 MB).
    ({String detail, double? bytesPerSecond})? lastWindow;
    for (var step = 1; step <= 10; step++) {
      now = 3400 + step * 200;
      lastWindow = meter.record((25 * mb) + step * (400 * 1024) + (step * 19456), total: total);
    }
    expect(lastWindow, isNotNull);
    expect(lastWindow!.bytesPerSecond!, closeTo(2.0 * mb, 0.2 * mb));

    // Final chunk emits immediately even within the throttle window.
    now += 20;
    final done = meter.record(total, total: total);
    expect(done, isNotNull);
    expect(done!.detail, startsWith('45.0 / 45.0 MB ('));
  });

  test('runInstall updates job.detail with live transfer progress and clears it after download', () async {
    final s = setup();
    final chunked = makeZip([('ezquake.exe', List<int>.filled(60000, 0x41), false)]);
    final a = ReleaseAsset(
      url: 'https://dl.example.test/chunked.zip',
      size: chunked.length,
      sha256: sha(chunked),
      release: 'v3.6.5',
      name: 'ezQuake-windows-x64.zip',
    );
    s.assets[ezSpec] = a;
    var clock = 0;
    s.dl.routes['https://dl.example.test/chunked.zip'] = () => DownloadResponse(
      200,
      {'content-length': '${chunked.length}'},
      Stream<List<int>>.fromIterable(<List<int>>[
        chunked.sublist(0, 10000),
        chunked.sublist(10000, 35000),
        chunked.sublist(35000),
      ]).map((c) {
        clock += 300;
        return c;
      }),
    );
    s.plan.ticked.clear();
    final env = InstallEnv(
      fs: s.fs,
      library: s.lib,
      downloader: Downloader(s.dl),
      resolve: (spec) async => s.assets[spec]!,
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000099',
      clockMs: () => clock,
    );
    final details = <String>[];
    final job = JobState();
    job.addListener(() {
      if (job.detail.isNotEmpty) {
        details.add(job.detail);
      }
    });
    final g = await runInstall(s.plan, '/games/QuakeWorld', env, job);
    expect(g, isNotNull, reason: job.text);
    expect(details, isNotEmpty);
    expect(details.first, endsWith(' KB'));
    expect(details.any((d) => d.contains('KB/s)')), isTrue, reason: '$details');
    expect(job.detail, isEmpty);
    expect(job.status, 'Installed.');
  });

  test('shared extra cache reuses verified SHA-256 archives across clients without a second download', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl();
    final client1Zip = makeZip([('vkquake.exe', [0x4D, 0x5A, 1], false)]);
    final client2Zip = makeZip([('ironwail.exe', [0x4D, 0x5A, 2], false)]);
    final pakZip = makeZip([('id1/pak0.pak', utf8.encode('PACK-SHAREWARE-DATA'), true)]);
    const c1Spec = 'github:Novum/vkQuake/vkquake-win64.zip';
    const c2Spec = 'github:andrei-drexler/ironwail/ironwail-win64.zip';
    final pakSha = sha(pakZip);
    final pakSpec = 'url:https://archive.org/download/qsw106/qsw106.zip#$pakSha';

    dl
      ..file('https://dl.example.test/vkquake.zip', client1Zip)
      ..file('https://dl.example.test/ironwail.zip', client2Zip)
      ..file('https://dl.example.test/qsw106.zip', pakZip);

    final assets = <String, ReleaseAsset>{
      c1Spec: ReleaseAsset(url: 'https://dl.example.test/vkquake.zip', size: client1Zip.length, sha256: sha(client1Zip), release: 'v1', name: 'vkquake-win64.zip'),
      c2Spec: ReleaseAsset(url: 'https://dl.example.test/ironwail.zip', size: client2Zip.length, sha256: sha(client2Zip), release: 'v2', name: 'ironwail-win64.zip'),
      pakSpec: ReleaseAsset(url: 'https://dl.example.test/qsw106.zip', size: pakZip.length, sha256: pakSha, release: 'v1', name: 'qsw106.zip'),
    };

    ClientManifest makeClient(String name, String exe, String spec, {String? eula}) => ClientManifest()
      ..game = 'netquake'
      ..games = const ['netquake']
      ..name = name
      ..exe = exe
      ..items.addAll([
        ClientItem(name: name, spec: spec, required: true),
        ClientItem(name: 'Quake shareware data (pak0.pak)', spec: pakSpec, isDefault: true, eula: eula),
      ]);

    var eulaCalls = 0;
    var id = 0;
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => assets[s]!,
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-00000000010${id++}',
      eula: (_) async {
        eulaCalls++;
        return true;
      },
    );

    final game = catalog.byKey('netquake')!;
    final plan1 = InstallPlan(game, [makeClient('vkQuake', 'vkquake.exe', c1Spec, eula: 'https://github.com/example/eula')]);
    final job1 = JobState();
    expect(await runInstall(plan1, '/games/vkQuake', env, job1), isNotNull, reason: job1.text);
    expect(fs.exists('/games/vkQuake/id1/pak0.pak'), isTrue);
    expect(dl.asked.where((u) => u == 'https://dl.example.test/qsw106.zip').length, 1);
    // Required client binary is NOT cached; only the shared extra is cached
    final cacheFiles = fs.files('/user/cache/extras').where((f) => f != '.order.txt').toList();
    expect(cacheFiles, ['$pakSha-qsw106.zip']);
    expect(fs.files('/user/downloads'), isEmpty);

    // Second client install reuses cached qsw106.zip with zero HTTP requests for it, while still checking EULA
    final plan2 = InstallPlan(game, [makeClient('Ironwail', 'ironwail.exe', c2Spec, eula: 'https://github.com/example/eula')]);
    final job2 = JobState();
    expect(await runInstall(plan2, '/games/Ironwail', env, job2), isNotNull, reason: job2.text);
    expect(fs.exists('/games/Ironwail/id1/pak0.pak'), isTrue);
    expect(utf8.decode(fs.read('/games/Ironwail/id1/pak0.pak', max: 100)!), 'PACK-SHAREWARE-DATA');
    expect(dl.asked.where((u) => u == 'https://dl.example.test/qsw106.zip').length, 1);
    expect(job2.log.any((l) => l.text.startsWith('Using cached Quake shareware data (pak0.pak) (')), isTrue, reason: job2.text);
    expect(eulaCalls, 2);
    expect(fs.exists('/user/cache/extras/$pakSha-qsw106.zip'), isTrue);
  });

  test('tampered cached extra fails SHA-256 verification, is deleted, and re-downloaded cleanly', () async {
    final s = setup();
    final hudAsset = s.assets[hudSpec]!;
    final cachedPath = '/user/cache/extras/${hudAsset.sha256}-${hudAsset.name}';
    // Seed a tampered file with the exact same byte length as the real archive
    s.fs.put(cachedPath, List<int>.filled(hudAsset.size, 0x55));

    final job = JobState();
    expect(await runInstall(s.plan, '/games/QuakeWorld', s.env, job), isNotNull, reason: job.text);
    expect(s.fs.exists('/games/QuakeWorld/ezquake/hud/x.txt'), isTrue);
    expect(s.dl.asked.where((u) => u == hudAsset.url).length, 1, reason: 'corrupt cache entry must be re-downloaded');
    expect(job.log.any((l) => l.text.startsWith('Using cached ')), isFalse);
    // Cache now holds the valid re-downloaded archive
    final cachedBytes = s.fs.read(cachedPath, max: 1 << 20)!;
    expect(sha(cachedBytes), hudAsset.sha256);
  });

  test('shared extra cache prunes oldest entries when exceeding cap without deleting active file', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl();
    final clientZip = makeZip([('ezquake.exe', [0x4D, 0x5A, 1], false)]);
    final extra1 = makeZip([('a.txt', List<int>.filled(100, 0x41), false)]);
    final extra2 = makeZip([('b.txt', List<int>.filled(100, 0x42), false)]);
    final extra3 = makeZip([('c.txt', List<int>.filled(100, 0x43), false)]);
    const cSpec = 'github:QW-Group/ezquake-source/ezQuake-windows-x64.zip';
    final s1 = 'url:https://archive.org/1.zip#${sha(extra1)}';
    final s2 = 'url:https://archive.org/2.zip#${sha(extra2)}';
    final s3 = 'url:https://archive.org/3.zip#${sha(extra3)}';
    dl
      ..file('https://dl.example.test/c.zip', clientZip)
      ..file('https://dl.example.test/1.zip', extra1)
      ..file('https://dl.example.test/2.zip', extra2)
      ..file('https://dl.example.test/3.zip', extra3);
    final assets = <String, ReleaseAsset>{
      cSpec: ReleaseAsset(url: 'https://dl.example.test/c.zip', size: clientZip.length, sha256: sha(clientZip), release: 'v1', name: 'c.zip'),
      s1: ReleaseAsset(url: 'https://dl.example.test/1.zip', size: extra1.length, sha256: sha(extra1), release: 'v1', name: '1.zip'),
      s2: ReleaseAsset(url: 'https://dl.example.test/2.zip', size: extra2.length, sha256: sha(extra2), release: 'v1', name: '2.zip'),
      s3: ReleaseAsset(url: 'https://dl.example.test/3.zip', size: extra3.length, sha256: sha(extra3), release: 'v1', name: '3.zip'),
    };
    final m = ClientManifest()
      ..game = 'quakeworld'
      ..games = const ['quakeworld']
      ..name = 'ezQuake'
      ..exe = 'ezquake.exe'
      ..items.addAll([
        ClientItem(name: 'ezQuake', spec: cSpec, required: true),
        ClientItem(name: 'Extra 1', spec: s1, isDefault: true),
        ClientItem(name: 'Extra 2', spec: s2, isDefault: true),
        ClientItem(name: 'Extra 3', spec: s3, isDefault: true),
      ]);
    final cap = extra2.length + extra3.length;
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => assets[s]!,
      downloadDir: '/user/downloads',
      extraCacheDir: '/user/cache/extras',
      extraCacheMaxBytes: cap,
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000201',
    );
    final plan = InstallPlan(catalog.byKey('quakeworld')!, [m]);
    final job = JobState();
    expect(await runInstall(plan, '/games/QW', env, job), isNotNull, reason: job.text);
    final kept = fs.files('/user/cache/extras').where((f) => f != '.order.txt').toList();
    // Oldest (extra1) evicted; extra2 and active extra3 retained within cap
    expect(kept, unorderedEquals(['${sha(extra2)}-2.zip', '${sha(extra3)}-3.zip']));
    final totalKept = kept.fold<int>(0, (sum, f) => sum + (fs.size('/user/cache/extras/$f') ?? 0));
    expect(totalKept, lessThanOrEqualTo(cap));
  });

  test('copy item with into places asset into target subfolder', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final clientZip = makeZip([('etl.exe', [0x4D, 0x5A, 1], false)]);
    final pakBytes = [0x50, 0x4B, 0x03, 0x04, 1, 2, 3];
    const cSpec = 'github:t/c/etl.zip';
    const pakSpec = 'url:https://mirror.etlegacy.com/etmain/pak0.pk3#aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final dl = FakeDl()
      ..file('https://dl.example.test/etl.zip', clientZip)
      ..file('https://mirror.etlegacy.com/etmain/pak0.pk3', pakBytes);
    final assets = <String, ReleaseAsset>{
      cSpec: ReleaseAsset(url: 'https://dl.example.test/etl.zip', size: clientZip.length, sha256: sha(clientZip), release: 'v2.86.2', name: 'etl.zip'),
      pakSpec: ReleaseAsset(url: 'https://mirror.etlegacy.com/etmain/pak0.pk3', size: pakBytes.length, sha256: sha(pakBytes), release: '', name: 'pak0.pk3'),
    };
    final m = ClientManifest()
      ..game = 'wolfenstein_et'
      ..games = const ['wolfenstein_et']
      ..name = 'ET: Legacy'
      ..exe = 'etl.exe'
      ..items.addAll([
        ClientItem(name: 'ET: Legacy', spec: cSpec, required: true),
        ClientItem(name: 'ET base data (pak0.pk3)', spec: pakSpec, isDefault: true, copy: true, into: 'etmain/'),
      ]);
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => assets[s]!,
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000202',
    );
    final plan = InstallPlan(catalog.byKey('wolfenstein_et')!, [m]);
    final job = JobState();
    expect(await runInstall(plan, '/games/ET', env, job), isNotNull, reason: job.text);
    expect(fs.exists('/games/ET/etl.exe'), isTrue);
    expect(fs.read('/games/ET/etmain/pak0.pk3', max: 16), pakBytes);
  });

  test('reinstalling the same client into the same folder updates in place instead of creating a duplicate entry', () async {
    final s = setup();
    s.plan.manifest.openFolder = true;
    final first = await runInstall(s.plan, '/games/QuakeWorld', s.env, JobState());
    expect(first, isNotNull);
    expect(s.lib.entries.length, 1);

    // Reinstall via Install Client... (existing: null) into the exact same folder
    final second = await runInstall(s.plan, '/games/QuakeWorld', s.env, JobState());
    expect(second, isNotNull);
    expect(s.lib.entries.length, 1, reason: 'must update existing entry in place rather than adding a duplicate');
    expect(second!.id, first!.id);
    expect(second.path, '/games/QuakeWorld');
    expect(second.incomplete, isFalse);
  });

  test('defaultInstallTarget picks a distinct folder for a second distinct client so uninstalling one keeps the other', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl();
    final c1Zip = makeZip([('ioquake3.exe', [0x4D, 0x5A, 1], false)]);
    final c2Zip = makeZip([('quake3e.exe', [0x4D, 0x5A, 2], false)]);
    const s1 = 'github:ioquake/ioq3/ioquake3-win64.zip';
    const s2 = 'github:ec-/Quake3e/quake3e-win64.zip';
    dl
      ..file('https://dl.example.test/ioq3.zip', c1Zip)
      ..file('https://dl.example.test/q3e.zip', c2Zip);
    final assets = <String, ReleaseAsset>{
      s1: ReleaseAsset(url: 'https://dl.example.test/ioq3.zip', size: c1Zip.length, sha256: sha(c1Zip), release: 'v1', name: 'ioquake3-win64.zip'),
      s2: ReleaseAsset(url: 'https://dl.example.test/q3e.zip', size: c2Zip.length, sha256: sha(c2Zip), release: 'v2', name: 'quake3e-win64.zip'),
    };
    final m1 = ClientManifest()
      ..game = 'quake3'
      ..games = const ['quake3']
      ..name = 'ioquake3'
      ..exe = 'ioquake3.exe'
      ..items.add(ClientItem(name: 'ioquake3', spec: s1, required: true));
    final m2 = ClientManifest()
      ..game = 'quake3'
      ..games = const ['quake3']
      ..name = 'Quake3e'
      ..exe = 'quake3e.exe'
      ..items.add(ClientItem(name: 'Quake3e', spec: s2, required: true));
    var n = 0;
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => assets[s]!,
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-00000000030${n++}',
    );
    final game = catalog.byKey('quake3')!;
    final plan1 = InstallPlan(game, [m1, m2], client: 0);
    final target1 = defaultInstallTarget(lib, '/games', plan1);
    expect(target1, '/games/Quake3Arena');
    final g1 = await runInstall(plan1, target1, env, JobState());
    expect(g1, isNotNull);

    // Same client defaults back to its existing folder
    expect(defaultInstallTarget(lib, '/games', plan1), '/games/Quake3Arena');

    // Distinct second client gets its own distinct folder
    final plan2 = InstallPlan(game, [m1, m2], client: 1);
    final target2 = defaultInstallTarget(lib, '/games', plan2);
    expect(target2, '/games/Quake3e');
    expect(target2, isNot(target1));
    final g2 = await runInstall(plan2, target2, env, JobState());
    expect(g2, isNotNull);
    expect(lib.entries.length, 2);

    // Uninstalling the second client removes only the second entry and leaves the first intact
    expect(await Uninstaller(lib).uninstall(g2!.id), isNull);
    expect(lib.entries.map((e) => e.id), [g1!.id]);
    expect(fs.exists('/games/Quake3Arena/ioquake3.exe'), isTrue);
    expect(fs.dirExists('/games/Quake3e'), isFalse);
  });

  group('Manifest fallback-url in InstallPlan and runInstall', () {
    test('InstallPlan.lookUp and runInstall fall back on 404 / missing asset and verify SHA-256', () async {
      final fallbackZip = makeZip([('ezquake.exe', [0x4D, 0x5A, 9, 8, 7], false)]);
      final fallbackSha = sha(fallbackZip);
      final manifestText = '''
game: quakeworld
name: FallbackClient
exe: ezquake.exe
items:
  - name: FallbackClient
    url: https://github.com/org/repo/releases/download/v2.0.0/ez-win64.zip
    sha256: $fallbackSha
    fallback-url: https://archive.org/download/fallback/ez-win64.zip
    fallback-sha256: $fallbackSha
    required: yes
''';
      final clients = parseManifests(manifestText, 'fb.yml', 'windows');
      final client = clients.single.client!;
      final fs = MemLibFs();
      final lib = Library(fs, '/user');
      final dl = FakeDl()..file('https://archive.org/download/fallback/ez-win64.zip', fallbackZip);

      // Case 1: primary missing asset during lookUp -> resolves fallback automatically.
      final plan1 = InstallPlan(catalog.byKey('quakeworld')!, clients);
      final resolvedSpecs = <String>[];
      Future<ReleaseAsset> resolveMissing(String spec) async {
        resolvedSpecs.add(spec);
        if (spec == client.spec) {
          throw const DownloadRefused('The release continuous has no file ez-win64.zip.', kind: DownloadFailureKind.remoteUnavailable);
        }
        return ReleaseAsset(
          url: 'https://archive.org/download/fallback/ez-win64.zip',
          size: fallbackZip.length,
          sha256: fallbackSha,
          release: 'v1.0.0',
          name: 'ez-win64.zip',
        );
      }

      await plan1.lookUp(resolveMissing);
      expect(resolvedSpecs, [client.spec, client.fallbackSpec]);
      expect(plan1.failed, isEmpty);
      expect(plan1.usedFallback, contains(client.spec));

      final env1 = InstallEnv(
        fs: fs,
        library: lib,
        downloader: Downloader(dl),
        resolve: resolveMissing,
        downloadDir: '/user/downloads',
        inflate: lanInflate,
        newId: () => '00000000-0000-4000-8000-000000000401',
      );
      final job1 = JobState();
      final entry1 = await runInstall(plan1, '/games/Fallback1', env1, job1);
      expect(job1.problem, isNull, reason: job1.text);
      expect(entry1, isNotNull);
      expect(fs.exists('/games/Fallback1/ezquake.exe'), isTrue);

      // Case 2: primary resolves OK, then GET returns 404 -> runInstall retries fallback and succeeds.
      final fs2 = MemLibFs();
      final lib2 = Library(fs2, '/user');
      final dl2 = FakeDl();
      dl2.routes['https://dl.example.test/primary.zip'] = () => DownloadResponse(404, const {}, const Stream.empty());
      dl2.file('https://archive.org/download/fallback/ez-win64.zip', fallbackZip);
      final plan2 = InstallPlan(catalog.byKey('quakeworld')!, clients);
      final env2 = InstallEnv(
        fs: fs2,
        library: lib2,
        downloader: Downloader(dl2),
        resolve: (spec) async {
          if (spec == client.spec) {
            return ReleaseAsset(
              url: 'https://dl.example.test/primary.zip',
              size: fallbackZip.length,
              sha256: fallbackSha,
              release: 'continuous',
              name: 'ez-win64.zip',
            );
          }
          return ReleaseAsset(
            url: 'https://archive.org/download/fallback/ez-win64.zip',
            size: fallbackZip.length,
            sha256: fallbackSha,
            release: 'v1.0.0',
            name: 'ez-win64.zip',
          );
        },
        downloadDir: '/user/downloads',
        inflate: lanInflate,
        newId: () => '00000000-0000-4000-8000-000000000402',
      );
      final job2 = JobState();
      final entry2 = await runInstall(plan2, '/games/Fallback2', env2, job2);
      expect(job2.problem, isNull, reason: job2.text);
      expect(entry2, isNotNull);
      expect(job2.log.any((l) => l.text.contains('trying fallback')), isTrue);
      expect(fs2.exists('/games/Fallback2/ezquake.exe'), isTrue);
    });

    test('runInstall never falls back on primary SHA-256 mismatch or user cancel', () async {
      final goodZip = makeZip([('ezquake.exe', [0x4D, 0x5A, 1, 2, 3], false)]);
      final tamperedZip = makeZip([('ezquake.exe', [0x4D, 0x5A, 9, 9, 9], false)]);
      expect(tamperedZip.length, goodZip.length);
      final goodSha = sha(goodZip);
      final manifestText = '''
game: quakeworld
name: FallbackClient
exe: ezquake.exe
items:
  - name: FallbackClient
    url: https://github.com/org/repo/releases/download/v2.0.0/ez-win64.zip
    sha256: $goodSha
    fallback-url: https://archive.org/download/fallback/ez-win64.zip
    fallback-sha256: $goodSha
    required: yes
''';
      final clients = parseManifests(manifestText, 'fb.yml', 'windows');
      final client = clients.single.client!;
      final fs = MemLibFs();
      final lib = Library(fs, '/user');
      final dl = FakeDl()
        ..file('https://dl.example.test/primary.zip', tamperedZip)
        ..file('https://archive.org/download/fallback/ez-win64.zip', goodZip);
      var fallbackResolved = false;
      final env = InstallEnv(
        fs: fs,
        library: lib,
        downloader: Downloader(dl),
        resolve: (spec) async {
          if (spec == client.fallbackSpec) fallbackResolved = true;
          return ReleaseAsset(
            url: spec == client.spec ? 'https://dl.example.test/primary.zip' : 'https://archive.org/download/fallback/ez-win64.zip',
            size: goodZip.length,
            sha256: goodSha,
            release: 'v1',
            name: 'ez-win64.zip',
          );
        },
        downloadDir: '/user/downloads',
        inflate: lanInflate,
        newId: () => '00000000-0000-4000-8000-000000000403',
      );
      final job = JobState();
      final res = await runInstall(InstallPlan(catalog.byKey('quakeworld')!, clients), '/games/NoFallback', env, job);
      expect(res, isNull);
      expect(job.problem, contains('differs from the announced one'));
      expect(fallbackResolved, isFalse);
      expect(dl.asked, isNot(contains('https://archive.org/download/fallback/ez-win64.zip')));

      // User cancel while primary download is in flight must abort immediately without trying fallback.
      final stall = StreamController<List<int>>();
      addTearDown(stall.close);
      final dlCancel = FakeDl();
      final jobCancel = JobState();
      dlCancel.routes['https://dl.example.test/primary.zip'] = () {
        Timer(const Duration(milliseconds: 10), jobCancel.cancel);
        return DownloadResponse(200, {'content-length': '${goodZip.length}'}, stall.stream);
      };
      dlCancel.file('https://archive.org/download/fallback/ez-win64.zip', goodZip);
      var fallbackResolvedOnCancel = false;
      final fsCancel = MemLibFs();
      final envCancel = InstallEnv(
        fs: fsCancel,
        library: Library(fsCancel, '/user'),
        downloader: Downloader(dlCancel),
        resolve: (spec) async {
          if (spec == client.fallbackSpec) fallbackResolvedOnCancel = true;
          return ReleaseAsset(
            url: spec == client.spec ? 'https://dl.example.test/primary.zip' : 'https://archive.org/download/fallback/ez-win64.zip',
            size: goodZip.length,
            sha256: goodSha,
            release: 'v1',
            name: 'ez-win64.zip',
          );
        },
        downloadDir: '/user/downloads',
        inflate: lanInflate,
        newId: () => '00000000-0000-4000-8000-000000000404',
      );
      final resCancel = await runInstall(InstallPlan(catalog.byKey('quakeworld')!, clients), '/games/NoFallbackCancel', envCancel, jobCancel);
      expect(resCancel, isNull);
      expect(jobCancel.problem, 'Cancelled.');
      expect(fallbackResolvedOnCancel, isFalse);
      expect(dlCancel.asked, isNot(contains('https://archive.org/download/fallback/ez-win64.zip')));
    });

    test('InstallPlan.lookUp resolves selected client, extras, and zero-API/cached unselected clients while deferring uncached rolling clients', () async {
      final sha = 'a' * 64;
      final selectedRolling = ClientManifest()
        ..game = 'quake3'
        ..name = 'SelectedRolling'
        ..isDefault = true
        ..items.addAll(<ClientItem>[
          ClientItem(name: 'SelectedRolling', spec: 'github:org/selected/app.zip@continuous', required: true),
          ClientItem(name: 'SelectedExtra', spec: 'github:org/selected/extra.zip', isDefault: true),
        ]);
      final unselectedPinned = ClientManifest()
        ..game = 'quake3'
        ..name = 'UnselectedPinned'
        ..items.add(ClientItem(name: 'UnselectedPinned', spec: 'github:org/pinned/app.zip@v1.0#$sha', required: true));
      final unselectedDirect = ClientManifest()
        ..game = 'quake3'
        ..name = 'UnselectedDirect'
        ..items.add(ClientItem(name: 'UnselectedDirect', spec: 'url:https://archive.org/download/q3/direct.zip#$sha', required: true));
      final unselectedCachedRolling = ClientManifest()
        ..game = 'quake3'
        ..name = 'UnselectedCached'
        ..items.add(ClientItem(name: 'UnselectedCached', spec: 'github:org/cached/app.zip@continuous', required: true));
      final unselectedUncachedRolling = ClientManifest()
        ..game = 'quake3'
        ..name = 'UnselectedDeferred'
        ..items.addAll(<ClientItem>[
          ClientItem(name: 'UnselectedDeferred', spec: 'github:org/deferred/app.zip@continuous', required: true),
          ClientItem(name: 'DeferredExtra', spec: 'github:org/deferred/extra.zip', isDefault: true),
        ]);

      final plan = InstallPlan(
        catalog.byKey('quake3')!,
        <ClientManifest>[selectedRolling, unselectedPinned, unselectedDirect, unselectedCachedRolling, unselectedUncachedRolling],
      );
      final asked = <String>[];
      Future<ReleaseAsset> resolve(String spec) async {
        asked.add(spec);
        return ReleaseAsset(url: 'https://x.test/$spec', size: 1024 * 1024, sha256: sha, release: 'v1', name: 'f.zip');
      }

      await plan.lookUp(
        resolve,
        isCached: (spec) => spec == 'github:org/cached/app.zip@continuous',
      );

      expect(
        asked.toSet(),
        <String>{
          'github:org/selected/app.zip@continuous',
          'github:org/selected/extra.zip',
          'github:org/pinned/app.zip@v1.0#$sha',
          'url:https://archive.org/download/q3/direct.zip#$sha',
          'github:org/cached/app.zip@continuous',
        },
      );
      expect(asked, isNot(contains('github:org/deferred/app.zip@continuous')));
      expect(asked, isNot(contains('github:org/deferred/extra.zip')));

      // Unselected deferred rolling client shows empty size instead of stuck '...'.
      final deferredRowBefore = plan.rows().firstWhere((r) => r.kind == 'client' && r.text == 'UnselectedDeferred');
      expect(deferredRowBefore.size, isEmpty);

      // Selecting the deferred client triggers its lookup and its extras immediately.
      plan.chooseClient(4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(asked, contains('github:org/deferred/app.zip@continuous'));
      expect(asked, contains('github:org/deferred/extra.zip'));
      final deferredRowAfter = plan.rows().firstWhere((r) => r.kind == 'client' && r.text == 'UnselectedDeferred');
      expect(deferredRowAfter.size, formatSize(1024 * 1024));
    });

    test('re-adds reused library entry if it was removed externally during install', () async {
      final s = setup();
      s.plan.ticked.clear();
      final existing = LibraryEntry(id: 'existing-qw-id')
        ..gameKey = 'quakeworld'
        ..title = 'QuakeWorld'
        ..path = '/games/QuakeWorld'
        ..exePath = '/games/QuakeWorld/ezquake.exe';
      s.lib.add(existing);

      final orig = s.dl.routes['https://cdn.example.test/ez.zip']!;
      s.dl.routes['https://cdn.example.test/ez.zip'] = () {
        // Simulate external removal of the library entry while the install is downloading.
        s.lib.remove(existing.id);
        return orig();
      };

      final job = JobState();
      final installed = await runInstall(s.plan, '/games/QuakeWorld', s.env, job, existing: existing);
      expect(installed, isNotNull);
      expect(s.lib.byId(installed!.id), isNotNull, reason: 'externally removed entry must be re-added on commit');
    });
  });

  group('Install flow dialogs', () {
    _questionOrder();
    _keyboardReach();
    for (final look in const <String>['re', '2003']) {
      for (final how in const <String>['Cancel', 'Escape']) {
        testWidgets('$look: $how in Preparing to play stops the install before anything is written', (t) async {
          final ctx = await host(t, look);
          final app = _dialogLibrary();
          final flows = GamesFlows(app, plat.Settings(), sys: GamesSys(windows: false));
          final r = flows.install(ctx, 'quakeworld');
          await t.pump(const Duration(milliseconds: 100));
          final target = t.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey<String>('official:path')), matching: find.byType(EditableText))).controller.text;
          expect(target, isNotEmpty);
          await t.tap(find.byKey(const ValueKey<String>('dialog-button:Install')));
          await t.pump();
          expect(find.byKey(const ValueKey<String>('dialog:preparing')), findsOneWidget);
          if (how == 'Cancel') {
            await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
          } else {
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
          }
          await t.pump();
          expect(await r, isNull);
          // the 900 ms end after a cancel opens nothing
          await t.pump(GamesFlows.preparingTime + const Duration(milliseconds: 50));
          await t.pump();
          expect(find.byKey(const ValueKey<String>('dialog:progress')), findsNothing);
          expect(find.byKey(const ValueKey<String>('dialog:preparing')), findsNothing);
          expect(app.lib.entries, isEmpty);
          expect(app.lib.fs.dirExists(target), isFalse);
        });
      }

      testWidgets('$look: a double click on Install opens Preparing to play once, then one Installing window', (t) async {
        final ctx = await host(t, look);
        final flows = GamesFlows(_dialogLibrary(), plat.Settings(), sys: GamesSys(windows: false));
        unawaited(flows.install(ctx, 'quakeworld'));
        await t.pump(const Duration(milliseconds: 100));
        final b = find.byKey(const ValueKey<String>('dialog-button:Install'));
        final at = t.getCenter(b);
        await t.tapAt(at);
        await t.tapAt(at);
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:preparing')), findsOneWidget);
        await t.pump(GamesFlows.preparingTime + const Duration(milliseconds: 50));
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:progress')), findsOneWidget);
        // Escape on Installing asks the job to stop (the window stays for its log)
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:progress')), findsOneWidget);
      });

      testWidgets('$look: a double click on a prompt button runs its action once, nothing thrown', (t) async {
        final ctx = await host(t, look);
        var n = 0;
        showTextDialog(ctx, title: 'New list', label: 'Name:', text: 'LAN', ok: 'Create', onOk: (_) => n++);
        await t.pump();
        final at = t.getCenter(find.byKey(const ValueKey<String>('dialog-button:Create')));
        await t.tapAt(at);
        await t.tapAt(at);
        await t.pump();
        expect((n, find.byKey(const ValueKey<String>('dialog:New list')).evaluate().length), (1, 0));
      });

      testWidgets('$look: a double click on a question button answers once, nothing thrown', (t) async {
        final ctx = await host(t, look);
        final asked = AppJoinUi(() => ctx, iconOf: (_) => '').ask('Remove from library', 'Remove Quake?', const ['Remove', 'Cancel']);
        await t.pump();
        final at = t.getCenter(find.byKey(const ValueKey<String>('join-button:Remove')));
        await t.tapAt(at);
        await t.tapAt(at);
        await t.pump();
        expect(await asked, 'Remove');
      });
    }
  });
}

class _NeverDl implements DownloadTransport {
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) =>
      Completer<DownloadResponse?>().future;
}

AppLibrary _dialogLibrary() {
  final mem = MemLibFs();
  final lib = Library(mem, '/user');
  return AppLibrary(
    catalog,
    lib,
    clients: loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'windows'),
    fs: mem,
    transport: _NeverDl(),
    redist: readRedistCatalog(File('../data/redist/redist.yml').readAsStringSync()),
  );
}

void _questionOrder() {
  for (final look in const <String>['re', '2003']) {
    testWidgets('$look: a question shows its default button first (13 S98g)', (t) async {
      // the real faces: the test font would make three old buttons wider than the dialog
      await t.runAsync(loadFaces);
      final ctx = await host(t, look);
      unawaited(AppJoinUi(() => ctx, iconOf: (_) => '').ask('Uninstall', 'Uninstall Quake?', const ['Uninstall', 'Remove from list', 'Cancel']));
      await t.pump();
      Offset at(String l) => t.getTopLeft(find.byKey(ValueKey<String>('join-button:$l')));
      bool before(Offset a, Offset b) => a.dy < b.dy || (a.dy == b.dy && a.dx < b.dx);
      expect(before(at('Uninstall'), at('Remove from list')) && before(at('Remove from list'), at('Cancel')), isTrue);
      if (look == '2003') {
        expect(at('Uninstall').dx < at('Remove from list').dx && at('Remove from list').dx < at('Cancel').dx, isTrue);
      }
      await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
      await t.pump();
      // Short labels fit on a single row even in Flutter's Ahem test font, verifying horizontal left-to-right order.
      unawaited(AppJoinUi(() => ctx, iconOf: (_) => '').ask('Confirm', 'Continue?', const ['Yes', 'No', 'Cancel']));
      await t.pump();
      expect(at('Yes').dx < at('No').dx && at('No').dx < at('Cancel').dx, isTrue);
    });
  }
}

void _keyboardReach() {
  for (final look in const <String>['2003']) {
    testWidgets('$look: the old options list and the old choice bar work by keyboard alone (13 S56a)', (t) async {
      final ctx = await host(t, look);
      final app = _dialogLibrary();
      final d = app.catalog.byKey('quake3')!;
      final plan = InstallPlan(d, app.clientsOf('quake3').where((m) => m.steamApp == 0).toList());
      unawaited(showOfficialInstall(ctx, plan, target: r'C:\Games\Quake3Arena', free: (_) => ''));
      await t.pumpAndSettle();
      final list = find.byKey(const ValueKey<String>('official:options'));
      final rows = find.descendant(of: list, matching: find.byType(KeyTap));
      // every row but the titles: 4 clients, game data, DeFRaG
      expect(rows.evaluate().length, OldOptionList.of(plan.rows()).where((o) => !o.heading).length);
      final before = plan.rows().where((r) => r.kind == 'extra' && r.checked).length;
      // DeFRaG 1.91.31: the 8th non-heading row (4 clients + Patch data + Steam + GOG + DeFRaG)
      Focus.of(t.element(find.descendant(of: rows.at(7), matching: find.byType(SizedBox)).first)).requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(plan.rows().where((r) => r.kind == 'extra' && r.checked).length, before + 1);

      String? got;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classicSkinThemes['$look Original']!,
            child: SizedBox(width: 300, child: SegmentedBar<String>(items: const [('a', 'Internet'), ('b', 'LAN'), ('c', 'IRC')], selected: 'a', onChanged: (v) => got = v)),
          ),
        ),
      );
      Focus.of(t.element(find.byKey(const ValueKey<String>('seg:IRC')))).requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(got, 'c');
    });
  }
}

/// A file system whose writes may fail half way (the first half lands, then an error), as a full disk or a crash would;
/// [failReads]: a file that is there reads as null (locked).
class _TornFs extends plat.MemFs {
  final List<String> direct = [];
  bool failWrites = false;
  bool failReads = false;
  @override
  Uint8List? read(String path, {int max = 1 << 30}) => failReads ? null : super.read(path, max: max);
  @override
  void write(String path, List<int> bytes) {
    if (!path.endsWith('.tmp')) direct.add(path);
    if (failWrites) {
      super.write(path, bytes.sublist(0, bytes.length ~/ 2));
      throw plat.FsError('disk full');
    }
    super.write(path, bytes);
  }
}

class _FailDeleteTreeFs extends MemLibFs {
  _FailDeleteTreeFs(this.blockedTree);
  final String blockedTree;

  @override
  void deleteTree(String path) {
    if (pnorm(path) == pnorm(blockedTree)) {
      throw StateError('file is locked');
    }
    super.deleteTree(path);
  }
}
