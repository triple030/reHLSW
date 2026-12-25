// 16 X101: a caught failure as a plain line, never an exception's class name.
import 'dart:async';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('16 X101: file, socket, timeout, tls and unknown failures lose their class names', () {
    const os = OSError('Access is denied.', 5);
    expect(plainFailure(const FileSystemException('Cannot create file', r'C:\a\b', os)), r'Could not write C:\a\b: Access is denied.');
    expect(plainFailure(const FileSystemException('Cannot create file', r'C:\a\b', os), withPath: false), 'Access is denied.');
    expect(plainFailure(const SocketException('Connection failed', osError: OSError('No route to host', 10065))), 'No route to host');
    expect(plainFailure(const SocketException('')), 'The server could not be reached.');
    expect(plainFailure(TimeoutException('late')), 'The server did not answer in time.');
    expect(plainFailure(const HttpException('Connection closed')), 'Connection closed');
    expect(plainFailure(const FormatException('bad number')), 'bad number');
    expect(plainFailure(StateError('no state')), 'no state');
    expect(plainFailure(Exception('')), 'An unexpected error.');
    for (final e in [const SocketException('x'), const FormatException('y'), ArgumentError('z'), UnsupportedError('u')]) {
      expect(plainFailure(e), isNot(matches(RegExp(r'Exception|Error'))), reason: '$e');
    }
  });

  test('16 X101: logFailure writes the full text to the sink and never throws', () {
    final lines = <String>[];
    BoundLog.sink = lines.add;
    logFailure('Write', const SocketException('boom'));
    expect(lines.single, contains('SocketException'));
    BoundLog.sink = (_) => throw StateError('log closed');
    logFailure('Write', 'x');
    BoundLog.sink = null;
  });
}
