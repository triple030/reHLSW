// 13 S45c (old app AppTray.BuildMenu, Loc.T): the tray menu is data from the app, translated;
// window titles of the runner go through the lookup too.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ipc_opens.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/start_windows.dart';
import 'package:rehlsw/core/tray_menu.dart';
import 'package:rehlsw/main.dart' show handleTrayAction;
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => Lang.use('English', const {}));

  test('entries in the old order, group lines; labels translated', () {
    final m = trayMenu();
    expect(m.map((e) => e['id']), ['open', '', 'games', 'servers', 'settings', '', 'exit']);
    final before = Lang.changes.value;
    Lang.use('German', const {'Open reHLSW': 'reHLSW öffnen', 'Exit reHLSW': 'reHLSW beenden'});
    expect(Lang.changes.value, before + 1);
    final de = trayMenu();
    expect(de.first['label'], 'reHLSW öffnen');
    expect(de.last['label'], 'reHLSW beenden');
  });

  test('13 S45d no Friends, IRC or status entry: their old actions do nothing', () {
    expect(trayMenu().map((e) => e['id']).where((id) => const <String>{'friends', 'irc'}.contains(id) || '$id'.startsWith('status:')), isEmpty);
    var calls = 0;
    for (final a in const <String>['friends', 'irc', 'status:Away', 'status:Do Not Disturb']) {
      handleTrayAction(a, settings: plat.Settings(), saveSoon: () {}, showNotice: () async => null, openGames: () => calls++, openSettings: () => calls++, onExit: () => calls++, onTrayClick: () => calls++);
    }
    expect(calls, 0);
  });

  test('window titles: fixed names translated, server names kept', () {
    Lang.use('German', const {'Settings': 'Einstellungen', 'Games': 'Spiele'});
    expect(NativeWindow.openArgs(1, 'settings', const Size(10, 10), title: 'Settings')['title'], 'Einstellungen');
    expect(NativeWindow.openArgs(1, 'info:1', const Size(10, 10), title: 'Games', translate: false)['title'], 'Games');
  });

  test('13 S43d a tray click shows Servers and every remembered window, whatever the start window', () {
    List<String> click(String start, String last) {
      final s = plat.Settings()
        ..set('app.startWindow', start)
        ..set('app.lastWindow', last);
      return trayClickOpens(s.get('app.lastWindow'));
    }

    expect(click('Games', 'Games'), ['servers', 'games'], reason: 'the Servers window comes back with Games');
    expect(click('Games', 'Servers,Games'), ['servers', 'games']);
    expect(click('Settings', ''), ['servers'], reason: 'the start window counts only at the start');
    expect(click('Servers', 'Servers'), ['servers']);
    expect(click('Main', 'Games,Servers'), ['servers', 'games']);
    var clicks = 0;
    handleTrayAction('trayClick', settings: plat.Settings(), saveSoon: () {}, showNotice: () async => null, openGames: () {}, openSettings: () {}, onExit: () {}, onTrayClick: () => clicks++);
    expect(clicks, 1);
  });

  test('13 S43e a second start of the running program opens what a tray click opens', () {
    const last = 'Servers,Games';
    expect(ipcOpens(const plat.IpcCommand(plat.IpcKind.show), last), ['servers', 'games']);
    expect(ipcOpens(const plat.IpcCommand(plat.IpcKind.front, why: 'unknown'), 'Games'), ['servers', 'games']);
    expect(ipcOpens(const plat.IpcCommand(plat.IpcKind.open, window: 'Settings'), last), ['servers', 'games', 'settings']);
    expect(ipcOpens(const plat.IpcCommand(plat.IpcKind.open, window: 'Games'), 'Servers'), ['servers', 'games'], reason: 'NAME once');
    expect(ipcOpens(const plat.IpcCommand(plat.IpcKind.open, window: 'Servers'), ''), ['servers']);
    expect(ipcOpens(const plat.IpcCommand(plat.IpcKind.quit), last), isEmpty);
  });
}
