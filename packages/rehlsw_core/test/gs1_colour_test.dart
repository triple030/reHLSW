// 02 rule 44b Unreal Engine 1 colour codes (ESC and three colour characters) in GameSpy 1 names. Live:
// 43 of 76 Unreal servers and 1 of 775 UT99 servers sent them; the rows showed the colour bytes as letters.
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

Uint8List pkt(List<int> name) => Uint8List.fromList([
      ...r'\hostname\'.codeUnits, ...name, ...r'\hostport\7777\mapname\DmDeck16\numplayers\1\maxplayers\8\player_0\'.codeUnits,
      ...name, ...r'\frags_0\3\final\\queryid\1.1'.codeUnits,
    ]);

void main() {
  final d = Rig.catalog.byKey('unreal')!;
  // recorded host names: 152.53.160.233:7778 (Latin-1 colour bytes), 178.119.163.169:7021 (UTF-8 text)
  final cases = <List<int>, String>{
    [0x1B, 0xE0, 0x40, 0x40, 0xF8, 0x6B, 0x6F, 0x1B, 0xA4, 0x40, 0x40, ...'yono.de'.codeUnits]: 'økoyono.de',
    [0x1B, 0xC3, 0xB8, 0x40, 0x40, ...'NEWBIESPLAYGROUND.NET'.codeUnits, 0x1B, 0xC3, 0xB8, 0x40, 0x40, ...' Coop'.codeUnits]: 'NEWBIESPLAYGROUND.NET Coop',
    [0x1B, 0x01, 0xE0, 0x1D, ...'REAL CTF'.codeUnits]: 'REAL CTF',
  };
  cases.forEach((bytes, want) {
    test('colour codes go: $want', () async {
      final f = Rig().q.parse(d, pkt(bytes), const Endpoint('198.51.100.1', 7778), 30)!;
      expect(f.name, want);
      final r = Rig();
      r.fake.udpServer('198.51.100.1', 7778)
        ..onPrefix(r'\basic\'.codeUnits, [pkt(bytes)])
        ..onPrefix(r'\players\'.codeUnits, const []);
      final l = await r.clock.run(() => r.q.live(d, '198.51.100.1', 7777, queryPort: 7778));
      expect(l.info!.name, want);
      expect(l.players.single.name, want);
    });
  });
}
