import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:test/test.dart';

void main() {
  test('08 G43 exit codes of a setup program: 0 and the restart requests are done, any other code is a reason', () {
    for (final code in <int>[0, 3010, 1641, 1638]) {
      expect(shellExitProblem(code), isNull, reason: '$code');
    }
    for (final code in <int>[1, 2, 5, 1602, 1603, 1618, 3221225477]) {
      expect(shellExitProblem(code), 'The installer ended with code $code. It was cancelled or failed. Start the install again.', reason: '$code');
    }
  });

  test('08 G43 a process that still runs (STILL_ACTIVE 259) is no verdict', () {
    expect(shellExitProblem(259), isNull);
    expect(shellExitProblem(259, ok: const <int>{0}), isNull);
  });

  test('08 G43 the allowed codes are a parameter', () {
    expect(shellExitProblem(1, ok: const <int>{0, 1}), isNull);
    expect(shellExitProblem(0, ok: const <int>{1}), contains('code 0'));
  });

  // Opt in (REHLSW_FFI_SHELL=1): ShellExecuteEx shows the console window of cmd.exe for an instant.
  test('08 G43 the shell start reads the exit code of the program it waited for', () async {
    final cmd = windowsTool('cmd.exe');
    expect(await winShellStart(cmd, '/c exit 7', 20000), 'The installer ended with code 7. It was cancelled or failed. Start the install again.');
    expect(await winShellStart(cmd, '/c exit 0', 20000), isNull);
    expect(await winShellStart(cmd, '/c exit 3010', 20000), isNull);
    final never = Future<void>.delayed(const Duration(minutes: 5));
    expect(await winShellStart(cmd, '/c exit 7', 20000, cancel: never), contains('code 7'));
    expect(await winShellStart(cmd, '/c exit 5', 20000, okCodes: const <int>{0, 5}), isNull);
  }, skip: !Platform.isWindows || Platform.environment['REHLSW_FFI_SHELL'] != '1' ? 'opt in with REHLSW_FFI_SHELL=1 on Windows' : false);
}
