// A settings.json with lone surrogate escapes (hand edited, cut in the middle of an emoji by another tool): every text
// that shows such a value would throw "string is not well-formed UTF-16" at each frame (13 S15a).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

bool _wellFormed(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 0xD800 && c <= 0xDBFF) {
      if (i + 1 >= s.length) return false;
      final d = s.codeUnitAt(++i);
      if (d < 0xDC00 || d > 0xDFFF) return false;
    } else if (c >= 0xDC00 && c <= 0xDFFF) {
      return false;
    }
  }
  return true;
}

void main() {
  test('every text read from settings.json is well formed UTF-16; a whole pair stays (S15a)', () {
    const text = r'{"Language": "x\ud800", "InstallRoot": "\udc00y", '
        r'"Ini": {"srv.f.name2": "Nick\ud800", "srv.f.name": "\udfff", "srv.f.map": "ok \ud83c\udfae", "k\ud800": "v"}}';
    final fs = MemFs()..files['/user/settings.json'] = Uint8List.fromList(utf8.encode(text));
    final s = (SettingsStore(fs: fs, dir: '/user', errorLine: (_) {})..load()).current;
    final all = <String>[
      s.language, s.installRoot,
      ...s.ini.keys, ...s.ini.values,
    ];
    for (final x in all) {
      expect(_wellFormed(x), isTrue, reason: x.codeUnits.toString());
    }
    expect(s.get('srv.f.name2'), 'Nick\ufffd');
    expect(s.get('srv.f.map'), 'ok \u{1F3AE}');
  });
}
