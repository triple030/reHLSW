// 08 G16 over the whole catalog: the program file of every join template, in a folder named like its game, names that game;
// two games of one program name are told apart by the folder. Programs beside hl.exe (hl2.exe, hlds.exe, hltv.exe) are no
// Half-Life (hl2.exe in "Half-Life 2" must not be recognised as Half-Life).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final c = shippedCatalog();
  final t = JoinTemplates(c);
  final f = GameFinder(c, MemLibFs());

  test('every template program in its game folder names its game', () {
    final wrong = <String>[];
    var n = 0;
    for (final d in c.games) {
      final (file, sub) = t.exeFor(d);
      if (file.isEmpty || file.toLowerCase() == 'steam.exe') continue;
      // the Steam Half-Life is told from the WON one by its Steam folder (steam.inf, protocol 48)
      final folder = d.key == 'halflife_steam'
          ? 'Steam/steamapps/common/Half-Life'
          : d.key == 'counterstrike16'
              ? 'Steam/steamapps/common/Counter-Strike 1.6'
              : d.name.replaceAll(RegExp(r'[^A-Za-z0-9 ]'), '');
      final s = sub.replaceAll(RegExp(r'^[\\/]+|[\\/]+$'), '');
      final path = 'C:/Games/$folder/${s.isEmpty ? '' : '$s/'}${file.replaceAll(r'\', '/').split('/').last}';
      n++;
      final got = f.defForExe(path)?.key;
      if (got != d.key) wrong.add('${d.key}: $path -> $got');
    }
    expect(n, greaterThan(60));
    expect(wrong, isEmpty);
  });

  test('programs beside Half-Life are no Half-Life; hl.exe and retail launchers are', () {
    const st = 'C:/Program Files (x86)/Steam/steamapps/common';
    expect(f.defForExe('$st/Half-Life 2/hl2.exe')?.key, isNot(anyOf('halflife_steam', 'halflife_won')));
    expect(f.defForExe('C:/Games/Half-Life/hlds.exe'), isNull);
    expect(f.defForExe('C:/Games/Half-Life/hltv.exe'), isNull);
    expect(f.defForExe('C:/Games/Half-Life/voice_tweak.exe'), isNull);
    expect(f.defForExe('C:/Games/Half-Life/hl.exe')?.key, isNotNull);
    expect(f.defForExe('$st/Half-Life 2 Deathmatch/hl2.exe')?.key, 'halflife2dm');
  });

  test('Linux SteamLibrary detects debian-installation and Snap Steam roots', () {
    final snapFs = MemLibFs()..mkdirs('/home/alice/snap/steam/common/.local/share/Steam/steamapps');
    final snap = SteamLibrary(snapFs, windows: false, home: '/home/alice');
    expect(snap.root(), '/home/alice/snap/steam/common/.local/share/Steam');

    final debFs = MemLibFs()..mkdirs('/home/alice/.steam/debian-installation/steamapps');
    final deb = SteamLibrary(debFs, windows: false, home: '/home/alice');
    expect(deb.root(), '/home/alice/.steam/debian-installation');
  });

  test('GameFinder.isGoldSrcExe supports hl_linux and xash3d for mod discovery', () {
    final hlSteam = c.byKey('halflife_steam')!;
    final xash = c.byKey('halflife_xash3d')!;
    expect(GameFinder.isGoldSrcExe('/home/alice/.steam/steam/steamapps/common/Half-Life/hl_linux', hlSteam), isTrue);
    expect(GameFinder.isGoldSrcExe('C:/Games/Xash3D/xash3d.exe', xash), isTrue);
    expect(GameFinder.isGoldSrcExe('/home/alice/Games/Xash3D/xash3d', xash), isTrue);
    expect(GameFinder.isGoldSrcExe('C:/Games/Half-Life/hlds.exe', hlSteam), isFalse);

    final mfs = MemLibFs()
      ..put('C:/Games/Xash3D/xash3d.exe', const [0x4D, 0x5A])
      ..put('C:/Games/Xash3D/ag/liblist.gam', 'game "Adrenaline Gamer"\n'.codeUnits);
    final xf = GameFinder(c, mfs);
    final entries = xf.goldSrcEntries('C:/Games/Xash3D/xash3d.exe', xash);
    expect(entries.length, 2);
    expect(entries[1].$1, contains('(Xash3D)'));
    expect(entries[1].$2, '-game ag');
  });
}
