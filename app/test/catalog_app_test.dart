// Area 01 through the app: the program's own load (AppEnv.load) of the shipped files and a user's data folder, seen in the
// Servers window's game picker. Real files in a temporary folder; nothing of the network is used.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/env.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rehlsw_catalog_app_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  AppEnv load(Map<String, String> files) {
    for (final e in files.entries) {
      File('${tmp.path}/${e.key}')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(e.value);
    }
    return AppEnv.load(AppPaths(shipped: '../data', icons: '../assets/icons/games', data: tmp.path, user: '${tmp.path}/user'));
  }

  List<String> picker(AppEnv env, String filter) {
    final m = ServersModel(catalog: env.catalog, net: FakeNet(), settings: plat.Settings(), fs: plat.MemFs(), userDir: '/user');
    return [for (final (_, games) in m.pickerSections(filter)) ...games];
  }

  test('01 rules 1, 5, 24, 26: a user game of usergames/ shows in the picker; a user file changes only the fields it names', () {
    final env = load({
      'usergames/index.yml': 'files:\n  - mine.yml\n',
      'usergames/mine.yml': 'games:\n  hutmod:\n    title: Hut Mod Arena\n    query:\n      lan-ports: 27970\n    masters: dpmaster\n  quake3:\n    keywords: q3, arena, quake 3\n',
      'usergames/unlisted.yml': 'games:\n  ghost:\n    title: Ghost Game\n',
    });
    expect(picker(env, 'Hut Mod'), contains('Hut Mod Arena'));
    final hut = env.catalog.byKey('hutmod')!;
    expect(hut.family, 'goldsrc', reason: 'rule 5: the default family of a game with a query block');
    expect(hut.titles, ['hut mod arena'], reason: 'rule 5: keywords are the title');
    expect(picker(env, 'Ghost'), isNot(contains('Ghost Game')), reason: 'rule 24: a file the index does not list is not read');
    expect(env.catalog.byKey('quake3')!.name, catalog.byKey('quake3')!.name, reason: 'rule 26: the title stays');
    expect(env.catalog.problems, isEmpty);
  });

  test('01 rules 6, 45: games_user.yml hides a shipped game and the picker drops it', () {
    final name = catalog.byKey('quake3')!.name;
    expect(picker(load(const {}), name), contains(name));
    final env = load({'games_user.yml': 'games:\n  quake3:\n    hidden: yes\n'});
    expect(picker(env, name), isNot(contains(name)));
  });

  test('01 rules 11, 12: a typo in a user file is a problem with file and line; the rest of the game and the catalog stay', () {
    final env = load({
      'usergames/index.yml': 'files:\n  - typo.yml\n',
      'usergames/typo.yml': 'games:\n  hutmod:\n    title: Hut Mod Arena\n    masters: dpmaster\n    steam: many\n',
    });
    expect(picker(env, 'Hut Mod'), contains('Hut Mod Arena'), reason: 'a wrong field is skipped, the game stays');
    expect(env.catalog.problems, isNotEmpty);
    final p = env.catalog.problems.first;
    expect(p.file, contains('typo.yml'));
    expect(p.line, 5);
    expect(env.catalog.games.length, greaterThan(100), reason: 'the shipped games all load');
  });
}
