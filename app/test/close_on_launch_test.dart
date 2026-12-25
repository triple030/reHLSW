// "Close all windows when a game starts" (13 S41a): every window of the program goes, from every opener and look; the
// remembered windows stay; dialog windows stay; nothing without a tray icon.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/launch.dart';
import 'package:rehlsw/core/start_windows.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'journey_support_a.dart';
import 'library_test.dart' show library;
import 'skins_support.dart';
import 'support.dart';

/// The further windows open in the test: view id and kind.
const Map<int, String> _open = <int, String>{
  701: 'games',
  702: 'info:1',
  703: 'settings',
  704: 'dialog:0',
  705: 'options:quake3-1',
};

void main() {
  testWidgets('journeys A: the pictures of every look load first', warmLooks);

  for (final look in everySkin) {
    for (final tray in <bool>[true, false]) {
      testWidgets('13 S41a ($look, ${tray ? 'tray' : 'no tray'}): a game started by Launch closes every window but dialog windows; Games stays remembered', (t) async {
        final p = Profile();
        final (m, ui) = p.start();
        setLook(ui, look);
        ui.settings
          ..setBool('app.closeOnLaunch', true)
          ..set('app.lastWindow', 'Servers,Games');
        StartWindows.current = StartWindows(ui.settings, () {});
        addTearDown(() {
          StartWindows.current = null;
          StartWindows.quietHide = false;
          WindowViews.instance.viewsAre(const <int>[]);
        });
        final lib = library(entries: <LibraryEntry>[
          LibraryEntry(id: 'quake3-1')
            ..title = 'Quake 3 Arena'
            ..gameKey = 'quake3'
            ..exePath = r'C:\Games\Quake3\quake3.exe',
        ]);
        final main = recordRunner(t, answer: (call) => call.method == 'hideToTray' ? tray : null);
        final closed = <String>[];
        for (final e in _open.entries) {
          NativeWindow.view(e.key);
          WindowViews.instance.opened(e.key, e.value);
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel('rehlsw/window/${e.key}'), (call) async {
            if (call.method == 'close') {
              closed.add(e.value);
            }
            return null;
          });
        }
        addTearDown(() {
          for (final id in _open.keys) {
            t.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel('rehlsw/window/$id'), null);
          }
        });
        WindowViews.instance.viewsAre(_open.keys.toList());
        await pumpMain(t, m, ui, library: lib);

        // Launch of the Games window or a game menu: the one start of 07 J10b
        expect(await t.runAsync(() => launchEntry(lib, FakeLauncher(), lib.lib.entries.single)), isNull);
        await t.pump();
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();

        expect(main.where((c) => c.method == 'hideToTray'), hasLength(1), reason: 'the Servers window goes to the notification area');
        expect(closed..sort(), tray ? <String>['games', 'info:1', 'settings'] : <String>[], reason: tray ? 'dialog windows and Game Options stay' : 'without a tray icon nothing closes');
        // the Games window goes: closed for a game, not by hand (S41)
        StartWindows.current!.closedByHand('Games');
        expect(ui.settings.get('app.lastWindow'), tray ? 'Servers,Games' : 'Servers');
        expect(StartWindows.quietHide, tray, reason: 'a hide without a tray leaves no quiet hide behind');
        await closeApp(t);
      });
    }
  }
}
