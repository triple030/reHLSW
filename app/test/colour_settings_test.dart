import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/theme/shadows.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/slider.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  group('UiSettings colours (13 S77 to S84)', () {
    test('13 S78a a saved removed preset reads as the default theme of its skin; a removed base as reHLSW Dark; Custom values stay', () {
      for (final (skin, want) in <(String, String)>[('reHLSW', 'reHLSW Bright'), ('reHLSW Retro', 'Retro Dark'), ('2003', '2003 Original')]) {
        for (final gone in <String>['GitHub Dark', 'Dracula', 'Solarized Dark', 'Catppuccin Latte']) {
          final s = plat.Settings()
            ..set('ui.skin', skin)
            ..set('ui.theme', gone);
          expect(UiSettings(s).theme, want, reason: '$skin $gone');
          expect(UiSettings(s).themeNames, isNot(contains(gone)));
        }
      }
      final s = plat.Settings()
        ..set('ui.skin', 'reHLSW')
        ..set('ui.theme', 'Custom')
        ..set('ui.colour.base', 'Dracula')
        ..set('ui.colour.hue', '100');
      final ui = UiSettings(s);
      expect(ui.colourBase.name, 'reHLSW Dark');
      expect(ui.colourValues.hue, 100);
    });

    test('each active skin exposes its default themes, all 20 curated themes, then Custom (S77)', () {
      final ui = UiSettings.memory();
      expect(ui.themeNames, <String>['reHLSW Bright', 'reHLSW Dark', for (final p in ColourModel.presets) p.name, 'Custom']);
      expect(ui.themeNames.length, 23);

      ui.setSkin('reHLSW Retro');
      expect(ui.themeNames, <String>['Retro Bright', 'Retro Dark', for (final p in ColourModel.presets) p.name, 'Custom']);
      expect(ui.themeNames.length, 23);

      ui.setSkin('2003');
      expect(ui.themeNames, <String>['2003 Original', for (final p in ColourModel.presets) p.name, 'Custom']);
      expect(ui.themeNames.length, 22);
    });

    test('switching skins preserves a shared curated theme and resets skin-specific defaults', () {
      final ui = UiSettings.memory()..setTheme('Noir Glass');
      expect((ui.skin, ui.theme), ('reHLSW', 'Noir Glass'));
      ui.setSkin('2003');
      expect((ui.skin, ui.theme), ('2003', 'Noir Glass'));
      expect(ui.colors.kit?.classic, '2003');
      ui.setSkin('reHLSW Retro');
      expect((ui.skin, ui.theme), ('reHLSW Retro', 'Noir Glass'));
      expect(ui.oneWindow, isTrue);
      ui.setSkin('reHLSW');
      expect((ui.skin, ui.theme), ('reHLSW', 'Noir Glass'));

      ui.setTheme('reHLSW Dark');
      ui.setSkin('2003');
      expect((ui.skin, ui.theme), ('2003', '2003 Original'));
    });

    test('all 20 curated themes respond to OKLCH sliders and Reset on all 3 skins', () {
      for (final skin in const <String>['reHLSW', 'reHLSW Retro', '2003']) {
        for (final preset in ColourModel.presets) {
          final ui = UiSettings.memory()
            ..setSkin(skin)
            ..setTheme(preset.name);
          expect(ui.theme, preset.name);
          expect(ui.colourBase.name, preset.name);
          expect(ui.coloursAtBase, isTrue);
          final baseColors = ui.colors;
          ui.setColourValues(
            ui.colourValues.copyWith(
              hue: (preset.values.hue + 60) % 360,
              intensity: (preset.values.intensity + 0.35).clamp(0.0, 1.0),
              brightness: (preset.values.brightness + (preset.values.brightness < ColourModel.darkBelow ? 0.06 : -0.06)).clamp(0.0, 1.0),
            ),
          );
          expect(ui.theme, 'Custom');
          expect(ui.colourBase.name, preset.name);
          expect(ui.coloursAtBase, isFalse);
          expect(
            ui.colors.list != baseColors.list ||
                ui.colors.selection != baseColors.selection ||
                ui.colors.frame != baseColors.frame ||
                ui.colors.accent != baseColors.accent,
            isTrue,
            reason: '$skin / ${preset.name}',
          );
          ui.resetColours();
          expect(ui.theme, preset.name);
          expect(ui.coloursAtBase, isTrue);
          expect(ui.colors.list, baseColors.list);
          expect(ui.colors.content, baseColors.content);
          expect(ui.colors.accent, baseColors.accent);
        }
      }
    });

    test('reHLSW Dark and Bright keep the designed colours', () {
      final ui = UiSettings.memory();
      expect(ui.colors, same(RehlswColors.dark));
      ui.setTheme('reHLSW Bright');
      expect(ui.colors, same(RehlswColors.bright));
      expect(ui.bright, isTrue);
      expect(ui.colourBase.name, 'reHLSW Bright');
    });

    test('a preset sets the sliders and the base; colours from the model (S80)', () {
      final ui = UiSettings.memory();
      ui.setTheme('Gruvbox');
      expect(ui.theme, 'Gruvbox');
      expect(ui.settings.get('ui.theme'), 'Gruvbox');
      expect(ui.settings.get('ui.colour.base'), 'Gruvbox');
      final gruvbox = ColourModel.byName('Gruvbox')!;
      expect(ui.colourValues.hue, gruvbox.values.hue);
      expect(ui.colors.name, 'Gruvbox');
      expect(ui.colors.list, ColourModel.colours(gruvbox.values, gruvbox).list);
      expect(ui.bright, isFalse);
      expect(ui.coloursAtBase, isTrue);
      // the same instance while nothing changes (no needless rebuilds)
      expect(ui.colors, same(ui.colors));
      ui.setTheme('Paper');
      expect(ui.bright, isTrue);
    });

    test('moving a slider makes Custom, keeps the base; Reset returns (S80)', () {
      final ui = UiSettings.memory()..setTheme('Gruvbox');
      final gruvbox = ColourModel.byName('Gruvbox')!;
      var notes = 0;
      ui.addListener(() => notes++);
      ui.setColourValues(ui.colourValues.copyWith(hue: 160));
      expect(notes, 1);
      expect(ui.theme, 'Custom');
      expect(ui.colourBase.name, 'Gruvbox');
      expect(ui.coloursAtBase, isFalse);
      expect(ui.colourValues.hue, 160);
      expect(ui.colourValues.brightness, closeTo(gruvbox.values.brightness, 1e-4));
      expect(double.parse(ui.settings.get('ui.colour.hue')), 160);
      expect(ui.colors.name, 'Custom');
      expect(ui.colors.list, ColourModel.colours(ui.colourValues, gruvbox).list);
      ui.resetColours();
      expect(ui.theme, 'Gruvbox');
      expect(ui.coloursAtBase, isTrue);
      expect(ui.colourValues.hue, gruvbox.values.hue);
    });

    test('Custom picked again in the combo brings the kept values back', () {
      final ui = UiSettings.memory()..setTheme('Gruvbox');
      ui.setColourValues(ui.colourValues.copyWith(brightness: 0.2));
      ui.setTheme('Paper');
      expect(ui.colourValues.brightness, greaterThan(ColourModel.darkBelow));
      ui.setTheme('Custom');
      expect(ui.theme, 'Custom');
      expect(ui.colourValues.brightness, closeTo(0.2, 1e-6));
      expect(ui.colourBase.name, 'Paper');
    });

    test('read bounds: clamped, not a number is the base value, unknown base is reHLSW Dark (S84)', () {
      final s = plat.Settings()
        ..set('ui.skin', 'reHLSW')
        ..set('ui.theme', 'Custom')
        ..set('ui.colour.base', 'Gruvbox')
        ..set('ui.colour.hue', '999')
        ..set('ui.colour.brightness', '-5')
        ..set('ui.colour.intensity', 'abc')
        ..set('ui.colour.buttons', 'NaN');
      final ui = UiSettings(s);
      final gruvbox = ColourModel.byName('Gruvbox')!;
      expect(ui.colourValues.hue, 360);
      expect(ui.colourValues.brightness, 0);
      expect(ui.colourValues.intensity, closeTo(gruvbox.values.intensity, 1e-9));
      expect(ui.colourValues.buttons, gruvbox.values.buttons);
      s.set('ui.colour.base', 'Nope');
      expect(ui.colourBase.name, 'reHLSW Dark');
      s
        ..set('ui.skin', 'Tiger')
        ..set('ui.theme', 'Gruvbox Dark');
      expect(ui.theme, 'Gruvbox', reason: 'S85d: legacy Gruvbox Dark maps to Gruvbox');
    });
  });

  group('Settings > Interface theme actions & SkinSlider', () {
    Future<(UiSettings, SettingsController)> pump(WidgetTester t, {String theme = 'Gruvbox'}) async {
      final ui = UiSettings.memory()..setTheme(theme);
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
      addTearDown(ctl.dispose);
      await t.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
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
      await t.pumpAndSettle();
      return (ui, ctl);
    }

    testWidgets('window 580 x 560; Customize theme... and Import... replace inline sliders, Reset appears on custom edit', (t) async {
      expect(SettingsWindow.defaultSize, const Size(580, 560));
      final (ui, _) = await pump(t);
      expect(find.byKey(const ValueKey<String>('settings:theme-customize')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings:theme-import')), findsOneWidget);
      for (final id in const <String>['hue', 'brightness', 'intensity', 'buttons', 'opacity']) {
        expect(find.byKey(ValueKey<String>('settings:colour:$id')), findsNothing);
      }
      expect(find.byKey(const ValueKey<String>('settings:colour-reset')), findsNothing);

      // Custom edit exposes the unobtrusive Reset action, which restores the base preset cleanly.
      ui.setColourValues(ui.colourValues.copyWith(hue: 180));
      await t.pumpAndSettle();
      expect(ui.theme, 'Custom');
      expect(find.byKey(const ValueKey<String>('settings:colour-reset')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('settings:colour-reset')));
      await t.pumpAndSettle();
      expect(ui.theme, 'Gruvbox');
      expect(find.byKey(const ValueKey<String>('settings:colour-reset')), findsNothing);
    });

    testWidgets('SkinSlider drag moves the knob; arrows step 1, Page keys 10, Home and End the ends', (t) async {
      var val = 0.41;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: StatefulBuilder(
              builder: (context, setState) => Center(
                child: SizedBox(
                  width: 160,
                  child: SkinSlider(
                    key: const ValueKey<String>('slider:keys'),
                    value: val,
                    step: 0.01,
                    onChanged: (v) => setState(() => val = v),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final r = t.getRect(find.byKey(const ValueKey<String>('slider:keys')));
      final knob = Offset(r.left + 6 + (r.width - 12) * 0.41, r.center.dy);
      await t.dragFrom(knob, Offset((r.width - 12) * 0.2, 0));
      await t.pumpAndSettle();
      expect(val, closeTo(0.61, 0.02));
      final at = val;
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(val, closeTo(at + 0.01, 1e-9));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(val, closeTo(at - 0.01, 1e-9));
      await t.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await t.pumpAndSettle();
      expect(val, closeTo(at + 0.09, 1e-9));
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pumpAndSettle();
      expect(val, 1);
      await t.sendKeyEvent(LogicalKeyboardKey.home);
      await t.pumpAndSettle();
      expect(val, 0);
    });

    testWidgets('knob states: Rest 12 px, Hover 14 px, Pressed 14 px darker, Focus ring; Disabled at 50 %', (t) async {
      var val = 0.4;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: StatefulBuilder(
              builder: (context, setState) => Center(
                child: SizedBox(
                  width: 160,
                  child: SkinSlider(
                    key: const ValueKey<String>('slider:states'),
                    value: val,
                    step: 0.01,
                    onChanged: (v) => setState(() => val = v),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final target = find.byKey(const ValueKey<String>('slider:states'));
      SliderPainter look() =>
          t.widget<CustomPaint>(find.descendant(of: target, matching: find.byKey(const ValueKey<String>('slider:paint')))).painter! as SliderPainter;
      expect(look().state, SliderState.rest);
      final r = t.getRect(target);
      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(g.removePointer);
      await g.addPointer(location: Offset.zero);
      await g.moveTo(r.center);
      await t.pump();
      expect(look().state, SliderState.hover);
      expect(look().knob, 14);
      await g.down(r.center);
      await t.pump();
      expect(look().state, SliderState.pressed);
      await g.up();
      await t.pump();
      await g.moveTo(Offset.zero);
      await t.pump();
      // a click focuses the slider; the ring shows for keyboard focus
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(look().state, SliderState.focus);
      expect(look().knob, 12);

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: const Center(child: SizedBox(width: 160, child: SkinSlider(value: 0.3, onChanged: null, key: ValueKey<String>('off')))),
          ),
        ),
      );
      expect(t.widget<Opacity>(find.descendant(of: find.byKey(const ValueKey<String>('off')), matching: find.byType(Opacity))).opacity, 0.5);
    });

    test('window shadows stay tight (blurRadius <= 16) to avoid wide 8-bit banding', () {
      for (final c in <RehlswColors>[RehlswColors.dark, RehlswColors.bright]) {
        for (final s in windowShadows(c)) {
          expect(s.blurRadius, lessThanOrEqualTo(16));
        }
      }
    });

    testWidgets('SkinSlider coalesces rapid pointer moves within a single frame and flushes final value on up', (t) async {
      final calls = <double>[];
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Center(
              child: SizedBox(
                width: 212,
                child: SkinSlider(key: const ValueKey<String>('drag-test'), value: 0.1, onChanged: calls.add),
              ),
            ),
          ),
        ),
      );
      final r = t.getRect(find.byKey(const ValueKey<String>('drag-test')));
      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(g.removePointer);
      await g.down(Offset(r.left + 6 + 20, r.center.dy));
      final afterDown = calls.length;
      // Burst of 20 pointer moves without a frame boundary between them.
      for (var i = 1; i <= 20; i++) {
        await g.moveTo(Offset(r.left + 6 + 20 + i * 7.0, r.center.dy));
      }
      expect(calls.length - afterDown, lessThanOrEqualTo(1), reason: 'coalesced to at most one update per frame');
      await g.up();
      await t.pump();
      expect(calls.last, closeTo(0.8, 0.02));
    });
  });
}
