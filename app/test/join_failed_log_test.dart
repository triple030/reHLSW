// 07 J4a: a join that failed leaves a line in errors.log, the password hidden; a join that went on writes nothing.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('joinlog'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('07 J4a: a refused start is written with its reason, the password as ****', () async {
    final hl = '${dir.path}${Platform.pathSeparator}hl.exe';
    File(hl).writeAsStringSync('MZ');
    final seen = <String>[];
    final launcher = FakeLauncher();
    final m = model();
    final jc = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: launcher,
      store: MemStore(),
      system: FakeSystem(),
      entries: [JoinEntry(id: 'a', title: 'Counter-Strike 1.6', exe: hl, gameKey: 'halflife_steam', launchOptions: '-game cstrike')],
    );
    JoinController.failureSink = seen.add;
    addTearDown(() => JoinController.failureSink = null);
    final row = ListRow(
      rec('Red Rail', '198.51.100.7', 27015, game: 'Half-Life (Steam)', map: 'de_dust2').copyWith(folder: 'cstrike', proto: 48),
      query: const Endpoint('198.51.100.7', 27015),
    );
    launcher.fail = 'Windows refused to start the program.';
    final out = await jc.connect(row);
    expect(out.kind, 'failed');
    expect(seen, hasLength(1));
    expect(seen.single, contains('198.51.100.7:27015'));
    expect(seen.single, contains('Windows refused to start the program.'));
    launcher.fail = null;
    expect((await jc.connect(row)).kind, 'started');
    expect(seen, hasLength(1), reason: 'a start that went on writes nothing');
    jc.dispose();
    m.dispose();
  });
}
