// Clean exit (13 S43b): shutdown still saves and lets the lock go when a step throws
// (a service that fails to stop, a disk that takes no save).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/clean_exit.dart';
import 'package:rehlsw/core/shutdown_hooks.dart';

void main() {
  tearDown(ShutdownHooks.clear);

  test('a step that throws: the settings are still saved, the lock goes, the end completes (S43b)', () async {
    final steps = <String>[];
    final e = CleanExit(
      stopServices: () => throw StateError('services'),
      saveNow: () => steps.add('save'),
      releaseLock: () => steps.add('lock'),
    );
    await e.run();
    expect(steps, ['save', 'lock']);
    expect(e.done, isTrue);
  });

  test('a save that throws: the lock still goes (S43b)', () async {
    final steps = <String>[];
    final e = CleanExit(
      stopServices: () => steps.add('services'),
      saveNow: () => throw StateError('disk'),
      releaseLock: () => steps.add('lock'),
    );
    await e.run();
    expect(steps, ['services', 'lock']);
  });

  test('CleanExit runs beforeStop before stopServices and runs once on repeated calls', () async {
    final steps = <String>[];
    final e = CleanExit(
      beforeStop: () async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        steps.add('beforeStop');
      },
      stopServices: () => steps.add('services'),
      flushFiles: () => steps.add('flush'),
      saveNow: () => steps.add('save'),
      releaseLock: () => steps.add('lock'),
    );
    await Future.wait([e.run(), e.run()]);
    await e.run();
    expect(steps, ['beforeStop', 'services', 'flush', 'save', 'lock']);
    expect(e.done, isTrue);
  });

  test('ShutdownHooks runs sync and async hooks in parallel, isolates errors, respects unregister and timeout', () async {
    ShutdownHooks.clear();
    final ran = <String>[];
    final unregRemoved = ShutdownHooks.register(() => ran.add('removed'));
    unregRemoved();
    unregRemoved(); // idempotent

    final unregSync = ShutdownHooks.register(() => ran.add('sync'));
    final unregThrow = ShutdownHooks.register(() => throw StateError('boom'));
    final unregAsync = ShutdownHooks.register(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      ran.add('async');
    });
    final never = Completer<void>();
    final unregSlow = ShutdownHooks.register(() => never.future);
    addTearDown(() {
      unregSync();
      unregThrow();
      unregAsync();
      unregSlow();
    });

    expect(ShutdownHooks.count, 4);
    await ShutdownHooks.runAll(timeout: const Duration(milliseconds: 50));
    expect(ran, containsAll(['sync', 'async']));
    expect(ran, isNot(contains('removed')));
  });
}
