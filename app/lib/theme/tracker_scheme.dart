import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show DebugLog;
import 'package:rehlsw_platform/pure.dart' as plat;

import 'colour_model.dart';
import 'tokens.g.dart';

part 'tracker_scheme_res.dart';
part 'tracker_scheme_yaml.dart';
part 'tracker_schemes_builtin.dart';

/// Border rendering geometry for a VGUI2-style [TrackerScheme].
enum TrackerBorderStyle {
  /// Classic 1 px 3D bevel (bright top/left, dark bottom/right).
  bevel3d,

  /// Crisp 1 px flat wireframe or high-contrast glass outline.
  wireframe1px,

  /// Low-contrast modern hairline borders.
  subtle,
}

/// VGUI2-style color scheme inspired by Half-Life `TrackerScheme.res` and `ClientScheme.res`.
/// Holds independent RGBA colors (`0..255` alpha), semantic bindings, and border geometry.
@immutable
class TrackerScheme {
  const TrackerScheme({
    required this.name,
    required this.isDark,
    required this.colors,
    this.settings = const <String, String>{},
    this.borderStyle = TrackerBorderStyle.bevel3d,
    this.backingColor,
  });

  final String name;
  final bool isDark;

  /// Named RGBA colors (full `0..255` alpha channel).
  final Map<String, Color> colors;

  /// Semantic VGUI2 bindings (e.g. `Frame.BgColor -> ControlBG` or inline `"R G B A"`).
  final Map<String, String> settings;

  final TrackerBorderStyle borderStyle;

  /// Opaque fallback backing color used when desktop compositing is unavailable (`composited: false`).
  final Color? backingColor;

  /// True when any primary surface carries alpha below 255.
  bool get hasTranslucentSurfaces {
    for (final k in const <String>['WindowBG', 'ControlBG', 'ControlDarkBG', 'SidebarBG', 'ContentBG', 'ListBG']) {
      final c = lookupColor(k);
      if (c != null && ((c.toARGB32() >>> 24) & 0xFF) < 255) {
        return true;
      }
    }
    return false;
  }

  /// Resolves a named color or semantic setting key (case-insensitive), following up to 4 references.
  Color? lookupColor(String key) {
    var cur = key;
    for (var depth = 0; depth < 4; depth++) {
      final direct = _getIgnoreCase(colors, cur);
      if (direct != null) {
        return direct;
      }
      final ref = _getIgnoreCase(settings, cur);
      if (ref == null) {
        return null;
      }
      final inline = parseRgba(ref);
      if (inline != null) {
        return inline;
      }
      cur = ref.trim();
    }
    return _getIgnoreCase(colors, cur);
  }

  /// Resolves the first matching key from [keys], or returns [fallback].
  Color resolveFirst(List<String> keys, {required Color fallback}) {
    for (final k in keys) {
      final hit = lookupColor(k);
      if (hit != null) {
        return hit;
      }
    }
    return fallback;
  }

  /// Effective opaque backing tone for non-composited blending and contrast reference.
  Color get resolvedBacking => backingColor ?? (isDark ? const Color(0xFF08090C) : const Color(0xFFE8E9EB));

  /// Baseline OKLCH slider values derived deterministically from this scheme.
  ColourValues get baseSliderValues {
    final back = resolvedBacking;
    final listRaw = resolveFirst(const <String>['ListBG', 'ListPanel.BgColor', 'ControlDarkBG'], fallback: back);
    final ctrlRaw = resolveFirst(const <String>['ControlBG', 'Frame.BgColor', 'WindowBG'], fallback: listRaw);
    final listOp = Color.alphaBlend(listRaw, back);
    final ctrlOp = Color.alphaBlend(ctrlRaw, back);
    final listLch = ColourModel.oklch(listOp);
    final ctrlLch = ColourModel.oklch(ctrlOp);
    final accRaw = resolveFirst(
      const <String>['AccentColor', 'ButtonArmedBgColor', 'SelectionBG', 'LinkColor', 'BorderSelection'],
      fallback: ctrlOp,
    );
    final accLch = ColourModel.oklch(accRaw.withValues(alpha: 1.0));
    final hueSource = ctrlLch.c >= listLch.c ? ctrlLch : listLch;
    final hue = hueSource.c > 0.002 ? hueSource.h : (accLch.c > 0.002 ? accLch.h : 220.0);
    final double brightness;
    if (isDark) {
      final u = ((listLch.l - 0.12) / 0.40).clamp(0.02, 0.96);
      brightness = (u * (ColourModel.darkBelow - 0.02)).clamp(0.02, ColourModel.darkBelow - 0.01);
    } else {
      final u = ((listLch.l - 0.78) / 0.21).clamp(0.04, 0.98);
      brightness = (ColourModel.darkBelow + 0.02 + u * (0.98 - ColourModel.darkBelow)).clamp(ColourModel.darkBelow + 0.01, 0.99);
    }
    final maxSurfC = math.max(listLch.c, ctrlLch.c);
    final intensity = (maxSurfC / 0.045).clamp(0.0, 1.0);
    final buttons = (accLch.c / 0.11).clamp(0.0, 1.0);
    return ColourValues(hue: hue % 360.0, brightness: brightness, intensity: intensity, buttons: buttons);
  }

  /// Compiles this scheme into a complete modern [RehlswColors] palette for `reHLSW` or `reHLSW Retro`.
  /// When [composited] is false, translucent surfaces are alpha-blended onto [resolvedBacking].
  /// When [composited] is true, surface alpha is preserved (scaled by [opacityScale]) while text,
  /// icons, selection fills, and 1 px borders stay crisp at alpha 255.
  RehlswColors compileToRehlswColors({
    required bool isRetro,
    required bool composited,
    double opacityScale = 1.0,
    String? nameOverride,
  }) {
    final scale = opacityScale.isFinite ? opacityScale.clamp(0.60, 1.0) : 1.0;
    final back = resolvedBacking;
    final base = isDark ? RehlswColors.dark : RehlswColors.bright;

    Color surf(Color raw) {
      final a = (raw.a * scale).clamp(0.0, 1.0);
      final scaled = raw.withValues(alpha: a);
      return composited ? scaled : Color.alphaBlend(scaled, back);
    }

    Color ref(Color raw) => Color.alphaBlend(raw.withValues(alpha: (raw.a * scale).clamp(0.0, 1.0)), back);

    final winRaw = resolveFirst(const <String>['WindowBG', 'Frame.BgColor', 'ControlBG'], fallback: base.frame);
    final ctrlRaw = resolveFirst(const <String>['ControlBG', 'Frame.BgColor', 'WindowBG'], fallback: winRaw);
    final ctrlDarkRaw = resolveFirst(const <String>['ControlDarkBG', 'TextEntry.BgColor', 'ListBG'], fallback: base.input);
    final sideRaw = resolveFirst(const <String>['SidebarBG', 'PropertySheet.BgColor', 'ControlBG'], fallback: ctrlRaw);
    final contentRaw = resolveFirst(const <String>['ContentBG', 'PropertySheet.BgColor', 'ControlBG'], fallback: ctrlRaw);
    final listRaw = resolveFirst(const <String>['ListBG', 'ListPanel.BgColor', 'ControlDarkBG'], fallback: ctrlDarkRaw);

    final frame = surf(winRaw);
    final toolbar = surf(ctrlRaw);
    final sidebar = surf(sideRaw);
    final content = surf(contentRaw);
    final list = surf(listRaw);
    final input = surf(ctrlDarkRaw);
    final raised = surf(ctrlRaw);
    final scrollTrack = surf(resolveFirst(const <String>['ScrollTrackBG', 'SidebarBG', 'ControlBG'], fallback: sideRaw));

    final refFrame = ref(winRaw);
    final refCtrl = ref(ctrlRaw);
    final refSide = ref(sideRaw);
    final refContent = ref(contentRaw);
    final refList = ref(listRaw);
    final refInput = ref(ctrlDarkRaw);
    final allBg = <Color>[refList, refContent, refSide, refFrame, refCtrl, refInput];

    // Floating menus and tooltips stay opaque so server rows underneath never bleed through.
    final menuBg = Color.alphaBlend(
      resolveFirst(const <String>['MenuBG', 'ControlDarkBG', 'WindowBG'], fallback: ctrlDarkRaw).withValues(alpha: 1.0),
      back,
    );
    final tooltipBg = Color.alphaBlend(
      resolveFirst(const <String>['TooltipBG', 'ControlDarkBG', 'WindowBG'], fallback: winRaw).withValues(alpha: 1.0),
      back,
    );

    // Borders stay sharp at alpha 255.
    final borderBright = _opaque(
      resolveFirst(const <String>['BorderBright', 'Border.Bright'], fallback: isDark ? const Color(0xFF9096A0) : const Color(0xFFFFFFFF)),
    );
    final borderDark = _opaque(
      resolveFirst(const <String>['BorderDark', 'Border.Dark'], fallback: isDark ? const Color(0xFF343840) : const Color(0xFF8A9098)),
    );
    final borderSel = _opaque(
      resolveFirst(const <String>['BorderSelection', 'Border.Selection', 'LinkColor', 'AccentColor'], fallback: borderBright),
    );

    final Color controlBorder;
    final Color edgeColor;
    final Color menuBorder;
    final Color inputBorderHover;
    final Color separator;
    final Color toggleOnBorder;
    final Color etchLight;
    final Color etchDark;

    if (borderStyle == TrackerBorderStyle.wireframe1px) {
      final wireCol = _resolveWireframeStroke(borderBright, borderDark, refContent, isDark: isDark);
      edgeColor = wireCol;
      controlBorder = wireCol;
      menuBorder = wireCol;
      inputBorderHover = wireCol;
      separator = wireCol;
      toggleOnBorder = wireCol;
      etchLight = wireCol;
      etchDark = wireCol;
    } else if (borderStyle == TrackerBorderStyle.bevel3d) {
      final (bevelHi, bevelLo) = _resolveBevelPair(borderBright, borderDark, refContent, isDark: isDark);
      etchLight = bevelHi;
      etchDark = bevelLo;
      edgeColor = isDark ? bevelHi : bevelLo;
      controlBorder = isDark ? bevelHi : bevelLo;
      menuBorder = controlBorder;
      inputBorderHover = isDark ? bevelHi : _shiftL(bevelLo, -0.10);
      separator = isDark ? _mixOklab(bevelLo, bevelHi, 0.35) : bevelLo;
      toggleOnBorder = controlBorder;
    } else {
      // TrackerBorderStyle.subtle: soft, low-contrast hairline borders blended gently toward the surface.
      etchLight = borderBright;
      etchDark = borderDark;
      if (isDark) {
        controlBorder = _mixOklab(refContent, borderBright, 0.34);
        edgeColor = _mixOklab(refFrame, borderBright, 0.44);
        menuBorder = edgeColor;
        inputBorderHover = _mixOklab(refContent, borderBright, 0.56);
        separator = _mixOklab(refContent, borderBright, 0.24);
        toggleOnBorder = controlBorder;
      } else {
        controlBorder = _mixOklab(refContent, borderDark, 0.40);
        edgeColor = _mixOklab(refFrame, borderDark, 0.45);
        menuBorder = edgeColor;
        inputBorderHover = _mixOklab(refContent, borderDark, 0.68);
        separator = _mixOklab(refContent, borderDark, 0.28);
        toggleOnBorder = controlBorder;
      }
    }
    final Color inputBorder = controlBorder;
    final Color inputBorderFocus = borderSel;

    // Text hierarchy: always opaque alpha 255, WCAG AA >= 4.5:1 across all surface backgrounds.
    final baseTextSeed = _opaque(
      resolveFirst(
        const <String>['BaseText', 'Label.TextColor', 'ListPanel.TextColor', 'TextEntry.TextColor'],
        fallback: base.text,
      ),
    );
    final brightTextSeed = _opaque(
      resolveFirst(
        const <String>['BrightBaseText', 'BrightControlText', 'Label.TextBrightColor'],
        fallback: baseTextSeed,
      ),
    );
    final dimTextSeed = _opaque(
      resolveFirst(const <String>['DimBaseText', 'Label.TextDullColor'], fallback: _mixOklab(baseTextSeed, refContent, 0.24)),
    );
    final dimListSeed = _opaque(
      resolveFirst(
        const <String>['DimListText', 'ListPanel.EmptyListInfoTextColor', 'DimBaseText'],
        fallback: _mixOklab(baseTextSeed, refList, 0.30),
      ),
    );
    final disabledSeed = _opaque(
      resolveFirst(const <String>['DisabledText1', 'Label.DisabledFgColor1'], fallback: _mixOklab(baseTextSeed, refList, 0.54)),
    );

    final text = _ensureContrastAll(baseTextSeed, allBg, dark: isDark);
    final brightText = _ensureContrastAll(brightTextSeed, allBg, dark: isDark);
    final textSecondary = _ensureContrastAll(dimTextSeed, allBg, dark: isDark);
    final textMuted = _ensureContrastAll(dimListSeed, allBg, dark: isDark);

    // Selection fill: preserve authentic VGUI2 SelectionBG (blend over refList only if translucent),
    // guarantee clear separation from refList, and pick high-contrast SelectedText / dark-or-light ink (>= 4.5:1).
    final selRaw = resolveFirst(
      const <String>['SelectionBG', 'ListPanel.SelectedBgColor', 'TextEntry.SelectedBgColor', 'ButtonArmedBgColor'],
      fallback: base.selection,
    );
    final selSeed = selRaw.a < 1.0 ? Color.alphaBlend(selRaw, refList) : _opaque(selRaw);
    final selection = _ensureDistinctSelection(_ensureAccentReadable(selSeed), refList, isDark: isDark);
    final selTextSeed = _opaque(
      resolveFirst(
        const <String>['SelectedText', 'ListPanel.SelectedTextColor', 'TextEntry.SelectedTextColor'],
        fallback: _bestOn(selection),
      ),
    );
    final onSel = ColourModel.contrast(selTextSeed, selection) >= 4.55 ? selTextSeed : _bestOn(selection);
    final selHoverProbe = _shiftL(selection, isDark ? 0.035 : -0.035);
    final selectionHover = ColourModel.contrast(onSel, selHoverProbe) >= 4.5
        ? selHoverProbe
        : _shiftL(selection, isDark ? -0.035 : 0.035);

    // Primary button accent & readable onAccent text.
    final accentSeed = _opaque(
      resolveFirst(
        const <String>['AccentColor', 'ButtonArmedBgColor', 'Button.ArmedBgColor', 'SelectionBG'],
        fallback: selSeed,
      ),
    );
    final accent = _ensureAccentReadable(accentSeed);
    final onAccent = _bestOn(accent);
    final accentHover = _shiftL(accent, isDark ? 0.055 : -0.055);
    final accentPressed = _shiftL(accent, isDark ? -0.055 : -0.095);

    // Links, focus, indicators: opaque alpha 255, WCAG AA >= 4.5:1 on list, content, sidebar, frame.
    final linkSeed = _opaque(
      resolveFirst(
        const <String>['LinkColor', 'BorderSelection', 'AccentColor', 'BrightBaseText'],
        fallback: accent,
      ),
    );
    final link = _ensureContrastAll(linkSeed, <Color>[refList, refContent, refSide, refFrame], dark: isDark);

    // Secondary buttons & hover states: opaque or distinct with readable text.
    final secBtnSeed = _opaque(
      resolveFirst(const <String>['ControlHoverBG'], fallback: _shiftL(refCtrl, isDark ? 0.045 : -0.045)),
    );
    final secondaryButton = _ensureSurfaceForText(secBtnSeed, text, dark: isDark);
    final secondaryHover = _ensureSurfaceForText(_shiftL(secondaryButton, isDark ? 0.055 : -0.055), text, dark: isDark);
    final secondaryPressed = _ensureSurfaceForText(_shiftL(secondaryButton, isDark ? -0.04 : -0.09), text, dark: isDark);
    final hover = _ensureSurfaceForText(_shiftL(refSide, isDark ? 0.06 : -0.06), text, dark: isDark);

    final tooltipText = _ensureContrastAll(brightText, <Color>[tooltipBg], dark: ColourModel.oklch(tooltipBg).l < 0.5);
    final caution = _ensureContrastAll(
      isDark ? const Color(0xFFF0B232) : const Color(0xFF8A4B00),
      <Color>[refContent, refList, refFrame],
      dark: isDark,
    );
    final inputAlt = surf(isDark ? _shiftL(ctrlDarkRaw, 0.025).withValues(alpha: ctrlDarkRaw.a) : ctrlDarkRaw);

    final toggleOnBg = isDark ? _shiftL(refList, -0.02) : _mixOklab(refList, selSeed, 0.20);
    final toggleOnText = _ensureContrastAll(isDark ? brightText : text, <Color>[toggleOnBg], dark: isDark);
    final thumbTarget = isDark ? borderBright : borderDark;
    final onLink = _bestOn(link);

    final compiled = base.copyWith(
      name: nameOverride ?? name,
      isDark: isDark,
      frame: frame,
      toolbar: toolbar,
      sidebar: sidebar,
      list: list,
      content: content,
      raised: raised,
      separator: separator,
      hover: hover,
      selection: selection,
      selectionHover: selectionHover,
      input: input,
      inputAlt: inputAlt,
      secondaryButton: secondaryButton,
      secondaryHover: secondaryHover,
      secondaryPressed: secondaryPressed,
      text: text,
      textSecondary: textSecondary,
      textMuted: textMuted,
      textDisabled: disabledSeed,
      accent: accent,
      accentHover: accentHover,
      accentPressed: accentPressed,
      onAccent: onAccent,
      onPrimary: onAccent,
      onSecondary: text,
      indicator: link,
      link: link,
      focus: isRetro ? link : borderSel,
      bar: link,
      switchOn: link,
      checkOn: link,
      toggleBar: link,
      menu: menuBg,
      tooltip: tooltipBg,
      tooltipText: tooltipText,
      menuSeparator: separator,
      switchOff: _mixOklab(refContent, text, 0.22),
      switchHoverOff: _mixOklab(refContent, text, 0.30),
      switchPressedOff: _mixOklab(refContent, text, 0.38),
      switchPressedOn: _shiftL(link, isDark ? -0.06 : -0.08),
      track: _mixOklab(refContent, text, 0.22),
      thumb: _mixOklab(refSide, thumbTarget, 0.45),
      thumbHover: _mixOklab(refSide, thumbTarget, 0.68),
      thumbPressed: isDark ? borderBright : _shiftL(borderDark, -0.10),
      scrollTrack: scrollTrack,
      edge: edgeColor,
      controlBorder: controlBorder,
      inputBorder: inputBorder,
      menuBorder: menuBorder,
      inputBorderHover: inputBorderHover,
      inputBorderFocus: inputBorderFocus,
      etchDark: etchDark,
      etchLight: etchLight,
      caution: caution,
      star: link,
      bots: disabledSeed,
      logoHead: textSecondary,
      logoNine: brightText,
      captionGlyph: textSecondary,
      captionGlyphHover: brightText,
      captionText: textMuted,
      captionPressed: hover,
      checkMark: onLink,
      checkHover: onLink,
      checkPressed: textSecondary,
      knobOn: onLink,
      knobOff: isDark ? textMuted : refList,
      toggleOff: secondaryButton,
      toggleOffHover: secondaryHover,
      toggleOffPressed: secondaryPressed,
      toggleOffText: text,
      toggleOn: toggleOnBg,
      toggleOnHover: _shiftL(toggleOnBg, isDark ? 0.03 : -0.03),
      toggleOnBorder: toggleOnBorder,
      toggleOnText: toggleOnText,
      toggleOnBold: const Color(0x00000000),
      toggleOnA: _mixOklab(refContent, text, 0.22),
      toggleOnC: link,
      toggleOnCText: onLink,
    );
    final extra = Map<String, Color>.of(compiled.extra)
      ..['on-selection'] = onSel
      ..['border-style'] = _borderStyleTag(borderStyle);
    return _withExtra(compiled, extra, isDark: isDark);
  }

  /// Compiles this scheme 1:1 into the `2003` classic skin (`S3` palette + `extra` tokens),
  /// supporting both 1 px 3D bevels (`BorderBright != BorderDark`), 1 px wireframes
  /// (`BorderBright == BorderDark`), and real RGBA surface translucency.
  RehlswColors compileToClassic2003({
    required RehlswColors template,
    required bool composited,
    double opacityScale = 1.0,
    String? nameOverride,
  }) {
    final scale = opacityScale.isFinite ? opacityScale.clamp(0.60, 1.0) : 1.0;
    final back = resolvedBacking;

    Color surf(Color raw) {
      final a = (raw.a * scale).clamp(0.0, 1.0);
      final scaled = raw.withValues(alpha: a);
      return composited ? scaled : Color.alphaBlend(scaled, back);
    }

    Color ref(Color raw) => Color.alphaBlend(raw.withValues(alpha: (raw.a * scale).clamp(0.0, 1.0)), back);

    final winRaw = resolveFirst(const <String>['ControlBG', 'WindowBG', 'Frame.BgColor'], fallback: template.content);
    final listRaw = resolveFirst(const <String>['ListBG', 'ListPanel.BgColor', 'ControlDarkBG'], fallback: template.list);
    final trackRaw = resolveFirst(
      const <String>['ScrollTrackBG'],
      fallback: _shiftL(winRaw, isDark ? 0.04 : -0.04).withValues(alpha: winRaw.a),
    );

    final win = surf(winRaw);
    final lst = surf(listRaw);
    final track = surf(trackRaw);
    final refWin = ref(winRaw);
    final refList = ref(listRaw);
    final refTrack = ref(trackRaw);

    // Floating menus & tooltips remain opaque for readability over server lists.
    final menuBg = refWin;
    final tooltipBg = refList;

    // 1 px bevel, 1 px wireframe, or soft subtle flat borders stay sharp at alpha 255.
    final rawBevelLight = _opaque(
      resolveFirst(const <String>['BorderBright', 'Border.Bright'], fallback: isDark ? const Color(0xFF889180) : const Color(0xFFFFFFFF)),
    );
    final rawBevelDark = _opaque(
      resolveFirst(const <String>['BorderDark', 'Border.Dark'], fallback: isDark ? const Color(0xFF282E22) : const Color(0xFF8A8A8A)),
    );
    final Color bevelLight;
    final Color bevelDark;
    if (borderStyle == TrackerBorderStyle.wireframe1px) {
      final wireCol = _resolveWireframeStroke(rawBevelLight, rawBevelDark, refWin, isDark: isDark);
      bevelLight = wireCol;
      bevelDark = wireCol;
    } else if (borderStyle == TrackerBorderStyle.subtle) {
      final hair = isDark ? _mixOklab(refWin, rawBevelLight, 0.32) : _mixOklab(refWin, rawBevelDark, 0.38);
      bevelLight = hair;
      bevelDark = hair;
    } else {
      final (bevelHi, bevelLo) = _resolveBevelPair(rawBevelLight, rawBevelDark, refWin, isDark: isDark);
      bevelLight = bevelHi;
      bevelDark = bevelLo;
    }
    final defaultOutline = borderStyle == TrackerBorderStyle.bevel3d && isDark ? const Color(0xFF000001) : bevelDark;
    final focusDots = isDark ? const Color(0xFF000000) : bevelDark;

    // Readable high-emphasis ink (s.white: button labels, title bar, active controls, selected list items).
    final whiteSeed = _opaque(
      resolveFirst(const <String>['BrightBaseText', 'BrightControlText', 'BaseText'], fallback: isDark ? const Color(0xFFFFFFFF) : const Color(0xFF141518)),
    );
    final textSeed = _opaque(
      resolveFirst(const <String>['BaseText', 'Label.TextColor', 'ListPanel.TextColor'], fallback: whiteSeed),
    );
    final dimSeed = _opaque(
      resolveFirst(const <String>['DimBaseText', 'Label.TextDullColor'], fallback: _mixOklab(textSeed, refWin, 0.22)),
    );
    final dimListSeed = _opaque(
      resolveFirst(const <String>['DimListText', 'ListPanel.EmptyListInfoTextColor', 'DimBaseText'], fallback: _mixOklab(textSeed, refList, 0.30)),
    );
    final disabledSeed = _opaque(
      resolveFirst(const <String>['DisabledText1', 'Label.DisabledFgColor1'], fallback: _mixOklab(refWin, textSeed, 0.42)),
    );
    final noteUnavail = _mixOklab(refWin, textSeed, isDark ? 0.28 : 0.32);

    final inkWhite = _ensureContrastAll(whiteSeed, <Color>[refWin, refList], dark: isDark);
    final text = _ensureContrastAll(textSeed, <Color>[refWin, refList], dark: isDark);
    final textSec = _ensureContrastAll(dimSeed, <Color>[refWin, refList], dark: isDark);
    final textMut = _ensureContrastAll(dimListSeed, <Color>[refWin, refList], dark: isDark);

    // Theme accent / 2003 gold (headings, selected tab, links, lock icon): sharp alpha 255, WCAG AA >= 4.5:1.
    final goldSeed = _opaque(
      resolveFirst(const <String>['LinkColor', 'AccentColor', 'BorderSelection', 'BrightBaseText'], fallback: inkWhite),
    );
    final gold = _ensureContrastAll(goldSeed, <Color>[refWin, refList], dark: isDark);
    final onGold = _bestOn(gold);

    // Selection fill: preserve authentic VGUI2 SelectionBG (blend over refList only if translucent),
    // guarantee clear separation from refList, with high-contrast SelectedText / dark-or-light onSel (>= 4.5:1).
    final selRaw = resolveFirst(
      const <String>['SelectionBG', 'ListPanel.SelectedBgColor', 'ButtonArmedBgColor'],
      fallback: template.selection,
    );
    final selSeed = selRaw.a < 1.0 ? Color.alphaBlend(selRaw, refList) : _opaque(selRaw);
    final sel = _ensureDistinctSelection(_ensureAccentReadable(selSeed), refList, isDark: isDark);
    final selTextSeed = _opaque(
      resolveFirst(
        const <String>['SelectedText', 'ListPanel.SelectedTextColor', 'TextEntry.SelectedTextColor'],
        fallback: _bestOn(sel),
      ),
    );
    final onSel = ColourModel.contrast(selTextSeed, sel) >= 4.55 ? selTextSeed : _bestOn(sel);

    final caution = _ensureContrastAll(
      isDark ? const Color(0xFFF09888) : const Color(0xFF962424),
      <Color>[refWin, refList],
      dark: isDark,
    );

    // Grip, logo, and scrollbar arrow ramps.
    final logoDim = isDark ? _mixOklab(refWin, bevelLight, 0.72) : _mixOklab(refWin, bevelDark, 0.65);
    final logoBright = _mixOklab(refWin, inkWhite, isDark ? 0.68 : 0.82);
    final gripShadow = isDark ? _mixOklab(refWin, bevelLight, 0.52) : _mixOklab(refWin, bevelDark, 0.78);
    final gripMid = isDark ? _mixOklab(refWin, bevelLight, 0.72) : _mixOklab(refWin, bevelDark, 0.45);
    final grip2 = isDark ? _mixOklab(refWin, bevelLight, 0.86) : _mixOklab(refWin, bevelDark, 0.60);
    final grip3Shadow = isDark ? _mixOklab(refWin, bevelLight, 0.66) : _mixOklab(refWin, bevelDark, 0.70);
    final grip3Light = isDark ? _mixOklab(refWin, bevelLight, 0.90) : _mixOklab(refWin, bevelLight, 0.85);

    final arrowEdge1 = _mixOklab(refTrack, textSec, 0.76);
    final arrowEdge2 = _mixOklab(refTrack, textSec, 0.84);
    final arrowEdge3 = _mixOklab(refTrack, textSec, 0.62);
    final arrowEdge4 = _mixOklab(refTrack, textSec, 0.54);
    final arrowEdge5 = _mixOklab(refTrack, textSec, 0.90);
    final arrowEdge6 = _mixOklab(refTrack, textSec, 0.68);
    final arrowEdge7 = _mixOklab(refTrack, textSec, 0.88);

    final captionGlyph = isDark ? rawBevelLight : textSec;
    final goldHover = _shiftL(gold, isDark ? 0.04 : -0.04);
    final goldPressed = _shiftL(gold, isDark ? -0.04 : -0.08);
    final switchOff = _mixOklab(refWin, text, 0.22);
    final captionPressed = _mixOklab(refWin, bevelDark, 0.35);

    final roles = <String, Color>{
      // Extra tokens for 2003 kit + S3 palette.
      'surface/window': win,
      'surface/title': win,
      'surface/list': lst,
      'surface/outer': lst,
      'frame/light': bevelLight,
      'frame/dark': bevelDark,
      'frame/default': defaultOutline,
      'focus/dots': focusDots,
      'scroll/track': track,
      'selection/fill': sel,
      'on-selection': onSel,
      'accent/gold': gold,
      'text/white': inkWhite,
      'text/primary': text,
      'text/dim': textSec,
      'text/dim-list': textMut,
      'text/disabled': disabledSeed,
      'text/note-unavailable': noteUnavail,
      'glyph/logo': logoDim,
      'glyph/logo-bright': logoBright,
      'grip/stripe-1-shadow': gripShadow,
      'grip/stripe-1-mid': gripMid,
      'grip/stripe-2': grip2,
      'grip/stripe-3-shadow': grip3Shadow,
      'grip/stripe-3-light': grip3Light,
      'glyph/arrow-edge-1': arrowEdge1,
      'glyph/arrow-edge-2': arrowEdge2,
      'glyph/arrow-edge-3': arrowEdge3,
      'glyph/arrow-edge-4': arrowEdge4,
      'glyph/arrow-edge-5': arrowEdge5,
      'glyph/arrow-edge-6': arrowEdge6,
      'glyph/arrow-edge-7': arrowEdge7,
      'data/warning': caution,
      // Standard RehlswColors roles.
      'frame': win,
      'sidebar': win,
      'content': win,
      'raised': win,
      'menu': menuBg,
      'toolbar': win,
      'secondary-button': win,
      'secondary-pressed': win,
      'thumb': win,
      'thumb-hover': win,
      'thumb-pressed': win,
      'toggle-off': win,
      'toggle-off-hover': win,
      'toggle-off-pressed': win,
      'toggle-on': win,
      'toggle-on-hover': win,
      'list': lst,
      'hover': lst,
      'input': lst,
      'input-alt': lst,
      'secondary-hover': lst,
      'tooltip': tooltipBg,
      'selection': sel,
      'selection-hover': sel,
      'check-on': sel,
      'separator': bevelDark,
      'menu-separator': bevelDark,
      'edge': bevelDark,
      'control-border': bevelDark,
      'input-border': bevelDark,
      'menu-border': bevelDark,
      'etch-dark': bevelDark,
      'etch-light': bevelLight,
      'input-border-focus': bevelLight,
      'input-border-hover': bevelLight,
      'text': text,
      'toggle-off-text': text,
      'text-secondary': textSec,
      'text-muted': textMut,
      'text-disabled': disabledSeed,
      'accent': gold,
      'accent-hover': goldHover,
      'accent-pressed': goldPressed,
      'indicator': gold,
      'link': gold,
      'focus': gold,
      'star': gold,
      'toggle-on-text': gold,
      'on-accent': onGold,
      'on-primary': onGold,
      'knob-on': onGold,
      'on-secondary': inkWhite,
      'caption-glyph': captionGlyph,
      'caption-glyph-hover': inkWhite,
      'caption-text': inkWhite,
      'check-mark': inkWhite,
      'check-hover': inkWhite,
      'tooltip-text': inkWhite,
      'scroll-track': track,
      'logo-head': logoDim,
      'logo-nine': logoBright,
      'caution': caution,
      'switch-off': switchOff,
      'track': switchOff,
      'switch-hover-off': _mixOklab(refWin, text, 0.28),
      'switch-pressed-off': _mixOklab(refWin, text, 0.34),
      'switch-on': gold,
      'switch-pressed-on': goldPressed,
      'check-pressed': textSec,
      'knob-off': textSec,
      'caption-pressed': captionPressed,
      'toggle-on-a': switchOff,
      'toggle-on-border': bevelDark,
      'toggle-on-c': text,
      'toggle-on-c-text': refList,
      'toggle-bar': inkWhite,
      'bots': textMut,
    };

    final mapped = template.mapColors(nameOverride ?? name, (role, col) => roles[role] ?? col);
    // Ensure 'on-selection' and 'border-style' are always stored in extra.
    final extra = Map<String, Color>.of(mapped.extra)
      ..['on-selection'] = onSel
      ..['border-style'] = _borderStyleTag(borderStyle);
    return _withExtra(mapped, extra, isDark: isDark);
  }

  /// Parses a Valve `TrackerScheme.res` or `ClientScheme.res` KeyValues text file.
  /// Throws [FormatException] when no valid `Colors` or `BaseSettings` entries are present.
  static TrackerScheme parseRes(String content, {String? fallbackName}) => _parseResImpl(content, fallbackName: fallbackName);

  /// Serializes this scheme into human-readable YAML with `#RRGGBBAA` hex colors.
  String toYaml() => _toYamlImpl(this);

  /// Parses a reHLSW theme `.yml` / `.yaml` text file into a [TrackerScheme].
  /// Throws [FormatException] when fewer than 2 valid colors are present.
  static TrackerScheme parseYaml(String content, {String? fallbackName}) => _parseYamlImpl(content, fallbackName: fallbackName);

  /// Formats [c] as `#RRGGBBAA` (uppercase hex, alpha last).
  static String formatHexRgba(Color c) => _formatHexRgbaImpl(c);

  /// Formats [c] as opaque `#RRGGBB` (uppercase hex).
  static String formatHexRgb(Color c) => _formatHexRgbImpl(c);

  /// Parses `#RRGGBB` or `#RRGGBBAA` (alpha last).
  static Color? parseHexRgba(String raw) => _parseHexRgbaImpl(raw);

  /// Returns a copy of this scheme with selected fields replaced.
  TrackerScheme copyWith({
    String? name,
    bool? isDark,
    Map<String, Color>? colors,
    Map<String, String>? settings,
    TrackerBorderStyle? borderStyle,
    Color? backingColor,
    bool clearBackingColor = false,
  }) => TrackerScheme(
    name: name ?? this.name,
    isDark: isDark ?? this.isDark,
    colors: colors == null ? this.colors : Map<String, Color>.unmodifiable(colors),
    settings: settings == null ? this.settings : Map<String, String>.unmodifiable(settings),
    borderStyle: borderStyle ?? this.borderStyle,
    backingColor: clearBackingColor ? null : (backingColor ?? this.backingColor),
  );

  /// Extracts an editable [TrackerScheme] snapshot from any compiled [RehlswColors] palette.
  static TrackerScheme fromRehlswColors(RehlswColors c, {required String name, TrackerBorderStyle? borderStyle}) {
    final is2003 = c.kit != null && c.kit!.pixelArt && c.kit!.classic == '2003';
    final brightBorder = _opaque(c.role('frame/light') ?? c.etchLight);
    final darkBorder = _opaque(c.role('frame/dark') ?? c.etchDark);
    final brightText = _opaque(c.role('text/white') ?? c.text);
    final onSel = _opaque(c.role('on-selection') ?? brightText);
    final link = _opaque(c.role('accent/gold') ?? c.link);
    return TrackerScheme(
      name: name,
      isDark: c.isDark,
      borderStyle: borderStyle ?? (is2003 ? TrackerBorderStyle.bevel3d : TrackerBorderStyle.subtle),
      colors: Map<String, Color>.unmodifiable(<String, Color>{
        'WindowBG': c.frame,
        'ControlBG': c.content,
        'ControlDarkBG': c.input,
        'SidebarBG': c.sidebar,
        'ContentBG': c.content,
        'ListBG': c.list,
        'BorderBright': brightBorder,
        'BorderDark': darkBorder,
        'BorderSelection': _opaque(c.focus),
        'BaseText': _opaque(c.text),
        'BrightBaseText': brightText,
        'DimBaseText': _opaque(c.textSecondary),
        'DimListText': _opaque(c.textMuted),
        'DisabledText1': _opaque(c.textDisabled),
        'BrightControlText': link,
        'SelectionBG': c.selection,
        'SelectedText': onSel,
        'ButtonArmedBgColor': _opaque(c.accent),
        'AccentColor': _opaque(c.accent),
        'LinkColor': link,
      }),
    );
  }

  /// Parses `"R G B A"`, `"R G B"`, or `#RRGGBB` / `#AARRGGBB`.
  static Color? parseRgba(String raw) {
    final s = raw.trim();
    if (s.isEmpty) {
      return null;
    }
    if (s.startsWith('#')) {
      final hex = s.substring(1);
      if (hex.length == 6) {
        final v = int.tryParse(hex, radix: 16);
        return v == null ? null : Color(0xFF000000 | v);
      }
      if (hex.length == 8) {
        final v = int.tryParse(hex, radix: 16);
        return v == null ? null : Color(v);
      }
      return null;
    }
    final parts = s.split(RegExp(r'\s+'));
    if (parts.length < 3 || parts.length > 4) {
      return null;
    }
    final r = int.tryParse(parts[0]);
    final g = int.tryParse(parts[1]);
    final b = int.tryParse(parts[2]);
    final a = parts.length == 4 ? int.tryParse(parts[3]) : 255;
    if (r == null || g == null || b == null || a == null) {
      return null;
    }
    return Color.fromARGB(a.clamp(0, 255), r.clamp(0, 255), g.clamp(0, 255), b.clamp(0, 255));
  }
}

// ---------------------------------------------------------------------------
// Color & WCAG contrast helpers
// ---------------------------------------------------------------------------

T? _getIgnoreCase<T>(Map<String, T> map, String key) {
  final exact = map[key];
  if (exact != null) {
    return exact;
  }
  final lower = key.toLowerCase();
  for (final e in map.entries) {
    if (e.key.toLowerCase() == lower) {
      return e.value;
    }
  }
  return null;
}

Color _opaque(Color c) => c.withValues(alpha: 1.0);

Color _borderStyleTag(TrackerBorderStyle style) => switch (style) {
  TrackerBorderStyle.bevel3d => const Color(0xFF000001),
  TrackerBorderStyle.wireframe1px => const Color(0xFF000002),
  TrackerBorderStyle.subtle => const Color(0xFF000003),
};

(Color, Color) _resolveBevelPair(Color bright, Color dark, Color surface, {required bool isDark}) {
  final surfL = ColourModel.oklch(surface).l;
  final hiLch = ColourModel.oklch(bright);
  final loLch = ColourModel.oklch(dark);
  final Color hi;
  final Color lo;
  if (isDark) {
    final wantHiL = (surfL + 0.16).clamp(0.0, 0.96);
    hi = (hiLch.l - surfL) < 0.14 ? ColourModel.fromLch(wantHiL, hiLch.c, hiLch.h) : bright;
    final wantLoL = (surfL - 0.14).clamp(0.04, 0.90);
    lo = (surfL - loLch.l) < 0.12 ? ColourModel.fromLch(wantLoL, loLch.c, loLch.h) : dark;
  } else {
    final wantHiL = math.max(0.985, (surfL + 0.07).clamp(0.0, 1.0));
    hi = hiLch.l < wantHiL ? ColourModel.fromLch(1.0, 0.0, hiLch.h) : bright;
    final wantLoL = (surfL - 0.30).clamp(0.22, 0.72);
    lo = (surfL - loLch.l) < 0.28 ? ColourModel.fromLch(wantLoL, loLch.c, loLch.h) : dark;
  }
  if (ColourModel.oklch(hi).l <= ColourModel.oklch(lo).l) {
    return (isDark ? _shiftL(surface, 0.20) : const Color(0xFFFFFFFF), _shiftL(surface, -0.24));
  }
  return (hi, lo);
}

Color _resolveWireframeStroke(Color bright, Color dark, Color surface, {required bool isDark}) {
  if (isDark || ColourModel.contrast(bright, surface) >= 1.65) {
    return bright;
  }
  if (ColourModel.contrast(dark, surface) >= 2.4) {
    return dark;
  }
  return _shiftL(dark, -0.20);
}

bool _sameRgb(Color a, Color b) => (a.toARGB32() & 0xFFFFFF) == (b.toARGB32() & 0xFFFFFF);

Color _bestOn(Color bg) {
  const white = Color(0xFFFFFFFF);
  const black = Color(0xFF111214);
  return ColourModel.contrast(white, bg) >= ColourModel.contrast(black, bg) ? white : black;
}

RehlswColors _withExtra(RehlswColors mapped, Map<String, Color> extra, {required bool isDark}) => RehlswColors(
  name: mapped.name,
  isDark: isDark,
  extra: extra,
  kit: mapped.kit,
  frame: mapped.frame,
  sidebar: mapped.sidebar,
  content: mapped.content,
  list: mapped.list,
  hover: mapped.hover,
  selection: mapped.selection,
  raised: mapped.raised,
  input: mapped.input,
  separator: mapped.separator,
  text: mapped.text,
  textSecondary: mapped.textSecondary,
  textMuted: mapped.textMuted,
  textDisabled: mapped.textDisabled,
  accent: mapped.accent,
  accentHover: mapped.accentHover,
  accentPressed: mapped.accentPressed,
  secondaryButton: mapped.secondaryButton,
  secondaryHover: mapped.secondaryHover,
  indicator: mapped.indicator,
  bar: mapped.bar,
  menu: mapped.menu,
  pingGood: mapped.pingGood,
  pingMedium: mapped.pingMedium,
  pingBad: mapped.pingBad,
  offline: mapped.offline,
  caution: mapped.caution,
  q3red: mapped.q3red,
  danger: mapped.danger,
  inputAlt: mapped.inputAlt,
  secondaryPressed: mapped.secondaryPressed,
  onAccent: mapped.onAccent,
  success: mapped.success,
  dangerHover: mapped.dangerHover,
  dangerPressed: mapped.dangerPressed,
  link: mapped.link,
  focus: mapped.focus,
  menuSeparator: mapped.menuSeparator,
  tooltip: mapped.tooltip,
  smoke: mapped.smoke,
  switchOff: mapped.switchOff,
  switchOn: mapped.switchOn,
  checkOn: mapped.checkOn,
  track: mapped.track,
  bots: mapped.bots,
  star: mapped.star,
  thumb: mapped.thumb,
  scrollTrack: mapped.scrollTrack,
  edge: mapped.edge,
  logoHead: mapped.logoHead,
  logoNine: mapped.logoNine,
  toolbar: mapped.toolbar,
  captionGlyph: mapped.captionGlyph,
  captionGlyphHover: mapped.captionGlyphHover,
  checkMark: mapped.checkMark,
  checkHover: mapped.checkHover,
  knobOn: mapped.knobOn,
  knobOff: mapped.knobOff,
  switchHoverOff: mapped.switchHoverOff,
  controlBorder: mapped.controlBorder,
  inputBorder: mapped.inputBorder,
  menuBorder: mapped.menuBorder,
  tooltipText: mapped.tooltipText,
  inputBorderFocus: mapped.inputBorderFocus,
  inputBorderHover: mapped.inputBorderHover,
  checkPressed: mapped.checkPressed,
  switchPressedOn: mapped.switchPressedOn,
  switchPressedOff: mapped.switchPressedOff,
  selectionHover: mapped.selectionHover,
  thumbPressed: mapped.thumbPressed,
  thumbHover: mapped.thumbHover,
  captionPressed: mapped.captionPressed,
  captionText: mapped.captionText,
  onPrimary: mapped.onPrimary,
  onSecondary: mapped.onSecondary,
  toggleOff: mapped.toggleOff,
  toggleOffHover: mapped.toggleOffHover,
  toggleOffPressed: mapped.toggleOffPressed,
  toggleOnA: mapped.toggleOnA,
  toggleOn: mapped.toggleOn,
  toggleOnHover: mapped.toggleOnHover,
  toggleOnBorder: mapped.toggleOnBorder,
  toggleOnText: mapped.toggleOnText,
  toggleOnBold: mapped.toggleOnBold,
  toggleOffText: mapped.toggleOffText,
  toggleOnC: mapped.toggleOnC,
  toggleOnCText: mapped.toggleOnCText,
  toggleBar: mapped.toggleBar,
  etchDark: mapped.etchDark,
  etchLight: mapped.etchLight,
  fixedCloseHover: mapped.fixedCloseHover,
  fixedClosePressed: mapped.fixedClosePressed,
  fixedWhite: mapped.fixedWhite,
  fixedBlack: mapped.fixedBlack,
  fixedTransparent: mapped.fixedTransparent,
  shadowMenu: mapped.shadowMenu,
  shadowMenuRing: mapped.shadowMenuRing,
  shadowWindow: mapped.shadowWindow,
  shadowWindowNear: mapped.shadowWindowNear,
  shadowDialog: mapped.shadowDialog,
  shadowDialogNear: mapped.shadowDialogNear,
);

Color _ensureAccentReadable(Color acc) {
  if (ColourModel.contrast(_bestOn(acc), acc) >= 4.55) {
    return acc;
  }
  final lch = ColourModel.oklch(acc);
  final step = lch.l >= 0.56 ? 0.02 : -0.02;
  var cur = acc;
  for (var i = 0; i < 16; i++) {
    cur = _shiftL(cur, step);
    if (ColourModel.contrast(_bestOn(cur), cur) >= 4.55) {
      return cur;
    }
  }
  return cur;
}

double _oklabDistance(Color a, Color b) {
  final la = ColourModel.oklch(a);
  final lb = ColourModel.oklch(b);
  final radA = la.h * math.pi / 180.0;
  final radB = lb.h * math.pi / 180.0;
  final dl = la.l - lb.l;
  final da = la.c * math.cos(radA) - lb.c * math.cos(radB);
  final db = la.c * math.sin(radA) - lb.c * math.sin(radB);
  return math.sqrt(dl * dl + da * da + db * db);
}

/// Ensures [sel] stands out visibly from [refList] while keeping readable text (`>= 4.55:1`).
/// Healthy themes (`dE >= 0.080` and `contrast >= 1.24`) pass through untouched.
Color _ensureDistinctSelection(Color sel, Color refList, {required bool isDark}) {
  if (_oklabDistance(sel, refList) >= 0.080 && ColourModel.contrast(sel, refList) >= 1.24) {
    return sel;
  }
  final selLch = ColourModel.oklch(sel);
  final listL = ColourModel.oklch(refList).l;
  bool good(Color probe) =>
      _oklabDistance(probe, refList) >= 0.115 &&
      ColourModel.contrast(probe, refList) >= 1.55 &&
      ColourModel.contrast(_bestOn(probe), probe) >= 4.55;

  Color? search(double step) {
    for (var i = 1; i <= 40; i++) {
      final nextL = selLch.l + step * i;
      if (nextL < 0.06 || nextL > 0.94) {
        break;
      }
      final probe = ColourModel.fromLch(nextL, selLch.c, selLch.h);
      if (good(probe)) {
        return probe;
      }
    }
    return null;
  }

  final preferLighter = isDark ? listL < 0.55 : listL < 0.35;
  final first = search(preferLighter ? 0.02 : -0.02);
  if (first != null) {
    return first;
  }
  final second = search(preferLighter ? -0.02 : 0.02);
  if (second != null) {
    return second;
  }
  return listL < 0.5 ? const Color(0xFF4A6FA5) : const Color(0xFF2B4C7E);
}

Color _shiftL(Color col, double dl) {
  final lch = ColourModel.oklch(col);
  return ColourModel.fromLch((lch.l + dl).clamp(0.0, 1.0), lch.c, lch.h);
}

Color _mixOklab(Color a, Color b, double t) {
  final u = t.clamp(0.0, 1.0);
  final la = ColourModel.oklch(a);
  final lb = ColourModel.oklch(b);
  final radA = la.h * math.pi / 180.0;
  final radB = lb.h * math.pi / 180.0;
  final aa = la.c * math.cos(radA), ba = la.c * math.sin(radA);
  final ab = lb.c * math.cos(radB), bb = lb.c * math.sin(radB);
  final l = la.l + (lb.l - la.l) * u;
  final ca = aa + (ab - aa) * u;
  final cb = ba + (bb - ba) * u;
  final c = math.sqrt(ca * ca + cb * cb);
  final h = (math.atan2(cb, ca) * 180.0 / math.pi) % 360.0;
  return ColourModel.fromLch(l, c, h);
}

Color _ensureContrastAll(Color fg, List<Color> backgrounds, {required bool dark, double need = 4.55}) {
  bool ok(Color c) => backgrounds.every((bg) => ColourModel.contrast(c, bg) >= need);
  if (ok(fg)) {
    return fg;
  }
  final target = dark ? const Color(0xFFFFFFFF) : const Color(0xFF0A0B0E);
  for (var i = 1; i <= 24; i++) {
    final probe = _mixOklab(fg, target, i / 24.0);
    if (ok(probe)) {
      return probe;
    }
  }
  return target;
}

Color _ensureSurfaceForText(Color surf, Color text, {required bool dark, double need = 4.55}) {
  if (ColourModel.contrast(text, surf) >= need) {
    return surf;
  }
  final target = dark ? const Color(0xFF0A0B0E) : const Color(0xFFF6F7F8);
  for (var i = 1; i <= 20; i++) {
    final probe = _mixOklab(surf, target, i / 20.0);
    if (ColourModel.contrast(text, probe) >= need) {
      return probe;
    }
  }
  return target;
}
