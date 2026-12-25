// GENERATED from design token exports. Do not edit.
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'kit.dart';

/// Colour roles of a skin, one instance per mode; [extra] the skin's own colours, [kit] its parts (13 S86).
@immutable
class RehlswColors {
  const RehlswColors({
    required this.name,
    required this.isDark,
    this.extra = const <String, Color>{},
    this.kit,
    required this.frame,
    required this.sidebar,
    required this.content,
    required this.list,
    required this.hover,
    required this.selection,
    required this.raised,
    required this.input,
    required this.separator,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.textDisabled,
    required this.accent,
    required this.accentHover,
    required this.accentPressed,
    required this.secondaryButton,
    required this.secondaryHover,
    required this.indicator,
    required this.bar,
    required this.menu,
    required this.pingGood,
    required this.pingMedium,
    required this.pingBad,
    required this.offline,
    required this.caution,
    required this.q3red,
    required this.danger,
    required this.inputAlt,
    required this.secondaryPressed,
    required this.onAccent,
    required this.success,
    required this.dangerHover,
    required this.dangerPressed,
    required this.link,
    required this.focus,
    required this.menuSeparator,
    required this.tooltip,
    required this.smoke,
    required this.switchOff,
    required this.switchOn,
    required this.checkOn,
    required this.track,
    required this.bots,
    required this.star,
    required this.thumb,
    required this.scrollTrack,
    required this.edge,
    required this.logoHead,
    required this.logoNine,
    required this.toolbar,
    required this.captionGlyph,
    required this.captionGlyphHover,
    required this.checkMark,
    required this.checkHover,
    required this.knobOn,
    required this.knobOff,
    required this.switchHoverOff,
    required this.controlBorder,
    required this.inputBorder,
    required this.menuBorder,
    required this.tooltipText,
    required this.inputBorderFocus,
    required this.inputBorderHover,
    required this.checkPressed,
    required this.switchPressedOn,
    required this.switchPressedOff,
    required this.selectionHover,
    required this.thumbPressed,
    required this.thumbHover,
    required this.captionPressed,
    required this.captionText,
    required this.onPrimary,
    required this.onSecondary,
    required this.toggleOff,
    required this.toggleOffHover,
    required this.toggleOffPressed,
    required this.toggleOnA,
    required this.toggleOn,
    required this.toggleOnHover,
    required this.toggleOnBorder,
    required this.toggleOnText,
    required this.toggleOnBold,
    required this.toggleOffText,
    required this.toggleOnC,
    required this.toggleOnCText,
    required this.toggleBar,
    required this.etchDark,
    required this.etchLight,
    required this.fixedCloseHover,
    required this.fixedClosePressed,
    required this.fixedWhite,
    required this.fixedBlack,
    required this.fixedTransparent,
    required this.shadowMenu,
    required this.shadowMenuRing,
    required this.shadowWindow,
    required this.shadowWindowNear,
    required this.shadowDialog,
    required this.shadowDialogNear,
  });

  final String name;
  final bool isDark;

  /// Colours of the skin beyond the roles (gradient stops, old kit colours), by design name.
  final Map<String, Color> extra;

  /// The skin's kit; null: the reHLSW drawing (13 S89).
  final SkinKit? kit;

  final Color frame;
  final Color sidebar;
  final Color content;
  final Color list;
  final Color hover;
  final Color selection;
  final Color raised;
  final Color input;
  final Color separator;
  final Color text;
  final Color textSecondary;
  final Color textMuted;
  final Color textDisabled;
  final Color accent;
  final Color accentHover;
  final Color accentPressed;
  final Color secondaryButton;
  final Color secondaryHover;
  final Color indicator;
  final Color bar;
  final Color menu;
  final Color pingGood;
  final Color pingMedium;
  final Color pingBad;
  final Color offline;
  final Color caution;
  final Color q3red;
  final Color danger;
  final Color inputAlt;
  final Color secondaryPressed;
  final Color onAccent;
  final Color success;
  final Color dangerHover;
  final Color dangerPressed;
  final Color link;
  final Color focus;
  final Color menuSeparator;
  final Color tooltip;
  final Color smoke;
  final Color switchOff;
  final Color switchOn;
  final Color checkOn;
  final Color track;
  final Color bots;
  final Color star;
  final Color thumb;
  final Color scrollTrack;
  final Color edge;
  final Color logoHead;
  final Color logoNine;
  final Color toolbar;
  final Color captionGlyph;
  final Color captionGlyphHover;
  final Color checkMark;
  final Color checkHover;
  final Color knobOn;
  final Color knobOff;
  final Color switchHoverOff;
  final Color controlBorder;
  final Color inputBorder;
  final Color menuBorder;
  final Color tooltipText;
  final Color inputBorderFocus;
  final Color inputBorderHover;
  final Color checkPressed;
  final Color switchPressedOn;
  final Color switchPressedOff;
  final Color selectionHover;
  final Color thumbPressed;
  final Color thumbHover;
  final Color captionPressed;
  final Color captionText;
  final Color onPrimary;
  final Color onSecondary;
  final Color toggleOff;
  final Color toggleOffHover;
  final Color toggleOffPressed;
  final Color toggleOnA;
  final Color toggleOn;
  final Color toggleOnHover;
  final Color toggleOnBorder;
  final Color toggleOnText;
  final Color toggleOnBold;
  final Color toggleOffText;
  final Color toggleOnC;
  final Color toggleOnCText;
  final Color toggleBar;
  final Color etchDark;
  final Color etchLight;
  final Color fixedCloseHover;
  final Color fixedClosePressed;
  final Color fixedWhite;
  final Color fixedBlack;
  final Color fixedTransparent;
  final Color shadowMenu;
  final Color shadowMenuRing;
  final Color shadowWindow;
  final Color shadowWindowNear;
  final Color shadowDialog;
  final Color shadowDialogNear;

  /// A colour by its design name: a role or one of [extra].
  Color? role(String n) => switch (n) {
    'frame' => frame,
    'sidebar' => sidebar,
    'content' => content,
    'list' => list,
    'hover' => hover,
    'selection' => selection,
    'raised' => raised,
    'input' => input,
    'separator' => separator,
    'text' => text,
    'text-secondary' => textSecondary,
    'text-muted' => textMuted,
    'text-disabled' => textDisabled,
    'accent' => accent,
    'accent-hover' => accentHover,
    'accent-pressed' => accentPressed,
    'secondary-button' => secondaryButton,
    'secondary-hover' => secondaryHover,
    'indicator' => indicator,
    'bar' => bar,
    'menu' => menu,
    'ping-good' => pingGood,
    'ping-medium' => pingMedium,
    'ping-bad' => pingBad,
    'offline' => offline,
    'caution' => caution,
    'q3red' => q3red,
    'danger' => danger,
    'input-alt' => inputAlt,
    'secondary-pressed' => secondaryPressed,
    'on-accent' => onAccent,
    'success' => success,
    'danger-hover' => dangerHover,
    'danger-pressed' => dangerPressed,
    'link' => link,
    'focus' => focus,
    'menu-separator' => menuSeparator,
    'tooltip' => tooltip,
    'smoke' => smoke,
    'switch-off' => switchOff,
    'switch-on' => switchOn,
    'check-on' => checkOn,
    'track' => track,
    'bots' => bots,
    'star' => star,
    'thumb' => thumb,
    'scroll-track' => scrollTrack,
    'edge' => edge,
    'logo-head' => logoHead,
    'logo-nine' => logoNine,
    'toolbar' => toolbar,
    'caption-glyph' => captionGlyph,
    'caption-glyph-hover' => captionGlyphHover,
    'check-mark' => checkMark,
    'check-hover' => checkHover,
    'knob-on' => knobOn,
    'knob-off' => knobOff,
    'switch-hover-off' => switchHoverOff,
    'control-border' => controlBorder,
    'input-border' => inputBorder,
    'menu-border' => menuBorder,
    'tooltip-text' => tooltipText,
    'input-border-focus' => inputBorderFocus,
    'input-border-hover' => inputBorderHover,
    'check-pressed' => checkPressed,
    'switch-pressed-on' => switchPressedOn,
    'switch-pressed-off' => switchPressedOff,
    'selection-hover' => selectionHover,
    'thumb-pressed' => thumbPressed,
    'thumb-hover' => thumbHover,
    'caption-pressed' => captionPressed,
    'caption-text' => captionText,
    'on-primary' => onPrimary,
    'on-secondary' => onSecondary,
    'toggle-off' => toggleOff,
    'toggle-off-hover' => toggleOffHover,
    'toggle-off-pressed' => toggleOffPressed,
    'toggle-on-a' => toggleOnA,
    'toggle-on' => toggleOn,
    'toggle-on-hover' => toggleOnHover,
    'toggle-on-border' => toggleOnBorder,
    'toggle-on-text' => toggleOnText,
    'toggle-on-bold' => toggleOnBold,
    'toggle-off-text' => toggleOffText,
    'toggle-on-c' => toggleOnC,
    'toggle-on-c-text' => toggleOnCText,
    'toggle-bar' => toggleBar,
    'etch-dark' => etchDark,
    'etch-light' => etchLight,
    'fixed/close-hover' => fixedCloseHover,
    'fixed/close-pressed' => fixedClosePressed,
    'fixed/white' => fixedWhite,
    'fixed/black' => fixedBlack,
    'fixed/transparent' => fixedTransparent,
    'shadow/menu' => shadowMenu,
    'shadow/menu-ring' => shadowMenuRing,
    'shadow/window' => shadowWindow,
    'shadow/window-near' => shadowWindowNear,
    'shadow/dialog' => shadowDialog,
    'shadow/dialog-near' => shadowDialogNear,
    _ => extra[n],
  };

  /// These colours with some replaced (the Windows themes; a kit for tests).
  RehlswColors copyWith({
    String? name,
    bool? isDark,
    SkinKit? kit,
    Color? frame,
    Color? sidebar,
    Color? content,
    Color? list,
    Color? hover,
    Color? selection,
    Color? raised,
    Color? input,
    Color? separator,
    Color? text,
    Color? textSecondary,
    Color? textMuted,
    Color? textDisabled,
    Color? accent,
    Color? accentHover,
    Color? accentPressed,
    Color? secondaryButton,
    Color? secondaryHover,
    Color? indicator,
    Color? bar,
    Color? menu,
    Color? pingGood,
    Color? pingMedium,
    Color? pingBad,
    Color? offline,
    Color? caution,
    Color? q3red,
    Color? danger,
    Color? inputAlt,
    Color? secondaryPressed,
    Color? onAccent,
    Color? success,
    Color? dangerHover,
    Color? dangerPressed,
    Color? link,
    Color? focus,
    Color? menuSeparator,
    Color? tooltip,
    Color? smoke,
    Color? switchOff,
    Color? switchOn,
    Color? checkOn,
    Color? track,
    Color? bots,
    Color? star,
    Color? thumb,
    Color? scrollTrack,
    Color? edge,
    Color? logoHead,
    Color? logoNine,
    Color? toolbar,
    Color? captionGlyph,
    Color? captionGlyphHover,
    Color? checkMark,
    Color? checkHover,
    Color? knobOn,
    Color? knobOff,
    Color? switchHoverOff,
    Color? controlBorder,
    Color? inputBorder,
    Color? menuBorder,
    Color? tooltipText,
    Color? inputBorderFocus,
    Color? inputBorderHover,
    Color? checkPressed,
    Color? switchPressedOn,
    Color? switchPressedOff,
    Color? selectionHover,
    Color? thumbPressed,
    Color? thumbHover,
    Color? captionPressed,
    Color? captionText,
    Color? onPrimary,
    Color? onSecondary,
    Color? toggleOff,
    Color? toggleOffHover,
    Color? toggleOffPressed,
    Color? toggleOnA,
    Color? toggleOn,
    Color? toggleOnHover,
    Color? toggleOnBorder,
    Color? toggleOnText,
    Color? toggleOnBold,
    Color? toggleOffText,
    Color? toggleOnC,
    Color? toggleOnCText,
    Color? toggleBar,
    Color? etchDark,
    Color? etchLight,
    Color? fixedCloseHover,
    Color? fixedClosePressed,
    Color? fixedWhite,
    Color? fixedBlack,
    Color? fixedTransparent,
    Color? shadowMenu,
    Color? shadowMenuRing,
    Color? shadowWindow,
    Color? shadowWindowNear,
    Color? shadowDialog,
    Color? shadowDialogNear,
  }) => RehlswColors(
    name: name ?? this.name,
    isDark: isDark ?? this.isDark,
    extra: extra,
    kit: kit ?? this.kit,
    frame: frame ?? this.frame,
    sidebar: sidebar ?? this.sidebar,
    content: content ?? this.content,
    list: list ?? this.list,
    hover: hover ?? this.hover,
    selection: selection ?? this.selection,
    raised: raised ?? this.raised,
    input: input ?? this.input,
    separator: separator ?? this.separator,
    text: text ?? this.text,
    textSecondary: textSecondary ?? this.textSecondary,
    textMuted: textMuted ?? this.textMuted,
    textDisabled: textDisabled ?? this.textDisabled,
    accent: accent ?? this.accent,
    accentHover: accentHover ?? this.accentHover,
    accentPressed: accentPressed ?? this.accentPressed,
    secondaryButton: secondaryButton ?? this.secondaryButton,
    secondaryHover: secondaryHover ?? this.secondaryHover,
    indicator: indicator ?? this.indicator,
    bar: bar ?? this.bar,
    menu: menu ?? this.menu,
    pingGood: pingGood ?? this.pingGood,
    pingMedium: pingMedium ?? this.pingMedium,
    pingBad: pingBad ?? this.pingBad,
    offline: offline ?? this.offline,
    caution: caution ?? this.caution,
    q3red: q3red ?? this.q3red,
    danger: danger ?? this.danger,
    inputAlt: inputAlt ?? this.inputAlt,
    secondaryPressed: secondaryPressed ?? this.secondaryPressed,
    onAccent: onAccent ?? this.onAccent,
    success: success ?? this.success,
    dangerHover: dangerHover ?? this.dangerHover,
    dangerPressed: dangerPressed ?? this.dangerPressed,
    link: link ?? this.link,
    focus: focus ?? this.focus,
    menuSeparator: menuSeparator ?? this.menuSeparator,
    tooltip: tooltip ?? this.tooltip,
    smoke: smoke ?? this.smoke,
    switchOff: switchOff ?? this.switchOff,
    switchOn: switchOn ?? this.switchOn,
    checkOn: checkOn ?? this.checkOn,
    track: track ?? this.track,
    bots: bots ?? this.bots,
    star: star ?? this.star,
    thumb: thumb ?? this.thumb,
    scrollTrack: scrollTrack ?? this.scrollTrack,
    edge: edge ?? this.edge,
    logoHead: logoHead ?? this.logoHead,
    logoNine: logoNine ?? this.logoNine,
    toolbar: toolbar ?? this.toolbar,
    captionGlyph: captionGlyph ?? this.captionGlyph,
    captionGlyphHover: captionGlyphHover ?? this.captionGlyphHover,
    checkMark: checkMark ?? this.checkMark,
    checkHover: checkHover ?? this.checkHover,
    knobOn: knobOn ?? this.knobOn,
    knobOff: knobOff ?? this.knobOff,
    switchHoverOff: switchHoverOff ?? this.switchHoverOff,
    controlBorder: controlBorder ?? this.controlBorder,
    inputBorder: inputBorder ?? this.inputBorder,
    menuBorder: menuBorder ?? this.menuBorder,
    tooltipText: tooltipText ?? this.tooltipText,
    inputBorderFocus: inputBorderFocus ?? this.inputBorderFocus,
    inputBorderHover: inputBorderHover ?? this.inputBorderHover,
    checkPressed: checkPressed ?? this.checkPressed,
    switchPressedOn: switchPressedOn ?? this.switchPressedOn,
    switchPressedOff: switchPressedOff ?? this.switchPressedOff,
    selectionHover: selectionHover ?? this.selectionHover,
    thumbPressed: thumbPressed ?? this.thumbPressed,
    thumbHover: thumbHover ?? this.thumbHover,
    captionPressed: captionPressed ?? this.captionPressed,
    captionText: captionText ?? this.captionText,
    onPrimary: onPrimary ?? this.onPrimary,
    onSecondary: onSecondary ?? this.onSecondary,
    toggleOff: toggleOff ?? this.toggleOff,
    toggleOffHover: toggleOffHover ?? this.toggleOffHover,
    toggleOffPressed: toggleOffPressed ?? this.toggleOffPressed,
    toggleOnA: toggleOnA ?? this.toggleOnA,
    toggleOn: toggleOn ?? this.toggleOn,
    toggleOnHover: toggleOnHover ?? this.toggleOnHover,
    toggleOnBorder: toggleOnBorder ?? this.toggleOnBorder,
    toggleOnText: toggleOnText ?? this.toggleOnText,
    toggleOnBold: toggleOnBold ?? this.toggleOnBold,
    toggleOffText: toggleOffText ?? this.toggleOffText,
    toggleOnC: toggleOnC ?? this.toggleOnC,
    toggleOnCText: toggleOnCText ?? this.toggleOnCText,
    toggleBar: toggleBar ?? this.toggleBar,
    etchDark: etchDark ?? this.etchDark,
    etchLight: etchLight ?? this.etchLight,
    fixedCloseHover: fixedCloseHover ?? this.fixedCloseHover,
    fixedClosePressed: fixedClosePressed ?? this.fixedClosePressed,
    fixedWhite: fixedWhite ?? this.fixedWhite,
    fixedBlack: fixedBlack ?? this.fixedBlack,
    fixedTransparent: fixedTransparent ?? this.fixedTransparent,
    shadowMenu: shadowMenu ?? this.shadowMenu,
    shadowMenuRing: shadowMenuRing ?? this.shadowMenuRing,
    shadowWindow: shadowWindow ?? this.shadowWindow,
    shadowWindowNear: shadowWindowNear ?? this.shadowWindowNear,
    shadowDialog: shadowDialog ?? this.shadowDialog,
    shadowDialogNear: shadowDialogNear ?? this.shadowDialogNear,
  );

  /// Every colour, role and extra, through [f] (design name, colour); kit and mode stay.
  RehlswColors mapColors(String name, Color Function(String role, Color c) f) => RehlswColors(
    name: name,
    isDark: isDark,
    extra: <String, Color>{for (final e in extra.entries) e.key: f(e.key, e.value)},
    kit: kit,
    frame: f('frame', frame),
    sidebar: f('sidebar', sidebar),
    content: f('content', content),
    list: f('list', list),
    hover: f('hover', hover),
    selection: f('selection', selection),
    raised: f('raised', raised),
    input: f('input', input),
    separator: f('separator', separator),
    text: f('text', text),
    textSecondary: f('text-secondary', textSecondary),
    textMuted: f('text-muted', textMuted),
    textDisabled: f('text-disabled', textDisabled),
    accent: f('accent', accent),
    accentHover: f('accent-hover', accentHover),
    accentPressed: f('accent-pressed', accentPressed),
    secondaryButton: f('secondary-button', secondaryButton),
    secondaryHover: f('secondary-hover', secondaryHover),
    indicator: f('indicator', indicator),
    bar: f('bar', bar),
    menu: f('menu', menu),
    pingGood: f('ping-good', pingGood),
    pingMedium: f('ping-medium', pingMedium),
    pingBad: f('ping-bad', pingBad),
    offline: f('offline', offline),
    caution: f('caution', caution),
    q3red: f('q3red', q3red),
    danger: f('danger', danger),
    inputAlt: f('input-alt', inputAlt),
    secondaryPressed: f('secondary-pressed', secondaryPressed),
    onAccent: f('on-accent', onAccent),
    success: f('success', success),
    dangerHover: f('danger-hover', dangerHover),
    dangerPressed: f('danger-pressed', dangerPressed),
    link: f('link', link),
    focus: f('focus', focus),
    menuSeparator: f('menu-separator', menuSeparator),
    tooltip: f('tooltip', tooltip),
    smoke: f('smoke', smoke),
    switchOff: f('switch-off', switchOff),
    switchOn: f('switch-on', switchOn),
    checkOn: f('check-on', checkOn),
    track: f('track', track),
    bots: f('bots', bots),
    star: f('star', star),
    thumb: f('thumb', thumb),
    scrollTrack: f('scroll-track', scrollTrack),
    edge: f('edge', edge),
    logoHead: f('logo-head', logoHead),
    logoNine: f('logo-nine', logoNine),
    toolbar: f('toolbar', toolbar),
    captionGlyph: f('caption-glyph', captionGlyph),
    captionGlyphHover: f('caption-glyph-hover', captionGlyphHover),
    checkMark: f('check-mark', checkMark),
    checkHover: f('check-hover', checkHover),
    knobOn: f('knob-on', knobOn),
    knobOff: f('knob-off', knobOff),
    switchHoverOff: f('switch-hover-off', switchHoverOff),
    controlBorder: f('control-border', controlBorder),
    inputBorder: f('input-border', inputBorder),
    menuBorder: f('menu-border', menuBorder),
    tooltipText: f('tooltip-text', tooltipText),
    inputBorderFocus: f('input-border-focus', inputBorderFocus),
    inputBorderHover: f('input-border-hover', inputBorderHover),
    checkPressed: f('check-pressed', checkPressed),
    switchPressedOn: f('switch-pressed-on', switchPressedOn),
    switchPressedOff: f('switch-pressed-off', switchPressedOff),
    selectionHover: f('selection-hover', selectionHover),
    thumbPressed: f('thumb-pressed', thumbPressed),
    thumbHover: f('thumb-hover', thumbHover),
    captionPressed: f('caption-pressed', captionPressed),
    captionText: f('caption-text', captionText),
    onPrimary: f('on-primary', onPrimary),
    onSecondary: f('on-secondary', onSecondary),
    toggleOff: f('toggle-off', toggleOff),
    toggleOffHover: f('toggle-off-hover', toggleOffHover),
    toggleOffPressed: f('toggle-off-pressed', toggleOffPressed),
    toggleOnA: f('toggle-on-a', toggleOnA),
    toggleOn: f('toggle-on', toggleOn),
    toggleOnHover: f('toggle-on-hover', toggleOnHover),
    toggleOnBorder: f('toggle-on-border', toggleOnBorder),
    toggleOnText: f('toggle-on-text', toggleOnText),
    toggleOnBold: f('toggle-on-bold', toggleOnBold),
    toggleOffText: f('toggle-off-text', toggleOffText),
    toggleOnC: f('toggle-on-c', toggleOnC),
    toggleOnCText: f('toggle-on-c-text', toggleOnCText),
    toggleBar: f('toggle-bar', toggleBar),
    etchDark: f('etch-dark', etchDark),
    etchLight: f('etch-light', etchLight),
    fixedCloseHover: f('fixed/close-hover', fixedCloseHover),
    fixedClosePressed: f('fixed/close-pressed', fixedClosePressed),
    fixedWhite: f('fixed/white', fixedWhite),
    fixedBlack: f('fixed/black', fixedBlack),
    fixedTransparent: f('fixed/transparent', fixedTransparent),
    shadowMenu: f('shadow/menu', shadowMenu),
    shadowMenuRing: f('shadow/menu-ring', shadowMenuRing),
    shadowWindow: f('shadow/window', shadowWindow),
    shadowWindowNear: f('shadow/window-near', shadowWindowNear),
    shadowDialog: f('shadow/dialog', shadowDialog),
    shadowDialogNear: f('shadow/dialog-near', shadowDialogNear),
  );

  static const RehlswColors dark = RehlswColors(
    name: 'reHLSW Dark',
    isDark: true,
    frame: Color(0xFF1E1F22),
    sidebar: Color(0xFF2B2D31),
    content: Color(0xFF313338),
    list: Color(0xFF232428),
    hover: Color(0xFF35373C),
    selection: Color(0xFF404249),
    raised: Color(0xFF3F4147),
    input: Color(0xFF1E1F22),
    separator: Color(0xFF3F4147),
    text: Color(0xFFF2F3F5),
    textSecondary: Color(0xFFB5BAC1),
    textMuted: Color(0xFF9DA3AC),
    textDisabled: Color(0xFF6D6F78),
    accent: Color(0xFF4E5058),
    accentHover: Color(0xFF5D6069),
    accentPressed: Color(0xFF44464C),
    secondaryButton: Color(0xFF3A3C42),
    secondaryHover: Color(0xFF44464D),
    indicator: Color(0xFFDBDEE1),
    bar: Color(0xFFB5BAC1),
    menu: Color(0xFF111214),
    pingGood: Color(0xFF23A55A),
    pingMedium: Color(0xFFF0B232),
    pingBad: Color(0xFFF23F43),
    offline: Color(0xFF80848E),
    caution: Color(0xFFF0B232),
    q3red: Color(0xFFFF9496),
    danger: Color(0xFFDA373C),
    inputAlt: Color(0xFF383A40),
    secondaryPressed: Color(0xFF303236),
    onAccent: Color(0xFFFFFFFF),
    success: Color(0xFF23A55A),
    dangerHover: Color(0xFFA12828),
    dangerPressed: Color(0xFF8F1F1F),
    link: Color(0xFFDBDEE1),
    focus: Color(0xFFDBDEE1),
    menuSeparator: Color(0xFF2E2F34),
    tooltip: Color(0xFF111214),
    smoke: Color(0xB3000000),
    switchOff: Color(0xFF4E5058),
    switchOn: Color(0xFFB5BAC1),
    checkOn: Color(0xFFDBDEE1),
    track: Color(0xFF4E5058),
    bots: Color(0xFF6D6F78),
    star: Color(0xFF949BA4),
    thumb: Color(0xFF1A1B1E),
    scrollTrack: Color(0xFF2B2D31),
    edge: Color(0x0FFFFFFF),
    logoHead: Color(0xFFB5BAC1),
    logoNine: Color(0xFFF2F3F5),
    toolbar: Color(0xFF1E1F22),
    captionGlyph: Color(0xFFB5BAC1),
    captionGlyphHover: Color(0xFFFFFFFF),
    checkMark: Color(0xFF1E1F22),
    checkHover: Color(0xFFFFFFFF),
    knobOn: Color(0xFF1E1F22),
    knobOff: Color(0xFF9DA3AC),
    switchHoverOff: Color(0xFF5D6069),
    controlBorder: Color(0x00000000),
    inputBorder: Color(0x00000000),
    menuBorder: Color(0x00000000),
    tooltipText: Color(0xFFF2F3F5),
    inputBorderFocus: Color(0x00000000),
    inputBorderHover: Color(0xFF3F4147),
    checkPressed: Color(0xFFB5BAC1),
    switchPressedOn: Color(0xFF9DA3AC),
    switchPressedOff: Color(0xFF6D6F78),
    selectionHover: Color(0xFF4A4C53),
    thumbPressed: Color(0xFF8A8E96),
    thumbHover: Color(0xFF5D6069),
    captionPressed: Color(0xFF2E3035),
    captionText: Color(0xFF8A8E94),
    onPrimary: Color(0xFFFFFFFF),
    onSecondary: Color(0xFFFFFFFF),
    toggleOff: Color(0xFF3A3C42),
    toggleOffHover: Color(0xFF44464D),
    toggleOffPressed: Color(0xFF303236),
    toggleOnA: Color(0xFF4E5058),
    toggleOn: Color(0xFF1B1C20),
    toggleOnHover: Color(0xFF24262B),
    toggleOnBorder: Color(0xFF3F4147),
    toggleOnText: Color(0xFFDBDEE1),
    toggleOnBold: Color(0xFFDBDEE1),
    toggleOffText: Color(0xFFF2F3F5),
    toggleOnC: Color(0xFFDBDEE1),
    toggleOnCText: Color(0xFF1E1F22),
    toggleBar: Color(0xFFF2F3F5),
    etchDark: Color(0xFF111214),
    etchLight: Color(0xFF35373C),
    fixedCloseHover: Color(0xFFC42B1C),
    fixedClosePressed: Color(0xE6C42B1C),
    fixedWhite: Color(0xFFFFFFFF),
    fixedBlack: Color(0xFF000000),
    fixedTransparent: Color(0x00000000),
    shadowMenu: Color(0x3D000000),
    shadowMenuRing: Color(0x29000000),
    shadowWindow: Color(0x80000000),
    shadowWindowNear: Color(0x59000000),
    shadowDialog: Color(0xA0000000),
    shadowDialogNear: Color(0x66000000),
  );

  static const RehlswColors bright = RehlswColors(
    name: 'reHLSW Bright',
    isDark: false,
    frame: Color(0xFFD4D6D9),
    sidebar: Color(0xFFE1E3E6),
    content: Color(0xFFE8E9EB),
    list: Color(0xFFE8E9EB),
    hover: Color(0xFFD6D8DC),
    selection: Color(0xFFC9CCD1),
    raised: Color(0xFFC6C9CE),
    input: Color(0xFFF1F2F3),
    separator: Color(0xFFC6C9CE),
    text: Color(0xFF1E1F22),
    textSecondary: Color(0xFF4E5258),
    textMuted: Color(0xFF595D63),
    textDisabled: Color(0xFF8A8E94),
    accent: Color(0xFF5A5E66),
    accentHover: Color(0xFF4B4F56),
    accentPressed: Color(0xFF3F4248),
    secondaryButton: Color(0xFFD2D5D9),
    secondaryHover: Color(0xFFC8CBD0),
    indicator: Color(0xFF3A3D42),
    bar: Color(0xFF5A5E66),
    menu: Color(0xFFE1E3E6),
    pingGood: Color(0xFF1F8A4C),
    pingMedium: Color(0xFFA87700),
    pingBad: Color(0xFFC62F33),
    offline: Color(0xFF80848A),
    caution: Color(0xFF8A5A00),
    q3red: Color(0xFFA00E16),
    danger: Color(0xFFC62F33),
    inputAlt: Color(0xFFF1F2F3),
    secondaryPressed: Color(0xFFBEC1C6),
    onAccent: Color(0xFFFFFFFF),
    success: Color(0xFF1F8A4C),
    dangerHover: Color(0xFFA8262A),
    dangerPressed: Color(0xFF8F1F1F),
    link: Color(0xFF3A3D42),
    focus: Color(0xFF3A3D42),
    menuSeparator: Color(0xFFC6C9CE),
    tooltip: Color(0xFF3A3D42),
    smoke: Color(0x4D000000),
    switchOff: Color(0xFFB6B9BF),
    switchOn: Color(0xFF3A3D42),
    checkOn: Color(0xFF3A3D42),
    track: Color(0xFFC6C9CE),
    bots: Color(0xFFA9ADB3),
    star: Color(0xFF6D7178),
    thumb: Color(0xFFA9ADB3),
    scrollTrack: Color(0xFFD6D8DC),
    edge: Color(0x1F000000),
    logoHead: Color(0xFF5A5E66),
    logoNine: Color(0xFF1E1F22),
    toolbar: Color(0xFFDCDEE1),
    captionGlyph: Color(0xFF4E5258),
    captionGlyphHover: Color(0xFF1E1F22),
    checkMark: Color(0xFFE8E9EB),
    checkHover: Color(0xFF1E1F22),
    knobOn: Color(0xFFE8E9EB),
    knobOff: Color(0xFFE8E9EB),
    switchHoverOff: Color(0xFFA9ADB3),
    controlBorder: Color(0xFFB6B9BF),
    inputBorder: Color(0xFFB6B9BF),
    menuBorder: Color(0xFFB6B9BF),
    tooltipText: Color(0xFFF1F2F3),
    inputBorderFocus: Color(0xFF3A3D42),
    inputBorderHover: Color(0xFF8A8E94),
    checkPressed: Color(0xFF4E5258),
    switchPressedOn: Color(0xFF2A2C30),
    switchPressedOff: Color(0xFF9A9EA4),
    selectionHover: Color(0xFFBFC2C7),
    thumbPressed: Color(0xFF8A8E94),
    thumbHover: Color(0xFF9A9EA4),
    captionPressed: Color(0xFFCDD0D4),
    captionText: Color(0xFF3A3D42),
    onPrimary: Color(0xFFFFFFFF),
    onSecondary: Color(0xFF1E1F22),
    toggleOff: Color(0xFFD2D5D9),
    toggleOffHover: Color(0xFFC8CBD0),
    toggleOffPressed: Color(0xFFBEC1C6),
    toggleOnA: Color(0xFFA9ADB3),
    toggleOn: Color(0xFF3A3D42),
    toggleOnHover: Color(0xFF2E3135),
    toggleOnBorder: Color(0x00000000),
    toggleOnText: Color(0xFFF1F2F3),
    toggleOnBold: Color(0x00000000),
    toggleOffText: Color(0xFF1E1F22),
    toggleOnC: Color(0xFF3A3D42),
    toggleOnCText: Color(0xFFF1F2F3),
    toggleBar: Color(0xFF1E1F22),
    etchDark: Color(0xFFAEB1B7),
    etchLight: Color(0xFFF7F8F9),
    fixedCloseHover: Color(0xFFC42B1C),
    fixedClosePressed: Color(0xE6C42B1C),
    fixedWhite: Color(0xFFFFFFFF),
    fixedBlack: Color(0xFF000000),
    fixedTransparent: Color(0x00000000),
    shadowMenu: Color(0x3D000000),
    shadowMenuRing: Color(0x29000000),
    shadowWindow: Color(0x80000000),
    shadowWindowNear: Color(0x59000000),
    shadowDialog: Color(0xA0000000),
    shadowDialogNear: Color(0x66000000),
  );
}

/// Sizes of the reHLSW skin at design density (same in every mode).
abstract final class RehlswSize {
  static const double radiusWindow = 8;
  static const double radiusControl = 4;
  static const double radiusButton = 4;
  static const double radiusCombo = 4;
  static const double radiusField = 4;
  static const double radiusCheck = 3;
  static const double radiusSwitch = 8;
  static const double radiusSegmented = 4;
  static const double radiusRow = 4;
  static const double radiusMenu = 4;
  static const double radiusMenuRow = 4;
  static const double radiusTooltip = 4;
  static const double radiusCard = 4;
  static const double radiusBadge = 7;
  static const double radiusFocusRing = 6;
  static const double radiusNavItem = 4;
  static const double radiusBubble = 8;
  static const double heightButton = 21;
  static const double heightButtonSmall = 18;
  static const double heightCombo = 20;
  static const double heightField = 20;
  static const double heightSegmented = 22;
  static const double heightTab = 22;
  static const double heightCheck = 13;
  static const double heightRadio = 13;
  static const double heightSwitch = 16;
  static const double heightTitleBar = 32;
  static const double heightCaptionButton = 32;
  static const double heightToolbar = 36;
  static const double heightNavBar = 44;
  static const double heightNavItem = 32;
  static const double heightButtonRow = 31;
  static const double heightMenuRow = 19;
  static const double heightMenuSeparator = 9;
  static const double heightTooltip = 21;
  static const double heightBadge = 14;
  static const double heightCapacityBar = 5;
  static const double heightInfoTab = 18;
  static const double heightBandFilters = 104;
  static const double heightBandDetails = 300;
  static const double heightBandRcon = 211;
  static const double heightDialogFooter = 45;
  static const double rowList = 17;
  static const double rowHeader = 18;
  static const double rowSidebar = 18;
  static const double rowDetails = 17;
  static const double rowMenu = 19;
  static const double rowInfo = 20;
  static const double heightPingGraphBand = 40;
  static const double heightListMin = 103;
  static const double sizeBandInfoMin = 240;
  static const double sizeBandPlayersMin = 200;
  static const double sizeBandCvarsMin = 220;
  static const double spaceSplitterHit = 7;
  static const double sizeSidebar = 190;
  static const double sizeCaptionButton = 46;
  static const double sizeNavItem = 112;
  static const double sizeSwitch = 28;
  static const double sizeKnob = 12;
  static const double sizeScrollThin = 4;
  static const double sizeScrollHover = 8;
  static const double sizeIcon = 16;
  static const double sizeIconNav = 20;
  static const double sizeGameIcon = 16;
  static const double sizeStatusDot = 8;
  static const double sizeCapacityBar = 38;
  static const double sizeLogo = 16;
  static const double spaceButtonPad = 13;
  static const double spaceButtonPadSmall = 10;
  static const double spaceIconGap = 3;
  static const double spaceFieldPad = 6;
  static const double spaceComboPadLeft = 7;
  static const double spaceComboPadRight = 22;
  static const double spaceRowInset = 4;
  static const double spaceMenuPad = 4;
  static const double spaceMenuLabel = 14;
  static const double spaceMenuLabelCheck = 32;
  static const double spaceWindowPad = 8;
  static const double spaceDialogPad = 16;
  static const double spaceToolbarPad = 8;
  static const double spaceToolbarGap = 6;
  static const double spaceSegmentGap = 2;
  static const double spaceButtonGap = 6;
  static const double spaceCellPad = 5;
  static const double spaceCheckGap = 5;
  static const double spaceFocusRing = 2;
  static const double strokeFocusRing = 1.5;
  static const double strokeIcon = 1;
  static const double strokeIconNav = 1.25;
  static const double opacityDisabled = 0.5;
}

/// Sizes of one density and text step; `design` is the variables 1:1.
@immutable
class RehlswMetrics {
  const RehlswMetrics({
    required this.layout,
    required this.textSize,
    required this.radiusWindow,
    required this.radiusControl,
    required this.radiusButton,
    required this.radiusCombo,
    required this.radiusField,
    required this.radiusCheck,
    required this.radiusSwitch,
    required this.radiusSegmented,
    required this.radiusRow,
    required this.radiusMenu,
    required this.radiusMenuRow,
    required this.radiusTooltip,
    required this.radiusCard,
    required this.radiusBadge,
    required this.radiusFocusRing,
    required this.radiusNavItem,
    required this.radiusBubble,
    required this.heightButton,
    required this.heightButtonSmall,
    required this.heightCombo,
    required this.heightField,
    required this.heightSegmented,
    required this.heightTab,
    required this.heightCheck,
    required this.heightRadio,
    required this.heightSwitch,
    required this.heightTitleBar,
    required this.heightCaptionButton,
    required this.heightToolbar,
    required this.heightNavBar,
    required this.heightNavItem,
    required this.heightButtonRow,
    required this.heightMenuRow,
    required this.heightMenuSeparator,
    required this.heightTooltip,
    required this.heightBadge,
    required this.heightCapacityBar,
    required this.heightInfoTab,
    required this.heightBandFilters,
    required this.heightBandDetails,
    required this.heightBandRcon,
    required this.heightDialogFooter,
    required this.rowList,
    required this.rowHeader,
    required this.rowSidebar,
    required this.rowDetails,
    required this.rowMenu,
    required this.rowInfo,
    required this.heightPingGraphBand,
    required this.heightListMin,
    required this.sizeBandInfoMin,
    required this.sizeBandPlayersMin,
    required this.sizeBandCvarsMin,
    required this.spaceSplitterHit,
    required this.sizeSidebar,
    required this.sizeCaptionButton,
    required this.sizeNavItem,
    required this.sizeSwitch,
    required this.sizeKnob,
    required this.sizeScrollThin,
    required this.sizeScrollHover,
    required this.sizeIcon,
    required this.sizeIconNav,
    required this.sizeGameIcon,
    required this.sizeStatusDot,
    required this.sizeCapacityBar,
    required this.sizeLogo,
    required this.spaceButtonPad,
    required this.spaceButtonPadSmall,
    required this.spaceIconGap,
    required this.spaceFieldPad,
    required this.spaceComboPadLeft,
    required this.spaceComboPadRight,
    required this.spaceRowInset,
    required this.spaceMenuPad,
    required this.spaceMenuLabel,
    required this.spaceMenuLabelCheck,
    required this.spaceWindowPad,
    required this.spaceDialogPad,
    required this.spaceToolbarPad,
    required this.spaceToolbarGap,
    required this.spaceSegmentGap,
    required this.spaceButtonGap,
    required this.spaceCellPad,
    required this.spaceCheckGap,
    required this.spaceFocusRing,
    required this.strokeFocusRing,
    required this.strokeIcon,
    required this.strokeIconNav,
    required this.opacityDisabled,
  });

  /// Factor for design literals (positions, gaps) of this density.
  final double layout;
  /// Pixels added to every design text size (density plus text step).
  final double textSize;
  final double radiusWindow;
  final double radiusControl;
  final double radiusButton;
  final double radiusCombo;
  final double radiusField;
  final double radiusCheck;
  final double radiusSwitch;
  final double radiusSegmented;
  final double radiusRow;
  final double radiusMenu;
  final double radiusMenuRow;
  final double radiusTooltip;
  final double radiusCard;
  final double radiusBadge;
  final double radiusFocusRing;
  final double radiusNavItem;
  final double radiusBubble;
  final double heightButton;
  final double heightButtonSmall;
  final double heightCombo;
  final double heightField;
  final double heightSegmented;
  final double heightTab;
  final double heightCheck;
  final double heightRadio;
  final double heightSwitch;
  final double heightTitleBar;
  final double heightCaptionButton;
  final double heightToolbar;
  final double heightNavBar;
  final double heightNavItem;
  final double heightButtonRow;
  final double heightMenuRow;
  final double heightMenuSeparator;
  final double heightTooltip;
  final double heightBadge;
  final double heightCapacityBar;
  final double heightInfoTab;
  final double heightBandFilters;
  final double heightBandDetails;
  final double heightBandRcon;
  final double heightDialogFooter;
  final double rowList;
  final double rowHeader;
  final double rowSidebar;
  final double rowDetails;
  final double rowMenu;
  final double rowInfo;
  final double heightPingGraphBand;
  final double heightListMin;
  final double sizeBandInfoMin;
  final double sizeBandPlayersMin;
  final double sizeBandCvarsMin;
  final double spaceSplitterHit;
  final double sizeSidebar;
  final double sizeCaptionButton;
  final double sizeNavItem;
  final double sizeSwitch;
  final double sizeKnob;
  final double sizeScrollThin;
  final double sizeScrollHover;
  final double sizeIcon;
  final double sizeIconNav;
  final double sizeGameIcon;
  final double sizeStatusDot;
  final double sizeCapacityBar;
  final double sizeLogo;
  final double spaceButtonPad;
  final double spaceButtonPadSmall;
  final double spaceIconGap;
  final double spaceFieldPad;
  final double spaceComboPadLeft;
  final double spaceComboPadRight;
  final double spaceRowInset;
  final double spaceMenuPad;
  final double spaceMenuLabel;
  final double spaceMenuLabelCheck;
  final double spaceWindowPad;
  final double spaceDialogPad;
  final double spaceToolbarPad;
  final double spaceToolbarGap;
  final double spaceSegmentGap;
  final double spaceButtonGap;
  final double spaceCellPad;
  final double spaceCheckGap;
  final double spaceFocusRing;
  final double strokeFocusRing;
  final double strokeIcon;
  final double strokeIconNav;
  final double opacityDisabled;

  static const RehlswMetrics design = RehlswMetrics(
    layout: 1,
    textSize: 0,
    radiusWindow: 8,
    radiusControl: 4,
    radiusButton: 4,
    radiusCombo: 4,
    radiusField: 4,
    radiusCheck: 3,
    radiusSwitch: 8,
    radiusSegmented: 4,
    radiusRow: 4,
    radiusMenu: 4,
    radiusMenuRow: 4,
    radiusTooltip: 4,
    radiusCard: 4,
    radiusBadge: 7,
    radiusFocusRing: 6,
    radiusNavItem: 4,
    radiusBubble: 8,
    heightButton: 21,
    heightButtonSmall: 18,
    heightCombo: 20,
    heightField: 20,
    heightSegmented: 22,
    heightTab: 22,
    heightCheck: 13,
    heightRadio: 13,
    heightSwitch: 16,
    heightTitleBar: 32,
    heightCaptionButton: 32,
    heightToolbar: 36,
    heightNavBar: 44,
    heightNavItem: 32,
    heightButtonRow: 31,
    heightMenuRow: 19,
    heightMenuSeparator: 9,
    heightTooltip: 21,
    heightBadge: 14,
    heightCapacityBar: 5,
    heightInfoTab: 18,
    heightBandFilters: 104,
    heightBandDetails: 300,
    heightBandRcon: 211,
    heightDialogFooter: 45,
    rowList: 17,
    rowHeader: 18,
    rowSidebar: 18,
    rowDetails: 17,
    rowMenu: 19,
    rowInfo: 20,
    heightPingGraphBand: 40,
    heightListMin: 103,
    sizeBandInfoMin: 240,
    sizeBandPlayersMin: 200,
    sizeBandCvarsMin: 220,
    spaceSplitterHit: 7,
    sizeSidebar: 190,
    sizeCaptionButton: 46,
    sizeNavItem: 112,
    sizeSwitch: 28,
    sizeKnob: 12,
    sizeScrollThin: 4,
    sizeScrollHover: 8,
    sizeIcon: 16,
    sizeIconNav: 20,
    sizeGameIcon: 16,
    sizeStatusDot: 8,
    sizeCapacityBar: 38,
    sizeLogo: 16,
    spaceButtonPad: 13,
    spaceButtonPadSmall: 10,
    spaceIconGap: 3,
    spaceFieldPad: 6,
    spaceComboPadLeft: 7,
    spaceComboPadRight: 22,
    spaceRowInset: 4,
    spaceMenuPad: 4,
    spaceMenuLabel: 14,
    spaceMenuLabelCheck: 32,
    spaceWindowPad: 8,
    spaceDialogPad: 16,
    spaceToolbarPad: 8,
    spaceToolbarGap: 6,
    spaceSegmentGap: 2,
    spaceButtonGap: 6,
    spaceCellPad: 5,
    spaceCheckGap: 5,
    spaceFocusRing: 2,
    strokeFocusRing: 1.5,
    strokeIcon: 1,
    strokeIconNav: 1.25,
    opacityDisabled: 0.5,
  );

  static const double designRows = 1.0;
  static const double designSpace = 1.0;
  static const double designText = 0;
  static const double compactRows = 0.8823529411764706;
  static const double compactSpace = 0.75;
  static const double compactText = -1;

  /// Derived sizes: [rows] scales heights, [space] paddings and gaps, [text] px on text sizes,
  /// [step] px of the text size step on text-bearing heights.
  RehlswMetrics derive({required double rows, required double space, required double text, required double step}) => RehlswMetrics(
    layout: space,
    textSize: text + step,
    radiusWindow: radiusWindow,
    radiusControl: radiusControl,
    radiusButton: radiusButton,
    radiusCombo: radiusCombo,
    radiusField: radiusField,
    radiusCheck: radiusCheck,
    radiusSwitch: radiusSwitch,
    radiusSegmented: radiusSegmented,
    radiusRow: radiusRow,
    radiusMenu: radiusMenu,
    radiusMenuRow: radiusMenuRow,
    radiusTooltip: radiusTooltip,
    radiusCard: radiusCard,
    radiusBadge: radiusBadge,
    radiusFocusRing: radiusFocusRing,
    radiusNavItem: radiusNavItem,
    radiusBubble: radiusBubble,
    heightButton: (heightButton * rows).roundToDouble() + step,
    heightButtonSmall: (heightButtonSmall * rows).roundToDouble() + step,
    heightCombo: (heightCombo * rows).roundToDouble() + step,
    heightField: (heightField * rows).roundToDouble() + step,
    heightSegmented: (heightSegmented * rows).roundToDouble() + step,
    heightTab: (heightTab * rows).roundToDouble() + step,
    heightCheck: heightCheck,
    heightRadio: heightRadio,
    heightSwitch: heightSwitch,
    heightTitleBar: (heightTitleBar * rows).roundToDouble() + step,
    heightCaptionButton: (heightCaptionButton * rows).roundToDouble() + step,
    heightToolbar: (heightToolbar * rows).roundToDouble() + step,
    heightNavBar: (heightNavBar * rows).roundToDouble() + step,
    heightNavItem: (heightNavItem * rows).roundToDouble() + step,
    heightButtonRow: (heightButtonRow * rows).roundToDouble() + step,
    heightMenuRow: (heightMenuRow * rows).roundToDouble() + step,
    heightMenuSeparator: heightMenuSeparator,
    heightTooltip: (heightTooltip * rows).roundToDouble() + step,
    heightBadge: (heightBadge * rows).roundToDouble() + step,
    heightCapacityBar: heightCapacityBar,
    heightInfoTab: (heightInfoTab * rows).roundToDouble() + step,
    heightBandFilters: (heightBandFilters * rows).roundToDouble() + 3 * step,
    heightBandDetails: (heightBandDetails * rows).roundToDouble() + 3 * step,
    heightBandRcon: (heightBandRcon * rows).roundToDouble() + 3 * step,
    heightDialogFooter: (heightDialogFooter * rows).roundToDouble() + step,
    rowList: (rowList * rows).roundToDouble() + step,
    rowHeader: (rowHeader * rows).roundToDouble() + step,
    rowSidebar: (rowSidebar * rows).roundToDouble() + step,
    rowDetails: (rowDetails * rows).roundToDouble() + step,
    rowMenu: (rowMenu * rows).roundToDouble() + step,
    rowInfo: (rowInfo * rows).roundToDouble() + step,
    heightPingGraphBand: (heightPingGraphBand * rows).roundToDouble() + step,
    heightListMin: (heightListMin * rows).roundToDouble() + step,
    sizeBandInfoMin: (sizeBandInfoMin * rows).roundToDouble(),
    sizeBandPlayersMin: (sizeBandPlayersMin * rows).roundToDouble(),
    sizeBandCvarsMin: (sizeBandCvarsMin * rows).roundToDouble(),
    spaceSplitterHit: math.max(1.0, (spaceSplitterHit * space).roundToDouble()),
    sizeSidebar: (sizeSidebar * rows).roundToDouble() + 10 * step,
    sizeCaptionButton: sizeCaptionButton,
    sizeNavItem: (sizeNavItem * rows).roundToDouble() + 6 * step,
    sizeSwitch: sizeSwitch,
    sizeKnob: sizeKnob,
    sizeScrollThin: sizeScrollThin,
    sizeScrollHover: sizeScrollHover,
    sizeIcon: sizeIcon,
    sizeIconNav: sizeIconNav,
    sizeGameIcon: sizeGameIcon,
    sizeStatusDot: sizeStatusDot,
    sizeCapacityBar: sizeCapacityBar,
    sizeLogo: sizeLogo,
    spaceButtonPad: math.max(1.0, (spaceButtonPad * space).roundToDouble()),
    spaceButtonPadSmall: math.max(1.0, (spaceButtonPadSmall * space).roundToDouble()),
    spaceIconGap: math.max(1.0, (spaceIconGap * space).roundToDouble()),
    spaceFieldPad: math.max(1.0, (spaceFieldPad * space).roundToDouble()),
    spaceComboPadLeft: math.max(1.0, (spaceComboPadLeft * space).roundToDouble()),
    spaceComboPadRight: math.max(1.0, (spaceComboPadRight * space).roundToDouble()),
    spaceRowInset: math.max(1.0, (spaceRowInset * space).roundToDouble()),
    spaceMenuPad: math.max(1.0, (spaceMenuPad * space).roundToDouble()),
    spaceMenuLabel: math.max(1.0, (spaceMenuLabel * space).roundToDouble()),
    spaceMenuLabelCheck: math.max(1.0, (spaceMenuLabelCheck * space).roundToDouble()),
    spaceWindowPad: math.max(1.0, (spaceWindowPad * space).roundToDouble()),
    spaceDialogPad: math.max(1.0, (spaceDialogPad * space).roundToDouble()),
    spaceToolbarPad: math.max(1.0, (spaceToolbarPad * space).roundToDouble()),
    spaceToolbarGap: math.max(1.0, (spaceToolbarGap * space).roundToDouble()),
    spaceSegmentGap: math.max(1.0, (spaceSegmentGap * space).roundToDouble()),
    spaceButtonGap: math.max(1.0, (spaceButtonGap * space).roundToDouble()),
    spaceCellPad: math.max(1.0, (spaceCellPad * space).roundToDouble()),
    spaceCheckGap: math.max(1.0, (spaceCheckGap * space).roundToDouble()),
    spaceFocusRing: math.max(1.0, (spaceFocusRing * space).roundToDouble()),
    strokeFocusRing: strokeFocusRing,
    strokeIcon: strokeIcon,
    strokeIconNav: strokeIconNav,
    opacityDisabled: opacityDisabled,
  );

  /// A design literal (px) at this density.
  double px(double v) => (v * layout).roundToDouble();

  /// These sizes with some replaced (size presets, 13 S75).
  RehlswMetrics copyWith({
    double? layout,
    double? textSize,
    double? radiusWindow,
    double? radiusControl,
    double? radiusButton,
    double? radiusCombo,
    double? radiusField,
    double? radiusCheck,
    double? radiusSwitch,
    double? radiusSegmented,
    double? radiusRow,
    double? radiusMenu,
    double? radiusMenuRow,
    double? radiusTooltip,
    double? radiusCard,
    double? radiusBadge,
    double? radiusFocusRing,
    double? radiusNavItem,
    double? radiusBubble,
    double? heightButton,
    double? heightButtonSmall,
    double? heightCombo,
    double? heightField,
    double? heightSegmented,
    double? heightTab,
    double? heightCheck,
    double? heightRadio,
    double? heightSwitch,
    double? heightTitleBar,
    double? heightCaptionButton,
    double? heightToolbar,
    double? heightNavBar,
    double? heightNavItem,
    double? heightButtonRow,
    double? heightMenuRow,
    double? heightMenuSeparator,
    double? heightTooltip,
    double? heightBadge,
    double? heightCapacityBar,
    double? heightInfoTab,
    double? heightBandFilters,
    double? heightBandDetails,
    double? heightBandRcon,
    double? heightDialogFooter,
    double? rowList,
    double? rowHeader,
    double? rowSidebar,
    double? rowDetails,
    double? rowMenu,
    double? rowInfo,
    double? heightPingGraphBand,
    double? heightListMin,
    double? sizeBandInfoMin,
    double? sizeBandPlayersMin,
    double? sizeBandCvarsMin,
    double? spaceSplitterHit,
    double? sizeSidebar,
    double? sizeCaptionButton,
    double? sizeNavItem,
    double? sizeSwitch,
    double? sizeKnob,
    double? sizeScrollThin,
    double? sizeScrollHover,
    double? sizeIcon,
    double? sizeIconNav,
    double? sizeGameIcon,
    double? sizeStatusDot,
    double? sizeCapacityBar,
    double? sizeLogo,
    double? spaceButtonPad,
    double? spaceButtonPadSmall,
    double? spaceIconGap,
    double? spaceFieldPad,
    double? spaceComboPadLeft,
    double? spaceComboPadRight,
    double? spaceRowInset,
    double? spaceMenuPad,
    double? spaceMenuLabel,
    double? spaceMenuLabelCheck,
    double? spaceWindowPad,
    double? spaceDialogPad,
    double? spaceToolbarPad,
    double? spaceToolbarGap,
    double? spaceSegmentGap,
    double? spaceButtonGap,
    double? spaceCellPad,
    double? spaceCheckGap,
    double? spaceFocusRing,
    double? strokeFocusRing,
    double? strokeIcon,
    double? strokeIconNav,
    double? opacityDisabled,
  }) => RehlswMetrics(
    layout: layout ?? this.layout,
    textSize: textSize ?? this.textSize,
    radiusWindow: radiusWindow ?? this.radiusWindow,
    radiusControl: radiusControl ?? this.radiusControl,
    radiusButton: radiusButton ?? this.radiusButton,
    radiusCombo: radiusCombo ?? this.radiusCombo,
    radiusField: radiusField ?? this.radiusField,
    radiusCheck: radiusCheck ?? this.radiusCheck,
    radiusSwitch: radiusSwitch ?? this.radiusSwitch,
    radiusSegmented: radiusSegmented ?? this.radiusSegmented,
    radiusRow: radiusRow ?? this.radiusRow,
    radiusMenu: radiusMenu ?? this.radiusMenu,
    radiusMenuRow: radiusMenuRow ?? this.radiusMenuRow,
    radiusTooltip: radiusTooltip ?? this.radiusTooltip,
    radiusCard: radiusCard ?? this.radiusCard,
    radiusBadge: radiusBadge ?? this.radiusBadge,
    radiusFocusRing: radiusFocusRing ?? this.radiusFocusRing,
    radiusNavItem: radiusNavItem ?? this.radiusNavItem,
    radiusBubble: radiusBubble ?? this.radiusBubble,
    heightButton: heightButton ?? this.heightButton,
    heightButtonSmall: heightButtonSmall ?? this.heightButtonSmall,
    heightCombo: heightCombo ?? this.heightCombo,
    heightField: heightField ?? this.heightField,
    heightSegmented: heightSegmented ?? this.heightSegmented,
    heightTab: heightTab ?? this.heightTab,
    heightCheck: heightCheck ?? this.heightCheck,
    heightRadio: heightRadio ?? this.heightRadio,
    heightSwitch: heightSwitch ?? this.heightSwitch,
    heightTitleBar: heightTitleBar ?? this.heightTitleBar,
    heightCaptionButton: heightCaptionButton ?? this.heightCaptionButton,
    heightToolbar: heightToolbar ?? this.heightToolbar,
    heightNavBar: heightNavBar ?? this.heightNavBar,
    heightNavItem: heightNavItem ?? this.heightNavItem,
    heightButtonRow: heightButtonRow ?? this.heightButtonRow,
    heightMenuRow: heightMenuRow ?? this.heightMenuRow,
    heightMenuSeparator: heightMenuSeparator ?? this.heightMenuSeparator,
    heightTooltip: heightTooltip ?? this.heightTooltip,
    heightBadge: heightBadge ?? this.heightBadge,
    heightCapacityBar: heightCapacityBar ?? this.heightCapacityBar,
    heightInfoTab: heightInfoTab ?? this.heightInfoTab,
    heightBandFilters: heightBandFilters ?? this.heightBandFilters,
    heightBandDetails: heightBandDetails ?? this.heightBandDetails,
    heightBandRcon: heightBandRcon ?? this.heightBandRcon,
    heightDialogFooter: heightDialogFooter ?? this.heightDialogFooter,
    rowList: rowList ?? this.rowList,
    rowHeader: rowHeader ?? this.rowHeader,
    rowSidebar: rowSidebar ?? this.rowSidebar,
    rowDetails: rowDetails ?? this.rowDetails,
    rowMenu: rowMenu ?? this.rowMenu,
    rowInfo: rowInfo ?? this.rowInfo,
    heightPingGraphBand: heightPingGraphBand ?? this.heightPingGraphBand,
    heightListMin: heightListMin ?? this.heightListMin,
    sizeBandInfoMin: sizeBandInfoMin ?? this.sizeBandInfoMin,
    sizeBandPlayersMin: sizeBandPlayersMin ?? this.sizeBandPlayersMin,
    sizeBandCvarsMin: sizeBandCvarsMin ?? this.sizeBandCvarsMin,
    spaceSplitterHit: spaceSplitterHit ?? this.spaceSplitterHit,
    sizeSidebar: sizeSidebar ?? this.sizeSidebar,
    sizeCaptionButton: sizeCaptionButton ?? this.sizeCaptionButton,
    sizeNavItem: sizeNavItem ?? this.sizeNavItem,
    sizeSwitch: sizeSwitch ?? this.sizeSwitch,
    sizeKnob: sizeKnob ?? this.sizeKnob,
    sizeScrollThin: sizeScrollThin ?? this.sizeScrollThin,
    sizeScrollHover: sizeScrollHover ?? this.sizeScrollHover,
    sizeIcon: sizeIcon ?? this.sizeIcon,
    sizeIconNav: sizeIconNav ?? this.sizeIconNav,
    sizeGameIcon: sizeGameIcon ?? this.sizeGameIcon,
    sizeStatusDot: sizeStatusDot ?? this.sizeStatusDot,
    sizeCapacityBar: sizeCapacityBar ?? this.sizeCapacityBar,
    sizeLogo: sizeLogo ?? this.sizeLogo,
    spaceButtonPad: spaceButtonPad ?? this.spaceButtonPad,
    spaceButtonPadSmall: spaceButtonPadSmall ?? this.spaceButtonPadSmall,
    spaceIconGap: spaceIconGap ?? this.spaceIconGap,
    spaceFieldPad: spaceFieldPad ?? this.spaceFieldPad,
    spaceComboPadLeft: spaceComboPadLeft ?? this.spaceComboPadLeft,
    spaceComboPadRight: spaceComboPadRight ?? this.spaceComboPadRight,
    spaceRowInset: spaceRowInset ?? this.spaceRowInset,
    spaceMenuPad: spaceMenuPad ?? this.spaceMenuPad,
    spaceMenuLabel: spaceMenuLabel ?? this.spaceMenuLabel,
    spaceMenuLabelCheck: spaceMenuLabelCheck ?? this.spaceMenuLabelCheck,
    spaceWindowPad: spaceWindowPad ?? this.spaceWindowPad,
    spaceDialogPad: spaceDialogPad ?? this.spaceDialogPad,
    spaceToolbarPad: spaceToolbarPad ?? this.spaceToolbarPad,
    spaceToolbarGap: spaceToolbarGap ?? this.spaceToolbarGap,
    spaceSegmentGap: spaceSegmentGap ?? this.spaceSegmentGap,
    spaceButtonGap: spaceButtonGap ?? this.spaceButtonGap,
    spaceCellPad: spaceCellPad ?? this.spaceCellPad,
    spaceCheckGap: spaceCheckGap ?? this.spaceCheckGap,
    spaceFocusRing: spaceFocusRing ?? this.spaceFocusRing,
    strokeFocusRing: strokeFocusRing ?? this.strokeFocusRing,
    strokeIcon: strokeIcon ?? this.strokeIcon,
    strokeIconNav: strokeIconNav ?? this.strokeIconNav,
    opacityDisabled: opacityDisabled ?? this.opacityDisabled,
  );
}
