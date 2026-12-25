import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/servers/export_dialog.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart' show showUpdateOffer;
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show ServerRecord;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  group('Submenu hover and keyboard behavior', () {
    testWidgets('disabled submenu entry never opens on hover, and hover-intent timer closes after 200 ms unless pointer enters submenu', (t) async {
      late BuildContext ctx;
      await t.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      final close = showMenuAt(ctx, const Offset(20, 20), <MenuEntry>[
        const MenuEntry(
          'Disabled sub',
          key: ValueKey<String>('row:disabled-sub'),
          enabled: false,
          submenu: <MenuEntry>[MenuEntry('Should not appear')],
        ),
        MenuEntry(
          'Enabled sub',
          key: const ValueKey<String>('row:enabled-sub'),
          submenu: <MenuEntry>[MenuEntry('Sub child', key: const ValueKey<String>('row:sub-child'), onTap: () {})],
        ),
        MenuEntry('Sibling row', key: const ValueKey<String>('row:sibling'), onTap: () {}),
      ]);
      await t.pump();

      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      // Hovering disabled submenu row does not open submenu.
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('row:disabled-sub'))));
      await t.pump();
      expect(find.text('Should not appear'), findsNothing);

      // Hovering enabled submenu row opens submenu.
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('row:enabled-sub'))));
      await t.pump();
      expect(find.text('Sub child'), findsOneWidget);

      // Moving to sibling row keeps submenu open for hover-intent grace period.
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('row:sibling'))));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Sub child'), findsOneWidget);

      // Moving into the submenu panel cancels the close timer.
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('row:sub-child'))));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Sub child'), findsOneWidget);

      // Moving back to sibling and waiting >200 ms closes the submenu.
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('row:sibling'))));
      await t.pump(const Duration(milliseconds: 250));
      expect(find.text('Sub child'), findsNothing);

      close();
      await t.pump();
    });

    testWidgets('ArrowRight enters hover-opened submenu and ArrowDown closes it when moving away', (t) async {
      var picked = false;
      late BuildContext ctx;
      await t.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      final close = showMenuAt(ctx, const Offset(20, 20), <MenuEntry>[
        MenuEntry(
          'Parent',
          key: const ValueKey<String>('row:parent'),
          submenu: <MenuEntry>[MenuEntry('Leaf', onTap: () => picked = true)],
        ),
        MenuEntry('Other', key: const ValueKey<String>('row:other'), onTap: () {}),
      ]);
      await t.pump();

      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      // Open submenu via hover only (_key is still null, _open == 0).
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('row:parent'))));
      await t.pump();
      expect(find.text('Leaf'), findsOneWidget);

      // ArrowRight enters the hovered submenu, Enter picks the item.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(picked, isTrue);
      close();

      // Reopen, hover Parent, press ArrowDown -> moves to Other and closes submenu.
      final close2 = showMenuAt(ctx, const Offset(20, 20), <MenuEntry>[
        MenuEntry(
          'Parent',
          key: const ValueKey<String>('row:parent'),
          submenu: <MenuEntry>[MenuEntry('Leaf', onTap: () {})],
        ),
        MenuEntry('Other', key: const ValueKey<String>('row:other'), onTap: () {}),
      ]);
      await t.pump();
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('row:parent'))));
      await t.pump();
      expect(find.text('Leaf'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(find.text('Leaf'), findsNothing);
      close2();
      await t.pump();
    });
  });

  group('Translated letter jump and HoverTip raw', () {
    testWidgets('menu letterJump and ChoiceBox typeahead match displayed translated labels', (t) async {
      Lang.use('German', const <String, String>{'Connect': 'Verbinden', 'Copy': 'Kopieren', 'All': 'Alle'});
      addTearDown(() => Lang.use('English', const <String, String>{}));

      var picked = '';
      var chosen = 'All';
      late BuildContext ctx;
      await t.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF000000),
          builder: (_, _) => Focus(
            autofocus: true,
            child: RehlswHost(
              child: Builder(
                builder: (c) {
                  ctx = c;
                  return ChoiceBox(
                    key: const ValueKey<String>('tr-choice'),
                    value: chosen,
                    choices: const <String>['All', 'Connect', 'Copy'],
                    width: 140,
                    onChanged: (v) => chosen = v,
                  );
                },
              ),
            ),
          ),
        ),
      );

      final close = showMenuAt(ctx, const Offset(20, 20), <MenuEntry>[
        MenuEntry('Copy', onTap: () => picked = 'Copy'),
        MenuEntry('Connect', onTap: () => picked = 'Connect'),
      ]);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyV, character: 'v');
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(picked, 'Connect');
      close();
      await t.pump();

      // Focus ChoiceBox and press 'v' -> jumps to 'Connect' ("Verbinden").
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyV, character: 'v');
      await t.pump();
      expect(chosen, 'Connect');
    });

    testWidgets('HoverTip with raw: true does not translate foreign server names', (t) async {
      Lang.use('German', const <String, String>{'Connect': 'Verbinden'});
      addTearDown(() => Lang.use('English', const <String, String>{}));

      await t.pumpWidget(
        RehlswHost(
          child: Center(
            child: HoverTip(
              raw: true,
              message: () => 'Connect',
              child: const SizedBox(key: ValueKey<String>('raw-target'), width: 80, height: 24),
            ),
          ),
        ),
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('raw-target'))));
      await t.pump(const Duration(milliseconds: 550));
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Verbinden'), findsNothing);
    });
  });

  group('Disabled controls and single Tab stop', () {
    testWidgets('disabled Interactive stays in Pointer.rest and CheckLabel/ToggleSwitch take one Tab stop each', (t) async {
      Pointer? disabledState;
      var checked = false;
      var switched = false;
      await t.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF000000),
          builder: (_, _) => Focus(
            autofocus: true,
            child: RehlswHost(
              child: StatefulBuilder(
                builder: (ctx, set) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Interactive(
                      key: const ValueKey<String>('disabled-int'),
                      onTap: null,
                      builder: (_, s) {
                        disabledState = s;
                        return const SizedBox(width: 40, height: 20);
                      },
                    ),
                    CheckLabel('Check one', checked: checked, onChanged: (v) => set(() => checked = v)),
                    ToggleSwitch(label: 'Switch one', value: switched, onChanged: (v) => set(() => switched = v)),
                    SkinButton(label: 'After', onTap: () {}),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey<String>('disabled-int'))));
      await t.pump();
      expect(disabledState, Pointer.rest);

      // Tab 1 -> CheckLabel, Tab 2 -> ToggleSwitch, Tab 3 -> SkinButton (no double Tab stop!).
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(checked, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(switched, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final focusedButton = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<SkinButton>();
      expect(focusedButton?.label, 'After');
    });

    testWidgets('2003 CheckLabel passes enabled: false to PxCheck when onChanged is null', (t) async {
      await t.pumpWidget(
        RehlswHost(
          colors: classicSkinThemes['2003 Original']!,
          child: const CheckLabel('Locked option', checked: true, onChanged: null),
        ),
      );
      final pxCheck = t.widget<PxCheck>(find.byType(PxCheck));
      expect(pxCheck.enabled, isFalse);
    });
  });

  group('Dialog polish, export validation, and update button order', () {
    testWidgets('showTextDialog autofocuses field and does not dismiss on scrim tap', (t) async {
      late BuildContext ctx;
      await t.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      showTextDialog(ctx, title: 'Rename list', label: 'Name', text: 'Alpha', ok: 'Rename', onOk: (_) {});
      await t.pump();
      await t.pump();

      final edit = t.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey<String>('dialog-field')), matching: find.byType(EditableText)));
      expect(edit.focusNode.hasFocus, isTrue);

      // Clicking the scrim outside the dialog does not discard typed input.
      await t.tapAt(const Offset(5, 5));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:Rename list')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:Rename list')), findsNothing);
    });

    testWidgets('showExportDialog validates hasAnyField before closing for both Export and Copy', (t) async {
      final m = model(net: q3Net());
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));

      late BuildContext ctx;
      await t.pumpWidget(
        RehlswHost(
          child: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      showExportDialog(ctx, model: m, listName: 'Favorites');
      await t.pumpAndSettle();

      // Uncheck all default fields.
      for (final id in const <String>['address', 'name', 'game', 'location']) {
        await t.tap(find.byKey(ValueKey<String>('export:field:$id')));
        await t.pump();
      }

      // Clicking Copy keeps Export dialog open and shows note.
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Copy')));
      await t.pumpAndSettle();
      expect(find.text('Select at least one field to export.'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('dialog:Export "Favorites"')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
      await t.pumpAndSettle();

      // Clicking Export keeps Export dialog open and shows note.
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Export')));
      await t.pumpAndSettle();
      expect(find.text('Select at least one field to export.'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('dialog:Export "Favorites"')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
      await t.pumpAndSettle();

      // Scrim click does not discard export dialog.
      await t.tapAt(const Offset(5, 5));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:Export "Favorites"')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      await t.pump();
    });

    testWidgets('sidebar list menu Export opens showExportDialog', (t) async {
      final m = model(net: q3Net());
      m
        ..setTab(ServersTab.lists)
        ..paste('198.51.100.10:27960');
      await pumpApp(t, m);

      await t.tap(find.byKey(const ValueKey<String>('list:Favorites')), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.text('Export...'));
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('export:field:address')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('export:format')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('showUpdateOffer marks Update now primary and puts it left in 2003 and right in modern', (t) async {
      const info = plat.UpdateInfo('0.2.0', 'https://example.org/rehlsw.exe', 1024, 'ab');

      for (final (skin, colors, primaryLeft) in <(String, RehlswColors, bool)>[
        ('modern', RehlswColors.dark, false),
        ('2003', classicSkinThemes['2003 Original']!, true),
      ]) {
        late BuildContext ctx;
        await t.pumpWidget(
          RehlswHost(
            key: ValueKey<String>('host:$skin'),
            colors: colors,
            child: Builder(
              builder: (c) {
                ctx = c;
                return const SizedBox.expand();
              },
            ),
          ),
        );
        final res = showUpdateOffer(ctx, info, '0.1.0');
        await t.pumpAndSettle();

        final updateRect = t.getRect(find.byKey(const ValueKey<String>('join-button:Update now')));
        final laterRect = t.getRect(find.byKey(const ValueKey<String>('join-button:Later')));
        if (primaryLeft) {
          expect(updateRect.left, lessThan(laterRect.left), reason: '$skin: default button first');
        } else {
          expect(updateRect.left, greaterThan(laterRect.left), reason: '$skin: primary button right');
        }

        await t.tap(find.byKey(const ValueKey<String>('join-button:Later')));
        await t.pumpAndSettle();
        expect(await res, isFalse);
      }
    });

    testWidgets('Export list... menu entry is disabled when view is empty in 2003 and Retro', (t) async {
      for (final (skin, theme) in const <(String, String)>[('2003', '2003 Original'), ('reHLSW Retro', 'Retro Dark')]) {
        final m = model(net: FakeNet(internet: const <String, List<ServerRecord>>{}));
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', theme);
        await pumpApp(t, m, ui: UiSettings(m.settings));
        await t.pump();
        expect(m.view, isEmpty);

        if (skin == '2003') {
          final frame = t.getRect(find.byKey(const ValueKey<String>('window-frame')));
          await t.tapAt(frame.topLeft + const Offset(50, 14));
          await t.pumpAndSettle();
          final layer = t.widget(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MenuLayer').last);
          final entries = (layer as dynamic).entries as List<MenuEntry>;
          final exp = entries.firstWhere((e) => e.label == 'Export list...');
          expect(exp.enabled, isFalse);
        } else {
          await t.tap(find.byKey(const ValueKey<String>('win-menu:Server list')));
          await t.pumpAndSettle();
          final layer = t.widget(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MenuLayer').last);
          final entries = (layer as dynamic).entries as List<MenuEntry>;
          final exp = entries.firstWhere((e) => e.label == 'Export list...');
          expect(exp.enabled, isFalse);
        }
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await t.pumpWidget(const SizedBox());
      }
    });
  });
}
