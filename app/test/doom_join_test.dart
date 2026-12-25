// 07 J13b: a Doom or Doom II server runs on Odamex or Zandronum; only that client joins it, whatever game it was
// installed for. Another Doom program (UZDoom, Brutal Doom) asks for the client.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'library_test.dart' show library;
import 'support.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('doomjoin'));
  tearDown(() => dir.deleteSync(recursive: true));

  String exe(String name) {
    final p = '${dir.path}${Platform.pathSeparator}$name';
    File(p).writeAsStringSync('MZ');
    return p;
  }

  (JoinController, ScriptUi, FakeLauncher) rig(List<JoinEntry> entries, String carrier) {
    final ui = ScriptUi(), launcher = FakeLauncher();
    final jc = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), entries: entries)
      ..carrierOf = (h, p) => carrier;
    return (jc, ui, launcher);
  }

  final server = ListRow(rec('Coop', '198.51.100.7', 10666, game: 'Doom II'), query: const Endpoint('198.51.100.7', 10666));

  test('Brutal Doom installed for Doom: a Doom II server on Odamex asks for Odamex (07 J13b)', () async {
    final (jc, ui, launcher) = rig([JoinEntry(id: 'a', title: 'Doom', exe: exe('uzdoom.exe'), gameKey: 'doom', launchOptions: '-file brutalv21.pk3')], 'odamex');
    final out = await jc.connect(server);
    expect(launcher.started, isEmpty);
    expect(out.kind, 'cancel');
    expect(ui.asked.single, startsWith('ask: Client required'));
    expect(ui.asked.single, contains('Install client...'));
    jc.dispose();
  });

  test('Odamex installed for Doom joins a Doom II server on Odamex (07 J13b)', () async {
    final od = exe('odamex.exe');
    final (jc, ui, launcher) = rig([
      JoinEntry(id: 'a', title: 'Doom', exe: exe('uzdoom.exe'), gameKey: 'doom'),
      JoinEntry(id: 'b', title: 'Doom', exe: od, gameKey: 'doom', connectArgs: '-connect <ADDRPORT>'),
    ], 'odamex');
    final out = await jc.connect(server);
    expect(out.kind, 'started');
    expect(launcher.started.single.file, od);
    expect(launcher.started.single.args.join(' '), contains('-connect 198.51.100.7:10666'));
    jc.dispose();
  });

  test('a Zandronum server does not start Odamex (07 J13b)', () async {
    final (jc, ui, launcher) = rig([JoinEntry(id: 'b', title: 'Doom', exe: exe('odamex.exe'), gameKey: 'doom2')], 'zandronum');
    await jc.connect(server);
    expect(launcher.started, isEmpty);
    expect(ui.asked.single, startsWith('ask: Client required'));
    jc.dispose();
  });

  // J13b with the shipped Zandronum client: Install Client opens the install with Zandronum chosen, and the text names it
  test('a Zandronum server without its client: Install Client with Zandronum preselected', () async {
    final ui = ScriptUi()..answer = 'Install client...';
    final launcher = FakeLauncher();
    final picked = <String>[];
    final jc = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: library())
      ..carrierOf = ((h, p) => 'zandronum')
      ..installClient = (d, {String client = ''}) async => picked.add('${d.key}:$client');
    final out = await jc.connect(server);
    expect(ui.asked.first, 'ask: Client required (Choose executable..., Install client..., Cancel)');
    expect(picked, ['doom2:Zandronum']);
    expect(out.kind, 'cancel');
    expect(launcher.opened, isEmpty);
    jc.dispose();
  });
}
