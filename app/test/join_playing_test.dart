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

  test('GameWatchTimes.jobPollMs is 400ms and confirmed exit clears only its own quiet lease and notifies tracking policy', () async {
    expect(GameWatchTimes.jobPollMs, 400);
    final hl = '${dir.path}${Platform.pathSeparator}hl.exe';
    File(hl).writeAsStringSync('MZ');
    final clock = FakeClock();
    final jobs = <FakeJob>[];
    final sys = _MultiJobSystem(jobs)..names = <String>{'hl'};
    var monoMs = 1000;
    final m = model(mono: () => Duration(milliseconds: monoMs));
    var policyTicks = 0;
    m.trackingPolicyTick.addListener(() => policyTicks++);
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
    await clock.run(() async {
      final row = ListRow(
        rec('Test CS', '198.51.100.21', 27015, game: 'Half-Life (Steam)', map: 'de_dust2').copyWith(folder: 'cstrike', proto: 48),
        query: const Endpoint('198.51.100.21', 27015),
      );
      expect((await jc.connect(row)).kind, 'started');
      expect(jc.quiet(row), isTrue);
      expect(policyTicks, greaterThan(0));

      // Simulate 14s gameplay, then game exits cleanly: quiet lease must clear immediately (no 46s blackhole!).
      monoMs += 14000;
      jobs.last.active = 0;
      sys.names = <String>{};
      final ticksBeforeExit = policyTicks;
      await clock.delay(600);
      expect(m.playing, '');
      expect(jc.playingKey, '');
      expect(jc.quiet(row), isFalse, reason: 'confirmed exit must clear its own 60s quiet lease immediately');
      expect(policyTicks, greaterThan(ticksBeforeExit));

      // Older watcher exiting after a newer launch on the same server must NOT clear the newer launch's lease or playing state.
      sys.names = <String>{'hl'};
      expect((await jc.connect(row)).kind, 'started');
      final firstJob = jobs.last;
      monoMs += 2000;
      expect((await jc.connect(row)).kind, 'started');
      final secondJob = jobs.last;
      firstJob.active = 0;
      await clock.delay(600);
      expect(jc.quiet(row), isTrue, reason: 'newer launch lease must survive older watcher exit');
      expect(jc.playingKey, row.key, reason: 'older same-server watcher must not clear playingKey');
      expect(m.playing, isNotEmpty, reason: 'older same-server watcher must not clear model.playing');

      // Now exit the second launch: playing and quiet clear cleanly.
      secondJob.active = 0;
      sys.names = <String>{};
      await clock.delay(600);
      expect(jc.playingKey, '');
      expect(m.playing, '');
      expect(jc.quiet(row), isFalse);
    });
    jc.dispose();
    m.dispose();
  });

  test('Native launch whose process never appears preserves 60s quiet lease on timeout exit', () async {
    final hl = '${dir.path}${Platform.pathSeparator}hl.exe';
    File(hl).writeAsStringSync('MZ');
    final clock = FakeClock();
    final sys = FakeSystem()
      ..withJob = false
      ..names = <String>{};
    var monoMs = 1000;
    final m = model(mono: () => Duration(milliseconds: monoMs));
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
    await clock.run(() async {
      final row = ListRow(
        rec('Unseen Native', '198.51.100.22', 27015, game: 'Half-Life (Steam)', map: 'de_dust2').copyWith(folder: 'cstrike', proto: 48),
        query: const Endpoint('198.51.100.22', 27015),
      );
      expect((await jc.connect(row)).kind, 'started');
      expect(jc.quiet(row), isTrue);
      // Advance past appearTimeoutMs without hl.exe ever appearing in sys.names (e.g. launcher wrapper).
      monoMs += 20000;
      await clock.delay(25000);
      expect(m.playing, '');
      expect(jc.quiet(row), isTrue, reason: 'unconfirmed exit (process never observed) must keep the 60s quiet lease');
    });
    jc.dispose();
    m.dispose();
  });
}

class _MultiJobSystem extends FakeSystem {
  _MultiJobSystem(this.jobs);
  final List<FakeJob> jobs;

  @override
  JobObject? jobFor(int pid) {
    final j = FakeJob();
    jobs.add(j);
    return j;
  }
}
