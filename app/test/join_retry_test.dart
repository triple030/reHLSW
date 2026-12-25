// 06 S12, 07 J16b: Auto-retry uses only the answers of its own run, and nothing happens after the window is gone.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/shutdown_hooks.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

const String _host = '198.51.100.6';
const Duration _every = Duration(milliseconds: 10);

ServerRecord _server(int players) => rec('Midnight Duel', _host, 27960, players: players);

/// Single queries answer "full" at once, or wait in [asks] while [held].
class _HeldNet extends FakeNet {
  bool held = false;
  final List<Completer<ServerRecord?>> asks = <Completer<ServerRecord?>>[];

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) {
    if (!held) {
      return Future<ServerRecord?>.value(_server(16));
    }
    final c = Completer<ServerRecord?>();
    asks.add(c);
    return c.future;
  }
}

Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 200 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ok(), isTrue);
}

void main() {
  late _HeldNet net;
  late ServersModel m;
  late FakeLauncher launcher;
  late JoinController join;
  late ListRow row;
  var launched = 0;

  setUp(() {
    net = _HeldNet();
    m = model(net: net);
    launcher = FakeLauncher();
    launched = 0;
    join = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: launcher,
      store: MemStore(),
      system: FakeSystem(),
      retryEvery: _every,
      entries: const <JoinEntry>[JoinEntry(id: 'q3a', title: 'Quake 3 Arena', exe: r'C:\Games\Quake3\quake3.exe', gameKey: 'quake3')],
    )..onGameLaunched = () => launched++;
    row = ListRow(_server(16), query: const Endpoint(_host, 27960));
  });
  tearDown(() {
    join.dispose();
    m.dispose();
  });

  /// Connect on the full server; ends with the first query of the new Auto-retry under way.
  Future<void> wait() async {
    net.held = false;
    final before = net.asks.length;
    final done = join.connect(row);
    expect((await done).kind, 'autoRetry');
    net.held = true;
    await _until(() => net.asks.length > before);
  }

  test('an answer asked for before a restart on the same row starts nothing', () async {
    await wait();
    final old = net.asks.last;
    await wait();
    final current = net.asks.last;
    expect(identical(old, current), isFalse, reason: 'the restarted run asks at once, not after the old query');
    old.complete(_server(3));
    await pumpEventQueue();
    expect(launcher.started, isEmpty);
    expect(row.rec.players, 16);
    expect(identical(join.retrying, row), isTrue);
    current.complete(_server(3));
    await _until(() => launcher.started.isNotEmpty);
    expect(launcher.started.length, 1);
    expect(join.retrying, isNull);
    expect(launched, 1);
  });

  test('an answer after Auto-retry was stopped starts nothing', () async {
    await wait();
    join.stopRetry();
    net.asks.last.complete(_server(3));
    await pumpEventQueue();
    expect(launcher.started, isEmpty);
    expect(row.rec.players, 16);
  });

  test('an answer after dispose starts nothing, and no timer asks on', () async {
    await wait();
    join.dispose();
    final asked = net.asks.length;
    net.asks.last.complete(_server(3));
    await Future<void>.delayed(_every * 5);
    expect(launcher.started, isEmpty);
    expect(net.asks.length, asked);
  });

  test('a join that ends after dispose follows no game and starts no Auto-retry', () async {
    net.held = true;
    final free = join.connect(row);
    await _until(() => net.asks.isNotEmpty);
    join.dispose();
    net.asks.last.complete(_server(3));
    expect((await free).kind, 'started');
    expect(launched, 0);
    expect(m.playing, isEmpty);
    expect(join.playingKey, isEmpty);

    final full = join.connect(row);
    await _until(() => net.asks.length > 1);
    net.asks.last.complete(_server(16));
    expect((await full).kind, 'autoRetry');
    expect(join.retrying, isNull);
  });

  test('non-autoRetry outcome on the retrying row stops active retry to prevent duplicate launch', () async {
    await wait();
    expect(identical(join.retrying, row), isTrue);
    // Force connect succeeds directly while auto-retry was active.
    final out = await join.connect(row, force: true);
    expect(out.kind, 'started');
    expect(join.retrying, isNull);
    expect(launcher.started.length, 1);

    // Completing the old held probe after stop must not launch a second game.
    net.asks.last.complete(_server(3));
    await Future<void>.delayed(_every * 3);
    expect(launcher.started.length, 1);
  });

  test('connectWithEntry stops retry on another server and launches the chosen client when a slot frees up', () async {
    const entryA = JoinEntry(id: 'q3a', title: 'Quake 3 Arena', exe: r'C:\Games\Quake3\quake3.exe', gameKey: 'quake3');
    const entryB = JoinEntry(id: 'q3b', title: 'ioquake3 custom', exe: r'C:\Games\ioq3\ioquake3.exe', gameKey: 'quake3');
    join.entries = const <JoinEntry>[entryA, entryB];
    await wait();
    final other = ListRow(rec('Second', '198.51.100.9', 27961, players: 16), query: const Endpoint('198.51.100.9', 27961));

    // connectWithEntry on a full other server stops prior retry and remembers entryB.
    net.held = false;
    final before = net.asks.length;
    final res = await join.connectWithEntry(other, entryB);
    expect(res.kind, 'autoRetry');
    expect(join.retrying?.key, other.key);

    net.held = true;
    await _until(() => net.asks.length > before);
    net.asks.last.complete(rec('Second', '198.51.100.9', 27961, players: 4));
    await _until(() => launcher.started.isNotEmpty);
    expect(launcher.started.length, 1);
    expect(launcher.started.single.file, entryB.exe);
  });

  test('otherClient stops retry on another server and preserves selected client across auto-retry', () async {
    const entryA = JoinEntry(id: 'q3a', title: 'Quake 3 Arena', exe: r'C:\Games\Quake3\quake3.exe', gameKey: 'quake3');
    const entryB = JoinEntry(id: 'q3b', title: 'ioquake3 alt', exe: r'C:\Games\ioq3\ioquake3.exe', gameKey: 'quake3');
    final pickUi = ScriptUi()..pick = (_) => (entryB, false);
    final customJoin = JoinController(
      model: m,
      ui: pickUi,
      launcher: launcher,
      store: MemStore(),
      system: FakeSystem(),
      retryEvery: _every,
      entries: const <JoinEntry>[entryA, entryB],
    );
    addTearDown(customJoin.dispose);

    net.held = false;
    expect((await customJoin.connect(row)).kind, 'autoRetry');
    expect(customJoin.retrying?.key, row.key);

    final other = ListRow(rec('Third', '198.51.100.10', 27962, players: 16), query: const Endpoint('198.51.100.10', 27962));
    final res = await customJoin.otherClient(other);
    expect(res.kind, 'autoRetry');
    expect(customJoin.retrying?.key, other.key);

    net.held = true;
    await _until(() => net.asks.isNotEmpty);
    net.asks.last.complete(rec('Third', '198.51.100.10', 27962, players: 2));
    await _until(() => launcher.started.isNotEmpty);
    expect(launcher.started.length, 1);
    expect(launcher.started.single.file, entryB.exe);
  });

  test('JoinController shutdown hook stops retry and closes active job handles', () async {
    final fakeJob = _CloseTrackingJob();
    final sys = _JobFakeSystem(fakeJob);
    final pidLauncher = _PidFakeLauncher(1234);
    final hooksBefore = ShutdownHooks.count;
    final trackedJoin = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: pidLauncher,
      store: MemStore(),
      system: sys,
      retryEvery: _every,
      entries: const <JoinEntry>[JoinEntry(id: 'q3a', title: 'Quake 3 Arena', exe: r'C:\Games\Quake3\quake3.exe', gameKey: 'quake3')],
    );
    expect(ShutdownHooks.count, hooksBefore + 1);

    net.held = false;
    await trackedJoin.connect(row, force: true);
    expect(fakeJob.closed, isFalse);

    await ShutdownHooks.runAll();
    expect(fakeJob.closed, isTrue);
    expect(trackedJoin.retrying, isNull);

    trackedJoin.dispose();
    expect(ShutdownHooks.count, hooksBefore);
  });
}

class _CloseTrackingJob implements JobObject {
  bool closed = false;
  @override
  int activeProcesses() => closed ? 0 : 1;
  @override
  void close() => closed = true;
}

class _JobFakeSystem extends FakeSystem {
  _JobFakeSystem(this._trackedJob);
  final JobObject _trackedJob;
  @override
  JobObject? jobFor(int pid) => _trackedJob;
}

class _PidFakeLauncher extends FakeLauncher implements PidLauncher {
  _PidFakeLauncher(this._pid);
  final int _pid;
  @override
  int? get lastPid => _pid;
}
