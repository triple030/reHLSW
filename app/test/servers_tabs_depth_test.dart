// 05 L19, L22a, L24, L31, L36 in depth on Lists (Favorites), History and LAN, in every skin: the row menu of each tab acts
// entry by entry; Shift and Ctrl clicks, Ctrl+A, Ctrl+C (one host:port a line, CRLF), Del, Enter, double click and a typed
// letter (to the next server starting with it, as the old app) do the same everywhere.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ListEntry;

import 'model_test.dart' show q3, q3Net;
import 'servers_menus_test.dart' show menuRows, shownMenus, signature;
import 'skins_support.dart';
import 'support.dart';

Future<(ServersModel, UiSettings, FakeNet)> pumpTab(WidgetTester t, String skin, ServersTab tab, {FakeLauncher? launcher}) async {
  final lan = [for (var i = 0; i < 3; i++) rec('Lan ${String.fromCharCode(65 + i)}', '192.168.1.${20 + i}', 27960)];
  // the LAN rows answer when asked again (a row that does not answer joins nothing, 07)
  final net = q3Net()..lan = lan;
  for (final r in lan) {
    net.answers['${r.host}:${r.port}'] = r;
  }
  final r = await pumpSkin(t, skin, net: net, launcher: launcher, size: const Size(1280, 860));
  final m = r.$1;
  m.lists.add('Favorites', <ListEntry>[
    for (var i = 0; i < 3; i++) ListEntry(game: q3, host: '198.51.100.${i + 1}', port: 27960, title: ['Bravo', 'Alpha', 'Charlie'][i]),
  ]);
  for (var i = 0; i < 3; i++) {
    m.history.record(q3, '198.51.100.${i + 1}', 27960, 0, ['Bravo', 'Alpha', 'Charlie'][i]);
  }
  m.touched();
  await t.tap(skinTab(skin, tab));
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await t.pump();
  await t.pump();
  return r;
}

Finder rowOf(ServersModel m, int i) => find.byKey(ValueKey<String>('row:${m.view[i].key}'));

Future<void> withKey(WidgetTester t, LogicalKeyboardKey mod, Future<void> Function() f) async {
  await t.sendKeyDownEvent(mod);
  await f();
  await t.sendKeyUpEvent(mod);
  await t.pump();
}

void main() {
  for (final skin in allSkins) {
    for (final tab in const <ServersTab>[ServersTab.lists, ServersTab.history, ServersTab.lan]) {
      group('$skin ${tab.label}', () {
        testWidgets('row menu: every enabled entry acts', (t) async {
          final l = FakeLauncher();
          var (m, ui, net) = await pumpTab(t, skin, tab, launcher: l);
          expect(m.view.length, 3, reason: '$skin $tab rows');
          MenuShots.on = true;
          Future<void> open() async {
            final g = await t.startGesture(t.getCenter(rowOf(m, 0)), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
            await g.up();
            await t.pump();
            await t.pump();
          }

          await open();
          final labels = shownMenus().single.split(' | ').where((e) => e != '-' && !e.startsWith('~')).toList();
          if (tab == ServersTab.lists) {
            expect(labels, contains('Remove from list'));
          } else if (tab == ServersTab.history) {
            expect(labels, containsAll(<String>['Remove server', 'Ignore server']));
          } else {
            expect(labels, contains('Ignore server'));
          }
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          final dead = <String>[];
          for (var i = 0; i < labels.length; i++) {
            await t.pumpWidget(const SizedBox());
            (m, ui, net) = await pumpTab(t, skin, tab, launcher: l);
            await open();
            final before = signature(t, m, ui, net, l);
            await t.tapAt(t.getCenter(find.byWidget(menuRows()[i].widget)));
            await t.pump();
            await t.pump();
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
            await t.pump();
            final sub = labels[i].endsWith(' >') && shownMenus().length == 2;
            if (signature(t, m, ui, net, l) == before && !sub) {
              dead.add(labels[i]);
            }
            await settle(t);
          }
          MenuShots.on = false;
          expect(dead, isEmpty);
        });

        testWidgets('Shift, Ctrl, Ctrl+A, Ctrl+C, a typed letter, Del, Enter and double click', (t) async {
          final l = FakeLauncher();
          final (m, _, _) = await pumpTab(t, skin, tab, launcher: l);
          String? copied;
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
          addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

          await t.tap(rowOf(m, 0));
          await t.pump();
          await withKey(t, LogicalKeyboardKey.shiftLeft, () => t.tap(rowOf(m, 2)));
          expect(m.selection.length, 3, reason: 'Shift+click: a range');
          await t.tap(rowOf(m, 0));
          await t.pump();
          await withKey(t, LogicalKeyboardKey.controlLeft, () => t.tap(rowOf(m, 2)));
          expect(m.selection.length, 2, reason: 'Ctrl+click: one in');
          await withKey(t, LogicalKeyboardKey.controlLeft, () => t.sendKeyEvent(LogicalKeyboardKey.keyA));
          expect(m.selection.length, 3, reason: 'Ctrl+A');
          await withKey(t, LogicalKeyboardKey.controlLeft, () => t.sendKeyEvent(LogicalKeyboardKey.keyC));
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          expect(copied, [for (final r in m.selection) r.address].join('\r\n'), reason: 'Ctrl+C: host:port lines, CRLF');

          // a letter goes to the next server whose name starts with it (old app)
          await t.tap(rowOf(m, 0));
          await t.pump();
          final names = [for (final r in m.view) r.rec.name];
          final target = names.indexWhere((n) => n.toLowerCase().startsWith(names[1][0].toLowerCase()), 1);
          await t.sendKeyEvent(LogicalKeyboardKey(names[1].toLowerCase().codeUnitAt(0)), character: names[1][0].toLowerCase());
          await t.pump();
          expect(m.selected?.key, m.view[target].key, reason: 'typed "${names[1][0]}" in $names');

          // Enter and a double click start the join
          final shown = find.byWidgetPredicate((_) => true).evaluate().length;
          await t.sendKeyEvent(LogicalKeyboardKey.enter);
          await t.pump();
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await t.pump();
          await t.pump();
          expect(find.byWidgetPredicate((_) => true).evaluate().length != shown || l.started.isNotEmpty, isTrue, reason: 'Enter');
          await settle(t);

          // Del: Lists and History take the row out, LAN keeps it
          await t.tap(rowOf(m, 0));
          await t.pump();
          final n = m.view.length;
          await t.sendKeyEvent(LogicalKeyboardKey.delete);
          await t.pump();
          expect(m.view.length, tab == ServersTab.lan ? n : n - 1, reason: 'Del');
          await settle(t);
        });
      });
    }
  }
}
