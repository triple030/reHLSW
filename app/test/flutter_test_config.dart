import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show ClickEcho;

/// REHLSW_TEST_ASKED=DIR writes the texts each test file asked [Lang.tr] into DIR (`tools/qa/lang_check.py`).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final s = Platform.environment['REHLSW_TEST_ASKED'] ?? '';
  if (s.isNotEmpty) {
    final seen = Lang.debugSeen = <String>{};
    tearDownAll(() {
      final f = File('$s/asked-$pid-${DateTime.now().microsecondsSinceEpoch}.txt');
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(jsonEncode(seen.toList()));
    });
  }
  // 13 S52f: the click that opened a dialog is remembered by a steady clock; tests run in no time, so the last click of
  // one test would count as the first click of a double click in the next
  setUp(ClickEcho.forget);
  await testMain();
}
