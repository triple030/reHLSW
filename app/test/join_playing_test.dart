// 07 J12b: a second join while the first game runs; the first game's end leaves the status of the second.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('playing'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('07 J12b: the end of an older joined game leaves the status of the game joined after it', () async {
    final hl = '${dir.path}${Platform.pathSeparator}hl.exe';
    final q3 = '${dir.path}${Platform.pathSeparator}quake3.exe';
    File(hl).writeAsStringSync('MZ');
    File(q3).writeAsStringSync('MZ');
    final clock = FakeClock();
    final sys = FakeSystem()
      ..withJob = false
      ..names = <String>{'hl', 'quake3'};
    final m = model();
    final ended = <String>[];
    final jc = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: FakeLauncher(),
      store: MemStore(),
      system: sys,
      clock: clock,
      entries: [
        JoinEntry(id: 'a', title: 'Counter-Strike 1.6', exe: hl, gameKey: 'halflife_steam', launchOptions: '-game cstrike'),
        JoinEntry(id: 'b', title: 'Quake 3 Arena', exe: q3, gameKey: 'quake3'),
      ],
    )..onPlayingChanged = (game, address, server) => ended.add(game);
    await clock.run(() async {
      final first = ListRow(
        rec('One', '198.51.100.7', 27015, game: 'Half-Life (Steam)', map: 'de_dust2').copyWith(folder: 'cstrike', proto: 48),
        query: const Endpoint('198.51.100.7', 27015),
      );
      final second = ListRow(rec('Two', '198.51.100.8', 27960, game: 'Quake 3 Arena'), query: const Endpoint('198.51.100.8', 27960));
      expect((await jc.connect(first)).kind, 'started');
      expect((await jc.connect(second)).kind, 'started');
      expect(m.playing, endsWith('on 198.51.100.8:27960'));
      // the first game ends, the second runs on
      sys.names = <String>{'quake3'};
      await clock.delay(12000);
      expect(m.playing, endsWith('on 198.51.100.8:27960'), reason: 'the status belongs to the game that still runs');
      expect(jc.playingKey, second.key);
      sys.names = <String>{};
      await clock.delay(12000);
      expect(m.playing, '');
      expect(ended.last, '');
    });
    jc.dispose();
    m.dispose();
  });

  test('JoinController.dispose immediately closes tracked JobObject handles while waiting', () async {
    final hl = '${dir.path}${Platform.pathSeparator}hl.exe';
    File(hl).writeAsStringSync('MZ');
    final clock = FakeClock();
    final sys = FakeSystem()..withJob = true;
    final m = model();
    final jc = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: FakeLauncher(),
      store: MemStore(),
      system: sys,
      clock: clock,
      entries: [
        JoinEntry(id: 'a', title: 'Counter-Strike 1.6', exe: hl, gameKey: 'halflife_steam', launchOptions: '-game cstrike'),
      ],
    );
    final row = ListRow(
      rec('One', '198.51.100.7', 27015, game: 'Half-Life (Steam)', map: 'de_dust2').copyWith(folder: 'cstrike', proto: 48),
      query: const Endpoint('198.51.100.7', 27015),
    );
    expect((await jc.connect(row)).kind, 'started');
    expect(sys.job.closed, isFalse);

    // Dispose while followGame is paused in delayCancellable: job handle closes immediately.
    jc.dispose();
    expect(sys.job.closed, isTrue);
    m.dispose();
  });
}
