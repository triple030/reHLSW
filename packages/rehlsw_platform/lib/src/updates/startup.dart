import 'dart:async';

import '../common/timers.dart';
import '../security/deep_link.dart';
import '../security/ipc.dart';
import 'guard.dart';
import 'update_list.dart';

/// Starts a program file with arguments (the old program after a roll back, the new one after a swap).
typedef Launch = Future<void> Function(String exe, List<String> args);

/// The one program lock (16 X80); [Instance] is the real one.
abstract class InstanceLock {
  Future<bool> acquire({Duration waitFor = Duration.zero});
  void hand(String request);
  void release();
}

class InstanceFiles implements InstanceLock {
  InstanceFiles(this.instance);
  final Instance instance;
  @override
  Future<bool> acquire({Duration waitFor = Duration.zero}) => instance.acquire(waitFor: waitFor);
  @override
  void hand(String request) => instance.hand(request);
  @override
  void release() => instance.release();
}

/// The command line of a start: `--restart` (started by the program itself), `--open NAME`, `--quit`, a rehlsw:// link.
class StartArgs {
  const StartArgs({this.restart = false, this.open = '', this.quit = false, this.link});
  final bool restart, quit;
  final String open;
  final DeepLink? link;

  /// The old instance may still be ending: wait up to 10 s for the lock (14 U22).
  static const Duration restartWait = Duration(seconds: 10);

  static StartArgs parse(List<String> args) {
    var restart = false, quit = false;
    var open = '';
    DeepLink? link;
    for (var i = 0; i < args.length; i++) {
      final a = args[i];
      if (a == '--restart') restart = true;
      if (a == '--quit') quit = true;
      if (a == '--open' && i + 1 < args.length && RegExp(r'^[A-Za-z0-9]{1,19}$').hasMatch(args[i + 1])) open = args[++i];
      if (link == null && a.toLowerCase().startsWith('${DeepLink.scheme}:')) link = DeepLink.parse(a);
    }
    return StartArgs(restart: restart, open: open, quit: quit, link: link);
  }

  /// What a second start hands to the running program (X81): link CANONICAL, open NAME, quit or show.
  String get request => link != null ? 'link ${link!.canonical}' : open.isNotEmpty ? 'open $open' : quit ? 'quit' : 'show';
}

/// What the start does after the lock and the guard (U25): go on, end (another instance runs or the old program was put back).
enum StartResult { run, handedOver, restartedOld }

/// The start of the program as far as updates go (14 U22 to U33), before and after the windows.
class StartUp {
  StartUp({
    required this.guard,
    required this.lock,
    required this.timers,
    required this.current,
    required this.exe,
    required this.launch,
    required this.cleanUp,
    this.publicKey = releasePublicKey,
    this.trustedKeys,
    this.onRolledBack,
    this.onWhatsNew,
  });

  final UpdateGuard guard;
  final InstanceLock lock;
  final Timers timers;
  final String current, exe, publicKey;
  final Map<String, String>? trustedKeys;
  final Launch launch;

  /// Clean up of `.old`, `.new`, `.bad` in the background (U32); keepOld while the try runs.
  final Future<void> Function({bool keepOld}) cleanUp;

  /// The old version after a roll back: tell the user once (U30). [version]: this version.
  final void Function(String version)? onRolledBack;

  /// What's New: the version and its notes, newest first (U33, U36: none = the version without notes).
  final void Function(String version, List<UpdateNote> notes)? onWhatsNew;

  static const Duration whatsNewAfter = Duration(seconds: 2);
  GuardKind _kind = GuardKind.normal;
  bool _confirmed = false;
  TimerHandle? _confirm;
  GuardKind get kind => _kind;

  /// After the lock, before any window. A second start hands its request over and ends.
  Future<StartResult> begin(StartArgs args) async {
    if (!await lock.acquire(waitFor: args.restart ? StartArgs.restartWait : Duration.zero)) {
      lock.hand(args.request);
      return StartResult.handedOver;
    }
    final o = await guard.atStart(current);
    _kind = o.kind;
    switch (o.kind) {
      case GuardKind.rolledBack:
        lock.release();
        await launch(exe, const ['--restart']);
        return StartResult.restartedOld;
      case GuardKind.back:
        onRolledBack?.call(current);
      case GuardKind.notes:
        timers.after(whatsNewAfter, _whatsNew);
      case GuardKind.trying || GuardKind.normal:
        break;
    }
    unawaited(cleanUp(keepOld: guard.holds));
    return StartResult.run;
  }

  /// The windows are up: a try confirms 10 s later (U26), then What's New right away.
  void windowsUp() {
    if (_kind != GuardKind.trying || _confirm != null) return;
    _confirm = timers.after(UpdateGuard.confirmAfter, () {
      if (!guard.confirm(current)) return;
      _confirmed = true;
      _whatsNew();
    });
  }

  void _whatsNew() {
    final t = guard.takeNotes(current);
    if (t.from == null) return;
    var notes = <UpdateNote>[];
    final list = t.list;
    if (list != null) {
      try {
        notes = UpdateList.notes(list, from: t.from!, to: current, publicKey: publicKey, trustedKeys: trustedKeys);
      } on Object {
        notes = []; // a list that is not right again: the version without notes
      }
    }
    onWhatsNew?.call(current, notes);
  }

  /// A clean end (also before the confirmation): the try counts, at most 3 (U27).
  void cleanEnd() {
    _confirm?.cancel();
    if (_kind == GuardKind.trying && !_confirmed) guard.interrupted(current);
    lock.release();
  }

  /// A terminating crash while trying (U28): the crash report is written first by the caller; the lock goes, the old program starts.
  Future<bool> crashed() async {
    _confirm?.cancel();
    if (_kind != GuardKind.trying || _confirmed) return false;
    if (!await guard.crashed(current)) return false;
    lock.release();
    await launch(exe, const ['--restart']);
    return true;
  }
}
