import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/theme/tracker_scheme.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const String _sampleRes = '''
Scheme
{
  Colors
  {
    "ControlBG"     "24 32 44 210"
    "ListBG"        "14 18 26 230"
    "BorderBright"  "132 164 204 255"
    "BorderDark"    "12 16 24 255"
    "BaseText"      "224 236 248 255"
    "SelectionBG"   "44 102 172 255"
    "SelectedText"  "255 255 255 255"
  }
}
''';

void main() {
  tearDown(TrackerSchemeRegistry.clearUserSchemes);

  group('TrackerScheme YAML serialization & round-trip', () {
    test('round-trips all 20 built-in schemes through toYaml() / parseYaml() bit-for-bit', () {
      for (final s in TrackerSchemeRegistry.builtIn) {
        final yaml = s.toYaml();
        expect(yaml, contains('name: '));
        expect(yaml, contains('dark: ${s.isDark ? 'true' : 'false'}'));
        expect(yaml, contains('border_style: '));
        expect(yaml, contains('colors:'));
        final parsed = TrackerScheme.parseYaml(yaml);
        expect(parsed.name, s.name, reason: s.name);
        expect(parsed.isDark, s.isDark, reason: s.name);
        expect(parsed.borderStyle, s.borderStyle, reason: s.name);
        expect(parsed.backingColor, s.backingColor, reason: s.name);
        expect(parsed.colors.length, s.colors.length, reason: s.name);
        for (final e in s.colors.entries) {
          expect(parsed.colors[e.key], e.value, reason: '${s.name}.${e.key}');
        }
      }
    });

    test('parses #RRGGBBAA (alpha last), #RRGGBB, and rejects broken YAML', () {
      const yaml = '''
name: Night Glass
dark: true
border_style: wireframe1px
colors:
  ControlBG: "#1A1A1A98"
  ListBG: "#12131372"
  BorderBright: "#C8CCD4FF"
  BorderDark: "#343840"
  SelectionBG: "#205090C0"
  BaseText: "#E6E6E6FF"
''';
      final s = TrackerScheme.parseYaml(yaml);
      expect(s.name, 'Night Glass');
      expect(s.isDark, isTrue);
      expect(s.borderStyle, TrackerBorderStyle.wireframe1px);
      expect(s.lookupColor('ControlBG'), const Color(0x981A1A1A));
      expect(s.lookupColor('ListBG'), const Color(0x72121313));
      expect(s.lookupColor('BorderBright'), const Color(0xFFC8CCD4));
      expect(s.lookupColor('BorderDark'), const Color(0xFF343840));
      expect(s.lookupColor('SelectionBG'), const Color(0xC0205090));
      expect(TrackerScheme.formatHexRgba(const Color(0x981A1A1A)), '#1A1A1A98');

      expect(() => TrackerScheme.parseYaml('name: Empty\ncolors:\n'), throwsFormatException);
      expect(() => TrackerScheme.parseYaml('not yaml at all'), throwsFormatException);
    });

    test('imports both .yml and .res files into userDir/themes/ and reloads both on startup', () {
      final fs = plat.MemFs();
      const userDir = '/data/user';
      final srcScheme = TrackerSchemeRegistry.byName('Dark Glass')!.copyWith(name: 'Shared Glass');
      fs.write('/downloads/shared_glass.yml', utf8.encode(srcScheme.toYaml()));
      fs.write('/downloads/Tactical.res', utf8.encode(_sampleRes));

      final ui = UiSettings.memory();
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: fs, userDir: userDir);
      addTearDown(ctl.dispose);

      expect(ctl.importThemeFromPath('/downloads/shared_glass.yml'), isTrue);
      expect(ui.theme, 'Shared Glass');
      expect(fs.exists('/data/user/themes/shared_glass.yml'), isTrue);

      expect(ctl.importThemeFromPath('/downloads/Tactical.res'), isTrue);
      expect(ui.theme, 'Tactical');
      expect(fs.exists('/data/user/themes/Tactical.res'), isTrue);

      // Simulate restart: clear memory and reload both .yml and .res from disk.
      TrackerSchemeRegistry.clearUserSchemes();
      final count = TrackerSchemeRegistry.loadUserDir(fs, userDir);
      expect(count, 2);
      expect(TrackerSchemeRegistry.userSchemeNames, containsAll(<String>['Shared Glass', 'Tactical']));
      final reloaded = TrackerSchemeRegistry.byName('Shared Glass')!;
      expect(reloaded.borderStyle, srcScheme.borderStyle);
      expect(reloaded.lookupColor('ControlBG'), srcScheme.lookupColor('ControlBG'));
      expect(reloaded.lookupColor('ListBG'), srcScheme.lookupColor('ListBG'));
    });
  });

  group('Theme Editor dialog across reHLSW and 2003 skins', () {
    Future<(UiSettings, SettingsController, plat.MemFs)> pumpSettings(
      WidgetTester t, {
      required String skin,
      String theme = 'Dark Grey',
    }) async {
      final fs = plat.MemFs();
      final ui = UiSettings.memory()
        ..setSkin(skin)
        ..setTheme(theme);
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: fs, userDir: '/user');
      addTearDown(ctl.dispose);
      await t.binding.setSurfaceSize(const Size(900, 760));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final size = skin == '2003' ? SettingsWindow.size2003 : SettingsWindow.defaultSize;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Skin(
            ui: ui,
            child: Overlay(
              key: ValueKey<String>('overlay:$skin:$theme'),
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Center(
                    child: SizedBox(
                      width: size.width,
                      height: size.height,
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
      return (ui, ctl, fs);
    }

    for (final skin in const <String>['reHLSW', '2003']) {
      testWidgets('opens from Settings -> Interface on $skin, live-edits roles & border style, Cancel reverts cleanly', (t) async {
        final (ui, _, _) = await pumpSettings(t, skin: skin, theme: 'Dark Grey');
        final initialFrame = ui.colors.frame;
        final initialEdge = ui.colors.edge;
        final initialSel = ui.colors.selection;

        await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('dialog:theme-editor')), findsOneWidget);

        // 1. Edit ControlBG color via Hex + lower Opacity slider -> live update immediately.
        await t.enterText(find.byKey(const ValueKey<String>('theme-ed:hex')), '#223344');
        await t.pumpAndSettle();
        final alphaRect = t.getRect(find.byKey(const ValueKey<String>('theme-ed:alpha')));
        await t.tapAt(Offset(alphaRect.left + 6 + (alphaRect.width - 12) * 0.35, alphaRect.center.dy));
        await t.pumpAndSettle();
        expect(ui.colors.frame, isNot(initialFrame));
        final liveAlpha = (ui.colors.frame.toARGB32() >>> 24) & 0xFF;
        expect(liveAlpha, lessThan(180));
        expect(liveAlpha, greaterThan(35));

        // 2. Edit BorderBright + switch Border style to 1px Wireframe -> live update immediately.
        await t.tap(find.byKey(const ValueKey<String>('theme-ed:role:BorderBright')));
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const ValueKey<String>('theme-ed:hex')), '#D0E0F0');
        await t.pumpAndSettle();
        await t.tapAt(t.getCenter(find.byKey(const ValueKey<String>('seg:1px Wireframe'))));
        await t.pumpAndSettle();
        expect(ui.previewScheme?.borderStyle, TrackerBorderStyle.wireframe1px);
        if (skin == 'reHLSW') {
          expect(ui.colors.edge, const Color(0xFFD0E0F0));
        } else {
          expect(ui.colors.role('frame/light'), const Color(0xFFD0E0F0));
        }

        // 3. Edit SelectionBG -> live update immediately.
        await t.tap(find.byKey(const ValueKey<String>('theme-ed:role:SelectionBG')));
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const ValueKey<String>('theme-ed:hex')), '#1A5A9A');
        await t.pumpAndSettle();
        expect(ui.colors.selection, isNot(initialSel));

        // 4. Cancel reverts every live edit back to Dark Grey cleanly.
        await t.tap(find.byKey(const ValueKey<String>('theme-ed:cancel')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('dialog:theme-editor')), findsNothing);
        expect(ui.previewScheme, isNull);
        expect(ui.theme, 'Dark Grey');
        expect(ui.colors.frame, initialFrame);
        expect(ui.colors.edge, initialEdge);
        expect(ui.colors.selection, initialSel);
      });
    }

    testWidgets('Save as .yml writes data/user/themes/<slug>.yml, survives reload with exact RGBA & border style, and Delete removes it', (t) async {
      final (ui, ctl, fs) = await pumpSettings(t, skin: 'reHLSW', theme: 'Dark Grey');

      await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
      await t.pumpAndSettle();

      // Edit ControlBG to #1E2832 with translucent alpha, BorderBright to #B0C4DE, BorderStyle to wireframe1px.
      await t.enterText(find.byKey(const ValueKey<String>('theme-ed:hex')), '#1E283280');
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey<String>('theme-ed:role:BorderBright')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey<String>('theme-ed:hex')), '#B0C4DE');
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey<String>('seg:1px Wireframe')));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey<String>('theme-ed:name')), 'Steel Glass');
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey<String>('theme-ed:save-yml')));
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('dialog:theme-editor')), findsNothing);
      expect(ui.theme, 'Steel Glass');
      expect(fs.exists('/user/themes/steel_glass.yml'), isTrue);
      expect(ctl.note, 'Saved theme: Steel Glass');

      // Reload registry from disk and verify exact round-trip fidelity.
      TrackerSchemeRegistry.clearUserSchemes();
      expect(TrackerSchemeRegistry.loadUserDir(fs, '/user'), 1);
      final reloaded = TrackerSchemeRegistry.byName('Steel Glass')!;
      expect(reloaded.borderStyle, TrackerBorderStyle.wireframe1px);
      expect(reloaded.lookupColor('ControlBG'), const Color(0x801E2832));
      expect(reloaded.lookupColor('BorderBright'), const Color(0xFFB0C4DE));

      // Re-open Theme Editor on the user-saved theme -> Delete button appears and removes it cleanly.
      await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('theme-ed:delete')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('theme-ed:delete')));
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey<String>('dialog:theme-editor')), findsNothing);
      expect(fs.exists('/user/themes/steel_glass.yml'), isFalse);
      expect(TrackerSchemeRegistry.hasUserScheme('Steel Glass'), isFalse);
      expect(ui.theme, 'reHLSW Bright');
    });

    testWidgets('Apply persists custom scheme in settings.json across restarts and Reset restores base theme', (t) async {
      final (ui, _, _) = await pumpSettings(t, skin: 'reHLSW', theme: 'Dark Grey');

      await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey<String>('theme-ed:hex')), '#242A36A0');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('theme-ed:apply')));
      await t.pumpAndSettle();

      expect(ui.theme, UiSettings.custom);
      expect(ui.settings.get('ui.theme.custom'), isNotEmpty);
      expect(ui.colors.frame, const Color(0xA0242A36));

      // Simulate restart from the same settings.json payload.
      final restarted = UiSettings(plat.Settings.fromJson(ui.settings.toJson()));
      expect(restarted.theme, UiSettings.custom);
      expect(restarted.colors.frame, const Color(0xA0242A36));

      // Unobtrusive Reset button appears in Settings -> Interface and restores Dark Grey cleanly.
      expect(find.byKey(const ValueKey<String>('settings:colour-reset')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey<String>('settings:colour-reset')));
      await t.pumpAndSettle();
      expect(ui.theme, 'Dark Grey');
      expect(ui.settings.get('ui.theme.custom'), isEmpty);
    });

    testWidgets('Master Opacity slider makes an opaque theme translucent while keeping text opaque, persists on Save as .yml, and reverts on Cancel', (t) async {
      final (ui, _, fs) = await pumpSettings(t, skin: 'reHLSW', theme: 'Dark Grey');
      expect(ui.colors.frame.a, 1.0);
      expect(ui.colors.list.a, 1.0);

      // 1. Open Theme Editor, drag master Opacity slider down -> ControlBG and ListBG turn translucent while BaseText stays opaque.
      await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
      await t.pumpAndSettle();
      final masterFinder = find.byKey(const ValueKey<String>('theme-ed:master-opacity'));
      expect(masterFinder, findsOneWidget);
      final rect = t.getRect(masterFinder);
      await t.tapAt(Offset(rect.left + 6 + (rect.width - 12) * 0.45, rect.center.dy));
      await t.pumpAndSettle();

      final draft = ui.previewScheme!;
      expect(draft.lookupColor('ControlBG')!.a, lessThan(0.75));
      expect(draft.lookupColor('ControlBG')!.a, greaterThan(0.40));
      expect(draft.lookupColor('ListBG')!.a, lessThan(0.75));
      expect(draft.lookupColor('ListBG')!.a, greaterThan(0.40));
      expect(draft.lookupColor('BaseText')!.a, 1.0);
      expect(draft.lookupColor('BorderBright')!.a, 1.0);
      expect(ui.colors.frame.a, lessThan(0.75));
      expect(ui.colors.list.a, lessThan(0.75));
      expect(ui.colors.text.a, 1.0);

      // 2. Cancel reverts all surfaces back to 100% opaque Dark Grey.
      await t.tap(find.byKey(const ValueKey<String>('theme-ed:cancel')));
      await t.pumpAndSettle();
      expect(ui.previewScheme, isNull);
      expect(ui.theme, 'Dark Grey');
      expect(ui.colors.frame.a, 1.0);
      expect(ui.colors.list.a, 1.0);

      // 3. Re-open, lower master Opacity slider, Save as .yml, and verify exact persistence on disk reload.
      await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
      await t.pumpAndSettle();
      final rect2 = t.getRect(masterFinder);
      await t.tapAt(Offset(rect2.left + 6 + (rect2.width - 12) * 0.50, rect2.center.dy));
      await t.pumpAndSettle();
      final expectedCtrl = ui.previewScheme!.lookupColor('ControlBG')!;
      final expectedList = ui.previewScheme!.lookupColor('ListBG')!;
      expect(expectedCtrl.a, lessThan(0.80));
      expect(expectedList.a, lessThan(0.80));

      await t.enterText(find.byKey(const ValueKey<String>('theme-ed:name')), 'Frosted Dark Grey');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('theme-ed:save-yml')));
      await t.pumpAndSettle();

      expect(ui.theme, 'Frosted Dark Grey');
      expect(fs.exists('/user/themes/frosted_dark_grey.yml'), isTrue);
      TrackerSchemeRegistry.clearUserSchemes();
      expect(TrackerSchemeRegistry.loadUserDir(fs, '/user'), 1);
      final reloaded = TrackerSchemeRegistry.byName('Frosted Dark Grey')!;
      expect(reloaded.lookupColor('ControlBG'), expectedCtrl);
      expect(reloaded.lookupColor('ListBG'), expectedList);
      expect(reloaded.lookupColor('BaseText')!.a, 1.0);
    });

    testWidgets('Master Hue and Brightness sliders shift all roles live, persist on Apply/Save, and revert on Cancel', (t) async {
      final (ui, _, fs) = await pumpSettings(t, skin: 'reHLSW', theme: 'Moss');
      final initialFrame = ui.colors.frame;
      final initialSel = ui.colors.selection;

      await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
      await t.pumpAndSettle();

      final hueFinder = find.byKey(const ValueKey<String>('theme-ed:master-hue'));
      final brightFinder = find.byKey(const ValueKey<String>('theme-ed:master-brightness'));
      final opacityFinder = find.byKey(const ValueKey<String>('theme-ed:master-opacity'));
      expect(hueFinder, findsOneWidget);
      expect(brightFinder, findsOneWidget);
      expect(opacityFinder, findsOneWidget);

      // Master sliders sit below the de_dust2 preview box in the bottom-right column.
      final previewRect = t.getRect(find.byKey(const ValueKey<String>('theme-ed:preview-box')));
      final hueRect = t.getRect(hueFinder);
      final brightRect = t.getRect(brightFinder);
      final opacityRect = t.getRect(opacityFinder);
      expect(hueRect.top, greaterThan(previewRect.bottom));
      expect(brightRect.top, greaterThan(hueRect.top));
      expect(opacityRect.top, greaterThan(brightRect.top));

      final baseScheme = ui.activeEditableScheme();
      final baseCtrl = baseScheme.lookupColor('ControlBG')!;
      final baseBright = baseScheme.lookupColor('BorderBright')!;
      final baseDark = baseScheme.lookupColor('BorderDark')!;
      final baseSel = baseScheme.lookupColor('SelectionBG')!;

      // 1. Shift Master Hue (+90 deg) and Master Brightness (+15%).
      await t.tapAt(Offset(hueRect.left + 6 + (hueRect.width - 12) * 0.75, hueRect.center.dy));
      await t.pumpAndSettle();
      await t.tapAt(Offset(brightRect.left + 6 + (brightRect.width - 12) * 0.75, brightRect.center.dy));
      await t.pumpAndSettle();

      final shifted = ui.previewScheme!;
      expect(shifted.lookupColor('ControlBG'), isNot(baseCtrl));
      expect(shifted.lookupColor('BorderBright'), isNot(baseBright));
      expect(shifted.lookupColor('BorderDark'), isNot(baseDark));
      expect(shifted.lookupColor('SelectionBG'), isNot(baseSel));
      expect(ui.colors.frame, isNot(initialFrame));
      expect(ui.colors.selection, isNot(initialSel));

      // 2. Cancel reverts every live master edit back to Moss cleanly.
      await t.tap(find.byKey(const ValueKey<String>('theme-ed:cancel')));
      await t.pumpAndSettle();
      expect(ui.previewScheme, isNull);
      expect(ui.theme, 'Moss');
      expect(ui.colors.frame, initialFrame);
      expect(ui.colors.selection, initialSel);

      // 3. Re-open, shift Master Hue + Brightness + Opacity, Save as .yml, and verify exact persistence.
      await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
      await t.pumpAndSettle();
      final h2 = t.getRect(hueFinder);
      final b2 = t.getRect(brightFinder);
      final o2 = t.getRect(opacityFinder);
      await t.tapAt(Offset(h2.left + 6 + (h2.width - 12) * 0.25, h2.center.dy));
      await t.pumpAndSettle();
      await t.tapAt(Offset(b2.left + 6 + (b2.width - 12) * 0.30, b2.center.dy));
      await t.pumpAndSettle();
      await t.tapAt(Offset(o2.left + 6 + (o2.width - 12) * 0.60, o2.center.dy));
      await t.pumpAndSettle();

      final savedDraft = ui.previewScheme!;
      expect(savedDraft.lookupColor('ControlBG'), isNot(baseCtrl));
      expect(savedDraft.lookupColor('BorderBright'), isNot(baseBright));
      expect(savedDraft.lookupColor('BorderDark'), isNot(baseDark));
      expect(savedDraft.lookupColor('SelectionBG'), isNot(baseSel));
      expect(savedDraft.lookupColor('ControlBG')!.a, lessThan(0.85));

      await t.enterText(find.byKey(const ValueKey<String>('theme-ed:name')), 'Master Shifted Moss');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('theme-ed:save-yml')));
      await t.pumpAndSettle();

      expect(ui.theme, 'Master Shifted Moss');
      expect(fs.exists('/user/themes/master_shifted_moss.yml'), isTrue);
      TrackerSchemeRegistry.clearUserSchemes();
      expect(TrackerSchemeRegistry.loadUserDir(fs, '/user'), 1);
      final reloaded = TrackerSchemeRegistry.byName('Master Shifted Moss')!;
      expect(reloaded.lookupColor('ControlBG'), savedDraft.lookupColor('ControlBG'));
      expect(reloaded.lookupColor('BorderBright'), savedDraft.lookupColor('BorderBright'));
      expect(reloaded.lookupColor('BorderDark'), savedDraft.lookupColor('BorderDark'));
      expect(reloaded.lookupColor('SelectionBG'), savedDraft.lookupColor('SelectionBG'));

      // 4. Re-open, shift Master Hue, Apply persists under Custom.
      await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
      await t.pumpAndSettle();
      final h3 = t.getRect(hueFinder);
      await t.tapAt(Offset(h3.left + 6 + (h3.width - 12) * 0.80, h3.center.dy));
      await t.pumpAndSettle();
      final appliedCtrl = ui.previewScheme!.lookupColor('ControlBG')!;
      await t.tap(find.byKey(const ValueKey<String>('theme-ed:apply')));
      await t.pumpAndSettle();
      expect(ui.theme, UiSettings.custom);
      expect(ui.customScheme!.lookupColor('ControlBG'), appliedCtrl);
    });

    testWidgets('3D Bevel, 1px Wireframe, and Subtle are visibly distinct on light and dark themes across reHLSW and 2003', (t) async {
      for (final (skin, theme) in const <(String, String)>[
        ('reHLSW', 'reHLSW Bright'),
        ('reHLSW', 'Dark Grey'),
        ('2003', 'Dark Grey'),
      ]) {
        final (ui, _, _) = await pumpSettings(t, skin: skin, theme: theme);
        await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
        await t.pumpAndSettle();

        // Subtle
        await t.tapAt(t.getCenter(find.byKey(const ValueKey<String>('seg:Subtle'))));
        await t.pumpAndSettle();
        final subtleColors = ui.colors;
        final subtlePreview = t.widget<Container>(find.byKey(const ValueKey<String>('theme-ed:preview-box'))).decoration! as BoxDecoration;

        // 1px Wireframe
        await t.tapAt(t.getCenter(find.byKey(const ValueKey<String>('seg:1px Wireframe'))));
        await t.pumpAndSettle();
        final wireColors = ui.colors;
        final wirePreview = t.widget<Container>(find.byKey(const ValueKey<String>('theme-ed:preview-box'))).decoration! as BoxDecoration;

        // 3D Bevel
        await t.tapAt(t.getCenter(find.byKey(const ValueKey<String>('seg:3D Bevel'))));
        await t.pumpAndSettle();
        final bevelColors = ui.colors;
        final bevelPreview = t.widget<Container>(find.byKey(const ValueKey<String>('theme-ed:preview-box'))).decoration! as BoxDecoration;

        // Preview box borders are genuinely distinct across all 3 modes.
        final bevelBorder = bevelPreview.border! as Border;
        expect(bevelBorder.top.color, isNot(bevelBorder.bottom.color), reason: '$skin $theme bevel3d two-tone');
        final wireBorder = wirePreview.border! as Border;
        expect(wireBorder.top.color, wireBorder.bottom.color, reason: '$skin $theme wireframe uniform');
        final subtleBorder = subtlePreview.border! as Border;
        expect(subtleBorder.top.color, subtleBorder.bottom.color, reason: '$skin $theme subtle uniform');
        expect(wireBorder.top.color, isNot(subtleBorder.top.color), reason: '$skin $theme wireframe vs subtle distinct');
        expect(bevelBorder.top.color, isNot(subtleBorder.top.color), reason: '$skin $theme bevel vs subtle distinct');

        if (skin == 'reHLSW') {
          expect(bevelColors.etchLight, isNot(bevelColors.etchDark), reason: '$theme bevel light != dark');
          expect(wireColors.edge, isNot(subtleColors.edge), reason: '$theme wire edge != subtle edge');
          expect(bevelColors.separator, isNot(subtleColors.separator), reason: '$theme bevel sep != subtle sep');
        } else {
          expect(bevelColors.role('frame/light'), isNot(bevelColors.role('frame/dark')), reason: '2003 bevel two-tone');
          expect(wireColors.role('frame/light'), wireColors.role('frame/dark'), reason: '2003 wireframe uniform');
          expect(subtleColors.role('frame/light'), subtleColors.role('frame/dark'), reason: '2003 subtle uniform');
          expect(wireColors.role('frame/light'), isNot(subtleColors.role('frame/light')), reason: '2003 wire != subtle');
        }

        await t.tap(find.byKey(const ValueKey<String>('theme-ed:cancel')));
        await t.pumpAndSettle();
      }
    });
  });
}
