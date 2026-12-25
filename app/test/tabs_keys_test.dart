// 05 L2e, L2f, L17f: Quick refresh and Refresh all are off with nothing to refresh, F5 and F6 work in every look,
// the clipboard adds servers on every tab but History.
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey, SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/widgets/controls.dart' show SkinButton;
import 'package:rehlsw/ui/widgets/menus.dart' show MenuShots;
import 'package:rehlsw_core/rehlsw_core.dart' show ListEntry, ServerRecord;

import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

const String _alpha = '198.51.100.11', _pasted = '198.51.100.50';

FakeNet _net() => FakeNet(
  internet: <String, List<ServerRecord>>{
    q3: <ServerRecord>[rec('Alpha Arena', _alpha, 27960), rec('Bravo Base', '198.51.100.12', 27960)],
  },
  answers: <String, ServerRecord>{'$_alpha:27960': rec('Alpha Arena', _alpha, 27960)},
);

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _end(WidgetTester t) async {
  await settle(t);
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

/// Whether the button [label] of [skin] takes a click.
bool _on(WidgetTester t, String skin, String label) {
  final f = find.descendant(
    of: skinButton(skin, label),
    matching: find.byType(SkinButton),
    matchRoot: true,
  );
  expect(f, findsWidgets, reason: '$skin $label');
  return t.widget<SkinButton>(f.first).onTap != null;
}

/// reHLSW Retro: the Server list menu as text (`~` marks an entry that is off).
Future<String> _retroMenu(WidgetTester t) async {
  MenuShots.on = true;
  await t.tap(find.byKey(const ValueKey<String>('win-menu:Server list')));
  await _frames(t);
  final s = MenuShots.text;
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await _frames(t);
  MenuShots.on = false;
  return s;
}

/// Both refresh actions are [on] (buttons, and in reHLSW Retro the menu entries too).
Future<void> _expectRefresh(WidgetTester t, String skin, bool on, String why) async {
  expect(_on(t, skin, 'Quick refresh'), on, reason: '$skin $why: Quick refresh');
  expect(_on(t, skin, 'Refresh all'), on, reason: '$skin $why: Refresh all');
  if (isRetro(skin)) {
    final menu = await _retroMenu(t);
    expect(menu, contains(on ? '| Refresh all' : '~Refresh all'), reason: '$skin $why: menu');
    expect(menu, contains(on ? '| Quick refresh' : '~Quick refresh'), reason: '$skin $why: menu');
  }
}

/// A right click on the empty part of the list, under its rows.
Future<void> _emptyMenu(WidgetTester t) async {
  final r = t.getRect(find.byType(ServerList).first);
  final g = await t.startGesture(Offset(r.center.dx, r.bottom - 40), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await _frames(t);
}

String _clip = '';

void _clipboard(WidgetTester t) {
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.getData') {
      return <String, Object?>{'text': _clip};
    }
    return null;
  });
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

Set<String> _favorites(ServersModel m) {
  final fav = m.lists.names.firstWhere((n) => n.toLowerCase() == 'favorites', orElse: () => m.lists.current);
  return <String>{for (final e in m.lists.entries(fav)) e.host};
}

void main() {
  for (final skin in everySkin) {
    group(skin, () {
      testWidgets('05 L2f F5 is Refresh all and F6 Quick refresh, with or without a focused part', (t) async {
        final (m, ui, n) = await pumpSkin(t, skin, net: _net());
        await _frames(t);
        expect(m.view, isNotEmpty);
        expect(m.scanning, isFalse);
        // no part of the window has the focus yet
        var scans = n.scans, requeries = n.requeries;
        await t.sendKeyEvent(LogicalKeyboardKey.f5);
        await _frames(t);
        expect(n.scans, scans + 1, reason: '$skin: F5 lists again');
        await t.sendKeyEvent(LogicalKeyboardKey.f6);
        await _frames(t);
        expect(n.requeries, requeries + 1, reason: '$skin: F6 asks the listed servers');
        // the list has the focus
        await t.tapAt(t.getRect(find.byType(ServerList).first).center);
        await _frames(t);
        scans = n.scans;
        requeries = n.requeries;
        await t.sendKeyEvent(LogicalKeyboardKey.f5);
        await _frames(t);
        expect(n.scans, scans + 1, reason: '$skin: F5 from the list');
        await t.sendKeyEvent(LogicalKeyboardKey.f6);
        await _frames(t);
        expect(n.requeries, requeries + 1, reason: '$skin: F6 from the list');
        // a text field has the focus
        final fields = find.byType(EditableText);
        if (fields.evaluate().isEmpty) {
          await openFilters(t, skin, ui);
          await _frames(t);
        }
        expect(fields, findsWidgets, reason: '$skin has a field');
        await t.showKeyboard(fields.first);
        await _frames(t);
        expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>(), isNotNull);
        scans = n.scans;
        await t.sendKeyEvent(LogicalKeyboardKey.f5);
        await _frames(t);
        expect(n.scans, scans + 1, reason: '$skin: F5 from a field');
        // Favorites: both ask every entry
        m.lists.add(m.lists.current, <ListEntry>[ListEntry(game: q3, host: _alpha, port: 27960, title: 'Alpha')]);
        await chooseTab(t, skin, ServersTab.lists);
        await _frames(t);
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await _frames(t);
        n.probed.clear();
        await t.sendKeyEvent(LogicalKeyboardKey.f5);
        await _frames(t);
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await _frames(t);
        expect(n.probed, isNotEmpty, reason: '$skin: F5 asks the Favorites entries');
        await _end(t);
      });

      testWidgets('05 L2e Quick refresh and Refresh all are off with nothing to refresh, on again when there is', (t) async {
        final (m, _, n) = await pumpSkin(t, skin, net: _net(), game: false);
        await _frames(t);
        expect(m.tab, ServersTab.internet);
        expect(m.game, isEmpty);
        await _expectRefresh(t, skin, false, 'Internet without a game');
        final scans = n.scans;
        await t.sendKeyEvent(LogicalKeyboardKey.f5);
        await t.sendKeyEvent(LogicalKeyboardKey.f6);
        await _frames(t);
        expect(n.scans, scans);
        m.chooseGame(q3);
        await _frames(t);
        await settle(t);
        expect(m.view, isNotEmpty);
        await _expectRefresh(t, skin, true, 'Internet with a game');
        // Favorites: an empty list, then one entry
        await chooseTab(t, skin, ServersTab.lists);
        await _frames(t);
        expect(m.lists.entries(m.lists.current), isEmpty);
        await _expectRefresh(t, skin, false, 'empty Favorites');
        m.lists.add(m.lists.current, <ListEntry>[ListEntry(game: q3, host: _alpha, port: 27960, title: 'Alpha')]);
        m.touched();
        await _frames(t);
        await settle(t);
        await _expectRefresh(t, skin, true, 'Favorites with an entry');
        // History: none, then one
        await chooseTab(t, skin, ServersTab.history);
        await _frames(t);
        await _expectRefresh(t, skin, false, 'empty History');
        m.history.record(q3, _alpha, 27960, 0, 'Alpha');
        m.touched();
        await _frames(t);
        await settle(t);
        await _expectRefresh(t, skin, true, 'History with an entry');
        await _end(t);
      });

      testWidgets('05 L17f Ctrl+V and Add servers from clipboard add to Favorites on Internet and Lan, never on History', (t) async {
        _clipboard(t);
        final (m, _, _) = await pumpSkin(t, skin, net: _net());
        await _frames(t);
        expect(m.tab, ServersTab.internet);
        _clip = '$_pasted:27960';
        // the list has the focus
        await t.tapAt(t.getRect(find.byType(ServerList).first).center);
        await _frames(t);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyV);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await _frames(t);
        expect(_favorites(m), contains(_pasted), reason: '$skin: Ctrl+V on Internet adds to Favorites');
        expect(m.tab, ServersTab.internet, reason: 'the tab stays');
        expect(m.note, '1 server added, 0 already there');
        // the list menu of Lan has the entry on
        await chooseTab(t, skin, ServersTab.lan);
        await _frames(t);
        await settle(t);
        MenuShots.on = true;
        addTearDown(() => MenuShots.on = false);
        await _emptyMenu(t);
        expect(MenuShots.text, contains('Add servers from clipboard'));
        expect(MenuShots.text, isNot(contains('~Add servers from clipboard')), reason: '$skin: on under Lan');
        _clip = '198.51.100.51:27960';
        await t.tap(find.byKey(const ValueKey<String>('empty-menu:paste')));
        await _frames(t);
        expect(_favorites(m), contains('198.51.100.51'), reason: '$skin: the Lan list menu adds to Favorites');
        expect(m.tab, ServersTab.lan);
        // History: neither
        await chooseTab(t, skin, ServersTab.history);
        await _frames(t);
        m.history.record(q3, _alpha, 27960, 0, 'Alpha');
        m.touched();
        await _frames(t);
        final before = _favorites(m).length;
        _clip = '198.51.100.52:27960';
        await t.tapAt(t.getRect(find.byType(ServerList).first).center);
        await _frames(t);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyV);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await _frames(t);
        expect(_favorites(m).length, before, reason: '$skin: no paste on History');
        await _emptyMenu(t);
        expect(MenuShots.text, isNot(contains('Add servers from clipboard')), reason: '$skin: History has no such entry');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _end(t);
      });
    });
  }
}
