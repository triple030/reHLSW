part of 'theme_editor_dialog.dart';

const List<Color> _hsvHueStops = <Color>[
  Color(0xFFFF0000),
  Color(0xFFFFFF00),
  Color(0xFF00FF00),
  Color(0xFF00FFFF),
  Color(0xFF0000FF),
  Color(0xFFFF00FF),
  Color(0xFFFF0000),
];

const List<Color> _masterHueStops = <Color>[
  Color(0xFF00FFFF),
  Color(0xFF0000FF),
  Color(0xFFFF00FF),
  Color(0xFFFF0000),
  Color(0xFFFFFF00),
  Color(0xFF00FF00),
  Color(0xFF00FFFF),
];

const List<Color> _masterBrightnessStops = <Color>[
  Color(0xFF202226),
  Color(0xFFF2F3F5),
];

/// Compact bottom-right master adjustment group shifting Hue, Brightness, and Opacity across all theme roles together.
class _MasterAdjustGroup extends StatelessWidget {
  const _MasterAdjustGroup({
    required this.hueUnit,
    required this.hueDeg,
    required this.onHueChanged,
    required this.brightnessUnit,
    required this.brightnessPct,
    required this.brightnessStep,
    required this.onBrightnessChanged,
    required this.opacityUnit,
    required this.opacityPct,
    required this.opacityStep,
    required this.onOpacityChanged,
  });

  final double hueUnit;
  final int hueDeg;
  final ValueChanged<double> onHueChanged;
  final double brightnessUnit;
  final int brightnessPct;
  final double brightnessStep;
  final ValueChanged<double> onBrightnessChanged;
  final double opacityUnit;
  final int opacityPct;
  final double opacityStep;
  final ValueChanged<double> onOpacityChanged;

  static String _signed(int v, String suffix) => v == 0 ? '0$suffix' : '${v > 0 ? '+' : ''}$v$suffix';

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PickerSliderRow(
          id: 'master-hue',
          label: 'Hue',
          value: hueUnit,
          shown: _signed(hueDeg, '\u00B0'),
          stops: _masterHueStops,
          step: 1 / 360.0,
          onChanged: onHueChanged,
        ),
        SizedBox(height: m.px(6)),
        _PickerSliderRow(
          id: 'master-brightness',
          label: 'Brightness',
          value: brightnessUnit,
          shown: _signed(brightnessPct, '%'),
          stops: _masterBrightnessStops,
          step: brightnessStep,
          onChanged: onBrightnessChanged,
        ),
        SizedBox(height: m.px(6)),
        _PickerSliderRow(
          id: 'master-opacity',
          label: 'Opacity',
          value: opacityUnit,
          shown: '$opacityPct%',
          stops: null,
          step: opacityStep,
          onChanged: onOpacityChanged,
        ),
      ],
    );
  }
}

class _PickerSliderRow extends StatelessWidget {
  const _PickerSliderRow({
    required this.id,
    required this.label,
    required this.value,
    required this.shown,
    required this.stops,
    required this.step,
    required this.onChanged,
  });

  final String id;
  final String label;
  final double value;
  final String shown;
  final List<Color>? stops;
  final double step;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return SizedBox(
      height: m.px(18),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: m.px(66),
            child: Label(label, style: t.body, color: onChanged == null ? c.textMuted : c.text, ellipsis: true),
          ),
          Expanded(
            child: Center(
              child: SkinSlider(
                key: ValueKey<String>('theme-ed:$id'),
                value: value,
                stops: stops,
                step: step,
                onChanged: onChanged,
              ),
            ),
          ),
          SizedBox(
            key: ValueKey<String>('theme-ed:$id:value'),
            width: m.px(42),
            child: Label(shown, style: t.secondary, color: c.textSecondary, align: TextAlign.right, raw: true),
          ),
        ],
      ),
    );
  }
}

/// Interactive 2D HSV Saturation (X) / Value (Y) canvas.
class _SvPad extends StatelessWidget {
  const _SvPad({
    super.key,
    required this.hue,
    required this.saturation,
    required this.value,
    required this.height,
    required this.borderColor,
    required this.onChanged,
    this.onDragActive,
  });

  final double hue;
  final double saturation;
  final double value;
  final double height;
  final Color borderColor;
  final void Function(double s, double v) onChanged;
  final ValueChanged<bool>? onDragActive;

  void _pick(Offset local, Size size) {
    if (size.width <= 0 || size.height <= 0) {
      return;
    }
    final s = (local.dx / size.width).clamp(0.0, 1.0);
    final v = (1.0 - local.dy / size.height).clamp(0.0, 1.0);
    onChanged(s, v);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final sz = Size(box.maxWidth, height);
      return MouseRegion(
        cursor: SystemMouseCursors.precise,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            onDragActive?.call(true);
            _pick(e.localPosition, sz);
          },
          onPointerMove: (e) => _pick(e.localPosition, sz),
          onPointerUp: (_) => onDragActive?.call(false),
          onPointerCancel: (_) => onDragActive?.call(false),
          child: SizedBox(
            width: sz.width,
            height: sz.height,
            child: CustomPaint(
              painter: _SvPadPainter(
                hue: hue,
                saturation: saturation,
                value: value,
                borderColor: borderColor,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _SvPadPainter extends CustomPainter {
  const _SvPadPainter({
    required this.hue,
    required this.saturation,
    required this.value,
    required this.borderColor,
  });

  final double hue;
  final double saturation;
  final double value;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pure = HSVColor.fromAHSV(1.0, hue % 360.0, 1.0, 1.0).toColor();
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[const Color(0xFFFFFFFF), pure],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0x00000000), Color(0xFF000000)],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = borderColor,
    );

    final cx = (saturation.clamp(0.0, 1.0) * size.width).clamp(4.0, math.max(4.0, size.width - 4.0)).toDouble();
    final cy = ((1.0 - value.clamp(0.0, 1.0)) * size.height).clamp(4.0, math.max(4.0, size.height - 4.0)).toDouble();
    final center = Offset(cx, cy);
    canvas.drawCircle(
      center,
      5.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xFF000000),
    );
    canvas.drawCircle(
      center,
      4.0,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xFFFFFFFF),
    );
  }

  @override
  bool shouldRepaint(_SvPadPainter old) =>
      old.hue != hue || old.saturation != saturation || old.value != value || old.borderColor != borderColor;
}

/// Color swatch with checkerboard backing whenever alpha < 255.
class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    required this.color,
    required this.width,
    required this.height,
    required this.border,
  });

  final Color color;
  final double width;
  final double height;
  final Color border;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: CustomPaint(painter: _SwatchPainter(color: color, border: border)),
  );
}

class _SwatchPainter extends CustomPainter {
  const _SwatchPainter({required this.color, required this.border});

  final Color color;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (color.a < 1.0) {
      const cell = 4.0;
      final a = Paint()..color = const Color(0xFFC0C4CA);
      final b = Paint()..color = const Color(0xFF7A8088);
      for (var y = 0.0; y < size.height; y += cell) {
        for (var x = 0.0; x < size.width; x += cell) {
          final odd = (((x ~/ cell) + (y ~/ cell)) & 1) == 1;
          final r = Rect.fromLTWH(x, y, math.min(cell, size.width - x), math.min(cell, size.height - y));
          canvas.drawRect(r, odd ? b : a);
        }
      }
    }
    canvas.drawRect(rect, Paint()..color = color);
    canvas.drawRect(
      rect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = border,
    );
  }

  @override
  bool shouldRepaint(_SwatchPainter old) => old.color != color || old.border != border;
}

/// Compact live sample strip showing list background, selection row, text hierarchy, accent, and border style.
class _LiveSwatchPreview extends StatelessWidget {
  const _LiveSwatchPreview({required this.draft});

  final TrackerScheme draft;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final is2003 = isPx2003(context);
    final light = is2003 ? (c.role('frame/light') ?? c.etchLight) : c.etchLight;
    final dark = is2003 ? (c.role('frame/dark') ?? c.etchDark) : c.etchDark;

    final BoxDecoration outerDeco;
    final BoxDecoration okDeco;
    switch (draft.borderStyle) {
      case TrackerBorderStyle.bevel3d:
        // Sunken list box + raised OK button showing unmistakable 2-tone 3D bevels.
        outerDeco = BoxDecoration(
          color: c.list,
          border: Border(
            top: BorderSide(color: dark),
            left: BorderSide(color: dark),
            right: BorderSide(color: light),
            bottom: BorderSide(color: light),
          ),
        );
        okDeco = BoxDecoration(
          color: c.accent,
          border: Border(
            top: BorderSide(color: light),
            left: BorderSide(color: light),
            right: BorderSide(color: dark),
            bottom: BorderSide(color: dark),
          ),
        );
      case TrackerBorderStyle.wireframe1px:
        final wire = is2003 ? light : c.edge;
        outerDeco = BoxDecoration(
          color: c.list,
          border: Border.all(color: wire),
        );
        okDeco = BoxDecoration(
          color: c.accent,
          border: Border.all(color: wire),
        );
      case TrackerBorderStyle.subtle:
        final hair = is2003 ? dark : c.separator;
        outerDeco = BoxDecoration(
          color: c.list,
          borderRadius: is2003 ? null : BorderRadius.circular(m.radiusControl),
          border: Border.all(color: hair),
        );
        okDeco = BoxDecoration(
          color: c.accent,
          borderRadius: is2003 ? null : BorderRadius.circular(m.radiusButton),
          border: is2003 ? Border.all(color: hair) : null,
        );
    }

    return Container(
      key: const ValueKey<String>('theme-ed:preview-box'),
      decoration: outerDeco,
      padding: EdgeInsets.all(m.px(6)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: EdgeInsets.symmetric(horizontal: m.px(6), vertical: m.px(2)),
            decoration: BoxDecoration(
              color: c.selection,
              borderRadius: is2003 || draft.borderStyle != TrackerBorderStyle.subtle
                  ? null
                  : BorderRadius.circular(m.radiusRow),
            ),
            child: Label('de_dust2', style: t.secondary, color: c.onSelection, raw: true),
          ),
          SizedBox(height: m.px(4)),
          Row(
            children: <Widget>[
              Expanded(child: Label('cs_italy', style: t.secondary, color: c.text, raw: true)),
              Label('24 ms', style: t.secondary, color: c.textSecondary, raw: true),
              SizedBox(width: m.px(8)),
              Container(
                key: const ValueKey<String>('theme-ed:preview-ok'),
                padding: EdgeInsets.symmetric(horizontal: m.px(6), vertical: m.px(1)),
                decoration: okDeco,
                child: Label('OK', style: t.secondary, color: c.onAccent, raw: true),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
