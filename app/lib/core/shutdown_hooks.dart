import 'dart:async';

typedef ShutdownCallback = FutureOr<void> Function();

final class _HookEntry {
  _HookEntry(this.fn);
  final ShutdownCallback fn;
}

/// Lightweight registry of teardown callbacks run once during clean app exit.
abstract final class ShutdownHooks {
  static final Set<_HookEntry> _hooks = <_HookEntry>{};

  /// Registers [fn] to run on clean shutdown and returns an idempotent unregister closure.
  static void Function() register(ShutdownCallback fn) {
    final entry = _HookEntry(fn);
    _hooks.add(entry);
    var active = true;
    return () {
      if (!active) {
        return;
      }
      active = false;
      _hooks.remove(entry);
    };
  }

  /// Number of currently registered hooks.
  static int get count => _hooks.length;

  /// Runs all registered hooks in parallel with per-hook error isolation and a bounded [timeout].
  static Future<void> runAll({Duration timeout = const Duration(milliseconds: 800)}) async {
    if (_hooks.isEmpty) {
      return;
    }
    final snapshot = _hooks.toList(growable: false);
    final futures = <Future<void>>[
      for (final entry in snapshot) _runOne(entry.fn),
    ];
    try {
      await Future.wait<void>(futures).timeout(timeout, onTimeout: () => const <void>[]);
    } on Object {
      // Never block shutdown on teardown failures.
    }
  }

  static Future<void> _runOne(ShutdownCallback fn) async {
    try {
      await fn();
    } on Object {
      // Individual hook failure must not skip remaining hooks.
    }
  }

  /// Clears all registered hooks (for tests).
  static void clear() => _hooks.clear();
}
