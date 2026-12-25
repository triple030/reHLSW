import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import 'tokens.g.dart';
import 'tracker_scheme.dart';

part 'curated_themes.dart';

/// Slider values of the reHLSW colours (13 S79): hue 0..360, the others 0..1.
@immutable
class ColourValues {
  const ColourValues({required this.hue, required this.brightness, required this.intensity, required this.buttons});

  final double hue;

  /// Perceptual brightness position 0..1 (dark below [ColourModel.darkBelow]).
  final double brightness;

  /// Surface colour intensity 0..1.
  final double intensity;

  /// Button and accent intensity 0..1.
  final double buttons;

  ColourValues copyWith({double? hue, double? brightness, double? intensity, double? buttons}) => ColourValues(
    hue: hue ?? this.hue,
    brightness: brightness ?? this.brightness,
    intensity: intensity ?? this.intensity,
    buttons: buttons ?? this.buttons,
  );

  /// Equal as the sliders can tell (stored values keep 3 decimals of a percent).
  bool near(ColourValues o) =>
      (hue - o.hue).abs() < 0.01 &&
      (brightness - o.brightness).abs() < 1e-4 &&
      (intensity - o.intensity).abs() < 1e-4 &&
      (buttons - o.buttons).abs() < 1e-4;

  @override
  bool operator ==(Object other) =>
      other is ColourValues &&
      other.hue == hue &&
      other.brightness == brightness &&
      other.intensity == intensity &&
      other.buttons == buttons;

  @override
  int get hashCode => Object.hash(hue, brightness, intensity, buttons);
}

/// A colour preset (13 S78): list colour (hue and tint), accent, brightness; [fixed] colours of a designed theme.
@immutable
class ColourPreset {
  const ColourPreset(this.name, this.listColour, this.accent, this.brightness, {this.factor = 1.0, this.fixed})
    : scheme = null,
      _curatedHue = null,
      _curatedIntensity = null,
      _curatedButtons = null,
      _accentHue = null,
      _indicatorHue = null,
      accentLightnessDark = null,
      accentLightnessLight = null;

  /// A curated OKLCH theme with explicit perceptual slider baseline and accent/indicator harmony.
  const ColourPreset.curated(
    this.name, {
    required double hue,
    required this.brightness,
    required double intensity,
    required double buttons,
    required double accentHue,
    double? indicatorHue,
    this.accentLightnessDark,
    this.accentLightnessLight,
  }) : scheme = null,
       listColour = const Color(0xFF000000),
       accent = const Color(0xFF000000),
       factor = 1.0,
       fixed = null,
       _curatedHue = hue,
       _curatedIntensity = intensity,
       _curatedButtons = buttons,
       _accentHue = accentHue,
       _indicatorHue = indicatorHue ?? accentHue;

  /// A VGUI2-style TrackerScheme theme (built-in or user-imported `.res`).
  ColourPreset.scheme(TrackerScheme this.scheme)
    : name = scheme.name,
      listColour = scheme.resolveFirst(const <String>['ListBG', 'ControlDarkBG'], fallback: const Color(0xFF000000)),
      accent = scheme.resolveFirst(const <String>['AccentColor', 'SelectionBG', 'LinkColor'], fallback: const Color(0xFF4E5058)),
      brightness = 0.0,
      factor = 1.0,
      fixed = null,
      _curatedHue = null,
      _curatedIntensity = null,
      _curatedButtons = null,
      _accentHue = null,
      _indicatorHue = null,
      accentLightnessDark = null,
      accentLightnessLight = null;

  final String name;
  final TrackerScheme? scheme;
  final Color listColour;
  final Color accent;
  final double brightness;

  /// Colour intensity factor of the palettes sheet (1 for every preset).
  final double factor;

  /// reHLSW Dark and Bright: the designed colours, not the model.
  final RehlswColors? fixed;

  final double? _curatedHue;
  final double? _curatedIntensity;
  final double? _curatedButtons;
  final double? _accentHue;
  final double? _indicatorHue;
  final double? accentLightnessDark;
  final double? accentLightnessLight;

  /// True for the curated themes and TrackerScheme themes shared across all active skins.
  bool get isCurated => _curatedHue != null || scheme != null;

  /// The sliders a preset sets (S78).
  ColourValues get values {
    if (scheme != null) {
      return scheme!.baseSliderValues;
    }
    if (_curatedHue != null) {
      return ColourValues(
        hue: _curatedHue,
        brightness: brightness,
        intensity: _curatedIntensity!,
        buttons: _curatedButtons!,
      );
    }
    final (l: _, c: c, h: h) = ColourModel.oklch(listColour);
    final chroma = math.min(ColourModel.cMax, math.max(c, c > 0.004 ? 0.012 : 0.0) * factor);
    final (l: _, c: ac, h: ah) = ColourModel.oklch(accent);
    final b = math.min(ColourModel.isBlue(ah) ? 0.01 : ColourModel.bMax, ac * 0.25 * factor) / ColourModel.bMax;
    return ColourValues(
      hue: h,
      brightness: fixed == null ? brightness : ColourModel.oklch(listColour).l,
      intensity: chroma / ColourModel.cMax,
      buttons: b,
    );
  }
}

/// Perceptual OKLCH colour model for the reHLSW sliders (13 S81, S82).
/// Uses sRGB gamut-clipped OKLCH with lightness-shaped surface chroma, analogous accent harmony,
/// and WCAG-checked neutral ink across the entire brightness sweep.
abstract final class ColourModel {
  static const double darkBelow = 0.565;

  /// Reference background chroma scale used for preset extraction and classic-skin shifts.
  static const double cMax = 0.03;

  /// Reference button chroma scale used for preset extraction and classic-skin shifts.
  static const double bMax = 0.035;

  /// Calibrated surface chroma ceiling at Color intensity 100 % before lightness taper.
  static const double _surfaceCMax = 0.036;

  /// Calibrated button chroma ceiling at Button intensity 100 % (refined, never neon).
  static const double _accentCMax = 0.105;

  /// Calibrated indicator/link chroma ceilings.
  static const double _indicatorCMaxDark = 0.105;
  static const double _indicatorCMaxLight = 0.095;

  /// Analogous hue offset (degrees) applied to accents and indicators for neutral base themes.
  static const double _analogousAccentShift = 14.0;
  static const double _analogousIndicatorShift = 18.0;

  static const ColourPreset rehlswDark = ColourPreset('reHLSW Dark', Color(0xFF232428), Color(0xFF4E5058), 0, fixed: RehlswColors.dark);
  static const ColourPreset rehlswBright = ColourPreset(
    'reHLSW Bright',
    Color(0xFFE8E9EB),
    Color(0xFF5A5E66),
    0,
    fixed: RehlswColors.bright,
  );

  /// The themes Retro Bright and Retro Dark of reHLSW Retro (13 S100v): reHLSW Bright and Dark under the skin's own names.
  static const ColourPreset retroBright = ColourPreset(
    'Retro Bright',
    Color(0xFFE8E9EB),
    Color(0xFF5A5E66),
    0,
    fixed: RehlswColors.bright,
  );
  static const ColourPreset retroDark = ColourPreset('Retro Dark', Color(0xFF232428), Color(0xFF4E5058), 0, fixed: RehlswColors.dark);

  /// The twenty built-in TrackerScheme themes available across all 3 active skins.
  static final List<ColourPreset> presets = <ColourPreset>[
    for (final s in TrackerSchemeRegistry.builtIn) ColourPreset.scheme(s),
  ];

  /// A preset by name: the built-in TrackerSchemes, user `.res` schemes, reHLSW Dark/Bright, Retro Bright/Dark, and legacy aliases.
  static ColourPreset? byName(String name) {
    // 13 S100w: a base saved under the names of before
    if (name == retroBright.name || name == 'Modern Bright') {
      return retroBright;
    }
    if (name == retroDark.name || name == 'Modern' || name == 'Modern Dark') {
      return retroDark;
    }
    if (name == rehlswDark.name) {
      return rehlswDark;
    }
    if (name == rehlswBright.name) {
      return rehlswBright;
    }
    final canonical = plat.Skins.movedTheme(name);
    for (final p in presets) {
      if (p.name == name || p.name == canonical) {
        return p;
      }
    }
    final user = TrackerSchemeRegistry.byName(name);
    if (user != null) {
      return ColourPreset.scheme(user);
    }
    return null;
  }

  /// Blue accent hue range used for legacy preset slider extraction.
  static bool isBlue(double hue) => hue >= 200 && hue <= 290;

  /// Effective harmonious accent hue for [v] over [base].
  /// Curated themes preserve their accent relationship and rotate smoothly with Hue;
  /// neutral designed bases receive a subtle analogous hue shift relative to the surface hue.
  static double accentHue(ColourValues v, ColourPreset base) {
    final h = v.hue.isFinite ? v.hue.clamp(0.0, 360.0) : 0.0;
    if (base._accentHue != null) {
      return (base._accentHue + (h - base.values.hue)) % 360.0;
    }
    if (base.fixed != null) {
      if (base.fixed!.kit != null) {
        return (oklch(base.accent).h + (h - base.values.hue)) % 360.0;
      }
      return (h + _analogousAccentShift) % 360.0;
    }
    final baseList = oklch(base.listColour);
    final ah = oklch(base.accent).h;
    if (baseList.c > 0.001) {
      return (ah + (h - baseList.h)) % 360.0;
    }
    return (h - baseList.h).abs() < 0.5 ? ah : (h + _analogousAccentShift) % 360.0;
  }

  /// Effective harmonious indicator / link hue for [v] over [base].
  static double indicatorHue(ColourValues v, ColourPreset base) {
    final h = v.hue.isFinite ? v.hue.clamp(0.0, 360.0) : 0.0;
    if (base._indicatorHue != null) {
      return (base._indicatorHue + (h - base.values.hue)) % 360.0;
    }
    if (base.fixed != null) {
      return (h + _analogousIndicatorShift) % 360.0;
    }
    return accentHue(v, base);
  }

  /// Calibrated button chroma for the Button intensity slider (0 is pure neutral grey).
  static double buttonChroma(ColourValues v, ColourPreset base) {
    final u = _unit(v.buttons);
    return _accentCMax * (0.85 * u + 0.15 * u * u);
  }

  /// Natural perceptual lightness curve for the main list surface across 0..1 brightness.
  /// Dark mode sweeps velvety obsidian (0.15) to deep charcoal (0.49);
  /// Light mode sweeps warm/cool stone (0.79) to crisp paper white (0.98).
  static double _surfaceL(double brightness, bool dark) {
    if (dark) {
      final u = (brightness / darkBelow).clamp(0.0, 1.0);
      return 0.15 + 0.34 * (0.65 * u + 0.35 * u * u);
    }
    final u = ((brightness - darkBelow) / (1.0 - darkBelow)).clamp(0.0, 1.0);
    return 0.79 + 0.19 * (1.55 * u - 0.55 * u * u);
  }

  /// Smooth lightness-tapered surface chroma so darks stay velvety and lights stay crisp paper.
  static double _surfaceChroma(double listL, double intensity, bool dark) {
    final raw = intensity * _surfaceCMax;
    if (dark) {
      final t = ((listL - 0.15) / 0.34).clamp(0.0, 1.0);
      return raw * (0.72 + 0.28 * t);
    }
    final t = ((listL - 0.79) / 0.19).clamp(0.0, 1.0);
    return raw * (0.88 - 0.48 * t);
  }

  /// Every role from the slider values; [base] provides default preservation and accent relationship (S81).
  /// [borderStyle] replaces the border style of a scheme preset (13 S28c).
  static RehlswColors colours(
    ColourValues v,
    ColourPreset base, {
    String? name,
    bool isRetro = false,
    bool composited = true,
    double opacityScale = 1.0,
    TrackerBorderStyle? borderStyle,
  }) {
    if (base.scheme != null) {
      final scheme = borderStyle == null || borderStyle == base.scheme!.borderStyle
          ? base.scheme!
          : base.scheme!.copyWith(borderStyle: borderStyle);
      final compiled = scheme.compileToRehlswColors(
        isRetro: isRetro,
        composited: composited,
        opacityScale: opacityScale,
        nameOverride: name ?? base.scheme!.name,
      );
      if (v.near(base.values)) {
        return compiled;
      }
      return shift(compiled, base.values, v, name: name ?? 'Custom');
    }
    if (base.fixed != null && v.near(base.values)) {
      final fixed = base.fixed!;
      final named = name == null || name == fixed.name ? fixed : fixed.copyWith(name: name);
      return applyOpacity(named, composited: composited, opacityScale: opacityScale);
    }
    final b = _unit(v.brightness);
    final intensity = _unit(v.intensity);
    final buttons = _unit(v.buttons);
    final h = v.hue.isFinite ? v.hue.clamp(0.0, 360.0) : 0.0;
    final dark = b < darkBelow;
    final listL = _surfaceL(b, dark);
    final cSurf = _surfaceChroma(listL, intensity, dark);
    final microShift = intensity > 0.001 ? 1.0 : 0.0;

    final _Rgb frame, toolbar, side, lst, content;
    if (dark) {
      frame = _fromLch((listL - 0.036).clamp(0.09, 0.46), cSurf * 0.82, h - 3.0 * microShift);
      toolbar = frame;
      lst = _fromLch(listL, cSurf * 0.96, h);
      side = _fromLch((listL + 0.036).clamp(0.16, 0.54), cSurf * 1.06, h + 1.5 * microShift);
      content = _fromLch((listL + 0.060).clamp(0.19, 0.56), cSurf * 1.12, h + 3.0 * microShift);
    } else {
      frame = _fromLch((listL - 0.062).clamp(0.70, 0.92), cSurf * 1.20, h - 3.0 * microShift);
      toolbar = _fromLch((listL - 0.038).clamp(0.73, 0.945), cSurf * 1.10, h - 1.5 * microShift);
      side = _fromLch((listL - 0.026).clamp(0.75, 0.955), cSurf * 1.02, h);
      lst = _fromLch(listL, cSurf * 0.72, h);
      content = _fromLch((listL + 0.012).clamp(0.80, 0.99), cSurf * 0.55, h + 2.0 * microShift);
    }

    // Crisp, temperature-matched ink (chroma <= 0.012), WCAG AA/AAA checked on both primary surfaces.
    final textC = math.min(0.012, cSurf * 0.32);
    var text = _readableLch(dark ? 0.955 : 0.19, textC, h, dark ? content : frame, dark: dark, need: 4.5);
    if (_contrast(text, lst) < 4.5) {
      text = _readableLch(dark ? 0.955 : 0.19, textC, h, lst, dark: dark, need: 4.5);
    }

    // Harmonious interactive accent (controlled purely by Button intensity + Hue/base relationship).
    final accH = accentHue(v, base);
    final accC = buttonChroma(v, base);
    final accL = dark ? (base.accentLightnessDark ?? 0.48) : (base.accentLightnessLight ?? 0.46);
    final acc = _fromLch(accL, accC, accH);

    // Harmonious indicator / link / focus colour, readable at >= 4.5:1 on both content and list.
    final indH = indicatorHue(v, base);
    final indC = math.min(dark ? _indicatorCMaxDark : _indicatorCMaxLight, 0.058 * intensity + 0.048 * buttons);
    var ind = _readableLch(dark ? 0.80 : 0.42, indC, indH, content, dark: dark, need: 4.5);
    if (_contrast(ind, lst) < 4.5) {
      ind = _readableLch(dark ? 0.80 : 0.42, indC, indH, lst, dark: dark, need: 4.5);
    }

    return applyOpacity(
      _derive(
        name ?? base.name,
        dark,
        intensity,
        frame,
        toolbar,
        lst,
        side,
        content,
        text,
        acc,
        ind,
      ),
      composited: composited,
      opacityScale: opacityScale,
    );
  }

  /// Derives a 2003 classic palette with 1 px 3D bevels or wireframes and WCAG AA contrast.
  static RehlswColors classic2003(
    ColourValues v,
    ColourPreset base, {
    required RehlswColors template,
    String? name,
    bool composited = true,
    double opacityScale = 1.0,
  }) {
    if (base.scheme != null) {
      final compiled = base.scheme!.compileToClassic2003(
        template: template,
        composited: composited,
        opacityScale: opacityScale,
        nameOverride: name ?? base.scheme!.name,
      );
      if (v.near(base.values)) {
        return compiled;
      }
      return shift(compiled, base.values, v, name: name ?? 'Custom');
    }
    return applyOpacity(
      _buildClassic2003(v, base, template, name: name),
      composited: composited,
      opacityScale: opacityScale,
    );
  }

  static const Set<String> _surfaceAlphaRoles = <String>{
    'frame',
    'toolbar',
    'sidebar',
    'content',
    'list',
    'raised',
    'input',
    'input-alt',
    'scroll-track',
    'surface/window',
    'surface/title',
    'surface/list',
    'surface/outer',
    'scroll/track',
  };

  /// Scales surface alpha for the Opacity slider while keeping text, icons, selection fills, and 1 px borders sharp.
  /// Returns [c] untouched when [composited] is false or [opacityScale] is 1.0.
  static RehlswColors applyOpacity(RehlswColors c, {required bool composited, required double opacityScale}) {
    final scale = opacityScale.isFinite ? opacityScale.clamp(0.60, 1.0) : 1.0;
    if (!composited || scale >= 0.999) {
      return c;
    }
    return c.mapColors(c.name, (role, col) {
      if (_surfaceAlphaRoles.contains(role) && col.a > 0) {
        return col.withValues(alpha: (col.a * scale).clamp(0.0, 1.0));
      }
      return col;
    });
  }

  /// Opacity slider gradient stops from 60% translucent tint to full opaque surface tone.
  static List<Color> opacityStops(Color surface, {required bool dark}) {
    final opaque = surface.withValues(alpha: 1.0);
    final back = dark ? const Color(0xFF5A6270) : const Color(0xFF9EA6B2);
    return <Color>[Color.alphaBlend(opaque.withValues(alpha: 0.45), back), opaque];
  }

  static double _unit(double x) => x.isFinite ? x.clamp(0.0, 1.0) : 0.0;

  static final Expando<ColourPreset> _presets = Expando<ColourPreset>('base preset');
  static final Expando<_ShiftBase> _shiftBases = Expando<_ShiftBase>('shift base oklch');

  /// A designed theme as a base of the sliders (13 S85a): its list colour, accent and colours.
  static ColourPreset presetOf(RehlswColors c) => _presets[c] ??= ColourPreset(c.name, c.list, c.accent, 0, fixed: c);

  /// Shadows, gloss overlays and fixed tokens never shift with surface hue or brightness.
  static bool _isFixedOrShadow(String role) =>
      role.startsWith('fixed/') ||
      role.startsWith('shadow/') ||
      role.endsWith('-shadow') ||
      role.endsWith('/shadow') ||
      role.contains('/shadow-');

  /// Bevel highlights and shadows keep classic 3D edge separation even near brightness extremes.
  static bool _isBevelLight(String role) => role == 'frame/light' || role == 'etch-light';
  static bool _isBevelDark(String role) => role == 'frame/dark' || role == 'etch-dark';

  /// Text, labels and UI glyphs keep crisp contrast instead of dimming with background brightness (S85b).
  static bool _isForeground(String role) =>
      role == 'text' ||
      role == 'text-secondary' ||
      role == 'text-muted' ||
      role == 'text-disabled' ||
      role == 'link' ||
      role == 'check-mark' ||
      role.startsWith('on-') ||
      role.startsWith('caption-glyph') ||
      role == 'toggle-on-text' ||
      role == 'toggle-off-text' ||
      role == 'toggle-on-bold' ||
      role.startsWith('text/');

  /// Custom on a kit skin (13 S85b): surfaces of [base] shifted from its slider values [from] to [to];
  /// text, glyphs, shadows and gloss keep crisp contrast and flip white/black across [darkBelow].
  /// [accentHue]: the accent colours take this hue (a preset's accent, S85d) instead of turning with the hue.
  static RehlswColors shift(RehlswColors base, ColourValues from, ColourValues to, {String name = 'Custom', double? accentHue}) {
    if (to.near(from) && accentHue == null) {
      return name == base.name ? base : base.copyWith(name: name);
    }
    final targetL = to.brightness.isFinite ? to.brightness.clamp(0.0, 1.0) : from.brightness;
    final dark = targetL < darkBelow;
    final flip = dark != base.isDark;
    final dh = (to.hue.isFinite ? to.hue : from.hue) - from.hue;
    final dl = targetL - from.brightness;
    final sb = _shiftBases[base] ??= _ShiftBase(base);
    final baseAccent = sb.accentHue;
    final fromButtons = _unit(from.buttons), toButtons = _unit(to.buttons);
    final fromIntensity = _unit(from.intensity), toIntensity = _unit(to.intensity);
    double chroma(double c, double was, double now, double max) => was > 0.001 ? c * (now / was) : c + (now - was) * max;

    final memo = <(int, int), Color>{};
    // the classic skins draw their accent (the 2003 gold) as text: it flips with the mode like text (S85e)
    final goldText = base.kit?.classic != null ? base.accent.toARGB32() : null;
    Color one(String role, Color col) {
      if (_isFixedOrShadow(role)) {
        return col;
      }
      final argb = col.toARGB32();
      final fg = _isForeground(role) || argb == goldText;
      final bevelTag = dl.abs() > 1e-4 ? (_isBevelLight(role) ? 1 : (_isBevelDark(role) ? 2 : 0)) : 0;
      final key = (argb, (fg ? 1 : 0) | (bevelTag << 1));
      final hit = memo[key];
      if (hit != null) {
        return hit;
      }
      final t = sb.tone(argb, col);
      if (t.signal) {
        return memo[key] = col; // a signal colour: pings, danger, capacity
      }
      if (fg) {
        // text keeps its lightness (flipped with the mode); a gold text (chroma 0.06 or more in the accent family) follows
        // Button intensity, other text Color intensity; the base values give it back
        final nl = flip ? (1.0 - t.l).clamp(0.14, 0.96) : t.l;
        final gold = t.accent && t.c >= 0.06;
        final nc = t.c <= 0.002 ? 0.0 : (gold ? chroma(t.c, fromButtons, toButtons, bMax) : chroma(t.c, fromIntensity, toIntensity, cMax));
        final nh = gold && accentHue != null ? accentHue + (t.h - baseAccent) : t.h + dh;
        return memo[key] = _fromLch(nl, math.max(0.0, nc), nh % 360).color.withValues(alpha: col.a);
      }
      // the accent family by Button intensity, every other surface by Color intensity (S85b, S85e)
      final nc = t.accent ? chroma(t.c, fromButtons, toButtons, bMax) : chroma(t.c, fromIntensity, toIntensity, cMax);
      final nh = t.accent && accentHue != null ? accentHue + (t.h - baseAccent) : t.h + dh;
      final double nl;
      if (dl.abs() <= 1e-4) {
        nl = t.l;
      } else if (bevelTag == 1) {
        nl = (t.l + dl).clamp(0.12, 0.99);
      } else if (bevelTag == 2) {
        nl = (t.l + dl).clamp(0.02, 0.86);
      } else {
        nl = (t.l + dl).clamp(0.05, 0.94);
      }
      return memo[key] = _fromLch(nl, math.max(0.0, nc), nh % 360).color.withValues(alpha: col.a);
    }

    final moved = base.mapColors(name, one);
    // readable text on the moved list (S82) without a second full mapColors allocation; a base below 4.5:1 keeps its own
    final backing = dark ? const Color(0xFF08090C) : const Color(0xFFE8E9EB);
    final list = _Rgb.of(Color.alphaBlend(moved.list, backing));
    final baseList = _Rgb.of(Color.alphaBlend(base.list, backing));
    Color readable(Color t, Color was) {
      final need = math.min(4.5, _contrast(_Rgb.of(was), baseList));
      return _readable(_Rgb.of(t), list, dark, need: need).color.withValues(alpha: t.a);
    }
    return moved.copyWith(
      isDark: dark,
      text: readable(moved.text, base.text),
      textSecondary: readable(moved.textSecondary, base.textSecondary),
      textMuted: readable(moved.textMuted, base.textMuted),
    );
  }

  /// Moves OKLCH lightness [startL] toward light (dark mode) or dark (light mode) until contrast
  /// against [bg] reaches [need], preserving hue and only tapering chroma if needed at the extreme.
  static _Rgb _readableLch(double startL, double chroma, double hue, _Rgb bg, {required bool dark, double need = 4.5}) {
    final first = _fromLch(startL, chroma, hue);
    if (_contrast(first, bg) >= need) {
      return first;
    }
    final targetL = dark ? 0.99 : 0.08;
    var lo = 0.0, hi = 1.0;
    _Rgb? best;
    for (var i = 0; i < 12; i++) {
      final mid = (lo + hi) * 0.5;
      final ll = startL + (targetL - startL) * mid;
      final cc = chroma * (1.0 - 0.5 * mid);
      final probe = _fromLch(ll, cc, hue);
      if (_contrast(probe, bg) >= need) {
        best = probe;
        hi = mid;
      } else {
        lo = mid;
      }
    }
    if (best != null) {
      return best;
    }
    return _readable(_fromLch(targetL, chroma * 0.4, hue), bg, dark, need: need);
  }

  /// S82: the text moves toward pure white (Dark) or black (Bright) until it has [need] contrast on [list].
  static _Rgb _readable(_Rgb text, _Rgb list, bool dark, {double need = 4.5}) {
    final end = dark ? const _Rgb(255, 255, 255) : const _Rgb(0, 0, 0);
    for (var i = 0; i <= 20; i++) {
      final t = i == 0 ? text : _okMix(text, end, i / 20);
      if (_contrast(t, list) >= need) {
        return t;
      }
    }
    return end;
  }

  static RehlswColors _derive(
    String name,
    bool dark,
    double intensity,
    _Rgb frame,
    _Rgb toolbar,
    _Rgb lst,
    _Rgb side,
    _Rgb content,
    _Rgb text,
    _Rgb acc,
    _Rgb ind,
  ) {
    final base = dark ? RehlswColors.dark : RehlswColors.bright;
    Color m(_Rgb a, _Rgb b, double t) => _okMix(a, b, t).color;
    Color sh(_Rgb a, {double dl = 0, double cMul = 1.0}) => _okShift(a, dl: dl, cMul: cMul).color;

    // Text hierarchy: secondary and muted stay strictly legible while preserving crisp visual hierarchy.
    final secBase = _okMix(text, lst, dark ? 0.24 : 0.27);
    final secOk = _contrast(secBase, content) >= 4.5 ? secBase : _readable(secBase, content, dark, need: 4.5);
    final textSec = _contrast(secOk, lst) >= 4.5 ? secOk : _readable(secOk, lst, dark, need: 4.5);

    final mutedBase = _okMix(text, lst, dark ? 0.36 : 0.39);
    final mutOk = _contrast(mutedBase, content) >= 4.5 ? mutedBase : _readable(mutedBase, content, dark, need: 4.5);
    final textMut = _contrast(mutOk, lst) >= 4.5 ? mutOk : _readable(mutOk, lst, dark, need: 4.5);

    // Selection tint: tasteful harmonious wash with consistent elevation and guaranteed text readability.
    final selMix = (dark ? 0.16 : 0.14) + 0.08 * intensity;
    final selHoverMix = (dark ? 0.23 : 0.20) + 0.08 * intensity;
    final selTint = _oklch(_okMix(lst, ind, selMix));
    final selHoverTint = _oklch(_okMix(lst, ind, selHoverMix));
    final lstL = _oklch(lst).l;
    final selection = _fromLch(
      dark ? (lstL + 0.095).clamp(0.22, 0.52) : (lstL - 0.085).clamp(0.67, 0.90),
      selTint.c * 1.05,
      selTint.h,
    );
    final selectionHover = _fromLch(
      dark ? (lstL + 0.125).clamp(0.25, 0.54) : (lstL - 0.115).clamp(0.64, 0.87),
      selHoverTint.c * 1.10,
      selHoverTint.h,
    );

    // Borders & floating surfaces.
    final border = m(lst, text, 0.22);
    final menuBg = dark ? _okShift(frame, dl: -0.045, cMul: 0.90) : _okShift(lst, dl: 0.024, cMul: 0.55);
    final tooltipBg = dark ? _okShift(frame, dl: -0.055, cMul: 0.85) : _okMix(text, lst, 0.12);
    final inputBg = dark ? frame : _okShift(lst, dl: 0.028, cMul: 0.45);

    return base.copyWith(
      name: name,
      isDark: dark,
      frame: frame.color,
      toolbar: toolbar.color,
      sidebar: side.color,
      list: lst.color,
      content: content.color,
      raised: m(content, text, dark ? 0.13 : 0.18),
      separator: m(content, text, dark ? 0.13 : 0.18),
      hover: m(side, text, dark ? 0.075 : 0.085),
      selection: selection.color,
      selectionHover: selectionHover.color,
      input: inputBg.color,
      inputAlt: dark ? sh(content, dl: 0.025) : inputBg.color,
      secondaryButton: dark ? sh(content, dl: 0.045, cMul: 1.02) : sh(lst, dl: -0.060, cMul: 1.06),
      secondaryHover: dark ? sh(content, dl: 0.080, cMul: 1.05) : sh(lst, dl: -0.095, cMul: 1.08),
      secondaryPressed: dark ? sh(content, dl: -0.020, cMul: 0.95) : sh(lst, dl: -0.130, cMul: 1.08),
      text: text.color,
      textSecondary: textSec.color,
      textMuted: textMut.color,
      textDisabled: m(text, lst, 0.56),
      accent: acc.color,
      accentHover: dark ? sh(acc, dl: 0.055, cMul: 1.05) : sh(acc, dl: -0.050, cMul: 1.04),
      accentPressed: dark ? sh(acc, dl: -0.055, cMul: 0.94) : sh(acc, dl: -0.095, cMul: 0.92),
      onAccent: _on(acc).color,
      onPrimary: _on(acc).color,
      indicator: ind.color,
      link: ind.color,
      focus: ind.color,
      bar: ind.color,
      switchOn: ind.color,
      checkOn: ind.color,
      toggleBar: ind.color,
      menu: menuBg.color,
      tooltip: tooltipBg.color,
      menuSeparator: m(menuBg, text, dark ? 0.12 : 0.16),
      switchOff: m(content, text, dark ? 0.20 : 0.22),
      track: m(content, text, dark ? 0.20 : 0.22),
      thumb: m(side, text, dark ? 0.20 : 0.28),
      thumbHover: m(side, text, dark ? 0.30 : 0.36),
      thumbPressed: m(side, text, dark ? 0.40 : 0.44),
      scrollTrack: side.color,
      star: textMut.color,
      bots: m(text, lst, 0.56),
      logoHead: textSec.color,
      logoNine: text.color,
      captionGlyph: textSec.color,
      captionGlyphHover: text.color,
      captionText: textMut.color,
      captionPressed: m(frame, text, 0.09),
      checkMark: _on(ind).color,
      knobOn: _on(ind).color,
      knobOff: dark ? textMut.color : lst.color,
      toggleOff: dark ? sh(content, dl: 0.045, cMul: 1.02) : sh(lst, dl: -0.060, cMul: 1.06),
      toggleOffHover: dark ? sh(content, dl: 0.080, cMul: 1.05) : sh(lst, dl: -0.095, cMul: 1.08),
      toggleOffPressed: dark ? sh(content, dl: -0.020, cMul: 0.95) : sh(lst, dl: -0.130, cMul: 1.08),
      toggleOffText: text.color,
      toggleOn: dark ? sh(lst, dl: -0.035, cMul: 0.95) : m(text, lst, 0.18),
      toggleOnHover: dark ? sh(lst, dl: -0.015, cMul: 0.98) : m(text, lst, 0.26),
      toggleOnText: dark ? text.color : lst.color,
      toggleOnBold: const Color(0x00000000),
      etchDark: dark ? sh(frame, dl: -0.045, cMul: 0.90) : m(frame, text, 0.20),
      etchLight: dark ? m(side, text, 0.075) : sh(lst, dl: 0.035, cMul: 0.45),
      tooltipText: dark ? text.color : lst.color,
      controlBorder: dark ? null : border,
      inputBorder: dark ? null : border,
      menuBorder: dark ? null : border,
      inputBorderHover: dark ? null : m(lst, text, 0.40),
      inputBorderFocus: dark ? null : ind.color,
    );
  }

  /// Hue track: gamut-clipped OKLCH(0.72, 0.13, 0..360) in 30 degree stops.
  static final List<Color> hueStops = <Color>[for (var i = 0; i < 13; i++) _fromLch(0.72, 0.13, i * 30.0).color];

  /// Brightness track: near black to near white.
  static final List<Color> brightnessStops = <Color>[for (var i = 0; i < 5; i++) _fromLch(0.1 + 0.88 * i / 4, 0, 0).color];

  /// Colour intensity track: grey to a refined tint of [hue].
  static List<Color> intensityStops(double hue) => <Color>[_fromLch(0.70, 0, 0).color, _fromLch(0.70, 0.075, hue).color];

  /// Button intensity track: grey to the calibrated button tint of the accent [hue].
  static List<Color> buttonStops(double hue, {required bool dark}) {
    final l = dark ? 0.48 : 0.46;
    return <Color>[_fromLch(l, 0, 0).color, _fromLch(l, _accentCMax, hue).color];
  }

  /// OKLCH of a colour: L, chroma, hue in degrees.
  static ({double l, double c, double h}) oklch(Color c) => _oklch(_Rgb.of(c));

  /// Gamut-clipped OKLCH to sRGB colour.
  static Color fromLch(double l, double c, double h) => _fromLch(l, c, h).color;

  /// WCAG contrast of two colours.
  static double contrast(Color a, Color b) => _contrast(_Rgb.of(a), _Rgb.of(b));

  static const double _radToDeg = 180.0 / math.pi, _degToRad = math.pi / 180.0;

  static double _lin(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

  static double _gam(double v) {
    final x = math.max(0.0, math.min(1.0, v));
    return x <= 0.0031308 ? 12.92 * x : 1.055 * math.pow(x, 1 / 2.4).toDouble() - 0.055;
  }

  static double _cbrt(double x) => x < 0 ? -math.pow(-x, 1 / 3).toDouble() : math.pow(x, 1 / 3).toDouble();

  static ({double l, double a, double b}) _oklab(_Rgb c) {
    final r = _lin(c.r / 255), g = _lin(c.g / 255), b = _lin(c.b / 255);
    final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return (
      l: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
      a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
      b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    );
  }

  static ({double l, double c, double h}) _oklch(_Rgb c) {
    final lab = _oklab(c);
    return (l: lab.l, c: math.sqrt(lab.a * lab.a + lab.b * lab.b), h: (math.atan2(lab.b, lab.a) * _radToDeg) % 360);
  }

  static (double, double, double) _oklabToLinRgb(double ll, double a, double b) {
    final l1 = ll + 0.3963377774 * a + 0.2158037573 * b;
    final m1 = ll - 0.1055613458 * a - 0.0638541728 * b;
    final s1 = ll - 0.0894841775 * a - 1.2914855480 * b;
    final l = l1 * l1 * l1;
    final m = m1 * m1 * m1;
    final s = s1 * s1 * s1;
    return (
      4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    );
  }

  static bool _inGamut(double r, double g, double b) =>
      r >= -1e-7 && r <= 1.0 + 1e-7 && g >= -1e-7 && g <= 1.0 + 1e-7 && b >= -1e-7 && b <= 1.0 + 1e-7;

  /// Converts OKLCH to sRGB with chroma bisection gamut clipping so lightness [ll] and hue [h] stay exact.
  static _Rgb _fromLch(double ll, double c, double h) {
    final cl = ll.isFinite ? ll.clamp(0.0, 1.0) : 0.0;
    if (cl <= 0.0) {
      return const _Rgb(0, 0, 0);
    }
    if (cl >= 1.0) {
      return const _Rgb(255, 255, 255);
    }
    final cc = c.isFinite && c > 0.0 ? c : 0.0;
    final rad = (h.isFinite ? h : 0.0) * _degToRad;
    final cosH = math.cos(rad), sinH = math.sin(rad);
    var (r, g, b) = _oklabToLinRgb(cl, cc * cosH, cc * sinH);
    if (!_inGamut(r, g, b)) {
      var lo = 0.0, hi = cc;
      for (var i = 0; i < 14; i++) {
        final mid = (lo + hi) * 0.5;
        final (mr, mg, mb) = _oklabToLinRgb(cl, mid * cosH, mid * sinH);
        if (_inGamut(mr, mg, mb)) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      (r, g, b) = _oklabToLinRgb(cl, lo * cosH, lo * sinH);
    }
    return _Rgb.unit(_gam(r), _gam(g), _gam(b));
  }

  /// Perceptually uniform mix in OKLab with gamut-safe fallback.
  static _Rgb _okMix(_Rgb a, _Rgb b, double t) {
    final u = t.clamp(0.0, 1.0);
    final la = _oklab(a), lb = _oklab(b);
    final ll = la.l + (lb.l - la.l) * u;
    final aa = la.a + (lb.a - la.a) * u;
    final bb = la.b + (lb.b - la.b) * u;
    final (r, g, bl) = _oklabToLinRgb(ll, aa, bb);
    if (_inGamut(r, g, bl)) {
      return _Rgb.unit(_gam(r), _gam(g), _gam(bl));
    }
    return _fromLch(ll, math.sqrt(aa * aa + bb * bb), (math.atan2(bb, aa) * _radToDeg) % 360.0);
  }

  /// Perceptually uniform lightness/chroma shift in OKLCH with gamut clipping.
  static _Rgb _okShift(_Rgb col, {double dl = 0.0, double cMul = 1.0}) {
    final lch = _oklch(col);
    return _fromLch((lch.l + dl).clamp(0.0, 1.0), math.max(0.0, lch.c * cMul), lch.h);
  }

  static double _lum(_Rgb c) {
    double ch(int x) {
      final v = x / 255;
      return v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    }

    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  static double _contrast(_Rgb a, _Rgb b) {
    final x = _lum(a), y = _lum(b);
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
  }

  static _Rgb _on(_Rgb c) {
    final y = _lum(c);
    return 1.05 / (y + 0.05) >= (y + 0.05) / 0.05 ? const _Rgb(255, 255, 255) : const _Rgb(0x14, 0x15, 0x18);
  }
}

/// An 8 bit colour.
@immutable
class _Rgb {
  const _Rgb(this.r, this.g, this.b);

  factory _Rgb.of(Color c) {
    final v = c.toARGB32();
    return _Rgb((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);
  }

  /// Half-to-even rounding to 8-bit sRGB channels.
  factory _Rgb.unit(double r, double g, double b) => _Rgb(_byte(r), _byte(g), _byte(b));

  final int r, g, b;

  Color get color => Color(0xFF000000 | (r << 16) | (g << 8) | b);

  static int _byte(double v) {
    final x = v * 255;
    final y = x.isNaN ? 0.0 : math.max(0.0, math.min(255.0, x));
    final f = y.floorToDouble();
    final d = y - f;
    final n = d > 0.5 ? f + 1 : (d < 0.5 ? f : (f.toInt().isEven ? f : f + 1));
    return n.toInt();
  }
}

final class _BaseTone {
  const _BaseTone(this.l, this.c, this.h, this.accent, this.signal);
  final double l, c, h;
  final bool accent, signal;
}

/// Cached OKLCH breakdown of a base theme's colours so repeated slider steps skip recomputing oklch().
final class _ShiftBase {
  _ShiftBase(RehlswColors base) : accentHue = ColourModel.oklch(base.accent).h, accentChroma = ColourModel.oklch(base.accent).c;

  final double accentHue, accentChroma;
  final Map<int, _BaseTone> _tones = <int, _BaseTone>{};

  static double _hueGap(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  _BaseTone tone(int argb, Color col) => _tones[argb] ??= () {
    final (l: l, c: c, h: h) = ColourModel.oklch(col);
    // the accent's own family (S85b): a surface tinted near the accent hue (2003 olive under gold) is none
    final accent = c >= 0.02 && c >= 0.4 * accentChroma && _hueGap(h, accentHue) <= 15;
    return _BaseTone(l, c, h, accent, !accent && c > 0.08);
  }();
}
