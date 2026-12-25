// 13 S19e, 03 rule 10: a Steam key saved in Settings rescans the open Steam game, also a game chosen as a mod entry.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  test('13 S19e saving a Steam key rescans the open Steam game when it is a mod entry (GAME and folder)', () async {
    final net = FakeNet(internet: {'Half-Life (Steam)': [rec('HL', '198.51.100.7', 27015, game: 'Half-Life (Steam)')]});
    final m = model(net: net);
    addTearDown(m.dispose);
    m.setTab(ServersTab.internet);
    m.chooseGame('Half-Life (Steam)${ServersModel.modSep}cstrike');
    await pumpEventQueue();
    final before = net.scans;
    final ctl = SettingsController(ui: UiSettings.memory(), catalog: catalog, fs: plat.MemFs(), userDir: '/user', store: MemStore(), servers: m, masterGame: 'steam:all');
    addTearDown(ctl.dispose);
    ctl.applyMasters('0123456789abcdef0123456789ABCDEF');
    await pumpEventQueue();
    expect(net.scans, before + 1);
  });
}
