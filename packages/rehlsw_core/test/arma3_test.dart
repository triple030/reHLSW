// 02 rule 26 (old app GamesArma3.cs): Arma 3's binary mod block of the rules, decoded into readable lines.
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// A version 3 block: Laws of War DLC flag (one hash), difficulty 2, AI 1, 3rd person on, crosshair on; two mods: CBA_A3
/// (Workshop 450814997) and a creator DLC (app 1042220, no name).
List<int> block() => [
  3, 0, 0x40, 0x00, 0x80 | (1 << 3) | 2, 1, //
  0xAA, 0xBB, 0xCC, 0xDD, // DLC hash
  2, //
  1, 0, 0xFF, 2, 4, 0x15, 0xE4, 0xDE, 0x1A, 6, ...'CBA_A3'.codeUnits, //
  9, 9, 9, 9, 0x13, 0x2C, 0xE7, 0x0F, 0, //
];

List<int> escape(List<int> b) => [
  for (final x in b) ...switch (x) { 0 => [1, 3], 1 => [1, 1], 0xFF => [1, 2], _ => [x] },
];

/// The rules answer: the escaped block in two chunks named (1, 2) and (2, 2).
Uint8List rulesPacket() {
  final e = escape(block());
  final half = e.length ~/ 2;
  // a chunk must not end inside an escape pair
  final cut = e[half - 1] == 1 ? half + 1 : half;
  return Uint8List.fromList([
    0xFF, 0xFF, 0xFF, 0xFF, 0x45, 2, 0, //
    1, 2, 0, ...e.sublist(0, cut), 0, //
    2, 2, 0, ...e.sublist(cut), 0,
  ]);
}

void main() {
  joinTests();
  test('the chunks give the block, unescaped', () {
    expect(arma3Block(rulesPacket()), block());
  });

  test('version 3: DLCs, settings and the mods', () {
    final i = arma3Read(arma3Block(rulesPacket())!);
    expect(i.version, 3);
    expect(i.dlcFlags, 0x40);
    expect((i.difficulty, i.aiLevel, i.thirdPerson, i.crosshair), (2, 1, true, true));
    expect([for (final m in i.mods) (m.id, m.name, m.dlc)], [(450814997, 'CBA_A3', false), (1042220, 'DLC 1042220', true)]);
  });

  test('lines as the old app wrote them; with the install state when known', () {
    final i = arma3Read(arma3Block(rulesPacket())!);
    final l = arma3Lines(i, have: (m) => !m.dlc);
    expect(l.first, ('mod 0', '2 required, 1 missing'));
    expect(l, contains(('mod 1 (installed)', 'CBA_A3')));
    expect(l, contains(('dlc 2 (missing)', 'DLC 1042220')));
    expect(l, contains(('workshop ids', '450814997')));
    expect(l, contains(('dlc on server', 'Laws of War')));
    expect(arma3Lines(i).first, ('mod 0', '2 required'));
  });

  test('hostile blocks: missing chunk, cut table, garbage give null or no mods', () {
    final p = rulesPacket();
    expect(arma3Block(Uint8List.fromList(p.sublist(0, 12))), isNull);
    final cut = Uint8List.fromList(block().sublist(0, 20));
    expect(arma3Read(cut).mods, isEmpty);
    expect(arma3Read(Uint8List.fromList(List<int>.filled(5000, 200))).mods, isEmpty);
  });
}

void joinTests() {
  const cba = Arma3Mod(1, 450814997, 'CBA_A3');
  const ace = Arma3Mod(2, 463939057, 'ace');
  const dlc = Arma3Mod(3, 1042220, 'DLC 1042220', dlc: true);
  String? folder(int id) => id == 450814997 ? r'C:\Steam\steamapps\workshop\content\107410\450814997' : null;
  test('join: installed mods as -mod=, nothing missing asks nothing (J7b)', () async {
    var asked = 0;
    final a = await arma3JoinArg([cba], folder: folder, owned: (_) => true, ask: (t, x, b) async {
      asked++;
      return 'Cancel';
    });
    expect(a, r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997');
    expect(asked, 0);
    expect(await arma3JoinArg(null, folder: folder, owned: (_) => true, ask: (t, x, b) async => ''), '');
  });
  test('join: missing mods ask "Mods missing"; Join anyway keeps the installed ones, Cancel stops (J7b)', () async {
    String? text;
    final a = await arma3JoinArg([cba, ace, dlc], folder: folder, owned: (_) => false, ask: (t, x, b) async {
      expect(t, 'Mods missing');
      expect(b, ['Join anyway', 'Cancel']);
      text = x;
      return 'Join anyway';
    });
    expect(text, '2 of 3 mods of this server are not installed: ace, DLC 1042220. Without them the mission will not load.');
    expect(a, startsWith('-mod='));
    expect(await arma3JoinArg([ace], folder: folder, owned: (_) => true, ask: (t, x, b) async => 'Cancel'), isNull);
  });

  test('join: owned Creator DLCs are included in -mod= and cut mod list emits a notice', () async {
    const vn = Arma3Mod(4, 1227700, 'S.O.G. Prairie Fire', dlc: true);
    final notices = <String>[];
    final a = await arma3JoinArg(
      [cba, dlc, vn],
      folder: folder,
      owned: (app) => app == 1042220 || app == 1227700,
      ask: (t, x, b) async => fail('should not ask when all mods and CDLCs are installed'),
      cut: true,
      onNotice: notices.add,
    );
    expect(a, r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997;GM;VN');
    expect(notices, [arma3CutModsNotice]);

    final withCustomDir = await arma3JoinArg(
      [dlc],
      folder: folder,
      owned: (_) => true,
      dlcFolder: (app) => app == 1042220 ? r'C:\Steam\steamapps\common\Arma 3\GM' : null,
      ask: (t, x, b) async => 'Cancel',
    );
    expect(withCustomDir, r'-mod=C:\Steam\steamapps\common\Arma 3\GM');
  });

  test('launcher mode arguments pass -connect and -port without -noLauncher', () {
    expect(arma3LauncherArgs('198.51.100.7', 2302), ['-connect=198.51.100.7', '-port=2302']);
    expect(arma3LauncherArgs('198.51.100.7', 2302, password: 'secret'), ['-connect=198.51.100.7', '-port=2302', '-password=secret']);
    expect(arma3LauncherArgs('198.51.100.7', 2302, password: 'a+quit'), ['-connect=198.51.100.7', '-port=2302']);
  });
}
