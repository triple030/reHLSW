// Add a game and Find installed games (08 G18): hl.exe brings its base game and its mods, titled by the version of hl.exe,
// each with the default parameters of its template. Two installs of different versions are told apart in the Games list.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

/// A program file whose version resource says [version] ("1, 0, 1, 6").
Uint8List exeWithVersion(String version) {
  final b = BytesBuilder()..add(<int>[0x4D, 0x5A, 0, 0]);
  void wide(String s) {
    for (final c in s.codeUnits) {
      b
        ..addByte(c & 0xFF)
        ..addByte(c >> 8);
    }
  }

  wide('FileVersion\x00');
  while (b.length % 4 != 0) {
    b.addByte(0);
  }
  wide('$version\x00');
  return b.takeBytes();
}

const String defaults = '-console -noforcemaccel -noforcemparms -noforcemspd';

AppLibrary make(MemLibFs fs) => AppLibrary(catalog, Library(fs, '/user'), fs: fs);

void main() {
  final won = catalog.byKey('halflife_won')!;

  test('hl.exe: base game and mods, titled by its version, with the default parameters', () {
    final fs = MemLibFs()
      ..put('/games/hl1016/hl.exe', exeWithVersion('1, 0, 1, 6'))
      ..put('/games/hl1016/valve/liblist.gam', <int>[1])
      ..put('/games/hl1016/cstrike/liblist.gam', <int>[1]);
    final app = make(fs);
    final added = app.addExe(won, '/games/hl1016/hl.exe', title: won.name);
    final all = app.lib.entries;
    expect(all.map((e) => e.title), contains('Half-Life (WON 1.0.1.6)'));
    final base = all.firstWhere((e) => e.title == 'Half-Life (WON 1.0.1.6)');
    expect(added!.id, base.id);
    expect(base.launchOptions, defaults);
    final mod = all.firstWhere((e) => app.lib.modOf(e) == 'cstrike');
    expect(mod.title, endsWith('(WON 1.0.1.6)'));
    expect(mod.launchOptions, '-game cstrike $defaults');
    expect(all.length, 2);
    // the same program again adds nothing
    app.addExe(won, '/games/hl1016/hl.exe', title: won.name);
    expect(app.lib.entries.length, 2);
  });

  test('08 G18b: a mod folder with blanks is an entry; its launch option is one quoted argument and keeps the default parameters', () {
    final fs = MemLibFs()
      ..put('/games/hl/hl.exe', exeWithVersion('1, 1, 1, 0'))
      ..put('/games/hl/Science and Industry/liblist.gam', <int>[1])
      ..put('/games/hl/x +exec evil/liblist.gam', <int>[1]);
    final app = make(fs);
    app.addExe(won, '/games/hl/hl.exe', title: won.name);
    expect(app.lib.entries.length, 2, reason: 'the base game and the one mod whose name is no further argument');
    final mod = app.lib.entries.firstWhere((e) => app.lib.modOf(e) == 'Science and Industry');
    expect(mod.launchOptions, '-game "Science and Industry" $defaults');
    expect(splitOptions(mod.launchOptions).take(2), <String>['-game', 'Science and Industry']);
    // an entry made before the default parameters gets them once, also with a quoted mod
    mod.launchOptions = '-game "Science and Industry"';
    if (fs.exists('/user/defaults-v1')) {
      fs.delete('/user/defaults-v1');
    }
    app.repairEntries();
    expect(mod.launchOptions, '-game "Science and Industry" $defaults');
  });

  test('a name typed by the user is kept for the base game', () {
    final fs = MemLibFs()..put('/games/hl/hl.exe', exeWithVersion('1, 1, 1, 0'));
    final app = make(fs);
    app.addExe(won, '/games/hl/hl.exe', title: 'My Half-Life');
    expect(app.lib.entries.single.title, 'My Half-Life');
    expect(app.lib.entries.single.launchOptions, defaults);
  });

  test('two installs of different versions are told apart in the Games list', () {
    final fs = MemLibFs()
      ..put('/games/a/hl.exe', exeWithVersion('1, 0, 1, 6'))
      ..put('/games/b/hl.exe', exeWithVersion('1, 1, 1, 0'));
    final app = make(fs);
    app
      ..addExe(won, '/games/a/hl.exe', title: won.name)
      ..addExe(won, '/games/b/hl.exe', title: won.name);
    final rows = app.lib.listRows();
    expect(rows.map((r) => r.title).toSet(), {'Half-Life'});
    expect(rows.map((r) => r.note).toList()..sort(), ['WON 1.0.1.6', 'WON 1.1.1.0']);
  });

  test('entries made before this rule get their version title and, once, the default parameters', () {
    final fs = MemLibFs()..put('/games/a/hl.exe', exeWithVersion('1, 0, 1, 6'));
    final app = make(fs);
    app.lib.entries.add(
      LibraryEntry(id: 'a')
        ..title = won.name
        ..gameKey = won.key
        ..exePath = '/games/a/hl.exe'
        ..path = '/games/a',
    );
    app.repairEntries();
    expect((app.lib.entries.single.title, app.lib.entries.single.launchOptions), ('Half-Life (WON 1.0.1.6)', defaults));
    // cleared by the user afterwards: stays cleared
    app.lib.entries.single.launchOptions = '';
    app.repairEntries();
    expect(app.lib.entries.single.launchOptions, '');
  });

  test('addExe reclassifies a WON hl.exe chosen under Half-Life (Steam) to halflife_won and reads CS Beta liblist.gam title', () {
    final steam = catalog.byKey('halflife_steam')!;
    final fs = MemLibFs()
      ..put('/games/cs-beta-6.1/hl.exe', exeWithVersion('1, 0, 1, 6'))
      ..put('/games/cs-beta-6.1/valve/liblist.gam', utf8.encode('game "Half-Life"\n'))
      ..put('/games/cs-beta-6.1/cstrike/liblist.gam', utf8.encode('game "Counter-Strike"\nversion "Beta 6.1"\n'));
    final app = make(fs);
    app.addExe(steam, '/games/cs-beta-6.1/hl.exe', title: steam.name);
    expect(app.lib.entries.length, 2);
    expect(app.lib.entries.every((e) => e.gameKey == 'halflife_won'), isTrue);
    final base = app.lib.entries.firstWhere((e) => app.lib.modOf(e).isEmpty);
    final mod = app.lib.entries.firstWhere((e) => app.lib.modOf(e) == 'cstrike');
    expect(base.title, 'Half-Life (WON 1.0.1.6)');
    expect(mod.title, 'Counter-Strike Beta 6.1 (WON 1.0.1.6)');
    expect(base.launchOptions, defaults);
    expect(mod.launchOptions, '-game cstrike $defaults');
  });
}
