import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/pixel_parts.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

class _LinuxStub extends StubDesktopPlatform {
  const _LinuxStub();
  @override
  bool get isLinux => true;
}

class _FailingStore implements ProtectedStore {
  @override
  String? read(String name) => null;
  @override
  bool write(String name, String value) => false;
  @override
  void remove(String name) {}
}

void main() {
  test('Linux gameFolder preserves forward slashes and addDesktopShortcut writes .desktop entry', () {
    final prev = DesktopPlatform.current;
    DesktopPlatform.current = const _LinuxStub();
    addTearDown(() => DesktopPlatform.current = prev);

    final entry = LibraryEntry(id: 'linux-1')..exePath = '/home/alice/games/quake3/ioquake3';
    expect(gameFolder(entry), '/home/alice/games/quake3');

    final written = <String, List<int>>{};
    final sys = GameActionSys(
      isDir: (p) => p == '/home/alice/Desktop',
      exists: (p) => p == '/home/alice/games/quake3/ioquake3' || written.containsKey(p),
      write: (p, b) => written[p] = b,
      start: (_, _) async {},
      desktop: () => '/home/alice/Desktop',
    );
    const plan = StartPlan.program(
      LaunchSpec('/home/alice/games/quake3/ioquake3', <String>['+connect', '1.2.3.4:27960'], '/home/alice/games/quake3'),
    );
    final note = addDesktopShortcut(plan, 'Quake 3 Arena', sys);
    expect(note, 'Shortcut added: Quake 3 Arena.desktop');
    expect(written.keys.single, '/home/alice/Desktop/Quake 3 Arena.desktop');
    final body = utf8.decode(written.values.single);
    expect(body, contains('[Desktop Entry]'));
    expect(body, contains('Name=Quake 3 Arena'));
    expect(body, contains('Path=/home/alice/games/quake3'));
  });

  test('SettingsController.applyMasters reports error when ProtectedStore.write fails', () {
    final settings = plat.Settings();
    final ui = UiSettings(settings);
    final ctl = SettingsController(
      ui: ui,
      catalog: catalog,
      fs: plat.MemFs(),
      userDir: '/user',
      store: _FailingStore(),
    );
    addTearDown(ctl.dispose);
    final steamItem = ctl.filteredMasterGames.firstWhere((g) => g.isSteamAll);
    ctl.selectMasterGame(steamItem);
    ctl.applyMasters('0123456789ABCDEF0123456789ABCDEF');
    expect(ctl.noteError, isTrue);
    expect(ctl.note, contains('could not be saved'));
  });

  testWidgets('ScrollBar2003 does not throw when height is smaller than 52 px (track < 16)', (t) async {
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: classic2003Original,
          child: Center(
            child: SizedBox(
              width: 18,
              height: 44,
              child: ScrollBar2003(rows: 100, visible: 10, first: 0, onTo: (_) {}),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
  });
}
