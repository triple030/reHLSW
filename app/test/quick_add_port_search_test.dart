// 05 L18a: Quick add of 2003/2005/2007 clears its field only when the field still holds what was sent.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';

import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));
Finder get _editable => find.descendant(of: _key('filter:quickadd'), matching: find.byType(EditableText));

Future<(ServersModel, UiSettings, FakeNet)> _open(WidgetTester t, String skin) async {
  final net = FakeNet(answers: {'198.51.100.50:27960': rec('Q3', '198.51.100.50', 27960)})..probeHold = Completer<void>();
  final m = model(net: net);
  m.settings
    ..set('ui.skin', skin)
    ..set('ui.theme', '$skin Original');
  final ui = UiSettings(m.settings)..setFilters(true);
  await pumpApp(t, m, ui: ui, size: const Size(1300, 900));
  m.setTab(ServersTab.lists);
  await t.pump();
  await t.enterText(_editable, '198.51.100.50');
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pump();
  return (m, ui, net);
}

Future<void> _finish(WidgetTester t, FakeNet net) async {
  net.probeHold!.complete();
  for (var i = 0; i < 20; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
  }
}

void main() {
  for (final skin in <String>['2003', '2005']) {
    testWidgets('05 L18a $skin: text typed during the port search stays in Quick add', (t) async {
      final (m, _, net) = await _open(t, skin);
      await t.enterText(_editable, '198.51.100.60:27015');
      await t.pump();
      await _finish(t, net);
      expect(m.lists.entries(m.lists.current).length, 1, reason: 'the first address was added');
      expect(t.widget<EditableText>(_editable).controller.text, '198.51.100.60:27015');
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('05 L18a $skin: a skin switch during the port search leaves no use of the gone field', (t) async {
      final (m, ui, net) = await _open(t, skin);
      ui.setSkin('reHLSW');
      await t.pump();
      expect(_key('filter:quickadd'), findsNothing);
      await _finish(t, net);
      expect(m.lists.entries(m.lists.current).length, 1);
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 6));
    });
  }
}
