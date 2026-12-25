// 08 G12a: Find installed games works in steps and serves the event loop between them.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

/// A slow disk: every read takes 2 ms of the thread.
class _SlowFs extends MemLibFs {
  @override
  Uint8List? read(String path, {required int max}) {
    final sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < 2) {}
    return super.read(path, max: max);
  }
}

String _acf(int id, String dir) => '"AppState"\n{\n\t"appid"\t\t"$id"\n\t"name"\t\t"T$id"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"$dir"\n}\n';

AppLibrary _computer(MemLibFs fs) {
  const steam = r'C:\Steam';
  const apps = r'C:\Steam\steamapps';
  fs.writeAtomic('$apps\\libraryfolders.vdf', utf8.encode('"libraryfolders"\n{\n}\n'));
  for (var i = 0; i < 200; i++) {
    fs.writeAtomic('$apps\\appmanifest_${900000 + i}.acf', utf8.encode(_acf(900000 + i, 'Tool $i')));
  }
  fs.writeAtomic('$apps\\appmanifest_730.acf', utf8.encode(_acf(730, 'Counter-Strike Global Offensive')));
  final registry = MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': steam});
  final lib = Library(fs, '/user')..load();
  return AppLibrary(catalog, lib, registry: registry, fs: fs, transport: null, nowMs: () => 0);
}

void main() {
  test('08 G12a the search serves the event loop, says it runs, and a second start joins it', () async {
    final app = _computer(_SlowFs());
    var ticks = 0;
    var go = true;
    Future<void> beat() async {
      while (go) {
        await Future<void>.delayed(Duration.zero);
        ticks++;
      }
    }

    final beating = beat();
    expect(app.finding, isFalse);
    final first = app.findInstalledAsync();
    expect(app.finding, isTrue);
    final second = app.findInstalledAsync();
    expect(identical(first, second), isTrue, reason: 'no second pass');
    final n = await first;
    go = false;
    await beating;
    expect(app.finding, isFalse);
    expect(n, 1);
    expect(app.lib.entries.where((e) => e.steamAppId == 730), hasLength(1));
    // 200 manifests of 2 ms: at least a few dozen turns of the loop, never one 400 ms block
    expect(ticks, greaterThan(20));
  });

  test('08 G12a the steps give the same result as the whole search', () async {
    final a = _computer(MemLibFs());
    final b = _computer(MemLibFs());
    final n = a.findInstalled();
    final m = await b.findInstalledAsync();
    expect(n, 1);
    expect(m, n);
    expect([for (final e in b.lib.entries) '${e.gameKey}|${e.steamAppId}'], [for (final e in a.lib.entries) '${e.gameKey}|${e.steamAppId}']);
    expect(await b.findInstalledAsync(), 0);
  });

  test('08 G12a Settings says it looks while the search runs, then what it found', () async {
    final app = _computer(_SlowFs());
    final ctl = SettingsController(ui: UiSettings.memory(), catalog: catalog, fs: plat.MemFs(), userDir: '/u', library: app);
    final run = ctl.findInstalledGames();
    expect(ctl.note, 'Looking for installed games ...');
    final again = ctl.findInstalledGames();
    expect(await run, 1);
    expect(await again, 1);
    expect(ctl.note, '1 installed game found.');
  });
}
