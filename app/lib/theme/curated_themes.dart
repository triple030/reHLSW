part of 'colour_model.dart';

/// Derives a complete 2003 classic skin palette with crisp 1 px 3D bevels and WCAG AA contrast
/// from OKLCH slider values [v] over a curated [base], preserving the 2003 pixel kit and signals.
RehlswColors _buildClassic2003(ColourValues v, ColourPreset base, RehlswColors template, {String? name}) {
  final b = ColourModel._unit(v.brightness);
  final intensity = ColourModel._unit(v.intensity);
  final buttons = ColourModel._unit(v.buttons);
  final h = v.hue.isFinite ? v.hue.clamp(0.0, 360.0) : 0.0;
  final dark = b < ColourModel.darkBelow;
  final listL = ColourModel._surfaceL(b, dark);
  final cSurf = ColourModel._surfaceChroma(listL, intensity, dark);

  final _Rgb win, lst, bevelLight, bevelDark, track, defaultOutline, focusDots;
  if (dark) {
    lst = ColourModel._fromLch(listL, cSurf * 0.94, h);
    final winL = (listL + 0.062).clamp(0.22, 0.54);
    win = ColourModel._fromLch(winL, cSurf * 1.08, h);
    bevelLight = ColourModel._fromLch((winL + 0.185).clamp(0.42, 0.76), cSurf * 0.85, h);
    bevelDark = ColourModel._fromLch((winL - 0.145).clamp(0.07, 0.36), cSurf * 0.82, h);
    track = ColourModel._fromLch((winL + 0.035).clamp(0.25, 0.58), cSurf * 1.05, h);
    defaultOutline = const _Rgb(0, 0, 1);
    focusDots = const _Rgb(0, 0, 0);
  } else {
    final winL = (listL - 0.065).clamp(0.77, 0.90);
    win = ColourModel._fromLch(winL, cSurf * 1.15, h);
    lst = ColourModel._fromLch((listL + 0.015).clamp(0.84, 0.98), cSurf * 0.55, h);
    bevelLight = ColourModel._fromLch((winL + 0.115).clamp(0.955, 0.995), cSurf * 0.25, h);
    bevelDark = ColourModel._fromLch((winL - 0.255).clamp(0.46, 0.65), cSurf * 1.05, h);
    track = ColourModel._fromLch((winL - 0.045).clamp(0.70, 0.86), cSurf * 1.10, h);
    defaultOutline = ColourModel._fromLch(0.22, cSurf * 0.6, h);
    focusDots = defaultOutline;
  }

  // Readable high-emphasis ink (s.white: button labels, active title, input text, selection text, checkmarks).
  final textC = math.min(0.010, cSurf * 0.28);
  var inkWhite = ColourModel._readableLch(dark ? 0.975 : 0.15, textC * 0.6, h, win, dark: dark, need: 4.5);
  if (ColourModel._contrast(inkWhite, lst) < 4.5) {
    inkWhite = ColourModel._readableLch(dark ? 0.975 : 0.15, textC * 0.6, h, lst, dark: dark, need: 4.5);
  }

  // Primary text (s.base).
  var text = ColourModel._readableLch(dark ? 0.91 : 0.20, textC, h, win, dark: dark, need: 4.5);
  if (ColourModel._contrast(text, lst) < 4.5) {
    text = ColourModel._readableLch(dark ? 0.91 : 0.20, textC, h, lst, dark: dark, need: 4.5);
  }

  // Secondary (s.dim) and muted (s.dimList) text, both WCAG AA on window and list.
  final secSeed = ColourModel._okMix(text, win, dark ? 0.22 : 0.24);
  var textSec = ColourModel._contrast(secSeed, win) >= 4.5 ? secSeed : ColourModel._readable(secSeed, win, dark, need: 4.5);
  if (ColourModel._contrast(textSec, lst) < 4.5) {
    textSec = ColourModel._readable(textSec, lst, dark, need: 4.5);
  }

  final mutSeed = ColourModel._okMix(text, win, dark ? 0.32 : 0.34);
  var textMut = ColourModel._contrast(mutSeed, win) >= 4.5 ? mutSeed : ColourModel._readable(mutSeed, win, dark, need: 4.5);
  if (ColourModel._contrast(textMut, lst) < 4.5) {
    textMut = ColourModel._readable(textMut, lst, dark, need: 4.5);
  }

  final textDis = ColourModel._okMix(win, text, dark ? 0.42 : 0.44);
  final noteUnavail = ColourModel._okMix(win, text, dark ? 0.26 : 0.32);

  // Theme accent / 2003 gold (headings, selected tab, links, focus, lock icon): readable on window and list,
  // and high contrast with onAccent.
  final accH = ColourModel.accentHue(v, base);
  final indH = ColourModel.indicatorHue(v, base);
  final accC = ColourModel.buttonChroma(v, base);
  final indC = math.min(
    dark ? ColourModel._indicatorCMaxDark : ColourModel._indicatorCMaxLight,
    0.055 * intensity + 0.050 * buttons,
  );
  var gold = ColourModel._readableLch(dark ? 0.80 : 0.40, indC, indH, win, dark: dark, need: 4.5);
  if (ColourModel._contrast(gold, lst) < 4.5) {
    gold = ColourModel._readableLch(dark ? 0.80 : 0.40, indC, indH, lst, dark: dark, need: 4.5);
  }
  final onGold = ColourModel._on(gold);

  // Selection fill: distinct accented highlight where both inkWhite and text read at >= 4.5:1.
  var selL = dark ? (listL + 0.15).clamp(0.30, 0.50) : (ColourModel._oklch(win).l - 0.075).clamp(0.75, 0.84);
  final selC = accC * (dark ? 0.78 : 0.45);
  var sel = ColourModel._fromLch(selL, selC, accH);
  for (var i = 0; i < 16; i++) {
    if (ColourModel._contrast(inkWhite, sel) >= 4.5 && ColourModel._contrast(text, sel) >= 4.5) {
      break;
    }
    selL = dark ? (selL - 0.025).clamp(0.14, 0.50) : (selL + 0.025).clamp(0.75, 0.94);
    sel = ColourModel._fromLch(selL, selC, accH);
  }

  // Caution / error note readable on window surface.
  final caution = ColourModel._readableLch(dark ? 0.74 : 0.44, 0.13, 24.0, win, dark: dark, need: 4.5);

  // Grip, logo and scrollbar arrow edge ramps derived cleanly from the bevel and text tones.
  final logoDim = ColourModel._okMix(win, bevelLight, dark ? 0.72 : 0.0);
  final logoDimFinal = dark ? logoDim : ColourModel._okMix(win, bevelDark, 0.65);
  final logoBright = dark ? ColourModel._okMix(win, inkWhite, 0.62) : ColourModel._okMix(win, inkWhite, 0.82);
  final gripShadow = dark ? ColourModel._okMix(win, bevelLight, 0.52) : ColourModel._okMix(win, bevelDark, 0.78);
  final gripMid = dark ? ColourModel._okMix(win, bevelLight, 0.72) : ColourModel._okMix(win, bevelDark, 0.45);
  final grip2 = dark ? ColourModel._okMix(win, bevelLight, 0.86) : ColourModel._okMix(win, bevelDark, 0.60);
  final grip3Shadow = dark ? ColourModel._okMix(win, bevelLight, 0.66) : ColourModel._okMix(win, bevelDark, 0.70);
  final grip3Light = dark ? ColourModel._okMix(win, bevelLight, 0.90) : ColourModel._okMix(win, bevelLight, 0.85);

  final arrowEdge1 = ColourModel._okMix(track, textSec, 0.76);
  final arrowEdge2 = ColourModel._okMix(track, textSec, 0.84);
  final arrowEdge3 = ColourModel._okMix(track, textSec, 0.62);
  final arrowEdge4 = ColourModel._okMix(track, textSec, 0.54);
  final arrowEdge5 = ColourModel._okMix(track, textSec, 0.90);
  final arrowEdge6 = ColourModel._okMix(track, textSec, 0.68);
  final arrowEdge7 = ColourModel._okMix(track, textSec, 0.88);

  final captionGlyph = dark ? bevelLight : textSec;
  final goldHover = ColourModel._okShift(gold, dl: dark ? 0.04 : -0.04);
  final goldPressed = ColourModel._okShift(gold, dl: dark ? -0.04 : -0.08);
  final switchOff = ColourModel._okMix(win, text, 0.22);
  final captionPressed = ColourModel._okMix(win, bevelDark, 0.35);

  final roles = <String, Color>{
    // Extra tokens for 2003 kit + S3 palette.
    'surface/window': win.color,
    'surface/title': win.color,
    'surface/list': lst.color,
    'surface/outer': lst.color,
    'frame/light': bevelLight.color,
    'frame/dark': bevelDark.color,
    'frame/default': defaultOutline.color,
    'focus/dots': focusDots.color,
    'scroll/track': track.color,
    'selection/fill': sel.color,
    'accent/gold': gold.color,
    'text/white': inkWhite.color,
    'text/primary': text.color,
    'text/dim': textSec.color,
    'text/dim-list': textMut.color,
    'text/disabled': textDis.color,
    'text/note-unavailable': noteUnavail.color,
    'glyph/logo': logoDimFinal.color,
    'glyph/logo-bright': logoBright.color,
    'grip/stripe-1-shadow': gripShadow.color,
    'grip/stripe-1-mid': gripMid.color,
    'grip/stripe-2': grip2.color,
    'grip/stripe-3-shadow': grip3Shadow.color,
    'grip/stripe-3-light': grip3Light.color,
    'glyph/arrow-edge-1': arrowEdge1.color,
    'glyph/arrow-edge-2': arrowEdge2.color,
    'glyph/arrow-edge-3': arrowEdge3.color,
    'glyph/arrow-edge-4': arrowEdge4.color,
    'glyph/arrow-edge-5': arrowEdge5.color,
    'glyph/arrow-edge-6': arrowEdge6.color,
    'glyph/arrow-edge-7': arrowEdge7.color,
    'data/warning': caution.color,
    // Standard RehlswColors roles.
    'frame': win.color,
    'sidebar': win.color,
    'content': win.color,
    'raised': win.color,
    'menu': win.color,
    'toolbar': win.color,
    'secondary-button': win.color,
    'secondary-pressed': win.color,
    'thumb': win.color,
    'thumb-hover': win.color,
    'thumb-pressed': win.color,
    'toggle-off': win.color,
    'toggle-off-hover': win.color,
    'toggle-off-pressed': win.color,
    'toggle-on': win.color,
    'toggle-on-hover': win.color,
    'list': lst.color,
    'hover': lst.color,
    'input': lst.color,
    'input-alt': lst.color,
    'secondary-hover': lst.color,
    'tooltip': lst.color,
    'selection': sel.color,
    'selection-hover': sel.color,
    'check-on': sel.color,
    'separator': bevelDark.color,
    'menu-separator': bevelDark.color,
    'edge': bevelDark.color,
    'control-border': bevelDark.color,
    'input-border': bevelDark.color,
    'menu-border': bevelDark.color,
    'etch-dark': bevelDark.color,
    'etch-light': bevelLight.color,
    'input-border-focus': bevelLight.color,
    'input-border-hover': bevelLight.color,
    'text': text.color,
    'toggle-off-text': text.color,
    'text-secondary': textSec.color,
    'text-muted': textMut.color,
    'text-disabled': textDis.color,
    'accent': gold.color,
    'accent-hover': goldHover.color,
    'accent-pressed': goldPressed.color,
    'indicator': gold.color,
    'link': gold.color,
    'focus': gold.color,
    'star': gold.color,
    'toggle-on-text': gold.color,
    'on-accent': onGold.color,
    'on-primary': onGold.color,
    'knob-on': onGold.color,
    'on-secondary': inkWhite.color,
    'caption-glyph': captionGlyph.color,
    'caption-glyph-hover': inkWhite.color,
    'caption-text': inkWhite.color,
    'check-mark': inkWhite.color,
    'check-hover': inkWhite.color,
    'tooltip-text': inkWhite.color,
    'scroll-track': track.color,
    'logo-head': logoDimFinal.color,
    'logo-nine': logoBright.color,
    'caution': caution.color,
    'switch-off': switchOff.color,
    'track': switchOff.color,
    'switch-hover-off': ColourModel._okMix(win, text, 0.28).color,
    'switch-pressed-off': ColourModel._okMix(win, text, 0.34).color,
    'switch-on': gold.color,
    'switch-pressed-on': goldPressed.color,
    'check-pressed': textSec.color,
    'knob-off': textSec.color,
    'caption-pressed': captionPressed.color,
    'toggle-on-a': switchOff.color,
    'toggle-on-border': bevelDark.color,
    'toggle-on-c': text.color,
    'toggle-on-c-text': lst.color,
    'toggle-bar': inkWhite.color,
    'bots': textMut.color,
  };

  return template.mapColors(name ?? base.name, (role, col) => roles[role] ?? col).copyWith(isDark: dark);
}
