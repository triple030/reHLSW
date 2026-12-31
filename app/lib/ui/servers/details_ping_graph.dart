import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show latencyColour, latencyTooltip;

import '../../core/band_data.dart';
import '../../theme/theme.dart';
import '../widgets/menus.dart';

/// Band ping graph (06 S10): full width, 40 high, one bar per answer at 3 px pitch, newest right, scale at
/// least 100 ms in 50 ms steps, green / amber / red at 60 / 120, a lost answer a 1 px mark; tooltip min, avg, max (S11).
class BandGraph extends StatelessWidget {
  const BandGraph({super.key, required this.pings, required this.width, required this.height});

  final List<int> pings;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final slots = bandGraphSlots(width);
    final last = pings.length > slots ? pings.sublist(pings.length - slots) : pings;
    return HoverTip(
      message: () => latencyTooltip(last),
      child: Container(
        key: const ValueKey<String>('latency-graph'),
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: c.input,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: c.inputBorder),
        ),
        child: CustomPaint(painter: BandGraphPainter(last, slots, c.pingGood, c.pingMedium, c.pingBad, c.raised)),
      ),
    );
  }
}

class BandGraphPainter extends CustomPainter {
  BandGraphPainter(this.pings, this.slots, this.good, this.medium, this.bad, this.mark);

  static final Paint _markPaint = Paint();
  static final Paint _goodPaint = Paint();
  static final Paint _medPaint = Paint();
  static final Paint _badPaint = Paint();

  final List<int> pings;
  final int slots;
  final Color good, medium, bad, mark;

  @override
  void paint(Canvas canvas, Size size) {
    const top = 3.0;
    final foot = size.height - 3;
    _markPaint.color = mark;
    _goodPaint.color = good;
    _medPaint.color = medium;
    _badPaint.color = bad;
    final scaleTop = bandGraphScale(pings);
    for (var k = 0; k < slots; k++) {
      final bx = size.width - 3 - (slots - k) * 3 + 1;
      final si = k - (slots - pings.length);
      if (si < 0) {
        canvas.drawRect(Rect.fromLTWH(bx, foot - 1, 2, 1), _markPaint);
        continue;
      }
      if (pings[si] <= 0) {
        // Recorded timeout / packet loss: full-height visible red loss bar.
        canvas.drawRect(Rect.fromLTWH(bx, top, 2, math.max(1.0, foot - top)), _badPaint);
        continue;
      }
      final ms = pings[si];
      final bh = bandGraphBar(ms, foot - top, top: scaleTop);
      final paint = switch (latencyColour(ms)) {
        'green' => _goodPaint,
        'amber' => _medPaint,
        _ => _badPaint,
      };
      canvas.drawRect(Rect.fromLTWH(bx, foot - bh, 2, bh), paint);
    }
  }

  @override
  bool shouldRepaint(BandGraphPainter old) {
    if (old.slots != slots || old.good != good || old.medium != medium || old.bad != bad || old.mark != mark || old.pings.length != pings.length) {
      return true;
    }
    for (var i = 0; i < pings.length; i++) {
      if (old.pings[i] != pings[i]) {
        return true;
      }
    }
    return false;
  }
}
