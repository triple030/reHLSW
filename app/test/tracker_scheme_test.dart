import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/theme/shadows.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/theme/tracker_scheme.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const String _mscRes = '''
// msc VGUI2 glass TrackerScheme
Scheme
{
  Colors
  {
    "ControlBG"       "8 9 12 210"
    "ControlDarkBG"   "0 0 0 230"
    "BorderBright"    "236 236 236 255"
    "BorderDark"      "110 110 110 255"
    "BaseText"        "196 220 255 255"
    "BrightBaseText"  "255 255 255 255"
    "Selection"       "26 78 137 255"
  }
  BaseSettings
  {
    "Frame.BgColor"             "ControlBG"
    "ListPanel.BgColor"         "ControlDarkBG"
    "ListPanel.SelectedBgColor" "Selection"
    "Border.Bright"             "BorderBright"
    "Border.Dark"               "BorderDark"
  }
}
''';

const String _nnkRes = '''
"Scheme"
{
  "Colors"
  {
    "SteelChrome"  "48 78 112 240"
    "DeepWell"     "22 26 34 245"
    "SteelLight"   "121 156 194 255"
    "SteelDark"    "13 16 22 255"
    "Vermilion"    "184 58 20 255"
    "Ink"          "230 239 248 255"
  }
  "BaseSettings"
  {
    "Frame.BgColor"       "SteelChrome"
    "ListPanel.BgColor"   "DeepWell"
    "Border.Bright"       "SteelLight"
    "Border.Dark"         "SteelDark"
    "Button.ArmedBgColor" "Vermilion"
    "Label.TextColor"     "Ink"
  }
}
''';

const String _svencoopRes = r'''
/* Sven Co-op style ClientScheme.res with platform tags */
Scheme
{
  Colors
  {
    "SlateBg"     "46 51 66 235" [$WIN32]
    "SlateDark"   "29 32 43 245" [!$OSX]
    "SlateBorder" "120 126 153 255"
    "IceInk"      "216 232 248 255"
  }
  BaseSettings
  {
    "Frame.BgColor"       "SlateBg"
    "TextEntry.BgColor"   "SlateDark"
    "Border.Bright"       "SlateBorder"
    "Border.Dark"         "20 23 32 255"
    "Label.TextColor"     "IceInk"
  }
}
''';

const String _valveRes = '''
Scheme
{
  Colors
  {
    "ControlBG"     "76 88 68 255"
    "ControlDarkBG" "62 70 55 255"
    "BorderBright"  "136 145 128 255"
    "BorderDark"    "40 46 34 255"
    "BaseText"      "216 222 211 255"
    "BrightBaseText" "255 255 255 255"
    "Gold"          "196 181 80 255"
  }
  BaseSettings
  {
    "Frame.BgColor"           "ControlBG"
    "ListPanel.BgColor"       "ControlDarkBG"
    "Border.Bright"           "BorderBright"
    "Border.Dark"             "BorderDark"
    "Button.ArmedTextColor"   "Gold"
  }
}
''';

const String _cstrikeRes = '''
Scheme
{
  Colors
  {
    "HudBg"      "18 15 10 225"
    "HudDark"    "8 7 5 240"
    "AmberLine"  "200 128 16 255"
    "AmberText"  "255 184 32 255"
  }
  BaseSettings
  {
    "Frame.BgColor"     "HudBg"
    "ListPanel.BgColor" "HudDark"
    "Border.Bright"     "AmberLine"
    "Border.Dark"       "AmberLine"
    "Label.TextColor"   "AmberText"
  }
  Borders
  {
    "BaseBorder"
    {
      "Left"  { "1" { "color" "AmberLine" } }
      "Right" { "1" { "color" "AmberLine" } }
    }
  }
}
''';

const String _lowContrastRes = '''
Scheme
{
  Colors
  {
    "ControlBG"     "30 30 35 255"
    "ControlDarkBG" "20 20 25 255"
    "BaseText"      "40 40 45 255"
    "DimBaseText"   "36 36 42 255"
    "SelectionBG"   "25 25 30 255"
  }
}
''';

void main() {
  tearDown(TrackerSchemeRegistry.clearUserSchemes);

  group('Valve TrackerScheme.res / ClientScheme.res parser', () {
    test('parses msc, nnk, svencoop, valve, and cstrike .res formats with RGBA alpha and border styles', () {
      final msc = TrackerScheme.parseRes(_mscRes, fallbackName: 'MSC Glass');
      expect(msc.name, 'MSC Glass');
      expect(msc.isDark, isTrue);
      expect(msc.hasTranslucentSurfaces, isTrue);
      expect((msc.lookupColor('ControlBG')!.toARGB32() >>> 24) & 0xFF, 210);
      expect((msc.lookupColor('ListBG')!.toARGB32() >>> 24) & 0xFF, 230);
      expect(msc.lookupColor('SelectionBG'), const Color(0xFF1A4E89));

      final nnk = TrackerScheme.parseRes(_nnkRes, fallbackName: 'NNK Tactical');
      expect(nnk.isDark, isTrue);
      expect(nnk.borderStyle, TrackerBorderStyle.bevel3d);
      expect(nnk.lookupColor('WindowBG'), const Color(0xF0304E70));
      expect(nnk.lookupColor('ListBG'), const Color(0xF5161A22));
      expect(nnk.lookupColor('ButtonArmedBgColor'), const Color(0xFFB83A14));

      final sven = TrackerScheme.parseRes(_svencoopRes, fallbackName: 'Sven');
      expect(sven.isDark, isTrue);
      expect(sven.lookupColor('WindowBG'), const Color(0xEB2E3342));
      expect(sven.lookupColor('BorderDark'), const Color(0xFF141720));

      final valve = TrackerScheme.parseRes(_valveRes, fallbackName: 'Valve Olive');
      expect(valve.isDark, isTrue);
      expect(valve.hasTranslucentSurfaces, isFalse);
      expect(valve.borderStyle, TrackerBorderStyle.bevel3d);

      final cs = TrackerScheme.parseRes(_cstrikeRes, fallbackName: 'CS HUD');
      expect(cs.isDark, isTrue);
      expect(cs.borderStyle, TrackerBorderStyle.wireframe1px);
      expect(cs.lookupColor('BorderBright'), const Color(0xFFC88010));
      expect(cs.lookupColor('BorderDark'), const Color(0xFFC88010));
    });

    test('enforces WCAG AA contrast floor even on broken low-contrast imported .res files', () {
      final bad = TrackerScheme.parseRes(_lowContrastRes, fallbackName: 'Quirky');
      final modern = bad.compileToRehlswColors(isRetro: false, composited: false);
      expect(ColourModel.contrast(modern.text, modern.list), greaterThanOrEqualTo(4.5));
      expect(ColourModel.contrast(modern.text, modern.content), greaterThanOrEqualTo(4.5));
      expect(ColourModel.contrast(modern.textSecondary, modern.content), greaterThanOrEqualTo(4.5));
      expect(ColourModel.contrast(modern.link, modern.list), greaterThanOrEqualTo(4.5));
      expect(ColourModel.contrast(modern.onAccent, modern.accent), greaterThanOrEqualTo(4.5));
      expect(ColourModel.contrast(modern.selection, modern.list), greaterThanOrEqualTo(1.5));
      expect(ColourModel.contrast(modern.onSelection, modern.selection), greaterThanOrEqualTo(4.5));

      final classic = bad.compileToClassic2003(template: classic2003Original, composited: false);
      expect(ColourModel.contrast(classic.text, classic.list), greaterThanOrEqualTo(4.5));
      expect(ColourModel.contrast(classic.role('text/white')!, classic.content), greaterThanOrEqualTo(4.5));
      expect(ColourModel.contrast(classic.role('accent/gold')!, classic.content), greaterThanOrEqualTo(4.5));
      expect(ColourModel.contrast(classic.selection, classic.list), greaterThanOrEqualTo(1.5));
      expect(ColourModel.contrast(classic.onSelection, classic.selection), greaterThanOrEqualTo(4.5));

      // Custom olive scheme where ListBG (#3E3F44) collides with SelectionBG (#404249): rescued with distinct highlight.
      const customOlive = TrackerScheme(
        name: 'Custom Olive',
        isDark: true,
        borderStyle: TrackerBorderStyle.subtle,
        colors: <String, Color>{
          'WindowBG': Color(0xFF485140),
          'ControlBG': Color(0xFF485140),
          'ControlDarkBG': Color(0xFF232428),
          'SidebarBG': Color(0xFF485140),
          'ContentBG': Color(0xFF485140),
          'ListBG': Color(0xFF3E3F44),
          'SelectionBG': Color(0xFF404249),
          'SelectedText': Color(0xFFFFFFFF),
          'BaseText': Color(0xFFEBEEF3),
        },
      );
      final oliveModern = customOlive.compileToRehlswColors(isRetro: false, composited: false);
      expect(ColourModel.contrast(oliveModern.selection, oliveModern.list), greaterThanOrEqualTo(1.5));
      expect(ColourModel.contrast(oliveModern.onSelection, oliveModern.selection), greaterThanOrEqualTo(4.5));
      final oliveClassic = customOlive.compileToClassic2003(template: classic2003Original, composited: false);
      expect(ColourModel.contrast(oliveClassic.selection, oliveClassic.list), greaterThanOrEqualTo(1.5));
      expect(ColourModel.contrast(oliveClassic.onSelection, oliveClassic.selection), greaterThanOrEqualTo(4.5));
    });

    test('rejects invalid non-scheme content with FormatException', () {
      expect(() => TrackerScheme.parseRes('not a scheme file at all'), throwsFormatException);
      expect(() => TrackerScheme.parseRes('Scheme { Colors { } }'), throwsFormatException);
    });

    test('enforces 256 KB size, nesting depth, token count, and entry count DoS limits on .res files', () {
      // > 256 KB payload rejected directly in parseRes and in importResFile.
      final oversized = 'Scheme { Colors { "ControlBG" "10 20 30 255" "BaseText" "200 200 200 255" } // ${'A' * (256 * 1024)} }';
      expect(() => TrackerScheme.parseRes(oversized), throwsFormatException);

      final fs = plat.MemFs();
      fs.write('/dl/big.res', utf8.encode(oversized));
      expect(() => TrackerSchemeRegistry.importResFile(fs, '/user', '/dl/big.res'), throwsFormatException);

      // Nesting depth 17 (> maxDepth 16) throws FormatException.
      final deepOpen = List<String>.generate(17, (i) => 'b$i {').join(' ');
      final deepClose = List<String>.filled(17, '}').join(' ');
      expect(() => TrackerScheme.parseRes('$deepOpen "k" "v" $deepClose'), throwsFormatException);

      // > 32768 tokens throws FormatException (within 256 KB).
      final manyTokens = 'Scheme { Colors { ${List<String>.filled(17000, 'a b').join(' ')} } }';
      expect(manyTokens.length, lessThan(256 * 1024));
      expect(() => TrackerScheme.parseRes(manyTokens), throwsFormatException);

      // > 4096 entries throws FormatException (within 256 KB and < 32768 tokens).
      final manyEntries = 'Scheme { Colors { ${List<String>.generate(4100, (i) => 'k$i 1').join(' ')} } }';
      expect(manyEntries.length, lessThan(256 * 1024));
      expect(() => TrackerScheme.parseRes(manyEntries), throwsFormatException);
    });

    test('prefixes Windows reserved device names when importing .res or saving .yml themes', () {
      final fs = plat.MemFs();
      for (final reserved in const <String>['CON', 'PRN', 'AUX', 'NUL', 'COM1', 'COM9', 'LPT1', 'LPT9']) {
        final imported = TrackerSchemeRegistry.importResFile(fs, '/user', '/dl/$reserved.res', rawContent: _mscRes);
        final savedFile = TrackerSchemeRegistry.userSchemeFile(imported.name);
        expect(savedFile, isNotNull, reason: reserved);
        expect(savedFile!.toLowerCase(), isNot('${reserved.toLowerCase()}.res'), reason: reserved);
        expect(savedFile, startsWith('theme_'), reason: reserved);
        expect(fs.exists('/user/themes/$savedFile'), isTrue, reason: reserved);

        final savedYml = TrackerSchemeRegistry.saveYamlFile(fs, '/user', imported.copyWith(name: reserved));
        final ymlFile = TrackerSchemeRegistry.userSchemeFile(savedYml.name);
        expect(ymlFile, isNotNull, reason: reserved);
        expect(ymlFile!.toLowerCase(), isNot('${reserved.toLowerCase()}.yml'), reason: reserved);
        expect(ymlFile, startsWith('theme_'), reason: reserved);
      }
    });
  });

  group('All 20 built-in TrackerScheme themes across all 3 skins', () {
    const translucentNames = <String>{
      'Dark Glass',
      'Noir Glass',
      'Slate Glass',
      'Khaki',
      'Deep Blue',
      'Steel',
    };

    test('13 S28c: every theme takes subtle borders under reHLSW, its own under reHLSW Retro and 2003', () {
      for (final scheme in TrackerSchemeRegistry.builtIn) {
        final subtle = scheme.copyWith(borderStyle: TrackerBorderStyle.subtle).compileToRehlswColors(isRetro: false, composited: true);
        final ui = UiSettings.memory()
          ..setSkin('2003')
          ..setTheme(scheme.name);
        final own2003 = ui.colors;
        ui.setSkin('reHLSW');
        expect(ui.theme, scheme.name);
        expect(ui.colors.borderStyle, TrackerBorderStyle.subtle, reason: scheme.name);
        expect(ui.colors.controlBorder, subtle.controlBorder, reason: scheme.name);
        expect(ui.colors.separator, subtle.separator, reason: scheme.name);
        expect(ui.activeEditableScheme().borderStyle, TrackerBorderStyle.subtle, reason: scheme.name);
        ui.setSkin('reHLSW Retro');
        expect(ui.colors.borderStyle, scheme.borderStyle, reason: '${scheme.name} Retro');
        ui.setSkin('2003');
        expect(ui.colors.role('frame/light'), own2003.role('frame/light'), reason: '${scheme.name} 2003');
        expect(ui.colors.role('frame/dark'), own2003.role('frame/dark'), reason: '${scheme.name} 2003');
        expect(ui.colors.borderStyle, scheme.borderStyle, reason: '${scheme.name} 2003');
        expect(ui.activeEditableScheme().borderStyle, scheme.borderStyle, reason: '${scheme.name} 2003');
      }
    });

    test('13 S28c: a Custom scheme kept from 2003 turns subtle on reHLSW; a style chosen there stays', () {
      final ui = UiSettings.memory()..setSkin('2003');
      final bevel = TrackerSchemeRegistry.byName('Steel')!;
      expect(bevel.borderStyle, TrackerBorderStyle.bevel3d);
      ui.applyCustomScheme(bevel);
      expect(ui.customScheme!.borderStyle, TrackerBorderStyle.bevel3d);
      ui.setSkin('reHLSW');
      expect(ui.theme, UiSettings.custom);
      expect(ui.customScheme!.borderStyle, TrackerBorderStyle.subtle);
      expect(ui.customScheme!.lookupColor('WindowBG'), bevel.lookupColor('WindowBG'));
      expect(ui.colors.borderStyle, TrackerBorderStyle.subtle);
      ui.applyCustomScheme(bevel);
      ui.setSkin('reHLSW');
      expect(ui.customScheme!.borderStyle, TrackerBorderStyle.bevel3d);
      expect(ui.colors.borderStyle, TrackerBorderStyle.bevel3d);
    });

    test('all 5 default themes remain 100% bit-for-bit identical at 100% opacity', () {
      final ui = UiSettings.memory();
      expect(ui.colors, same(RehlswColors.dark));
      expect(windowInnerEdge(ui.colors), const Color(0x24FFFFFF));

      ui.setTheme('reHLSW Bright');
      expect(ui.colors, same(RehlswColors.bright));

      ui.setSkin('reHLSW Retro');
      expect(ui.theme, 'Retro Dark');
      expect(ui.colors, same(RehlswColors.dark));
      expect(windowInnerEdge(ui.colors), const Color(0x24FFFFFF));

      ui.setTheme('Retro Bright');
      expect(ui.colors, same(RehlswColors.bright));

      ui.setSkin('2003');
      expect(ui.theme, '2003 Original');
      expect(ui.colors, same(classic2003Original));
    });

    test('windowInnerEdge preserves explicit wireframe/bevel edges while keeping stock Dark identical', () {
      final acid = TrackerSchemeRegistry.byName('Acid')!.compileToRehlswColors(isRetro: false, composited: true);
      expect(windowInnerEdge(acid), const Color(0xFF54FF00));
      expect(acid.selection, const Color(0xFF42FF00));
      expect(ColourModel.contrast(acid.onSelection, acid.selection), greaterThanOrEqualTo(4.5));

      final darkGlass = TrackerSchemeRegistry.byName('Dark Glass')!.compileToRehlswColors(isRetro: false, composited: true);
      expect((darkGlass.frame.toARGB32() >>> 24) & 0xFF, 230);
      expect((darkGlass.list.toARGB32() >>> 24) & 0xFF, 230);

      final noirGlass = TrackerSchemeRegistry.byName('Noir Glass')!.compileToRehlswColors(isRetro: false, composited: true);
      expect(windowInnerEdge(noirGlass), const Color(0xFFECECEC));
      expect((noirGlass.frame.toARGB32() >>> 24) & 0xFF, 150);
      expect((noirGlass.list.toARGB32() >>> 24) & 0xFF, 205);

      final slateGlass = TrackerSchemeRegistry.byName('Slate Glass')!.compileToRehlswColors(isRetro: false, composited: true);
      expect((slateGlass.frame.toARGB32() >>> 24) & 0xFF, 243);
      expect((slateGlass.list.toARGB32() >>> 24) & 0xFF, 236);

      final deepBlue = TrackerSchemeRegistry.byName('Deep Blue')!.compileToRehlswColors(isRetro: false, composited: true);
      expect((deepBlue.frame.toARGB32() >>> 24) & 0xFF, 250);
      expect((deepBlue.list.toARGB32() >>> 24) & 0xFF, 250);

      expect(windowInnerEdge(RehlswColors.dark), const Color(0x24FFFFFF));
      expect(windowInnerEdge(RehlswColors.bright), RehlswColors.bright.edge);
    });

    test('WCAG AA >= 4.5:1 on all 20 schemes across reHLSW, reHLSW Retro, and 2003 in composited and non-composited modes', () {
      expect(TrackerSchemeRegistry.builtIn.length, 20);

      for (final scheme in TrackerSchemeRegistry.builtIn) {
        final isGlass = translucentNames.contains(scheme.name);
        expect(scheme.hasTranslucentSurfaces, isGlass, reason: scheme.name);

        for (final composited in const <bool>[false, true]) {
          for (final skin in const <String>['reHLSW', 'reHLSW Retro', '2003']) {
            final ui = UiSettings.memory()
              ..setSkin(skin)
              ..setTheme(scheme.name)
              ..setComposited(composited);
            final c = ui.colors;

            if (!composited || !isGlass) {
              expect((c.frame.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin opaque frame');
              expect((c.list.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin opaque list');
              expect((c.content.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin opaque content');
              if (!isGlass) {
                for (final k in const <String>['WindowBG', 'ControlBG', 'ControlDarkBG', 'SidebarBG', 'ContentBG', 'ListBG', 'SelectionBG']) {
                  final raw = scheme.lookupColor(k);
                  expect(raw, isNotNull, reason: '${scheme.name}.$k');
                  expect((raw!.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name}.$k solid opaque');
                }
              }
            } else {
              final frameA = (c.frame.toARGB32() >>> 24) & 0xFF;
              final listA = (c.list.toARGB32() >>> 24) & 0xFF;
              expect(frameA < 255 || listA < 255, isTrue, reason: '${scheme.name} $skin composited glass surface');
            }

            // Text, icons, selection fills, and 1 px borders stay sharp at alpha 255 in BOTH modes.
            expect((c.text.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin text opaque');
            expect((c.textSecondary.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin textSecondary opaque');
            expect((c.selection.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin selection opaque');
            expect((c.onSelection.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin onSelection opaque');
            expect((c.edge.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin edge opaque');
            expect((c.controlBorder.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin controlBorder opaque');
            expect((c.inputBorder.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin inputBorder opaque');
            expect((c.menuBorder.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin menuBorder opaque');
            expect((c.menu.toARGB32() >>> 24) & 0xFF, 255, reason: '${scheme.name} $skin menu opaque');

            // Blend surfaces onto backing when composited for contrast evaluation.
            final back = scheme.resolvedBacking;
            final listBg = Color.alphaBlend(c.list, back);
            final contentBg = Color.alphaBlend(c.content, back);
            final sideBg = Color.alphaBlend(c.sidebar, back);
            final frameBg = Color.alphaBlend(c.frame, back);

            expect(ColourModel.contrast(c.text, listBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited text/list');
            expect(ColourModel.contrast(c.text, contentBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited text/content');
            expect(ColourModel.contrast(c.text, sideBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited text/sidebar');
            expect(ColourModel.contrast(c.text, frameBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited text/frame');
            expect(ColourModel.contrast(c.selection, listBg), greaterThanOrEqualTo(1.24), reason: '${scheme.name} $skin comp=$composited selection/list');
            expect(ColourModel.contrast(c.onSelection, c.selection), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited onSelection/selection');
            expect(ColourModel.contrast(c.textSecondary, listBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited sec/list');
            expect(ColourModel.contrast(c.textSecondary, contentBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited sec/content');
            expect(ColourModel.contrast(c.textMuted, listBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited muted/list');
            expect(ColourModel.contrast(c.link, listBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited link/list');
            expect(ColourModel.contrast(c.link, contentBg), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited link/content');
            expect(ColourModel.contrast(c.onAccent, c.accent), greaterThanOrEqualTo(4.5), reason: '${scheme.name} $skin comp=$composited onAccent/accent');

            if (skin == '2003') {
              final light = c.role('frame/light')!;
              final dark = c.role('frame/dark')!;
              final white = c.role('text/white')!;
              final onSel = c.role('on-selection')!;
              expect((light.toARGB32() >>> 24) & 0xFF, 255);
              expect((dark.toARGB32() >>> 24) & 0xFF, 255);
              if (scheme.borderStyle == TrackerBorderStyle.bevel3d) {
                expect(light, isNot(dark), reason: '${scheme.name} distinct bright/dark 3D bevel');
                expect(ColourModel.oklch(light).l, greaterThan(ColourModel.oklch(dark).l), reason: '${scheme.name} 2003 bevel light > dark');
              }
              expect(ColourModel.contrast(white, contentBg), greaterThanOrEqualTo(4.5));
              expect(ColourModel.contrast(white, listBg), greaterThanOrEqualTo(4.5));
              expect(ColourModel.contrast(onSel, c.selection), greaterThanOrEqualTo(4.5));
            }
          }
        }
      }
    });
  });

  group('Opacity slider, OKLCH shift, Reset, and user .res theme loading', () {
    test('live Opacity slider scales surface alpha in composited mode, persists in settings, and Reset restores 100%', () {
      final s = plat.Settings();
      final ui = UiSettings(s)..setTheme('Dark Grey');
      expect(ui.opacity, 100);
      expect((ui.colors.frame.toARGB32() >>> 24) & 0xFF, 255);

      ui.setOpacity(75);
      expect(ui.opacity, 75);
      expect(s.get('ui.opacity'), '75');
      expect(ui.theme, 'Dark Grey');
      expect(ui.coloursAtBase, isFalse);
      expect((ui.colors.frame.toARGB32() >>> 24) & 0xFF, closeTo(191, 2));
      expect((ui.colors.text.toARGB32() >>> 24) & 0xFF, 255);
      expect((ui.colors.edge.toARGB32() >>> 24) & 0xFF, 255);
      expect((ui.colors.selection.toARGB32() >>> 24) & 0xFF, 255);

      // Non-composited mode blends cleanly to opaque 255.
      final nonComp = ui.colorsFor(composited: false);
      expect((nonComp.frame.toARGB32() >>> 24) & 0xFF, 255);
      expect((nonComp.list.toARGB32() >>> 24) & 0xFF, 255);

      // Clamping to 60..100.
      ui.setOpacity(20);
      expect(ui.opacity, 60);
      ui.setOpacity(150);
      expect(ui.opacity, 100);

      // OKLCH shift + opacity both snap back on Reset.
      ui
        ..setOpacity(80)
        ..setColourValues(ui.colourValues.copyWith(hue: (ui.colourValues.hue + 90) % 360));
      expect(ui.theme, 'Custom');
      expect(ui.coloursAtBase, isFalse);
      ui.resetColours();
      expect(ui.theme, 'Dark Grey');
      expect(ui.opacity, 100);
      expect(ui.coloursAtBase, isTrue);
      expect((ui.colors.frame.toARGB32() >>> 24) & 0xFF, 255);
    });

    test('imports .res file into userDir/themes/, exposes across all 3 skins, and reloads cleanly on startup', () {
      final fs = plat.MemFs();
      const userDir = '/data/user';
      fs.write('/downloads/MyHud.res', utf8.encode(_cstrikeRes));

      final ui = UiSettings.memory();
      final ctl = SettingsController(ui: ui, catalog: catalog, fs: fs, userDir: userDir);
      addTearDown(ctl.dispose);

      expect(ctl.importThemeFromPath('/downloads/MyHud.res'), isTrue);
      expect(ctl.note, 'Imported theme: MyHud');
      expect(ctl.noteError, isFalse);
      expect(ui.theme, 'MyHud');
      expect(fs.exists('/data/user/themes/MyHud.res'), isTrue);

      // Listed on all 3 skins and preserved across skin switches.
      for (final skin in const <String>['reHLSW', 'reHLSW Retro', '2003']) {
        ui.setSkin(skin);
        expect(ui.themeNames, contains('MyHud'), reason: skin);
        expect(ui.theme, 'MyHud', reason: skin);
        expect(ui.colors.name, 'MyHud');
      }

      // Simulate restart: clear memory registry, reload from userDir/themes/.
      TrackerSchemeRegistry.clearUserSchemes();
      expect(TrackerSchemeRegistry.userSchemeNames, isEmpty);
      final count = TrackerSchemeRegistry.loadUserDir(fs, userDir);
      expect(count, 1);
      expect(TrackerSchemeRegistry.userSchemeNames, <String>['MyHud']);
      final restarted = UiSettings(ui.settings);
      expect(restarted.theme, 'MyHud');
      expect(restarted.themeNames, contains('MyHud'));

      // Invalid .res sets an error note without crashing.
      fs.write('/downloads/Broken.res', utf8.encode('garbage data'));
      expect(ctl.importThemeFromPath('/downloads/Broken.res'), isFalse);
      expect(ctl.noteError, isTrue);
      expect(ctl.note, 'Could not import theme.');
    });

    testWidgets('Settings Interface exposes Customize theme... and Import... on both modern and 2003 skins', (t) async {
      await t.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));

      for (final (skin, size) in <(String, Size)>[
        ('reHLSW', SettingsWindow.defaultSize),
        ('2003', SettingsWindow.size2003),
      ]) {
        final ui = UiSettings.memory()
          ..setSkin(skin)
          ..setTheme('Noir Glass');
        final ctl = SettingsController(ui: ui, catalog: catalog, fs: plat.MemFs(), userDir: '/user');
        addTearDown(ctl.dispose);

        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Skin(
              ui: ui,
              child: Overlay(
                key: ValueKey<String>(skin),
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

        expect(find.byKey(const ValueKey<String>('settings:theme-customize')), findsOneWidget, reason: skin);
        expect(find.byKey(const ValueKey<String>('settings:theme-import')), findsOneWidget, reason: skin);

        // Open Theme Editor and drag ControlBG opacity slider live.
        await t.tap(find.byKey(const ValueKey<String>('settings:theme-customize')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('dialog:theme-editor')), findsOneWidget, reason: skin);
        final r = t.getRect(find.byKey(const ValueKey<String>('theme-ed:alpha')));
        await t.tapAt(Offset(r.left + 6 + (r.width - 12) * 0.2, r.center.dy));
        await t.pumpAndSettle();
        expect((ui.colors.frame.toARGB32() >>> 24) & 0xFF, lessThan(110), reason: skin);

        await t.tap(find.byKey(const ValueKey<String>('theme-ed:cancel')));
        await t.pumpAndSettle();
      }
    });
  });
}
