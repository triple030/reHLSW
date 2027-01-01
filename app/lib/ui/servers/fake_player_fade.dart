import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show PlayerInfo;

import '../../core/band_data.dart';

/// Display suffix appended to detected or exiting fake players (never copied or used as row identity).
const String fakePlayerSuffix = ' (fake)';

/// Tracks smooth muted `(fake)` fade-out animations for players that transition from visible to hidden
/// on the currently selected server.
///
/// Allocates and runs a single [Ticker] lazily only while exiting rows are actively fading out,
/// and bypasses all animation work when [animate] is false (`ui.smooth == false`).
class FakePlayerFadeTracker {
  FakePlayerFadeTracker({required this.vsync, required this.onTick});

  static const Duration holdDuration = Duration(milliseconds: 150);
  static const Duration fadeDuration = Duration(milliseconds: 500);
  static const Duration totalDuration = Duration(milliseconds: 650);

  final TickerProvider vsync;
  final VoidCallback onTick;

  Ticker? _ticker;
  Duration _elapsed = Duration.zero;
  String _serverKey = '';
  Set<String> _prevVisibleKeys = const <String>{};
  final Map<String, ({PlayerCells cell, Duration start})> _exiting = <String, ({PlayerCells cell, Duration start})>{};

  /// True while at least one exiting fake row is still fading out.
  bool get isAnimating => _exiting.isNotEmpty;

  static double opacityFor(Duration age) {
    if (age <= holdDuration) {
      return 1.0;
    }
    if (age >= totalDuration) {
      return 0.0;
    }
    final t = (age - holdDuration).inMicroseconds / fadeDuration.inMicroseconds;
    return (1.0 - Curves.easeOut.transform(t.clamp(0.0, 1.0))).clamp(0.0, 1.0);
  }

  void _stopTicker() {
    if (_ticker != null && _ticker!.isActive) {
      _ticker!.stop();
    }
    _elapsed = Duration.zero;
  }

  void _handleTick(Duration elapsed) {
    _elapsed = elapsed;
    _exiting.removeWhere((_, e) => _elapsed - e.start >= totalDuration);
    if (_exiting.isEmpty) {
      _stopTicker();
    }
    onTick();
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

  /// Reconciles the current visible and hidden cells for [serverKey] and returns the render list
  /// with per-row opacities (`1.0` for active rows, `1.0 -> 0.0` for exiting fake rows).
  List<({PlayerCells cell, double opacity})> sync({
    required String serverKey,
    required bool animate,
    required List<PlayerCells> visibleCells,
    required List<PlayerCells> hiddenCells,
  }) {
    if (serverKey != _serverKey) {
      _serverKey = serverKey;
      clear();
      _prevVisibleKeys = <String>{for (final c in visibleCells) c.stableKey};
      return <({PlayerCells cell, double opacity})>[for (final c in visibleCells) (cell: c, opacity: 1.0)];
    }
    if (!animate) {
      clear();
      _prevVisibleKeys = <String>{for (final c in visibleCells) c.stableKey};
      return <({PlayerCells cell, double opacity})>[for (final c in visibleCells) (cell: c, opacity: 1.0)];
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
      return <({PlayerCells cell, double opacity})>[for (final c in visibleCells) (cell: c, opacity: 1.0)];
    }

    final merged = <({PlayerCells cell, double opacity, int order})>[
      for (var i = 0; i < visibleCells.length; i++) (cell: visibleCells[i], opacity: 1.0, order: i),
      for (final e in _exiting.values)
        (cell: e.cell, opacity: opacityFor(_elapsed - e.start), order: visibleCells.length + 1),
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
    return <({PlayerCells cell, double opacity})>[
      for (final m in merged) (cell: m.cell, opacity: m.opacity),
    ];
  }
}
