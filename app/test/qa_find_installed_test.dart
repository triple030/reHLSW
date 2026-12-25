// Startup game discovery: the first start search (08 G9 to G12) on a synthetic machine: registry hints, Steam with
// several library folders (one gone, one on another drive), a cut libraryfolders.vdf, 300 app manifests (broken ones,
// one listed twice, path tricks), WON and Steam Half-Life side by side, Quake 3 found twice by two spellings, a second
// run. Nothing throws, every install once, nothing outside the given folders is looked at.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

/// Counts every path the search touches.
class _CountingFs extends MemLibFs {
  final Set<String> touched = <String>{};
  @override
  bool exists(String path) {
    touched.add(path);
    return super.exists(path);
  }

  @override
  bool dirExists(String path) {
    touched.add(path);
    return super.dirExists(path);
  }

  @override
  Uint8List? read(String path, {required int max}) {
    touched.add(path);
    return super.read(path, max: max);
  }
}

void _file(MemLibFs fs, String path, [String text = 'x']) => fs.writeAtomic(path, utf8.encode(text));

String _acf(int id, String name, String dir, {int flags = 4}) =>
    '"AppState"\n{\n\t"appid"\t\t"$id"\n\t"name"\t\t"$name"\n\t"StateFlags"\t\t"$flags"\n\t"installdir"\t\t"$dir"\n}\n';

void main() {
  test('first start search on a made-up computer: every install once, broken parts skipped (08 G9 to G12)', () {
    final fs = _CountingFs();
    // Steam on C:, a second library on D:, one gone (E:), libraryfolders.vdf cut in the middle
    const steam = r'C:\Steam';
    _file(fs, '$steam\\steamapps\\libraryfolders.vdf',
        '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"C:\\\\Steam"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"D:\\\\SteamLib"\n\t}\n\t"2"\n\t{\n\t\t"path"\t\t"E:\\\\Gone"\n\t}\n\t"3"\n\t{\n\t\t"pa');
    fs.mkdirs(r'D:\SteamLib\steamapps');
    // Half-Life (Steam) with Counter-Strike, app 70 also listed in the second library
    _file(fs, '$steam\\steamapps\\appmanifest_70.acf', _acf(70, 'Half-Life', 'Half-Life'));
    _file(fs, r'D:\SteamLib\steamapps\appmanifest_70.acf', _acf(70, 'Half-Life', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\hl.exe');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\cstrike\\liblist.gam', 'game "Counter-Strike"');
    // CS2 on D:, an app being downloaded (StateFlags without bit 4), path tricks, broken manifests, 300 unknown apps
    _file(fs, r'D:\SteamLib\steamapps\appmanifest_730.acf', _acf(730, 'Counter-Strike 2', 'Counter-Strike Global Offensive'));
    _file(fs, r'D:\SteamLib\steamapps\appmanifest_440.acf', _acf(440, 'Team Fortress 2', 'Team Fortress 2', flags: 1026));
    _file(fs, '$steam\\steamapps\\appmanifest_10.acf', _acf(10, 'Counter-Strike', r'..\..\Windows'));
    _file(fs, '$steam\\steamapps\\appmanifest_20.acf', '"AppState" { "appid" "20" "StateFlags" ');
    _file(fs, '$steam\\steamapps\\appmanifest_30.acf', '\u0000' * 300000);
    for (var i = 0; i < 300; i++) {
      _file(fs, '$steam\\steamapps\\appmanifest_${900000 + i}.acf', _acf(900000 + i, 'Tool $i', 'Tool $i'));
    }
    // WON Half-Life beside it, found by its own registry hint; Quake 3 by two spellings of one folder
    _file(fs, r'C:\Sierra\Half-Life\hl.exe');
    _file(fs, r'C:\Sierra\Half-Life\valve\liblist.gam', 'game "Half-Life"');
    _file(fs, r'C:\Sierra\Half-Life\cstrike\liblist.gam', 'game "Counter-Strike"');
    _file(fs, r'F:\Games\Quake III Arena\Quake3.exe');
    fs.aliases[r'F:\GAMES~1\QUAKEI~1'] = r'F:\Games\Quake III Arena';
    final registry = MapRegistry(<String, String>{
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': steam,
      r'HKEY_CURRENT_USER\Software\Valve\Half-Life|InstallPath': r'C:\Sierra\Half-Life',
      r'HKEY_LOCAL_MACHINE\SOFTWARE\Id\Quake III Arena|INSTALLPATH': r'F:\GAMES~1\QUAKEI~1',
      // a hint to a folder that is gone and one with quotes and a file name
      r'HKEY_LOCAL_MACHINE\Software\Sierra OnLine\Setup\CSTRIKE|Directory': r'G:\Gone\Counter-Strike',
    });
    final lib = Library(fs, '/user')..load();
    final app = AppLibrary(catalog, lib, registry: registry, fs: fs, transport: null, nowMs: () => 0);
    final n = app.findInstalled();
    expect(n, greaterThan(0));
    final rows = <String>[for (final e in lib.entries) '${e.gameKey}|${e.steamAppId}|${e.exePath}|${lib.modOf(e)}'];
    // every install once
    expect(rows.toSet().length, rows.length, reason: rows.join('\n'));
    String? key(String k) => lib.entries.where((e) => e.gameKey == k).firstOrNull?.gameKey;
    expect(key('halflife_steam'), isNotNull);
    expect(key('halflife_won'), isNotNull);
    expect(key('quake3'), isNotNull);
    expect(lib.entries.where((e) => e.gameKey == 'quake3'), hasLength(1), reason: 'two spellings of one folder are one install');
    expect(lib.entries.where((e) => e.steamAppId == 730), hasLength(1));
    expect(lib.entries.where((e) => e.steamAppId == 440), isEmpty, reason: 'a download in progress is not installed');
    expect(lib.entries.where((e) => e.steamAppId == 10), isEmpty, reason: 'installdir with .. is refused');
    // Steam and WON Half-Life side by side, each with its Counter-Strike
    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'cstrike'), hasLength(1));
    expect(lib.entries.where((e) => e.gameKey == 'halflife_won' && lib.modOf(e) == 'cstrike'), hasLength(1));
    // the rows of the Games list: one per install, Half-Life (Steam) once although app 70 is listed twice
    final shown = lib.listRows();
    expect(shown.where((r) => r.title == 'Half-Life' && r.entry.gameKey == 'halflife_steam'), hasLength(1), reason: [for (final r in shown) '${r.title} ${r.note}'].join('\n'));
    // nothing outside the given places: no drive roots, no walks over a whole disk
    expect(fs.touched.where((p) => RegExp(r'^[A-Z]:\\?$').hasMatch(p)), isEmpty);
    expect(fs.touched.length, lessThan(2000), reason: 'the search looks at hint paths only');
    // a second run finds nothing new
    expect(app.findInstalled(), 0);
  });
}
