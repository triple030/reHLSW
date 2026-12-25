// Deep links: links.register = 0 takes back the rehlsw: link of this program only (16 X71a).
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/win32.dart';

void main() {
  const exe = r'C:\Games\reHLSW\reHLSW.exe';
  String out(String cmd) => '\r\n${r'HKEY_CURRENT_USER\Software\Classes\rehlsw\shell\open\command'}\r\n    (Standard)    REG_SZ    $cmd\r\n\r\n';

  test('the scheme is this program: taken back; another program or no command: left alone', () {
    expect(Win32.schemeOpens(out('"$exe" "%1"'), exe), isTrue);
    expect(Win32.schemeOpens(out('"c:/games/rehlsw/REHLSW.EXE" "%1"'), exe), isTrue);
    expect(Win32.schemeOpens(out(r'"D:\Other\reHLSW.exe" "%1"'), exe), isFalse);
    expect(Win32.schemeOpens(out(r'"C:\Games\reHLSW\reHLSW.exe.bak" "%1"'), exe), isFalse);
    expect(Win32.schemeOpens('ERROR: The system was unable to find the specified registry key or value.', exe), isFalse);
    expect(Win32.schemeOpens(out('"$exe" "%1"'), ''), isFalse);
  });
}
