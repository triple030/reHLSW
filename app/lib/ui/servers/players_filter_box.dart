import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/widgets.dart';

import '../../core/servers_model.dart';
import '../../theme/theme.dart';
import '../classic/px2003.dart' show S3, isPx2003;
import '../widgets/field.dart';
import '../widgets/menus.dart' show HoverTip;
import 'filter_typing.dart';

/// Debounced Min/Max text controller synced with [ServersModel], owned by [FilterTyping].
class PlayersRangeController {
  PlayersRangeController(this.model)
    : min = TextEditingController(text: _formatBound(model.fMinPlayers)),
      max = TextEditingController(text: _formatBound(model.fMaxPlayers)),
      _lastModelMin = model.fMinPlayers,
      _lastModelMax = model.fMaxPlayers,
      _clears = model.filterClears {
    model.addListener(_sync);
  }

  static final RegExp _digitsOnlyRx = RegExp(r'^\d+$');

  static String _formatBound(int? v) => v == null ? '' : '$v';

  /// Parses a user-entered bound string to `0..999`, or `null` when empty/non-numeric.
  static int? parseBound(String raw) {
    final t = raw.trim();
    if (t.isEmpty || !_digitsOnlyRx.hasMatch(t)) {
      return null;
    }
    final v = int.tryParse(t, radix: 10);
    return v == null ? 999 : v.clamp(0, 999);
  }

  final ServersModel model;
  final TextEditingController min;
  final TextEditingController max;

  Timer? _minTimer;
  Timer? _maxTimer;
  int? _lastModelMin;
  int? _lastModelMax;
  int _clears;

  bool get _waits => kIsWeb || model.sourceLength >= FilterTyping.longList;

  /// True when both bounds are entered and `Min > Max` (never silently swapped while typing).
  bool get isInverted {
    final lo = parseBound(min.text);
    final hi = parseBound(max.text);
    return lo != null && hi != null && lo > hi;
  }

  bool _wouldInvertMin(int? nextMin) {
    if (nextMin == null) {
      return false;
    }
    final curMax = parseBound(max.text) ?? model.fMaxPlayers;
    return curMax != null && nextMin > curMax;
  }

  bool _wouldInvertMax(int? nextMax) {
    if (nextMax == null) {
      return false;
    }
    final curMin = parseBound(min.text) ?? model.fMinPlayers;
    return curMin != null && curMin > nextMax;
  }

  void typeMin(String v) {
    _minTimer?.cancel();
    final parsed = parseBound(v);
    if (v.isEmpty || (!_waits && !_wouldInvertMin(parsed))) {
      submitMin(v);
    } else {
      _minTimer = Timer(FilterTyping.rest, () => submitMin(v));
    }
  }

  void typeMax(String v) {
    _maxTimer?.cancel();
    final parsed = parseBound(v);
    if (v.isEmpty || (!_waits && !_wouldInvertMax(parsed))) {
      submitMax(v);
    } else {
      _maxTimer = Timer(FilterTyping.rest, () => submitMax(v));
    }
  }

  void submitMin(String v) {
    _minTimer?.cancel();
    _minTimer = null;
    final parsed = parseBound(v);
    if (parsed != model.fMinPlayers) {
      _lastModelMin = parsed;
      model.setFilters(minPlayers: parsed, clearMinPlayers: parsed == null);
    }
  }

  void submitMax(String v) {
    _maxTimer?.cancel();
    _maxTimer = null;
    final parsed = parseBound(v);
    if (parsed != model.fMaxPlayers) {
      _lastModelMax = parsed;
      model.setFilters(maxPlayers: parsed, clearMaxPlayers: parsed == null);
    }
  }

  void cancelPending() {
    _minTimer?.cancel();
    _minTimer = null;
    _maxTimer?.cancel();
    _maxTimer = null;
  }

  /// Commits any pending debounced Min/Max edits safely (post-frame if tree is locked).
  void flush() {
    final pendingMin = _minTimer != null;
    final pendingMax = _maxTimer != null;
    cancelPending();
    if (!pendingMin && !pendingMax) {
      return;
    }
    final nextMin = pendingMin ? parseBound(min.text) : model.fMinPlayers;
    final nextMax = pendingMax ? parseBound(max.text) : model.fMaxPlayers;
    final minDiffers = pendingMin && nextMin != model.fMinPlayers;
    final maxDiffers = pendingMax && nextMax != model.fMaxPlayers;
    if (!minDiffers && !maxDiffers) {
      return;
    }
    final clears = model.filterClears;
    final game = model.game;
    final tab = model.tab;
    final oldMin = model.fMinPlayers;
    final oldMax = model.fMaxPlayers;
    void commit() {
      if (model.isDisposed || model.filterClears != clears || model.game != game || model.tab != tab) {
        return;
      }
      final applyMin = minDiffers && model.fMinPlayers == oldMin;
      final applyMax = maxDiffers && model.fMaxPlayers == oldMax;
      if (!applyMin && !applyMax) {
        return;
      }
      if (applyMin) {
        _lastModelMin = nextMin;
      }
      if (applyMax) {
        _lastModelMax = nextMax;
      }
      model.setFilters(
        minPlayers: applyMin ? nextMin : null,
        maxPlayers: applyMax ? nextMax : null,
        clearMinPlayers: applyMin && nextMin == null,
        clearMaxPlayers: applyMax && nextMax == null,
      );
    }

    if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      commit();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => commit());
    }
  }

  void _sync() {
    final cleared = _clears != model.filterClears;
    _clears = model.filterClears;
    if (cleared || _lastModelMin != model.fMinPlayers) {
      _lastModelMin = model.fMinPlayers;
      _minTimer?.cancel();
      _minTimer = null;
      _put(min, _formatBound(model.fMinPlayers));
    }
    if (cleared || _lastModelMax != model.fMaxPlayers) {
      _lastModelMax = model.fMaxPlayers;
      _maxTimer?.cancel();
      _maxTimer = null;
      _put(max, _formatBound(model.fMaxPlayers));
    }
  }

  static void _put(TextEditingController ctl, String text) {
    if (ctl.text != text) {
      ctl.text = text;
    }
  }

  void dispose() {
    if (!model.isDisposed) {
      model.removeListener(_sync);
    }
    cancelPending();
    min.dispose();
    max.dispose();
  }
}

/// Inline split `[ Min | Max ]` numeric range control inside one shared bordered frame.
class PlayersRangeField extends StatefulWidget {
  const PlayersRangeField({
    super.key,
    required this.range,
    this.width,
    this.heightPx,
    this.minKey,
    this.maxKey,
  });

  final PlayersRangeController range;

  /// Width in design px (null stretches to available width on Mobile).
  final double? width;

  /// Explicit logical height (20 Modern default, 22 Classic 2003, 40 Mobile).
  final double? heightPx;

  final Key? minKey;
  final Key? maxKey;

  @override
  State<PlayersRangeField> createState() => _PlayersRangeFieldState();
}

class _PlayersRangeFieldState extends State<PlayersRangeField> {
  final FocusNode _minFocus = FocusNode(debugLabel: 'players-min');
  final FocusNode _maxFocus = FocusNode(debugLabel: 'players-max');
  bool _hover = false;

  bool get _hasFocus => _minFocus.hasFocus || _maxFocus.hasFocus;

  @override
  void initState() {
    super.initState();
    _minFocus.addListener(_redraw);
    _maxFocus.addListener(_redraw);
    widget.range.min.addListener(_redraw);
    widget.range.max.addListener(_redraw);
  }

  @override
  void didUpdateWidget(PlayersRangeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.range, widget.range)) {
      oldWidget.range.min.removeListener(_redraw);
      oldWidget.range.max.removeListener(_redraw);
      widget.range.min.addListener(_redraw);
      widget.range.max.addListener(_redraw);
    }
  }

  void _redraw() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _minFocus.removeListener(_redraw);
    _maxFocus.removeListener(_redraw);
    widget.range.min.removeListener(_redraw);
    widget.range.max.removeListener(_redraw);
    _minFocus.dispose();
    _maxFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final px = isPx2003(context);
    final s3 = px ? S3.of(context) : null;
    final inverted = widget.range.isInverted;
    final h = widget.heightPx ?? (px ? 22.0 : m.heightField);
    final innerH = (h - 2.0).clamp(12.0, double.infinity);

    final BoxDecoration deco;
    final Color dividerColor;
    if (px) {
      final tl = inverted ? c.danger : s3!.dark;
      final br = inverted ? c.danger : s3!.light;
      deco = BoxDecoration(
        color: s3!.list,
        border: Border(
          top: BorderSide(color: tl),
          left: BorderSide(color: tl),
          right: BorderSide(color: br),
          bottom: BorderSide(color: br),
        ),
      );
      dividerColor = inverted ? c.danger : s3.dark;
    } else if (c.isBevel3d) {
      deco = BoxDecoration(
        color: c.input,
        border: inverted
            ? Border.all(color: c.danger)
            : (_hasFocus ? Border.all(color: c.inputBorderFocus) : c.bevelBorder(raised: false)),
      );
      dividerColor = inverted ? c.danger : c.separator;
    } else {
      final border = inverted
          ? c.danger
          : (_hasFocus
              ? (c.inputBorderFocus.a > 0 ? c.inputBorderFocus : c.focus)
              : (_hover ? c.inputBorderHover : (c.isWireframe1px ? c.edge : (c.inputBorder.a > 0 ? c.inputBorder : c.separator))));
      deco = c.themedBox(
        color: c.input,
        radius: m.radiusField,
        borderColor: border,
        raised: false,
      );
      dividerColor = inverted ? c.danger : c.separator;
    }

    final frame = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        width: widget.width == null ? null : m.px(widget.width!),
        height: h,
        decoration: deco,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: SkinField(
                key: widget.minKey ?? const ValueKey<String>('players-min'),
                controller: widget.range.min,
                focusNode: _minFocus,
                placeholder: 'Min',
                digitsOnly: true,
                maxLength: 3,
                heightPx: innerH,
                frameless: true,
                textAlign: TextAlign.center,
                onChanged: widget.range.typeMin,
                onSubmitted: widget.range.submitMin,
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(vertical: px ? 3.0 : (h >= 32 ? 6.0 : 3.0)),
              child: SizedBox(width: 1, child: ColoredBox(color: dividerColor)),
            ),
            Expanded(
              child: SkinField(
                key: widget.maxKey ?? const ValueKey<String>('players-max'),
                controller: widget.range.max,
                focusNode: _maxFocus,
                placeholder: 'Max',
                digitsOnly: true,
                maxLength: 3,
                heightPx: innerH,
                frameless: true,
                textAlign: TextAlign.center,
                onChanged: widget.range.typeMax,
                onSubmitted: widget.range.submitMax,
              ),
            ),
          ],
        ),
      ),
    );

    return HoverTip(
      message: () => widget.range.isInverted ? 'Min cannot be greater than Max' : null,
      child: frame,
    );
  }
}
