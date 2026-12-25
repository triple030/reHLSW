// 13 S24c, S100e, S100v: the skin reHLSW Retro: the themes Retro Bright and Retro Dark draw the one-window Servers window in the reHLSW look, takes
// the reHLSW colour controls, sizes and zoom; the saved Windows skins move to it.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/retro_look.dart';
import 'package:rehlsw/ui/servers/retro_modern.dart';
import 'package:rehlsw/ui/servers/retro_servers.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/window/window_frame.dart' show TitleBar;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'skins_support.dart';
import 'support.dart';

UiSettings _ui(String? skin, String? theme, [Map<String, String> more = const <String, String>{}]) {
  final s = plat.Settings();
  if (skin != null) {
    s.set('ui.skin', skin);
  }
  if (theme != null) {
    s.set('ui.theme', theme);
  }
  more.forEach(s.set);
  return UiSettings(s);
}

void main() {
  for (final theme in retroThemes) {
    testWidgets('13 S100e $theme uses ModernShellLook', (t) async {
      await pumpSkin(t, theme);
      final ctx = t.element(find.byType(RetroServersView));
      expect(RetroScope.of(ctx), isA<ModernShellLook>(), reason: theme);
      await settle(t);
    });
  }
  group('13 S24c: legacy saved Windows skins and themes fall back cleanly to reHLSW Retro / Retro Bright', () {
    test('every legacy saved pair falls back to Retro Bright', () {
      for (final (skin, theme) in <(String?, String?)>[
        ('Windows 2000', 'Windows 2000'),
        ('Windows 2000', null),
        ('Windows 2000', 'Windows XP Silver'),
        ('Windows XP', 'Windows XP Blue'),
        ('Windows XP', 'Windows XP Silver'),
        ('reHLSW Retro', 'Windows 2000'),
        ('reHLSW Retro', 'Windows XP Blue'),
        ('reHLSW Retro', 'Windows XP Silver'),
      ]) {
        final ui = _ui(skin, theme);
        expect((ui.skin, ui.theme), ('reHLSW Retro', 'Retro Bright'), reason: '$skin / $theme');
        expect(ui.oneWindow, isTrue);
      }
      // unknown skin names fall back to the default
      for (final skin in <String>['windows 2000', 'Windows', 'Windows XP ', 'Retro', 'reHLSW retro']) {
        expect(_ui(skin, 'Windows 2000').skin, 'reHLSW', reason: skin);
      }
    });

    test('a chosen theme is stored under reHLSW Retro', () {
      final ui = _ui('Windows XP', 'Windows XP Silver');
      ui.setTheme('Retro Dark');
      expect((ui.settings.get('ui.skin'), ui.settings.get('ui.theme')), ('reHLSW Retro', 'Retro Dark'));
    });
  });

  group('13 S100v: Retro Bright and Retro Dark', () {
    test('13 S100v the theme list: Retro Bright, Retro Dark, the curated themes and Custom', () {
      expect(plat.Skins.byName('reHLSW Retro')!.themes, <String>['Retro Bright', 'Retro Dark', ...plat.Skins.curatedThemes]);
      expect(_ui('reHLSW Retro', null).themeNames, <String>[
        'Retro Bright',
        'Retro Dark',
        for (final p in ColourModel.presets) p.name,
        'Custom',
      ]);
    });

    test('13 S100v Retro Bright draws reHLSW Bright, Retro Dark reHLSW Dark; the default is Retro Dark', () {
      final bright = _ui('reHLSW Retro', 'Retro Bright'), dark = _ui('reHLSW Retro', 'Retro Dark');
      expect(bright.theme, 'Retro Bright');
      expect(bright.colors, same(RehlswColors.bright));
      expect(bright.bright, isTrue);
      expect(dark.colors, same(RehlswColors.dark));
      expect(dark.bright, isFalse);
      for (final ui in <UiSettings>[_ui('reHLSW Retro', null), _ui('reHLSW Retro', 'x'), UiSettings.memory()..setSkin('reHLSW Retro')]) {
        expect(ui.theme, 'Retro Dark');
      }
      // the colour block: Bright is the base, Custom from it, Reset back to it
      final s = UiSettings.memory()
        ..setSkin('reHLSW Retro')
        ..setTheme('Retro Bright');
      expect(s.colourBase.name, 'Retro Bright');
      expect(s.colourValues.brightness, closeTo(ColourModel.byName('reHLSW Bright')!.values.brightness, 1e-9));
      s.setColourValues(s.colourValues.copyWith(brightness: 0.2));
      expect((s.skin, s.theme, s.colourBase.name), ('reHLSW Retro', 'Custom', 'Retro Bright'));
      expect(s.colors.isDark, isTrue, reason: 'dark through the sliders');
      s.resetColours();
      expect(s.theme, 'Retro Bright');
      expect(s.colors, same(RehlswColors.bright));
      s.setBright(false);
      expect((s.skin, s.theme), ('reHLSW Retro', 'Retro Dark'));
    });

    test('13 S100v a saved Modern reads as Retro Dark, also as a Custom base', () {
      final ui = _ui('reHLSW Retro', 'Modern');
      expect((ui.skin, ui.theme), ('reHLSW Retro', 'Retro Dark'));
      expect(ui.colors, same(RehlswColors.dark));
      expect(_ui('reHLSW Retro', 'Custom', <String, String>{'ui.colour.base': 'Modern'}).colourBase.name, 'Retro Dark');
      expect(_ui('reHLSW', 'Modern').theme, 'reHLSW Bright');
    });
  });

  group('13 S100e: the themes Retro Bright and Retro Dark', () {
    test('first themes of the skin; reHLSW Dark colours under Retro Dark; the presets and Custom', () {
      final ui = _ui('reHLSW Retro', null);
      expect(ui.theme, 'Retro Dark');
      expect(ui.colors, same(RehlswColors.dark));
      final s = UiSettings.memory()..setSkin('reHLSW Retro');
      expect(s.theme, 'Retro Dark');
      // a curated theme keeps the skin and its one-window shell; its colours are the model's as on reHLSW
      s.setTheme('Paper');
      expect((s.skin, s.theme, s.oneWindow), ('reHLSW Retro', 'Paper', true));
      final re = UiSettings.memory()..setTheme('Paper');
      expect(s.colors.list, re.colors.list);
      expect(s.colors.isDark, isFalse);
      // the sliders: Custom from Retro Dark, Reset back to Retro Dark
      s.setTheme('Retro Dark');
      s.setColourValues(s.colourValues.copyWith(brightness: 0.9));
      expect((s.skin, s.theme, s.colourBase.name), ('reHLSW Retro', 'Custom', 'Retro Dark'));
      expect(s.colors.isDark, isFalse, reason: 'bright through the sliders');
      s.resetColours();
      expect(s.theme, 'Retro Dark');
      expect(s.colors, same(RehlswColors.dark));
    });

    testWidgets('the colour block shows under both Modern themes and curated themes', (t) async {
      for (final theme in <String>['Retro Bright', 'Retro Dark', 'Classic Dark']) {
        final ui = UiSettings.memory()
          ..setSkin('reHLSW Retro')
          ..setTheme(theme);
        final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
        await t.binding.setSurfaceSize(const Size(900, 800));
        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Skin(
              ui: ui,
              child: Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (_) => Center(
                      child: SizedBox(
                        width: SettingsWindow.defaultSize.width,
                        height: SettingsWindow.defaultSize.height,
                        child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await t.pump();
        await t.pump();
        expect(find.byKey(const ValueKey<String>('settings:theme-customize')), findsOneWidget, reason: theme);
        expect(find.byKey(const ValueKey<String>('settings:theme-import')), findsOneWidget, reason: theme);
        await t.pumpWidget(const SizedBox());
        ctl.dispose();
      }
      await t.binding.setSurfaceSize(null);
    });

    testWidgets('the Servers window: the one-window shell in the reHLSW look', (t) async {
      await pumpSkin(t, 'Retro Dark');
      final ctx = t.element(find.byType(RetroServersView));
      expect(RetroScope.of(ctx), isA<ModernShellLook>());
      // the reHLSW title bar and frame
      expect(find.byType(TitleBar), findsOneWidget);
      expect(RehlswTheme.textOf(ctx).body.fontFamily, RehlswTextStyles.family);
      // the seven actions are reHLSW icon buttons with their names (13 S100p)
      for (final id in <String>['connect', 'rcon', 'update', 'refresh', 'games', 'properties', 'info']) {
        final tool = find.byKey(ValueKey<String>('win-tool:$id'));
        final b = t.widget<SkinButton>(find.descendant(of: tool, matching: find.byType(SkinButton)));
        expect(b.icon, isNotNull, reason: id);
        expect(b.iconOnly, isFalse, reason: '$id with its name');
      }
      // the menu bar's words open reHLSW menus with the shared entries
      await t.tap(find.byKey(const ValueKey<String>('win-menu:View')));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('win-entry:rcon')), findsOneWidget);
      await settle(t);
    });

    testWidgets('ModernShellLook menuItem uses onSelection when open and text when closed', (t) async {
      const look = ModernShellLook();
      for (final colors in <RehlswColors>[RehlswColors.bright, RehlswColors.dark]) {
        await t.pumpWidget(
          RehlswHost(
            colors: colors,
            child: Builder(
              builder: (ctx) => Column(
                children: <Widget>[
                  SizedBox(width: 80, height: 18, child: look.menuItem(ctx, 'File', open: true, state: Pointer.rest)),
                  SizedBox(width: 80, height: 18, child: look.menuItem(ctx, 'View', open: false, state: Pointer.rest)),
                ],
              ),
            ),
          ),
        );
        await t.pump();
        final openLabel = t.widget<Label>(find.widgetWithText(Label, 'File'));
        final closedLabel = t.widget<Label>(find.widgetWithText(Label, 'View'));
        expect(openLabel.color, colors.onSelection);
        expect(closedLabel.color, colors.text);
      }
    });

    Future<RetroPlaces> placesAt(WidgetTester t, plat.SizePreset preset, int step) async {
      await pumpSkin(t, 'Retro Dark', setUp: (ui) {
        ui
          ..setPreset(preset)
          ..stepText(step);
      });
      final ctx = t.element(find.byType(RetroServersView));
      final p = RetroScope.of(ctx)!.places(ctx);
      // the boxes stand on their rows
      expect(t.getRect(find.byKey(const ValueKey<String>('win-source'))).height, p.comboH);
      expect(t.takeException(), isNull);
      await settle(t);
      return p;
    }

    testWidgets('the text zoom sets the places', (t) async {
      final p = await placesAt(t, plat.SizePreset.large, 3);
      expect(p.tableTop, greaterThan(106), reason: 'compact at zoom 1: 106');
      expect(p.toolW, greaterThan(24));
    });

    testWidgets('compact at zoom 1 is the design size', (t) async {
      final p = await placesAt(t, plat.SizePreset.compact, 0);
      expect((p.tableTop, p.toolW, p.menuH), (106.0, 24.0, 22.0));
    });

  });

  testWidgets('Retro tool bar: its words only where they fit; the spin buttons bring the chosen row into view', (t) async {
    late BuildContext at;
    await t.pumpWidget(RehlswHost(child: Builder(builder: (context) {
      at = context;
      return const SizedBox();
    })));
    const words = ModernShellLook();
    expect(words.fitted(at, 3000).iconsOnly, isFalse);
    expect(words.fitted(at, 300).iconsOnly, isTrue);

    final (m, _, _) = await pumpSkin(t, 'Retro Dark', size: const Size(1200, 700));
    final spin = t.getRect(find.byKey(const ValueKey<String>('win-spin')));
    final below = <String>{for (final r in m.view) if (find.byKey(ValueKey<String>('row:${r.key}')).evaluate().isEmpty) r.key};
    expect(below, isNotEmpty);
    var reached = 0;
    for (var i = 0; i < 40; i++) {
      await t.tapAt(Offset(spin.center.dx, spin.bottom - 3));
      await t.pump();
      await t.pump();
      final at = m.selected!.key;
      expect(find.byKey(ValueKey<String>('row:$at')).hitTestable(), findsOneWidget, reason: at);
      reached += below.contains(at) ? 1 : 0;
    }
    expect(reached, greaterThan(0));
    await settle(t);
  });
}
