// 01 rule 41a: a q3 answer no rule knows goes to the one game whose list sources ask its protocol.
// Facts are from real answers (servers listed by the games' own masters).
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  ServerRecord answer(Map<String, String> kv) => ServerRecord(
      name: 'x', game: '', players: 0, max: 0, map: '', pingMs: 0, host: '198.51.100.1', port: 27960, raw: {for (final e in kv.entries) e.key: e.value});
  List<String> keepers(Map<String, String> kv) => [
        for (final g in cat.games)
          if ((g.family == 'q3' || g.family == 'nq') && listKeeps(cat, g, answer(kv))) g.key
      ];
  // 41a only adds: quake3 keeps every answer no rule knows; the owner game gets it too
  List<String> owners(Map<String, String> kv) => [for (final k in keepers(kv)) if (k != 'quake3') k];

  test('own protocols: Soldier of Fortune 2, Jedi Academy, Jedi Knight 2, Elite Force, RtCW', () {
    expect(owners({'version': 'SoF2Plus 1.00_ge2bf3ef linux-x86_64 Oct 22 2026', 'gamename': 'sof2mp', 'protocol': '2004'}), ['soldierfortune2']);
    expect(owners({'version': 'OpenJK-MP: vUNKNOWN', 'gamename': 'basejka', 'protocol': '26'}), ['jediacademy']);
    expect(owners({'version': 'Linux CA', 'gamename': 'Movie Battles II R22.5.03', 'protocol': '26'}), ['jediacademy']);
    expect(owners({'version': '[^1LHJ^7]:^2FFA', 'gamename': '^1[Lamer Hunter Jedi] ^2FFA', 'protocol': '25'}), ['jediacademy']);
    expect(owners({'protocol': '15', 'hostname': '[ El Psy Congroo ]'}), ['jediknight2']);
    expect(owners({'version': 'ioST:V HM v1.20 compatible', 'gamename': 'baseEF', 'protocol': '24'}), ['eliteforce']);
    expect(owners({'version': 'RtcwPro 1.4.0.3 linux-i386 Dec 14 2024', 'gamename': 'RtcwPro 1.4', 'protocol': '60'}), ['rtcw']);
    expect(owners({'version': 'rtcw 1.x win-x86 Dec 18 2023', 'gamename': '^7rtcw^1Pub', 'protocol': '57'}), ['rtcw']);
  });

  test('a protocol two games ask stays with quake3 (68: Quake 3 and Urban Terror)', () {
    expect(keepers({'version': 'SomethingNew 1.0', 'protocol': '68'}), contains('quake3'));
    expect(keepers({'version': 'SomethingNew 1.0', 'protocol': '68'}), isNot(contains('urbanterror')));
  });

  test('a named protocol claims only answers of that gamename (Warfork 26 is not Jedi Academy)', () {
    expect(owners({'version': 'OpenJK-MP: latest', 'gamename': 'japro', 'protocol': '26'}), ['jediacademy']);
    expect(keepers({'version': '2.15 x86_64 Nov 12 2024 Linux', 'gamename': 'Warfork', 'fs_game': 'basewf', 'protocol': '26'}), ['warfork']);
  });

  test('a rule still wins over the protocol', () {
    expect(keepers({'version': 'Q3 1.32c linux-i386 May  8 2006', 'gamename': 'cpma', 'protocol': '60'}), ['quake3']);
  });

  test('data rules (probed 2026-12-02): CoD 1.1 servers, CoD4 X getinfo answers, OpenArena, Unvanquished, Smokin\' Guns', () {
    expect(keepers({'gamename': 'main', 'shortversion': '1.1', 'protocol': '1', 'codextended': 'CoDExtended v20'}), ['callofduty']);
    expect(keepers({'gamename': 'Call of Duty', 'shortversion': '1.51', 'protocol': '22'}), ['callofduty_uo']);
    expect(keepers({'gamename': 'Call of Duty', 'shortversion': '1.5', 'protocol': '6'}), ['callofduty']);
    expect(keepers({'hw': '1', 'ki': '1', 'pswrd': '0', 'shortversion': 'x21', 'build': '1154', 'protocol': '6'}), ['callofduty4']);
    expect(keepers({'hw': '1', 'pb': '0', 'mod': '0', 'pname': 'mp_harbor', 'protocol': '6'}), isNot(contains('callofduty4')));
    expect(keepers({'version': 'ioq3+oa 1.36_SVN1910M linux-x86_64 Dec 25 2011', 'gamename': 'baseoa', 'protocol': '71'}), ['openarena']);
    expect(keepers({'version': 'ioq3 1.36_g038ba59a', 'gamename': 'baseoa', 'com_gamename': 'Quake3Arena'}), ['openarena']);
    expect(keepers({'version': 'Q3 1.32e linux-x86_64 Nov 25 2026', 'gamename': 'baseq3', 'protocol': '71'}), ['quake3']);
    expect(keepers({'version': 'Unvanquished 0.56.2 Linux amd64', 'gamename': 'Unvanquished', 'protocol': '86'}), ['unvanquished']);
    expect(keepers({'version': 'ioq3 1.36 linux-x86_64', 'gamename': 'smokinguns', 'protocol': '68'}), ['smokinguns']);
    // Q3Rally must not match the Quake 3 rule Q3.* and show under Quake 3
    expect(keepers({'version': 'Q3Rally v0.8.5 linux-x86_64 Nov 30 2026', 'gamename': 'baseq3r', 'com_gamename': 'Q3Rally'}), ['q3rally']);
    expect(keepers({'gamename': 'DarkPlaces-Quake', 'protocol': '3'}), ['netquake']);
  });

  test('41a never takes: an unknown answer stays with quake3; a matched rule is never overridden; two claims guess nothing', () {
    expect(keepers({'version': 'OpenJK-MP: vUNKNOWN', 'gamename': 'basejka', 'protocol': '26'}), containsAll(['quake3', 'jediacademy']));
    // a Warfork rule match on a protocol Jedi Academy asks stays Warfork
    expect(keepers({'gamename': 'Warfork', 'protocol': '26'}), ['warfork']);
    // CoD and CoD4 both ask protocol 6: nothing guessed for an answer no rule knows
    expect(owners({'hw': '1', 'pb': '0', 'protocol': '6'}), isEmpty);
    // 68 is asked by Quake 3, Urban Terror and Smokin' Guns
    expect(owners({'version': 'SomethingNew', 'protocol': '68'}), isEmpty);
  });

  test('Minecraft Bedrock protocol 649 and 671 pass listKeeps', () {
    final be = cat.byKey('minecraft_be')!;
    expect(be.maxProto, greaterThanOrEqualTo(100000));
    for (final proto in const [649, 671, 748]) {
      final rec = ServerRecord(
        name: 'Bedrock Server',
        game: be.name,
        players: 12,
        max: 100,
        map: 'Bedrock level',
        pingMs: 30,
        host: '198.51.100.10',
        port: 19132,
        proto: proto,
      );
      expect(listKeeps(cat, be, rec), isTrue, reason: 'proto $proto');
    }
  });

  test('folderMatches prevents left4dead2 from bleeding into left4dead while allowing separator variants', () {
    expect(folderMatches('left4dead', 'left4dead'), isTrue);
    expect(folderMatches('left4dead_custom', 'left4dead'), isTrue);
    expect(folderMatches('left4dead2', 'left4dead'), isFalse);
    expect(folderMatches('left4dead2', 'left4dead2'), isTrue);

    final l4d1 = cat.byKey('left4dead')!;
    final l4d2 = cat.byKey('left4dead2')!;
    final l4d2Rec = ServerRecord(
      name: 'L4D2 Coop',
      game: '',
      players: 4,
      max: 8,
      map: 'c1m1_hotel',
      pingMs: 25,
      host: '198.51.100.20',
      port: 27015,
      folder: 'left4dead2',
      appId: 550,
      raw: {'appid': '550', 'folder': 'left4dead2'},
    );
    expect(listKeeps(cat, l4d2, l4d2Rec), isTrue);
    expect(listKeeps(cat, l4d1, l4d2Rec), isFalse);
  });
}
