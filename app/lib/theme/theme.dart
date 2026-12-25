import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import 'package:rehlsw_platform/pure.dart' as plat;

import 'tokens.g.dart';
import 'tracker_scheme.dart' show TrackerBorderStyle;

export 'pixel_font.dart';
export 'tokens.g.dart';

/// Colours, sizes and text styles of the current mode, density and text step.
class RehlswTheme extends InheritedWidget {
  RehlswTheme({
    super.key,
    required this.colors,
    this.metrics = RehlswMetrics.design,
    this.listExtra = 0,
    this.smoothWindows = false,
    RehlswTextStyles? text,
    required super.child,
  }) : text = text ?? RehlswTextStyles(metrics, listExtra: listExtra, fontFamily: colors.kit?.textFamily);

  final RehlswColors colors;
  final RehlswMetrics metrics;
  final RehlswTextStyles text;

  /// Pixels the list text has over the body text (size preset, 13 S75: Default 11.5 = 11 + 0.5, Large 12.5 = 11 + 1.5).
  final double listExtra;

  /// Smooth Window Rendering (`ui.smooth`): GNOME 50 style pop-in animation for new windows and dialogs.
  final bool smoothWindows;

  static double listExtraOf(BuildContext context) => _of(context).listExtra;
  static bool smoothOf(BuildContext context) => maybeOf(context)?.smoothWindows ?? false;

  /// Default list column widths grow with the list text: (11 + extra) / 11; user set widths stay.
  static double listScaleOf(BuildContext context) => (11 + _of(context).listExtra) / 11;

  static RehlswTheme _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RehlswTheme>()!;
  static RehlswTheme? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RehlswTheme>();
  static RehlswColors of(BuildContext context) => _of(context).colors;
  static RehlswMetrics metricsOf(BuildContext context) => _of(context).metrics;
  static RehlswTextStyles textOf(BuildContext context) => _of(context).text;

  @override
  bool updateShouldNotify(RehlswTheme oldWidget) =>
      colors != oldWidget.colors ||
      !identical(metrics, oldWidget.metrics) ||
      listExtra != oldWidget.listExtra ||
      smoothWindows != oldWidget.smoothWindows ||
      text.body.fontFamily != oldWidget.text.body.fontFamily ||
      text.list.fontFamily != oldWidget.text.list.fontFamily;
}

/// Sizes of a size preset and the text zoom (13 S75, S76): the preset sets the list metrics (row, header,
/// cell padding, band info rows, band table header; the list text through [RehlswTheme.listExtra]); the rest of the window
/// keeps its sizes (design size-large). The zoom factor scales every metric, whole pixels; icons stay. Compact at zoom 1
/// is the design 1:1.
RehlswMetrics metricsFor({required plat.SizePreset preset, required int textPx}) {
  if (identical(preset, plat.SizePreset.compact) && textPx == 0) {
    return RehlswMetrics.design;
  }
  final z = preset.zoom(textPx);
  double s(num px) => preset.scaled(px, textPx).toDouble();
  final base = RehlswMetrics.design.derive(rows: z, space: z, text: textPx.toDouble(), step: 0);
  return base.copyWith(
    rowList: s(preset.row),
    rowDetails: s(preset.row),
    rowHeader: s(preset.bandHeader > preset.header ? preset.bandHeader : preset.header),
    rowInfo: s(preset.infoRow),
    // every list follows the preset: the sidebar lists too
    rowSidebar: s(preset.row + 1),
    spaceCellPad: s(preset.pad),
    heightListMin: s(preset.header) + 5 * s(preset.row),
  );
}

/// Text styles (Lucida Sans Unicode, or Tahoma for classic skins; design sizes 10, 11, 12, 9 plus text pixels).
class RehlswTextStyles {
  RehlswTextStyles(RehlswMetrics m, {double listExtra = 0, String? fontFamily})
    : list = _s(11 + m.textSize + listExtra, m.rowList, fam: fontFamily),
      listBold = _s(11 + m.textSize + listExtra, m.rowList, bold: true, fam: fontFamily),
      listSecondary = _s(10 + m.textSize + listExtra, m.rowList, fam: fontFamily),
      secondary = _s(10 + m.textSize, 15 + m.textSize, fam: fontFamily),
      // body lines keep the design row at the zoom; the list rows of a preset go to [list]
      body = _s(11 + m.textSize, (17 * m.layout).roundToDouble(), fam: fontFamily),
      bodyBold = _s(11 + m.textSize, (17 * m.layout).roundToDouble(), bold: true, fam: fontFamily),
      title = _s(12 + m.textSize, 18 + m.textSize, fam: fontFamily),
      count = _s(9 + m.textSize, m.heightBadge, bold: true, fam: fontFamily),
      name = _s(13 + m.textSize, 18 + m.textSize, bold: true, fam: fontFamily),
      mono = TextStyle(
        fontFamily: 'Lucida Console',
        // the last one comes with the page: without it a browser draws the console in no font it knows
        fontFamilyFallback: const <String>['Consolas', 'DejaVu Sans Mono', if (kIsWeb) 'Roboto'],
        fontSize: 11 + m.textSize,
        height: (13 + m.textSize) / (11 + m.textSize),
        leadingDistribution: TextLeadingDistribution.even,
      );

  /// A browser gives the page no installed font: Roboto comes with the site.
  static const String family = kIsWeb ? 'Roboto' : 'Lucida Sans Unicode';

  /// After the UI fonts: the system fonts for Chinese, Japanese and Korean (server and player names), Windows then Linux;
  /// without them such names draw as empty boxes.
  static const List<String> fallback = <String>[
    'Segoe UI',
    'DejaVu Sans',
    'Microsoft YaHei',
    'Yu Gothic UI',
    'Meiryo',
    'Malgun Gothic',
    'SimSun',
    'Segoe UI Symbol',
    'Noto Sans CJK SC',
    'Noto Sans CJK JP',
    'Noto Sans CJK KR',
  ];

  /// Text of the server list and the band tables (the size preset's list text, 13 S75).
  final TextStyle list;
  final TextStyle listBold;
  final TextStyle listSecondary;

  final TextStyle secondary;
  final TextStyle body;
  final TextStyle bodyBold;
  final TextStyle title;
  final TextStyle count;

  /// Name 13 bold (band titles) and mono 11 (Lucida Console, line 13: rcon console and log).
  final TextStyle name;
  final TextStyle mono;

  static TextStyle _s(double size, double lineHeight, {bool bold = false, String? fam}) => TextStyle(
    fontFamily: fam ?? family,
    fontFamilyFallback: fallback,
    fontSize: size,
    height: lineHeight / size,
    leadingDistribution: TextLeadingDistribution.even,
    fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
  );
}

/// Toggle on label: bold in Dark (the toggle-on-bold stroke), regular in Bright (transparent).
extension ToggleBold on RehlswColors {
  bool get toggleOnIsBold => toggleOnBold.a > 0;
}

/// Text and icon ink drawn over [selection] fill (`on-selection` for TrackerScheme themes, else [text]).
extension SelectionInk on RehlswColors {
  Color get onSelection => role('on-selection') ?? text;
}

/// Explicit border rendering geometry for [TrackerScheme] palettes; null for stock default themes.
extension ThemeBorderStyle on RehlswColors {
  TrackerBorderStyle? get borderStyle {
    final tag = role('border-style');
    if (tag == null) {
      return null;
    }
    return switch (tag.toARGB32()) {
      0xFF000001 => TrackerBorderStyle.bevel3d,
      0xFF000002 => TrackerBorderStyle.wireframe1px,
      0xFF000003 => TrackerBorderStyle.subtle,
      _ => null,
    };
  }

  /// True when a [TrackerScheme] explicitly requested 1 px 3D bevel borders.
  bool get isBevel3d => borderStyle == TrackerBorderStyle.bevel3d;

  /// True when a [TrackerScheme] explicitly requested crisp 1 px wireframe outlines.
  bool get isWireframe1px => borderStyle == TrackerBorderStyle.wireframe1px;

  /// True when controls use sharp square corners (`3D Bevel` or `1px Wireframe`).
  bool get hasSharpCorners => isBevel3d || isWireframe1px;

  /// Two-tone 1 px 3D bevel border: raised (bright top/left, dark bottom/right) or sunken (reversed).
  Border bevelBorder({required bool raised}) {
    final tl = raised ? etchLight : etchDark;
    final br = raised ? etchDark : etchLight;
    return Border(
      top: BorderSide(color: tl),
      left: BorderSide(color: tl),
      right: BorderSide(color: br),
      bottom: BorderSide(color: br),
    );
  }

  /// Resolves a themed [BoxDecoration] for controls (`raised: true` for buttons/tabs, `raised: false` for wells/fields).
  /// Leaves stock default palettes (`borderStyle == null`) untouched with [radius] and flat [borderColor].
  BoxDecoration themedBox({
    Color? color,
    required double radius,
    Color? borderColor,
    required bool raised,
  }) {
    if (isBevel3d) {
      return BoxDecoration(
        color: color,
        border: bevelBorder(raised: raised),
      );
    }
    if (isWireframe1px) {
      return BoxDecoration(
        color: color,
        border: Border.all(color: borderColor ?? edge),
      );
    }
    return BoxDecoration(
      color: color,
      borderRadius: radius > 0 ? BorderRadius.circular(radius) : null,
      border: borderColor == null ? null : Border.all(color: borderColor),
    );
  }
}
