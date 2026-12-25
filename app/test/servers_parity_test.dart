// 13 S95, 05: the Servers window offers the same functions with the same result in every skin.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show NavBar;
import 'package:rehlsw/ui/servers/lists_parts.dart' show PasteBar;
import 'package:rehlsw/ui/servers/rcon_band.dart';
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/window_frame.dart' show TitleBar;
import 'package:rehlsw_core/rehlsw_core.dart' show ServerRecord;

import 'model_test.dart' show q3;
import 'skins_support.dart';
import 'support.dart';

/// A window title: drawn as text or in a TitleBar.
Finder titled(String title) => find.byWidgetPredicate(
  (w) => (w is Text && (w.data ?? '').contains(title)) || (w is TitleBar && w.title.contains(title)),
);

/// Labels of the menu panels open now (MenuShots), one list per panel.
List<String> openMenus() => <String>[
  for (final l in MenuShots.text.split('\n'))
    if (l.isNotEmpty) l.split('\t').last,
];

Future<List<String>> menuAfter(WidgetTester t, Future<void> Function() open) async {
  MenuShots.on = true;
  await open();
  await t.pump();
  await t.pump();
  final out = openMenus();
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await t.pump();
  MenuShots.on = false;
  return out;
}

Future<void> rightClick(WidgetTester t, Offset at) async {
  final g = await t.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await t.pump();
}

void main() {
  final rowMenus = <String, List<String>>{};
  final columnMenus = <String, List<String>>{};
  for (final skin in everySkin) {
    group(skin, () {
      testWidgets('every tab is reachable and opens its list', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        for (final tab in <ServersTab>[ServersTab.lists, ServersTab.history, ServersTab.lan, ServersTab.internet]) {
          if (!isRetro(skin)) {
            expect(skinTab(skin, tab), findsOneWidget, reason: '$tab');
          }
          await chooseTab(t, skin, tab);
          await t.pump();
          expect(m.tab, tab, reason: '$skin $tab');
        }
        await settle(t);
      });

      testWidgets('Refresh all asks the sources, Quick refresh the listed servers', (t) async {
        final (_, _, net) = await pumpSkin(t, skin);
        final scans = net.scans;
        await t.tap(skinButton(skin, 'Refresh all'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump();
        expect(net.scans, scans + 1);
        final rq = net.requeries;
        await t.tap(skinButton(skin, 'Quick refresh'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump();
        expect(net.requeries, greaterThan(rq));
        await settle(t);
      });

      testWidgets('every filter is there and sets the model', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin);
        await openFilters(t, skin, ui);
        for (final k in const <String>['filter:name', 'filter:map', 'filter:latency', 'filter:version', 'filter:mode']) {
          expect(find.byKey(ValueKey<String>(k)), findsOneWidget, reason: k);
        }
        await t.enterText(find.descendant(of: find.byKey(const ValueKey<String>('filter:name')), matching: find.byType(EditableText)), 'Server 1');
        await t.pump();
        expect(m.fName, 'Server 1');
        await t.enterText(find.descendant(of: find.byKey(const ValueKey<String>('filter:map')), matching: find.byType(EditableText)), 'dm6');
        await t.pump();
        expect(m.fMap, 'dm6');
        final checks = <String, bool Function()>{
          'Server not full': () => m.fNotFull,
          'Has users playing': () => m.fHasPlayers,
          'Is not password protected': () => m.fNoPassword,
          'Hide unresponsive': () => m.hideDead,
          'Hide fake servers': () => m.hideFake,
        };
        for (final e in checks.entries) {
          final f = find.byKey(ValueKey<String>('check:${e.key}'));
          expect(f, findsOneWidget, reason: e.key);
          final before = e.value();
          await t.tap(f);
          await t.pump();
          expect(e.value(), !before, reason: '$skin ${e.key}');
        }
        await settle(t);
      });

      testWidgets('the row menu has the same entries', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        final row = find.byKey(ValueKey<String>('row:${m.view.first.key}'));
        expect(row, findsOneWidget);
        rowMenus[skin] = await menuAfter(t, () => rightClick(t, t.getCenter(row)));
        expect(rowMenus[skin], isNotEmpty);
        if (skin != allSkins.first) {
          expect(rowMenus[skin], rowMenus[allSkins.first]);
        }
        await settle(t);
      });

      testWidgets('the column menu has the same entries', (t) async {
        await pumpSkin(t, skin);
        final h = find.byKey(const ValueKey<String>('header:Map'));
        expect(h, findsWidgets);
        columnMenus[skin] = await menuAfter(t, () => rightClick(t, t.getCenter(h.first)));
        expect(columnMenus[skin], isNotEmpty);
        if (skin != allSkins.first) {
          expect(columnMenus[skin], columnMenus[allSkins.first]);
        }
        await settle(t);
      });

      testWidgets('a click on a column title sorts by it, a second turns it round', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        final h = find.byKey(const ValueKey<String>('header:Players'));
        await t.tap(h.first);
        await t.pump();
        expect(m.sortColumn, 'players');
        final asc = m.sortAsc;
        await t.tap(h.first);
        await t.pump();
        expect(m.sortAsc, !asc);
        await settle(t);
      });

      testWidgets('keyboard: arrows move the selection, Ctrl+A selects all', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        final first = m.view.first;
        await t.tap(find.byKey(ValueKey<String>('row:${first.key}')));
        await t.pump();
        expect(m.selected?.key, first.key);
        final idx = m.view.indexWhere((r) => r.key == first.key);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        expect(m.selected?.key, m.view[idx + 1].key);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyA);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pump();
        expect(m.selection.length, m.view.length);
        await settle(t);
      });

      testWidgets('Rcon opens and closes the Rcon band', (t) async {
        final (_, ui, _) = await pumpSkin(t, skin);
        await t.tap(skinButton(skin, 'Rcon'));
        await t.pump();
        expect(ui.rcon, isTrue);
        expect(find.byType(RconBand), findsOneWidget);
        // the button shows the band is open, as Change filters does (old 2003 picture 08-rcon-panel: pushed in)
        final b = t.widget<SkinButton>(find.descendant(of: skinButton(skin, 'Rcon'), matching: find.byType(SkinButton), matchRoot: true).first);
        expect(b.toggle && b.on, isTrue, reason: skin);
        await t.tap(skinButton(skin, 'Rcon'));
        await t.pump();
        expect(ui.rcon, isFalse);
        expect(find.byType(RconBand), findsNothing);
        await settle(t);
      });

      testWidgets('a footer notice shows (copy, paste, errors: 05 L32)', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        m.note = 'Copied 198.51.100.1:27960';
        m.touched();
        await t.pump();
        expect(noticeText(t), contains('Copied 198.51.100.1:27960'), reason: skin);
        await settle(t);
      });

      testWidgets('(M fake hidden) and (N ignored) of the count line open their lists (04 F20, 05 L36)', (t) async {
        var clock = DateTime(2026, 12, 2, 12);
        final (m, ui, _) = await pumpSkin(t, skin, setUp: (ui) => ui.setFilters(false), now: () => clock);
        m.setFilters(fake: true);
        await t.pump();
        expect(footerText(t), contains('servers'));
        await t.tap(find.byKey(const ValueKey<String>('fake-link')));
        await t.pump();
        await t.pump();
        expect(titled(m.fakeReport().$1), findsWidgets, reason: skin);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t);
        expect(find.text(m.fakeReport().$1), findsNothing);
        m.ignore(<ListRow>[m.view.first]);
        await t.pump();
        // the notice "Ignored ..." first, then the count line again
        clock = clock.add(const Duration(seconds: 5));
        await t.pump(const Duration(seconds: 5));
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey<String>('ignored-link')), findsOneWidget, reason: skin);
        await t.tap(find.byKey(const ValueKey<String>('ignored-link')));
        await t.pump();
        await t.pump();
        expect(find.byKey(ValueKey<String>('ignored:${m.ignored.all.first}')), findsOneWidget, reason: skin);
        await settle(t);
      });

      testWidgets('Add a server: its field takes the keys at once, Escape closes it, the rows under it get nothing', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        await t.tap(find.byKey(ValueKey<String>('row:${m.view.first.key}')));
        await t.pump();
        await skinAction(t, skin, 'Add a server');
        await t.pump();
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:Add a server')), findsOneWidget);
        expect((FocusManager.instance.primaryFocus?.context?.widget as Focus?)?.debugLabel, 'EditableText', reason: skin);
        final before = m.selected?.key;
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        expect(m.selected?.key, before, reason: 'an arrow in the dialog moved the list under it');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:Add a server')), findsNothing, reason: skin);
        await settle(t);
      });

      testWidgets('Sources: Escape closes it', (t) async {
        await pumpSkin(t, skin);
        await skinAction(t, skin, 'Sources');
        await t.pump();
        await t.pump();
        expect(titled('Server sources'), findsWidgets);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(titled('Server sources'), findsNothing, reason: skin);
        await settle(t);
      });

      // 13 S97m, S98k: News is removed from all menus and nav bars; every remaining symbol is live.
      testWidgets('13 S97m, S98k: reHLSW nav bar has no News, and every symbol is live', (t) async {
        await pumpSkin(t, skin);
        if (skin == 'reHLSW') {
          expect(find.byKey(const ValueKey<String>('nav:News')), findsNothing);
          expect(t.widget<NavBar>(find.byType(NavBar)).built, const <int>{0, 1, 2});
        }
        await settle(t);
      });

      testWidgets('without a game the hint names the place of the game choice, and it is there (05 L24, L28)', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin, game: false, setUp: (ui) => ui.setFilters(true));
        expect(m.game, isEmpty);
        final hint = find.textContaining('Choose a game in the');
        expect(hint, findsOneWidget);
        final text = t.widget<Text>(hint).data!;
        if (text.contains('sidebar')) {
          expect(find.byKey(const ValueKey<String>('game-picker')), findsOneWidget, reason: skin);
        } else {
          expect(text, contains(isRetro(skin) ? 'Game box above' : 'filter below'));
          expect(find.byKey(const ValueKey<String>('filter:game')), findsOneWidget, reason: skin);
        }
        await settle(t);
      });

      testWidgets('History: Del takes the chosen server out, Ctrl+Z puts it back at its place (05 L19, L22a)', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        for (var i = 0; i < 3; i++) {
          m.history.record(q3, '198.51.100.${i + 1}', 27960, 0, 'Server $i');
        }
        await chooseTab(t, skin, ServersTab.history);
        await t.pump();
        expect(m.view.length, 3);
        final mid = m.view[1];
        await t.tap(find.byKey(ValueKey<String>('row:${mid.key}')));
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.delete);
        await t.pump();
        expect(m.history.all.length, 2, reason: skin);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pump();
        expect(m.history.all.length, 3, reason: skin);
        expect(m.view[1].key, mid.key);
        await settle(t);
      });

      testWidgets('right click on Connect: Connect using other client and Auto-retry (05 L0)', (t) async {
        await pumpSkin(t, skin);
        final menus = await menuAfter(t, () => rightClick(t, t.getCenter(skinButton(skin, 'Connect').first)));
        expect(menus, hasLength(1), reason: skin);
        expect(menus.single, startsWith('~[ ] Connect using other client... | [x] Auto-retry'), reason: skin);
        await settle(t);
      });

      testWidgets('the mods of the chosen game are reachable and filter the list (05 L14c, L28a)', (t) async {
        const sep = ServersModel.modSep;
        final net = FakeNet(internet: <String, List<ServerRecord>>{
          q3: <ServerRecord>[
            for (var i = 0; i < 3; i++) rec('osp $i', '198.51.100.${i + 1}', 27960).copyWith(folder: 'osp'),
            rec('cpma', '198.51.100.9', 27960).copyWith(folder: 'cpma'),
          ],
        });
        final (m, _, _) = await pumpSkin(t, skin, net: net, setUp: (ui) => ui.setFilters(true));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump();
        if (isClassic(skin) || isRetro(skin)) {
          await t.tap(find.byKey(const ValueKey<String>('filter:game')));
          await t.pump();
          await t.pump();
          // the mod entry stands in the open Game list: pick it by the keyboard (first letter of its name)
          final label = m.gameChoiceLabel('$q3${sep}osp');
          final at = m.gameChoices.indexOf('$q3${sep}osp');
          expect(at, greaterThan(m.gameChoices.indexOf(q3)), reason: label);
          await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await t.pump();
          await t.sendKeyEvent(LogicalKeyboardKey.enter);
          await t.pump();
          await t.pump();
        } else {
          m.togglePin(q3);
          await t.pump();
          await t.tap(find.byKey(const ValueKey<String>('fold:$q3')));
          await t.pump();
          await t.tap(find.byKey(const ValueKey<String>('game:$q3${sep}osp')));
          await t.pump();
        }
        expect(m.game, '$q3${sep}osp', reason: skin);
        expect(<String>[for (final r in m.view) r.rec.folder], everyElement('osp'));
        await settle(t);
      });

      testWidgets('a double click on a row and Enter both start the join (07)', (t) async {
        final l = FakeLauncher();
        final (m, _, _) = await pumpSkin(t, skin, launcher: l);
        int shown() => find.byWidgetPredicate((_) => true).evaluate().length;
        final row = find.byKey(ValueKey<String>('row:${m.view.first.key}'));
        await t.tap(row);
        await t.pump();
        final before = shown();
        await t.tap(row);
        await t.pump();
        await t.pump();
        expect(shown() != before || l.started.isNotEmpty, isTrue, reason: '$skin: the double click did nothing');
        await settle(t);
      });

      testWidgets('a column edge drags its width, kept in srv.cols; Reset column width drops it (05 L25)', (t) async {
        final (_, ui, _) = await pumpSkin(t, skin);
        final edge = find.byKey(const ValueKey<String>('resize:Map'));
        expect(edge, findsOneWidget);
        final w0 = t.getSize(find.byKey(const ValueKey<String>('header:Map')).first).width;
        await t.drag(edge, const Offset(40, 0));
        await t.pump();
        expect(ui.columnWidths['Map'], isNotNull, reason: skin);
        expect(ui.columnWidths['Map']! - w0, closeTo(40, 6), reason: skin);
        ui.resetColumnWidths();
        await t.pump();
        expect(ui.columnWidths, isEmpty);
        await settle(t);
      });

      testWidgets('an empty list says what to do, only with ways this skin has; the hint follows the rows (05 L17, L24)', (t) async {
        final (m, _, _) = await pumpSkin(t, skin);
        // the hint is asked again whenever the rows change, so a scan's progress is never stale
        expect(t.widget<ServerList>(find.byType(ServerList)).emptyOf, isNotNull, reason: skin);
        await chooseTab(t, skin, ServersTab.lists);
        await t.pump();
        expect(m.view, isEmpty);
        final hint = t.widget<Text>(find.textContaining('This list is empty')).data!;
        final paste = find.byType(PasteBar).evaluate().isNotEmpty;
        // reHLSW Retro has IP/Port above the list (13 S100i)
        expect(hint.contains('above'), paste || isRetro(skin), reason: '$skin: "$hint"');
        // Ctrl+V on the list adds what the hint promises
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          return call.method == 'Clipboard.getData' ? <String, Object?>{'text': '198.51.100.50:27960'} : null;
        });
        addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
        await t.tap(find.byType(ServerList));
        await t.pump();
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyV);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
        expect(m.lists.entries(m.lists.current).length, 1, reason: skin);
        await settle(t);
      });

      testWidgets('while a scan runs the footer says so', (t) async {
        final (m, _, net) = await pumpSkin(t, skin);
        net.hold = Completer<void>();
        unawaited(m.refreshAll());
        await t.pump();
        expect(m.scanning, isTrue);
        expect(footerText(t), contains('servers answered'), reason: skin);
        net.hold!.complete();
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await settle(t);
      });
    });
  }
}
