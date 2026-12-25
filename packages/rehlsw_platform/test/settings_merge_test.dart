// Two tabs of the web version (or two runs of the program) share one settings.json: each save writes only what its own
// side changed over what the file holds by then.
import 'dart:convert';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  late MemFs fs;

  SettingsStore open() => SettingsStore(fs: fs, dir: '/user', errorLine: (_) {})..load();
  Settings kept() => Settings.fromJson(jsonDecode(utf8.decode(fs.files['/user/settings.json']!)) as Map<String, Object?>);

  setUp(() {
    fs = MemFs();
    open()
      ..current.set('ui.skin', '2003')
      ..current.set('srv.tab', '0')
      ..saveNow();
  });

  test('different keys changed on both sides are both kept, in either order of saving', () {
    for (final aFirst in [true, false]) {
      final a = open(), b = open();
      a.current.set('ui.density', 'large$aFirst');
      b.current.set('srv.f.map', 'de_dust2$aFirst');
      for (final s in aFirst ? [a, b] : [b, a]) {
        s.saveNow();
      }
      expect((kept().get('ui.density'), kept().get('srv.f.map'), kept().get('ui.skin')), ('large$aFirst', 'de_dust2$aFirst', '2003'));
    }
  });

  test('a fixed field and an Ini value merge the same way', () {
    final a = open(), b = open();
    a.current.language = 'German';
    a.saveNow();
    b.current.zoomStep = 1;
    b.saveNow();
    expect((kept().language, kept().zoomStep), ('German', 1));
    expect(b.current.language, 'German', reason: 'the live settings follow the file');
  });

  test('the same key: the later save wins, an unchanged one never does', () {
    final a = open(), b = open();
    a.current.set('ui.skin', 'reHLSW');
    a.saveNow();
    b.saveNow();
    expect(kept().get('ui.skin'), 'reHLSW');
    a.current.set('ui.skin', 'a');
    b.current.set('ui.skin', 'b');
    a.saveNow();
    b.saveNow();
    expect(kept().get('ui.skin'), 'b');
  });

  test('a key the other side removed stays removed', () {
    final a = open(), b = open();
    a.current.ini.remove('ui.skin');
    a.saveNow();
    b.current.set('srv.tab', '1');
    b.saveNow();
    expect(kept().ini.containsKey('ui.skin'), isFalse);
    expect(kept().get('srv.tab'), '1');
  });

  test('takeOver brings the other side into the live settings, tells once, and keeps own changes', () {
    final a = open(), b = open();
    final live = b.current;
    var told = 0;
    b.onTakenOver = () => told++;
    b.current.set('srv.tab', '3');
    a.current
      ..set('ui.skin', 'reHLSW')
      ..set('srv.tab', '2');
    a.saveNow();
    expect(b.takeOver(), isTrue);
    expect(identical(b.current, live), isTrue);
    expect((live.get('ui.skin'), live.get('srv.tab'), told), ('reHLSW', '3', 1));
    expect(b.takeOver(), isFalse);
    expect(told, 1);
    b.saveNow();
    expect((kept().get('ui.skin'), kept().get('srv.tab')), ('reHLSW', '3'));
  });

  test('a file that cannot be read changes nothing', () {
    final a = open();
    fs.files['/user/settings.json'] = utf8.encode('{"Ini": ');
    expect(a.takeOver(), isFalse);
    expect(a.current.get('ui.skin'), '2003');
  });
}
