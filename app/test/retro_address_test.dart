// 13 S100i: the IP/Port box of reHLSW Retro is a full text field; an address entered goes to Favorites and shows there.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';

import 'skins_support.dart';

void main() {
  for (final skin in const <String>['Windows 2000', 'Retro Dark']) {
    testWidgets('13 S100i $skin: IP/Port takes clicks, a mouse selection and the text shortcuts', (t) async {
      final (m, _, _) = await pumpSkin(t, skin);
      final box = find.byKey(const ValueKey<String>('win-address'));
      final edit = find.descendant(of: box, matching: find.byType(EditableText));
      await t.tap(box);
      await t.pump();
      final st = t.state<EditableTextState>(edit);
      expect(st.widget.focusNode.hasFocus, isTrue);
      await t.enterText(edit, '10.1.2.3:27960');
      await t.pump();
      // model news while typing never touch the text
      m.notifyListeners();
      await t.pump();
      expect(st.widget.controller.text, '10.1.2.3:27960');
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyA);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(st.widget.controller.selection, const TextSelection(baseOffset: 0, extentOffset: 14));
      expect(st.widget.focusNode.hasFocus, isTrue);
      // a drag with the mouse marks text
      st.widget.controller.selection = const TextSelection.collapsed(offset: 0);
      final r = t.getRect(box);
      final g = await t.startGesture(Offset(r.left + 6, r.center.dy), kind: PointerDeviceKind.mouse);
      await t.pump();
      await g.moveBy(const Offset(20, 0));
      await g.moveBy(const Offset(20, 0));
      await t.pump();
      await g.up();
      await t.pump();
      expect(st.widget.controller.selection.isCollapsed, isFalse);
      await settle(t);
    });

    testWidgets('13 S100i $skin: an address entered on Internet goes to Favorites, chosen and shown', (t) async {
      final (m, _, _) = await pumpSkin(t, skin);
      expect(m.tab, ServersTab.internet);
      final box = find.byKey(const ValueKey<String>('win-address'));
      final edit = find.descendant(of: box, matching: find.byType(EditableText));
      await t.tap(box);
      await t.pump();
      await t.enterText(edit, '10.9.8.7:27960');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));
      expect(m.tab, ServersTab.lists);
      expect(m.lists.current, 'Favorites');
      final sel = m.selected;
      expect(sel, isNotNull);
      expect('${sel!.rec.host}:${sel.rec.port}', '10.9.8.7:27960');
      await settle(t);
    });
  }

  testWidgets('13 S100i: invalid IP/Port keeps current tab; blur restores selected address; spin drag-out does not step', (t) async {
    final (m, _, _) = await pumpSkin(t, 'Windows 2000');
    expect(m.tab, ServersTab.internet);
    expect(m.view.length, greaterThanOrEqualTo(2));
    m.select(m.view.first);
    await t.pump();
    final firstKey = m.selected!.key;
    final expectedAddr = '${m.selected!.rec.host}:${m.selected!.rec.port} ${m.selected!.rec.name}';

    // Invalid input must not kick the user out of Internet
    final box = find.byKey(const ValueKey<String>('win-address'));
    final edit = find.descendant(of: box, matching: find.byType(EditableText));
    await t.tap(box);
    await t.pump();
    await t.enterText(edit, 'not an address!!!');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(m.tab, ServersTab.internet);
    expect(t.state<EditableTextState>(edit).widget.controller.text, expectedAddr);

    // Typing and blurring without Enter restores selected server address
    await t.tap(box);
    await t.pump();
    await t.enterText(edit, 'partial-typing');
    await t.pump();
    t.state<EditableTextState>(edit).widget.focusNode.unfocus();
    await t.pump();
    expect(t.state<EditableTextState>(edit).widget.controller.text, expectedAddr);

    // Dragging out of win-spin must not step the selected row
    final spin = find.byKey(const ValueKey<String>('win-spin'));
    final sr = t.getRect(spin);
    final g = await t.startGesture(Offset(sr.center.dx, sr.bottom - 2), kind: PointerDeviceKind.mouse);
    await t.pump();
    await g.moveTo(Offset(sr.right + 40, sr.bottom + 40));
    await g.up();
    await t.pump();
    expect(m.selected!.key, firstKey);
    await settle(t);
  });
}
