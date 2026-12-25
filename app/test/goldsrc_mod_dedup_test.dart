import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

void _file(MemLibFs fs, String path, [String text = 'x']) => fs.writeAtomic(path, utf8.encode(text));

String _acf(int id, String name, String dir) =>
    '"AppState"\n{\n\t"appid"\t\t"$id"\n\t"name"\t\t"$name"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"$dir"\n}\n';

void main() {
  test('Steam GoldSrc mod deduplication skips standalone AppIDs for cstrike (10), tfc (20), dod (30), and czero (80)', () {
    final fs = MemLibFs();
    const steam = r'C:\Steam';
    _file(fs, '$steam\\steamapps\\libraryfolders.vdf', '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"C:\\\\Steam"\n\t}\n}\n');
    _file(fs, '$steam\\steamapps\\appmanifest_70.acf', _acf(70, 'Half-Life', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\appmanifest_10.acf', _acf(10, 'Counter-Strike', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\appmanifest_20.acf', _acf(20, 'Team Fortress Classic', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\appmanifest_30.acf', _acf(30, 'Day of Defeat', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\appmanifest_80.acf', _acf(80, 'Condition Zero', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\hl.exe');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\valve\\liblist.gam', 'game "Half-Life"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\cstrike\\liblist.gam', 'game "Counter-Strike"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\tfc\\liblist.gam', 'game "Team Fortress"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\dod\\liblist.gam', 'game "Day of Defeat"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\czero\\liblist.gam', 'game "Condition Zero"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\svencoop40b\\liblist.gam', 'game "Sven Co-op"\nversion "4.0"\n');

    final reg = MapRegistry(<String, String>{
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': steam,
    });
    final lib = Library(fs, '/user')..load();
    final app = AppLibrary(catalog, lib, registry: reg, fs: fs, nowMs: () => 0);

    final found = app.findInstalled();
    expect(found, greaterThan(0));

    // Only hl.exe -game <mod> entries exist, no duplicate steamAppId-only entries for 10/20/30/80.
    expect(lib.entries.where((e) => e.steamAppId == 10), isEmpty);
    expect(lib.entries.where((e) => e.steamAppId == 20), isEmpty);
    expect(lib.entries.where((e) => e.steamAppId == 30), isEmpty);
    expect(lib.entries.where((e) => e.steamAppId == 80), isEmpty);

    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'cstrike'), hasLength(1));
    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'tfc'), hasLength(1));
    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'dod'), hasLength(1));
    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'czero'), hasLength(1));

    final sven = lib.entries.singleWhere((e) => lib.modOf(e) == 'svencoop40b');
    expect(sven.title, 'Sven Co-op 4.0b (Steam)');

    // Installed set includes all four standalone catalog games served by the hl.exe mod entries.
    expect(app.installed, containsAll(<String>['Counter-Strike 1.6', 'Team Fortress Classic', 'Day of Defeat', 'Counter-Strike: Condition Zero']));
  });

  test('repairEntries cleans duplicate Steam GoldSrc mod entries and retitles raw-slug mod entries', () {
    final fs = MemLibFs();
    const hlExe = r'C:\Steam\steamapps\common\Half-Life\hl.exe';
    _file(fs, hlExe);
    _file(fs, r'C:\Steam\steamapps\common\Half-Life\dod\liblist.gam', 'game "Day of Defeat"\n');
    _file(fs, r'C:\Steam\steamapps\common\Half-Life\svencoop40b\liblist.gam', 'game "Sven Co-op"\nversion "4.0"\n');
    _file(fs, r'C:\Steam\steamapps\common\Half-Life\custommod\liblist.gam', 'game "Custom Lab"\nversion "1.4"\n');

    final lib = Library(fs, '/user');
    final dodMod = LibraryEntry(id: '00000000-0000-4000-8000-000000000001')
      ..title = 'Day of Defeat (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game dod -console';
    final dodDup = LibraryEntry(id: '00000000-0000-4000-8000-000000000002')
      ..title = 'Day of Defeat'
      ..gameKey = 'dod_13'
      ..steamAppId = 30;
    final svenRaw = LibraryEntry(id: '00000000-0000-4000-8000-000000000003')
      ..title = 'svencoop40b (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game svencoop40b -console';
    final customRaw = LibraryEntry(id: '00000000-0000-4000-8000-000000000004')
      ..title = 'custommod (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game custommod -console';
    final manualRaw = LibraryEntry(id: '00000000-0000-4000-8000-000000000005')
      ..title = 'svencoop40b (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game svencoop40b -console'
      ..manual = true;
    final renamedRaw = LibraryEntry(id: '00000000-0000-4000-8000-000000000006')
      ..title = 'svencoop40b (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game svencoop40b -console';
    lib.entries.addAll([dodMod, dodDup, svenRaw, customRaw, manualRaw, renamedRaw]);
    lib.rename(renamedRaw.id, 'svencoop40b (Steam)');

    final app = AppLibrary(catalog, lib, fs: fs, nowMs: () => 0);
    app.repairEntries();

    expect(lib.byId(dodDup.id), isNull, reason: 'duplicate Steam AppID 30 entry removed');
    expect(lib.byId(dodMod.id), isNotNull);
    expect(svenRaw.title, 'Sven Co-op 4.0b (Steam)');
    expect(customRaw.title, 'Custom Lab 1.4 (Steam)');
    expect(manualRaw.title, 'svencoop40b (Steam)', reason: 'manual entry untouched');
    expect(renamedRaw.title, 'svencoop40b (Steam)', reason: 'user-renamed entry untouched');
  });
}
