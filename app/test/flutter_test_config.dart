import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show ClickEcho;

import 'flutter_test_config_io.dart' if (dart.library.js_interop) 'flutter_test_config_web.dart';

/// REHLSW_TEST_ASKED=DIR writes the texts each test file asked [Lang.tr] into DIR (`tools/qa/lang_check.py`).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setupAskedLog();
  // 13 S52f: the click that opened a dialog is remembered by a steady clock; tests run in no time, so the last click of
  // one test would count as the first click of a double click in the next
  setUp(ClickEcho.forget);
  await testMain();
}
