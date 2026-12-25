// 07 J10, 16 X1: the real launcher opens only links of known schemes and starts only a program file that exists
//. Only refusals are run here: nothing starts.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

void main() {
  test('16 X1: links of other schemes are refused before the shell sees them', () async {
    final l = IoProcessLauncher();
    for (final url in const <String>[
      r'file:///C:/Windows/System32/calc.exe',
      r'C:\Windows\System32\calc.exe',
      r'\\server\share\x.exe',
      'javascript:alert(1)',
      'http://example.com/',
      'ms-settings:privacy',
      'search-ms:query=x',
      'mailto:a@b.c',
      ' https://example.com/',
      '',
    ]) {
      expect(await l.open(url), startsWith('Not a known link'), reason: url);
    }
    expect(l.lastPid, isNull);
  });

  test('07 J10: a program file that does not exist is never started', () async {
    final l = IoProcessLauncher();
    expect(await l.start(const LaunchSpec(r'C:\no\such\game.exe', <String>['+connect', '1.2.3.4:27015'], '')), startsWith('The game executable was not found'));
    expect(await l.start(const LaunchSpec('', <String>[], '')), startsWith('The game executable was not found'));
    expect(l.lastPid, isNull);
  });
}
