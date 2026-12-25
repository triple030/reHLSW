// 13 S56c: every text field opens the Windows
// edit menu in the look's menu: Cut, Copy, Paste, Delete, Select all; a password field cuts and copies nothing.
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/widgets/menus.dart';

import 'skins_support.dart';
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// A clipboard of the test: what the field writes and reads.
String clip = '';

void mockClipboard(WidgetTester t) {
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      clip = ((call.arguments as Map<Object?, Object?>)['text'] as String?) ?? '';
    } else if (call.method == 'Clipboard.getData') {
      return <String, Object?>{'text': clip};
    } else if (call.method == 'Clipboard.hasStrings') {
      return <String, Object?>{'value': clip.isNotEmpty};
    }
    return null;
  });
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

EditableText editOf(WidgetTester t, String field) => t.widget<EditableText>(find.descendant(of: key(field), matching: find.byType(EditableText)));

/// Right click on [field], then the menu entries by id: null when the entry is off.
Future<Map<String, VoidCallback?>> openMenu(WidgetTester t, String field) async {
  await t.tap(key(field), buttons: kSecondaryButton);
  await t.pumpAndSettle();
  // the open menu layer holds the entries
  final layer = t.widget(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MenuLayer').last);
  final entries = (layer as dynamic).entries as List<MenuEntry>;
  return <String, VoidCallback?>{
    for (final e in entries)
      if (e.key case ValueKey<String>(:final value) when value.startsWith('field-menu:')) value.substring(11): e.enabled ? e.onTap : null,
  };
}

Future<void> choose(WidgetTester t, String id) async {
  await t.tap(key('field-menu:$id'));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => clip = '');

  for (final skin in everySkin) {
    testWidgets('$skin: the rcon password field: Paste, Select all, Delete; no Cut or Copy of a password', (t) async {
      await pumpSkin(t, skin, size: const Size(1300, 1000), setUp: (ui) => ui..setRcon(true));
      mockClipboard(t);
      await t.pump();
      await t.enterText(key('rcon:password'), 'secret');
      await t.pump();
      expect(await openMenu(t, 'rcon:password'), containsPair('all', isNotNull), reason: 'the menu shows in the look');
      expect(find.byKey(const ValueKey<String>('field-menu:copy')), findsOneWidget);
      await choose(t, 'all');
      expect(editOf(t, 'rcon:password').controller.selection.textInside('secret'), 'secret');
      final menu = await openMenu(t, 'rcon:password');
      expect(menu['delete'], isNotNull);
      expect(menu['cut'], isNull, reason: 'a password is never copied');
      expect(menu['copy'], isNull);
      expect(menu['paste'], isNull, reason: 'the clipboard is empty');
      await choose(t, 'delete');
      expect(editOf(t, 'rcon:password').controller.text, '');
      clip = 'hunter2';
      expect((await openMenu(t, 'rcon:password'))['paste'], isNotNull);
      await choose(t, 'paste');
      expect(editOf(t, 'rcon:password').controller.text, 'hunter2');
      await settle(t);
    });
  }

  for (final skin in everySkin) {
    testWidgets('$skin: the address field of the Lists tab: Paste and Select all from its menu', (t) async {
      final (m, ui, _) = await pumpSkin(t, skin, size: const Size(1300, 1000));
      m.setTab(ServersTab.lists);
      await t.pump();
      if (isClassic(skin)) {
        await openFilters(t, skin, ui);
      }
      mockClipboard(t);
      final field = <String>['paste-field', 'filter:quickadd', 'win-address'].firstWhere((k) => key(k).evaluate().isNotEmpty, orElse: () => '');
      expect(field, isNotEmpty, reason: 'an address field on Lists');
      final ctl = editOf(t, field).controller..text = '';
      clip = '198.51.100.7:27960';
      await openMenu(t, field);
      await choose(t, 'paste');
      expect(ctl.text, '198.51.100.7:27960');
      await openMenu(t, field);
      await choose(t, 'all');
      expect(ctl.selection.textInside(ctl.text), '198.51.100.7:27960');
      await settle(t);
    });
  }

  testWidgets('reHLSW Lists paste field: Copy and Cut of marked text, Paste of a list keeps the lines apart (05 L17c)', (t) async {
    final m = model();
    m.setTab(ServersTab.lists);
    await pumpApp(t, m, size: const Size(1300, 900));
    await t.pump();
    mockClipboard(t);
    await t.enterText(key('paste-field'), '198.51.100.1:27960');
    await t.pump();
    final ctl = editOf(t, 'paste-field').controller;
    ctl.selection = const TextSelection(baseOffset: 0, extentOffset: 12);
    await t.pump();
    await openMenu(t, 'paste-field');
    await choose(t, 'copy');
    expect(clip, '198.51.100.1');
    await openMenu(t, 'paste-field');
    await choose(t, 'cut');
    expect(ctl.text, ':27960');
    expect(clip, '198.51.100.1');
    ctl.text = '';
    clip = '198.51.100.1:27960\n198.51.100.2:27960\n';
    await openMenu(t, 'paste-field');
    await choose(t, 'paste');
    expect(ctl.text, '198.51.100.1:27960 198.51.100.2:27960');
    await t.tap(key('paste-add'));
    await t.pump();
    expect([for (final e in m.lists.entries(m.lists.current)) e.host], ['198.51.100.1', '198.51.100.2']);
    await settle(t);
  });

  testWidgets('a disabled field opens no menu (12 R18b)', (t) async {
    await pumpSkin(t, 'reHLSW', size: const Size(1300, 1000), setUp: (ui) => ui..setRcon(true));
    mockClipboard(t);
    await t.tap(key('rcon:input'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('field-menu:paste')), findsNothing);
    await settle(t);
  });
}
