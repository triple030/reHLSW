// 07 J13e with 02 rule 34a a Jedi Knight 2 1.02 server picks the 1.02 install, a 1.04 server the 1.04
// one (version texts of live servers); without 34a both read "P15"/"P16" and the join always asks.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/q3.dart' show q3Version;
import 'package:test/test.dart';

void main() {
  final c = Catalog.build(MapCatalogFiles(const {}));
  const v102 = JoinEntry(id: 'a', title: 'Jedi Knight 2', exe: r'C:\JK2 102\GameData\jk2mp.exe', note: '1.02');
  const v104 = JoinEntry(id: 'b', title: 'Jedi Knight 2', exe: r'C:\JK2\GameData\jk2mp.exe', note: '1.04');

  test('the server version picks the install', () {
    final s102 = q3Version({'version': 'JK2MP: v1.02 linux-i386 Jan 1 2003', 'protocol': '15'});
    final s104 = q3Version({'version': 'JK2MP: v1.04mv linux-amd64 Feb 15 2018', 'protocol': '16'});
    expect((s102, s104), ('1.02 (P15)', '1.04 (P16)'));
    expect(preferredEntry(c, [v102, v104], version: s102)?.id, 'a');
    expect(preferredEntry(c, [v102, v104], version: s104)?.id, 'b');
  });

  test('an install of unknown version: ask (no guess)', () {
    const unknown = JoinEntry(id: 'c', title: 'Jedi Knight 2', exe: r'C:\Other\jk2mp.exe');
    expect(preferredEntry(c, [unknown, v104], version: '1.02 (P15)'), isNull);
  });
}
