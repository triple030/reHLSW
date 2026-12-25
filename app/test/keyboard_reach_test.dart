import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/games/dialog_frame.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;

import 'support.dart';

// Keyboard alone: Tab reaches a button, Enter or Space presses it. (13 S56a) The shared
// Interactive takes the focus and presses on Enter or Space; the focused state draws as hover.
/// As the app runs: a WidgetsApp (Tab, Shift+Tab, Enter, Space, Escape) and the focused root of `TextSizeKeys`.
Widget keys(Widget child) =>
    WidgetsApp(color: const Color(0xFF000000), builder: (_, _) => Focus(autofocus: true, child: child));

void main() {
  testWidgets('Tab reaches a button and Enter presses it', (t) async {
    var pressed = 0;
    await t.pumpWidget(keys(RehlswHost(
      child: Row(children: <Widget>[SkinButton(label: 'One', onTap: () => pressed++), SkinButton(label: 'Two', onTap: () {})]),
    )));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(pressed, 1);
  });

  testWidgets('Tab reaches the buttons of a dialog, Escape closes it', (t) async {
    dialogWindows = false;
    addTearDown(() => dialogWindows = false);
    var ok = 0;
    Future<String?>? shown;
    await t.pumpWidget(keys(RehlswHost(
      child: Builder(
        builder: (context) => SkinButton(
          label: 'Open',
          onTap: () => shown = showWindowDialog<String>(context, name: 'k', width: 300, height: 160, title: 'Keys',
              body: (ctx, close) => Row(children: <Widget>[SkinButton(label: 'OK', onTap: () => ok++), SkinButton(label: 'Cancel', onTap: close)])),
        ),
      ),
    )));
    await t.tap(find.text('Open'));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('dialog:k')), findsOneWidget);
    final seen = <String>[];
    for (var i = 0; i < 4; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final f = FocusManager.instance.primaryFocus?.context;
      final b = f?.findAncestorWidgetOfExactType<SkinButton>();
      seen.add(b?.label ?? '-');
    }
    // ignore: avoid_print
    print('Tab order with the dialog open: $seen');
    expect(seen, contains('OK'));
    expect(seen, isNot(contains('Open')));
    while (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<SkinButton>()?.label != 'OK') {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
    }
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(ok, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('dialog:k')), findsNothing);
    expect(await shown, isNull);
  });
}
