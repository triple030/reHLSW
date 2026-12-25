import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install_worker.dart';
import 'package:rehlsw_core/io.dart' show IoLibFs;
import 'package:rehlsw_core/rehlsw_core.dart';

void main() {
  test('16 X53 a cancel while the worker moves files in lets the commit finish', () async {
    final root = Directory.systemTemp.createTempSync('rehlsw_commit_');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final target = '${root.path.replaceAll(r'\', '/')}/game';
    const fs = IoLibFs();
    final staged = StagedFiles(fs, target);
    const n = 1500;
    for (var i = 0; i < n; i++) {
      staged.addFile('d${i ~/ 100}/f$i.txt', [i & 255]);
    }
    final cancel = Completer<void>();
    final first = File('$target/d0/f0.txt');
    final poll = Timer.periodic(const Duration(milliseconds: 1), (_) {
      if (!cancel.isCompleted && first.existsSync()) cancel.complete();
    });
    Object? failure;
    try {
      await commitStagedInWorker(target: target, staged: staged, cancel: cancel.future);
    } on Object catch (e) {
      failure = e;
    } finally {
      poll.cancel();
    }
    expect(cancel.isCompleted, isTrue, reason: 'the cancel came while the commit ran');
    expect(failure, isNull);
    var missing = 0;
    for (var i = 0; i < n; i++) {
      if (!File('$target/d${i ~/ 100}/f$i.txt').existsSync()) missing++;
    }
    expect(missing, 0);
    expect(Directory('$target.part').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
