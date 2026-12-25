// 08 G16 for the free standalone games: the program of each official release, in the folder the
// release unpacks to, in the folder the install makes and in a neutral one, names its own game, never Quake 3 (or the
// other way round). Program names and folders of the real archives (fixtures/client-zips.json).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final c = shippedCatalog();
  final f = GameFinder(c, MemLibFs());

  // (game, program path as the release has it, the install folder of reHLSW)
  const cases = <(String, String, String)>[
    ('openarena', 'openarena-0.8.8/openarena.exe', 'OpenArena'),
    ('openarena', 'openarena-0.8.8/openarena.x86_64', 'OpenArena'),
    ('q3rally', 'Q3Rally-v0.8.5-windows-x86_64/q3rally.x86_64.exe', 'Q3Rally'),
    ('q3rally', 'Q3Rally-v0.8.5-linux-x86_64/q3rally.x86_64', 'Q3Rally'),
    ('smokinguns', "Smokin' Guns 1.1/smokinguns.exe", 'SmokinGuns'),
    ('unvanquished', 'unvanquished_0.56.2/daemon.exe', 'Unvanquished'),
    ('teeworlds', 'DDNet-20.2.1-win64/DDNet.exe', 'Teeworlds'),
    ('teeworlds', 'teeworlds-0.7.5-win64/teeworlds.exe', 'Teeworlds'),
    ('redeclipse', 'redeclipse-2.0.0-win/bin/amd64/redeclipse.exe', 'RedEclipse'),
    ('assaultcube', 'AssaultCube 1.3.0.2/bin_win32/ac_client.exe', 'AssaultCube'),
    ('sauerbraten', 'Sauerbraten/bin64/sauerbraten.exe', 'Cube2Sauerbraten'),
    ('urbanterror', 'UrbanTerror43/Quake3-UrT.exe', 'UrbanTerror'),
    ('urbanterror', 'UrbanTerror43/Quake3-UrT.x86_64', 'UrbanTerror'),
    ('tremulous', 'tremulous/tremulous.exe', 'Tremulous'),
    ('nexuiz', 'Nexuiz/nexuiz.exe', 'Nexuiz'),
    ('xonotic', 'Xonotic/xonotic-wgl.exe', 'Xonotic'),
    ('padman', 'WorldofPadman/wop.x86_64.exe', 'WorldofPadman'),
  ];

  for (final (key, path, folder) in cases) {
    test('$path names $key', () {
      final name = path.split('/').last;
      final sub = path.split('/').skip(1).join('/');
      for (final p in ['C:/Games/$path', 'C:/Games/$folder/$sub', 'D:/x/$name']) {
        // daemon.exe alone names no game (the Daemon engine runs other games too); never Quake 3
        expect(f.defForExe(p)?.key, p == 'D:/x/daemon.exe' ? isNull : key, reason: p);
      }
    });
  }

  test('Quake 3 programs stay Quake 3', () {
    for (final p in ['C:/Games/Quake3/quake3.exe', 'C:/Games/Quake3/ioquake3/ioquake3.x86_64.exe', 'C:/Games/Quake3/quake3e.x64.exe', 'D:/x/quake3e.x64.exe']) {
      expect(f.defForExe(p)?.key, 'quake3', reason: p);
    }
  });
}
