// 15 B52 (every direction control) and 16 X51 (device names), audit O3 and O6.
import 'package:rehlsw_platform/src/common/text.dart';
import 'package:rehlsw_platform/src/security/paths.dart';
import 'package:test/test.dart';

void main() {
  test('15 B52: announcement text drops every direction control', () {
    for (final c in [0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]) {
      expect(newsText('a${String.fromCharCode(c)}b', 80, lines: false), 'ab', reason: c.toRadixString(16));
    }
    expect(newsText('Gr\u00fc\u00dfe', 80, lines: false), 'Gr\u00fc\u00dfe');
  });

  test('16 X51: device names with superscript digits, console names, spaces before the dot', () {
    for (final n in ['com\u00b9', 'COM\u00b2.txt', 'lpt\u00b3.yml', 'CONIN\$', 'conout\$.log', 'con .txt', 'aux  .yml', 'nul']) {
      expect(isDeviceName(n), isTrue, reason: n);
    }
    for (final n in ['console', 'com10', 'conin', 'lpt\u2074', 'comet.yml', 'quake3.yml']) {
      expect(isDeviceName(n), isFalse, reason: n);
    }
  });
}
