// 13 S40 to S45 (old app App.axaml.cs, AppShell.Remember): the Start window setting and Last.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/start_windows.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  tearDown(() {
    StartWindows.current = null;
    StartWindows.keep = false;
  });

  String steps(String start, String last, {bool tray = true}) {
    final s = plat.Settings()
      ..set('app.startWindow', start)
      ..set('app.lastWindow', last);
    final r = startSteps(StartWindows(s, () {}).plan(tray: tray));
    return '${r.open.join(',')}|${r.hideMain}';
  }

  test('a fixed start window opens alone, Servers stays in the notification area (S43); Servers and Main show Servers', () {
    expect(steps('Games', ''), 'games|true');
    expect(steps('Settings', ''), 'settings|true');
    expect(steps('Servers', ''), '|false');
    expect(steps('Main', ''), '|false');
    expect(steps('nonsense', ''), '|false');
    // no tray: Servers shows too (S43)
    expect(steps('Games', '', tray: false), 'games|false');
    // S40b: Friends and Rooms are no start windows; a saved one shows Servers
    expect(steps('Rooms', ''), '|false');
    expect(steps('Friends', ''), '|false');
  });

  test('a start into the tray tells the runner before the first frame; a start with Servers does not (S45b)', () async {
    Future<int> hidden(String start, {bool tray = true}) async {
      final s = plat.Settings()..set('app.startWindow', start);
      var calls = 0;
      await prepareStart(StartWindows(s, () {}).plan(tray: tray), () async => calls++);
      return calls;
    }

    expect(await hidden('Games'), 1);
    expect(await hidden('Settings'), 1);
    expect(await hidden('Servers'), 0);
    expect(await hidden('Games', tray: false), 0);
  });

  test('13 S45f a start into the tray the runner cannot do leaves Servers shown and remembered, no quiet hide behind', () async {
    final s = plat.Settings();
    StartWindows.current = StartWindows(s, () {});
    await hideForStart(() async => false, StartWindows.current!);
    expect(StartWindows.quietHide, isFalse);
    expect(s.get('app.lastWindow'), 'Servers');
    // the hide worked: the quiet hide waits for the runner's note, Servers is not remembered by this
    final t = plat.Settings();
    StartWindows.current = StartWindows(t, () {});
    await hideForStart(() async => true, StartWindows.current!);
    expect(StartWindows.quietHide, isTrue);
    expect(t.get('app.lastWindow'), '');
    StartWindows.quietHide = false;
  });

  test('Last reopens the remembered windows in order; none: Servers (S41, S42)', () {
    expect(steps('Last', 'Games'), 'games|true');
    expect(steps('Last', 'Games,Friends,Rooms'), 'games|true', reason: 'S40b: Friends and Rooms are not kept');
    expect(steps('Last', 'Servers,Games'), 'games|false');
    expect(steps('Last', ''), '|false');
  });

  testWidgets('a window opened is remembered, closed by hand dropped, the program end keeps it (S41)', (t) async {
    final s = plat.Settings();
    var saves = 0;
    StartWindows.current = StartWindows(s, () => saves++);
    await t.pumpWidget(const Column(children: [RememberWindow('Games', key: ValueKey('g'), child: SizedBox())]));
    await t.pumpWidget(const Column(children: [RememberWindow('Games', key: ValueKey('g'), child: SizedBox()), RememberWindow('Servers', key: ValueKey('s'), child: SizedBox())]));
    expect(s.get('app.lastWindow'), 'Games,Servers');
    await t.pumpWidget(const Column(children: [RememberWindow('Servers', key: ValueKey('s'), child: SizedBox())]));
    expect(s.get('app.lastWindow'), 'Servers');
    StartWindows.keep = true;
    await t.pumpWidget(const SizedBox());
    expect(s.get('app.lastWindow'), 'Servers');
    expect(saves, greaterThan(0));
  });
}
