import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/window/window_keys.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'rcon_band_test.dart' show FakeRcon;
import 'support.dart';

class _MemStore implements ProtectedStore {
  final Map<String, String> data = <String, String>{};
  @override
  String? read(String name) => data[name];
  @override
  bool write(String name, String value) {
    data[name] = value;
    return true;
  }

  @override
  void remove(String name) => data.remove(name);
}

void main() {
  test('fresh profile starts with empty sidebar until a game is picked', () {
    final m = model(net: FakeNet(), settings: plat.Settings());
    expect(m.sidebarGames, isEmpty);
    m.pickGame('Quake 3 Arena');
    expect(m.sidebarGames, ['Quake 3 Arena']);
    m.dispose();
  });

  test('Steam key hint fires when scanning a Steam game without a saved Steam Web API key', () async {
    const aoc = 'Age of Chivalry';
    final s = plat.Settings()
      ..set('ui.density', 'compact')
      ..setBool('srv.hideDead', false);
    final m = model(
      net: FakeNet(internet: {
        aoc: [rec('AoC 1', '198.51.100.1', 27015, game: aoc)],
      }),
      settings: s,
    );
    m.hasSteamKey = () => false;
    m.chooseGame(aoc);
    await pumpEventQueue();
    expect(m.steamKeyHint, ('ageofchivalry', 1));
    m.dispose();
  });

  test('quickAddSubmit selects the newly added server row', () async {
    final m = model(net: FakeNet(), settings: plat.Settings());
    m.setTab(ServersTab.lists);
    final ok = await m.quickAddSubmit('198.51.100.77:27960');
    expect(ok, isTrue);
    expect(m.selected?.address, '198.51.100.77:27960');
    m.dispose();
  });

  test('RconController pinned keeps connection across server selection and forgetSavedPassword clears secret', () async {
    final store = _MemStore();
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (h, p, pw, set, {user = ''}) => FakeRcon(pw, set.protocol),
    );
    final a = ListRow(rec('Server A', '198.51.100.1', 27960, game: 'Quake 3 Arena'), query: const Endpoint('198.51.100.1', 27960));
    final b = ListRow(rec('Server B', '198.51.100.2', 27960, game: 'Quake 3 Arena'), query: const Endpoint('198.51.100.2', 27960));
    c
      ..follow(a)
      ..password = 'secret'
      ..remember = true;
    await c.connect();
    expect(c.connected, isTrue);
    expect(c.hasSavedPassword, isTrue);

    c.setPinned(true);
    c.follow(b);
    expect(c.connected, isTrue, reason: 'pinned RCON stays on Server A');
    expect(c.row?.address, '198.51.100.1:27960');

    c.forgetSavedPassword();
    expect(c.hasSavedPassword, isFalse);
    expect(c.remember, isFalse);
    expect(c.password, isEmpty);

    c.setPinned(false);
    c.follow(b);
    expect(c.connected, isFalse);
    expect(c.row?.address, '198.51.100.2:27960');
    c.dispose();
  });

  test('SettingsHost.openAtMasters notifies masterRequest when Settings is already open', () {
    final before = SettingsHost.masterRequest.value.$1;
    var opened = false;
    WindowViews.instance
      ..opened(999, 'settings')
      ..viewsAre(const [999]);
    try {
      SettingsHost.openAtMasters('steam:all', () => opened = true);
      expect(opened, isTrue);
      expect(SettingsHost.masterRequest.value.$1, before + 1);
      expect(SettingsHost.masterRequest.value.$2, 'steam:all');
    } finally {
      WindowViews.instance.viewsAre(const []);
    }
  });

  testWidgets('WindowKeys.setCtrl triggers on Ctrl+F only', (t) async {
    final keys = WindowKeys();
    var hits = 0;
    keys.setCtrl(LogicalKeyboardKey.keyF, () => hits++);
    final focus = FocusNode();
    await t.pumpWidget(
      Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: keys.handle,
        child: const SizedBox(width: 100, height: 100),
      ),
    );
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    expect(hits, 0);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(hits, 1);
    focus.dispose();
  });
}
