// 05 L14c: the Game box lists the mods of a chosen GoldSrc game under it.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

void main() {
  const hl = 'Half-Life (Steam)';
  const sep = ServersModel.modSep;
  List<ServerRecord> rows() => <ServerRecord>[
    for (var i = 0; i < 3; i++) rec('cs $i', '198.51.100.${i + 1}', 27015, game: hl).copyWith(folder: 'cstrike'),
    for (var i = 0; i < 2; i++) rec('dod $i', '198.51.100.${i + 11}', 27015, game: hl).copyWith(folder: 'dod'),
    rec('tfc', '198.51.100.21', 27015, game: hl).copyWith(folder: 'tfc'),
  ];

  test('mods under the chosen game: biggest first, with icon, label and count (05 L14c)', () async {
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{hl: rows()}))..setTab(ServersTab.internet);
    // another game chosen: no mod entries
    expect(m.gameChoices.any((g) => g.contains(sep)), isFalse);
    m.chooseGame(hl);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final list = m.gameChoices;
    final at = list.indexOf(hl);
    expect(list.sublist(at + 1, at + 4), <String>['$hl${sep}cstrike', '$hl${sep}dod', '$hl${sep}tfc']);
    expect(m.gameChoiceLabel('$hl${sep}cstrike'), endsWith('(cstrike)  [3]'));
    expect(m.gameLabel('$hl${sep}dod'), endsWith('(dod)'));
    expect(m.iconOf('$hl${sep}dod'), m.iconOf(hl, 'dod'));

    // choosing a mod keeps the game's list and shows only that folder
    m.chooseGame('$hl${sep}dod');
    await Future<void>.delayed(Duration.zero);
    expect(m.game, '$hl${sep}dod');
    expect(<String>[for (final r in m.view) r.rec.folder], everyElement('dod'));
    expect(m.view.length, 2);
    // the mods stay listed under the game while one of them is chosen
    expect(m.gameChoices.sublist(at + 1, at + 4), <String>['$hl${sep}cstrike', '$hl${sep}dod', '$hl${sep}tfc']);
  });

  test('one folder only: no sub entries', () async {
    final only = <ServerRecord>[rec('cs', '198.51.100.1', 27015, game: hl).copyWith(folder: 'cstrike')];
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{hl: only}))..setTab(ServersTab.internet);
    m.chooseGame(hl);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(m.gameChoices.any((g) => g.contains(sep)), isFalse);
  });
  test('every game lists its mods, not only Half-Life (05 L14c)', () async {
    const q3 = 'Quake 3 Arena';
    final q = <ServerRecord>[
      for (var i = 0; i < 3; i++) rec('osp $i', '198.51.100.${i + 1}', 27960).copyWith(folder: 'osp'),
      rec('cpma', '198.51.100.9', 27960).copyWith(folder: 'cpma'),
    ];
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: q}))..setTab(ServersTab.internet);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final list = m.gameChoices;
    final at = list.indexOf(q3);
    expect(list.sublist(at + 1, at + 3), <String>['$q3${sep}osp', '$q3${sep}cpma']);
    expect(m.gameChoiceLabel('$q3${sep}osp'), endsWith('(osp)  [3]'));
  });
}
