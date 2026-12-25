// 13 S87, S88, S94, S95: lists in pages and text areas, headers and menus draw the kit parts of a skin with a kit;
// reHLSW keeps its own drawing (no kit part anywhere). The kit here is a small one of this test: the classic skins draw
// most of these parts with their own painters.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/kit_box.dart';
import 'package:rehlsw/ui/widgets/menus.dart';

import 'support.dart';

/// The kit parts drawn below [of] (set names).
Set<String> _parts(WidgetTester t, [Finder? of]) => {
  for (final w in t.widgetList<KitBox>(of == null ? find.byType(KitBox) : find.descendant(of: of, matching: find.byType(KitBox)))) w.set,
};

/// One flat part of [w] x [h] in the role [role] for each state; [label]: a Label text layer.
KitSet _set(String name, double w, double h, String role, List<Map<String, String>> variants, {bool label = false}) => KitSet(<KitVariant>[
  for (final props in variants)
    KitVariant(
      props,
      KitNode(
        name: name,
        x: 0,
        y: 0,
        w: w,
        h: h,
        fills: <KitPaint>[KitPaint(KitColor(role))],
        children: <KitNode>[
          if (label)
            const KitNode(name: 'Label', kind: KitKind.text, x: 10, y: 3, w: 40, h: 14, text: KitText(color: KitColor('text'), size: 11)),
        ],
      ),
    ),
]);

const Map<String, String> _rest = <String, String>{'State': 'Rest'};

/// A kit of the parts this test asks for; the skin id is none of the classic looks, so the shared kit paths draw it.
final SkinKit _testKit = SkinKit(
  name: 'Test',
  classic: 'test',
  sets: <String, KitSet>{
    'Panel': _set('Panel', 100, 60, 'list', const <Map<String, String>>[<String, String>{'Kind': 'List'}]),
    'Field': _set('Field', 120, 21, 'input', const <Map<String, String>>[_rest, <String, String>{'State': 'Focus'}]),
    'ListHeader': _set('ListHeader', 80, 20, 'raised', const <Map<String, String>>[_rest, <String, String>{'State': 'Sorted'}], label: true),
    'MenuPanel': _set('MenuPanel', 180, 100, 'menu', const <Map<String, String>>[_rest]),
    'MenuItem': _set('MenuItem', 180, 20, 'menu', const <Map<String, String>>[_rest, <String, String>{'State': 'Hover'}, <String, String>{'State': 'Disabled'}], label: true),
    'MenuSeparator': _set('MenuSeparator', 180, 6, 'menu-separator', const <Map<String, String>>[_rest]),
    'Button/Default': _set('Button/Default', 80, 21, 'secondary-button', const <Map<String, String>>[_rest], label: true),
    'Button/Primary': _set('Button/Primary', 80, 21, 'accent', const <Map<String, String>>[_rest], label: true),
  },
);

final RehlswColors _kitDark = RehlswColors.dark.copyWith(name: 'Test Dark', kit: _testKit);
final RehlswColors _kitBright = RehlswColors.bright.copyWith(name: 'Test Bright', kit: _testKit);

void main() {
  for (final colors in <RehlswColors>[_kitDark, _kitBright]) {
    testWidgets('13 S94 ${colors.name}: lists in pages and text areas take the Panel and Field parts', (t) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await t.pumpWidget(
        RehlswHost(
          colors: colors,
          child: SizedBox(
            width: 300,
            height: 300,
            child: Column(
              children: <Widget>[
                const Expanded(child: ListWell(decoration: BoxDecoration(), child: SizedBox.expand())),
                Expanded(
                  child: FieldWell(focus: focus, decoration: const BoxDecoration(), child: Focus(focusNode: focus, child: const SizedBox.expand())),
                ),
                Builder(builder: (context) => kitHeaderCell(context, label: 'Game', base: const TextStyle(), sorted: true) ?? const SizedBox()),
              ],
            ),
          ),
        ),
      );
      expect(_parts(t), containsAll(<String>['Panel', 'Field', 'ListHeader']));
      expect(t.widgetList<KitBox>(find.byType(KitBox)).where((k) => k.set == 'Field').single.pick.variant.props['State'], 'Rest');
      focus.requestFocus();
      await t.pump();
      await t.pump();
      expect(t.widgetList<KitBox>(find.byType(KitBox)).where((k) => k.set == 'Field').single.pick.variant.props['State'], 'Focus',
          reason: 'keyboard focus draws the kit Focus state');
    });
  }

  testWidgets('13 S95 a menu lists the same entries in every skin; kit skins draw panel, rows and separator from the kit', (t) async {
    final shown = <String>[];
    for (final colors in <RehlswColors>[RehlswColors.dark, _kitBright, _kitDark]) {
      MenuShots.on = true;
      late BuildContext ctx;
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        RehlswHost(
          colors: colors,
          child: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox(width: 600, height: 400);
            },
          ),
        ),
      );
      showMenuAt(ctx, const Offset(100, 100), <MenuEntry>[
        const MenuEntry('Connect'),
        const MenuEntry('Connect using other client...', enabled: false),
        const MenuEntry.separator(),
        const MenuEntry('Players', checked: true),
        const MenuEntry('Add to list', submenu: <MenuEntry>[MenuEntry('Favorites')]),
      ]);
      await t.pump();
      await t.pump();
      shown.add(MenuShots.text.split('\t').last);
      final parts = _parts(t);
      if (colors.kit == null) {
        expect(parts, isEmpty);
      } else {
        expect(parts, containsAll(<String>['MenuPanel', 'MenuItem', 'MenuSeparator']));
        final states = {for (final k in t.widgetList<KitBox>(find.byType(KitBox)).where((k) => k.set == 'MenuItem')) k.pick.variant.props['State']};
        expect(states, contains('Disabled'));
      }
      MenuShots.on = false;
    }
    expect(shown.toSet(), hasLength(1));
    expect(shown.first, 'Connect | ~Connect using other client... | - | [x] Players | Add to list >');
  });

  testWidgets('13 S94 a default action is the Primary part of a kit skin, a plain button in reHLSW', (t) async {
    Widget host(RehlswColors c) => RehlswHost(colors: c, child: const SkinButton(label: 'Connect', defaultAction: true));
    await t.pumpWidget(host(_kitBright));
    expect(t.widget<KitBox>(find.byType(KitBox)).set, 'Button/Primary');
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(host(RehlswColors.dark));
    expect(find.byType(KitBox), findsNothing);
  });

  testWidgets('13 S95 a combo box popup checks its current choice in every skin (design skin-theme-open)', (t) async {
    for (final c in <RehlswColors>[RehlswColors.dark, _kitDark, _kitBright]) {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        RehlswHost(
          colors: c,
          child: ChoiceBox(value: 'reHLSW Retro', choices: const <String>['reHLSW', 'reHLSW Retro', '2003'], onChanged: (_) {}, width: 200),
        ),
      );
      await t.tap(find.byType(ChoiceBox));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('menu-check')), findsOneWidget, reason: c.name);
      await t.tapAt(Offset.zero);
      await t.pump();
    }
  });
}
