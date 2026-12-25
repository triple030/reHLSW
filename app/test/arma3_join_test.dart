// 02 rule 26a, 07 J7b (old ServersActions.Arma3Check): the app's join asks the server's mods, passes -mod= with the
// installed Workshop folders, asks "Mods missing" (Join anyway, Cancel), and joins without -mod= when no answer comes.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

const _host = '198.51.100.7';
const _steam = r'C:\Steam';
const _exe = r'C:\Steam\steamapps\common\Arma 3\arma3_x64.exe';

/// A network whose detail answer carries the Arma 3 mod block (or none: [mods] null).
class _ArmaNet extends FakeNet {
  _ArmaNet(this.mods, {this.cut = false})
      : super(answers: {'$_host:2302': rec('Arma Night', _host, 2302, game: 'Arma 3', map: 'Altis')});
  final List<Arma3Mod>? mods;
  final bool cut;
  int asked = 0;

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    asked++;
    final r = await super.live(d, host, port, qport);
    final m = mods;
    if (m != null) {
      r.arma3 = Arma3Info(3, cut, 0, false, false, false, 0, 0, m);
    }
    return r;
  }
}

({JoinController join, ScriptUi ui, FakeLauncher launcher, _ArmaNet net, ServersModel model}) _rig(
  List<Arma3Mod>? mods, {
  bool withSteamExe = true,
  bool withGmDlc = false,
  bool cut = false,
  String mode = 'direct',
}) {
  final fs = MemLibFs();
  fs.writeAtomic(_exe, 'MZ'.codeUnits);
  fs.mkdirs(r'C:\Steam\steamapps');
  if (withSteamExe) {
    fs.writeAtomic(r'C:\Steam\steam.exe', 'MZ'.codeUnits);
  }
  fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\450814997');
  if (withGmDlc) {
    fs.mkdirs(r'C:\Steam\steamapps\common\Arma 3\GM');
  }
  final lib = Library(fs, '/user')
    ..entries.add(
      LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
        ..title = 'Arma 3'
        ..exePath = _exe
        ..steamAppId = 107410
        ..gameKey = 'arma3',
    );
  final app = AppLibrary(catalog, lib, registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': _steam}), fs: fs, transport: null, nowMs: () => 0);
  final net = _ArmaNet(mods, cut: cut);
  final ui = ScriptUi();
  final launcher = FakeLauncher();
  final m = model(net: net);
  m.settings.set('join.mode.arma3', mode);
  final join = JoinController(model: m, ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: app);
  return (join: join, ui: ui, launcher: launcher, net: net, model: m);
}

ListRow _row() => ListRow(rec('Arma Night', _host, 2302, game: 'Arma 3', map: 'Altis'), query: const Endpoint(_host, 2303));

const _cba = Arma3Mod(1, 450814997, 'CBA_A3');
const _ace = Arma3Mod(2, 463939057, 'ace');
const _gmDlc = Arma3Mod(3, 1042220, 'Global Mobilization', dlc: true);

void main() {
  test('every mod installed: -applaunch via steam.exe with -mod= (incl. Creator DLC), never bare arma3_x64.exe', () async {
    final r = _rig(const [_cba, _gmDlc], withGmDlc: true);
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.net.asked, 1);
    expect(r.ui.asked.where((a) => a.contains('Mods missing')), isEmpty);
    expect(r.launcher.started.single.file, r'C:\Steam\steam.exe');
    final args = r.launcher.started.single.args;
    expect(args.take(2).toList(), ['-applaunch', '107410']);
    expect(args, contains(r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997;GM'));
    expect(args, contains('-connect=$_host'));
    expect(args, contains('-port=2302'));
    r.join.dispose();
  });

  test('a mod missing: "Mods missing", Join anyway passes the installed ones via -applaunch, Cancel starts nothing', () async {
    final r = _rig(const [_cba, _ace]);
    r.ui.answer = 'Cancel';
    await r.join.connect(_row());
    expect(r.ui.asked, contains('ask: Mods missing (Join anyway, Cancel)'));
    expect(r.launcher.started, isEmpty);
    r.ui
      ..asked.clear()
      ..answer = 'Join anyway';
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.launcher.started.single.file, r'C:\Steam\steam.exe');
    final args = r.launcher.started.single.args.join(' ');
    expect(args, contains(r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997'));
    expect(args, isNot(contains('463939057')));
    r.join.dispose();
  });

  test('no mod block in the answer: the join goes on without -mod=; without steam.exe falls back to steam://run', () async {
    final r = _rig(null, withSteamExe: false);
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.launcher.started, isEmpty);
    expect(r.launcher.opened.single, startsWith('steam://run/107410//'));
    expect(r.launcher.opened.single, isNot(contains('-mod%3D')));
    r.join.dispose();
  });

  test('cut mod list sets status notice after starting join', () async {
    final r = _rig(const [_cba], cut: true);
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.model.note, arma3CutModsNotice);
    r.join.dispose();
  });

  test('launcher mode passes -connect and -port (without -noLauncher) via steam.exe -applaunch', () async {
    final r = _rig(const [_cba], mode: 'launcher');
    final out = await r.join.connect(_row());
    expect(out.kind, 'launcher');
    expect(r.launcher.started.single.file, r'C:\Steam\steam.exe');
    expect(r.launcher.started.single.args, ['-applaunch', '107410', '-connect=$_host', '-port=2302']);
    expect(r.launcher.started.single.args, isNot(contains('-noLauncher')));
    r.join.dispose();
  });
}
