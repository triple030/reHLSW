// 06 S8b: a click on a title of the Players or Cvars table sorts it in the Original looks' Server info window too; a second
// click turns the direction; the row menu acts on the row under the pointer, not on its place before the sort.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/info_window_2003.dart';
import 'package:rehlsw/ui/servers/server_list.dart' show nameRuns;
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;

import 'keyboard_windows_test.dart' show host, skins, uiOf;
import 'ux/ux_inventory.dart';

void main() {
  setUp(() => dialogWindows = false);

  for (final (skin, theme) in skins.where((s) => s.$1 != 'reHLSW')) {
    testWidgets('06 S8b $skin: a click on a title of the players or cvars table sorts it, a second click turns it', (t) async {
      t.view.physicalSize = const Size(1200, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final ui = uiOf(skin, theme);
      final copied = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await t.pumpWidget(
        host(
          ui.colors,
          const Size(1000, 640),
          InfoBody2003(
            look: skin,
            width: 468 + 444,
            height: 560,
            titleBar: 0,
            name: 'Server',
            game: 'Quake 3 Arena',
            address: '198.51.100.2:27960',
            map: 'q3dm6',
            players: '3/16',
            latency: '40',
            locked: false,
            pings: const <int>[40, 41],
            lines: const <(String, String)>[],
            playerRows: const <(String, String, String)>[('Hex', '9', '30'), ('Zed', '2', '10'), ('Ben', '5', '20')],
            playersHint: '',
            cvarsOpen: true,
            cvars: const <List<String>>[
              <String>['01', 'sv_zeta', '1'],
              <String>['02', 'g_alpha', '2'],
            ],
            cvarsHint: '',
            autoRetry: false,
            onAutoRetry: null,
            onCvars: () {},
            onJoin: null,
            onRefresh: () {},
            onClose: () {},
            nameRuns: nameRuns,
          ),
        ),
      );
      await t.pump();
      // the first entry of the row menu (Copy name) at [inside] of [table], then the menu closes
      Future<String> copyName(Finder table, Offset inside) async {
        copied.clear();
        final g = await t.startGesture(t.getTopLeft(table) + inside, kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
        await g.up();
        await g.removePointer();
        await t.pump();
        uxInventory(t).menus.single.entries.first.onTap?.call();
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        return copied.isEmpty ? '' : copied.last;
      }

      final players = find.byKey(const ValueKey<String>('table:info-players'));
      final cvars = find.byKey(const ValueKey<String>('table:info-cvars'));
      Future<String> firstPlayer() => copyName(players, const Offset(30, 19 + 8));

      expect(await firstPlayer(), 'Hex', reason: 'as given before the first click');
      // the Player title: right of the number column
      final player = t.getTopLeft(players) + const Offset(60, 9);
      await t.tapAt(player);
      await t.pump();
      expect(await firstPlayer(), 'Ben', reason: '$skin: sorted by name');
      await t.tapAt(player);
      await t.pump();
      expect(await firstPlayer(), 'Zed', reason: '$skin: the second click turns it');
      // cvars: the Key title
      await t.tapAt(t.getTopLeft(cvars) + const Offset(40, 9));
      await t.pump();
      final key = await copyName(cvars, const Offset(40, 19 + 8));
      expect(key, 'g_alpha', reason: '$skin: cvars sorted by key');
      await t.pumpWidget(const SizedBox());
    });
  }
}
