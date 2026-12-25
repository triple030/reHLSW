// Names, types and endings of the files a page takes and gives.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/web/file_names.dart';

void main() {
  test('a picked name is a plain file name', () {
    expect(safeFileName('  my list.txt '), 'my list.txt');
    expect(safeFileName(r'..\..\etc/passwd'), '.._.._etc_passwd');
    expect(safeFileName('a\u0000b\u001Fc\u007F.txt'), 'a_b_c_.txt');
    expect([for (final n in const <String>['', '   ', '.', '..', ' .. ']) safeFileName(n)], everyElement('file'));
  });

  test('a file name has no direction characters and at most 128 characters, its ending kept', () {
    expect(safeFileName('list\u202Etxt.exe\u2066\u2069'), 'listtxt.exe');
    final long = safeFileName('${'a' * 300}.txt');
    expect((long.length, long.endsWith('a.txt')), (maxFileName, true));
    expect(safeFileName('a' * 300).length, maxFileName);
    // a character outside the first plane is two units and never cut in half
    final wide = safeFileName('${'\u{1F600}' * 100}x.txt');
    expect(wide.length, lessThanOrEqualTo(maxFileName));
    expect(wide.runes.where((r) => r >= 0xD800 && r < 0xE000), isEmpty);
    expect(wide, endsWith('.txt'));
  });

  test('a stored name is a file below the folder of the user', () {
    for (final ok in const <String>['settings.json', 'lang/German.txt', 'themes/My theme.yml', 'settings.json.bad']) {
      expect(storedNameOk(ok), isTrue, reason: ok);
    }
    for (final bad in <String>['', '..', '../x', 'a/../b', 'a//b', '/x', 'x/', r'a\b', 'c:x', 'a\u0000b', 'a\nb', 'x.', 'x ', 'a*', 'a\u202Eb', 'a' * 256]) {
      expect(storedNameOk(bad), isFalse, reason: bad);
    }
  });

  test('the oldest picked files go until the new one fits', () {
    const sizes = <String, int>{'a': 30, 'b': 20, 'c': 10};
    expect(evictedFor(sizes, 4, maxFiles: 8, maxBytes: 64), isEmpty);
    expect(evictedFor(sizes, 5, maxFiles: 8, maxBytes: 64), <String>['a']);
    expect(evictedFor(sizes, 50, maxFiles: 8, maxBytes: 64), <String>['a', 'b']);
    expect(evictedFor(sizes, 1, maxFiles: 3, maxBytes: 64), <String>['a']);
    expect(evictedFor(sizes, 100, maxFiles: 8, maxBytes: 64), <String>['a', 'b', 'c']);
  });

  test('a download has the type of its ending', () {
    expect(textTypeOf('history.CSV'), 'text/csv;charset=utf-8');
    expect(textTypeOf('list.json'), 'application/json');
    expect([for (final n in const <String>['list.txt', 'list.sslf', 'list']) textTypeOf(n)], everyElement('text/plain;charset=utf-8'));
  });

  test('a file filter gives whole endings, a wildcard within one is left out', () {
    expect(acceptOf('Theme files (*.yml;*.res)\u0000*.yml;*.res\u0000All files\u0000*.*\u0000\u0000'), '.yml,.res');
    expect(acceptOf('Server lists\u0000*.txt;*.sslf;*.sl*;*.sl33\u0000'), '.txt,.sslf,.sl33');
    expect(acceptOf('All files\u0000*.*\u0000'), '');
    expect((acceptOf(null), acceptOf('no patterns')), ('', ''));
  });
}
