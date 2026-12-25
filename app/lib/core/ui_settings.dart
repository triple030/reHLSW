import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Offset, Size;
import 'package:rehlsw_platform/pure.dart' as plat;

import '../theme/classic_skins.g.dart';
import '../theme/colour_model.dart';
import '../theme/theme.dart';
import '../theme/tracker_scheme.dart';
import 'host_caps.dart';

/// The settings the windows read (13-settings): density, text step, skin mode, splitters, panels.
/// Values live in the platform Settings; every change is saved batched.
class UiSettings extends ChangeNotifier {
  UiSettings(this.settings, {VoidCallback? save}) : _save = save ?? (() {});

  /// Memory only (tests).
  factory UiSettings.memory() => UiSettings(plat.Settings());

  final plat.Settings settings;
  final VoidCallback _save;

  /// `ui.density` (13 S75): the size preset (compact, default, large; an old `design` is compact).
  plat.SizePreset get preset => plat.SizePreset.of(settings.get('ui.density'));
  void setPreset(plat.SizePreset p) => _set(() => settings.set('ui.density', p.name));

  /// The language (13 S65d): saved with the batch like every choice that shows at once.
  void setLanguage(String key) => _set(() => settings.language = key);

  /// `ZoomStep` within the range of the text font (S31, S34).
  int get textStep => settings.chatFont.clampStep(settings.zoomStep);

  /// Pixels the step adds to the design text size (S33).
  int get textPx => plat.ChatFonts.vectorDelta(textStep);

  /// Resolved skin and theme (13 S20 to S25); every active skin also takes curated themes and Custom (S77).
  String get skin => plat.Skins.resolve(settings.get('ui.skin'), settings.get('ui.theme')).skin;
  String get theme {
    final raw = settings.get('ui.theme');
    final stored = settings.get('ui.skin');
    final r = plat.Skins.resolve(stored, raw);
    // every skin: the curated themes, user .res schemes, and Custom (13 S77, S85a, S85d); a moved Windows skin had none (S24c)
    if (plat.Skins.takesPresets(stored) && (raw == custom || TrackerSchemeRegistry.hasUserScheme(raw))) {
      return raw;
    }
    return r.theme;
  }

  /// Surface opacity percentage `60..100` (`ui.opacity`, default 100).
  int get opacity => settings.intOf('ui.opacity');

  /// Surface opacity scale `0.60..1.00`.
  double get opacityScale => opacity / 100.0;

  void setOpacity(int pct) {
    final next = pct.clamp(60, 100);
    if (opacity == next && settings.get('ui.opacity') == '$next') {
      return;
    }
    _set(() => settings.set('ui.opacity', '$next'));
  }

  bool _composited = true;

  /// Whether the host desktop supports per-pixel RGBA window transparency.
  bool get composited => _composited;

  void setComposited(bool v) {
    if (_composited != v) {
      _composited = v;
      _colorsKey = null;
      notifyListeners();
    }
  }

  /// Invalidates cached colours after importing, saving, deleting, or reloading user schemes.
  void notifyThemesChanged() {
    _colorsKey = null;
    _customOverrideKey = null;
    notifyListeners();
  }

  /// Notifies column-layout listeners without clearing theme colour caches.
  void notifyColumnsChanged() => notifyListeners();

  TrackerScheme? _previewScheme;

  /// Transient live-preview scheme active while the Theme Editor is open (never persisted on its own).
  TrackerScheme? get previewScheme => _previewScheme;

  /// Sets or clears the live-preview [TrackerScheme] across all open windows without touching settings.
  void setPreviewScheme(TrackerScheme? scheme) {
    if (identical(_previewScheme, scheme)) {
      return;
    }
    _previewScheme = scheme;
    _colorsKey = null;
    _customOverrideKey = null;
    notifyListeners();
  }

  String _cachedCustomYaml = '';
  TrackerScheme? _cachedCustomScheme;

  /// Persisted Theme Editor custom [TrackerScheme] stored in `ui.theme.custom`, or null when empty/invalid.
  TrackerScheme? get customScheme {
    final raw = settings.get('ui.theme.custom');
    if (raw.isEmpty) {
      _cachedCustomYaml = '';
      _cachedCustomScheme = null;
      return null;
    }
    if (raw == _cachedCustomYaml) {
      return _cachedCustomScheme;
    }
    _cachedCustomYaml = raw;
    try {
      _cachedCustomScheme = TrackerScheme.parseYaml(raw, fallbackName: custom);
    } on FormatException {
      _cachedCustomScheme = null;
    }
    return _cachedCustomScheme;
  }

  /// Persists a custom [TrackerScheme] edit under `Custom` and applies it across all open windows.
  void applyCustomScheme(TrackerScheme scheme) {
    final base = colourBase.name;
    final yaml = scheme.copyWith(name: custom).toYaml();
    _previewScheme = null;
    _colorsKey = null;
    _customOverrideKey = null;
    _set(() {
      settings
        ..set('ui.skin', skin)
        ..set('ui.theme', custom)
        ..set('ui.colour.base', base)
        ..set('ui.theme.custom', yaml)
        ..set('ui.opacity', '100');
    });
  }

  /// Extracts an editable [TrackerScheme] representing the currently visible theme.
  TrackerScheme activeEditableScheme() {
    if (_previewScheme != null) {
      return _previewScheme!;
    }
    final t = theme;
    if (t == custom && customScheme != null) {
      return customScheme!;
    }
    final registered = TrackerSchemeRegistry.byName(t);
    if (registered != null) {
      return forSkin(registered);
    }
    return TrackerScheme.fromRehlswColors(
      colorsFor(composited: _composited),
      name: t,
      borderStyle: px2003 ? TrackerBorderStyle.bevel3d : TrackerBorderStyle.subtle,
    );
  }

  /// The skin whose colours the model makes (13 S77); the kit skins shift their designed colours (S85b, S85d).
  static const String colourSkin = 'reHLSW', custom = 'Custom';

  /// The border style every theme takes under the skin (13 S28c): subtle under reHLSW; null = the theme's own.
  TrackerBorderStyle? get skinBorderStyle => skin == colourSkin ? TrackerBorderStyle.subtle : null;

  /// [scheme] as the skin shows it (13 S28c).
  TrackerScheme forSkin(TrackerScheme scheme) {
    final style = skinBorderStyle;
    return style == null || style == scheme.borderStyle ? scheme : scheme.copyWith(borderStyle: style);
  }

  /// The skins whose colours the model makes as reHLSW's (13 S100e: reHLSW Retro draws in the reHLSW colours).
  static const Set<String> _modelSkins = <String>{colourSkin, plat.Skins.retro};
  bool get _modelSkin => _modelSkins.contains(skin);

  /// The one-window Servers window of reHLSW Retro (13 S100b, S100e).
  bool get oneWindow => skin == plat.Skins.retro;
  static final Set<String> _colourThemes = <String>{for (final p in ColourModel.presets) p.name, custom};
  static bool _isColourTheme(String t) => _colourThemes.contains(t) || TrackerSchemeRegistry.hasUserScheme(t);

  /// The Theme combo's list (S77, S85a, S85d): the skin's default + built-in TrackerSchemes + user `.res` schemes, then Custom.
  List<String> get themeNames => <String>[
    ...plat.Skins.byName(skin)?.themes ?? const <String>[plat.Skins.defaultTheme],
    ...TrackerSchemeRegistry.userSchemeNames,
    custom,
  ];

  /// A kit skin's designed theme a preset or Custom shifts (S85b, S85d): switches Dark/Bright live at [ColourModel.darkBelow]
  /// so brightness drags flip fonts cleanly while keeping [colourBase] for Reset; null under reHLSW.
  RehlswColors? _kitBaseFor(double brightness) {
    if (_modelSkin) {
      return null;
    }
    final s = plat.Skins.byName(skin);
    final want = '$skin ${brightness < ColourModel.darkBelow ? 'Dark' : 'Bright'}';
    if (s != null && s.themes.contains(want)) {
      return classicSkinThemes[want];
    }
    final b = colourBase;
    if (b.fixed != null && b.fixed!.kit != null) {
      return b.fixed;
    }
    final name = s == null || s.themes.isEmpty ? null : s.themes.first;
    return name == null ? null : classicSkinThemes[name];
  }

  /// Bright vs Dark mode of the active theme (S21, S24).
  bool get bright => _modelSkin || _isColourTheme(theme) ? !colors.isDark : theme.endsWith(' Bright');

  /// The last preset (`ui.colour.base`, S80, S84): the theme itself while it is a preset; unknown: reHLSW Dark. A kit
  /// skin's base is one of its designed themes (S85a); unknown: its first.
  ColourPreset get colourBase {
    final t = theme;
    if (!_modelSkin) {
      // a kit skin: its designed base theme, one of the shared TrackerSchemes, or a user .res scheme (S85d)
      final s = plat.Skins.byName(skin);
      final rawBase = t != custom ? t : settings.get('ui.colour.base');
      final name = plat.Skins.movedTheme(rawBase);
      final own = s != null && s.themes.contains(name) ? classicSkinThemes[name] : null;
      if (own != null) {
        return ColourModel.presetOf(own);
      }
      final preset = ColourModel.byName(rawBase);
      if (preset != null && (preset.isCurated || preset.scheme != null)) {
        return preset;
      }
      final first = s == null || s.themes.isEmpty ? null : classicSkinThemes[s.themes.first];
      return first == null ? ColourModel.rehlswDark : ColourModel.presetOf(first);
    }
    if (t != custom) {
      return ColourModel.byName(t) ?? ColourModel.rehlswDark;
    }
    // a base of the removed skin reads as reHLSW's (S24a)
    return ColourModel.byName(plat.Skins.movedTheme(settings.get('ui.colour.base'))) ?? ColourModel.rehlswDark;
  }

  /// What the four sliders show (S79): a preset's values, or the kept Custom values (bounded, S84).
  ColourValues get colourValues {
    final base = colourBase.values;
    if (theme != custom) {
      return base;
    }
    double read(String key, double max, double def) {
      final v = double.tryParse(settings.get(key).trim());
      return v == null || !v.isFinite ? def : v.clamp(0, max).toDouble();
    }

    return ColourValues(
      hue: read('ui.colour.hue', 360, base.hue),
      brightness: read('ui.colour.brightness', 100, base.brightness * 100) / 100,
      intensity: read('ui.colour.intensity', 100, base.intensity * 100) / 100,
      buttons: read('ui.colour.buttons', 100, base.buttons * 100) / 100,
    );
  }

  /// The four values equal the base preset's, opacity is 100%, and no custom scheme override is active.
  bool get coloursAtBase => _previewScheme == null && !(theme == custom && customScheme != null) && colourValues.near(colourBase.values) && opacity == 100;

  /// Moving a slider (S80): Custom, the base stays, every window recolours at once (S83).
  void setColourValues(ColourValues v) {
    final base = colourBase.name;
    String f(double x) => x.toStringAsFixed(3);
    final sh = f(v.hue.clamp(0, 360));
    final sb = f(v.brightness.clamp(0, 1) * 100);
    final si = f(v.intensity.clamp(0, 1) * 100);
    final sbtn = f(v.buttons.clamp(0, 1) * 100);
    if (settings.get('ui.theme') == custom &&
        settings.get('ui.theme.custom').isEmpty &&
        settings.get('ui.colour.base') == base &&
        settings.get('ui.colour.hue') == sh &&
        settings.get('ui.colour.brightness') == sb &&
        settings.get('ui.colour.intensity') == si &&
        settings.get('ui.colour.buttons') == sbtn) {
      return;
    }
    _previewScheme = null;
    _customOverrideKey = null;
    _set(() {
      settings
        // the skin stays (S85c)
        ..set('ui.skin', skin)
        ..set('ui.theme', custom)
        ..set('ui.theme.custom', '')
        ..set('ui.colour.base', base)
        ..set('ui.colour.hue', sh)
        ..set('ui.colour.brightness', sb)
        ..set('ui.colour.intensity', si)
        ..set('ui.colour.buttons', sbtn);
    });
  }

  /// Reset to the base preset and 100% opacity (S80).
  void resetColours() {
    _previewScheme = null;
    _colorsKey = null;
    _customOverrideKey = null;
    _set(() {
      final baseName = colourBase.name;
      final s = plat.Skins.byName(skin);
      settings
        ..set('ui.opacity', '100')
        ..set('ui.theme.custom', '');
      if (s != null && themeNames.contains(baseName)) {
        if (baseName != custom) {
          settings.set('ui.colour.base', baseName);
        }
        settings
          ..set('ui.skin', s.name)
          ..set('ui.theme', baseName);
      }
    });
  }

  /// The colours of every window (13 S28, S81): designed themes as they are, presets and Custom from the model; the
  /// themes of a kit skin (the classic skins) with their kit (13 S86, S96).
  RehlswColors get colors => colorsFor(composited: _composited);

  /// Resolves the active theme for a specific [composited] state (true for per-pixel RGBA desktop compositing,
  /// false for non-composited X11 / Xvfb / RDP fallback with opaque alpha-blended backing).
  RehlswColors colorsFor({required bool composited}) {
    final t = theme;
    final override = _previewScheme ?? (t == custom ? customScheme : null);
    if (override != null) {
      final key = (skin, t, override, composited);
      if (key == _customOverrideKey && _customOverrideColors != null) {
        return _customOverrideColors!;
      }
      _customOverrideKey = key;
      if (!_modelSkin) {
        final tpl = _kitBaseFor(override.isDark ? 0.2 : 0.8) ?? classic2003Original;
        return _customOverrideColors = override.compileToClassic2003(
          template: tpl,
          composited: composited,
          opacityScale: 1.0,
          nameOverride: override.name,
        );
      }
      return _customOverrideColors = override.compileToRehlswColors(
        isRetro: oneWindow,
        composited: composited,
        opacityScale: 1.0,
        nameOverride: override.name,
      );
    }
    final opPct = opacity;
    final opScale = opPct / 100.0;
    final designed = classicSkinThemes[t];
    if (designed != null) {
      if (!composited || opPct >= 100) {
        return designed;
      }
      final key = (skin, t, t, null, composited, opPct);
      if (key == _colorsKey && _colors != null) {
        return _colors!;
      }
      _colorsKey = key;
      return _colors = ColourModel.applyOpacity(designed, composited: composited, opacityScale: opScale);
    }
    final colour = _isColourTheme(t);
    final base = colour ? colourBase : ColourModel.rehlswDark;
    final v = colour ? colourValues : null;
    final key = (skin, t, base.name, v, composited, opPct);
    if (key == _colorsKey && _colors != null) {
      return _colors!;
    }
    _colorsKey = key;
    final kitBase = colour && v != null ? _kitBaseFor(v.brightness) : null;
    if (kitBase != null) {
      // TrackerSchemes & curated themes on 2003 compile with 1 px bevels/wireframes, RGBA alpha, and WCAG AA ink;
      // Custom dragged from 2003 Original shifts its designed colours directly (S85b).
      if (base.isCurated) {
        return _colors = ColourModel.classic2003(
          v!,
          base,
          template: kitBase,
          name: t,
          composited: composited,
          opacityScale: opScale,
        );
      }
      final from = ColourModel.presetOf(kitBase).values;
      final accentHue = base.fixed == null ? ColourModel.oklch(base.accent).h : null;
      return _colors = ColourModel.applyOpacity(
        ColourModel.shift(kitBase, from, v!, name: t, accentHue: accentHue),
        composited: composited,
        opacityScale: opScale,
      );
    }
    if (v == null) {
      final def = t.endsWith(' Bright') ? RehlswColors.bright : RehlswColors.dark;
      return _colors = ColourModel.applyOpacity(def, composited: composited, opacityScale: opScale);
    }
    return _colors = ColourModel.colours(
      v,
      base,
      name: t,
      isRetro: oneWindow,
      composited: composited,
      opacityScale: opScale,
      borderStyle: skinBorderStyle,
    );
  }

  (String, String, String, ColourValues?, bool, int)? _colorsKey;
  RehlswColors? _colors;
  (String, String, TrackerScheme, bool)? _customOverrideKey;
  RehlswColors? _customOverrideColors;

  /// Choosing a skin keeps a shared curated, user, or custom editor theme when supported, otherwise selects its default theme (S23, S28).
  void setSkin(String s) => _set(() {
    final resolved = plat.Skins.byName(s)?.name ?? plat.Skins.defaultSkin;
    final cur = theme;
    final kept = cur == custom ? customScheme : null;
    final keepCustom = kept != null;
    final nextTheme = (TrackerSchemeRegistry.hasUserScheme(cur) || keepCustom) ? cur : plat.Skins.themeOnSkinChange(resolved, cur);
    // 13 S28c: a kept Custom scheme that comes from another skin takes the subtle borders of reHLSW
    if (kept != null && resolved == colourSkin && skin != colourSkin && kept.borderStyle != TrackerBorderStyle.subtle) {
      settings.set('ui.theme.custom', kept.copyWith(name: custom, borderStyle: TrackerBorderStyle.subtle).toYaml());
    }
    settings
      ..set('ui.skin', resolved)
      ..set('ui.theme', nextTheme);
    if (plat.Skins.isCurated(nextTheme) || TrackerSchemeRegistry.hasUserScheme(nextTheme)) {
      settings.set('ui.colour.base', nextTheme);
    }
  });

  /// Choosing another theme of the active skin applies live (S23, S28); a reHLSW preset also becomes the base (S80).
  void setTheme(String t) => _set(() {
    final s = plat.Skins.byName(skin);
    if (s == null || !themeNames.contains(t)) {
      return;
    }
    if (t != custom) {
      settings.set('ui.colour.base', t);
    }
    settings
      ..set('ui.skin', s.name)
      ..set('ui.theme', t);
  });

  /// Bright or Dark of the active skin when it has both (13 S93), else of reHLSW.
  void setBright(bool v) => _set(() {
    if (oneWindow) {
      // reHLSW Retro keeps its skin (S100v)
      settings
        ..set('ui.skin', skin)
        ..set('ui.theme', v ? plat.Skins.retroBright : plat.Skins.retroDark);
      return;
    }
    final s = plat.Skins.byName(skin);
    final t = '${s?.name} ${v ? 'Bright' : 'Dark'}';
    final keep = s != null && s.themes.contains(t);
    settings
      ..set('ui.skin', keep ? s.name : 'reHLSW')
      ..set('ui.theme', keep ? t : (v ? 'reHLSW Bright' : 'reHLSW Dark'));
  });

  /// Smooth Window Rendering (`ui.smooth`): GNOME 50 style pop-in animation for newly opened windows and dialogs.
  bool get smoothWindows => settings.getBool('ui.smooth', false);

  /// Optional custom UI font family for modern looks (`ui.font`; empty = default Lucida Sans Unicode).
  String get fontFamily => settings.get('ui.font').trim();
  void setFontFamily(String font) {
    final next = font.trim();
    if (fontFamily == next && settings.get('ui.font') == next) {
      return;
    }
    _set(() => settings.set('ui.font', next));
  }

  (plat.SizePreset, int, String?, RehlswMetrics)? _textStylesKey;
  RehlswTextStyles? _textStyles;

  /// Cached [RehlswTextStyles] for [metrics] and [colors], applying `ui.font` on modern skins.
  /// Keyed on `(preset, textPx, effectiveFont, metrics)` so colour drags and unrelated rebuilds
  /// keep the exact same instance and never invalidate list layout caches.
  RehlswTextStyles textStylesFor(RehlswMetrics metrics, {RehlswColors? colors}) {
    final c = colors ?? this.colors;
    final kit = c.kit;
    final custom = kit == null ? fontFamily : '';
    final effectiveFont = kit?.textFamily ?? (custom.isEmpty ? null : custom);
    final key = (preset, textPx, effectiveFont, metrics);
    if (_textStyles != null && _textStylesKey == key) {
      return _textStyles!;
    }
    _textStylesKey = key;
    return _textStyles = RehlswTextStyles(
      metrics,
      listExtra: (preset.text - 11).toDouble(),
      fontFamily: effectiveFont,
    );
  }

  /// Cached [RehlswTextStyles] for the active skin, size preset, text zoom, and `ui.font`.
  RehlswTextStyles get textStyles {
    final c = colors;
    final base = metricsFor(preset: preset, textPx: textPx);
    final m = c.kit == null ? base : c.kit!.chrome(base);
    return textStylesFor(m, colors: c);
  }

  /// Windows "Show animations" is off (13 S56b): no pop in, whatever `ui.smooth` says. Set once at start.
  static bool reduceMotion = false;
  void setSmoothWindows(bool v) => _set(() => settings.setBool('ui.smooth', v));

  void stepText(int delta) => _set(() => settings.zoomStep = settings.chatFont.clampStep(textStep + delta));
  void resetText() => _set(() => settings.zoomStep = 0);

  double? _num(String key, double min, double max) {
    final v = double.tryParse(settings.get(key));
    return v == null || !v.isFinite ? null : v.clamp(min, max);
  }

  /// Dragged sizes (logical px); null = the design size.
  double? get sidebarWidth => _num('srv.sideW', 100, 800);
  double? get bandHeight => _num('srv.bandH', 40, 1000);
  double? get detailsHeight => _num('srv.detailsH', 80, 2000);
  void setSidebarWidth(double w) => _set(() => settings.set('srv.sideW', w.toStringAsFixed(0)));
  void setBandHeight(double h) => _set(() => settings.set('srv.bandH', h.toStringAsFixed(0)));
  void setDetailsHeight(double h) => _set(() => settings.set('srv.detailsH', h.toStringAsFixed(0)));

  /// Panels shown: sidebar, filter band, details band (Info).
  bool get sidebar => settings.getBool('srv.sidebar', true);
  bool get filters => settings.getBool('srv.filters', true);
  bool get info => settings.getBool('srv.info', hostHasDesktop || _serverChosen);
  void setSidebar(bool v) => _set(() => settings.setBool('srv.sidebar', v));
  void setFilters(bool v) => _set(() => settings.setBool('srv.filters', v));
  void setInfo(bool v) => _set(() => settings.setBool('srv.info', v));

  /// In a browser the Preview band stays closed until a server is chosen, so the list has the room. Once the user opened
  /// or closed it, only that counts.
  bool _serverChosen = false;
  void serverChosen() {
    if (!hostHasDesktop && !_serverChosen) {
      _serverChosen = true;
      notifyListeners();
    }
  }

  /// The smallest Servers window (13 S53d): 1000 x 600; the Original skins keep the old app's 1080 (its filter bar
  /// needs that much: three field columns and two check box columns).
  Size get serversMin => pxOld ? const Size(1080, 600) : serversMinPlain;
  static const Size serversMinPlain = Size(1000, 600);

  /// Rcon band shown (`srv.rcon`) and its dragged height (`srv.rconH`).
  bool get rcon => settings.getBool('srv.rcon', false);
  double? get rconHeight => _num('srv.rconH', 40, 2000);
  void setRcon(bool v) => _set(() => settings.setBool('srv.rcon', v));
  void setRconHeight(double h) => _set(() => settings.set('srv.rconH', h.toStringAsFixed(0)));

  /// The Games window's AVAILABLE GAMES group folded (`games.availableClosed`), every look.
  bool get availableClosed => settings.getBool('games.availableClosed', false);
  void setAvailableClosed(bool v) => _set(() => settings.setBool('games.availableClosed', v));

  /// Sidebar sections folded ([-] / [+]).
  Set<String> get closedSections => settings.get('srv.side.closed').split(',').where((s) => s.isNotEmpty).toSet();
  void toggleSection(String s) => _set(() {
    final c = closedSections;
    c.contains(s) ? c.remove(s) : c.add(s);
    settings.set('srv.side.closed', c.join(','));
  });

  /// Sidebar sections hidden by the sidebar menu (05 L30c, `srv.side.hidden`).
  Set<String> get hiddenSections => settings.get('srv.side.hidden').split(',').where((s) => s.isNotEmpty).toSet();
  void setSectionShown(String s, bool shown) => _set(() {
    final h = hiddenSections;
    shown ? h.remove(s) : h.add(s);
    settings.set('srv.side.hidden', h.join(','));
  });
  void showAllSections() => _set(() => settings.set('srv.side.hidden', ''));

  /// Column widths (L25 `srv.cols` "order|widths"); a missing width is the design width.
  Map<String, double> get columnWidths {
    final p = settings.get('srv.cols').split('|');
    if (p.length != 2) {
      return {};
    }
    final names = p[0].split(','), widths = p[1].split(',');
    return {
      for (var i = 0; i < names.length && i < widths.length; i++)
        if (double.tryParse(widths[i]) case final w? when w >= 20 && w <= 2000) names[i]: w,
    };
  }

  void setColumnWidths(Map<String, double> w) => _set(() {
    settings.set('srv.cols', '${w.keys.join(',')}|${w.values.map((v) => v.toStringAsFixed(0)).join(',')}');
  });

  /// Columns moved by dragging their title (L25, `srv.order`): ids left to right; # and the lock column never move.
  /// Unknown, doubled and fixed ids are dropped.
  List<String> get columnOrder {
    final out = <String>[];
    for (final id in settings.get('srv.order').split(',').take(40)) {
      if (movableColumns.contains(id) && !out.contains(id)) {
        out.add(id);
      }
    }
    return out;
  }

  /// The columns a drag can move (every one but # and the lock).
  static const List<String> movableColumns = <String>['Servers', 'Game', 'Mode', 'Players', 'Map', 'Latency', 'Version', 'IP address'];

  void setColumnOrder(List<String> ids) => _set(() => settings.set('srv.order', ids.where(movableColumns.contains).take(20).join(',')));

  /// [id] to the place of [target] (the dragged column takes the target's place, the rest move along).
  void moveColumn(String id, String target) {
    if (id == target || !movableColumns.contains(id) || !movableColumns.contains(target)) {
      return;
    }
    final order = <String>[...columnOrder, for (final c in movableColumns) if (!columnOrder.contains(c)) c];
    final to = order.indexOf(target);
    order.remove(id);
    order.insert(to, id);
    setColumnOrder(order);
  }

  /// `srv.ip`: the IP column shown (default on).
  bool get ipColumn => settings.getBool('srv.ip', true);

  /// Columns of the server list hidden through the column menu (`srv.hide`; the IP column is `srv.ip`). The Servers
  /// column always shows (06 S0 column menu).
  Set<String> get hiddenColumns => {
    ...settings.get('srv.hide').split(',').where((s) => s.isNotEmpty && s != 'Servers'),
    if (!ipColumn) 'IP address',
  };

  void setColumnShown(String id, bool shown) => _set(() {
    if (id == 'Servers') {
      return;
    }
    if (id == 'IP address') {
      settings.setBool('srv.ip', shown);
      return;
    }
    final h = settings.get('srv.hide').split(',').where((s) => s.isNotEmpty).toSet();
    shown ? h.remove(id) : h.add(id);
    settings.set('srv.hide', h.take(20).join(','));
  });

  /// Settings key for optional metadata columns (`Country`, `Anti-Cheat`, `AddOns`, `Limits`).
  static const String extraColsKey = 'srv.extraCols';

  /// Optional metadata columns toggleable in the column context menu (`srv.extraCols`, `Country` defaults on).
  static const Set<String> optionalColumns = <String>{'Country', 'Anti-Cheat', 'AddOns', 'Limits'};

  /// Enabled optional columns from settings (`Country` defaults on, others opt-in via column menu).
  Set<String> get enabledOptionalColumns {
    if (!settings.ini.containsKey(extraColsKey)) {
      return const <String>{'Country'};
    }
    final raw = settings.get(extraColsKey);
    if (raw.trim().isEmpty) {
      return const <String>{};
    }
    return <String>{
      for (final s in raw.split(','))
        if (optionalColumns.contains(s.trim())) s.trim(),
    };
  }

  /// Persists visibility of an optional column (`Country`, `Anti-Cheat`, `AddOns`, `Limits`).
  void setOptionalColumnShown(String id, bool shown) {
    if (!optionalColumns.contains(id)) {
      return;
    }
    _set(() {
      final next = Set<String>.of(enabledOptionalColumns);
      shown ? next.add(id) : next.remove(id);
      settings.set(extraColsKey, next.join(','));
    });
  }

  /// Reset column width: every kept width dropped (the design widths again).
  void resetColumnWidths() => _set(() => settings.set('srv.cols', ''));

  /// The kept place of a window that remembers it (`win.games`: Servers and Games only): the visible top left.
  Offset? windowPlace(String kind) {
    final p = settings.get('win.$kind').split(',');
    final x = p.length == 2 ? double.tryParse(p[0]) : null, y = p.length == 2 ? double.tryParse(p[1]) : null;
    return x == null || y == null || !x.isFinite || !y.isFinite || x.abs() > 100000 || y.abs() > 100000 ? null : Offset(x, y);
  }

  void setWindowPlace(String kind, Offset at) {
    settings.set('win.$kind', '${at.dx.round()},${at.dy.round()}');
    _save();
  }

  /// Kept visible size of a window (`win.servers.size`, logical px); null when not yet saved.
  Size? windowSize(String kind) {
    final p = settings.get('win.$kind.size').split(',');
    final w = p.length == 2 ? double.tryParse(p[0]) : null, h = p.length == 2 ? double.tryParse(p[1]) : null;
    if (w == null || h == null || !w.isFinite || !h.isFinite || w < 200 || h < 200 || w > 10000 || h > 10000) {
      return null;
    }
    return Size(w, h);
  }

  void setWindowSize(String kind, Size size) {
    final v = '${size.width.round()},${size.height.round()}';
    if (settings.get('win.$kind.size') != v) {
      settings.set('win.$kind.size', v);
      _save();
    }
  }

  /// The 2003 Original theme is on: its windows open at the old app's sizes (13 S97b).
  bool get px2003 {
    final kit = colors.kit;
    return kit != null && kit.pixelArt && kit.classic == '2003';
  }

  /// The 2003 Original theme is on: the Settings window opens at the classic skin's size (13 S97h, S98b).
  bool get pxOld => colors.kit?.pixelArt ?? false;

  /// Size of the Server info window without its Cvars part (06 S0, design 468 x 578), kept after each resize; the place never.
  Size get infoSize {
    final p = settings.get('win.info.size').split(',');
    final w = p.length == 2 ? double.tryParse(p[0]) : null, h = p.length == 2 ? double.tryParse(p[1]) : null;
    // 2003 Original: the old window, 468 x 574 under its 31 px title bar (13 S97c)
    final first = px2003 ? const Size(468, 575) : const Size(468, 578);
    return w == null || h == null || w < 400 || h < 400 || w > 10000 || h > 10000 ? first : Size(w, h);
  }

  void setInfoSize(Size s) {
    final v = '${s.width.round()},${s.height.round()}';
    if (settings.get('win.info.size') != v) {
      settings.set('win.info.size', v);
      _save();
    }
  }

  /// Server info: the Cvars part open (`gi.window.cvars`, 06 S0); it widens the window by [infoCvarsWidth].
  bool get infoCvars => settings.getBool('gi.window.cvars', false);
  void setInfoCvars(bool v) => _set(() => settings.setBool('gi.window.cvars', v));
  static const double infoCvarsWidth = 444;

  /// Toolbar mode `ui.toolbar.icons` (05 L0): icons only or icons with text.
  bool get toolbarIcons => settings.choiceOf('ui.toolbar.icons') == 'icons';
  void setToolbarIcons(bool v) => _set(() => settings.set('ui.toolbar.icons', v ? 'icons' : 'text'));

  /// Panels of the Preview band (06 S0): Players (`gi.players`) and Cvars (`gi.cvars`); the info column always shows.
  bool get playersPanel => settings.getBool('gi.players', true);
  bool get cvarsPanel => settings.getBool('gi.cvars', true);
  void setPlayersPanel(bool v) => _set(() => settings.setBool('gi.players', v));
  void setCvarsPanel(bool v) => _set(() => settings.setBool('gi.cvars', v));

  /// Dragged widths of the band columns (info, Players), this run only (06: not decided whether they are kept).
  final Map<String, double> bandColumns = <String, double>{};
  void setBandColumn(String id, double w) {
    bandColumns[id] = w;
    notifyListeners();
  }

  /// Dragged widths of the band tables' columns (`players.Name` ...), this run only.
  final Map<String, double> tableColumns = <String, double>{};
  void setTableColumn(String id, double w) {
    tableColumns[id] = w;
    notifyListeners();
  }

  /// Columns of the band tables hidden through their column menu, this run only.
  final Set<String> hiddenTableColumns = <String>{};
  void setTableColumnShown(String id, bool shown) {
    shown ? hiddenTableColumns.remove(id) : hiddenTableColumns.add(id);
    notifyListeners();
  }

  void resetTableColumns(String table) {
    tableColumns.removeWhere((k, _) => k.startsWith('$table.'));
    notifyListeners();
  }

  void _set(VoidCallback change) {
    change();
    notifyListeners();
    _save();
  }
}
