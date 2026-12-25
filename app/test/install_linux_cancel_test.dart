import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/linux_runner.dart';

class _Fs extends LinuxRunnerFs {
  const _Fs(this.executables);
  final Set<String> executables;

  @override
  bool fileExists(String path) => executables.contains(path);
  @override
  bool isExecutable(String path) => executables.contains(path);
  @override
  bool dirExists(String path) => false;
  @override
  List<String> listDirs(String path) => const <String>[];
  @override
  List<String> listFiles(String path) => const <String>[];
  @override
  String? readText(String path, {int maxBytes = 4096}) => null;
}

class _Proc implements Process {
  _Proc(this.pid, {this.endsOn = const <ProcessSignal>{}});

  @override
  final int pid;
  final Set<ProcessSignal> endsOn;
  final List<ProcessSignal> signals = <ProcessSignal>[];
  final Completer<int> _exit = Completer<int>();

  void end(int code) {
    if (!_exit.isCompleted) {
      _exit.complete(code);
    }
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    if (endsOn.contains(signal)) {
      end(-1);
    }
    return true;
  }

  @override
  Future<int> get exitCode => _exit.future;
  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();
  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();
  @override
  IOSink get stdin => throw UnimplementedError();
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rehlsw_linux_cancel_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  ({LinuxRunner runner, List<(String, List<String>)> starts, List<(int, ProcessSignal)> sent}) make(
    _Proc proc, {
    bool setsid = true,
  }) {
    final starts = <(String, List<String>)>[];
    final sent = <(int, ProcessSignal)>[];
    final runner = LinuxRunner(
      fs: _Fs(<String>{'/usr/bin/wine', if (setsid) '/usr/bin/setsid'}),
      environment: const <String, String>{'PATH': '/usr/bin', 'HOME': '/home/u'},
      prefixesDir: '${tmp.path}/prefixes',
      startProcess: (exe, args, {workingDirectory, environment, includeParentEnvironment = true, runInShell = false}) async {
        starts.add((exe, args));
        return proc;
      },
      sendSignal: (pid, sig) {
        sent.add((pid, sig));
        return true;
      },
      killGrace: const Duration(milliseconds: 30),
    );
    return (runner: runner, starts: starts, sent: sent);
  }

  test('08 G24 the installer runs as the leader of its own process group', () async {
    final proc = _Proc(4242);
    final m = make(proc);
    final run = m.runner.runInstaller('/games/x/.rehlsw-installer/setup.exe', '/D=/games/x');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(m.starts.single.$1, '/usr/bin/setsid');
    expect(m.starts.single.$2.first, '/usr/bin/wine');
    expect(m.starts.single.$2, contains('/games/x/.rehlsw-installer/setup.exe'));
    proc.end(0);
    expect(await run, isNull);
  });

  test('08 G24 a cancel ends the whole process group and kills it when it ignores TERM', () async {
    final proc = _Proc(4242, endsOn: <ProcessSignal>{ProcessSignal.sigkill});
    final m = make(proc);
    final stop = Completer<void>();
    final run = m.runner.runInstaller('/games/x/.rehlsw-installer/setup.exe', '/D=/games/x', cancel: stop.future);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    stop.complete();
    expect(await run.timeout(const Duration(seconds: 5)), 'Cancelled.');
    expect(m.sent, <(int, ProcessSignal)>[(-4242, ProcessSignal.sigterm), (-4242, ProcessSignal.sigkill)]);
    expect(proc.signals, <ProcessSignal>[ProcessSignal.sigterm, ProcessSignal.sigkill]);
  });

  test('08 G24 an installer that ends on TERM is not killed', () async {
    final proc = _Proc(4242, endsOn: <ProcessSignal>{ProcessSignal.sigterm});
    final m = make(proc);
    final stop = Completer<void>();
    final run = m.runner.runInstaller('/games/x/.rehlsw-installer/setup.exe', '/D=/games/x', cancel: stop.future);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    stop.complete();
    expect(await run, 'Cancelled.');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(m.sent.map((s) => s.$2), <ProcessSignal>[ProcessSignal.sigterm]);
  });

  test('08 G24 a cancel after the installer ended signals nothing', () async {
    final proc = _Proc(4242);
    final m = make(proc);
    final stop = Completer<void>();
    final run = m.runner.runInstaller('/games/x/.rehlsw-installer/setup.exe', '/D=/games/x', cancel: stop.future);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    proc.end(0);
    expect(await run, isNull);
    stop.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(m.sent, isEmpty);
    expect(proc.signals, isEmpty);
  });

  test('08 G24 without setsid only the direct process is signalled', () async {
    final proc = _Proc(4242, endsOn: <ProcessSignal>{ProcessSignal.sigterm});
    final m = make(proc, setsid: false);
    final stop = Completer<void>();
    final run = m.runner.runInstaller('/games/x/.rehlsw-installer/setup.exe', '/D=/games/x', cancel: stop.future);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(m.starts.single.$1, '/usr/bin/wine');
    stop.complete();
    expect(await run, 'Cancelled.');
    expect(m.sent, isEmpty);
    expect(proc.signals, <ProcessSignal>[ProcessSignal.sigterm]);
  });

  test('08 G24 an installer that fails or was aborted is not reported as done', () async {
    for (final code in <int>[1, 2, 5, -9]) {
      final proc = _Proc(4242);
      final m = make(proc);
      final run = m.runner.runInstaller('/games/x/.rehlsw-installer/setup.exe', '/D=/games/x');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      proc.end(code);
      final why = await run;
      expect(why, contains('code $code'), reason: '$code');
      expect(why, contains('cancelled or failed'), reason: '$code');
    }
  });

  test('08 G24 installer codes that mean success stay success: 0, restart codes 3010 and 1641, and their low 8 bits', () {
    for (final code in <int>[0, 3010, 1641, 3010 & 0xff, 1641 & 0xff]) {
      expect(installerExitProblem(code), isNull, reason: '$code');
    }
    expect(installerExitProblem(1), isNotNull);
  });
}
