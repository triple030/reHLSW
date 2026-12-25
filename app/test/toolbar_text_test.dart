// 05 L0, 13 S100p: in reHLSW and every theme of reHLSW Retro each toolbar button shows its icon and its name (Icons +
// text, the default of `ui.toolbar.icons`); Icons only leaves the icons with their tips. The switch applies at once.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/retro_look.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';

import 'servers_game_menu_test.dart' show q3Library;
import 'servers_menus_test.dart' show shownMenus;
import 'skins_support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

const List<String> _ids = <String>['connect', 'rcon', 'update', 'refresh', 'games', 'properties', 'info'];

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _end(WidgetTester t) async {
  await settle(t);
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

/// The word a Retro tool shows beside its picture (null: the picture alone).
String? _toolWord(WidgetTester t, String skin, String id) {
  final tool = _key('win-tool:$id');
  final b = t.widget<SkinButton>(find.descendant(of: tool, matching: find.byType(SkinButton)));
  return b.iconOnly ? null : b.label;
}

void main() {
  tearDown(() => MenuShots.on = false);

  testWidgets('05 L0e reHLSW: Sidebar and Preview show no on state while the sidebar and the Preview band show', (t) async {
    final (_, ui, _) = await pumpSkin(t, 'reHLSW', setUp: (ui) => ui..setInfo(true));
    expect((ui.sidebar, ui.info), (true, true), reason: 'both parts show');
    for (final k in const <String>['button:sidebar', 'button:info']) {
      final b = t.widget<SkinButton>(find.descendant(of: find.byKey(const ValueKey<String>('toolbar')), matching: _key(k)).first);
      expect((b.toggle, b.on), (false, false), reason: '$k looks as when it is off');
    }
    await _end(t);
  });

  testWidgets(
    '05 L0 reHLSW: every toolbar button shows its name by default, the Sidebar button too; Icons only at once',
    (t) async {
      final (_, ui, _) = await pumpSkin(t, 'reHLSW');
      expect(ui.toolbarIcons, isFalse, reason: 'Icons + text is the default');
      const buttons = <(String, String)>[
        ('button:sidebar', 'Sidebar'),
        ('button:connect', 'Connect'),
        ('button:quick', 'Quick refresh'),
        ('button:all', 'Refresh all'),
        ('button:info', 'Preview'),
      ];
      SkinButton b(String k) => t.widget<SkinButton>(
        find.descendant(of: find.byKey(const ValueKey<String>('toolbar')), matching: _key(k)).first,
      );
      for (final (k, word) in buttons) {
        if (_key(k).evaluate().isEmpty) {
          continue;
        }
        expect(b(k).iconOnly, isFalse, reason: '$word with its name');
        expect(b(k).label, word);
      }
      expect(b('button:sidebar').label, 'Sidebar');
      ui.setToolbarIcons(true);
      await _frames(t);
      for (final (k, word) in buttons) {
        if (_key(k).evaluate().isEmpty) {
          continue;
        }
        expect(b(k).iconOnly, isTrue, reason: '$word: the icon alone');
        expect(b(k).label, word, reason: 'its name as the tip');
      }
      ui.setToolbarIcons(false);
      await _frames(t);
      expect(b('button:sidebar').iconOnly, isFalse);
      await _end(t);
    },
  );

  testWidgets(
    '05 L0, 13 S34a reHLSW: where the names do not fit at the text step in use the toolbar shows the icons, never a cut name',
    (t) async {
      // the smallest window (1000 wide and its shadow margins), high enough for every text step
      final (_, ui, _) = await pumpSkin(t, 'reHLSW', size: const Size(1080, 1000));
      SkinButton b(String k) => t.widget<SkinButton>(
        find.descendant(of: find.byKey(const ValueKey<String>('toolbar')), matching: _key(k)).first,
      );
      expect(b('button:connect').iconOnly, isFalse, reason: 'the names fit at the first text step');
      for (final step in const <int>[4, 8]) {
        ui
          ..resetText()
          ..stepText(step);
        await _frames(t);
        expect(ui.toolbarIcons, isFalse, reason: 'the setting stays Icons + text');
        final connect = t.getRect(_key('button:connect')), info = t.getRect(_key('button:info'));
        expect(connect.right, lessThanOrEqualTo(info.left), reason: 'Connect never under Info');
        if (!b('button:connect').iconOnly) {
          // the names still fit at this step: none is cut
          for (final k in const <String>['button:sidebar', 'button:connect', 'button:quick', 'button:all']) {
            final label = find.descendant(of: _key(k), matching: find.byType(Label));
            final l = t.widget<Label>(label.first);
            final tp = TextPainter(
              text: TextSpan(text: l.text, style: l.style),
              textDirection: TextDirection.ltr,
              maxLines: 1,
            )..layout();
            expect(t.getSize(label.first).width, greaterThanOrEqualTo(tp.width - 0.01), reason: k);
            tp.dispose();
          }
        }
        expect(
          t.getRect(_key('button:all')).right,
          lessThanOrEqualTo(info.left),
          reason: 'Refresh all never under Info',
        );
        if (step >= 8) {
          expect(b('button:connect').iconOnly, isTrue, reason: 'step $step: the names do not fit at this width');
        }
      }
      ui.resetText();
      await _frames(t);
      expect(b('button:connect').iconOnly, isFalse, reason: 'the names come back');
      await _end(t);
    },
  );

  for (final skin in retroThemes) {
    group(skin, () {
      testWidgets(
        '13 S100p every tool shows its name by default; Icons only leaves the pictures with their tips, at once',
        (t) async {
          final (_, ui, _) = await pumpSkin(t, skin, library: q3Library());
          for (final (i, id) in _ids.indexed) {
            expect(_toolWord(t, skin, id), RetroPlaces.toolNames[i], reason: id);
          }
          final wide = t.getRect(_key('win-tool:info')).right;
          ui.setToolbarIcons(true);
          await _frames(t);
          for (final id in _ids) {
            expect(_toolWord(t, skin, id), isNull, reason: '$id: the picture alone');
            expect(
              find.descendant(of: _key('win-tool:$id'), matching: find.byType(HoverTip)),
              findsWidgets,
              reason: '$id keeps its tip',
            );
          }
          expect(t.getRect(_key('win-tool:info')).right, lessThan(wide - 100), reason: 'the bar is short again');
          ui.setToolbarIcons(false);
          await _frames(t);
          expect(_toolWord(t, skin, 'connect'), 'Connect');
          expect(t.takeException(), isNull);
          await _end(t);
        },
      );

      testWidgets(
        '13 S100p View ends with the pair Icons only, Icons + text; a right click beside the tools gives it too',
        (t) async {
          final (_, ui, _) = await pumpSkin(t, skin, library: q3Library());
          MenuShots.on = true;
          await t.tap(_key('win-menu:View'));
          await _frames(t);
          expect(shownMenus().last.split(' | ').reversed.take(2).toList().reversed.toList(), <String>[
            '[ ] Icons only',
            '[x] Icons + text',
          ]);
          await t.tap(_key('menu:icons'));
          await _frames(t);
          expect(ui.toolbarIcons, isTrue);
          expect(_toolWord(t, skin, 'connect'), isNull);
          // the empty part of the tool bar, right of the last tool
          final bar = t.getRect(_key('win-toolbar'));
          final g = await t.startGesture(
            Offset(bar.right - 40, bar.center.dy),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await g.up();
          await _frames(t);
          expect(shownMenus().last.split(' | '), <String>['[x] Icons only', '[ ] Icons + text']);
          await t.tap(_key('menu:icons-text'));
          await _frames(t);
          expect(ui.toolbarIcons, isFalse);
          expect(_toolWord(t, skin, 'connect'), 'Connect');
          await _end(t);
        },
      );
    });
  }
}
