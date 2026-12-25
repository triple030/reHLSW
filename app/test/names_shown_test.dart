// Every place that prints a game names it by its one shown title (the Game column, 05 L13), never by a
// key, a template name or the raw engine game; server names without colour codes (02 rule 37).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('names'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('playing status: the Game column name and the server name without codes', () async {
    final hl = '${dir.path}${Platform.pathSeparator}hl.exe';
    File(hl).writeAsStringSync('MZ');
    final m = model();
    final row = ListRow(
      rec('^1Red ^7Rail', '198.51.100.7', 27015, game: 'Half-Life (Steam)', map: 'de_dust2').copyWith(folder: 'cstrike', proto: 48),
      query: const Endpoint('198.51.100.7', 27015),
    );
    final said = <String>[];
    final jc = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: FakeLauncher(),
      store: MemStore(),
      system: FakeSystem(),
      entries: [JoinEntry(id: 'a', title: 'Counter-Strike 1.6', exe: hl, gameKey: 'halflife_steam', launchOptions: '-game cstrike')],
    )..onPlayingChanged = (game, address, server) => said.add('$game|$server');
    final out = await jc.connect(row);
    expect(out.kind, 'started');
    final cell = m.gameCellOf(row);
    expect(cell, isNot('Half-Life (Steam)'));
    expect(m.playing, '$cell on 198.51.100.7:27015');
    // the playing status gets the catalog name and the name without codes
    expect(said.single, 'Half-Life (Steam)|Red Rail');
    jc.dispose();
  });

  test('a link naming a Doom carrier asks to join Doom, not Odamex', () async {
    final gate = DeepLinkGate(catalog, () => 0, resolve: (h) async => '203.0.113.5');
    final d = await gate.handle('rehlsw://join/203.0.113.5:10666?game=odamex');
    expect(d.text, contains('Doom'));
    expect(d.text, isNot(contains('Odamex')));
  });
}
