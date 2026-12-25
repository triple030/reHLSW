// Parity with the old app: texts of the old windows that the inventory listed without a test, looked up
// in the drawn new window. Each entry: inventory line (docs/qa/2026-12-02/old-app-inventory.tsv) and the old text.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/games/dialog_shots.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'game_options_test.dart' as options show open;
import 'games_dialogs_test.dart' show host, library;
import 'join_test.dart' show connect, entry, listed, q3;
import 'support.dart';

/// Every text drawn in the window (Text, RichText, Label) as one list.
List<String> _texts(WidgetTester t) => [
      for (final e in find.byWidgetPredicate((w) => w is RichText).evaluate()) (e.widget as RichText).text.toPlainText(),
      for (final e in find.byWidgetPredicate((w) => w is Text).evaluate()) (e.widget as Text).data ?? '',
    ];

void expectTexts(WidgetTester t, Map<int, String> want, String where) {
  final have = _texts(t);
  final miss = [
    for (final e in want.entries)
      if (!have.any((h) => h.contains(e.value.trim()))) '${e.key}: "${e.value}"'
  ];
  expect(miss, isEmpty, reason: 'not drawn in $where');
}

void main() {
  testWidgets('Settings: texts of the old Interface, Friends & Chat and Master Servers pages', (t) async {
    final ctl = SettingsController(ui: UiSettings(plat.Settings()), catalog: catalog, fs: plat.MemFs(), userDir: '/user');
    addTearDown(ctl.dispose);
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: SettingsWindow.defaultSize.width,
          height: SettingsWindow.defaultSize.height,
          child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
        ),
      ),
    );
    await t.pumpAndSettle();
    // 13 S19f: the old texts 357, 358, 1676, 1678 (the two New Private Message switches) are gone
    expectTexts(t, const {
      1672: 'Open folder...',
      1673: 'New template',
      1680: 'Close all windows when a game starts',
    }, 'Interface');
    expect(_texts(t).where((x) => x.contains('Notification in the top-right corner') || x.contains('Flash the chat in the task bar')), isEmpty);
    await t.tap(find.byKey(const ValueKey<String>('settings-tab:masters')));
    await t.pumpAndSettle();
    expectTexts(t, const {
      1483: 'Master servers, comma separated',
      1484: 'Test result',
      1490: 'Steam (all Steam games)',
    }, 'Master Servers');
    await t.tap(find.text('Steam (all Steam games)'));
    await t.pumpAndSettle();
    expectTexts(t, const {1486: 'Get one: steamcommunity.com/dev/apikey'}, 'Master Servers, Steam');
  });

  test('1515, 13 S19e: Test on a game without a list says so and asks nobody (ServersMastersPage.cs:396)', () async {
    final asked = <String>[];
    final ctl = SettingsController(
      ui: UiSettings(plat.Settings()),
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      testMasterEntryFn: (d, slot, entry) async {
        asked.add(entry);
        return MasterProbeResult(master: entry, ip: '', port: 0, ok: false, count: 0, ms: 0);
      },
    );
    addTearDown(ctl.dispose);
    // a game whose slot has no built in entries (its own empty list): the scans read no slot for it (03 rule 61a), so
    // the old "No master server entered yet. Type one above, then test." would promise an entry that nobody asks
    // 13 S19i: a game of a family with its own slot (03 rule 63) is editable and tested; this is one without
    ctl.selectMasterGame(ctl.filteredMasterGames.firstWhere((g) {
      if (g.def == null || slotFor(catalog, g.def!)?.defaults.isEmpty != true) return false;
      ctl.selectMasterGame(g);
      return ctl.selectedMasterSlot == null;
    }));
    await ctl.testMasters('master.example.org:27950/68');
    expect(ctl.masterLog, <String>['Game: ${ctl.selectedMaster.name}', 'This game has no master server list.']);
    expect(asked, isEmpty);
  });

  // the Games dialogs as the check runs show them (dialog_shots.dart), texts of the old windows
  final dialogs = <String, Map<int, String>>{
    'install': {1093: 'Download size: ', 1095: 'Create desktop shortcut', 1096: 'Create an application shortcut'},
    'rename': {1098: 'New name (only in this client):', 1099: 'Leave it empty to restore the original name.'},
    'preparing': {1115: 'Preparing to play '},
    'move-library': {1111: 'Preparing...'},
    'redist': {1250: 'Official installer, checked before it runs.', 1251: 'Do not ask again for this game', 1253: 'Start anyway'},
    // 1274 Open folder, 1277 Show details, 1289 Installing Game: not drawn (08 GD8; the server install they belonged to is dropped)
    'progress-done': {1281: 'Content hosting provided by:'},
    'uninstall': {1278: 'Uninstalling '},
    'license': {970: 'Open license page'},
    // Open install folder is shown after installation completes (in showProgress), not before installing.
    'new-game': {
      1084: 'GoldSrc / Source (A2S, details)',
      1136: 'Master server type:',
      1138: 'Query / LAN port(s):',
      1146: 'WON master servers (old Half-Life)',
      1155: 'Game folder (optional):',
    },
  };
  for (final e in dialogs.entries) {
    testWidgets('Games dialog ${e.key}: texts of the old window', (t) async {
      final ctx = await host(t);
      final lib = library(entries: [
        LibraryEntry(id: '11111111-2222-4333-8444-000000000001')
          ..title = 'Quake 3 Arena'
          ..exePath = r'C:\Games\Quake3\quake3.exe'
          ..gameKey = 'quake3',
      ]);
      showDialogShot(ctx, e.key, lib, GamesFlows(lib, plat.Settings(), sys: GamesSys(windows: false)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expectTexts(t, e.value, 'dialog ${e.key}');
    });
  }

  testWidgets('Game options: texts of the old Options window (GamesPropertiesWindow.axaml.cs)', (t) async {
    await options.open(t, 'Quake 3 Arena');
    await t.pumpAndSettle();
    expectTexts(t, const {
      1172: 'Game preset:',
      1182: 'Start game with:',
      1183: 'Join servers with:',
      1184: 'Steam app ID:',
    }, 'Options - Quake 3 Arena');
  });

  testWidgets('Game options of a launcher game: When joining a server (GamesPropertiesWindow.axaml.cs:195, 08 G23)', (t) async {
    await options.open(t, 'Arma 3');
    await t.pumpAndSettle();
    expectTexts(t, const {
      1192: 'When joining a server:',
      1189: 'Ask each time',
    }, 'Options - Arma 3');
  });

  testWidgets('line 102: Enter in the password field presses the default button Connect (old UiSteam.cs:1128)', (t) async {
    final locked = rec('Clan Base CTF', '198.51.100.5', 27960, password: true);
    final net = FakeNet(internet: {q3: [locked]}, answers: {'198.51.100.5:27960': locked});
    final launcher = FakeLauncher();
    await listed(t, net, launcher: launcher);
    await connect(t, 'Clan Base CTF');
    final field = find.descendant(of: find.byKey(const ValueKey<String>('join-password')), matching: find.byType(EditableText));
    await t.enterText(field, 'fr4gn1ght');
    await t.showKeyboard(field);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.pump();
    expect(launcher.started.single.file, entry.exe);
    expect(launcher.started.single.args, containsAllInOrder(['+set', 'password', 'fr4gn1ght']));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
