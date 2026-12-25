// 07 J10j: the reason of a refused start is a sentence, never a number or an operating system placeholder.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';

void main() {
  test('07 J10j: a process error reads as a sentence', () {
    expect(startErrorText(2, 'The system cannot find the file specified.\r\n'), 'The program was not found.');
    expect(startErrorText(3, ''), 'The program was not found.');
    expect(startErrorText(5, 'Access is denied.\r\n'), 'Windows refused to start the program.');
    expect(startErrorText(193, '%1 is not a valid Win32 application.\r\n'), 'This is not a program Windows can run.');
    expect(startErrorText(1455, 'The paging file is\r\n too small.\r\n'), 'The paging file is too small.');
    expect(startErrorText(9999, ''), 'The program could not be started.');
  });

  test('07 J10j: a shell result reads as a sentence, no number', () {
    for (final r in <int>[0, 2, 3, 5, 8, 26, 27, 28, 29, 30, 31, 32]) {
      final t = shellErrorText(r);
      expect(t, isNot(matches(RegExp(r'\d'))), reason: '$r');
      expect(t, endsWith('.'), reason: '$r');
    }
    expect(shellErrorText(31), 'No program is set up to open this link.');
    expect(shellErrorText(2), 'The program was not found.');
    expect(shellErrorText(5), 'Windows refused to start the program.');
  });
}
