// 07 J12a (QA L-08): a game started by Launch is followed like a joined one: the window shows its title while it
// runs and clears it at its end.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'library_test.dart' show library;
import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

AppLibrary one() => library(entries: <LibraryEntry>[
  LibraryEntry(id: '00000000-0000-4000-8000-0000000002a1')
    ..title = 'Quake 3 Arena'
    ..exePath = r'C:\Games\Q3a\quake3.exe'
    ..gameKey = 'quake3'
    ..buildVersion = '1.32c',
]);

void main() {
  setUpAll(loadFonts);

  testWidgets('07 J12a (L-08): Launch from the game menu shows the game as playing until its program ends', (t) async {
    final l = FakeLauncher();
    final sys = FakeSystem();
    final m = model();
    useSkin(m, 'reHLSW');
    m.chooseGame(q3);
    await pumpApp(t, m, ui: UiSettings(m.settings), launcher: l, system: sys, library: one(), size: const Size(1200, 800));
    m.togglePin(q3);
    await t.pump();
    expect(m.playing, '');
    final g = await t.startGesture(t.getCenter(find.byKey(const ValueKey<String>('game:$q3'))), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await g.up();
    await t.pump();
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('game-menu:Launch')));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    expect(l.started, hasLength(1));
    expect(m.playing, 'Quake 3 Arena', reason: 'a launched game is followed like a joined one');
    // it runs: the status stays
    await t.pump(const Duration(seconds: 30));
    expect(m.playing, 'Quake 3 Arena');
    // its job ends and no program of its name runs: the status goes at the next look (2 s)
    sys.job.active = 0;
    await t.pump(const Duration(seconds: 3));
    expect(m.playing, '');
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  test('07 J12a: a start by Steam is watched by the program name; a later game keeps its own status at the end of an older one', () async {
    final clock = FakeClock();
    final sys = FakeSystem()..withJob = false;
    final m = model();
    final jc = JoinController(model: m, ui: ScriptUi(), launcher: FakeLauncher(), store: MemStore(), system: sys, clock: clock);
    await clock.run(() async {
      jc.followLaunch('Counter-Strike: Source', r'D:\Steam\steamapps\common\Counter-Strike Source\hl2.exe', bySteam: true);
      expect(m.playing, 'Counter-Strike: Source');
      // Steam needs a while: not seen yet, still followed
      await clock.delay(20000);
      expect(m.playing, 'Counter-Strike: Source');
      sys.names = <String>{'hl2'};
      await clock.delay(20000);
      expect(m.playing, 'Counter-Strike: Source');
      // seen and gone: ended
      sys.names = <String>{};
      await clock.delay(6000);
      expect(m.playing, '');
      // never seen: given up after 3 minutes
      jc.followLaunch('Counter-Strike: Source', r'D:\Steam\hl2.exe', bySteam: true);
      await clock.delay(170000);
      expect(m.playing, 'Counter-Strike: Source');
      await clock.delay(15000);
      expect(m.playing, '');
      // no program known: nothing to watch, nothing shown
      jc.followLaunch('Some Steam Game', '', bySteam: true);
      expect(m.playing, '');
      // an older game that ends leaves the status of the one started after it
      sys.names = <String>{'quake3', 'ut'};
      jc.followLaunch('Quake 3 Arena', r'C:\Games\Q3\quake3.exe', bySteam: false);
      jc.followLaunch('Unreal Tournament', r'C:\Games\UT\System\ut.exe', bySteam: false);
      expect(m.playing, 'Unreal Tournament');
      sys.names = <String>{'ut'};
      await clock.delay(12000);
      expect(m.playing, 'Unreal Tournament');
      sys.names = <String>{};
      await clock.delay(12000);
      expect(m.playing, '');
    });
    jc.dispose();
    m.dispose();
  });
}
