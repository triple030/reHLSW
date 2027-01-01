import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import '../../core/desktop.dart';
import '../../core/geo_service.dart';
import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../core/settings_controller.dart';
import '../../theme/theme.dart';
import '../games/dialog_frame.dart';
import '../home/about_windows.dart';
import '../servers/bottom_parts.dart' show ChoiceBox;
import '../widgets/controls.dart';
import '../widgets/kit_box.dart';
import '../widgets/list_keys.dart';
import '../widgets/menus.dart' show HoverTip;
import '../widgets/scroll_lane.dart';
import 'theme_editor_dialog.dart';

/// Measures two button labels under [textScaler] and allocates [avail] width when both fit without clipping.
/// Returns `null` when both labels cannot fit side by side so the caller can fall back to [Wrap].
(double, double)? _pairWidths(
  String a,
  String b,
  double avail,
  double defaultLeft, {
  required double pad,
  required TextStyle style,
  required TextScaler textScaler,
}) {
  double measure(String label) {
    final tp = TextPainter(
      text: TextSpan(text: tr(label), style: PixelFont.resolve(style)),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    // 2 * pad + 2 px border + 2 px rounding slack so SkinButton never ellipsizes.
    final w = tp.width.ceilToDouble() + 2 * pad + 4;
    tp.dispose();
    return w;
  }

  final needA = measure(a);
  final needB = measure(b);
  if (avail <= 0 || needA + needB > avail) {
    return null;
  }
  final wa = defaultLeft.clamp(needA, avail - needB).floorToDouble();
  return (wa, math.max(0.0, avail - wa));
}

/// Confirmation dialog for Web Lite's Reset to defaults action.
Future<void> confirmWebResetDefaults(BuildContext context, SettingsController ctl) async {
  final confirmed = await showWindowDialog<bool>(
    context,
    name: 'reset-defaults',
    width: 380,
    height: 150,
    title: 'Reset to defaults',
    belowTitleBar: true,
    body: (ctx, close) {
      final c = RehlswTheme.of(ctx);
      final m = RehlswTheme.metricsOf(ctx);
      final t = RehlswTheme.textOf(ctx);
      return Padding(
        padding: EdgeInsets.fromLTRB(m.px(16), m.px(14), m.px(16), m.px(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: PText(
                'Reset all browser settings and saved lists to defaults?',
                key: const ValueKey<String>('reset-defaults:prompt'),
                style: t.body.copyWith(color: c.text),
              ),
            ),
            SizedBox(height: m.px(12)),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                SkinButton(
                  key: const ValueKey<String>('dialog-button:Cancel'),
                  label: 'Cancel',
                  minWidth: 74,
                  onTap: () => close(false),
                ),
                SizedBox(width: m.px(6)),
                SkinButton(
                  key: const ValueKey<String>('dialog-button:Reset'),
                  label: 'Reset',
                  kind: ButtonKind.primary,
                  minWidth: 74,
                  onTap: () => close(true),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
  if (confirmed == true) {
    ctl.resetToDefaults();
  }
}

/// Interface tab of the Settings window (13 S19 to S28, S66, S71 to S75; design window-11-settings).
class SettingsInterfaceTab extends StatefulWidget {
  const SettingsInterfaceTab({super.key, required this.ctl, this.webLite = !hostHasDesktop});

  final SettingsController ctl;
  final bool webLite;

  /// Curated common desktop UI font families offered at the top alongside installed system fonts.
  static const List<String> commonFonts = <String>[
    'Segoe UI',
    'Tahoma',
    'Verdana',
    'Arial',
    'DejaVu Sans',
    'Liberation Sans',
    'Noto Sans',
    'Consolas',
  ];

  static const String defaultFontLabel = 'Default (Lucida Sans Unicode)';

  /// Builds the ordered UI font dropdown list: default, installed curated UI fonts, then all other cleaned base families A..Z.
  static List<String> buildFontChoices(Iterable<String> rawInstalled) {
    final cleaned = DesktopPlatform.cleanUiFontFamilies(rawInstalled);
    if (cleaned.isEmpty) {
      return const <String>['', ...commonFonts];
    }
    final byLower = <String, String>{for (final f in cleaned) f.toLowerCase(): f};
    final seen = <String>{};
    final out = <String>[''];
    for (final f in commonFonts) {
      final k = f.toLowerCase();
      if (byLower.containsKey(k) && seen.add(k)) {
        out.add(f);
      }
    }
    for (final f in cleaned) {
      if (seen.add(f.toLowerCase())) {
        out.add(f);
      }
    }
    return out;
  }

  @override
  State<SettingsInterfaceTab> createState() => _SettingsInterfaceTabState();
}

class _SettingsInterfaceTabState extends State<SettingsInterfaceTab> {
  static DesktopPlatform? _cachedFontPlatform;
  static List<String>? _cachedSystemFonts;

  late List<String> _fontChoices = _initialFontChoices();

  SettingsController get ctl => widget.ctl;

  List<String> _initialFontChoices() {
    if (widget.ctl.desktop == null &&
        identical(_cachedFontPlatform, DesktopPlatform.current) &&
        _cachedSystemFonts != null) {
      return _cachedSystemFonts!;
    }
    return const <String>['', ...SettingsInterfaceTab.commonFonts];
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadSystemFonts());
  }

  Future<void> _loadSystemFonts() async {
    final desk = ctl.desktop;
    final platform = desk ?? DesktopPlatform.current;
    if (desk == null && identical(_cachedFontPlatform, platform) && _cachedSystemFonts != null) {
      return;
    }
    try {
      final raw = await platform.fontFamilies();
      final out = SettingsInterfaceTab.buildFontChoices(raw);
      if (desk == null && out.length > 1) {
        _cachedFontPlatform = platform;
        _cachedSystemFonts = out;
      }
      if (!mounted || out.length <= 1) {
        return;
      }
      setState(() => _fontChoices = out);
    } on Object {
      // Keep fallback font list when OS font enumeration is unavailable.
    }
  }

  void _setFont(String font) {
    ctl.ui.setFontFamily(font);
    ctl.saveNow?.call();
    setState(() {});
  }

  void _setGeoEnabled(bool enabled) {
    ctl.settings.setBool(GeoService.enabledSettingKey, enabled);
    GeoService.instance.setEnabled(enabled);
    ctl.saveNow?.call();
    ctl.servers?.touched();
    setState(() {});
  }

  double _measureLabel(String text, TextStyle style, TextScaler scaler) {
    final tp = TextPainter(
      text: TextSpan(text: tr(text), style: PixelFont.resolve(style)),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final w = tp.width.ceilToDouble();
    tp.dispose();
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final desktop = !widget.webLite;
    final curFont = ctl.settings.get('ui.font').trim();
    final fontChoices = <String>[
      ..._fontChoices,
      if (curFont.isNotEmpty && !_fontChoices.contains(curFont)) curFont,
    ];
    final geoEnabled = ctl.settings.getBool(GeoService.enabledSettingKey, true);
    final scaler = MediaQuery.textScalerOf(context);

    Widget heading(String text) => Padding(
      padding: EdgeInsets.only(bottom: m.px(3)),
      child: SectionHeading(text),
    );

    Widget inlineRow({
      required String label,
      required double labelW,
      required Widget control,
      Widget? trailing,
    }) => Row(
      children: <Widget>[
        SizedBox(
          width: labelW,
          child: Label(label, style: t.body, color: c.textSecondary, ellipsis: true),
        ),
        SizedBox(width: m.px(6)),
        Expanded(child: control),
        if (trailing != null) ...<Widget>[
          SizedBox(width: m.px(4)),
          trailing,
        ],
      ],
    );

    // 13 S34: the two columns side by side; where they do not fit (the largest text step in a small window) the right
    // one stands under the left one, the page scrolls
    return ScrollLane(
      builder: (context, sc) => LayoutBuilder(
        builder: (context, outer) {
          final narrow = outer.maxWidth < 480;
          final textScale = scaler.scale(1.0).clamp(1.0, 2.5);
          final stacked = outer.maxWidth - m.px(40) < (m.px(262) + m.px(16) + m.px(180)) * (textScale >= 1.5 ? textScale : 1.0);
          final langRowH = narrow ? math.max(32.0, m.px(32)) : m.px(17);
          final langBoxH = narrow ? math.max(180.0, m.px(180)) : m.px(124);
          return SingleChildScrollView(
            controller: sc,
            padding: EdgeInsets.fromLTRB(m.px(narrow ? 12 : 20), m.px(8), m.px(narrow ? 12 : 20), m.px(8)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Flex(
                  direction: stacked ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: stacked ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
                  children: <Widget>[
                    // Left column: Language, Behavior, About reHLSW
                    SizedBox(
                      width: stacked ? null : m.px(262),
                      child: LayoutBuilder(
                        builder: (context, leftBox) {
                          final lw = leftBox.maxWidth;
                          final startLabelW = _measureLabel('Start window', t.body, scaler);
                          final startInline = !narrow && startLabelW + m.px(8) + m.px(136) <= lw;
                          final startChoiceW = startInline
                              ? math.max(80.0, lw - startLabelW - m.px(8))
                              : (m.px(lw) > lw ? (lw / m.layout).floorToDouble() : lw);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              heading('Language'),
                              ListWell(
                                height: langBoxH,
                                decoration: BoxDecoration(
                                  color: c.list,
                                  borderRadius: BorderRadius.circular(m.radiusControl),
                                  border: Border.all(color: c.separator),
                                ),
                                child: ScrollLane(
                                  // 13 S19b (old NameList): arrows, Page, Home, End and type-ahead, keeping the chosen row in view.
                                  builder: (context, lsc) => ListKeys(
                                    names: [for (final l in ctl.languages) l.name],
                                    selected: ctl.languages.indexWhere((l) => l.key.toLowerCase() == ctl.language.toLowerCase()),
                                    onSelect: (i) => ctl.setLanguage(ctl.languages[i].key),
                                    controller: lsc,
                                    rowHeight: langRowH,
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(vertical: m.px(2)),
                                      child: ListView.builder(
                                        controller: lsc,
                                        padding: EdgeInsets.zero,
                                        itemExtent: langRowH,
                                        itemCount: ctl.languages.length,
                                        itemBuilder: (context, i) {
                                          final item = ctl.languages[i];
                                          final sel = item.key.toLowerCase() == ctl.language.toLowerCase();
                                          return ListRowTap(
                                            key: ValueKey<String>('settings:lang:${item.key}'),
                                            onTap: () => ctl.setLanguage(item.key),
                                            builder: (context, s) =>
                                                kitRow(
                                                  context,
                                                  selected: sel,
                                                  hover: s == Pointer.hover,
                                                  height: langRowH,
                                                  padding: EdgeInsets.symmetric(horizontal: m.px(8)),
                                                  alignment: Alignment.centerLeft,
                                                  child: (c) => Label(item.name, style: t.body, color: c.text, ellipsis: true),
                                                ) ??
                                                Container(
                                                  height: langRowH,
                                                  margin: EdgeInsets.symmetric(horizontal: m.px(2)),
                                                  padding: EdgeInsets.symmetric(horizontal: m.px(6)),
                                                  alignment: Alignment.centerLeft,
                                                  decoration: BoxDecoration(
                                                    color: sel ? c.selection : (s == Pointer.hover ? c.hover : null),
                                                    borderRadius: BorderRadius.circular(m.radiusRow),
                                                  ),
                                                  child: Label(item.name, style: t.body, color: sel ? c.onSelection : c.textSecondary, ellipsis: true),
                                                ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (desktop) ...<Widget>[
                                SizedBox(height: m.px(6)),
                                LayoutBuilder(
                                  builder: (context, box) {
                                    final gap = m.px(6).roundToDouble();
                                    final avail = math.max(0.0, box.maxWidth.floorToDouble() - gap);
                                    final pair = narrow
                                        ? null
                                        : _pairWidths(
                                            'Open folder...',
                                            'New template',
                                            avail,
                                            (avail / 2).floorToDouble(),
                                            pad: m.spaceButtonPad,
                                            style: t.body,
                                            textScaler: scaler,
                                          );
                                    if (pair == null) {
                                      return Wrap(
                                        spacing: gap,
                                        runSpacing: m.px(6),
                                        children: <Widget>[
                                          SkinButton(
                                            key: const ValueKey<String>('settings:lang-folder'),
                                            label: 'Open folder...',
                                            onTap: ctl.openLanguageFolder,
                                          ),
                                          SkinButton(
                                            key: const ValueKey<String>('settings:lang-template'),
                                            label: 'New template',
                                            onTap: ctl.createLanguageTemplate,
                                          ),
                                        ],
                                      );
                                    }
                                    return Row(
                                      children: <Widget>[
                                        SizedBox(
                                          width: pair.$1,
                                          child: SkinButton(
                                            key: const ValueKey<String>('settings:lang-folder'),
                                            label: 'Open folder...',
                                            onTap: ctl.openLanguageFolder,
                                          ),
                                        ),
                                        SizedBox(width: gap),
                                        SizedBox(
                                          width: pair.$2,
                                          child: SkinButton(
                                            key: const ValueKey<String>('settings:lang-template'),
                                            label: 'New template',
                                            onTap: ctl.createLanguageTemplate,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                                SizedBox(height: m.px(10)),
                                heading('Behavior'),
                                if (startInline)
                                  Row(
                                    children: <Widget>[
                                      SizedBox(
                                        width: startLabelW,
                                        child: Label('Start window', style: t.body, color: c.textSecondary),
                                      ),
                                      SizedBox(width: m.px(8)),
                                      Expanded(
                                        child: ChoiceBox(
                                          key: const ValueKey<String>('settings:start-window'),
                                          value: ctl.startWindow,
                                          choices: SettingsController.startWindowChoices,
                                          labelOf: SettingsController.startWindowLabel,
                                          shownOf: SettingsController.startWindowLabel,
                                          width: startChoiceW / m.layout,
                                          onChanged: ctl.setStartWindow,
                                        ),
                                      ),
                                    ],
                                  )
                                else ...<Widget>[
                                  Label('Start window', style: t.secondary, color: c.textSecondary),
                                  SizedBox(height: m.px(3)),
                                  ChoiceBox(
                                    key: const ValueKey<String>('settings:start-window'),
                                    value: ctl.startWindow,
                                    choices: SettingsController.startWindowChoices,
                                    labelOf: SettingsController.startWindowLabel,
                                    shownOf: SettingsController.startWindowLabel,
                                    width: startChoiceW,
                                    onChanged: ctl.setStartWindow,
                                  ),
                                ],
                                SizedBox(height: m.px(6)),
                                ToggleSwitch(
                                  key: const ValueKey<String>('settings:close-on-launch'),
                                  value: ctl.closeOnLaunch,
                                  label: 'Close all windows when a game starts',
                                  onChanged: ctl.setCloseOnLaunch,
                                ),
                                SizedBox(height: m.px(6)),
                                ToggleSwitch(
                                  key: const ValueKey<String>('settings:links-register'),
                                  value: ctl.linksManagedExternally ? true : ctl.registerLinks,
                                  label: 'Open rehlsw:// links',
                                  onChanged: ctl.linksManagedExternally ? null : ctl.setRegisterLinks,
                                ),
                              ],
                              SizedBox(height: m.px(10)),
                              heading('About reHLSW'),
                              Label('Version ${ctl.versionText}', style: t.secondary, color: c.textMuted),
                              SizedBox(height: m.px(4)),
                              LayoutBuilder(
                                builder: (context, box) {
                                  final gap = m.px(6).roundToDouble();
                                  final checkLabel = ctl.checkingUpdates ? 'Checking...' : 'Check for updates';
                                  final avail = math.max(0.0, box.maxWidth.floorToDouble() - gap);
                                  final pair = !desktop
                                      ? (0.0, box.maxWidth.floorToDouble())
                                      : (narrow
                                          ? null
                                          : _pairWidths(
                                              checkLabel,
                                              'Credits...',
                                              avail,
                                              (avail * 3 / 5).floorToDouble(),
                                              pad: m.spaceButtonPad,
                                              style: t.body,
                                              textScaler: scaler,
                                            ));
                                  if (pair == null) {
                                    return Wrap(
                                      spacing: gap,
                                      runSpacing: m.px(6),
                                      children: <Widget>[
                                        SkinButton(
                                          key: const ValueKey<String>('settings:check-updates'),
                                          label: checkLabel,
                                          onTap: ctl.checkingUpdates ? null : () => unawaited(ctl.runUpdateCheck()),
                                        ),
                                        SkinButton(
                                          key: const ValueKey<String>('settings:credits'),
                                          label: 'Credits...',
                                          onTap: () => unawaited(showCredits(context)),
                                        ),
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: <Widget>[
                                      if (desktop) ...<Widget>[
                                        SizedBox(
                                          width: pair.$1,
                                          child: SkinButton(
                                            key: const ValueKey<String>('settings:check-updates'),
                                            label: checkLabel,
                                            onTap: ctl.checkingUpdates ? null : () => unawaited(ctl.runUpdateCheck()),
                                          ),
                                        ),
                                        SizedBox(width: gap),
                                      ],
                                      SizedBox(
                                        width: pair.$2,
                                        child: SkinButton(
                                          key: const ValueKey<String>('settings:credits'),
                                          label: 'Credits...',
                                          onTap: () => unawaited(showCredits(context)),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                              if (desktop) ...<Widget>[
                                SizedBox(height: m.px(6)),
                                ToggleSwitch(
                                  key: const ValueKey<String>('settings:update-auto'),
                                  value: ctl.packageManaged ? false : ctl.autoUpdates,
                                  label: 'Check for updates automatically',
                                  onChanged: ctl.packageManaged ? null : ctl.setAutoUpdates,
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                    SizedBox(width: m.px(16), height: m.px(16)),
                    // Right column: Appearance, Server list, Location
                    _Grow(
                      grow: !stacked,
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final w = box.maxWidth;
                          final maxInlineLabel = math.min(w * 0.36, m.px(88));
                          final rawLabelW = <double>[
                            _measureLabel('Skin', t.body, scaler),
                            _measureLabel('Theme', t.body, scaler),
                            if (c.kit == null && desktop) _measureLabel('Font', t.body, scaler),
                          ].fold<double>(m.px(42), math.max);
                          final labelW = rawLabelW.clamp(m.px(40), math.max(m.px(40), maxInlineLabel)).toDouble();
                          final inlineChoiceW = math.max(80.0, (w - labelW - m.px(6)) / m.layout);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              heading('Appearance'),
                              inlineRow(
                                label: 'Skin',
                                labelW: labelW,
                                control: ChoiceBox(
                                  key: const ValueKey<String>('settings:skin'),
                                  value: ctl.skin,
                                  choices: ctl.skinNames,
                                  width: inlineChoiceW,
                                  onChanged: ctl.selectSkin,
                                ),
                              ),
                              SizedBox(height: m.px(5)),
                              inlineRow(
                                label: 'Theme',
                                labelW: labelW,
                                control: ChoiceBox(
                                  key: const ValueKey<String>('settings:theme'),
                                  value: ctl.theme,
                                  choices: ctl.themeNames,
                                  width: inlineChoiceW,
                                  onChanged: ctl.selectTheme,
                                ),
                                trailing: ctl.coloursAtBase
                                    ? null
                                    : IntrinsicWidth(
                                        child: SkinButton(
                                          key: const ValueKey<String>('settings:colour-reset'),
                                          label: 'Reset',
                                          height: 20,
                                          onTap: ctl.resetColours,
                                        ),
                                      ),
                              ),
                              SizedBox(height: m.px(5)),
                              Builder(
                                builder: (context) {
                                  final gap = m.px(6).roundToDouble();
                                  final avail = math.max(0.0, w.floorToDouble() - gap);
                                  final pair = narrow
                                      ? null
                                      : _pairWidths(
                                          'Customize...',
                                          'Import...',
                                          avail,
                                          (avail * 1 / 2).floorToDouble(),
                                          pad: m.spaceButtonPad,
                                          style: t.body,
                                          textScaler: scaler,
                                        );
                                  if (pair == null) {
                                    return Wrap(
                                      spacing: gap,
                                      runSpacing: m.px(6),
                                      children: <Widget>[
                                        SkinButton(
                                          key: const ValueKey<String>('settings:theme-customize'),
                                          label: 'Customize...',
                                          onTap: () => unawaited(showThemeEditor(context, ctl)),
                                        ),
                                        SkinButton(
                                          key: const ValueKey<String>('settings:theme-import'),
                                          label: 'Import...',
                                          onTap: () => unawaited(ctl.importTheme()),
                                        ),
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: <Widget>[
                                      SizedBox(
                                        width: pair.$1,
                                        child: SkinButton(
                                          key: const ValueKey<String>('settings:theme-customize'),
                                          label: 'Customize...',
                                          onTap: () => unawaited(showThemeEditor(context, ctl)),
                                        ),
                                      ),
                                      SizedBox(width: gap),
                                      SizedBox(
                                        width: pair.$2,
                                        child: SkinButton(
                                          key: const ValueKey<String>('settings:theme-import'),
                                          label: 'Import...',
                                          onTap: () => unawaited(ctl.importTheme()),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                              SizedBox(height: m.px(6)),
                              Label('Size', style: t.secondary, color: c.textSecondary),
                              SizedBox(height: m.px(2)),
                              SegmentedBar<plat.SizePreset>(
                                key: const ValueKey<String>('settings:density'),
                                items: const <(plat.SizePreset, String)>[
                                  (plat.SizePreset.compact, 'Compact'),
                                  (plat.SizePreset.normal, 'Default'),
                                  (plat.SizePreset.large, 'Large'),
                                ],
                                selected: ctl.density,
                                onChanged: ctl.selectDensity,
                              ),
                              if (c.kit == null && desktop) ...<Widget>[
                                SizedBox(height: m.px(6)),
                                inlineRow(
                                  label: 'Font',
                                  labelW: labelW,
                                  control: ChoiceBox(
                                    key: const ValueKey<String>('settings:font'),
                                    value: curFont,
                                    choices: fontChoices,
                                    labelOf: (f) => f.isEmpty ? SettingsInterfaceTab.defaultFontLabel : f,
                                    shownOf: (f) => f.isEmpty ? SettingsInterfaceTab.defaultFontLabel : f,
                                    rawOf: (f) => f.isNotEmpty,
                                    maxMenuHeight: 340,
                                    width: inlineChoiceW,
                                    onChanged: _setFont,
                                  ),
                                  trailing: curFont.isEmpty
                                      ? null
                                      : IntrinsicWidth(
                                          child: SkinButton(
                                            key: const ValueKey<String>('settings:font-reset'),
                                            label: 'Reset',
                                            height: 20,
                                            onTap: () => _setFont(''),
                                          ),
                                        ),
                                ),
                              ],
                              SizedBox(height: m.px(6)),
                              ToggleSwitch(
                                key: const ValueKey<String>('settings:smooth'),
                                value: ctl.smoothWindows,
                                label: 'Window animations',
                                onChanged: ctl.setSmoothWindows,
                              ),
                              SizedBox(height: m.px(10)),
                              heading('Server list'),
                              if (desktop) ...<Widget>[
                                ToggleSwitch(
                                  key: const ValueKey<String>('settings:auto-refresh-toggle'),
                                  value: ctl.autoRefreshSeconds != '0',
                                  label: 'Auto-refresh visible servers',
                                  onChanged: ctl.setAutoRefreshEnabled,
                                ),
                                SizedBox(height: m.px(4)),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: ChoiceBox(
                                    key: const ValueKey<String>('settings:auto-refresh-seconds'),
                                    value: ctl.autoRefreshSeconds,
                                    choices: SettingsController.autoRefreshChoices,
                                    labelOf: SettingsController.autoRefreshLabel,
                                    shownOf: SettingsController.autoRefreshLabel,
                                    rawOf: (v) => v != '0',
                                    width: 84,
                                    onChanged: ctl.setAutoRefreshSeconds,
                                  ),
                                ),
                                SizedBox(height: m.px(6)),
                              ],
                              ToggleSwitch(
                                key: const ValueKey<String>('settings:reset-filters-game-switch'),
                                value: ctl.resetFiltersOnGameSwitch,
                                label: 'Reset filters when switching games',
                                onChanged: ctl.setResetFiltersOnGameSwitch,
                              ),
                              SizedBox(height: m.px(6)),
                              ToggleSwitch(
                                key: const ValueKey<String>('settings:hide-fake-players'),
                                value: ctl.hideFakePlayers,
                                label: 'Hide fake players',
                                onChanged: ctl.setHideFakePlayers,
                              ),
                              SizedBox(height: m.px(10)),
                              heading('Location'),
                              HoverTip(
                                message: () => 'Works offline with a local database.',
                                child: ToggleSwitch(
                                  key: const ValueKey<String>('settings:geoip-enabled'),
                                  value: geoEnabled,
                                  label: 'Look up country and region',
                                  onChanged: _setGeoEnabled,
                                ),
                              ),
                              SizedBox(height: m.px(6)),
                              ToggleSwitch(
                                key: const ValueKey<String>('settings:split-eu-regions'),
                                value: ctl.splitEuRegions,
                                label: 'Split Europe into sub-regions',
                                onChanged: geoEnabled && !ctl.filterByCountry ? ctl.setSplitEuRegions : null,
                              ),
                              SizedBox(height: m.px(6)),
                              ToggleSwitch(
                                key: const ValueKey<String>('settings:filter-by-country'),
                                value: ctl.filterByCountry,
                                label: 'Filter by country instead of region',
                                onChanged: geoEnabled ? ctl.setFilterByCountry : null,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// [child] Expanded in a row, as it is in a column.
class _Grow extends StatelessWidget {
  const _Grow({required this.grow, required this.child});
  final bool grow;
  final Widget child;

  @override
  Widget build(BuildContext context) => grow ? Expanded(child: child) : child;
}
