// 05 L14c, L28a: for every game of the Internet tab, the mods under it have a name, a shipped picture
// (the mod's, else the game's) and a count; choosing one shows exactly its folder; virtual entries have none.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

void main() {
  setUp(() {
    GameIcon.dir = '../assets/icons/games';
    ServersModel.iconExists = GameIcon.exists;
  });

  test('every game: its mods with name, picture and count; a chosen mod shows exactly its folder', () async {
    const sep = ServersModel.modSep;
    // WARDOGS uses a 2-level Tier -> Region tree (tested in wardogs_test.dart) instead of folder mods.
    final games = [for (final d in catalog.games) if (isListedGame(d) && d.onlineSource.isNotEmpty && d.key != 'wardogs') d];
    final net = FakeNet(internet: <String, List<ServerRecord>>{});
    final folders = <String, List<String>>{};
    var ip = 0;
    for (final d in games) {
      final own = d.folders?.first ?? (d.key.startsWith('halflife_') ? 'cstrike' : 'base');
      final f = <String>[own, if (d.key.startsWith('halflife_')) ...['dod', 'tfc'] else ...['moda', 'modb']];
      folders[d.name] = f;
      net.internet[d.name] = <ServerRecord>[
        for (var i = 0; i < 6; i++)
          rec('s$i', '198.51.${(ip ~/ 250) % 250}.${ip++ % 250 + 1}', 27015, game: d.name).copyWith(folder: f[i < 3 ? 0 : (i < 5 ? 1 : 2)]),
      ];
    }
    final m = model(net: net)..setTab(ServersTab.internet);
    final bad = <String>[];
    for (final d in games) {
      m.chooseGame(d.name);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      final mods = m.modsOf(d.name);
      final f = folders[d.name]!;
      if (mods.length != 3 || mods.first != '${d.name}$sep${f[0].toLowerCase()}') {
        bad.add('${d.key}: mods $mods');
        continue;
      }
      final choice = m.gameChoices;
      final at = choice.indexOf(d.name);
      if (at < 0 || choice.sublist(at + 1, at + 4).join() != mods.join()) {
        bad.add('${d.key}: Game box ${choice.length > at + 3 && at >= 0 ? choice.sublist(at + 1, at + 4) : choice}');
      }
      for (var i = 0; i < 3; i++) {
        final e = mods[i];
        final n = const [3, 2, 1][i];
        final name = m.modName(e);
        final label = m.gameChoiceLabel(e);
        final icon = m.iconOf(e);
        if (name.isEmpty || !label.endsWith('[$n]') || !label.contains(name)) {
          bad.add('${d.key} ${f[i]}: name "$name" label "$label"');
        }
        if (icon != m.iconOf(d.name, f[i]) || (icon.isNotEmpty && !GameIcon.exists(icon))) {
          bad.add('${d.key} ${f[i]}: picture "$icon"');
        }
        if (i > 0 && !d.key.startsWith('halflife_') && icon != m.iconOf(d.name)) {
          bad.add('${d.key} ${f[i]}: unknown mod shows "$icon", game "${m.iconOf(d.name)}"');
        }
      }
      m.chooseGame(mods[1]);
      await Future<void>.delayed(Duration.zero);
      final shown = [for (final r in m.view) r.rec.folder.toLowerCase()];
      if (shown.length != 2 || shown.any((x) => x != f[1].toLowerCase())) {
        bad.add('${d.key}: mod ${f[1]} shows $shown');
      }
    }
    for (final (v, _, _) in virtualGames) {
      expect(m.modsOf(v), isEmpty, reason: v);
    }
    expect(games.length, greaterThan(100));
    expect(bad, isEmpty, reason: bad.join('\n'));
  });
}
