// Add a game, one way in (08 G50 to G62) through its model: an unknown game from a fake program, a fake server answering as
// Quake 3 on a port of its own, the join line by the join's own function, export, remove, import, the same game back.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/add_game.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

/// The shipped catalog files (games, redist) as a map.
Map<String, String> shippedData() => {
  for (final sub in ['games', 'redist'])
    for (final f in Directory('../data/$sub').listSync().whereType<File>()) '$sub/${f.uri.pathSegments.last}': f.readAsStringSync(),
};

final Map<String, String> shipped = shippedData();
final Set<String> shippedKeys = {for (final g in Catalog.build(MapCatalogFiles(shipped)).games) g.key};

const String sha = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';

/// A program file whose version resource names [product].
Uint8List exeNamed(String product) {
  final b = BytesBuilder()..add(<int>[0x4D, 0x5A, 0, 0]);
  void wide(String s) {
    for (final c in s.codeUnits) {
      b
        ..addByte(c & 0xFF)
        ..addByte(c >> 8);
    }
  }

  wide('ProductName\x00');
  while (b.length % 4 != 0) {
    b.addByte(0);
  }
  wide('$product\x00');
  return b.takeBytes();
}

/// The first bytes of a PNG of [w] x [h] (signature and IHDR).
Uint8List pngHead(int w, int h) => Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, w >> 8, w & 255, 0, 0, h >> 8, h & 255, 8, 6, 0, 0, 0]);

List<int> q3Status(String vars) => [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('statusResponse\n$vars\n0 50 "player"\n')];

class MemManifests implements ManifestSource {
  MemManifests(this.fs);
  final MemLibFs fs;
  @override
  List<String> shippedNames() => [for (final f in Directory('../data/gamedownloader').listSync().whereType<File>()) f.uri.pathSegments.last];
  @override
  String? shipped(String name) => File('../data/gamedownloader/$name').readAsStringSync();
  @override
  String? own(String name) {
    final b = fs.read('/user/gamedownloader/$name', max: 65536);
    return b == null ? null : utf8.decode(b);
  }
}

/// One world: memory files, a catalog that is read again from them, a fake network with one Quake 3 engine server.
class World {
  World({MemLibFs? files}) : fs = files ?? MemLibFs() {
    lib = AppLibrary(
      catalog,
      Library(fs, '/user'),
      fs: fs,
      clients: clientsNow(),
      loadClients: clientsNow,
    );
    fake.udpServer('203.0.113.7', 29070).onPrefix(
      [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getstatus')],
      [q3Status(r'\sv_hostname\Hut Arena\mapname\hut1\sv_maxclients\16\gamename\hutfab\protocol\71')],
    );
    sys = AddGameSys(
      lib: lib,
      dataDir: '/user',
      shippedKeys: shippedKeys,
      ask: (h, p) => clock.run(() => Detector(Queries(QueryEnv(catalog: catalog, net: net, clock: clock))).detectAll(h, p)),
      decode: (b) async => (px32: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 32]), px16: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 16])),
      reload: () => catalog.reload(build()),
    );
  }

  final MemLibFs fs;
  late final Catalog catalog = build();
  late final AppLibrary lib;
  late final AddGameSys sys;
  final FakeClock clock = FakeClock();
  late final FakeNetwork fake = FakeNetwork(clock);
  late final CountingNetwork net = CountingNetwork(fake, clock);

  Catalog build() {
    final b = fs.read('/user/games_user.yml', max: 4 << 20);
    return Catalog.build(MapCatalogFiles(shipped, {if (b != null) 'games_user.yml': utf8.decode(b)}));
  }

  List<ClientManifest> clientsNow() => loadManifests(MemManifests(fs), 'windows', ownNames: fs.files('/user/gamedownloader'));

  String? text(String p) {
    final b = fs.read(p, max: 4 << 20);
    return b == null ? null : utf8.decode(b);
  }
}

void main() {
  test('08 G50 to G59: an unknown game end to end: program, name, server, join, add, export, remove, import', () async {
    final w = World();
    w.fs.put('/games/hut/hut.exe', exeNamed('Hut Shooter'));
    final f = AddGameFlow(w.sys);

    // step 1: not recognised
    await f.takeFile('/games/hut/hut.exe');
    expect(f.recognized, isNull);
    expect(f.ties, isEmpty);
    expect(await f.next(), isTrue);
    // step 2: the product name
    expect(f.step, AddStep.name);
    expect(f.name, 'Hut Shooter');
    expect(await f.next(), isTrue);
    // step 3: one address, one pass, only that address
    expect(f.step, AddStep.servers);
    f.address = '203.0.113.7';
    await f.find();
    expect(f.note, 'Add the port: host:port.');
    expect(w.net.sent, isEmpty);
    f.address = '203.0.113.7:29070';
    await f.find();
    expect(f.found.single.family, 'q3');
    expect(f.found.single.claimedBy, isNull);
    expect(f.note, 'Found: Hut Arena, hut1, 1/16 players.');
    expect({for (final p in w.net.sent) p.to.host}, {'203.0.113.7'}, reason: '08 G53: only the typed address');
    expect(w.net.sent.length, lessThanOrEqualTo(40), reason: '02 rule 80a: one pass');
    expect(await f.next(), isTrue);
    // step 4: the Quake 3 family preselects +connect and +set password; the preview is the real join line
    expect(f.step, AddStep.join);
    expect((f.joinForm, f.passwordForm), (0, 2));
    expect(f.preview, 'hut.exe +set password <PASSWORD> +connect 203.0.113.7:29070');
    expect(f.previewOf(1), 'hut.exe +set password <PASSWORD> -connect 203.0.113.7:29070');
    expect(f.previewOf(2, password: 3), 'hut.exe 203.0.113.7:29070?password=<PASSWORD>');
    expect(f.previewOf(1, password: 3), '', reason: '?password= only with the bare address');
    expect(await f.next(), isTrue);
    // step 5: summary
    expect(f.step, AddStep.more);
    expect(f.summary(), ['Name: Hut Shooter', 'Servers: Quake 3 style on port 29070', 'Joins with: +connect <ADDRPORT>, password +set password X', 'Download: none']);
    f.downloadLink = 'https://files.hut.example/hut-1.0.zip';
    expect(f.summary().last, 'Download: none', reason: 'no SHA-256 yet');
    f.downloadSha = sha;
    expect(f.summary().last, 'Download: files.hut.example');
    f.icon = (px32: pngHead(32, 32), px16: pngHead(16, 16));
    expect(await f.add(), isNull);

    // G56: written into the data folder, read again, the entry made
    final key = f.addedKey;
    expect(key, 'hutshooter');
    expect(w.text('/user/games_user.yml'), contains('  hutshooter:\n    title: Hut Shooter\n'));
    expect(w.text('/user/games_user.yml'), contains('    own_hutshooter:\n'));
    expect(w.text('/user/gamedownloader/own-hutshooter.yml'), contains('url: https://files.hut.example/hut-1.0.zip'));
    expect(w.fs.read('/user/icons/game-hutshooter-32.png', max: 100), pngHead(32, 32));
    final d = w.catalog.byKey(key)!;
    expect(d.family, 'q3');
    expect(d.lanPorts, [29070]);
    final e = w.lib.lib.entries.singleWhere((x) => x.gameKey == key);
    expect(e.exePath, '/games/hut/hut.exe');
    expect(joinArgsFor(JoinTemplates(w.catalog), d, '203.0.113.7', 29070, password: 'secret'), ['+set', 'password', 'secret', '+connect', '203.0.113.7:29070']);
    // a password that could start a second command never goes (07 J3), a server name is one argument
    expect(joinArgsFor(JoinTemplates(w.catalog), d, '203.0.113.7', 29070, password: 'a +exec x'), ['+connect', '203.0.113.7:29070']);
    // G61: Install Client works for the own game; the host is shown
    final m = w.lib.clientsOf(key).single;
    expect(validFetchSpec(m.source), isTrue);
    expect(specHost(m.source), 'files.hut.example');
    expect(InstallPlan(d, w.lib.clientsOf(key)).rows().map((r) => r.text), contains('Downloads from files.hut.example'));
    expect(w.lib.userIcon('Hut Shooter', ''), 'file:/user/icons/game-hutshooter', reason: 'G56: the icon of the game');
    expect(w.sys.isOwn(key), isTrue);
    expect(w.sys.isOwn('quake3'), isFalse);

    // G58: export
    final x = AddGameFlow(w.sys);
    expect(x.export(key, '/out'), isNull);
    expect(w.fs.exists('/out/Hut Shooter.rehlsw-game.yml'), isTrue);
    expect(w.fs.read('/out/Hut Shooter.png', max: 100), pngHead(32, 32));
    expect(x.export(key, '/out'), 'exists', reason: 'asked before it is replaced');
    expect(x.export(key, '/out', replace: true), isNull);

    // G57: remove
    expect(x.remove(key), isNull);
    expect(w.catalog.byKey(key), isNull);
    expect(w.lib.lib.entries.where((e) => e.gameKey == key), isEmpty);
    expect(w.fs.exists('/user/gamedownloader/own-hutshooter.yml'), isFalse);
    expect(w.fs.exists('/user/icons/game-hutshooter-32.png'), isFalse);
    expect(w.text('/user/games_user.yml'), isNot(contains('hutshooter')));
    expect(w.lib.clientsOf(key), isEmpty);

    // G59: import: what it holds first, nothing written before Add
    final before = Map<String, Uint8List>.of(w.fs.fileData);
    final i = AddGameFlow(w.sys);
    await i.takeFile('/out/Hut Shooter.rehlsw-game.yml');
    expect(i.step, AddStep.import);
    expect(i.importLines(), [
      'Name: Hut Shooter',
      'Servers: Quake 3 style on port 29070',
      'Joins with: +set password <PASSWORD> +connect <ADDRPORT>',
      'Downloads from: files.hut.example',
    ]);
    expect(i.importReplaces, isFalse);
    expect(w.fs.fileData.keys.toSet(), before.keys.toSet(), reason: 'nothing written before Add');
    expect(i.applyImport(), isNull);
    final back = w.catalog.byKey(key)!;
    expect((back.name, back.family, back.templateKey), (d.name, d.family, d.templateKey));
    expect(back.lanPorts, d.lanPorts);
    expect(joinArgsFor(JoinTemplates(w.catalog), back, '203.0.113.7', 29070, password: 'secret'), ['+set', 'password', 'secret', '+connect', '203.0.113.7:29070']);
    expect(w.lib.clientsOf(key).single.source, m.source);
    expect(w.fs.read('/user/icons/game-hutshooter-32.png', max: 100), [0x89, 0x50, 0x4E, 0x47, 32], reason: 'the picture beside it, decoded');
    // the same file again: an own game of that key, the window asks first
    final again = AddGameFlow(w.sys);
    await again.takeFile('/out/Hut Shooter.rehlsw-game.yml');
    expect(again.importReplaces, isTrue);
    expect(again.applyImport(), 'Hut Shooter exists already.');
    expect(again.applyImport(replace: true), isNull);
  });

  test('08 G51: a known program is recognised and added as before; a tie names both', () async {
    final w = World();
    w.fs.put('/games/q3/quake3.exe', <int>[0x4D, 0x5A, 0, 0]);
    final f = AddGameFlow(w.sys);
    await f.takeFile('/games/q3/quake3.exe');
    expect(f.recognized?.key, 'quake3');
    expect(f.addKnown(), isNotEmpty);
    expect(w.lib.lib.entries.single.gameKey, 'quake3');
    w.fs.put('/games/x/readme.txt', <int>[1]);
    await f.takeFile('/games/x/readme.txt');
    expect(f.note, 'This is not a program file.');
    w.fs.put('/games/x/fake.exe', <int>[0x50, 0x4B]);
    await f.takeFile('/games/x/fake.exe');
    expect(f.note, 'This is not a program file.');
    await f.takeFile('/games/x/missing.exe');
    expect(f.note, 'The file cannot be read.');
  });

  test('08 G52: Add without servers is a launcher entry; a name of another game is refused', () async {
    final w = World();
    w.fs.put('/games/tool/tool.exe', exeNamed('Quake 3 Arena'));
    final f = AddGameFlow(w.sys);
    await f.takeFile('/games/tool/tool.exe');
    await f.next();
    expect(await f.next(), isFalse);
    expect(f.note, 'A game with this name already exists.');
    f.name = 'My Tool';
    expect(await f.addWithoutServers(), isNull);
    final d = w.catalog.byKey(f.addedKey)!;
    expect(d.lanPorts, isEmpty);
    expect((d.onlineSource, d.templateKey), ('', ''));
    expect(w.lib.lib.entries.single.gameKey, f.addedKey);
  });

  test('08 G53: an answer a known game claims offers that game', () async {
    final w = World();
    w.fake.udpServer('203.0.113.8', 27015).onPrefix(
      [0xFF, 0xFF, 0xFF, 0xFF, 0x54],
      [File('../tests/golden/02-queries/a2s-info-cs16/answer.bin').readAsBytesSync()],
    );
    w.fs.put('/games/cs/cs.exe', exeNamed('CS Thing'));
    final f = AddGameFlow(w.sys);
    await f.takeFile('/games/cs/cs.exe');
    await f.next();
    await f.next();
    f.address = '203.0.113.8:27015';
    await f.find();
    expect(f.found.single.claimedBy, isNotNull);
    expect(f.note, 'This is a ${f.found.single.claimedBy!.name} server.');
    expect(await f.next(), isFalse);
    expect(f.addToClaimed(), isNotEmpty);
    expect(w.lib.lib.entries.single.gameKey, f.found.single.claimedBy!.key);
  });

  test('08 G53: no answer; Skip goes on without servers', () async {
    final w = World();
    w.fs.put('/games/a/a.exe', exeNamed('Silent Game'));
    final f = AddGameFlow(w.sys);
    await f.takeFile('/games/a/a.exe');
    await f.next();
    await f.next();
    f.address = '203.0.113.99:5555';
    await f.find();
    expect(f.note, "No answer. The server may be off, or reHLSW does not know this game's query yet.");
    expect(await f.next(), isFalse);
    f.skipFind();
    expect(await f.next(), isTrue);
    expect(f.step, AddStep.join);
  });

  test('08 G54: Other with placeholders; hostile own forms refused', () async {
    final w = World();
    w.fs.put('/games/a/a.exe', exeNamed('Odd Game'));
    final f = AddGameFlow(w.sys)..exe = '/games/a/a.exe'..name = 'Odd Game';
    f.joinForm = 4;
    f.otherJoin = '-host <HOST> -port <PORT>';
    expect(f.preview, 'a.exe -host 192.168.1.10 -port 27015');
    f.otherJoin = r'-host <HOST> & calc.exe';
    expect(f.templateProblem(), isNotNull);
    f.otherJoin = '-host';
    expect(f.templateProblem(), 'The join arguments must name the address.');
    f
      ..otherJoin = '-host <HOST>'
      ..passwordForm = 5
      ..ownPassword = '-pass';
    expect(f.templateProblem(), isNotNull);
    f.ownPassword = '-pass <PASSWORD>';
    expect(f.templateProblem(), isNull);
  });

  test('08 G57: Edit game keeps the program and replaces the blocks', () async {
    final w = World();
    w.fs.put('/games/hut/hut.exe', exeNamed('Hut Shooter'));
    final f = AddGameFlow(w.sys);
    await f.takeFile('/games/hut/hut.exe');
    await f.next();
    await f.next();
    f.skipFind();
    await f.next();
    await f.next();
    expect(await f.add(), isNull);
    final e = AddGameFlow(w.sys)..edit(f.addedKey);
    expect((e.step, e.name, e.exe), (AddStep.name, 'Hut Shooter', '/games/hut/hut.exe'));
    e
      ..name = 'Hut Shooter Gold'
      ..joinForm = 1;
    expect(await e.next(), isTrue);
    e.skipFind();
    await e.next();
    await e.next();
    expect(await e.add(), isNull);
    expect(w.catalog.byKey(f.addedKey)!.name, 'Hut Shooter Gold');
    expect(RegExp('^  hutshooter:', multiLine: true).allMatches(w.text('/user/games_user.yml')!).length, 1);
    expect(w.lib.lib.entries.length, 1);
  });

  test('08 G59: hostile import files leave the data folder untouched', () async {
    final w = World();
    const good = 'rehlsw-game: 1\ngames:\n  hutx:\n    title: Hut X\n    query:\n      family: q3\n';
    final hostile = <String>[
      '${good}masters:\n  won2: [evil.example]\n',
      '$good    identify:\n      priority: 9999\n',
      '${good}client:\n  name: H\n  exe: h.exe\n  url: https://evil.example/h.zip\n',
      '${good}client:\n  name: H\n  exe: h.exe\n  url: https://evil.example/h.zip\n  sha256: $sha\n  installer: yes\n',
      good.replaceFirst('hutx', 'quake3'),
      good.replaceFirst('family: q3', 'family: q3\n    join:\n      args: <ADDRPORT> +exec evil.cfg;quit'),
      '${good}join-templates:\n  games:\n    own_hutx:\n      name: X\n      file: ../../windows/system32/cmd.exe\n      connect: [<CONNECTADDRPORT>]\n',
    ];
    for (final (n, t) in hostile.indexed) {
      w.fs.put('/in/$n.rehlsw-game.yml', utf8.encode(t));
    }
    w.fs.put('/in/big.rehlsw-game.yml', Uint8List(300 * 1024));
    final before = w.fs.fileData.keys.toSet();
    for (final p in [for (var n = 0; n < hostile.length; n++) '/in/$n.rehlsw-game.yml', '/in/big.rehlsw-game.yml']) {
      final f = AddGameFlow(w.sys);
      await f.takeFile(p);
      expect(f.imported, isNull, reason: p);
      expect(f.note, isNotEmpty, reason: p);
      expect(f.applyImport(), 'Nothing to add.');
    }
    expect(w.fs.fileData.keys.toSet(), before);
    // a big picture beside a good file is left out (header before decoding)
    w.fs.put('/in/ok.rehlsw-game.yml', utf8.encode(good));
    final png = Uint8List(64)..setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 0x10, 0, 0, 0, 0x10, 0]);
    w.fs.put('/in/ok.png', png);
    final f = AddGameFlow(w.sys);
    await f.takeFile('/in/ok.rehlsw-game.yml');
    expect(f.imported, isNotNull);
    expect(f.importedIcon, isNull, reason: '4096 x 4096 by its header');
  });
}
