// 06 S0f: Cvars >> of one Server info window leaves the other open windows as they are.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;

import 'keyboard_windows_test.dart' show host, uiOf;
import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  setUp(() => dialogWindows = false);

  for (final skin in const <(String, String)>[('reHLSW', 'reHLSW Dark'), ('2003', '2003 Original')]) {
    testWidgets('06 S0f ${skin.$1}: Cvars >> of one window does not open the Cvars part of another', (t) async {
      t.view.physicalSize = const Size(2000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final m = model(net: q3Net());
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = uiOf(skin.$1, skin.$2);
      final opened = <bool>[];
      Widget win(String id, int row, {void Function(bool)? onCvars}) => SizedBox(
        width: 960,
        height: 620,
        child: KeyedSubtree(key: ValueKey<String>(id), child: ServerInfoWindow(model: m, ui: ui, row: m.view[row], onClose: () {}, onCvars: onCvars)),
      );
      await t.pumpWidget(host(ui.colors, const Size(1960, 620), Row(children: <Widget>[win('a', 1, onCvars: opened.add), win('b', 2)])));
      await t.pump();
      Finder inWin(String id, String key) => find.descendant(of: find.byKey(ValueKey<String>(id)), matching: find.byKey(ValueKey<String>(key)));
      expect(inWin('a', 'table:info-cvars'), findsNothing);
      await t.tap(inWin('a', 'info:cvars'));
      await t.pump();
      expect(opened, <bool>[true]);
      expect(inWin('a', 'table:info-cvars'), findsOneWidget);
      expect(inWin('b', 'table:info-cvars'), findsNothing, reason: 'the other window was not widened');
      await t.tap(inWin('b', 'info:cvars'));
      await t.pump();
      expect(inWin('b', 'table:info-cvars'), findsOneWidget);
      await t.tap(inWin('a', 'info:cvars'));
      await t.pump();
      expect(inWin('a', 'table:info-cvars'), findsNothing);
      expect(inWin('b', 'table:info-cvars'), findsOneWidget, reason: 'closing in A leaves B open');
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('13 S65 06 S9: player names, cvar keys and cvar values of the server are shown as they are in any language', (t) async {
    addTearDown(() => Lang.use('English', const <String, String>{}));
    t.view.physicalSize = const Size(1000, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = uiOf('reHLSW', 'reHLSW Dark')..setInfoCvars(true);
    Lang.use('German', const <String, String>{'timelimit': 'UEBERSETZT', 'fraglimit': 'UEBERSETZT', '15': 'UEBERSETZT', '30': 'UEBERSETZT', 'Ben': 'UEBERSETZT', 'Hex': 'UEBERSETZT'});
    await t.pumpWidget(host(ui.colors, const Size(960, 620), ServerInfoWindow(model: m, ui: ui, row: m.view[1], onClose: () {})));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.text('timelimit'), findsOneWidget, reason: 'the cvars are on screen');
    expect(find.text('UEBERSETZT'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
