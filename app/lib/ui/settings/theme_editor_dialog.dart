import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/host_caps.dart' show hostHasDesktop;
import '../../core/settings_controller.dart';
import '../../theme/colour_model.dart';
import '../../theme/theme.dart';
import '../../theme/tracker_scheme.dart';
import '../classic/old_parts.dart' show oldLook;
import '../classic/px2003.dart' show isPx2003;
import '../games/dialog_frame.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/scroll_lane.dart';
import '../widgets/slider.dart';

part 'theme_color_picker.dart';

/// Opens the dedicated Theme Editor window/dialog with live real-time preview across all open windows.
Future<void> showThemeEditor(BuildContext context, SettingsController ctl) async {
  var committed = false;
  final initialTheme = ctl.theme;
  final initialScheme = ctl.ui.activeEditableScheme();
  final basePreset = ctl.ui.colourBase;
  final isUserTheme = TrackerSchemeRegistry.hasUserScheme(initialTheme);
  final resetTarget = _resetTargetScheme(ctl, initialTheme, basePreset.name);

  try {
    await showWindowDialog<void>(
      context,
      name: 'theme-editor',
      width: 660,
      height: 524,
      minSize: const Size(620, 496),
      title: 'Theme Editor',
      belowTitleBar: true,
      onEscape: null,
      body: (ctx, close) => _ThemeEditorBody(
        ctl: ctl,
        initialTheme: initialTheme,
        initialScheme: initialScheme,
        resetScheme: resetTarget,
        isUserTheme: isUserTheme,
        onCommit: () {
          committed = true;
          close();
        },
        onCancel: () {
          ctl.ui.setPreviewScheme(null);
          close();
        },
      ),
    );
  } finally {
    if (!committed) {
      ctl.ui.setPreviewScheme(null);
    }
  }
}

TrackerScheme _resetTargetScheme(SettingsController ctl, String currentTheme, String baseName) {
  final ui = ctl.ui;
  final byCurrent = TrackerSchemeRegistry.byName(currentTheme);
  if (byCurrent != null) {
    return ui.forSkin(byCurrent);
  }
  final byBase = TrackerSchemeRegistry.byName(baseName);
  if (byBase != null) {
    return ui.forSkin(byBase);
  }
  final baseColors = ctl.ui.colourBase.fixed ??
      (ui.px2003 ? ui.colorsFor(composited: ui.composited) : (ui.bright ? RehlswColors.bright : RehlswColors.dark));
  return TrackerScheme.fromRehlswColors(
    baseColors,
    name: baseName,
    borderStyle: ui.px2003 ? TrackerBorderStyle.bevel3d : TrackerBorderStyle.subtle,
  );
}

class _RoleSpec {
  const _RoleSpec({
    required this.id,
    required this.label,
    required this.readKeys,
    required this.writeKeys,
    this.minAlphaPct,
    this.updatesDark = false,
  });

  final String id;
  final String label;
  final List<String> readKeys;
  final List<String> writeKeys;

  /// Null means opaque-only (`100%`). Non-null enables the opacity slider from `minAlphaPct..100%`.
  final int? minAlphaPct;
  final bool updatesDark;

  bool get supportsAlpha => minAlphaPct != null;
}

const List<String> _surfaceAlphaKeys = <String>[
  'WindowBG',
  'ControlBG',
  'ControlDarkBG',
  'SidebarBG',
  'ContentBG',
  'ListBG',
];

const List<String> _masterHueKeys = <String>[
  'WindowBG',
  'ControlBG',
  'ControlDarkBG',
  'SidebarBG',
  'ContentBG',
  'ListBG',
  'BorderBright',
  'BorderDark',
  'BorderSelection',
  'SelectionBG',
  'BrightControlText',
  'AccentColor',
  'LinkColor',
  'ButtonArmedBgColor',
];

const Set<String> _masterAccentHueKeys = <String>{
  'BorderSelection',
  'SelectionBG',
  'BrightControlText',
  'AccentColor',
  'LinkColor',
  'ButtonArmedBgColor',
};

const List<String> _masterBrightKeys = <String>[
  'WindowBG',
  'ControlBG',
  'ControlDarkBG',
  'SidebarBG',
  'ContentBG',
  'ListBG',
  'SelectionBG',
  'BorderBright',
  'BorderDark',
];

const int _minMasterOpacityPct = 25;
const int _maxMasterBrightPct = 30;

const List<_RoleSpec> _themeRoles = <_RoleSpec>[
  _RoleSpec(
    id: 'ControlBG',
    label: 'Window background',
    readKeys: <String>['ControlBG', 'WindowBG', 'ContentBG', 'SidebarBG'],
    writeKeys: <String>['ControlBG', 'WindowBG', 'ContentBG', 'SidebarBG'],
    minAlphaPct: 15,
    updatesDark: true,
  ),
  _RoleSpec(
    id: 'ListBG',
    label: 'List background',
    readKeys: <String>['ListBG', 'ControlDarkBG'],
    writeKeys: <String>['ListBG', 'ControlDarkBG'],
    minAlphaPct: 15,
    updatesDark: true,
  ),
  _RoleSpec(
    id: 'BorderBright',
    label: 'Border bright',
    readKeys: <String>['BorderBright', 'Border.Bright'],
    writeKeys: <String>['BorderBright'],
  ),
  _RoleSpec(
    id: 'BorderDark',
    label: 'Border dark',
    readKeys: <String>['BorderDark', 'Border.Dark'],
    writeKeys: <String>['BorderDark'],
  ),
  _RoleSpec(
    id: 'SelectionBG',
    label: 'Selection background',
    readKeys: <String>['SelectionBG', 'ListPanel.SelectedBgColor'],
    writeKeys: <String>['SelectionBG'],
    minAlphaPct: 25,
  ),
  _RoleSpec(
    id: 'SelectedText',
    label: 'Selection text',
    readKeys: <String>['SelectedText', 'ListPanel.SelectedTextColor'],
    writeKeys: <String>['SelectedText'],
  ),
  _RoleSpec(
    id: 'BaseText',
    label: 'Primary text',
    readKeys: <String>['BaseText', 'Label.TextColor', 'ListPanel.TextColor'],
    writeKeys: <String>['BaseText', 'BrightBaseText'],
  ),
  _RoleSpec(
    id: 'DimBaseText',
    label: 'Secondary text',
    readKeys: <String>['DimBaseText', 'DimListText', 'Label.TextDullColor'],
    writeKeys: <String>['DimBaseText', 'DimListText'],
  ),
  _RoleSpec(
    id: 'BrightControlText',
    label: 'Accent / Links',
    readKeys: <String>['LinkColor', 'BrightControlText', 'BorderSelection', 'AccentColor'],
    writeKeys: <String>['LinkColor', 'BrightControlText', 'BorderSelection'],
  ),
  _RoleSpec(
    id: 'ButtonArmedBgColor',
    label: 'Primary button',
    readKeys: <String>['AccentColor', 'ButtonArmedBgColor', 'Button.ArmedBgColor'],
    writeKeys: <String>['ButtonArmedBgColor', 'AccentColor'],
  ),
];

class _ThemeEditorBody extends StatefulWidget {
  const _ThemeEditorBody({
    required this.ctl,
    required this.initialTheme,
    required this.initialScheme,
    required this.resetScheme,
    required this.isUserTheme,
    required this.onCommit,
    required this.onCancel,
  });

  final SettingsController ctl;
  final String initialTheme;
  final TrackerScheme initialScheme;
  final TrackerScheme resetScheme;
  final bool isUserTheme;
  final VoidCallback onCommit;
  final VoidCallback onCancel;

  @override
  State<_ThemeEditorBody> createState() => _ThemeEditorBodyState();
}

class _ThemeEditorBodyState extends State<_ThemeEditorBody> {
  late TrackerScheme _draft = widget.initialScheme;
  late TrackerScheme _anchor = widget.initialScheme;
  int _selectedIdx = 0;

  double _hue = 210.0;
  double _sat = 0.0;
  double _val = 0.2;
  double _alpha = 1.0;
  int _masterHueDeg = 0;
  int _masterBrightPct = 0;
  int _masterOpacityPct = 100;
  Map<String, double> _surfaceAlphaAnchor = <String, double>{};
  double _anchorMasterAlpha = 1.0;
  bool _syncingHex = false;
  bool _wasReset = false;
  String _statusNote = '';
  bool _statusError = false;
  bool _svDragging = false;

  late final TextEditingController _hexCtl = TextEditingController();
  late final TextEditingController _nameCtl = TextEditingController(
    text: _defaultName(widget.initialTheme, widget.isUserTheme),
  );

  static String _defaultName(String theme, bool isUser) {
    if (isUser && theme.trim().isNotEmpty) {
      return theme.trim();
    }
    if (theme == 'Custom' || theme.trim().isEmpty) {
      return 'My Theme';
    }
    return '$theme Custom';
  }

  _RoleSpec get _role => _themeRoles[_selectedIdx];

  @override
  void initState() {
    super.initState();
    _reanchor(_draft);
    _loadRoleIntoPicker(_selectedIdx);
  }

  @override
  void dispose() {
    _hexCtl.dispose();
    _nameCtl.dispose();
    super.dispose();
  }

  Color _roleColor(_RoleSpec spec, [TrackerScheme? source]) {
    final s = source ?? _draft;
    final fallback = s.isDark ? const Color(0xFF282828) : const Color(0xFFE8E8E8);
    final raw = s.resolveFirst(spec.readKeys, fallback: fallback);
    return spec.supportsAlpha ? raw : raw.withValues(alpha: 1.0);
  }

  void _loadRoleIntoPicker(int idx) {
    final spec = _themeRoles[idx];
    final col = _roleColor(spec);
    final hsv = HSVColor.fromColor(col.withValues(alpha: 1.0));
    _selectedIdx = idx;
    if (hsv.saturation > 0.001) {
      _hue = hsv.hue;
    }
    _sat = hsv.saturation;
    _val = hsv.value;
    _alpha = spec.supportsAlpha ? col.a.clamp(spec.minAlphaPct! / 100.0, 1.0) : 1.0;
    _setHexField(col);
  }

  void _setHexField(Color c) {
    _syncingHex = true;
    final text = TrackerScheme.formatHexRgb(c);
    _hexCtl.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    _syncingHex = false;
  }

  Color _pickerColor() => HSVColor.fromAHSV(_role.supportsAlpha ? _alpha : 1.0, _hue % 360.0, _sat.clamp(0.0, 1.0), _val.clamp(0.0, 1.0)).toColor();

  void _applyRoleColor(Color next, {bool updateHex = true}) {
    final spec = _role;
    final clamped = spec.supportsAlpha
        ? next.withValues(alpha: next.a.clamp(spec.minAlphaPct! / 100.0, 1.0))
        : next.withValues(alpha: 1.0);
    final map = Map<String, Color>.of(_draft.colors);
    for (final k in spec.writeKeys) {
      map[k] = clamped;
    }

    var isDark = _draft.isDark;
    var clearBacking = false;
    if (spec.updatesDark) {
      final ctrl = (map['ControlBG'] ?? _roleColor(_themeRoles[0])).withValues(alpha: 1.0);
      final list = (map['ListBG'] ?? _roleColor(_themeRoles[1])).withValues(alpha: 1.0);
      final avgLum = (ctrl.computeLuminance() + list.computeLuminance()) * 0.5;
      final nextDark = avgLum < 0.35;
      if (nextDark != isDark) {
        isDark = nextDark;
        clearBacking = true;
      }
    }

    final nextDraft = _draft.copyWith(isDark: isDark, colors: map, clearBackingColor: clearBacking);
    setState(() {
      _draft = nextDraft;
      _reanchor(nextDraft);
      _wasReset = false;
      _statusNote = '';
      _statusError = false;
      if (updateHex) {
        _setHexField(clamped);
      }
    });
    widget.ctl.ui.setPreviewScheme(_draft);
  }

  Color _surfaceColor(String key, [TrackerScheme? source]) {
    final s = source ?? _draft;
    final fallback = (key == 'ListBG' || key == 'ControlDarkBG')
        ? _roleColor(_themeRoles[1], s)
        : _roleColor(_themeRoles[0], s);
    return s.lookupColor(key) ?? fallback;
  }

  Color _schemeKeyColor(String key, TrackerScheme source) {
    final hit = source.lookupColor(key);
    if (hit != null) {
      return hit;
    }
    for (final spec in _themeRoles) {
      if (spec.writeKeys.contains(key) || spec.readKeys.contains(key)) {
        return _roleColor(spec, source);
      }
    }
    return _surfaceColor(key, source);
  }

  double _masterAlphaOf(TrackerScheme scheme) {
    final ctrl = _roleColor(_themeRoles[0], scheme).a;
    final list = _roleColor(_themeRoles[1], scheme).a;
    return ((ctrl + list) * 0.5).clamp(0.0, 1.0);
  }

  void _reanchor(TrackerScheme scheme) {
    _anchor = scheme;
    _masterHueDeg = 0;
    _masterBrightPct = 0;
    _surfaceAlphaAnchor = <String, double>{
      for (final k in _surfaceAlphaKeys) k: _surfaceColor(k, scheme).a.clamp(0.15, 1.0),
    };
    _anchorMasterAlpha = _masterAlphaOf(scheme).clamp(0.15, 1.0);
    _masterOpacityPct = (_anchorMasterAlpha * 100).round().clamp(_minMasterOpacityPct, 100);
  }

  TrackerScheme _computeMasterDraft() {
    final map = Map<String, Color>.of(_anchor.colors);
    for (final k in _masterHueKeys) {
      map.putIfAbsent(k, () => _schemeKeyColor(k, _anchor));
    }

    // 1. Master Hue shift across surfaces, borders, selections, and accents.
    if (_masterHueDeg != 0) {
      final delta = _masterHueDeg.toDouble();
      final strength = (delta.abs() / 30.0).clamp(0.0, 1.0);
      final targetH = (210.0 + delta) % 360.0;
      for (final k in _masterHueKeys) {
        final base = map[k]!;
        final aByte = (base.toARGB32() >>> 24) & 0xFF;
        final lch = ColourModel.oklch(base.withValues(alpha: 1.0));
        if (lch.l < 0.03 || lch.l > 0.985) {
          continue;
        }
        final Color shifted;
        if (lch.c >= 0.015) {
          shifted = ColourModel.fromLch(lch.l, lch.c, (lch.h + delta) % 360.0);
        } else {
          final midWeight = (1.0 - ((lch.l - 0.5).abs() * 1.4)).clamp(0.35, 1.0);
          final targetC = _masterAccentHueKeys.contains(k)
              ? math.max(lch.c, 0.075 * strength * midWeight)
              : math.max(lch.c, 0.024 * strength * midWeight);
          shifted = ColourModel.fromLch(lch.l, targetC, targetH);
        }
        map[k] = Color((shifted.toARGB32() & 0x00FFFFFF) | (aByte << 24));
      }
    }

    // 2. Master Brightness shift across surfaces and borders, preserving bevel ordering.
    if (_masterBrightPct != 0) {
      final anchorHiL = ColourModel.oklch(_schemeKeyColor('BorderBright', _anchor).withValues(alpha: 1.0)).l;
      final anchorLoL = ColourModel.oklch(_schemeKeyColor('BorderDark', _anchor).withValues(alpha: 1.0)).l;
      final keepOrder = anchorHiL > anchorLoL + 0.01;
      final deltaL = _masterBrightPct / 100.0;
      for (final k in _masterBrightKeys) {
        final base = map[k]!;
        final aByte = (base.toARGB32() >>> 24) & 0xFF;
        final lch = ColourModel.oklch(base.withValues(alpha: 1.0));
        final minL = k == 'BorderBright' ? 0.14 : 0.04;
        final maxL = k == 'BorderDark' ? 0.88 : 0.98;
        final nextL = (lch.l + deltaL).clamp(minL, maxL).toDouble();
        final shifted = ColourModel.fromLch(nextL, lch.c, lch.h);
        map[k] = Color((shifted.toARGB32() & 0x00FFFFFF) | (aByte << 24));
      }
      if (keepOrder) {
        final hi = map['BorderBright']!;
        final lo = map['BorderDark']!;
        final hiLch = ColourModel.oklch(hi);
        final loLch = ColourModel.oklch(lo);
        if (hiLch.l < loLch.l + 0.08) {
          final lifted = ColourModel.fromLch((loLch.l + 0.08).clamp(0.0, 1.0), hiLch.c, hiLch.h);
          map['BorderBright'] = lifted.withValues(alpha: 1.0);
        }
      }
    }

    // 3. Master Opacity scaling across background surfaces only (text, borders, selections stay opaque).
    final anchorPct = (_anchorMasterAlpha * 100).round().clamp(_minMasterOpacityPct, 100);
    final target = _masterOpacityPct / 100.0;
    for (final k in _surfaceAlphaKeys) {
      final base = map[k] ?? _surfaceColor(k, _anchor);
      final anchorA = _surfaceAlphaAnchor[k] ?? base.a.clamp(0.15, 1.0);
      final double nextA;
      if (_masterOpacityPct == anchorPct) {
        nextA = anchorA;
      } else if (_masterOpacityPct >= 100) {
        nextA = 1.0;
      } else if (target <= _anchorMasterAlpha || _anchorMasterAlpha >= 0.999) {
        nextA = (anchorA * (target / _anchorMasterAlpha)).clamp(0.15, 1.0);
      } else {
        final t = ((target - _anchorMasterAlpha) / (1.0 - _anchorMasterAlpha)).clamp(0.0, 1.0);
        nextA = (anchorA + (1.0 - anchorA) * t).clamp(0.15, 1.0);
      }
      final aByte = (nextA * 255).round().clamp(38, 255);
      map[k] = Color((base.toARGB32() & 0x00FFFFFF) | (aByte << 24));
    }

    final ctrl = (map['ControlBG'] ?? _roleColor(_themeRoles[0], _anchor)).withValues(alpha: 1.0);
    final list = (map['ListBG'] ?? _roleColor(_themeRoles[1], _anchor)).withValues(alpha: 1.0);
    final nextDark = (ctrl.computeLuminance() + list.computeLuminance()) * 0.5 < 0.35;
    final flippedDark = nextDark != _anchor.isDark;
    if (flippedDark) {
      map['BaseText'] = nextDark ? const Color(0xFFF0F2F5) : const Color(0xFF1E1F22);
      map['BrightBaseText'] = nextDark ? const Color(0xFFFFFFFF) : const Color(0xFF101114);
      map['DimBaseText'] = nextDark ? const Color(0xFFB8BEC6) : const Color(0xFF4E5258);
      map['DimListText'] = nextDark ? const Color(0xFF9EA4AE) : const Color(0xFF595D63);
    }

    return _anchor.copyWith(
      isDark: nextDark,
      colors: map,
      clearBackingColor: flippedDark,
    );
  }

  void _applyMasterDraft() {
    final nextDraft = _computeMasterDraft();
    setState(() {
      _draft = nextDraft;
      _loadRoleIntoPicker(_selectedIdx);
      _wasReset = false;
      _statusNote = '';
      _statusError = false;
    });
    widget.ctl.ui.setPreviewScheme(_draft);
  }

  void _onMasterHueChanged(double unit) {
    final deg = ((unit * 360.0) - 180.0).round().clamp(-180, 180);
    if (deg == _masterHueDeg) {
      return;
    }
    _masterHueDeg = deg;
    _applyMasterDraft();
  }

  void _onMasterBrightnessChanged(double unit) {
    final pct = ((unit * (_maxMasterBrightPct * 2)) - _maxMasterBrightPct)
        .round()
        .clamp(-_maxMasterBrightPct, _maxMasterBrightPct);
    if (pct == _masterBrightPct) {
      return;
    }
    _masterBrightPct = pct;
    _applyMasterDraft();
  }

  void _onMasterOpacityChanged(double unit) {
    final pct = (_minMasterOpacityPct + unit * (100 - _minMasterOpacityPct)).round().clamp(_minMasterOpacityPct, 100);
    if (pct == _masterOpacityPct) {
      return;
    }
    _masterOpacityPct = pct;
    _applyMasterDraft();
  }

  void _onSvChanged(double s, double v) {
    _sat = s.clamp(0.0, 1.0);
    _val = v.clamp(0.0, 1.0);
    _applyRoleColor(_pickerColor());
  }

  void _onHueChanged(double unit) {
    _hue = (unit * 360.0).clamp(0.0, 359.9);
    _applyRoleColor(_pickerColor());
  }

  void _onAlphaChanged(double unit) {
    final minPct = _role.minAlphaPct;
    if (minPct == null) {
      return;
    }
    final pct = (minPct + unit * (100 - minPct)).round().clamp(minPct, 100);
    _alpha = pct / 100.0;
    _applyRoleColor(_pickerColor(), updateHex: false);
  }

  void _onHexTyped(String raw) {
    if (_syncingHex) {
      return;
    }
    final trimmed = raw.trim();
    final digits = trimmed.startsWith('#') ? trimmed.substring(1) : trimmed;
    if (digits.length != 6 && digits.length != 8) {
      return;
    }
    final parsed = TrackerScheme.parseHexRgba(trimmed);
    if (parsed == null) {
      return;
    }
    final hsv = HSVColor.fromColor(parsed.withValues(alpha: 1.0));
    if (hsv.saturation > 0.001) {
      _hue = hsv.hue;
    }
    _sat = hsv.saturation;
    _val = hsv.value;
    if (_role.supportsAlpha && digits.length == 8) {
      _alpha = parsed.a.clamp(_role.minAlphaPct! / 100.0, 1.0);
    }
    _applyRoleColor(parsed.withValues(alpha: _role.supportsAlpha ? _alpha : 1.0), updateHex: false);
  }

  void _onBorderStyleChanged(TrackerBorderStyle style) {
    if (_draft.borderStyle == style) {
      return;
    }
    setState(() {
      _draft = _draft.copyWith(borderStyle: style);
      _anchor = _anchor.copyWith(borderStyle: style);
      _wasReset = false;
      _statusNote = '';
      _statusError = false;
    });
    widget.ctl.ui.setPreviewScheme(_draft);
  }

  void _onReset() {
    setState(() {
      _draft = widget.resetScheme;
      _wasReset = true;
      _reanchor(_draft);
      _loadRoleIntoPicker(_selectedIdx);
      _statusNote = '';
      _statusError = false;
    });
    widget.ctl.ui.setPreviewScheme(_draft);
  }

  void _onApply() {
    if (_wasReset) {
      widget.ctl.resetColours();
    } else {
      widget.ctl.ui.applyCustomScheme(_draft);
    }
    widget.ctl.saveNow?.call();
    widget.onCommit();
  }

  void _onSaveYaml() {
    final rawName = _nameCtl.text.trim();
    final name = rawName.isEmpty ? 'My Theme' : rawName;
    final named = _draft.copyWith(name: name);
    final saved = widget.ctl.saveCustomThemeYaml(named);
    if (saved == null) {
      setState(() {
        _statusNote = 'Could not save theme.';
        _statusError = true;
      });
      return;
    }
    widget.onCommit();
  }

  void _onDelete() {
    if (!widget.isUserTheme) {
      return;
    }
    final ok = widget.ctl.deleteUserTheme(widget.initialTheme);
    if (!ok) {
      setState(() {
        _statusNote = 'Could not delete theme.';
        _statusError = true;
      });
      return;
    }
    widget.onCommit();
  }

  void _onOpenFolder() {
    widget.ctl.openThemesFolder();
    setState(() {
      _statusNote = widget.ctl.note;
      _statusError = widget.ctl.noteError;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final old = oldLook(context);
    final btnH = old != null ? m.px(24) : null;
    final footH = m.px(41);

    final activeColor = _roleColor(_role);
    final activeAlphaPct = (activeColor.a * 100).round().clamp(0, 100);
    final minAlpha = _role.minAlphaPct;
    final alphaUnit = minAlpha == null ? 1.0 : ((activeAlphaPct - minAlpha) / (100 - minAlpha)).clamp(0.0, 1.0);
    final alphaStops = <Color>[
      activeColor.withValues(alpha: (minAlpha ?? 100) / 100.0),
      activeColor.withValues(alpha: 1.0),
    ];

    final masterHueUnit = ((_masterHueDeg + 180) / 360.0).clamp(0.0, 1.0);
    final masterBrightUnit = ((_masterBrightPct + _maxMasterBrightPct) / (_maxMasterBrightPct * 2)).clamp(0.0, 1.0);
    final masterOpacityUnit = ((_masterOpacityPct - _minMasterOpacityPct) / (100 - _minMasterOpacityPct)).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(m.px(14), m.px(10), m.px(14), m.px(10)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Left column: Role list + Border style + Save as .yml controls
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(
                        child: ListWell(
                          decoration: BoxDecoration(
                            color: c.list,
                            borderRadius: BorderRadius.circular(m.radiusControl),
                            border: Border.all(color: c.separator),
                          ),
                          child: ScrollLane(
                            builder: (context, sc) => ListView.builder(
                              controller: sc,
                              padding: EdgeInsets.symmetric(vertical: m.px(2)),
                              itemCount: _themeRoles.length,
                              itemBuilder: (context, i) {
                                final spec = _themeRoles[i];
                                final col = _roleColor(spec);
                                final sel = i == _selectedIdx;
                                final pct = (col.a * 100).round();
                                final code = spec.supportsAlpha && pct < 100
                                    ? '${TrackerScheme.formatHexRgb(col)} $pct%'
                                    : TrackerScheme.formatHexRgb(col);
                                Widget rowBody(Color fg, Color codeFg) => Row(
                                  children: <Widget>[
                                    _ColorSwatch(color: col, width: m.px(18), height: m.px(13), border: c.controlBorder),
                                    SizedBox(width: m.px(8)),
                                    Expanded(child: Label(spec.label, style: t.body, color: fg, ellipsis: true)),
                                    SizedBox(width: m.px(6)),
                                    Label(code, style: t.secondary, color: codeFg, raw: true),
                                  ],
                                );
                                return Interactive(
                                  key: ValueKey<String>('theme-ed:role:${spec.id}'),
                                  onTap: () => setState(() => _loadRoleIntoPicker(i)),
                                  builder: (context, s) =>
                                      kitRow(
                                        context,
                                        selected: sel,
                                        hover: s == Pointer.hover,
                                        height: m.px(22),
                                        padding: EdgeInsets.symmetric(horizontal: m.px(6)),
                                        alignment: Alignment.centerLeft,
                                        child: (rc) => rowBody(rc.text, sel ? rc.text : c.textMuted),
                                      ) ??
                                      Container(
                                        height: m.px(22),
                                        margin: EdgeInsets.symmetric(horizontal: m.px(2)),
                                        padding: EdgeInsets.symmetric(horizontal: m.px(6)),
                                        alignment: Alignment.centerLeft,
                                        decoration: BoxDecoration(
                                          color: sel ? c.selection : (s == Pointer.hover ? c.hover : null),
                                          borderRadius: BorderRadius.circular(m.radiusRow),
                                        ),
                                        child: rowBody(sel ? c.onSelection : c.text, sel ? c.onSelection : c.textMuted),
                                      ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: m.px(8)),
                      Padding(
                        padding: EdgeInsets.only(bottom: m.px(3)),
                        child: Label(
                          'Border style',
                          style: t.bodyBold,
                          color: old != null ? (c.role('accent/gold') ?? c.accent) : c.textSecondary,
                        ),
                      ),
                      SegmentedBar<TrackerBorderStyle>(
                        key: const ValueKey<String>('theme-ed:border-style'),
                        items: const <(TrackerBorderStyle, String)>[
                          (TrackerBorderStyle.bevel3d, '3D Bevel'),
                          (TrackerBorderStyle.wireframe1px, '1px Wireframe'),
                          (TrackerBorderStyle.subtle, 'Subtle'),
                        ],
                        selected: _draft.borderStyle,
                        onChanged: _onBorderStyleChanged,
                      ),
                      SizedBox(height: m.px(8)),
                      Padding(
                        padding: EdgeInsets.only(bottom: m.px(3)),
                        child: Label(
                          'Theme name',
                          style: t.bodyBold,
                          color: old != null ? (c.role('accent/gold') ?? c.accent) : c.textSecondary,
                        ),
                      ),
                      SkinField(
                        key: const ValueKey<String>('theme-ed:name'),
                        controller: _nameCtl,
                        maxLength: 48,
                        heightPx: old != null ? m.px(22) : null,
                      ),
                      SizedBox(height: m.px(6)),
                      Row(
                        children: <Widget>[
                          Expanded(
                            flex: 3,
                            child: SkinButton(
                              key: const ValueKey<String>('theme-ed:save-yml'),
                              label: 'Save as .yml',
                              heightPx: btnH,
                              onTap: _onSaveYaml,
                            ),
                          ),
                          if (hostHasDesktop) ...<Widget>[
                            SizedBox(width: m.px(6)),
                            Expanded(
                              flex: 4,
                              child: SkinButton(
                                key: const ValueKey<String>('theme-ed:open-folder'),
                                label: 'Open themes folder',
                                heightPx: btnH,
                                onTap: _onOpenFolder,
                              ),
                            ),
                          ],
                          if (widget.isUserTheme) ...<Widget>[
                            SizedBox(width: m.px(6)),
                            SkinButton(
                              key: const ValueKey<String>('theme-ed:delete'),
                              label: 'Delete',
                              minWidth: 58,
                              heightPx: btnH,
                              onTap: _onDelete,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                SizedBox(width: m.px(14)),
                // Right column: Interactive Color Picker Panel + compact Master adjustments
                SizedBox(
                  width: m.px(250),
                  child: LayoutBuilder(
                    builder: (context, rightBox) => ScrollLane(
                      builder: (context, rsc) => SingleChildScrollView(
                        controller: rsc,
                        physics: _svDragging ? const NeverScrollableScrollPhysics() : null,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: rightBox.maxHeight),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      _ColorSwatch(color: activeColor, width: m.px(26), height: m.px(18), border: c.controlBorder),
                                      SizedBox(width: m.px(8)),
                                      Expanded(
                                        child: Label(
                                          _role.label,
                                          key: const ValueKey<String>('theme-ed:active-role'),
                                          style: t.bodyBold,
                                          color: c.text,
                                          ellipsis: true,
                                        ),
                                      ),
                                    ],
                                  ),
                                  SizedBox(height: m.px(8)),
                                  _SvPad(
                                    key: const ValueKey<String>('theme-ed:sv-pad'),
                                    hue: _hue,
                                    saturation: _sat,
                                    value: _val,
                                    height: m.px(136),
                                    borderColor: c.controlBorder,
                                    onChanged: _onSvChanged,
                                    onDragActive: (active) {
                                      if (_svDragging != active && mounted) {
                                        setState(() => _svDragging = active);
                                      }
                                    },
                                  ),
                                  SizedBox(height: m.px(8)),
                                  _PickerSliderRow(
                                    id: 'hue',
                                    label: 'Hue',
                                    value: (_hue / 360.0).clamp(0.0, 1.0),
                                    shown: '${_hue.round()}\u00B0',
                                    stops: _hsvHueStops,
                                    step: 1 / 360.0,
                                    onChanged: _onHueChanged,
                                  ),
                                  SizedBox(height: m.px(6)),
                                  _PickerSliderRow(
                                    id: 'alpha',
                                    label: 'Opacity',
                                    value: alphaUnit,
                                    shown: '$activeAlphaPct%',
                                    stops: alphaStops,
                                    step: minAlpha == null ? 0.01 : 1 / (100 - minAlpha),
                                    onChanged: _role.supportsAlpha ? _onAlphaChanged : null,
                                  ),
                                  SizedBox(height: m.px(8)),
                                  Row(
                                    children: <Widget>[
                                      SizedBox(
                                        width: m.px(66),
                                        child: Label('Hex', style: t.body, color: c.text),
                                      ),
                                      Expanded(
                                        child: SkinField(
                                          key: const ValueKey<String>('theme-ed:hex'),
                                          controller: _hexCtl,
                                          maxLength: 9,
                                          heightPx: old != null ? m.px(22) : null,
                                          onChanged: _onHexTyped,
                                        ),
                                      ),
                                    ],
                                  ),
                                  SizedBox(height: m.px(10)),
                                  _LiveSwatchPreview(draft: _draft),
                                  SizedBox(height: m.px(8)),
                                ],
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Container(height: 1, color: c.separator),
                                  SizedBox(height: m.px(8)),
                                  _MasterAdjustGroup(
                                    hueUnit: masterHueUnit,
                                    hueDeg: _masterHueDeg,
                                    onHueChanged: _onMasterHueChanged,
                                    brightnessUnit: masterBrightUnit,
                                    brightnessPct: _masterBrightPct,
                                    brightnessStep: 1 / (_maxMasterBrightPct * 2),
                                    onBrightnessChanged: _onMasterBrightnessChanged,
                                    opacityUnit: masterOpacityUnit,
                                    opacityPct: _masterOpacityPct,
                                    opacityStep: 1 / (100 - _minMasterOpacityPct),
                                    onOpacityChanged: _onMasterOpacityChanged,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Container(height: 1, color: c.separator),
        ButtonBarHeight(
          height: centreIn(footH, m.heightButton).height,
          child: Container(
            height: footH,
            color: c.frame,
            padding: EdgeInsets.symmetric(horizontal: m.px(12)),
            child: Row(
              children: <Widget>[
                SkinButton(
                  key: const ValueKey<String>('theme-ed:reset'),
                  label: 'Reset',
                  minWidth: 68,
                  heightPx: btnH,
                  onTap: _onReset,
                ),
                SizedBox(width: m.px(8)),
                Expanded(
                  child: _statusNote.isEmpty
                      ? const SizedBox()
                      : Label(
                          _statusNote,
                          key: const ValueKey<String>('theme-ed:note'),
                          style: t.secondary,
                          color: _statusError ? c.danger : c.textSecondary,
                          ellipsis: true,
                        ),
                ),
                SizedBox(width: m.px(8)),
                SkinButton(
                  key: const ValueKey<String>('theme-ed:apply'),
                  label: 'Apply',
                  kind: ButtonKind.primary,
                  minWidth: 74,
                  heightPx: btnH,
                  onTap: _onApply,
                ),
                SizedBox(width: m.px(6)),
                SkinButton(
                  key: const ValueKey<String>('theme-ed:cancel'),
                  label: 'Cancel',
                  minWidth: 74,
                  heightPx: btnH,
                  onTap: widget.onCancel,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
