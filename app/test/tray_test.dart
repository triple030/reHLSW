
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/clean_exit.dart';
import 'package:rehlsw/core/start_windows.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show handleTrayAction, ipcOpenAction;
import 'package:rehlsw/ui/servers/join_dialogs.dart' show showTrayNotice, trayNoticeText;
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  void tray(String action, plat.Settings s, {required Future<bool?> Function() notice, void Function()? save, void Function()? exit}) =>
      handleTrayAction(
        action,
        settings: s,
        saveSoon: save ?? () {},
        showNotice: notice,
        openGames: () {},
        openSettings: () {},
        onExit: exit ?? () {},
      );

  test('the close button hides into the tray and shows the notice until Close leaves the box ticked (13 S43a)', () async {
    final s = plat.Settings();
    var saves = 0, shown = 0;
    final answers = <bool?>[null, false, true];
    Future<bool?> notice() async {
      shown++;
      return answers.removeAt(0);
    }

    // closed by Esc or the title bar: nothing changes, the next close shows it again
    tray('closedToTray', s, notice: notice, save: () => saves++);
    await pumpEventQueue();
    expect([shown, s.hideTrayNotice, saves], [1, false, 0]);
    // Close with the box unticked: shown again next time
    tray('closedToTray', s, notice: notice, save: () => saves++);
    await pumpEventQueue();
    expect([shown, s.hideTrayNotice, saves], [2, false, 1]);
    // Close with the box ticked: never again
    tray('closedToTray', s, notice: notice, save: () => saves++);
    await pumpEventQueue();
    expect([shown, s.hideTrayNotice, saves], [3, true, 2]);
    tray('closedToTray', s, notice: notice, save: () => saves++);
    await pumpEventQueue();
    expect(shown, 3);
  });

  test('13 S45e (L-10): Servers brought back by Open reHLSW or Servers of the tray menu is a remembered window again', () {
    for (final id in const <String>['open', 'servers']) {
      final s = plat.Settings()
        ..set('app.startWindow', 'Last')
        ..set('app.lastWindow', 'Servers,Games')
        ..hideTrayNotice = true;
      final starts = StartWindows.current = StartWindows(s, () {});
      addTearDown(() => StartWindows.current = null);
      tray('closedToTray', s, notice: () async => null);
      expect(s.get('app.lastWindow'), 'Games', reason: 'closed by hand: dropped (S41)');
      tray(id, s, notice: () async => null);
      expect(s.get('app.lastWindow'), 'Games,Servers', reason: '$id: shown again, so a start with Last shows it');
      expect(starts.plan(tray: true).opens, contains('Servers'));
    }
  });

  test('a hide for a game start or a tray click shows no notice (13 S43a)', () async {
    final s = plat.Settings();
    var shown = 0;
    tray('hiddenToTray', s, notice: () async {
      shown++;
      return true;
    });
    await pumpEventQueue();
    expect(shown, 0);
  });

  test('handleTrayAction routes games, settings, and exit actions', () {
    final s = plat.Settings();
    var games = 0, settings = 0, exits = 0;

    for (final a in const ['games', 'settings', 'exit', 'open']) {
      handleTrayAction(
        a,
        settings: s,
        saveSoon: () {},
        showNotice: () async => null,
        openGames: () => games++,
        openSettings: () => settings++,
        onExit: () => exits++,
      );
    }
    expect(games, 1);
    expect(settings, 1);
    expect(exits, 1);
  });

  test('a second start with --open NAME opens that window as the tray entry does (16 X81, old app --open)', () {
    for (final line in const ['open Games', 'open games', 'open Settings']) {
      final c = plat.IpcCommand.parse(line);
      expect(c.kind, plat.IpcKind.open, reason: line);
      expect(ipcOpenAction(c.window), isNotEmpty, reason: line);
    }
    expect(ipcOpenAction(plat.IpcCommand.parse('open Games').window), 'games');
    expect(ipcOpenAction(plat.IpcCommand.parse('open Main').window), '');
    // S40b: the dropped windows only bring the program to the front
    for (final line in const ['open friends', 'open Rooms', 'open IRC']) {
      final c = plat.IpcCommand.parse(line);
      expect(c.kind, plat.IpcKind.front, reason: line);
      expect(ipcOpenAction(c.window), '', reason: line);
    }
  });

  for (final skin in const ['reHLSW', '2003', '2005', '2007']) {
    testWidgets('the tray notice of the old app: text, picture, box ticked, Close keeps the box: $skin (S43a)', (t) async {
      final settings = plat.Settings();
      final ui = UiSettings(settings);
      if (skin != 'reHLSW') {
        ui.setSkin(skin);
      }
      await pumpApp(t, model(settings: settings), ui: ui);
      final ctx = t.element(find.byType(ServersWindow));
      // Close as it opens: the box is ticked from the start
      var r = showTrayNotice(ctx);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('join-dialog:reHLSW')), findsOneWidget);
      expect(trayNoticeText, 'reHLSW keeps running in the notification area. Right-click its icon to open or quit it.');
      expect(find.byKey(const ValueKey<String>('tray-notice:picture')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('tray-notice:dont-show')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('join-button:Close')));
      await t.pump();
      expect(await r, isTrue);
      // untick, Close: false
      r = showTrayNotice(ctx);
      await t.pump();
      await t.tap(find.byKey(const ValueKey<String>('tray-notice:dont-show')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey<String>('join-button:Close')));
      await t.pump();
      expect(await r, isFalse);
      // Esc: no answer, nothing changes
      r = showTrayNotice(ctx);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(await r, isNull);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }

  test('every way out runs one clean end, once, in order (13 S43b)', () async {
    final steps = <String>[];
    final e = CleanExit(
      stopServices: () => steps.add('services'),
      saveNow: () => steps.add('save'),
      releaseLock: () => steps.add('lock'),
    );
    final a = e.run();
    // a second way out at the same time (tray Exit and IPC quit) waits for the same end, it never exits early
    final b = e.run().then((_) => steps.add('second done'));
    await Future.wait([a, b]);
    expect(steps, ['services', 'save', 'lock', 'second done']);
    expect(e.done, isTrue);
    await e.run();
    expect(steps, hasLength(4));
  });
}
