import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';

/// Writes the texts each test file asked [Lang.tr] into `REHLSW_TEST_ASKED`.
void setupAskedLog() {
  final s = Platform.environment['REHLSW_TEST_ASKED'] ?? '';
  if (s.isEmpty) {
    return;
  }
  final seen = Lang.debugSeen = <String>{};
  tearDownAll(() {
    final f = File('$s/asked-$pid-${DateTime.now().microsecondsSinceEpoch}.txt');
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(seen.toList()));
  });
}
