// 07 J1 for user games (`usergames/`, the example file of data/usergames): a new game with its own template joins and shows its
// example like a shipped one; an own parameter added to a shipped template list goes into its launch options.
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

void main() {
  late Directory user;
  setUp(() {
    user = Directory.systemTemp.createTempSync('usergames');
    Directory('${user.path}/usergames').createSync();
    File('${user.path}/usergames/index.yml').writeAsStringSync('files:\n  - q1.yml\n');
    File('${user.path}/usergames/q1.yml').writeAsStringSync('''
games:
  my_quake:
    title: My Quake
    keywords: my quake
    query:
      family: qw
      lan-ports: 27500
    join:
      args: +connect <ADDRPORT>
      template: Q1

join-templates:
  games:
    Q1:
      name: Quake 1
      type: Parameter
      noMod: ID1
      file: Quake1.exe
      password: [+password, <PASSWORD>]
      connect: [+connect, <CONNECTADDRPORT>]
      game: [-game, <GAMEDIR>]
      list: Q1
      default: -noforcemparms
  lists:
    Q1:
      - name: -noforcemparms
        values: [-noforcemparms]
''');
  });
  tearDown(() => user.deleteSync(recursive: true));

  test('a user game: its own template joins, the example is the join, the defaults start with it', () {
    final c = Catalog.build(DirCatalogFiles('${repoRoot().path}/data', userDir: user.path));
    final d = c.byKey('my_quake');
    expect(d, isNotNull, reason: 'the user game is read');
    final t = JoinTemplates(c);
    expect(t.keyFor(d).$1, 'Q1');
    expect(joinArgsFor(t, d!, '198.51.100.7', 27500, password: 'pw1', mod: 'ctf'), ['-game', 'ctf', '+password', 'pw1', '+connect', '198.51.100.7:27500']);
    expect(joinArgsFor(t, d, '198.51.100.7', 27500, mod: 'ID1'), ['+connect', '198.51.100.7:27500']);
    expect(startExample(t, d, const JoinEntry(id: 'e', title: 'My Quake', exe: 'C:/G/game.exe', gameKey: 'my_quake', direct: true)), '-game <MOD> +password <PASSWORD> +connect 192.168.1.10:27015');
    expect(t.defaultOptions(d), '-noforcemparms');
  });
}
