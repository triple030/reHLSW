// 07 J7, J7c Open the launcher only hands the launcher's own link to the system as it is: no launch options
// and no join arguments go with it; the address goes to the clipboard. Directly carries the launch options.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

void main() {
  final c = shippedCatalog();
  const host = '198.51.100.7';

  Future<(JoinOutcome, FakeLauncher, ScriptUi)> join(String key, String mode, {int port = 14567}) async {
    final d = c.byKey(key)!;
    final clock = FakeClock();
    final ui = ScriptUi();
    final launcher = FakeLauncher();
    final flow = JoinFlow(
      catalog: c,
      clock: clock,
      ui: ui,
      launcher: launcher,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{'join.mode.$key': mode},
      history: History(),
      log: JoinLog(),
      entries: [JoinEntry(id: 'e', title: d.name, exe: 'C:/Games/$key/game.exe', gameKey: key, launchOptions: '-nosplash +set name "Old Fox"')],
      quick: (r) async => null,
      resolve: (h, ms) async => host,
      steamInstalled: (_) => false,
    );
    final out = await clock.run(() => flow.connect(JoinRow(host: host, port: port, game: d.name), force: true, asked: true));
    return (out, launcher, ui);
  }

  test('07 J7c (L-06): Open the launcher keeps user launch options with Directly; Arma 3 launcher mode passes server connect args only', () async {
    final (bfOut, bfLauncher, bfUi) = await join('battlefield1942', 'launcher');
    expect((bfOut.kind, bfOut.detail), ('launcher', 'origin2://library/open'));
    expect(bfLauncher.opened, ['origin2://library/open'], reason: 'battlefield1942: the link carries nothing of the entry');
    expect(bfLauncher.started, isEmpty);
    expect(bfUi.clip, '$host:14567', reason: 'battlefield1942: the address is in the clipboard');

    const armaLauncherUrl = 'steam://run/107410//-connect%3D198.51.100.7%20-port%3D14567/';
    final (a3Out, a3Launcher, a3Ui) = await join('arma3', 'launcher');
    expect((a3Out.kind, a3Out.detail), ('launcher', armaLauncherUrl));
    expect(a3Launcher.opened, [armaLauncherUrl]);
    expect(a3Launcher.opened.single, isNot(contains('-noLauncher')));
    expect(a3Launcher.opened.single, isNot(contains('-nosplash')));
    expect(a3Launcher.opened.single, isNot(contains('Old')));
    expect(a3Launcher.started, isEmpty);
    expect(a3Ui.clip, '$host:14567', reason: 'arma3: the address is in the clipboard');

    // Directly: user launch options are carried along with the join arguments
    final (out, launcher, _) = await join('battlefield1942', 'direct');
    expect(out.kind, 'started');
    expect(launcher.opened, isEmpty);
    expect(launcher.started.single.args.take(4), ['-nosplash', '+set', 'name', 'Old Fox']);
    expect(launcher.started.single.args.join(' '), contains(host));

    final (a3Direct, a3DirectLauncher, _) = await join('arma3', 'direct');
    expect(a3Direct.kind, 'started');
    expect(a3DirectLauncher.opened, isEmpty);
    expect(a3DirectLauncher.started.single.args.take(4), ['-nosplash', '+set', 'name', 'Old Fox']);
    expect(a3DirectLauncher.started.single.args, contains('-noLauncher'));
    expect(a3DirectLauncher.started.single.args, contains('-connect=$host'));
  });
}
