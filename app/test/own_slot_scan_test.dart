// 03 rule 63a, 13 S19i: a game without a built-in master list takes the user's own master servers on
// Settings > Master Servers, and the scans of the program ask them: the real core network on a fake wire.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/launch.dart' show findServersOf;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show shipped;
import 'journey_support_b.dart' show coreRig, runScan;

void main() {
  testWidgets('03 rule 63a, 13 S19i (M-01): own master servers of a game without a built-in list are saved and scanned', (t) async {
    final fs = plat.MemFs();
    String? userFile() {
      final b = fs.read('/user/games_user.yml', max: 1 << 20);
      return b == null ? null : utf8.decode(b);
    }

    Catalog build() => Catalog.build(MapCatalogFiles(shipped, <String, String>{'games_user.yml': ?userFile()}));
    final cat = build();
    SettingsController.reloadGames = () => cat.reload(build());
    addTearDown(() => SettingsController.reloadGames = null);
    final r = coreRig(cat);
    final m = ServersModel(catalog: cat, net: r.net, settings: plat.Settings(), fs: fs, userDir: '/user');
    addTearDown(m.dispose);
    SettingsController ctlFor(String game) => SettingsController(ui: UiSettings(m.settings), catalog: cat, fs: fs, userDir: '/user', masterGame: game);
    const prey = 'Prey', ef2 = 'Elite Force II';

    // before: no list, not a game of the Internet tab
    expect(m.net.hasSource(cat.byName(prey)!), isFalse);
    expect(m.allGames, isNot(contains(prey)));
    findServersOf(m, prey);
    expect(m.tab, ServersTab.lan, reason: 'no list yet: Find servers shows the LAN');
    m.setTab(ServersTab.internet);

    // Prey (Doom 3 engine): the own slot is the list, a host is enough
    final ctl = ctlFor('prey');
    expect(ctl.selectedMasterSlot?.id, 'game:prey');
    expect(ctl.masterProtocolNote, isNot('This game has no master server list.'));
    expect(ctl.masterEditText, '');
    ctl.applyMasters('prey.example.org');
    expect((ctl.note, ctl.noteError), ('Master servers saved for Prey.', false));
    expect(userFile(), 'masters:\n  game:prey:\n    - prey.example.org\n');
    expect(cat.problems, isEmpty);
    ctl.dispose();

    // the game is one of the Internet tab now; Server sources names the master; the scan asks it and only it
    expect(m.net.hasSource(cat.byName(prey)!), isTrue);
    expect(m.allGames, contains(prey));
    expect(m.sourcesOf(prey), <String>['prey.example.org']);
    findServersOf(m, prey);
    expect(m.tab, ServersTab.internet);
    await runScan(t, r.clock, m, () => m.chooseGame(prey));
    expect(r.fake.lookups.toSet(), <String>{'prey.example.org'});
    expect(<String>[for (final s in m.internetList!.sources) s.name], <String>['prey.example.org']);

    // Elite Force II (Quake 3 engine): an entry needs its protocol
    final e = ctlFor('eliteforce2');
    expect(e.selectedMasterSlot?.id, 'game:eliteforce2');
    e.applyMasters('ef2.example.org:27950');
    expect((e.note, e.noteError), ('"ef2.example.org:27950" is not a master server address.', true));
    e.applyMasters('ef2.example.org:27950/24');
    expect(e.noteError, isFalse, reason: e.note);
    expect(m.sourcesOf(ef2), <String>['ef2.example.org']);
    // Default takes the slot out: no list again
    e.resetMastersToDefault();
    expect(userFile(), isNot(contains('eliteforce2')));
    expect(m.net.hasSource(cat.byName(ef2)!), isFalse);
    e.dispose();

    // a GameSpy game without its game key and a family without an own slot: nothing to edit
    for (final key in const <String>['ut3', 'farcry']) {
      final c = ctlFor(key);
      expect(c.selectedMaster.def?.key, key);
      expect((c.selectedMasterSlot, c.masterProtocolNote), (null, 'This game has no master server list.'), reason: key);
      final before = userFile();
      c.applyMasters('master.example.org:28900');
      expect((c.note, c.noteError), ('Master list for this game is not editable.', true));
      expect(userFile(), before);
      c.dispose();
    }
  });
}
