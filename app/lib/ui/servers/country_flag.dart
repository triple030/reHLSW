import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show DebugLog, isRegionBadgeCode, regionBadgeLabelOf;

import '../../core/geo_service.dart';
import '../../theme/theme.dart';

/// Color palette for a synthetic 3:2 geographic region badge (`REG:<code>`).
class RegionBadgeStyle {
  const RegionBadgeStyle({
    required this.fill,
    required this.border,
    required this.text,
    this.rightFill,
  });

  /// Background fill color (left half when [rightFill] is set).
  final Color fill;

  /// Optional right-half fill color for a vertical 50/50 split (used by `NA`).
  final Color? rightFill;

  /// 1px rounded outline color.
  final Color border;

  /// Centered 2-letter label color.
  final Color text;

  @override
  bool operator ==(Object other) =>
      other is RegionBadgeStyle &&
      other.fill == fill &&
      other.rightFill == rightFill &&
      other.border == border &&
      other.text == text;

  @override
  int get hashCode => Object.hash(fill, rightFill, border, text);
}

/// Returns the color palette for a 2-letter region badge label (`EU`, `NA`, `AS`, `OC`, `SA`, `ZA`, `ME`),
/// falling back to a neutral slate palette for unknown codes.
RegionBadgeStyle regionBadgeStyleFor(String label) => switch (label.trim().toUpperCase()) {
  'EU' => const RegionBadgeStyle(
    fill: Color(0xFF0E3C90),
    border: Color(0xFF3468C4),
    text: Color(0xFFFFD844),
  ),
  'NA' => const RegionBadgeStyle(
    fill: Color(0xFF18346C),
    rightFill: Color(0xFFB02230),
    border: Color(0xFF697286),
    text: Color(0xFFFFFFFF),
  ),
  'AS' => const RegionBadgeStyle(
    fill: Color(0xFF622B8A),
    border: Color(0xFF9A5EC4),
    text: Color(0xFFFFFFFF),
  ),
  'OC' => const RegionBadgeStyle(
    fill: Color(0xFF0C6676),
    border: Color(0xFF3094A6),
    text: Color(0xFFF4FCFF),
  ),
  'SA' => const RegionBadgeStyle(
    fill: Color(0xFF107638),
    border: Color(0xFF32A25E),
    text: Color(0xFFFFE042),
  ),
  'ZA' => const RegionBadgeStyle(
    fill: Color(0xFF181C20),
    border: Color(0xFF289252),
    text: Color(0xFFF8CE38),
  ),
  'ME' => const RegionBadgeStyle(
    fill: Color(0xFF5A4632),
    border: Color(0xFF9C7C58),
    text: Color(0xFFF5EBDC),
  ),
  _ => const RegionBadgeStyle(
    fill: Color(0xFF2C3038),
    border: Color(0xFF4C525E),
    text: Color(0xFFC6CCD6),
  ),
};

/// Crisp 3:2 rounded geographic region badge with 1px outline and centered bold 2-letter label.
class RegionBadge extends StatelessWidget {
  const RegionBadge({
    super.key,
    required this.label,
    this.width = 18,
    this.height = 12,
    this.fontFamily,
  });

  /// 2-letter uppercase region label (e.g. `EU`, `NA`, `AS`, `OC`, `SA`, `ZA`, `ME`).
  final String label;

  /// Logical width in px (default 18 for 3:2 aspect ratio).
  final double width;

  /// Logical height in px (default 12 for 3:2 aspect ratio).
  final double height;

  /// Optional UI font family inherited from the active theme.
  final String? fontFamily;

  @override
  Widget build(BuildContext context) {
    final code = label.trim().toUpperCase();
    final style = regionBadgeStyleFor(code);
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _RegionBadgePainter(style: style),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1.5, vertical: 0.5),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                code,
                maxLines: 1,
                softWrap: false,
                textDirection: TextDirection.ltr,
                textScaler: TextScaler.noScaling,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: fontFamily ?? RehlswTextStyles.family,
                  fontFamilyFallback: RehlswTextStyles.fallback,
                  color: style.text,
                  fontSize: height * 0.68,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                  leadingDistribution: TextLeadingDistribution.even,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RegionBadgePainter extends CustomPainter {
  const _RegionBadgePainter({required this.style});

  static final Paint _fillPaint = Paint();
  static final Paint _rightFillPaint = Paint()..isAntiAlias = false;
  static final Paint _borderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0;

  final RegionBadgeStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Offset.zero & size;
    final clipRRect = RRect.fromRectAndRadius(outer, const Radius.circular(2.0));
    canvas.save();
    canvas.clipRRect(clipRRect);
    _fillPaint.color = style.fill;
    canvas.drawRect(outer, _fillPaint);
    final rightFill = style.rightFill;
    if (rightFill != null) {
      // over the whole fill and on a whole pixel: no seam at an odd width (15 x 10)
      final midX = (size.width / 2).roundToDouble();
      _rightFillPaint.color = rightFill;
      canvas.drawRect(
        Rect.fromLTRB(midX, 0, size.width, size.height),
        _rightFillPaint,
      );
    }
    canvas.restore();
    final borderRect = outer.deflate(0.5);
    final borderRRect = RRect.fromRectAndRadius(borderRect, const Radius.circular(1.5));
    _borderPaint.color = style.border;
    canvas.drawRRect(borderRRect, _borderPaint);
  }

  @override
  bool shouldRepaint(_RegionBadgePainter old) => old.style != style;
}

/// Fast single-atlas 3:2 country flag widget using `drawImageRect` (zero per-row image decodes),
/// and synthetic color-coded 3:2 badges for `REG:<code>` region tokens.
class CountryFlag extends StatelessWidget {
  const CountryFlag({
    super.key,
    required this.code,
    this.width = 18,
    this.height = 12,
    this.geo,
    this.collapseWhenMissing = false,
    this.listen = true,
  });

  /// ISO-3166-1 alpha-2 country code (e.g. `DE`, `US`, `NA`) or synthetic region token (`REG:EU`, `REG:NA`).
  final String code;

  /// Logical width in px (default 18 for 3:2 aspect ratio).
  final double width;

  /// Logical height in px (default 12 for 3:2 aspect ratio).
  final double height;

  /// Optional custom [GeoService] for deterministic tests; defaults to [GeoService.instance].
  final GeoService? geo;

  /// When true, collapses to zero size if no matching flag tile exists.
  final bool collapseWhenMissing;

  /// When true (default), listens to [GeoService] directly. Set false inside lists that already listen centrally.
  final bool listen;

  Widget _paintTile(GeoService service, String normalized, Color borderColor) {
    final atlas = service.atlasImage;
    final src = normalized.length == 2 ? service.flagSrcRect(normalized) : null;
    if (atlas == null || src == null) {
      if (DebugLog.enabled && atlas != null && normalized.length == 2) {
        DebugLog.logOnce('asset:flag:$normalized', 'asset', 'miss kind=flag key=$normalized');
      }
      return collapseWhenMissing ? const SizedBox.shrink() : SizedBox(width: width, height: height);
    }
    final paint = CustomPaint(
      size: Size(width, height),
      painter: _FlagTilePainter(
        atlas: atlas,
        src: src,
        borderColor: borderColor,
      ),
    );
    return SizedBox(
      width: width,
      height: height,
      child: listen ? RepaintBoundary(child: paint) : paint,
    );
  }

  @override
  Widget build(BuildContext context) {
    final normalized = code.trim().toUpperCase();
    if (isRegionBadgeCode(normalized)) {
      final label = regionBadgeLabelOf(normalized);
      if (label.isEmpty) {
        return collapseWhenMissing ? const SizedBox.shrink() : SizedBox(width: width, height: height);
      }
      final theme = RehlswTheme.maybeOf(context);
      final badge = RegionBadge(
        label: label,
        width: width,
        height: height,
        fontFamily: theme?.text.listBold.fontFamily,
      );
      return listen ? RepaintBoundary(child: badge) : badge;
    }
    final service = geo ?? GeoService.instance;
    final theme = RehlswTheme.maybeOf(context);
    final borderColor = theme == null
        ? const Color(0x44808080)
        : theme.colors.separator.withValues(alpha: 0.55);
    if (!listen) {
      return _paintTile(service, normalized, borderColor);
    }
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => _paintTile(service, normalized, borderColor),
    );
  }
}

class _FlagTilePainter extends CustomPainter {
  const _FlagTilePainter({
    required this.atlas,
    required this.src,
    required this.borderColor,
  });

  static final Paint _imagePaint = Paint()..filterQuality = FilterQuality.medium;
  static final Paint _borderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.5;

  final ui.Image atlas;
  final Rect src;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Offset.zero & size;
    canvas.drawImageRect(atlas, src, dst, _imagePaint);
    _borderPaint.color = borderColor;
    canvas.drawRect(dst.deflate(0.25), _borderPaint);
  }

  @override
  bool shouldRepaint(_FlagTilePainter old) =>
      !identical(old.atlas, atlas) || old.src != src || old.borderColor != borderColor;
}
