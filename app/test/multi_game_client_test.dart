// 07 J13, J13c, J1c: a client manifest that serves several games (e.g. Doom, Doom II, Odamex) installs an
// entry for one game key; the other games count as installed, join, launch and update with it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'library_test.dart' show library;
import 'support.dart';

const String od = '00000000-0000-4000-8000-0000000000a1';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('multigame'));
  tearDown(() => dir.deleteSync(recursive: true));

  String file(String name) {
    final p = '${dir.path}${Platform.pathSeparator}$name';
    File(p).writeAsStringSync('MZ');
    return p;
  }

  LibraryEntry odamex({String connect = '-connect <ADDRPORT> <PASSWORD>', String options = '-iwad doom1.wad'}) => LibraryEntry(id: od)
    ..title = 'Doom'
    ..gameKey = 'doom'
    ..clientName = 'Odamex'
    ..exePath = file('odamex.exe')
    ..path = dir.path
    ..connectArgs = connect
    ..launchOptions = options;

  test('Odamex installed for Doom: Doom II counts as installed, not as free to download; the hidden carrier game is no installed name', () {
    final lib = library(entries: [odamex()]);
    expect(lib.installed, containsAll(<String>['Doom', 'Doom II']));
    expect(gameRows(lib).available.map((r) => r.gameKey), isNot(contains('doom2')));
    expect(lib.executableVersionsFor('doom2').map((e) => e.id), [od]);
    expect(gameMenuRows(lib, 'doom2').map((r) => r.id), [od]);
  });

  test('a program added by hand for Doom is no client of Doom II', () {
    final e = odamex()..clientName = '';
    final lib = library(entries: [e]);
    expect(lib.installed, isNot(contains('Doom II')));
    expect(gameMenuRows(lib, 'doom2'), isEmpty);
  });

  test('a multi-game client installed for one game joins a server of another game it serves', () async {
    final clients = parseManifests(
      'game: quake3, openarena\n'
      'name: Shared Engine\n'
      'exe: engine.exe\n'
      'connect: +connect <ADDRPORT>\n'
      'items:\n'
      '  - name: Shared Engine\n'
      '    url: https://github.com/o/r/releases/download/v1.0/engine.zip\n'
      '    sha256: ${'a' * 64}\n'
      '    required: yes\n',
      'shared.yml',
      'windows',
    );
    final e = LibraryEntry(id: 'm1')
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..clientName = 'Shared Engine'
      ..exePath = file('engine.exe')
      ..connectArgs = '+connect <ADDRPORT>';
    final store = Library(MemLibFs(), '/user')..entries.add(e);
    final lib = AppLibrary(catalog, store, clients: clients, fs: MemLibFs());
    expect(lib.installed, containsAll(<String>['Quake 3 Arena', 'OpenArena']));
    expect(lib.joinEntries.single.also, contains('openarena'));
    final ui = ScriptUi(), launcher = FakeLauncher();
    final jc = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: lib);
    final row = ListRow(rec('OA DM', '198.51.100.9', 27960, game: 'OpenArena'), query: const Endpoint('198.51.100.9', 27960));
    final out = await jc.connect(row);
    expect(out.kind, 'started');
    expect(launcher.started.single.file, e.exePath);
    expect(launcher.started.single.args, containsAllInOrder(<String>['+connect', '198.51.100.9:27960']));
    jc.dispose();
  });

  test('a Doom II server starts Odamex with the Doom II data and the password after the address (J13c, J1c)', () async {
    file('doom1.wad');
    file('DOOM2.WAD');
    final lib = library(entries: [odamex()]);
    final ui = ScriptUi(), launcher = FakeLauncher();
    final jc = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: lib)
      ..carrierOf = (h, p) => 'odamex';
    final row = ListRow(rec('Coop', '198.51.100.7', 10666, game: 'Doom II', map: 'MAP01'), query: const Endpoint('198.51.100.7', 10666));
    final out = await jc.connect(row, force: true);
    expect(out.kind, 'started');
    expect(launcher.started.single.args, <String>['-iwad', 'doom2.wad', '-connect', '198.51.100.7:10666']);
    jc.dispose();
  });

  test('Launch of Doom II from the game menu swaps the Doom data for the Doom II data (J13c)', () {
    final lib = library(entries: [odamex()]);
    final r = gameMenuRows(lib, 'doom2').single;
    expect(launchRowFor(r, 'doom2', {'doom1.wad', 'doom2.wad'}).entry!.launchOptions, '-iwad doom2.wad');
    expect(launchRowFor(r, 'doom2', {'doom1.wad'}).entry!.launchOptions, '-iwad doom1.wad');
    expect(launchRowFor(r, 'doom', {'doom1.wad', 'doom2.wad'}), same(r));
    expect(r.entry!.launchOptions, '-iwad doom1.wad');
  });

  test('an installed client takes the join arguments of its manifest at the start (J1c)', () {
    final e = odamex(connect: '-connect <ADDRPORT>');
    library(entries: [e]).repairEntries();
    expect(e.connectArgs, '-connect <ADDRPORT> <PASSWORD>');
  });
}
