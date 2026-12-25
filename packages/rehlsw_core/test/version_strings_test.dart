// 08 G21a: versions read from the text inside the program, in the form the servers of the game report (the strings are
// those of real programs: etl.exe, ioquake3.x86_64.exe, quake3.exe, WolfMP.exe).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  String detect(String key, String text) {
    final fs = MemLibFs();
    final b = BytesBuilder()
      ..add(Uint8List(4096))
      ..add(latin1.encode(text))
      ..add(Uint8List(64));
    fs.writeAtomic('/g/game.exe', b.takeBytes());
    return GameVersions(fs).detectAny(key, '/g/game.exe');
  }

  test('ET: Legacy and Enemy Territory 2.60b', () {
    expect(detect('wolfenstein_et', '^2ET Legacy v2.83.2 win-x86 Jan 19 2025\n'), '2.83.2');
    expect(detect('wolfenstein_et', 'ET 2.60b win-x86 May  8 2006'), '2.60b');
  });

  test('Quake 3: the id build and ioquake3', () {
    expect(detect('quake3', 'Q3 1.32 win-x86'), '1.32');
    expect(detect('quake3', 'say:\u0000ioq3 1.36_GIT_4003a5b-2021-03-17\u0000'), '1.36');
  });

  test('Return to Castle Wolfenstein multiplayer', () {
    expect(detect('rtcw', 'Mode\u0000Wolf 1.4-MP\u0000Three keys'), '1.4');
    expect(detect('rtcw', 'Wolf 1.41b-MP win-x86'), '1.41b');
  });

  // 07 J13e: several installs of one game, the server's version picks one without asking.
  test('the install of the server version is preferred', () {
    final c = Catalog.build(MapCatalogFiles(const {}));
    const ut436 = JoinEntry(id: 'a', title: 'Unreal Tournament', exe: r'C:\UT436\System\UnrealTournament.exe', note: '436');
    const ut469 = JoinEntry(id: 'b', title: 'Unreal Tournament', exe: r'C:\UT\System\UnrealTournament.exe', note: '469');
    expect(preferredEntry(c, [ut436, ut469], version: '469')?.id, 'b');
    expect(preferredEntry(c, [ut436, ut469], version: '436')?.id, 'a');
    expect(preferredEntry(c, [ut436, ut469], version: '451'), isNull);
    expect(preferredEntry(c, [ut436, ut469]), isNull);
    expect(serverVersionText('1.36 (P68)'), '1.36');
  });
}
