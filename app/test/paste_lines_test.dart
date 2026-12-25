// 05 L17 (one or many): a list pasted into an address field keeps its line breaks as gaps. A one line field drops
// them, so "a:1\nb:2" would read "a:1b:2" (one bad address) in the Lists paste field, Add a server and Quick add.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';

import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('Ctrl+V of two lines into the Lists paste field adds two servers', (t) async {
    final m = model();
    m.setTab(ServersTab.lists);
    await pumpApp(t, m, size: const Size(1300, 900));
    await t.pump();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        // a list with LF line ends (Linux, many web pages); CRLF kept its CR and worked by chance
        return <String, Object?>{'text': '198.51.100.1:27960\n198.51.100.2:27960\n'};
      }
      if (call.method == 'Clipboard.hasStrings') {
        return <String, Object?>{'value': true};
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await t.tap(find.descendant(of: key('paste-field'), matching: find.byType(EditableText)));
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    final text = t.widget<EditableText>(find.descendant(of: key('paste-field'), matching: find.byType(EditableText))).controller.text;
    expect(text, isNot(contains('279601')), reason: 'the lines must not run together: $text');
    await t.tap(key('paste-add'));
    await t.pump();
    expect([for (final e in m.lists.entries(m.lists.current)) e.host], ['198.51.100.1', '198.51.100.2']);
  });
}
