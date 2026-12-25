// settings.json held by another program (a byte range lock: backup or sync tools, a second
// copy of the program on the same folder) is not a broken file: the start keeps it as it is and never writes defaults
// over it, nor moves it aside (13 S13a).
import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  test('a settings file another program holds: not moved to .bad, not written over (S13a)', () async {
    final tmp = Directory.systemTemp.createTempSync('qa_locked');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final f = File('${tmp.path}/settings.json')..writeAsStringSync('{"Ini": {"ui.skin": "2003", "games.pinned": "quake3"}}');
    final before = f.readAsStringSync();
    final held = f.openSync(mode: FileMode.append)..lockSync(FileLock.exclusive);
    final lines = <String>[];
    final store = SettingsStore(fs: const IoFs(), dir: tmp.path, errorLine: lines.add)..load();
    // the other program lets go before the batched save (700 ms later)
    held
      ..unlockSync()
      ..closeSync();
    store.current.set('ui.density', 'large');
    store.saveNow();
    expect(File('${tmp.path}/settings.json.bad').existsSync(), isFalse, reason: 'a held file is not broken');
    expect(f.readAsStringSync(), before, reason: 'the defaults were written over the user settings');
    // the next start reads it as it was
    expect((SettingsStore(fs: const IoFs(), dir: tmp.path)..load()).current.get('ui.skin'), '2003');
  }, testOn: 'windows');
}
