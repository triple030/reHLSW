import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/start_check.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

class _Inner implements PidLauncher {
  final List<String> started = <String>[];
  @override
  int? lastPid;
  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec.file);
    return null;
  }

  @override
  Future<String?> open(String url) async => null;
}

void main() {
  test('16 X100 a program that climbs out of the folder of the start log with .. never starts', () async {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_loop2_inside_');
    try {
      final dir = Directory('${tmp.path}${Platform.pathSeparator}rec')..createSync();
      final inner = _Inner();
      final launcher = CheckLauncher(inner, '${dir.path}${Platform.pathSeparator}starts.jsonl', startsInside: true);
      await launcher.start(LaunchSpec('${dir.path}${Platform.pathSeparator}game.exe', const <String>[], dir.path));
      await launcher.start(LaunchSpec('${dir.path}${Platform.pathSeparator}..${Platform.pathSeparator}evil.exe', const <String>[], dir.path));
      await launcher.start(LaunchSpec('${dir.path}/sub/../../evil2.exe', const <String>[], dir.path));
      expect(inner.started, <String>['${dir.path}${Platform.pathSeparator}game.exe']);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
