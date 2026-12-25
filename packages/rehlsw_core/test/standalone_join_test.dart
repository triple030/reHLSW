// 07 J1 for the free standalone games: the join an installed client gets, password included, in
// the form its engine reads (sources named per line). An argument with a blank is one argument of the program.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

void main() {
  final c = shippedCatalog();
  const host = '198.51.100.7', port = 27960;

  Future<List<String>> join(String key, String exe, {String? pw, String connect = ''}) async {
    final d = c.byKey(key)!;
    final clock = FakeClock();
    final ui = ScriptUi()..answer = (t, b) => 'Cancel';
    final launcher = FakeLauncher();
    final flow = JoinFlow(
      catalog: c,
      clock: clock,
      ui: ui,
      launcher: launcher,
      passwords: SavedPasswords(MemStore()),
      settings: const <String, String>{},
      history: History(),
      log: JoinLog(),
      entries: [JoinEntry(id: 'e', title: d.name, exe: 'C:/Games/$key/$exe', gameKey: key, connectArgs: connect)],
      quick: (r) async => null,
      resolve: (h, ms) async => host,
      steamInstalled: (_) => false,
    );
    await clock.run(() => flow.connect(JoinRow(host: host, port: port, game: d.name, locked: pw != null), password: pw, force: true, asked: true));
    expect(launcher.started, hasLength(1), reason: '$key: ${ui.asked}');
    return [for (final a in launcher.started.single.args) a.replaceAll(host, 'H')];
  }

  // ioq3 (code/qcommon/common.c Com_ParseCommandLine, cl_main.c userinfo "password"): OpenArena, Q3Rally, Smokin' Guns,
  // Tremulous, Urban Terror; Daemon (Unvanquished) keeps the ioq3 command line
  for (final (key, exe) in [
    ('openarena', 'openarena.exe'),
    ('q3rally', 'q3rally.x86_64.exe'),
    ('smokinguns', 'smokinguns.exe'),
    ('tremulous', 'tremulous.exe'),
    ('urbanterror', 'Quake3-UrT.exe'),
    ('unvanquished', 'daemon.exe'),
  ]) {
    test('$key joins with +set password and +connect', () async {
      expect(await join(key, exe, pw: 'pw1'), ['+set', 'password', 'pw1', '+connect', 'H:27960']);
      expect(await join(key, exe), ['+connect', 'H:27960']);
    });
  }

  // DarkPlaces (cl_main.c cvar "password"; +password runs the cvar command): Nexuiz, Xonotic, NetQuake
  for (final (key, exe) in [('nexuiz', 'nexuiz.exe'), ('xonotic', 'xonotic.exe'), ('netquake', 'darkplaces.exe')]) {
    test('$key joins with the password cvar and +connect', () async {
      final a = await join(key, exe, pw: 'pw1');
      expect(a.sublist(a.length - 2), ['+connect', 'H:27960']);
      expect(a.join(' '), anyOf('+password pw1 +connect H:27960', '+set password pw1 +connect H:27960'));
    });
  }

  // Red Eclipse src/engine/client.cpp: ICOMMAND connect "sis" (name, port, password); -x runs the rest as a script
  test('Red Eclipse joins with one -x script carrying the password', () async {
    expect(await join('redeclipse', 'redeclipse.exe', pw: 'pw1'), ['-xconnect H 27960 pw1']);
    expect(await join('redeclipse', 'redeclipse.exe'), ['-xconnect H 27960']);
  });

  // AssaultCube source/src/main.cpp connectprotocol: assaultcube://HOST[:PORT][/][?password=...]
  test('AssaultCube joins by its URL with the password in it', () async {
    expect(await join('assaultcube', 'ac_client.exe', pw: 'pw1'), ['assaultcube://H:27960/?password=pw1']);
    // no password: the empty value is read as none (connectprotocol)
    expect(await join('assaultcube', 'ac_client.exe'), ['assaultcube://H:27960/?password=']);
  });

  // Teeworlds and DDNet src/engine/shared/console.cpp ParseArguments: every argument is one console line
  test('Teeworlds and DDNet get the password and connect as one console line each', () async {
    expect(await join('teeworlds', 'DDNet.exe', pw: 'pw1'), ['password pw1', 'connect H:27960']);
    expect(await join('teeworlds', 'DDNet.exe'), ['connect H:27960']);
    expect(await join('teeworlds', 'teeworlds.exe'), ['connect H:27960']);
  });
}
