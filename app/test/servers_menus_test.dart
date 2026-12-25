// 13 S95, design rules (menus): in every skin each enabled menu entry of the Servers window does something; the menus
// stay inside the window; the keyboard reaches every entry, submenus too.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/retro_servers.dart' show RetroServersView;
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/window_views.dart';

import 'skins_support.dart';
import 'support.dart';

Finder get menuLayer => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MenuLayer');

/// The rows of the open menu panels that take a click, in their order.
List<Element> menuRows() => find.descendant(of: menuLayer, matching: find.byType(Interactive)).evaluate().where((e) => (e.widget as Interactive).onTap != null).toList();

/// The entries of the open menus as MenuShots writes them.
List<String> shownMenus() => <String>[
  for (final l in MenuShots.text.split('\n'))
    if (l.isNotEmpty) l.split('\t').last,
];

Future<void> secondaryClick(WidgetTester t, Offset at) async {
  final g = await t.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await t.pump();
  await t.pump();
}

/// What a click may change: widgets on screen, the model, the bars, the network, starts, notices.
String signature(WidgetTester t, ServersModel m, UiSettings ui, FakeNet net, FakeLauncher l) => <Object?>[
  find.byWidgetPredicate((_) => true).evaluate().length,
  m.tab,
  m.view.length,
  m.selection.length,
  m.note,
  m.ignored.length,
  for (final n in m.lists.names) m.lists.entries(n).length,
  ui.filters,
  ui.rcon,
  ui.info,
  net.scans,
  net.requeries,
  net.lives.length,
  net.probed.length,
  l.started.length,
  l.opened.length,
].join('|');

void main() {
  for (final skin in everySkin) {
    group(skin, () {
      testWidgets('row menu: every enabled entry acts', (t) async {
        final l = FakeLauncher();
        var (m, ui, net) = await pumpSkin(t, skin, launcher: l);
        Future<void> open() async {
          await secondaryClick(t, t.getCenter(find.byKey(ValueKey<String>('row:${m.view.first.key}'))));
        }

        MenuShots.on = true;
        await open();
        final labels = shownMenus().single.split(' | ').where((e) => e != '-' && !e.startsWith('~')).toList();
        final n = menuRows().length;
        expect(n, labels.length, reason: '$labels');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        final dead = <String>[];
        for (var i = 0; i < n; i++) {
          await t.pumpWidget(const SizedBox());
          (m, ui, net) = await pumpSkin(t, skin, launcher: l);
          await open();
          final before = signature(t, m, ui, net, l);
          final row = menuRows()[i];
          final label = labels[i];
          await t.tapAt(t.getCenter(find.byWidget(row.widget)));
          await t.pump();
          await t.pump();
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await t.pump();
          final after = signature(t, m, ui, net, l);
          // a submenu entry opens its submenu (two panels)
          final sub = label.endsWith(' >') && shownMenus().length == 2;
          if (before == after && !sub) {
            dead.add(label);
          }
          await settle(t);
        }
        MenuShots.on = false;
        expect(dead, isEmpty, reason: skin);
      });

      testWidgets('menus open inside the window, also from its right and bottom edge', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        MenuShots.on = true;
        final row = find.byKey(ValueKey<String>('row:${m.view.last.key}'));
        final r = t.getRect(row.evaluate().isEmpty ? find.byKey(ValueKey<String>('row:${m.view.first.key}')) : row);
        await secondaryClick(t, Offset(r.right - 4, r.bottom - 2));
        for (final line in MenuShots.text.split('\n').where((l) => l.isNotEmpty)) {
          final f = line.split('\t');
          List<double> rect(String s) => s.split(',').map(double.parse).toList();
          final win = rect(f[3]), p = rect(f[4]);
          expect(p[0] >= win[0] && p[1] >= win[1] && p[0] + p[2] <= win[0] + win[2] && p[1] + p[3] <= win[1] + win[3], isTrue, reason: '$skin $line');
        }
        MenuShots.on = false;
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t);
      });

      testWidgets('keyboard: arrows reach a submenu entry, Right opens it, Enter picks in it, Left goes back', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        MenuShots.on = true;
        await secondaryClick(t, t.getCenter(find.byKey(ValueKey<String>('row:${m.view.first.key}'))));
        final entries = shownMenus().single.split(' | ');
        final add = entries.indexWhere((e) => e.startsWith('Add to list'));
        expect(add, greaterThan(0));
        // the first letter goes to it
        await t.sendKeyEvent(LogicalKeyboardKey.keyA, character: 'a');
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pump();
        await t.pump();
        expect(shownMenus(), hasLength(2), reason: 'Right opens Add to list');
        await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await t.pump();
        await t.pump();
        expect(shownMenus(), hasLength(1), reason: 'Left closes the submenu');
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pump();
        await t.pump();
        final before = m.lists.entries('Favorites').length;
        // the first entry of the submenu is Favorites
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pump();
        await t.pump();
        expect(m.lists.entries('Favorites').length, before + 1, reason: skin);
        expect(shownMenus(), isEmpty);
        MenuShots.on = false;
        await settle(t);
      });

      testWidgets('Ctrl+N and Ctrl+R act on the window, never while a filter field has the keyboard', (t) async {
        final (_, ui, _) = await pumpSkin(t, skin, size: const Size(1400, 1200), setUp: (ui) => ui.setFilters(true));
        // the keyboard goes to the list
        Future<void> toList() async {
          await t.tapAt(t.getTopLeft(find.byType(ServerList)) + const Offset(200, 60));
          await t.pump(const Duration(milliseconds: 400));
          await t.pump();
        }

        Future<void> ctrl(LogicalKeyboardKey k) async {
          await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await t.sendKeyEvent(k);
          await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await t.pump();
          await t.pump();
        }

        final adding = find.byKey(const ValueKey<String>('dialog-field'));
        await t.tap(find.byKey(const ValueKey<String>('filter:name')));
        await t.pump();
        final rcon = ui.rcon;
        await ctrl(LogicalKeyboardKey.keyR);
        expect(ui.rcon, rcon);
        await ctrl(LogicalKeyboardKey.keyN);
        expect(adding, findsNothing);
        await toList();
        await ctrl(LogicalKeyboardKey.keyR);
        expect(ui.rcon, !rcon);
        await toList();
        await ctrl(LogicalKeyboardKey.keyR);
        expect(ui.rcon, rcon);
        await toList();
        await ctrl(LogicalKeyboardKey.keyN);
        expect(adding, findsOneWidget);
        await settle(t);
      });

      // 13 S100b: the old Classic menu bar of the Windows skins
      if (isRetro(skin)) {
        const words = <String>['reHLSW', 'Server list', 'Server', 'Games', 'View'];
        testWidgets('13 S100t no ? menu: About and Settings stand in the reHLSW menu without News', (t) async {
          await pumpSkin(t, skin);
          expect(find.byKey(const ValueKey<String>('win-menu:?')), findsNothing);
          MenuShots.on = true;
          await t.tap(find.byKey(const ValueKey<String>('win-menu:reHLSW')));
          await t.pump();
          await t.pump();
          final entries = shownMenus().single.split(' | ');
          expect(entries.take(2), <String>['About reHLSW...', 'Settings...']);
          expect(entries, isNot(contains('News')));
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          MenuShots.on = false;
          await settle(t);
        });

        testWidgets('13 S100b menu bar: Right and Left go to the next and the previous word', (t) async {
          await pumpSkin(t, skin);
          MenuShots.on = true;
          await t.tap(find.byKey(const ValueKey<String>('win-menu:reHLSW')));
          await t.pump();
          await t.pump();
          final file = shownMenus().single;
          await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await t.pump();
          await t.pump();
          expect(shownMenus().single, contains('Multi Server Insert'), reason: 'Server list is open');
          await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await t.pump();
          await t.pump();
          expect(shownMenus().single, file);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          expect(shownMenus(), isEmpty);
          MenuShots.on = false;
          await settle(t);
        });

        testWidgets('13 S100b menu bar: every enabled entry acts', (t) async {
          final l = FakeLauncher();
          var (m, ui, net) = await pumpSkin(t, skin, launcher: l);
          final dead = <String>[];
          for (final word in words) {
            // a fresh window: the last entry may have left a dialog open
            await t.pumpWidget(const SizedBox());
            (m, ui, net) = await pumpSkin(t, skin, launcher: l);
            MenuShots.on = true;
            await t.tap(find.byKey(ValueKey<String>('win-menu:$word')));
            await t.pump();
            await t.pump();
            expect(shownMenus(), hasLength(1), reason: '$word: ${MenuShots.text}');
            final labels = shownMenus().single.split(' | ').where((e) => e != '-' && !e.startsWith('~')).toList();
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await t.pump();
            for (var i = 0; i < labels.length; i++) {
              await t.pumpWidget(const SizedBox());
              (m, ui, net) = await pumpSkin(t, skin, launcher: l);
              // the entries of the Server menu act on the chosen server
              m.select(m.view.first);
              await t.pump();
              await t.tap(find.byKey(ValueKey<String>('win-menu:$word')));
              await t.pump();
              await t.pump();
              final before = signature(t, m, ui, net, l);
              await t.tapAt(t.getCenter(find.byWidget(menuRows()[i].widget)));
              await t.pump();
              await t.pump();
              await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
              await t.pump();
              if (signature(t, m, ui, net, l) == before && !labels[i].startsWith('[x]')) {
                dead.add('$word > ${labels[i]}');
              }
              await settle(t);
            }
          }
          MenuShots.on = false;
          expect(dead, isEmpty, reason: skin);
        });
      }

      if (skin == '2005' || skin == '2007') {
        testWidgets('menu bar: Right and Left go to the next and the previous word', (t) async {
          await pumpSkin(t, skin);
          MenuShots.on = true;
          await t.tap(find.byKey(const ValueKey<String>('classic-menu:File')));
          await t.pump();
          await t.pump();
          final file = shownMenus().single;
          await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await t.pump();
          await t.pump();
          expect(shownMenus().single, contains('Change filters'), reason: 'View is open');
          await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await t.pump();
          await t.pump();
          expect(shownMenus().single, file);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          expect(shownMenus(), isEmpty);
          MenuShots.on = false;
          await settle(t);
        });

        testWidgets('menu bar: every enabled entry acts', (t) async {
          final l = FakeLauncher();
          var (m, ui, net) = await pumpSkin(t, skin, launcher: l);
          final dead = <String>[];
          for (final word in const <String>['File', 'View', 'Games', 'Help']) {
            MenuShots.on = true;
            await t.tap(find.byKey(ValueKey<String>('classic-menu:$word')));
            await t.pump();
            await t.pump();
            final labels = shownMenus().single.split(' | ').where((e) => e != '-' && !e.startsWith('~')).toList();
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await t.pump();
            for (var i = 0; i < labels.length; i++) {
              await t.pumpWidget(const SizedBox());
              (m, ui, net) = await pumpSkin(t, skin, launcher: l);
              await t.tap(find.byKey(ValueKey<String>('classic-menu:$word')));
              await t.pump();
              await t.pump();
              final before = signature(t, m, ui, net, l);
              await t.tapAt(t.getCenter(find.byWidget(menuRows()[i].widget)));
              await t.pump();
              await t.pump();
              await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
              await t.pump();
              // a checked entry already on (the open tab) may stay as it is
              if (signature(t, m, ui, net, l) == before && !labels[i].startsWith('[x]')) {
                dead.add('$word > ${labels[i]}');
              }
              await settle(t);
            }
          }
          MenuShots.on = false;
          expect(dead, isEmpty, reason: skin);
        });
      }
    });
  }

  testWidgets('one Server info per server inside the window; the hooks of the window go with it', (t) async {
    await pumpSkin(t, 'Retro Dark', setUp: (ui) => ui.setInfo(false));
    final m = t.widget<RetroServersView>(find.byType(RetroServersView)).model;
    m.select(m.view.first);
    await t.pump();
    final info = find.byKey(const ValueKey<String>('win-tool:properties'));
    // the second click comes before the panel is built
    await t.tap(info);
    await t.tap(info);
    await t.pump();
    final panel = find.byKey(const ValueKey<String>('info-overlay'));
    expect(panel, findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(panel, findsNothing);
    await t.tap(info);
    await t.pump();
    expect(panel, findsOneWidget, reason: 'closed, it opens again');
    expect(WindowViews.instance.openGames, isNotNull);
    await settle(t);
    await t.pumpWidget(const SizedBox());
    expect(WindowViews.instance.openGames, isNull);
    expect(WindowViews.instance.connect, isNull);
  });
}
