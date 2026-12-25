// 13 S100d: a live switch between every skin and theme (reHLSW Retro and its four themes included) keeps every window's
// state: the tree under the skin moves, it is not built anew (a second start of the Servers window
// would show an empty window).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/ui/servers/retro_servers.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'skins_support.dart';

class _Probe extends StatefulWidget {
  const _Probe();
  static int inits = 0;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    _Probe.inits++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// Every skin and theme, each Retro theme between two others.
final List<(String, String)> _walk = <(String, String)>[
  ('2003', '2003 Original'),
  ('reHLSW Retro', 'Retro Dark'),
  ('reHLSW', 'reHLSW Bright'),
  ('reHLSW Retro', 'Retro Bright'),
  ('2003', '2003 Original'),
  ('2003', 'Noir Glass'),
  ('reHLSW Retro', 'Dark Glass'),
  ('reHLSW', 'reHLSW Dark'),
];

void _use(UiSettings ui, String skin, String theme) {
  ui.setSkin(skin);
  ui.setTheme(theme);
}

void main() {
  // first in the file: the XP and 2005/2007 pictures load before any other window was built here
  testWidgets('13 S100d: the real Servers window switches through every skin and theme, keeps its state, never blank', (t) async {
    final (m, ui, _) = await pumpSkin(t, 'reHLSW');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(m.view, isNotEmpty);
    final first = m.view[3];
    m.select(first);
    m.sortBy('players');
    m.sortBy('players');
    await t.pump();
    final state = t.state<State<ServersWindow>>(find.byType(ServersWindow));
    final sort = (m.sortColumn, m.sortAsc);
    for (final (skin, theme) in _walk) {
      _use(ui, skin, theme);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull, reason: '$skin / $theme');
      expect(identical(t.state<State<ServersWindow>>(find.byType(ServersWindow)), state), isTrue, reason: 'the window started anew at $skin / $theme');
      // the one-window shell under reHLSW Retro, never an empty window
      expect(find.byType(RetroServersView), skin == plat.Skins.retro ? findsOneWidget : findsNothing, reason: '$skin / $theme');
      expect(find.byKey(ValueKey<String>('row:${first.key}')), findsOneWidget, reason: 'the rows at $skin / $theme');
      expect(m.selected?.key, first.key, reason: '$skin / $theme');
      expect((m.sortColumn, m.sortAsc), sort, reason: '$skin / $theme');
      expect(m.tab, ServersTab.internet);
    }
    await settle(t);
    // the pictures of 2005 and 2007 made while the window was shown end before the tree goes
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  test('13 S100d: the walk covers every skin and default themes of reHLSW Retro', () {
    final skins = <String>{for (final w in _walk) w.$1};
    expect(skins, <String>{for (final s in plat.Skins.all) s.name});
    final retro = <String>{for (final w in _walk) if (w.$1 == plat.Skins.retro) w.$2};
    expect(retro, containsAll(<String>['Retro Bright', 'Retro Dark']));
  });

  testWidgets('13 S100d: switching through every skin and theme never builds the content anew', (t) async {
    _Probe.inits = 0;
    final ui = UiSettings.memory()..setSkin('reHLSW');
    await t.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: Skin(ui: ui, child: const _Probe())));
    await t.pump();
    expect(_Probe.inits, 1);
    for (final (skin, theme) in _walk) {
      _use(ui, skin, theme);
      expect((ui.skin, ui.theme), (skin, theme));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(_Probe.inits, 1, reason: 'after the switch to $skin / $theme');
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

}
