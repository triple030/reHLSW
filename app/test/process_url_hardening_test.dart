import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

void main() {
  test('SEC-04a: batchFile catches all dangerous Windows script and link extensions with trailing dots and spaces', () {
    for (final ext in const [
      '.bat', '.cmd', '.com', '.pif', '.lnk', '.vbs', '.vbe',
      '.js', '.jse', '.ps1', '.hta', '.msc', '.cpl', '.wsf', '.wsh',
    ]) {
      expect(batchFile('C:\\Games\\start$ext'), isTrue, reason: ext);
      expect(batchFile('C:\\Games\\START${ext.toUpperCase()} . .'), isTrue, reason: '$ext trailing');
    }
    expect(batchFile(r'C:\Games\quake3.exe'), isFalse);
  });

  test('SEC-04d: shellSign rejects DEL (0x7F) and non-ASCII best-fit folding characters', () {
    expect(shellSign('safe_arg-1.2.3.4:27015'), isFalse);
    expect(shellSign('a\x7Fb'), isTrue);
    expect(shellSign('x${String.fromCharCode(0xFF02)}'), isTrue);
    expect(shellSign('x${String.fromCharCode(0xFF0B)}'), isTrue);
    expect(shellSign('x${String.fromCharCode(0x2033)}'), isTrue);
    expect(shellSign('caf\u00E9'), isTrue);
  });

  test('SEC-04b: IoProcessLauncher refuses elevated shellLine for batch files', () async {
    if (!Platform.isWindows) {
      return;
    }
    final err = await IoProcessLauncher().start(
      const LaunchSpec(r'C:\Windows\Temp\launch.bat..', <String>[], '', shellLine: '"-connect" "1.2.3.4"'),
    );
    expect(err, isNotNull);
    expect(err, contains('batch file'));
  });

  test('SEC-04c: isSafeHttpsUrl validates strict https URLs without shell/control characters', () {
    expect(isSafeHttpsUrl('https://rehlsw.example.test/news?v=1#top'), isTrue);
    expect(isSafeHttpsUrl('https://github.com/triple030/reHLSW/releases/tag/v1.0.0'), isTrue);
    expect(isSafeHttpsUrl('http://rehlsw.example.test/'), isFalse);
    expect(isSafeHttpsUrl('https://user:pass@rehlsw.example.test/'), isFalse);
    expect(isSafeHttpsUrl('https://rehlsw.example.test/" --arg'), isFalse);
    expect(isSafeHttpsUrl('https://rehlsw.example.test/a b'), isFalse);
    expect(isSafeHttpsUrl('https://rehlsw.example.test/\r\ncmd'), isFalse);
    expect(isSafeHttpsUrl(r'https://rehlsw.example.test/\..\evil'), isFalse);
    expect(isSafeHttpsUrl('https://'), isFalse);
  });

  test('SEC-03: Windows runner hardens DLL search, crash dump scope, and CFG/CET flags', () {
    final mainCpp = File('windows/runner/main.cpp').readAsStringSync();
    expect(mainCpp, contains('SetDefaultDllDirectories'));
    expect(mainCpp, isNot(contains('MiniDumpWithIndirectlyReferencedMemory')));
    expect(mainCpp, contains('APPDATA'));

    final cmake = File('windows/runner/CMakeLists.txt').readAsStringSync();
    expect(cmake, contains('/guard:cf'));
    expect(cmake, contains('/GUARD:CF'));
    expect(cmake, contains('/CETCOMPAT'));
  });
}
