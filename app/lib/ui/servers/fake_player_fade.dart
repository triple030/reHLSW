import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show PlayerInfo;

import '../../core/band_data.dart';
import '../../core/lang.dart' show tr;
import '../../core/ui_settings.dart';
import '../widgets/controls.dart' show Label;
import '../widgets/menus.dart' show HoverTip;

/// Display suffix appended to detected or exiting fake players (never copied or used as row identity).
const String fakePlayerSuffix = ' (fake)';

/// Rendered player row entry with per-row fade opacity, collapse height factor, and exiting state.
typedef FakeFadeRow = ({PlayerCells cell, double opacity, double heightFactor, bool exiting});

/// Tracks two-phase muted `(fake)` hold + smooth fade/collapse animations for players that transition
/// from visible to hidden on the currently selected server.
///
/// Allocates and runs a single [Ticker] lazily only while exiting rows are actively animating,
/// suppresses redundant rebuilds during the static hold phase, and bypasses all animation work
/// when OS reduced motion / disable animations is enabled.
class FakePlayerFadeTracker {
  FakePlayerFadeTracker({required this.vsync, required this.onTick});

  static const Duration holdDuration = Duration(milliseconds: 120);
  static const Duration fadeDuration = Duration(milliseconds: 280);
  static const Duration totalDuration = Duration(milliseconds: 400);

  final TickerProvider vsync;
  final VoidCallback onTick;

  Ticker? _ticker;
  Duration _elapsed = Duration.zero;
  String _serverKey = '';
  Map<String, PlayerCells> _prevVisibleCells = const <String, PlayerCells>{};
  Map<String, int> _lastRenderedOrder = const <String, int>{};
  final Map<String, ({PlayerCells cell, Duration start})> _exiting =
      <String, ({PlayerCells cell, Duration start})>{};

  /// True while at least one exiting fake row is still holding or collapsing.
  bool get isAnimating => _exiting.isNotEmpty;

  /// True when explicit reduced-motion settings allow fake-player fade/collapse.
  /// Intentionally does not block on Windows `MinAnimate=0` (`MediaQuery.disableAnimations`) so turning off
  /// taskbar window minimize animations does not silently disable local fake-player fade-out.
  static bool canAnimate(BuildContext context) {
    final reduced = MediaQuery.maybeReduceMotionOf(context) ?? false;
    return !reduced && !UiSettings.reduceMotion;
  }

  /// Opacity curve (`1.0` during hold, strictly monotonic `1 - easeOutCubic` over collapse).
  static double opacityFor(Duration age) {
    if (age <= holdDuration) {
      return 1.0;
    }
    if (age >= totalDuration) {
      return 0.0;
    }
    final t = ((age - holdDuration).inMicroseconds / fadeDuration.inMicroseconds).clamp(0.0, 1.0);
    final u = 1.0 - t;
    return (u * u * u).clamp(0.0, 1.0);
  }

  /// Height collapse curve (`1.0` during hold, strictly monotonic `1 - easeInOutCubic` over collapse).
  static double heightFactorFor(Duration age) {
    if (age <= holdDuration) {
      return 1.0;
    }
    if (age >= totalDuration) {
      return 0.0;
    }
    final t = ((age - holdDuration).inMicroseconds / fadeDuration.inMicroseconds).clamp(0.0, 1.0);
    final double eased;
    if (t < 0.5) {
      eased = 4.0 * t * t * t;
    } else {
      final f = -2.0 * t + 2.0;
      eased = 1.0 - (f * f * f) / 2.0;
    }
    return (1.0 - eased).clamp(0.0, 1.0);
  }

  void _stopTicker() {
    if (_ticker != null && _ticker!.isActive) {
      _ticker!.stop();
    }
    _elapsed = Duration.zero;
  }

  void _handleTick(Duration elapsed) {
    _elapsed = elapsed;
    final before = _exiting.length;
    _exiting.removeWhere((_, e) => _elapsed - e.start >= totalDuration);
    final removed = _exiting.length != before;
    if (_exiting.isEmpty) {
      _stopTicker();
      onTick();
      return;
    }
    final anyCollapsing = _exiting.values.any((e) => _elapsed - e.start > holdDuration);
    if (removed || anyCollapsing) {
      onTick();
    }
  }

  /// Immediately clears all in-flight fade-out rows and stops the ticker.
  void clear() {
    _exiting.clear();
    _stopTicker();
  }

  /// Disposes the ticker and clears all tracked state.
  void dispose() {
    _exiting.clear();
    _ticker?.dispose();
    _ticker = null;
    _elapsed = Duration.zero;
    _prevVisibleCells = const <String, PlayerCells>{};
    _lastRenderedOrder = const <String, int>{};
    _serverKey = '';
  }

  /// Builds hidden [PlayerCells] from [rawPlayers] at [hiddenIndices] using the same stable key scheme
  /// as [playerCells] over the full [rawPlayers] list.
  static List<PlayerCells> hiddenCellsOf(
    String family,
    List<PlayerInfo> rawPlayers,
    Set<int> hiddenIndices, {
    String gameKey = '',
  }) {
    if (hiddenIndices.isEmpty || rawPlayers.isEmpty) {
      return const <PlayerCells>[];
    }
    final all = playerCells(family, rawPlayers, gameKey: gameKey, fakeIndices: hiddenIndices);
    return <PlayerCells>[
      for (final c in all)
        if (c.isFake) c,
    ];
  }

  static Map<String, int> _orderOf(List<PlayerCells> cells) => <String, int>{
    for (var i = 0; i < cells.length; i++) cells[i].stableKey: i,
  };

  /// Reconciles the current visible and hidden cells for [serverKey] and returns the render list
  /// with per-row opacity, collapse height factor, and exiting state.
  ///
  /// When [knownGhostNames] is provided, previously visible proven ghosts that vanished off a variable
  /// tail on the same tick also fade out cleanly instead of snapping away. When [preserveExiting] is
  /// true while [animate] is false (e.g. transient map-change bridge), in-flight fades finish smoothly.
  List<FakeFadeRow> sync({
    required String serverKey,
    required bool animate,
    required List<PlayerCells> visibleCells,
    required List<PlayerCells> hiddenCells,
    Set<String> knownGhostNames = const <String>{},
    bool preserveExiting = false,
  }) {
    final visibleByKey = <String, PlayerCells>{for (final c in visibleCells) c.stableKey: c};
    if (serverKey != _serverKey) {
      _serverKey = serverKey;
      clear();
      _prevVisibleCells = visibleByKey;
      _lastRenderedOrder = _orderOf(visibleCells);
      return <FakeFadeRow>[
        for (final c in visibleCells) (cell: c, opacity: 1.0, heightFactor: 1.0, exiting: false),
      ];
    }
    if (!animate && !preserveExiting) {
      clear();
      _prevVisibleCells = visibleByKey;
      _lastRenderedOrder = _orderOf(visibleCells);
      return <FakeFadeRow>[
        for (final c in visibleCells) (cell: c, opacity: 1.0, heightFactor: 1.0, exiting: false),
      ];
    }

    final visibleKeys = visibleByKey.keys.toSet();
    _exiting.removeWhere((k, e) => visibleKeys.contains(k) || (_elapsed - e.start >= totalDuration));

    if (animate && _prevVisibleCells.isNotEmpty) {
      // Skip fading ambiguous duplicate names when one copy stays visible while another is hidden.
      final visibleNames = <String>{for (final c in visibleCells) c.name};
      final startAt = (_ticker != null && _ticker!.isActive) ? _elapsed : Duration.zero;
      for (final hc in hiddenCells) {
        final key = hc.stableKey;
        if (key.isEmpty || visibleKeys.contains(key) || _exiting.containsKey(key)) {
          continue;
        }
        if (!_prevVisibleCells.containsKey(key)) {
          continue;
        }
        if (visibleNames.contains(hc.name)) {
          continue;
        }
        _exiting[key] = (cell: hc.asFake(), start: startAt);
      }
      if (knownGhostNames.isNotEmpty) {
        for (final entry in _prevVisibleCells.entries) {
          final key = entry.key;
          if (key.isEmpty || visibleKeys.contains(key) || _exiting.containsKey(key)) {
            continue;
          }
          final prevCell = entry.value;
          if (visibleNames.contains(prevCell.name)) {
            continue;
          }
          if (knownGhostNames.contains(prevCell.name.trim())) {
            _exiting[key] = (cell: prevCell.asFake(), start: startAt);
          }
        }
      }
    }

    if (animate) {
      _prevVisibleCells = visibleByKey;
    }

    if (_exiting.isNotEmpty) {
      _ticker ??= vsync.createTicker(_handleTick);
      if (!_ticker!.isActive) {
        _elapsed = Duration.zero;
        _ticker!.start();
      }
    } else {
      _stopTicker();
    }

    if (_exiting.isEmpty) {
      _lastRenderedOrder = _orderOf(visibleCells);
      return <FakeFadeRow>[
        for (final c in visibleCells) (cell: c, opacity: 1.0, heightFactor: 1.0, exiting: false),
      ];
    }

    final prevRendered = _lastRenderedOrder;
    final merged = <({PlayerCells cell, double opacity, double heightFactor, bool exiting, int order})>[
      for (var i = 0; i < visibleCells.length; i++)
        (
          cell: visibleCells[i],
          opacity: 1.0,
          heightFactor: 1.0,
          exiting: false,
          order: prevRendered[visibleCells[i].stableKey] ?? (100000 + i),
        ),
      for (final entry in _exiting.entries)
        () {
          final age = _elapsed - entry.value.start;
          return (
            cell: entry.value.cell,
            opacity: opacityFor(age),
            heightFactor: heightFactorFor(age),
            exiting: true,
            order: prevRendered[entry.key] ?? 200000,
          );
        }(),
    ];
    merged.sort((a, b) {
      final ak = a.cell.kind.index;
      final bk = b.cell.kind.index;
      if (ak != bk) return ak.compareTo(bk);
      if (a.cell.unnamed != b.cell.unnamed) return a.cell.unnamed ? 1 : -1;
      final as = int.tryParse(a.cell.score) ?? -10000;
      final bs = int.tryParse(b.cell.score) ?? -10000;
      if (as != bs) return bs.compareTo(as);
      return a.order.compareTo(b.order);
    });
    _lastRenderedOrder = <String, int>{
      for (var i = 0; i < merged.length; i++) merged[i].cell.stableKey: i,
    };
    return <FakeFadeRow>[
      for (final m in merged) (cell: m.cell, opacity: m.opacity, heightFactor: m.heightFactor, exiting: m.exiting),
    ];
  }
}

/// Lightweight monochrome circular spinner (`270 deg` open arc) for active fake-player checks and filtering.
/// Runs a ticker only while mounted and when [FakePlayerFadeTracker.canAnimate] allows motion.
class InlineSpinner extends StatefulWidget {
  const InlineSpinner({
    super.key,
    required this.size,
    required this.color,
    this.strokeWidth = 1.3,
  });

  final double size;
  final Color color;
  final double strokeWidth;

  @override
  State<InlineSpinner> createState() => _InlineSpinnerState();
}

class _InlineSpinnerState extends State<InlineSpinner> with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;
  bool _animating = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  void _syncAnimation() {
    final allow = FakePlayerFadeTracker.canAnimate(context);
    if (allow == _animating) return;
    _animating = allow;
    if (allow) {
      _ctrl ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      );
      if (!_ctrl!.isAnimating) {
        _ctrl!.repeat();
      }
    } else {
      _ctrl?.stop();
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    _ctrl = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _syncAnimation();
    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: CustomPaint(
          painter: _InlineSpinnerPainter(
            color: widget.color,
            strokeWidth: widget.strokeWidth,
            turns: _animating ? _ctrl : null,
          ),
        ),
      ),
    );
  }
}

class _InlineSpinnerPainter extends CustomPainter {
  _InlineSpinnerPainter({
    required this.color,
    required this.strokeWidth,
    required Listenable? turns,
  }) : _turns = turns,
       super(repaint: turns);

  final Color color;
  final double strokeWidth;
  final Listenable? _turns;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2.0;
    if (radius <= 0) return;
    final progress = _turns is Animation<double> ? _turns.value : 0.0;
    final startAngle = -math.pi / 2.0 + progress * 2.0 * math.pi;
    const sweepAngle = 1.5 * math.pi;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawArc(
      Rect.fromCircle(center: size.center(Offset.zero), radius: radius),
      startAngle,
      sweepAngle,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_InlineSpinnerPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      !identical(oldDelegate._turns, _turns);
}

/// Hairline-topped monochrome summary strip pinned to the bottom of the Players pane once settled.
class PlayersFooterStrip extends StatelessWidget {
  const PlayersFooterStrip({
    super.key = const ValueKey<String>('players:footer-summary'),
    required this.label,
    required this.tooltip,
    required this.borderColor,
    required this.textColor,
    required this.style,
    this.height,
    this.horizontalPadding = 6,
    this.verticalPadding = 0,
    this.onSecondaryTapDown,
  });

  final String label;
  final String tooltip;
  final Color borderColor;
  final Color textColor;
  final TextStyle style;
  final double? height;
  final double horizontalPadding;
  final double verticalPadding;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    final text = tr(label);
    final tip = tooltip.isNotEmpty ? tr(tooltip) : text;
    final strip = Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: verticalPadding),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: borderColor)),
      ),
      child: HoverTip(
        message: () => tip,
        raw: true,
        child: Label(text, style: style, color: textColor, ellipsis: true, raw: true),
      ),
    );
    if (onSecondaryTapDown == null) {
      return strip;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: onSecondaryTapDown,
      child: strip,
    );
  }
}
