/// Tests for Choose a version filtering, always-shown versions, and distinguishing folder\exe paths (07 J14).
library;

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  group('fittingForChoose', () {
    final hl1110 = const JoinEntry(
      id: 'hl-1110',
      title: 'Half-Life',
      note: 'WON 1.1.1.0',
      exe: r'C:\Games\Half-Life 1.1.1.0\hl.exe',
      launchOptions: '-console',
      gameKey: 'halflife_won',
    );
    final agMod = const JoinEntry(
      id: 'mod-ag',
      title: 'Adrenaline Gamer',
      note: 'WON 1.1.1.0',
      exe: r'C:\Games\Half-Life 1.1.1.0\hl.exe',
      launchOptions: '-game aghl -console',
      gameKey: 'halflife_won',
    );
    final csMod = const JoinEntry(
      id: 'mod-cs15',
      title: 'Counter-Strike 1.5',
      note: 'WON 1.1.1.0',
      exe: r'C:\Games\Half-Life 1.1.1.0\hl.exe',
      launchOptions: '-game cstrike -console',
      gameKey: 'halflife_won',
    );
    final cs13Mod = const JoinEntry(
      id: 'mod-cs13',
      title: 'Counter-Strike 1.3',
      note: 'WON 1.1.1.0',
      exe: r'C:\Games\Half-Life 1.1.1.0\hl.exe',
      launchOptions: '-game cstrike13 -console',
      gameKey: 'halflife_won',
    );
    final csRetail = const JoinEntry(
      id: 'cs-retail',
      title: 'Counter-Strike 1.5',
      note: 'WON 1.1.1.0 retail',
      exe: r'C:\Games\Counter-Strike\cstrike.exe',
      launchOptions: '-console',
      gameKey: 'halflife_won',
    );
    final all = [hl1110, agMod, csMod, cs13Mod, csRetail];

    test('base game (empty or valve folder) shows only real executables, never -game mods', () {
      expect(fittingForChoose(all).map((e) => e.id).toList(), ['cs-retail', 'hl-1110']);
      expect(fittingForChoose(all, folder: 'valve').map((e) => e.id).toList(), ['cs-retail', 'hl-1110']);
    });

    test('mod server (cstrike) shows only matching mod/retail entries, never unrelated mods', () {
      expect(fittingForChoose(all, folder: 'cstrike').map((e) => e.id).toList(), ['mod-cs15', 'cs-retail']);
    });

    test('mod server without a dedicated entry falls back to base executables only', () {
      expect(fittingForChoose(all, folder: 'ns').map((e) => e.id).toList(), ['cs-retail', 'hl-1110']);
    });
  });

  group('distinctExePaths', () {
    test('always includes parent folder and expands colliding parent folders upward', () {
      expect(
        distinctExePaths([
          r'C:\Games\Half-Life 1.1.1.0\hl.exe',
          r'C:\Games\Counter-Strike\cstrike.exe',
        ]),
        [r'Half-Life 1.1.1.0\hl.exe', r'Counter-Strike\cstrike.exe'],
      );

      expect(
        distinctExePaths([
          r'C:\Old\Half-Life\hl.exe',
          r'D:\New\Half-Life\hl.exe',
        ]),
        [r'Old\Half-Life\hl.exe', r'New\Half-Life\hl.exe'],
      );
    });
  });

  test('libraryJoinEntries always carries version notes even for uniquely named entries', () {
    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    lib.entries.addAll([
      LibraryEntry(id: '00000000-0000-0000-0000-000000000001')
        ..title = 'Half-Life (WON 1.1.1.0)'
        ..gameKey = 'halflife_won'
        ..exePath = r'C:\Games\Half-Life 1.1.1.0\hl.exe',
      LibraryEntry(id: '00000000-0000-0000-0000-000000000002')
        ..title = 'Counter-Strike 1.3 (WON 1.1.1.0)'
        ..gameKey = 'halflife_won'
        ..exePath = r'C:\Games\Half-Life 1.1.1.0\hl.exe'
        ..launchOptions = '-game cstrike13',
      LibraryEntry(id: '00000000-0000-0000-0000-000000000003')
        ..title = 'Counter-Strike 1.5 retail (WON 1.1.1.0)'
        ..gameKey = 'halflife_won'
        ..exePath = r'C:\Games\Counter-Strike\cstrike.exe',
    ]);
    final entries = libraryJoinEntries(lib);
    expect([for (final e in entries) '${e.title} | ${e.note}'], [
      'Half-Life | WON 1.1.1.0',
      'Counter-Strike 1.3 | WON 1.1.1.0',
      'Counter-Strike 1.5 | WON 1.1.1.0 retail',
    ]);
  });

  group('halfLifeClientChoices default grouping sort', () {
    test('keeps compatibility priority buckets intact while grouping identical other mods cleanly', () {
      final catalog = Catalog.build(DirCatalogFiles('../../data'));
      final won = catalog.byKey('halflife_won')!;
      const entries = <JoinEntry>[
        JoinEntry(
          id: 'tfc-steam',
          title: 'Team Fortress Classic 1.5',
          note: 'Steam',
          exe: r'C:\Steam\Half-Life\hl.exe',
          launchOptions: '-game tfc',
          gameKey: 'halflife_steam',
        ),
        JoinEntry(
          id: 'ric-won',
          title: 'Ricochet',
          note: 'WON 1.1.1.0',
          exe: r'C:\Games\HL1110\hl.exe',
          launchOptions: '-game ricochet',
          gameKey: 'halflife_won',
        ),
        JoinEntry(
          id: 'dmc-steam',
          title: 'Deathmatch Classic',
          note: 'Steam',
          exe: r'C:\Steam\Half-Life\hl.exe',
          launchOptions: '-game dmc',
          gameKey: 'halflife_steam',
        ),
        JoinEntry(
          id: 'tfc-won10',
          title: 'Team Fortress Classic 1.0',
          note: 'WON 1.0.1.6',
          exe: r'C:\Games\HL1016\hl.exe',
          launchOptions: '-game tfc',
          gameKey: 'halflife_won',
        ),
        JoinEntry(
          id: 'hl-steam',
          title: 'Half-Life',
          note: 'Steam',
          exe: r'C:\Steam\Half-Life\hl.exe',
          gameKey: 'halflife_steam',
        ),
        JoinEntry(
          id: 'dmc-won',
          title: 'Deathmatch Classic',
          note: 'WON 1.1.1.0',
          exe: r'C:\Games\HL1110\hl.exe',
          launchOptions: '-game dmc',
          gameKey: 'halflife_won',
        ),
        JoinEntry(
          id: 'cs15-won',
          title: 'Counter-Strike 1.5',
          note: 'WON 1.1.1.0',
          exe: r'C:\Games\HL1110\hl.exe',
          launchOptions: '-game cstrike',
          gameKey: 'halflife_won',
        ),
        JoinEntry(
          id: 'ric-steam',
          title: 'Ricochet',
          note: 'Steam',
          exe: r'C:\Steam\Half-Life\hl.exe',
          launchOptions: '-game ricochet',
          gameKey: 'halflife_steam',
        ),
        JoinEntry(
          id: 'hl-won',
          title: 'Half-Life',
          note: 'WON 1.1.1.0',
          exe: r'C:\Games\HL1110\hl.exe',
          gameKey: 'halflife_won',
        ),
        JoinEntry(
          id: 'cs15-xash-bad',
          title: 'Counter-Strike 1.5',
          note: 'Xash3D',
          exe: r'C:\Games\Xash\xash3d.exe',
          launchOptions: '-game cstrike',
          gameKey: 'halflife_xash3d',
          incompatReason: encryptedClientDllXash3dReason,
        ),
      ];

      final ordered = halfLifeClientChoices(
        entries,
        won,
        folder: 'cstrike',
        includeIncompatible: true,
      );
      expect(ordered.map((e) => e.id).toList(), <String>[
        'cs15-won',
        'hl-won',
        'hl-steam',
        'dmc-steam',
        'dmc-won',
        'ric-steam',
        'ric-won',
        'tfc-won10',
        'tfc-steam',
        'cs15-xash-bad',
      ]);
    });
  });
}
