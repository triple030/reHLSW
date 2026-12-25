// 05 L28, L28b: the game menu has the same entries in every skin (reHLSW: right click on a sidebar
// game; 2003, 2005, 2007: right click on the filter's Game box, without Pin, as they have no sidebar); every enabled entry
// does something.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show LibraryEntry;

import 'games_dialogs_test.dart' show library, q3Id;
import 'model_test.dart' show q3;
import 'servers_menus_test.dart' show menuRows, shownMenus, signature;
import 'skins_support.dart';
import 'support.dart';

AppLibrary q3Library() => library(entries: <LibraryEntry>[
  LibraryEntry(id: q3Id)
    ..title = 'Quake 3 Arena'
    ..exePath = r'C:\Games\Quake3\quake3.exe'
    ..gameKey = 'quake3',
]);

/// Opens the game menu of the chosen game the skin's way.
Future<void> openGameMenu(WidgetTester t, String skin) async {
  final at = isClassic(skin) ? find.byKey(const ValueKey<String>('filter:game')) : find.byKey(const ValueKey<String>('game:$q3'));
  expect(at, findsOneWidget, reason: skin);
  final g = await t.startGesture(t.getCenter(at), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await t.pump();
  await t.pump();
}

void main() {
  final started = <String>[];
  setUp(() {
    started.clear();
    gameActionSys = GameActionSys(
      isDir: (_) => true,
      exists: (_) => true,
      write: (p, _) => started.add('write $p'),
      start: (exe, args) async => started.add('start $exe'),
      desktop: () => r'C:\Users\x\Desktop',
    );
  });
  tearDown(() => gameActionSys = GameActionSys.real());

  final menus = <String, List<String>>{};
  for (final skin in allSkins) {
    testWidgets('$skin: the game menu has the shared entries, and each enabled one acts', (t) async {
      final l = FakeLauncher();
      Future<void> pump() async {
        final (m, ui, _) = await pumpSkin(t, skin, launcher: l, library: q3Library(), setUp: (ui) => ui.setFilters(true));
        m.togglePin(q3);
        await t.pump();
      }

      await pump();
      MenuShots.on = true;
      await openGameMenu(t, skin);
      final all = shownMenus().single.split(' | ');
      bool sidebarOnly(String e) => e.toLowerCase().contains('pin') || e.contains('Remove from list');
      final shared = <String>[for (final e in all) if (!sidebarOnly(e)) e];
      while (shared.isNotEmpty && shared.last == '-') {
        shared.removeLast();
      }
      menus[skin] = shared;
      if (skin != allSkins.first) {
        expect(menus[skin], menus[allSkins.first], reason: '$skin against reHLSW');
      }
      expect(all.where((e) => e.toLowerCase().contains('pin')), isClassic(skin) ? isEmpty : isNotEmpty);
      final labels = <String>[for (final e in all) if (e != '-' && !e.startsWith('~')) e];
      expect(labels, containsAll(<String>['Refresh servers', 'Add a server...', 'Launch', 'Game options...', 'Open game folder', 'Add desktop shortcut', 'Master servers...']));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      final dead = <String>[];
      for (var i = 0; i < labels.length; i++) {
        await t.pumpWidget(const SizedBox());
        final (m, ui, net) = await pumpSkin(t, skin, launcher: l, library: q3Library(), setUp: (ui) => ui.setFilters(true));
        m.togglePin(q3);
        await t.pump();
        await openGameMenu(t, skin);
        final before = '${signature(t, m, ui, net, l)}|${started.length}';
        await t.tapAt(t.getCenter(find.byWidget(menuRows()[i].widget)));
        await t.pump();
        await t.pump();
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump();
        await t.pump();
        if ('${signature(t, m, ui, net, l)}|${started.length}' == before) {
          dead.add(labels[i]);
        }
        await settle(t);
      }
      MenuShots.on = false;
      expect(dead, isEmpty, reason: skin);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }
}
