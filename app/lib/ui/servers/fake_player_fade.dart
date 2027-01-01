import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show PlayerInfo;

import '../../core/band_data.dart';
import '../../core/ui_settings.dart';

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

  static const Duration holdDuration = Duration(milliseconds: 600);
  static const Duration fadeDuration = Duration(milliseconds: 450);
  static const Duration totalDuration = Duration(milliseconds: 1050);

  final TickerProvider vsync;
  final VoidCallback onTick;

  Ticker? _ticker;
  Duration _elapsed = Duration.zero;
  String _serverKey = '';
  Set<String> _prevVisibleKeys = const <String>{};
  Map<String, int> _lastRenderedOrder = const <String, int>{};
  final Map<String, ({PlayerCells cell, Duration start})> _exiting =
      <String, ({PlayerCells cell, Duration start})>{};

  /// True while at least one exiting fake row is still holding or collapsing.
  bool get isAnimating => _exiting.isNotEmpty;

  /// True when OS reduced-motion / disable-animations settings allow fake-player fade/collapse.
  static bool canAnimate(BuildContext context) {
    final disabled = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final reduced = MediaQuery.maybeReduceMotionOf(context) ?? false;
    return !disabled && !reduced && !UiSettings.reduceMotion;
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
    _prevVisibleKeys = const <String>{};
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
  List<FakeFadeRow> sync({
    required String serverKey,
    required bool animate,
    required List<PlayerCells> visibleCells,
    required List<PlayerCells> hiddenCells,
  }) {
    if (serverKey != _serverKey) {
      _serverKey = serverKey;
      clear();
      _prevVisibleKeys = <String>{for (final c in visibleCells) c.stableKey};
      _lastRenderedOrder = _orderOf(visibleCells);
      return <FakeFadeRow>[
        for (final c in visibleCells) (cell: c, opacity: 1.0, heightFactor: 1.0, exiting: false),
      ];
    }
    if (!animate) {
      clear();
      _prevVisibleKeys = <String>{for (final c in visibleCells) c.stableKey};
      _lastRenderedOrder = _orderOf(visibleCells);
      return <FakeFadeRow>[
        for (final c in visibleCells) (cell: c, opacity: 1.0, heightFactor: 1.0, exiting: false),
      ];
    }

    final visibleKeys = <String>{for (final c in visibleCells) c.stableKey};
    _exiting.removeWhere((k, e) => visibleKeys.contains(k) || (_elapsed - e.start >= totalDuration));

    if (hiddenCells.isNotEmpty && _prevVisibleKeys.isNotEmpty) {
      // Skip fading ambiguous duplicate names when one copy stays visible while another is hidden.
      final visibleNames = <String>{for (final c in visibleCells) c.name};
      final startAt = (_ticker != null && _ticker!.isActive) ? _elapsed : Duration.zero;
      for (final hc in hiddenCells) {
        final key = hc.stableKey;
        if (key.isEmpty || visibleKeys.contains(key) || _exiting.containsKey(key)) {
          continue;
        }
        if (!_prevVisibleKeys.contains(key)) {
          continue;
        }
        if (visibleNames.contains(hc.name)) {
          continue;
        }
        _exiting[key] = (cell: hc.asFake(), start: startAt);
      }
    }

    _prevVisibleKeys = visibleKeys;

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
