// A settings.json held for a moment at the start (a scan, a sync) is read once it is
// let go, so the user's settings show and this run's changes are kept; held for good, nothing is written (13 S13a, S13b).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

class _HeldFs extends MemFs {
  _HeldFs(this.heldReads);
  int heldReads;
  @override
  Uint8List? read(String path, {int max = 1 << 30}) {
    if (path.endsWith('settings.json') && heldReads > 0) {
      heldReads--;
      return null;
    }
    return super.read(path, max: max);
  }
}

void main() {
  const text = '{"Ini": {"ui.skin": "2003"}}';

  test('held for a moment at the start: read once it is let go, changes kept (S13b)', () {
    final fs = _HeldFs(2)..files['/user/settings.json'] = Uint8List.fromList(utf8.encode(text));
    final waits = <Duration>[];
    final s = SettingsStore(fs: fs, dir: '/user', errorLine: (_) {}, pause: waits.add)..load();
    expect(s.held, isFalse);
    expect(s.current.get('ui.skin'), '2003', reason: 'the user saw the defaults for a lock of 200 ms');
    expect(waits, hasLength(2));
    s.current.set('ui.density', 'large');
    s.saveNow();
    expect(utf8.decode(fs.files['/user/settings.json']!), allOf(contains('2003'), contains('large')));
  });

  test('held for good: bounded short backoff (at most 80 ms), nothing written over the file (S13a)', () {
    final fs = _HeldFs(1000)..files['/user/settings.json'] = Uint8List.fromList(utf8.encode(text));
    final waits = <Duration>[];
    final s = SettingsStore(fs: fs, dir: '/user', errorLine: (_) {}, pause: waits.add)..load();
    expect(s.held, isTrue);
    expect(waits.fold(Duration.zero, (a, b) => a + b), lessThanOrEqualTo(const Duration(milliseconds: 80)));
    s.saveNow();
    expect(utf8.decode(fs.files['/user/settings.json']!), text);
  });

  test('schemaVersion: 1 written on save and legacy files without schemaVersion load cleanly', () {
    final fs = MemFs()..files['/user/settings.json'] = Uint8List.fromList(utf8.encode(text));
    final s = SettingsStore(fs: fs, dir: '/user', errorLine: (_) {})..load();
    expect(s.current.get('ui.skin'), '2003');
    s.saveNow();
    final saved = jsonDecode(utf8.decode(fs.files['/user/settings.json']!)) as Map<String, Object?>;
    expect(saved['schemaVersion'], Settings.schemaVersion);
  });

  test('13 S6b: every write tells whether the folder took it; a refused one keeps the values in memory', () {
    final fs = MemFs();
    final told = <bool>[];
    final lines = <String>[];
    final s = SettingsStore(fs: fs, dir: '/user', errorLine: lines.add)..onSaved = told.add;
    s.current.set('ui.density', 'large');
    s.saveNow();
    expect(told, <bool>[true]);
    // a full disk or a folder turned read only
    fs.readOnlyDirs.add('/user');
    s.current.set('ui.density', 'compact');
    s.saveNow();
    expect(told, <bool>[true, false]);
    expect(lines, hasLength(1));
    expect(s.current.get('ui.density'), 'compact');
    expect(utf8.decode(fs.files['/user/settings.json']!), contains('large'), reason: 'the old file is whole');
    fs.readOnlyDirs.clear();
    s.saveNow();
    expect(told, <bool>[true, false, true]);
    expect(utf8.decode(fs.files['/user/settings.json']!), contains('compact'));
  });
}
