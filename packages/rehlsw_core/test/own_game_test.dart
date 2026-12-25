/// Own games of Add a game: the join template block (01 rule 46a), own client files (08 G61), the game file and its checks
/// (08 G58 to G60). Every hostile field of a stranger's file is refused before anything is written.
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedData;

const String sha = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';

Catalog withUser(String gamesUser) => Catalog.build(MapCatalogFiles(shippedData(), {'games_user.yml': gamesUser}));

const OwnTemplate hutTpl = OwnTemplate(name: 'Hut Shooter', file: 'hut.exe', connect: ['+connect', '<CONNECTADDRPORT>'], password: ['+set', 'password', '<PASSWORD>']);
const GameDef hut = GameDef(key: 'hutshooter', name: 'Hut Shooter', family: 'q3', lanPorts: [29070], onlineSource: 'dp:master.hut.example/27950/71', templateKey: 'own_hutshooter');

String share({String game = '', String tpl = '', String client = '', String top = ''}) => '''
rehlsw-game: 1
games:
  hutshooter:
    title: Hut Shooter
    query:
      family: q3
      lan-ports: 29070
    join:
      template: own_hutshooter
$game
join-templates:
  games:
    own_hutshooter:
      name: Hut Shooter
      type: Parameter
      connect: [+connect, <CONNECTADDRPORT>]
$tpl
$client
$top
''';

Catalog? _base;

ShareRead read(String text, {Catalog? c, bool own = false}) =>
    readShareFile(text, 'hut.rehlsw-game.yml', families: const {'q3', 'goldsrc', 'gs1', 'gs3', 'q2', 'qw', 'd3', 'tpl'}, catalog: c ?? (_base ??= withUser("")), isOwn: (_) => own);

void main() {
  group('01 rule 46a: the template block', () {
    final block = emitOwnTemplate('own_hutshooter', hutTpl);
    test('an empty file gets join-templates and games', () {
      final r = upsertNestedBlock('', const ['join-templates', 'games'], 'own_hutshooter', block);
      expect(r.error, isNull);
      expect(r.text, startsWith('join-templates:\n  games:\n    own_hutshooter:\n'));
    });

    test('a file with games and other templates keeps every other line; the catalog reads the template', () {
      final g = upsertGameText('# mine\nmasters:\n  won2: [a.example]\n', hut).text!;
      final withOther = '${g}join-templates:\n  games:\n    MINE:\n      name: Mine\n      connect: [x, <CONNECTADDRPORT>]\n  lists:\n    L: []\n';
      final r = upsertNestedBlock(withOther, const ['join-templates', 'games'], 'own_hutshooter', block).text!;
      expect(r, contains('# mine\nmasters:\n  won2: [a.example]\n'));
      expect(r, contains('    MINE:\n      name: Mine\n'));
      expect(r, contains('  lists:\n    L: []'));
      final c = withUser(r);
      expect(c.problems, isEmpty);
      final t = JoinTemplates(c);
      final d = c.byKey('hutshooter')!;
      expect(joinArgsFor(t, d, '203.0.113.5', 29070, password: 'abc'), ['+set', 'password', 'abc', '+connect', '203.0.113.5:29070']);
      // replaced, not doubled
      final again = upsertNestedBlock(r, const ['join-templates', 'games'], 'own_hutshooter',
          emitOwnTemplate('own_hutshooter', const OwnTemplate(name: 'Hut Shooter', connect: ['-connect', '<CONNECTADDRPORT>']))).text!;
      expect('own_hutshooter:'.allMatches(again).length, 1);
      expect(joinArgsFor(JoinTemplates(withUser(again)), withUser(again).byKey('hutshooter')!, '203.0.113.5', 29070), ['-connect', '203.0.113.5:29070']);
      // removed: only its block
      final gone = removeNestedBlock(again, const ['join-templates', 'games'], 'own_hutshooter')!;
      expect(gone, isNot(contains('own_hutshooter:')));
      expect(gone, contains('    MINE:'));
    });

    test('join-templates without games gets games; a broken file is never written over', () {
      final r = upsertNestedBlock('join-templates:\n  lists:\n    L: []\n', const ['join-templates', 'games'], 'own_x', emitOwnTemplate('own_x', hutTpl)).text!;
      expect(withUser(r).problems, isEmpty);
      expect(upsertNestedBlock('games:\n\tx: 1\n', const ['join-templates', 'games'], 'own_x', block).error, contains('Fix it first'));
    });
  });

  group('08 G60: own join arguments', () {
    test('placeholders and short words pass', () {
      for (final a in ['+connect', '<CONNECTADDRPORT>', '<CONNECTADDRPORT>?password=<PASSWORD>', '-p', '+set', '-port=<CONNECTPORT>']) {
        expect(ownArgOk(a, templatePlaceholders), isTrue, reason: a);
      }
    });
    test('hostile arguments are refused', () {
      for (final a in ['', 'a b', '"x"', r'..\..\cmd.exe', '/c', 'mtasa://<CONNECTADDRPORT>', '@file', '%TEMP%', '<GAMEDIR>', '<PLAYERNAME>', 'x' * 33, '+exec;rm', "it's"]) {
        expect(ownArgOk(a, templatePlaceholders), isFalse, reason: a);
      }
    });
    test('template fields', () {
      expect(checkOwnTemplate(hutTpl.toSection()), isNull);
      expect(checkOwnTemplate({...hutTpl.toSection(), 'install': ['HKEY_LOCAL_MACHINE\\x | a.exe']}), contains('install'));
      expect(checkOwnTemplate({...hutTpl.toSection(), 'sub': r'\..\..'}), contains('sub'));
      expect(checkOwnTemplate({...hutTpl.toSection(), 'file': r'..\cmd.exe'}), contains('file'));
      expect(checkOwnTemplate({...hutTpl.toSection(), 'type': 'HL'}), contains('type'));
      expect(checkOwnTemplate({...hutTpl.toSection(), 'connect': ['+connect']}), contains('address'));
      expect(checkOwnTemplate({...hutTpl.toSection(), 'connect': List.filled(7, '<CONNECTADDRPORT>')}), isNotNull);
      expect(checkOwnTemplate({...hutTpl.toSection(), 'password': ['+password']}), isNotNull);
    });
  });

  group('08 G61: own client files', () {
    const c = OwnClient(name: 'Hut Shooter 1.0', exe: 'hut.exe', url: 'https://files.hut.example/hut-1.0.zip', sha256: sha);
    test('any https host with its SHA-256', () {
      expect(checkOwnClient('hutshooter', c), isNull);
      final m = parseManifests(emitOwnManifest('hutshooter', c), 'own-hutshooter.yml', 'windows', own: true).single;
      expect(m.source, 'own:https://files.hut.example/hut-1.0.zip#$sha');
      expect(specHost(m.source), 'files.hut.example');
      expect(specPage(m.source), 'https://files.hut.example/');
      expect(validFetchSpec(m.source), isTrue);
      expect(specOrigin(m.source), 'own:files.hut.example');
    });
    test('without SHA-256, with md5 only, http, an address or localhost: refused', () {
      expect(checkOwnClient('hutshooter', const OwnClient(name: 'H', exe: 'hut.exe', url: 'https://files.hut.example/h.zip')), 'A download from files.hut.example needs its SHA-256.');
      expect(() => parseManifests('game: hutshooter\nname: H\nexe: h.exe\nitems:\n  - name: H\n    url: https://files.hut.example/h.zip\n    md5: 0123456789abcdef0123456789abcdef\n    required: yes\n', 'own-hutshooter.yml', 'windows', own: true),
          throwsA(isA<ManifestError>()));
      for (final u in ['http://files.hut.example/h.zip', 'https://192.168.1.2/h.zip', 'https://localhost/h.zip', 'https://x.localhost/h.zip', 'file:///c:/h.zip']) {
        expect(checkOwnClient('hutshooter', OwnClient(name: 'H', exe: 'hut.exe', url: u, sha256: sha)), isNotNull, reason: u);
      }
      expect(checkOwnClient('hutshooter', const OwnClient(name: 'H', exe: r'..\x.exe', url: 'https://files.hut.example/h.zip', sha256: sha)), isNotNull);
    });
    test('a shipped manifest never takes another host (G27 unchanged)', () {
      expect(() => parseManifests(emitOwnManifest('hutshooter', c), 'hut.yml', 'windows'), throwsA(isA<ManifestError>()));
    });
    test('fields that start programs or claim to be official are refused', () {
      for (final f in ['installer: yes', 'manual: yes', 'eula: https://github.com/x', 'options: -x', 'launch: -x', 'steam: 10', 'official: yes', 'connect: +connect <ADDRPORT>']) {
        final t = emitOwnManifest('hutshooter', c).replaceFirst('items:', '$f\nitems:');
        expect(() => parseManifests(t, 'own-hutshooter.yml', 'windows', own: true), throwsA(isA<ManifestError>()), reason: f);
      }
    });
    test('loadManifests reads own-*.yml after the shipped ones; a broken one is named', () {
      final src = _Own({'own-hutshooter.yml': emitOwnManifest('hutshooter', c), 'own-bad.yml': 'game: bad\n', 'other.yml': emitOwnManifest('other', c)});
      final problems = <String>[];
      final l = loadManifests(src, 'windows', problems: problems, ownNames: src.files.keys.toList());
      expect([for (final m in l) m.game], ['hutshooter']);
      expect(problems.single, startsWith('own-bad.yml'));
    });
  });

  test('08 G61, G33e, G34b: an own client takes the fields of the shipped client files; the game file carries them', () {
    const c = OwnClient(name: 'Hut 1.0', title: 'Hut Shooter', exe: 'bin/x64/hut.exe', url: 'https://files.hut.example/hut.zip', sha256: sha, strip: 1, startInInstall: true, inner: 'data.zip');
    expect(checkOwnClient('hutshooter', c), isNull);
    final m = parseManifests(emitOwnManifest('hutshooter', c), 'own-hutshooter.yml', 'windows', own: true).single;
    expect((m.exe, m.title, m.startInInstall, m.client!.inner), ('bin/x64/hut.exe', 'Hut Shooter', true, 'data.zip'));
    final back = readOwnClient(emitOwnManifest('hutshooter', c))!;
    expect((back.exe, back.title, back.startInInstall, back.inner, back.strip), (c.exe, c.title, true, 'data.zip', 1));
    final r = read(emitShareFile(hut, template: hutTpl, client: c));
    expect(r.error, isNull);
    expect((r.client!.exe, r.client!.startInInstall, r.client!.inner), ('bin/x64/hut.exe', true, 'data.zip'));
    for (final bad in ['../hut.exe', 'a/b/c/d/hut.exe', r'bin\hut.exe', 'bin/hut.bat']) {
      expect(checkOwnClient('hutshooter', OwnClient(name: 'H', exe: bad, url: c.url, sha256: sha)), isNotNull, reason: bad);
    }
    expect(checkOwnClient('hutshooter', const OwnClient(name: 'H', exe: 'h.exe', url: 'https://files.hut.example/h.zip', sha256: sha, inner: '../x.zip')), isNotNull);
  });

  group('08 G58, G59: the game file', () {
    test('export and import give the same game', () {
      const c = OwnClient(name: 'Hut Shooter 1.0', exe: 'hut.exe', url: 'https://files.hut.example/hut-1.0.zip', sha256: sha, strip: 1);
      final text = emitShareFile(hut, template: hutTpl, client: c);
      final r = read(text);
      expect(r.error, isNull);
      expect(r.game!.key, 'hutshooter');
      expect(r.game!.name, 'Hut Shooter');
      expect(r.game!.family, 'q3');
      expect(r.game!.lanPorts, [29070]);
      expect(r.game!.onlineSource, hut.onlineSource);
      expect(r.template!.connect, hutTpl.connect);
      expect(r.template!.password, hutTpl.password);
      expect(r.template!.file, 'hut.exe');
      expect((r.client!.url, r.client!.sha256, r.client!.strip), (c.url, sha, 1));
      expect(listHostsOf(r.game!), ['master.hut.example']);
    });

    test('hostile files: every field', () {
      final cases = <String, String>{
        'top masters (user master slots)': share(top: 'masters:\n  won2: [evil.example]'),
        'top rcon section': share(top: 'rcon:\n  x: y'),
        'top launchers': share(top: 'launchers:\n  x: y'),
        'two games': share(game: '  other:\n    title: Other'),
        'identify rules (take other servers)': share(game: '    identify:\n      priority: 9999\n      match:\n        - name: .*'),
        'steam app': share(game: '    steam: 440'),
        'download page': share(game: '    download: https://evil.example/'),
        'config program': share(game: '    config: ../../cmd.exe'),
        'redist': share(game: '    redist: directx9'),
        'icon': share(game: '    icon: ../../x.png'),
        'hidden': share(game: '    hidden: yes'),
        'names': share(game: '    names:\n      - name: x'),
        'join args with a path': share(game: '    keywords: x').replaceFirst('      template: own_hutshooter', r'      args: ..\..\cmd.exe /c'),
        'template install hint': share(tpl: "      install: ['HKEY_LOCAL_MACHINE\\x | cmd.exe']"),
        'template sub folder': share(tpl: '      sub: ..'),
        'template file path': share(tpl: r'      file: ..\cmd.exe'),
        'template game folder arg': share(tpl: '      game: [+set, fs_game, <GAMEDIR>]'),
        'template player name arg': share(tpl: '      name_: [+name, <PLAYERNAME>]'),
        'template password arg with a blank': share(tpl: "      password: ['+password <PASSWORD>']"),
        'template of another name': share().replaceFirst('    own_hutshooter:\n      name', '    Q3:\n      name'),
        'join-templates lists': share(top: 'join-templates2: x').replaceFirst('join-templates2: x', ''),
        'client installer': share(client: 'client:\n  name: H\n  exe: h.exe\n  url: https://files.hut.example/h.zip\n  sha256: $sha\n  installer: yes'),
        'client without sha': share(client: 'client:\n  name: H\n  exe: h.exe\n  url: https://files.hut.example/h.zip'),
        'client exe path': share(client: 'client:\n  name: H\n  exe: ../h.exe\n  url: https://files.hut.example/h.zip\n  sha256: $sha'),
        'client http': share(client: 'client:\n  name: H\n  exe: h.exe\n  url: http://files.hut.example/h.zip\n  sha256: $sha'),
        'unknown family': share().replaceFirst('family: q3', 'family: evil'),
        'old key': share().replaceAll('hutshooter', 'id_q3'),
        'shipped key': share().replaceAll('hutshooter', 'quake3').replaceAll('Hut Shooter', 'My Q3'),
        'name of a shipped game': share().replaceAll('Hut Shooter', 'Quake 3 Arena'),
        'key with a path': share().replaceAll('hutshooter', '../evil'),
        'no mark': share().replaceFirst('rehlsw-game: 1', ''),
        'tab': share().replaceFirst('    title:', '\ttitle:'),
        'anchor': share(top: 'x: &a b'),
        'too large': share(top: '# ${'x' * (300 * 1024)}'),
        'deep': share(top: 'client:${List.generate(30, (i) => '\n${'  ' * (i + 1)}a$i:').join()}'),
      };
      cases['join-templates lists'] = share().replaceFirst('join-templates:\n  games:', 'join-templates:\n  lists:\n    Q3: []\n  games:');
      for (final e in cases.entries) {
        final r = read(e.value);
        expect(r.error, isNotNull, reason: e.key);
        if (Platform.environment["SHOW"] == "1") print("${e.key}: ${r.error}");
        expect(r.game, isNull, reason: e.key);
      }
    });

    test('a key of an own game is allowed (the window asks before replacing); of a shipped game never', () {
      final c = withUser(upsertGameText('', hut).text!);
      expect(read(share(), c: c, own: false).error, contains('is already a game of reHLSW'));
      expect(read(share(), c: c, own: true).error, isNull);
    });
  });

  test('08 G59: 3000 mutated game files never throw, nothing hostile passes', () {
    final base = emitShareFile(hut, template: hutTpl, client: const OwnClient(name: 'H', exe: 'hut.exe', url: 'https://files.hut.example/h.zip', sha256: sha));
    final rnd = Random(7);
    const bits = ['\t', '\n', ':', ' ', '[', ']', '<PASSWORD>', '&', '*', '"', "'", '#', '- ', '..', '/', r'\', 'install: x', '\u0000', 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'];
    for (var i = 0; i < 3000; i++) {
      final at = rnd.nextInt(base.length);
      final cut = rnd.nextInt(8);
      final t = base.substring(0, at) + bits[rnd.nextInt(bits.length)] + base.substring((at + cut).clamp(0, base.length));
      final r = read(t);
      if (r.error == null) {
        expect(checkOwnTemplate(r.template?.toSection() ?? hutTpl.toSection()), isNull);
        expect(checkOwnJoinArgs(r.game!.joinArgs), isNull);
      }
    }
  });

  group('08 G51, G52: tie and product name', () {
    test('versionTextIn reads ProductName, refuses control characters', () {
      List<int> wide(String s) => [for (final u in s.codeUnits) ...[u & 0xFF, u >> 8]];
      final b = <int>[0x4D, 0x5A, 0, 0, ...wide('ProductName\x00')];
      while (b.length % 4 != 0) {
        b.add(0);
      }
      b.addAll(wide('Hut Shooter\x00'));
      expect(GameVersions.versionTextIn(Uint8ListOf(b), 'ProductName'), 'Hut Shooter');
      final bad = [...b.sublist(0, b.length - wide('Hut Shooter\x00').length), ...wide('Hut\x07x\x00')];
      expect(GameVersions.versionTextIn(Uint8ListOf(bad), 'ProductName'), '');
    });
  });
}

Uint8List Uint8ListOf(List<int> l) => Uint8List.fromList(l);

class _Own implements ManifestSource {
  _Own(this.files);
  final Map<String, String> files;
  @override
  List<String> shippedNames() => const [];
  @override
  String? shipped(String name) => null;
  @override
  String? own(String name) => files[name];
}
