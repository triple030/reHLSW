import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/theme/tracker_scheme.dart';

String hex(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

double hueGap(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

/// Presets of the palettes sheet that are no preset any more (S78a): kept as reference for preset slider extraction (S78).
const ColourPreset nordRef = ColourPreset('Nord', Color(0xFF2E3440), Color(0xFF88C0D0), 0.41);
const ColourPreset nordLightRef = ColourPreset('Nord Light', Color(0xFFE5E9F0), Color(0xFF5E81AC), 0.65);
const ColourPreset draculaRef = ColourPreset('Dracula', Color(0xFF282A36), Color(0xFFBD93F9), 0.29);
const ColourPreset githubLightRef = ColourPreset('GitHub Light', Color(0xFFFFFFFF), Color(0xFF0969DA), 0.97);

void main() {
  test('all 20 built-in TrackerScheme themes are registered and removed legacy presets return null', () {
    expect(<String>[for (final p in ColourModel.presets) p.name], <String>[
      'Dark Grey',
      'Dark Glass',
      'Black & White',
      'Black',
      'Acid',
      'Grey & Orange',
      'Classic Dark',
      'Khaki',
      'Night',
      'Black & Gold',
      'Black & Red',
      'Moss',
      'Deep Blue',
      'Navy',
      'Black & Blue',
      'Gruvbox',
      'Paper',
      'Noir Glass',
      'Steel',
      'Slate Glass',
    ]);
    for (final gone in <String>['GitHub Dark', 'Dracula', 'GitHub Light', 'Solarized Dark', 'Catppuccin Latte']) {
      expect(ColourModel.byName(gone), isNull, reason: gone);
    }
    expect(ColourModel.byName('Carbon')?.name, 'Dark Grey');
    expect(ColourModel.byName('Smoked Glass')?.name, 'Dark Glass');
    expect(ColourModel.byName('Monochrome')?.name, 'Black & White');
    expect(ColourModel.byName('Void')?.name, 'Black');
    expect(ColourModel.byName('Source')?.name, 'Grey & Orange');
    expect(ColourModel.byName('Gunmetal')?.name, 'Classic Dark');
    expect(ColourModel.byName('Phantom')?.name, 'Night');
    expect(ColourModel.byName('Amber')?.name, 'Black & Gold');
    expect(ColourModel.byName('Crimson')?.name, 'Black & Red');
    expect(ColourModel.byName('Sage')?.name, 'Moss');
    expect(ColourModel.byName('Cobalt')?.name, 'Deep Blue');
    expect(ColourModel.byName('Deep Marine')?.name, 'Navy');
    expect(ColourModel.byName('Ice Steel')?.name, 'Black & Blue');
    expect(ColourModel.byName('Obsidian')?.name, 'Noir Glass');
    expect(ColourModel.byName('Steel Blue')?.name, 'Steel');
    expect(ColourModel.byName('Noir')?.name, 'Noir Glass');
    expect(ColourModel.byName('Obsidian Glass')?.name, 'Noir Glass');
    expect(ColourModel.byName('Midnight')?.name, 'Noir Glass');
    expect(ColourModel.byName('Steam Olive')?.name, 'Classic Dark');
    expect(ColourModel.byName('Tactical Olive')?.name, 'Classic Dark');
    expect(ColourModel.byName('Olive')?.name, 'Classic Dark');
    expect(ColourModel.byName('Steel Tactical')?.name, 'Steel');
    expect(ColourModel.byName('Marine')?.name, 'Steel');
    expect(ColourModel.byName('Sven Slate')?.name, 'Slate Glass');
    expect(ColourModel.byName('Slate')?.name, 'Slate Glass');
    expect(ColourModel.byName('Clear Dark')?.name, 'Black');
    expect(ColourModel.byName('Khaki Glass')?.name, 'Khaki');
    expect(ColourModel.byName('Amber Glass')?.name, 'Black & Gold');
    expect(ColourModel.byName('Hazard Amber')?.name, 'Black & Gold');
    expect(ColourModel.byName('Gruvbox Dark')?.name, 'Gruvbox');
    expect(ColourModel.byName('Smoke')?.name, 'Dark Glass');
    expect(ColourModel.byName('Espresso')?.name, 'Dark Glass');
    expect(ColourModel.byName('Quake Crimson')?.name, 'Black & Red');
    expect(ColourModel.byName('Rose Pine')?.name, 'Black & Red');
    expect(ColourModel.byName('Sage Glass')?.name, 'Moss');
    expect(ColourModel.byName('Phosphor CRT')?.name, 'Moss');
    expect(ColourModel.byName('Pine')?.name, 'Moss');
    expect(ColourModel.byName('Everforest')?.name, 'Moss');
    expect(ColourModel.byName('Cyber Indigo')?.name, 'Navy');
    expect(ColourModel.byName('Amethyst')?.name, 'Navy');
    expect(ColourModel.byName('Kanagawa')?.name, 'Navy');
    expect(ColourModel.byName('Graphite')?.name, 'Dark Grey');
    expect(ColourModel.byName('Nord')?.name, 'Black & Blue');
    expect(ColourModel.byName('Cobalt Glass')?.name, 'Deep Blue');
    expect(ColourModel.byName('Tokyo')?.name, 'Deep Blue');
    expect(ColourModel.byName('Parchment')?.name, 'Paper');
    expect(ColourModel.byName('Gruvbox Light')?.name, 'Paper');
    expect(ColourModel.byName('Swiss Blueprint')?.name, 'Paper');
    expect(ColourModel.byName('Frost')?.name, 'Paper');
    expect(ColourModel.byName('Mist')?.name, 'Paper');
  });

  test('default themes preserve exact bit-for-bit colours at their base slider values', () {
    for (final (preset, expected) in <(ColourPreset, RehlswColors)>[
      (ColourModel.rehlswDark, RehlswColors.dark),
      (ColourModel.rehlswBright, RehlswColors.bright),
      (ColourModel.retroDark, RehlswColors.dark),
      (ColourModel.retroBright, RehlswColors.bright),
    ]) {
      final out = ColourModel.colours(preset.values, preset);
      expect(out, same(expected), reason: preset.name);
    }
    const base2003 = classic2003Original;
    final from2003 = ColourModel.presetOf(base2003).values;
    expect(ColourModel.shift(base2003, from2003, from2003, name: base2003.name), same(base2003));
  });

  test('preset slider values as the design shows them (Nord 264 degrees, 41 %, 76 %, 29 %)', () {
    String show(ColourValues v) =>
        '${v.hue.round()} ${(v.brightness * 100).round()} ${(v.intensity * 100).round()} ${(v.buttons * 100).round()}';
    expect(show(nordRef.values), '264 41 76 29');
    expect(show(nordLightRef.values), '262 65 40 29');
    expect(show(draculaRef.values), '278 29 74 100');
    expect(show(githubLightRef.values), '90 97 0 29');
  });

  test('all 20 TrackerScheme themes produce distinct palettes with WCAG AA contrast on modern skins', () {
    const lightThemes = <String>{'Paper'};
    final listColors = <int>{};
    final frameColors = <int>{};
    for (final preset in ColourModel.presets) {
      final c = ColourModel.colours(preset.values, preset, composited: false);
      final isLight = lightThemes.contains(preset.name);
      expect(c.name, preset.name);
      expect(c.isDark, !isLight, reason: preset.name);
      listColors.add(c.list.toARGB32());
      frameColors.add(c.frame.toARGB32());
      if (isLight) {
        expect(ColourModel.oklch(c.list).l, greaterThan(0.92), reason: preset.name);
      } else {
        expect(ColourModel.oklch(c.list).l, lessThan(0.42), reason: preset.name);
      }
      // Borders stay crisp and opaque across all 20 themes.
      expect(c.controlBorder.a, equals(1.0), reason: '${preset.name} controlBorder');
      expect(c.inputBorder.a, equals(1.0), reason: '${preset.name} inputBorder');
      expect(c.menuBorder.a, equals(1.0), reason: '${preset.name} menuBorder');
      expect(c.edge.a, equals(1.0), reason: '${preset.name} edge');
      expect(ColourModel.contrast(c.text, c.list), greaterThanOrEqualTo(4.5), reason: '${preset.name} text/list');
      expect(ColourModel.contrast(c.text, c.content), greaterThanOrEqualTo(4.5), reason: '${preset.name} text/content');
      expect(ColourModel.contrast(c.onSelection, c.selection), greaterThanOrEqualTo(4.5), reason: '${preset.name} onSelection/selection');
      expect(ColourModel.contrast(c.textSecondary, c.content), greaterThanOrEqualTo(4.5), reason: '${preset.name} secondary/content');
      expect(ColourModel.contrast(c.textMuted, c.content), greaterThanOrEqualTo(4.5), reason: '${preset.name} muted/content');
      expect(ColourModel.contrast(c.link, c.content), greaterThanOrEqualTo(4.5), reason: '${preset.name} link/content');
      expect(ColourModel.contrast(c.onAccent, c.accent), greaterThanOrEqualTo(4.5), reason: '${preset.name} onAccent/accent');
    }
    expect(listColors.length, 20, reason: 'each TrackerScheme has a distinct list surface');
    expect(frameColors.length, 20, reason: 'each TrackerScheme has a distinct window frame');
  });

  test('all 20 TrackerScheme themes on 2003 derive authentic 1 px bevels / wireframes and WCAG AA contrast', () {
    const lightThemes = <String>{'Paper'};
    for (final preset in ColourModel.presets) {
      final c = ColourModel.classic2003(preset.values, preset, template: classic2003Original, composited: false);
      final isLight = lightThemes.contains(preset.name);
      expect(c.name, preset.name);
      expect(c.isDark, !isLight, reason: preset.name);
      expect(c.kit, same(classic2003Original.kit), reason: preset.name);
      final win = c.content;
      final list = c.list;
      final bevelLight = c.role('frame/light')!;
      final bevelDark = c.role('frame/dark')!;
      final inkWhite = c.role('text/white')!;
      final gold = c.role('accent/gold')!;
      final sel = c.selection;

      expect(bevelLight.a, equals(1.0), reason: '${preset.name} bevel light opaque');
      expect(bevelDark.a, equals(1.0), reason: '${preset.name} bevel dark opaque');
      if (preset.scheme!.borderStyle == TrackerBorderStyle.bevel3d) {
        expect(ColourModel.oklch(bevelLight).l, greaterThan(ColourModel.oklch(bevelDark).l + 0.08), reason: '${preset.name} bevel separation');
      }
      // WCAG AA text, button labels, headings/links, selection, and error notes.
      expect(ColourModel.contrast(inkWhite, win), greaterThanOrEqualTo(4.5), reason: '${preset.name} white/window');
      expect(ColourModel.contrast(inkWhite, list), greaterThanOrEqualTo(4.5), reason: '${preset.name} white/list');
      expect(ColourModel.contrast(c.onSelection, sel), greaterThanOrEqualTo(4.5), reason: '${preset.name} onSelection/selection');
      expect(ColourModel.contrast(c.text, win), greaterThanOrEqualTo(4.5), reason: '${preset.name} text/window');
      expect(ColourModel.contrast(c.text, list), greaterThanOrEqualTo(4.5), reason: '${preset.name} text/list');
      expect(ColourModel.contrast(c.textSecondary, win), greaterThanOrEqualTo(4.5), reason: '${preset.name} dim/window');
      expect(ColourModel.contrast(c.textSecondary, list), greaterThanOrEqualTo(4.5), reason: '${preset.name} dim/list');
      expect(ColourModel.contrast(c.textMuted, win), greaterThanOrEqualTo(4.5), reason: '${preset.name} muted/window');
      expect(ColourModel.contrast(c.textMuted, list), greaterThanOrEqualTo(4.5), reason: '${preset.name} muted/list');
      expect(ColourModel.contrast(gold, win), greaterThanOrEqualTo(4.5), reason: '${preset.name} accent/window');
      expect(ColourModel.contrast(gold, list), greaterThanOrEqualTo(4.5), reason: '${preset.name} accent/list');
      expect(ColourModel.contrast(c.onAccent, c.accent), greaterThanOrEqualTo(4.5), reason: '${preset.name} onAccent/accent');
      expect(ColourModel.contrast(c.caution, win), greaterThanOrEqualTo(4.5), reason: '${preset.name} caution/window');

      // Sliders adjust cleanly from the scheme baseline and snap back bit-identically.
      final shifted = ColourModel.classic2003(
        preset.values.copyWith(
          hue: (preset.values.hue + 45) % 360,
          intensity: (preset.values.intensity + 0.35).clamp(0.0, 1.0),
          brightness: (preset.values.brightness + (isLight ? -0.06 : 0.06)).clamp(0.0, 1.0),
        ),
        preset,
        template: classic2003Original,
        name: 'Custom',
        composited: false,
      );
      expect(shifted.selection != sel || shifted.content != win || shifted.accent != c.accent, isTrue, reason: '${preset.name} 2003 hue drag updates palette');
      final back = ColourModel.classic2003(preset.values, preset, template: classic2003Original, composited: false);
      expect(back.content, win);
      expect(back.list, list);
      expect(back.accent, c.accent);
      expect(back.selection, sel);
    }
  });

  test('perceptual lightness stays constant across a full 360 degree hue sweep (no neon blowouts or blue collapses)', () {
    for (final (base, brightness) in <(ColourPreset, double)>[(ColourModel.rehlswDark, 0.26), (ColourModel.rehlswBright, 0.80)]) {
      final listL = <double>[];
      final accL = <double>[];
      for (var h = 0; h < 360; h += 10) {
        final c = ColourModel.colours(
          ColourValues(hue: h.toDouble(), brightness: brightness, intensity: 0.72, buttons: 0.80),
          base,
        );
        listL.add(ColourModel.oklch(c.list).l);
        accL.add(ColourModel.oklch(c.accent).l);
      }
      final listSpread = listL.reduce((a, b) => a > b ? a : b) - listL.reduce((a, b) => a < b ? a : b);
      final accSpread = accL.reduce((a, b) => a > b ? a : b) - accL.reduce((a, b) => a < b ? a : b);
      expect(listSpread, lessThan(0.012), reason: 'list lightness drift at brightness $brightness');
      expect(accSpread, lessThan(0.015), reason: 'accent lightness drift at brightness $brightness');
    }
  });

  test('brightness sweep is strictly monotonic in perceptual lightness across dark and light modes', () {
    double? prevL;
    for (var step = 0; step <= 100; step++) {
      final c = ColourModel.colours(
        ColourValues(hue: 245, brightness: step / 100, intensity: 0.65, buttons: 0.75),
        ColourModel.rehlswDark,
      );
      final l = ColourModel.oklch(c.list).l;
      if (prevL != null) {
        expect(l, greaterThanOrEqualTo(prevL - 0.002), reason: 'step $step: $l < $prevL');
      }
      prevL = l;
    }
  });

  test('neutral bases get analogous accent harmony and crisp low-chroma ink across all hues', () {
    for (var h = 0; h < 360; h += 30) {
      final c = ColourModel.colours(
        ColourValues(hue: h.toDouble(), brightness: 0.25, intensity: 0.70, buttons: 0.85),
        ColourModel.rehlswDark,
      );
      final acc = ColourModel.oklch(c.accent);
      final txt = ColourModel.oklch(c.text);
      expect(acc.c, greaterThan(0.06), reason: 'hue $h accent chroma');
      expect(hueGap(acc.h, (h + 14.0) % 360), lessThan(4.0), reason: 'hue $h analogous accent shift');
      expect(txt.c, lessThanOrEqualTo(0.015), reason: 'hue $h neutral text chroma');
      expect(ColourModel.oklch(c.accentHover).l, greaterThan(acc.l), reason: 'dark hover lighter');
      expect(ColourModel.oklch(c.accentPressed).l, lessThan(acc.l), reason: 'dark pressed darker');

      final lt = ColourModel.colours(
        ColourValues(hue: h.toDouble(), brightness: 0.80, intensity: 0.60, buttons: 0.85),
        ColourModel.rehlswBright,
      );
      final ltAcc = ColourModel.oklch(lt.accent);
      expect(ColourModel.oklch(lt.text).c, lessThanOrEqualTo(0.015), reason: 'light hue $h neutral text chroma');
      expect(ColourModel.oklch(lt.accentHover).l, lessThan(ltAcc.l), reason: 'light hover darker');
      expect(ColourModel.oklch(lt.accentPressed).l, lessThan(ColourModel.oklch(lt.accentHover).l), reason: 'light pressed darkest');
    }
  });

  test('gamut clipping preserves exact OKLCH lightness and hue for out-of-gamut inputs', () {
    for (final (l, c, h) in <(double, double, double)>[(0.22, 0.25, 250), (0.72, 0.30, 195), (0.88, 0.25, 100), (0.50, 0.35, 30)]) {
      final col = ColourModel.fromLch(l, c, h);
      final back = ColourModel.oklch(col);
      expect((back.l - l).abs(), lessThan(0.012), reason: 'L preserved for ($l, $c, $h)');
      expect(hueGap(back.h, h), lessThan(3.0), reason: 'hue preserved for ($l, $c, $h)');
    }
  });

  test('text, secondary text, muted text, link, selection and buttons meet WCAG AA at every brightness, hue and intensity (S82)', () {
    const base = ColourModel.rehlswDark;
    for (var l = 0; l <= 100; l += 2) {
      for (var h = 0; h < 360; h += 15) {
        for (final i in const <double>[0, 0.5, 1]) {
          final c = ColourModel.colours(ColourValues(hue: h.toDouble(), brightness: l / 100, intensity: i, buttons: 1), base);
          expect(ColourModel.contrast(c.text, c.list), greaterThanOrEqualTo(4.5), reason: 'text/list L $l H $h I $i');
          expect(ColourModel.contrast(c.text, c.content), greaterThanOrEqualTo(4.5), reason: 'text/content L $l H $h I $i');
          expect(ColourModel.contrast(c.text, c.selection), greaterThanOrEqualTo(4.5), reason: 'text/selection L $l H $h I $i');
          expect(ColourModel.contrast(c.textSecondary, c.content), greaterThanOrEqualTo(4.5), reason: 'secondary/content L $l H $h I $i');
          expect(ColourModel.contrast(c.textMuted, c.content), greaterThanOrEqualTo(4.5), reason: 'muted/content L $l H $h I $i');
          expect(ColourModel.contrast(c.link, c.content), greaterThanOrEqualTo(4.5), reason: 'link/content L $l H $h I $i');
          expect(ColourModel.contrast(c.onAccent, c.accent), greaterThanOrEqualTo(4.5), reason: 'onAccent/accent L $l H $h I $i');
        }
      }
    }
  });

  test('Button intensity 0 is grey, Colour intensity does not touch buttons (S81)', () {
    const dracula = draculaRef;
    final v = dracula.values;
    final grey = ColourModel.colours(ColourValues(hue: v.hue, brightness: v.brightness, intensity: v.intensity, buttons: 0), dracula);
    expect(ColourModel.oklch(grey.accent).c, lessThan(0.003));
    final a = ColourModel.colours(ColourValues(hue: v.hue, brightness: v.brightness, intensity: 0, buttons: v.buttons), dracula);
    final b = ColourModel.colours(ColourValues(hue: v.hue, brightness: v.brightness, intensity: 1, buttons: v.buttons), dracula);
    expect(a.accent, b.accent);
    expect(a.list, isNot(b.list));
    expect(a.indicator, isNot(b.indicator));
  });

  test('slider tracks are gamut-safe and match neutral-to-tinted gradients', () {
    expect(ColourModel.hueStops.length, 13);
    expect(ColourModel.hueStops.first, ColourModel.hueStops.last);
    for (final s in ColourModel.hueStops) {
      expect(ColourModel.oklch(s).l, closeTo(0.72, 0.012));
    }
    expect(ColourModel.brightnessStops.map(hex).toList(), <String>['030303', '333333', '6F6F6F', 'B1B1B1', 'F8F8F8']);
    final iStops = ColourModel.intensityStops(245);
    expect(ColourModel.oklch(iStops.first).c, lessThan(0.002));
    expect(ColourModel.oklch(iStops.last).c, greaterThan(0.05));
    final bStops = ColourModel.buttonStops(220, dark: true);
    expect(ColourModel.oklch(bStops.first).c, lessThan(0.002));
    expect(ColourModel.oklch(bStops.last).c, greaterThan(0.07));
  });

  test('reHLSW Dark and Bright keep the designed colours and give slider values', () {
    expect(ColourModel.rehlswDark.fixed, same(RehlswColors.dark));
    expect(ColourModel.rehlswBright.fixed, same(RehlswColors.bright));
    expect(ColourModel.rehlswDark.values.brightness, lessThan(0.565));
    expect(ColourModel.rehlswBright.values.brightness, greaterThan(0.565));
  });

  group('kit skins (S85b)', () {
    for (final name in classicSkinThemes.keys) {
      final base = classicSkinThemes[name]!;
      final from = ColourModel.presetOf(base).values;
      test('13 S85b $name: the base values give the exact designed colours back', () {
        final back = ColourModel.shift(base, from, from);
        for (final r in <String>['frame', 'list', 'content', 'accent', 'selection', 'separator']) {
          expect(back.role(r), base.role(r), reason: r);
        }
        expect(back.kit, same(base.kit));
      });
      test('13 S85b $name: a moved hue keeps the signal colours and the kit', () {
        final moved = ColourModel.shift(base, from, from.copyWith(hue: (from.hue + 120) % 360, intensity: 0.9, brightness: from.brightness + 0.05));
        expect(moved.kit, same(base.kit));
        expect(moved.pingGood, base.pingGood);
        expect(moved.pingBad, base.pingBad);
        expect(moved.danger, base.danger);
        expect(moved.list.a, base.list.a);
      });
    }
    test('13 S85b presetOf caches its base preset and 100 shifts of 2003 Original run fast', () {
      final base = classicSkinThemes['2003 Original']!;
      expect(ColourModel.presetOf(base), same(ColourModel.presetOf(base)));
      final from = ColourModel.presetOf(base).values;
      final sw = Stopwatch()..start();
      for (var i = 0; i < 100; i++) {
        ColourModel.shift(base, from, from.copyWith(hue: (i * 3.6) % 360));
      }
      // a goal, not a cap: 250 ms failed under a loaded machine (random order run, -j 3); the cache itself is the same() above
      expect(sw.elapsedMilliseconds, lessThan(2000), reason: 'goal 250 ms');
    });

    test('13 S85b lowering or raising brightness in 2003 Original preserves bevel contrast without dimming text', () {
      final base = classicSkinThemes['2003 Original']!;
      final from = ColourModel.presetOf(base).values;
      final darker = ColourModel.shift(base, from, from.copyWith(brightness: 0.08));
      expect(ColourModel.oklch(darker.list).l, lessThan(ColourModel.oklch(base.list).l - 0.1));
      expect(ColourModel.oklch(darker.text).l, greaterThanOrEqualTo(ColourModel.oklch(base.text).l - 0.01));
      expect(ColourModel.contrast(darker.text, darker.list), greaterThanOrEqualTo(4.5));
      expect(ColourModel.oklch(darker.role('frame/light')!).l, greaterThan(ColourModel.oklch(darker.content).l));
      expect(ColourModel.oklch(darker.role('frame/dark')!).l, lessThan(ColourModel.oklch(darker.content).l));

      final brighter = ColourModel.shift(base, from, from.copyWith(brightness: 0.96));
      expect(ColourModel.oklch(brighter.role('frame/light')!).l, greaterThan(ColourModel.oklch(brighter.content).l));
      expect(ColourModel.oklch(brighter.role('frame/dark')!).l, lessThan(ColourModel.oklch(brighter.content).l));
    });
  });
}
