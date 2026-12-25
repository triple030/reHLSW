// 13 S52f: a double click on a control that opens a dialog in its window leaves the dialog open. The second click, at
// the place of the first within the double click time, reaches neither the dim around the dialog (a click there closes
// it) nor a button of the dialog that came up under the pointer. The rule lives in the shared parts: ModalScrim marks
// the opening click, ClickEchoGuard (in every window frame) takes its echo.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/dialog_frame.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/dialog_window.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// A window's overlay under the guard, as WindowFrame builds it, with [child] in the middle.
Widget host(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: RehlswTheme(
    colors: RehlswColors.dark,
    child: ClickEchoGuard(
      child: Overlay(initialEntries: <OverlayEntry>[OverlayEntry(builder: (_) => Center(child: child))]),
    ),
  ),
);

void main() {
  testWidgets('13 S52f: the second click of a double click on an opener reaches neither the dim nor a button of the dialog', (t) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var ok = 0;
    // the opener stands where the dialog's box comes up (the middle of the window): its second click would press OK
    await t.pumpWidget(
      host(
        Builder(
          builder: (context) => SkinButton(
            key: const ValueKey<String>('opener'),
            label: 'Open',
            onTap: () => showSkinDialog(context, title: 'Question', body: (ctx, close) => const SizedBox(height: 40), buttons: <(String, bool, VoidCallback?)>[('OK', true, () => ok++)]),
          ),
        ),
      ),
    );
    final at = t.getCenter(key('opener'));
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 60));
    expect(key('dialog:Question'), findsOneWidget);
    await t.tapAt(at);
    await t.pump();
    expect(key('dialog:Question'), findsOneWidget, reason: 'the second click is the rest of the double click');
    expect(ok, 0);
    // a click somewhere else acts at once, also within the double click time: on the dialog's button
    await t.tap(key('dialog-button:OK'));
    await t.pump();
    expect(ok, 1);
    expect(key('dialog:Question'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('13 S52f: the dim closes at a click that is no echo: elsewhere at once, at the same place after the double click time', (t) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      host(
        Align(
          alignment: Alignment.topLeft,
          child: Builder(
            builder: (context) => SkinButton(
              key: const ValueKey<String>('opener'),
              label: 'Open',
              onTap: () => showSkinDialog(context, title: 'Note', body: (ctx, close) => const SizedBox(height: 40), buttons: const <(String, bool, VoidCallback?)>[('OK', true, null)]),
            ),
          ),
        ),
      ),
    );
    final at = t.getCenter(key('opener'));
    // the double click: the dialog stays
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 60));
    await t.tapAt(at);
    await t.pump();
    expect(key('dialog:Note'), findsOneWidget);
    // a third click there after the time (the guard reads a steady clock, not the test's): a plain click on the dim
    await t.runAsync(() => Future<void>.delayed(doubleClickTime + const Duration(milliseconds: 100)));
    await t.tapAt(at);
    await t.pump();
    expect(key('dialog:Note'), findsNothing, reason: 'after the double click time the place is the dim again');
    // opened again: a click on the dim elsewhere closes at once
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 60));
    expect(key('dialog:Note'), findsOneWidget);
    await t.tapAt(const Offset(700, 500));
    await t.pump();
    expect(key('dialog:Note'), findsNothing, reason: 'a click elsewhere is no echo');
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('13 S52f: a dialog opened by a key after a click (Enter on a chosen row) takes a click at that place at once', (t) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late BuildContext root;
    var clicks = 0;
    await t.pumpWidget(
      host(
        Align(
          alignment: Alignment.topLeft,
          child: Builder(
            builder: (context) {
              root = context;
              return SkinButton(key: const ValueKey<String>('row'), label: 'A row', onTap: () => clicks++);
            },
          ),
        ),
      ),
    );
    final at = t.getCenter(key('row'));
    await t.tapAt(at);
    await t.pump();
    expect(clicks, 1);
    // the key opens the dialog, not the click before it
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    showSkinDialog(root, title: 'By key', body: (ctx, close) => const SizedBox(height: 40), buttons: const <(String, bool, VoidCallback?)>[('OK', true, null)]);
    await t.pump();
    expect(key('dialog:By key'), findsOneWidget);
    await t.tapAt(at);
    await t.pump();
    expect(key('dialog:By key'), findsNothing, reason: 'a click on the dim, where the click before the key was');
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('13 S52f: a dialog opened by a button of another dialog keeps its buttons from the echo', (t) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final was = dialogWindows;
    dialogWindows = false;
    addTearDown(() => dialogWindows = was);
    final pressed = <String>[];
    // both dialogs have their button at the same place: the second click of a double click on the first would press
    // the second dialog's button
    Future<void> open(BuildContext context, String name, VoidCallback? then) => showWindowDialog<void>(
      context,
      name: name,
      width: 300,
      height: 200,
      title: name,
      body: (ctx, close) => Stack(
        children: <Widget>[
          Place(ctx).button(100, 200, 150, 'Go', key: ValueKey<String>('go:$name'), onTap: () {
            pressed.add(name);
            close();
            then?.call();
          }),
        ],
      ),
    );
    late BuildContext root;
    await t.pumpWidget(
      host(
        Builder(
          builder: (context) {
            root = context;
            return const SizedBox();
          },
        ),
      ),
    );
    unawaited(open(root, 'first', () => unawaited(open(root, 'second', null))));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final at = t.getCenter(key('go:first'));
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 60));
    expect(key('dialog:second'), findsOneWidget);
    await t.tapAt(at);
    await t.pump();
    expect(pressed, <String>['first'], reason: 'the echo of the click on the first dialog does not press the second');
    expect(key('dialog:second'), findsOneWidget);
    await t.runAsync(() => Future<void>.delayed(doubleClickTime + const Duration(milliseconds: 100)));
    await t.tapAt(at);
    await t.pump();
    expect(pressed, <String>['first', 'second']);
    await t.pump(const Duration(seconds: 1));
  });
}
