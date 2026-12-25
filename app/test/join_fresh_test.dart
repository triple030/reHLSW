// 02 rule 81, 05 L32a: an answer of the last 3 s is this moment's for a join. The 3 s are running time:
// after the system clock was set back an old answer must not count as fresh.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('joinfresh'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('02 rule 81, 05 L32a (M-04): the freshness of an answer is measured in running time, never by the system clock', () async {
    final exe = '${dir.path}${Platform.pathSeparator}quake3.exe';
    File(exe).writeAsStringSync('MZ');
    var wall = DateTime(2026, 12, 8, 20);
    var ran = const Duration(seconds: 100);
    final answer = rec('Arena', '198.51.100.7', 27960);
    final net = FakeNet(answers: <String, ServerRecord>{'198.51.100.7:27960': answer});
    final m = model(net: net, now: () => wall, mono: () => ran);
    final launcher = FakeLauncher();
    final jc = JoinController(model: m, ui: ScriptUi(), launcher: launcher, store: MemStore(), system: FakeSystem(), entries: <JoinEntry>[JoinEntry(id: 'a', title: 'Quake 3 Arena', exe: exe, gameKey: 'quake3')]);
    final row = ListRow(answer, query: const Endpoint('198.51.100.7', 27960))..answer(answer, at: wall, mono: ran);
    // two seconds later: the answer is this moment's, no packet
    wall = wall.add(const Duration(seconds: 2));
    ran += const Duration(seconds: 2);
    expect((await jc.connect(row)).kind, 'started');
    expect(net.probed, isEmpty);
    // the clock is set back an hour while a minute passes: the answer is a minute old and is asked again
    wall = wall.subtract(const Duration(hours: 1));
    ran += const Duration(minutes: 1);
    await jc.connect(row);
    expect(net.probed, <String>['198.51.100.7:27960'], reason: 'by the clock the answer lies in the future: it counted as fresh');
    // the clock is set an hour ahead within the same second: still this moment's answer
    row.answer(answer, at: wall, mono: ran);
    net.probed.clear();
    wall = wall.add(const Duration(hours: 2));
    ran += const Duration(seconds: 1);
    await jc.connect(row);
    expect(net.probed, isEmpty, reason: 'a second old in running time');
    expect(launcher.started.length, 3);
    jc.dispose();
    m.dispose();
  });
}
