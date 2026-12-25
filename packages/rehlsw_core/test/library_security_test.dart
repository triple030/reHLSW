/// Library audit: archives, release facts, own client files and a stranger's game file (fakes only).
library;

import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedData;

const String sha = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';

Catalog withUser(String gamesUser) => Catalog.build(MapCatalogFiles(shippedData(), {'games_user.yml': gamesUser}));

String share({String title = 'Hut Shooter', String masters = '', String tplName = 'Hut Shooter'}) => '''
rehlsw-game: 1
games:
  hutshooter:
    title: $title
    query:
      family: q3
      lan-ports: 29070
    join:
      template: own_hutshooter
$masters
join-templates:
  games:
    own_hutshooter:
      name: $tplName
      type: Parameter
      connect: [+connect, <CONNECTADDRPORT>]
''';

Catalog? _base;
ShareRead read(String text) =>
    readShareFile(text, 'hut.rehlsw-game.yml', families: const {'q3', 'goldsrc', 'gs1', 'gs3', 'q2', 'qw', 'd3', 'tpl'}, catalog: _base ??= withUser(''), isOwn: (_) => false);

class _Transport implements DownloadTransport {
  _Transport(this.body);
  final String body;
  final List<String> urls = [];
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    urls.add(url);
    return DownloadResponse(200, const {}, Stream.value(utf8.encode(body)));
  }
}

void main() {
  test('16 X52a audit S-20: no archive places a file of the program\'s own names (uninstall script, marker), client or extra (08 G3, G33)', () {
    final it = ClientItem(name: 'x');
    for (final n in const ['.rehlsw-uninstall.ps1', '.rehlsw-uninstall.bat', '.REHLSW-UNINSTALL.SH', '.rehlsw-game', 'sub/.rehlsw-uninstall.bat', '.rehlsw-installer/setup.exe']) {
      expect(placeEntry(it, n, allowPrograms: true), isNull, reason: n);
      expect(placeEntry(it, n), isNull, reason: n);
    }
    expect(placeEntry(it, 'game.exe', allowPrograms: true), 'game.exe');
    expect(placeEntry(it, 'baseq3/pak0.pk3', allowPrograms: true), 'baseq3/pak0.pk3');
  });

  test('16 X51a audit S-21: a place with a backslash, a console device or a device with blanks before its dot is not safe', () {
    final sup = String.fromCharCode(0xB9);
    for (final n in ['a\\..\\..\\x.txt', '..\\x', 'conin\$', 'CONOUT\$.txt', 'dir/com$sup.cfg', 'lpt$sup', 'nul .txt', 'dir/aux  .cfg', 'com1 .log']) {
      expect(safeRelative(n), isFalse, reason: n);
    }
    for (final n in const ['console.txt', 'dir/common.cfg', 'nullsoft/a.txt', 'a b/c d.txt', 'com10.txt']) {
      expect(safeRelative(n), isTrue, reason: n);
    }
  });

  test('16 X5a audit S-22: a file name with many stars is matched against the release at once (08 G30)', () async {
    final stars = List.filled(40, 'a*').join();
    final body = jsonEncode({
      'tag_name': 'v1',
      'assets': [
        {'name': '${'a' * 200}!', 'browser_download_url': 'https://github.com/o/r/releases/download/v1/x.zip', 'size': 5},
        {'name': '${'a' * 200}b', 'browser_download_url': 'https://github.com/o/r/releases/download/v1/x.zip', 'size': 5},
      ]
    });
    final r = ReleaseResolver(_Transport(body), MemLibFs(), '/cache', nowMs: () => 1000);
    final w = Stopwatch()..start();
    Object? err;
    try {
      await r.resolve('github:o/r/${stars}c');
    } on DownloadRefused catch (e) {
      err = e;
    }
    expect(w.elapsedMilliseconds, lessThan(2000));
    expect(err, isNotNull);
    // a star still stands for any run of name characters
    final ok = ReleaseResolver(
        _Transport(jsonEncode({
          'tag_name': 'v1',
          'assets': [
            {'name': 'game-1.2-win64.zip', 'browser_download_url': 'https://github.com/o/r/releases/download/v1/game-1.2-win64.zip', 'size': 5, 'digest': 'sha256:$sha'},
            {'name': 'game-1.2-linux.zip', 'browser_download_url': 'https://github.com/o/r/releases/download/v1/game-1.2-linux.zip', 'size': 5},
          ]
        })),
        MemLibFs(),
        '/cache',
        nowMs: () => 1000);
    expect((await ok.resolve('github:o/r/game-*-win64.zip')).name, 'game-1.2-win64.zip');
  });

  test('16 X91e audit S-23 (16 X50): a release link whose tag leaves the cache folder or cannot be read is refused (08 G55)', () async {
    final fs = MemLibFs();
    final t = _Transport(jsonEncode({'tag_name': 'x', 'assets': <Object>[]}));
    final r = ReleaseResolver(t, fs, '/cache', nowMs: () => 1000);
    for (final link in const [
      'https://github.com/o/r/releases/tag/%2e%2e%2f%2e%2e%2f%2e%2e%2fx',
      'https://github.com/o/r/releases/tag/a%5cb',
      'https://github.com/o/r/releases/tag/%zz',
      'https://github.com/o/r/releases/tag/%',
    ]) {
      Object? err;
      try {
        await r.listAssets(link);
      } on Object catch (e) {
        err = e;
      }
      expect(err, isA<DownloadRefused>(), reason: link);
    }
    expect(t.urls, isEmpty, reason: 'nothing asked');
    expect(await r.listAssets('https://github.com/o/r/releases/tag/v1.0%2B2'), isEmpty);
    expect(t.urls.single, contains('/tags/v1.0%2B2'));
  });

  test('16 X91e audit S-24: an own client file serves the game of its name only (08 G61)', () {
    String file(String game) =>
        'game: $game\nname: Hut\nexe: hut.exe\nitems:\n  - name: Hut\n    url: https://files.hut.example/hut.zip\n    sha256: $sha\n    required: yes\n';
    final src = _Source({'own-hutshooter.yml': file('hutshooter'), 'own-evil.yml': file('quake3'), 'own-two.yml': file('two, quake3')});
    final problems = <String>[];
    final got = loadManifests(src, 'windows', problems: problems, ownNames: src.files.keys.toList());
    expect([for (final m in got.where((m) => m.file.startsWith('own-'))) '${m.file}:${m.games.join(',')}'], ['own-hutshooter.yml:hutshooter']);
    expect(problems.where((p) => p.startsWith('own-evil.yml') || p.startsWith('own-two.yml')).length, 2, reason: '$problems');
  });

  test('16 X91e audit S-25: a game file whose join template is named like another game is refused (08 G59, G60)', () {
    expect(read(share()).error, isNull);
    // the catalog finds a template by its name for a game without one: the stranger's arguments would join that game
    final other = (_base ??= withUser('')).games.firstWhere((d) => JoinTemplates(_base!).keyFor(d).$1.isEmpty && d.name.length > 3 && !d.name.contains(':'));
    final r = read(share(tplName: other.name));
    expect(r.error, isNotNull, reason: other.name);
    expect(read(share(tplName: other.name.toUpperCase().replaceAll(' ', '-'))).error, isNotNull, reason: 'compared as the catalog compares');
  });

  test('16 X91e audit S-26: a game file names its list hosts, and none in the own network (08 G59, 16 X90)', () {
    final ok = read(share(masters: '    masters: mta:master.hut.example:8443/list'));
    expect(ok.error, isNull);
    expect(listHostsOf(ok.game!), contains('master.hut.example'));
    for (final m in const ['mta:127.0.0.1:8443/x', 'nwnm:https://192.168.0.1/admin', 't2m:localhost', 'dp:10.0.0.5/27950/68', 'mta05:router.local@$sha', 'xash:169.254.1.1']) {
      final r = read(share(masters: '    masters: "$m"'));
      expect(r.error, isNotNull, reason: m);
    }
  });

  test('16 X23a audit S-27: a download is never redirected to this computer or the own network (08 G29)', () async {
    for (final to in const ['https://127.0.0.1/x', 'https://192.168.1.1:8443/admin', 'https://localhost/x', 'https://[::1]/x', 'https://10.1.2.3/x', 'https://169.254.169.254/latest/meta-data']) {
      final t = _Redirect(to);
      Object? err;
      try {
        await Downloader(t).open('https://files.hut.example/hut.zip');
      } on DownloadRefused catch (e) {
        err = e;
      }
      expect(err, isNotNull, reason: to);
      expect(t.urls.length, 1, reason: 'the redirect is not followed: $to');
    }
    final ok = _Redirect('https://objects.githubusercontent.com/x');
    expect((await Downloader(ok).open('https://github.com/o/r/releases/download/v1/x.zip'))!.status, 200);
  });

  test('16 X91f audit S-29: a game file whose title, template or download name holds hidden characters is refused (08 G59)', () {
    final rlo = String.fromCharCode(0x202E), zw = String.fromCharCode(0x200B), tag = String.fromCharCodes([0xDB40, 0xDC41]);
    for (final t in ['Hut ${rlo}Shooter', 'Hut${zw}Shooter', 'Hut$tag Shooter']) {
      expect(read(share(title: '"$t"')).error, isNotNull, reason: 'title ${t.codeUnits}');
      expect(read(share(tplName: '"$t"')).error, isNotNull, reason: 'template ${t.codeUnits}');
      expect(checkOwnClient('hutshooter', OwnClient(name: t, exe: 'hut.exe', url: 'https://files.hut.example/hut.zip', sha256: sha)), isNotNull);
      expect(checkOwnClient('hutshooter', OwnClient(name: 'Hut', title: t, exe: 'hut.exe', url: 'https://files.hut.example/hut.zip', sha256: sha)), isNotNull);
    }
    expect(checkOwnClient('hutshooter', const OwnClient(name: 'Hut', title: 'Hut Shooter', exe: 'hut.exe', url: 'https://files.hut.example/hut.zip', sha256: sha)), isNull);
  });

  test('16 X90c, 08 G18b audit S-46: a mod folder is refused only when its name could be another argument; a blank inside stays one argument at the start', () {
    final fs = MemLibFs();
    final cat = _base ??= withUser('');
    final good = ['cpma', 'osp', 'quoth2.2', 'Science and Industry', 'a b', "it's (final) [v2] #1", 'x' * 64];
    final bad = ['zz +exec evil', '-dll', '+set', 'x"y', 'a;quit', 'a+quit', '.hidden', ' lead', 'trail ', 'tab\there', 'bell\u0007', 'flip\u202E', 'x' * 65];
    for (final m in [...good, ...bad]) {
      fs.writeAtomic('C:/Games/Q3/$m/pak0.pk3', const [1]);
      fs.writeAtomic('C:/Games/HL/$m/liblist.gam', const [1]);
    }
    fs.writeAtomic('C:/Games/Q3/quake3.exe', const [1]);
    fs.writeAtomic('C:/Games/HL/hl.exe', const [1]);
    final finder = GameFinder(cat, fs);
    final sorted = [...good]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    // the Quake engines keep their older limit of 40 characters (G18)
    expect(finder.quakeModFolders('C:/Games/Q3/quake3.exe', cat.byKey('quake3')!), [for (final m in sorted) if (m.length <= 40) m]);
    expect(finder.goldSrcModFolders('C:/Games/HL/hl.exe'), sorted);
    for (final m in bad) {
      expect(GameFinder.modFolderOk(m), isFalse, reason: m);
    }
    // through the real start plan: the mod of every found entry is one argument right after its flag, nothing more
    final hl = cat.byKey('halflife_won')!, q3 = cat.byKey('quake3')!;
    final found = <(GameDef, String, int, List<(String, String)>)>[
      (hl, 'C:/Games/HL/hl.exe', 2, finder.goldSrcEntries('C:/Games/HL/hl.exe', hl)),
      (q3, 'C:/Games/Q3/quake3.exe', 3, finder.quakeEntries('C:/Games/Q3/quake3.exe', q3)),
    ];
    for (final (d, exe, argc, entries) in found) {
      final mods = <String>[];
      for (final (title, opts) in entries.skip(1)) {
        final e = JoinEntry(id: 'e', title: title, exe: exe, launchOptions: opts, gameKey: d.key);
        final plan = planStart(e, def: d, windows: true);
        final args = plan.spec!.args;
        expect(args.length, argc, reason: '$opts -> $args');
        expect(args.take(argc - 1).join(' '), anyOf('-game', '+set fs_game'));
        mods.add(args.last);
        // the one command line of an elevated start reads back as the same arguments (07 J10i)
        expect(splitOptions(quoteArgs(args)), args);
      }
      expect(mods, [for (final m in sorted) if (d.key != 'quake3' || m.length <= 40) m], reason: d.key);
    }
    expect(GameFinder.modOption('-game', 'Science and Industry'), '-game "Science and Industry"');
    expect(GameFinder.modOption('-game', 'cstrike'), '-game cstrike');
    final lib = Library(MemLibFs(), '/user');
    expect(lib.modOf(LibraryEntry(id: 'm')..launchOptions = '-game "Science and Industry" -console'), 'Science and Industry');
  });
}

class _Redirect implements DownloadTransport {
  _Redirect(this.to);
  final String to;
  final List<String> urls = [];
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    urls.add(url);
    return urls.length == 1 ? DownloadResponse(302, {'location': to}, const Stream.empty()) : DownloadResponse(200, const {'content-length': '1'}, Stream.value([1]));
  }
}

class _Source implements ManifestSource {
  _Source(this.files);
  final Map<String, String> files;
  @override
  List<String> shippedNames() => const [];
  @override
  String? shipped(String name) => null;
  @override
  String? own(String name) => files[name];
}
