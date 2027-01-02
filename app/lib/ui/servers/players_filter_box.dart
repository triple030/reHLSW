import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/servers_model.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../classic/px2003.dart' show S3;
import '../classic/px2003_menu.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/report_size.dart';
import '../window/native_popup.dart';
import 'bottom_parts.dart' show SmallButton;
import 'filter_typing.dart';

/// Compact closed-trigger summary for [ServersModel.fMinPlayers] / [ServersModel.fMaxPlayers].
({String text, bool raw}) playersFilterSummary(int? min, int? max) {
  if (min == null && max == null) {
    return (text: 'All', raw: false);
  }
  if (min != null && max != null) {
    return (text: min == max ? '$min' : '$min-$max', raw: true);
  }
  if (min != null) {
    return (text: '$min+', raw: true);
  }
  return (text: max == 0 ? '0' : '<= $max', raw: true);
}

/// Direct one-click player range presets shown in the popover and mobile filter sheet.
const List<({String label, int? min, int? max})> playersFilterPresets = <({String label, int? min, int? max})>[
  (label: 'All', min: null, max: null),
  (label: '1+', min: 1, max: null),
  (label: '4+', min: 4, max: null),
  (label: '8+', min: 8, max: null),
  (label: '4-16', min: 4, max: 16),
  (label: '8-24', min: 8, max: 24),
];

/// Debounced Min/Max text controller synced with [ServersModel], shared by [PlayersFilterBox] and [MobileFilterSheet].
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

  bool get hasAnyInput =>
      model.fMinPlayers != null || model.fMaxPlayers != null || min.text.trim().isNotEmpty || max.text.trim().isNotEmpty;

  void typeMin(String v) {
    _minTimer?.cancel();
    if (v.isEmpty || !_waits) {
      submitMin(v);
    } else {
      _minTimer = Timer(FilterTyping.rest, () => submitMin(v));
    }
  }

  void typeMax(String v) {
    _maxTimer?.cancel();
    if (v.isEmpty || !_waits) {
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

  /// Cancels pending typing timers and applies both bounds in a single model update.
  void applyPreset(int? minVal, int? maxVal) {
    cancelPending();
    _lastModelMin = minVal;
    _lastModelMax = maxVal;
    _put(min, _formatBound(minVal));
    _put(max, _formatBound(maxVal));
    if (model.fMinPlayers != minVal || model.fMaxPlayers != maxVal) {
      model.setFilters(
        minPlayers: minVal,
        maxPlayers: maxVal,
        clearMinPlayers: minVal == null,
        clearMaxPlayers: maxVal == null,
      );
    }
  }

  /// Cancels pending typing timers and clears both bounds.
  void clear() => applyPreset(null, null);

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
    model.removeListener(_sync);
    cancelPending();
    min.dispose();
    max.dispose();
  }
}

/// Clickable single-control Players min/max dropdown with monochrome presets and numeric bounds popover.
class PlayersFilterBox extends StatefulWidget {
  const PlayersFilterBox({
    super.key,
    required this.model,
    required this.width,
    this.above = true,
  });

  final ServersModel model;
  final double width;
  final bool above;

  @override
  State<PlayersFilterBox> createState() => _PlayersFilterBoxState();
}

class _PlayersFilterBoxState extends State<PlayersFilterBox> {
  final GlobalKey _box = GlobalKey();
  OverlayEntry? _popup;
  OverlayState? _overlay;
  OpenPopupHandle? _handle;
  PlayersRangeController? _range;
  FocusNode? _restoreFocusNode;

  bool _open = false;
  bool _openedNative = false;
  int _openSeq = 0;
  int? _nativeGen;
  double _nativeW = 192;
  double _nativeH = 260;
  bool _nativeRevealed = false;
  bool _nativeRevealPending = false;
  final ValueNotifier<double> _nativeMaxH = ValueNotifier<double>(420);

  @override
  void didUpdateWidget(PlayersFilterBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.model, widget.model) && _open) {
      _close();
    }
  }

  @override
  void dispose() {
    _close(disposing: true);
    _nativeMaxH.dispose();
    super.dispose();
  }

  void _close({
    bool fromNativeDismiss = false,
    bool dismissedOutside = false,
    bool disposing = false,
    bool flushEdits = true,
    bool restoreFocus = false,
  }) {
    final e = _popup;
    final o = _overlay;
    final wasOpen = _open || e != null;
    final wasNative = _openedNative;
    final gen = _nativeGen;
    final range = _range;
    final prevFocus = _restoreFocusNode;
    _openSeq++;
    _popup = null;
    _overlay = null;
    _open = false;
    _openedNative = false;
    _nativeGen = null;
    _nativeRevealed = false;
    _nativeRevealPending = false;
    _range = null;
    _restoreFocusNode = null;
    _handle?.forget(dismissedOutside: dismissedOutside);
    _handle = null;
    if (range != null) {
      if (flushEdits) {
        range.flush();
      } else {
        range.cancelPending();
      }
      range.dispose();
    }
    if (e != null && o != null && o.mounted) {
      e.remove();
      e.dispose();
    }
    if (wasNative && !fromNativeDismiss) {
      unawaited(NativePopup.instance.hide(0, generation: gen));
    }
    if (restoreFocus && !disposing && mounted && prevFocus != null && prevFocus.canRequestFocus) {
      prevFocus.requestFocus();
    }
    if (!disposing && wasOpen && mounted) {
      setState(() {});
    }
  }

  void _onNativeSize(Size measured, int gen, int seq) {
    if (!mounted || !_open || _openSeq != seq || _nativeGen != gen) {
      return;
    }
    final h = measured.height.ceilToDouble();
    if (h <= 0) {
      return;
    }
    if (!_nativeRevealed) {
      if (_nativeRevealPending) {
        return;
      }
      _nativeRevealPending = true;
      if ((h - _nativeH).abs() > 1) {
        _nativeH = h;
        unawaited(_resizeAndRevealNative(_nativeW, h, gen, seq));
      } else {
        _scheduleRevealNative(gen, seq);
      }
      return;
    }
    if ((h - _nativeH).abs() > 1) {
      _nativeH = h;
      unawaited(_resizeNative(_nativeW, h, gen, seq));
    }
  }

  Future<void> _resizeNative(double w, double h, int gen, int seq) async {
    final res = await NativePopup.instance.resize(0, width: w, height: h, generation: gen);
    if (!mounted || !_open || _openSeq != seq || _nativeGen != gen || res == null) {
      return;
    }
    if (res.maxHeight > 0 && res.maxHeight < h - 1 && (res.maxHeight - _nativeMaxH.value).abs() > 1) {
      _nativeMaxH.value = res.maxHeight;
    }
  }

  Future<void> _resizeAndRevealNative(double w, double h, int gen, int seq) async {
    await _resizeNative(w, h, gen, seq);
    if (!mounted || !_open || _openSeq != seq || _nativeGen != gen) {
      return;
    }
    _scheduleRevealNative(gen, seq);
  }

  void _scheduleRevealNative(int gen, int seq) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_open || _openSeq != seq || _nativeGen != gen || _nativeRevealed) {
        return;
      }
      _nativeRevealed = true;
      unawaited(NativePopup.instance.reveal(0, generation: gen));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _openPopover() {
    if (_open || _popup != null) {
      _close(restoreFocus: true);
      return;
    }
    if (OpenPopups.consumeToggleGuard(this)) {
      return;
    }
    final box = _box.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return;
    }
    _restoreFocusNode = FocusManager.instance.primaryFocus;
    _range = PlayersRangeController(widget.model);
    if (!PopupOverlayScope.isPresent(context) && NativePopup.instance.supported) {
      _openNative(box);
      return;
    }
    _openOverlay(box);
  }

  void _openNative(RenderBox box) {
    final ownerViewId = View.maybeOf(context)?.viewId ?? 0;
    final metrics = RehlswTheme.metricsOf(context);
    final px = isPx2003(context);
    final margins = px ? EdgeInsets.zero : const EdgeInsets.fromLTRB(18, 12, 18, 22);
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final width = math.max(px ? 188.0 : metrics.px(188), box.size.width);
    final estH = px ? 240.0 : metrics.px(260);
    final seq = ++_openSeq;
    final range = _range!;

    _open = true;
    _openedNative = false;
    _nativeGen = null;
    _nativeW = width;
    _nativeH = estH;
    _nativeRevealed = false;
    _nativeRevealPending = false;
    _nativeMaxH.value = px ? 440.0 : metrics.px(440);
    _handle = OpenPopups.addHandle(ownerViewId, _close, openerToken: this, isNative: true);
    if (mounted) {
      setState(() {});
    }

    unawaited(() async {
      final result = await NativePopup.instance.open(
        slot: 0,
        ownerViewId: ownerViewId,
        parentSlot: -1,
        anchor: anchor,
        width: width,
        height: estH,
        margins: margins,
        preferAbove: widget.above,
        isSubmenu: false,
        focusable: true,
        builder: (popupCtx) {
          final slotState = NativePopup.instance.stateForSlot(0);
          final gen = slotState?.generation ?? 0;
          return OpenerTheme(
            from: context,
            child: Builder(
              builder: (ctx) => DefaultTextStyle(
                style: RehlswTheme.textOf(ctx).body.copyWith(color: RehlswTheme.of(ctx).text),
                child: Padding(
                  padding: margins,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ValueListenableBuilder<double>(
                      valueListenable: _nativeMaxH,
                      builder: (ctx, maxH, _) => OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: width,
                        maxWidth: width,
                        minHeight: 0,
                        maxHeight: maxH,
                        child: ReportSize(
                          onSize: (s) => _onNativeSize(s, gen, seq),
                          child: _PlayersPopoverBody(
                            model: widget.model,
                            range: range,
                            maxHeight: maxH,
                            onPreset: (minVal, maxVal) {
                              range.applyPreset(minVal, maxVal);
                              _close(flushEdits: false, restoreFocus: true);
                            },
                            onClear: () {
                              range.clear();
                              _close(flushEdits: false, restoreFocus: true);
                            },
                            onSubmitAndClose: () => _close(flushEdits: true, restoreFocus: true),
                            onEscape: () => _close(flushEdits: true, restoreFocus: true),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        onDismiss: () {
          if (_open && _openSeq == seq) {
            _close(fromNativeDismiss: true, dismissedOutside: true);
          }
        },
      );
      if (!_open || _openSeq != seq) {
        if (result != null && !result.superseded) {
          unawaited(NativePopup.instance.hide(0, generation: result.generation));
        }
        return;
      }
      if (result != null && result.superseded) {
        _close(fromNativeDismiss: true);
        return;
      }
      if (result == null) {
        _open = false;
        _handle?.forget();
        _handle = null;
        if (mounted) {
          final b = _box.currentContext?.findRenderObject() as RenderBox?;
          if (b != null && b.hasSize && _range != null) {
            _openOverlay(b);
            return;
          }
        }
        _range?.dispose();
        _range = null;
        if (mounted) {
          setState(() {});
        }
        return;
      }
      _openedNative = true;
      _nativeGen = result.generation;
      _handle?.addView(result.viewId);
      if (result.maxHeight > 0 && result.maxHeight < _nativeMaxH.value) {
        _nativeMaxH.value = result.maxHeight;
      }
    }());
  }

  void _openOverlay(RenderBox box) {
    final overlay = popupOverlayOf(context);
    final ob = overlay.context.findRenderObject() as RenderBox?;
    if (ob == null || !ob.hasSize) {
      _range?.dispose();
      _range = null;
      return;
    }
    final metrics = RehlswTheme.metricsOf(context);
    final px = isPx2003(context);
    final edge = metrics.px(4);
    final topLeft = ob.globalToLocal(box.localToGlobal(Offset.zero));
    final bottomRight = ob.globalToLocal(box.localToGlobal(Offset(box.size.width, box.size.height)));
    final desiredW = math.max(px ? 188.0 : metrics.px(188), box.size.width);
    final width = math.min(desiredW, math.max(0.0, ob.size.width - 2 * edge));
    final left = math.max(edge, math.min(topLeft.dx, ob.size.width - width - edge));
    final roomAbove = math.max(0.0, topLeft.dy - edge - 2);
    final roomBelow = math.max(0.0, ob.size.height - bottomRight.dy - edge - 2);
    final placeAbove = widget.above && (roomAbove >= metrics.px(120) || roomAbove >= roomBelow);
    final maxHeight = math.max(0.0, math.min(placeAbove ? roomAbove : roomBelow, ob.size.height - 2 * edge));
    final range = _range!;

    final e = OverlayEntry(
      builder: (_) => OpenerTheme(
        from: context,
        child: Builder(
          builder: (ctx) => DefaultTextStyle(
            style: RehlswTheme.textOf(ctx).body.copyWith(color: RehlswTheme.of(ctx).text),
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (_) => _close(),
                    onSecondaryTapDown: (_) => _close(),
                  ),
                ),
                if (placeAbove)
                  Positioned(
                    left: left,
                    bottom: math.max(edge, ob.size.height - topLeft.dy + 2),
                    width: width,
                    child: _PlayersPopoverBody(
                      model: widget.model,
                      range: range,
                      maxHeight: maxHeight,
                      onPreset: (minVal, maxVal) {
                        range.applyPreset(minVal, maxVal);
                        _close(flushEdits: false, restoreFocus: true);
                      },
                      onClear: () {
                        range.clear();
                        _close(flushEdits: false, restoreFocus: true);
                      },
                      onSubmitAndClose: () => _close(flushEdits: true, restoreFocus: true),
                      onEscape: () => _close(flushEdits: true, restoreFocus: true),
                    ),
                  )
                else
                  Positioned(
                    left: left,
                    top: math.min(bottomRight.dy + 2, math.max(edge, ob.size.height - maxHeight - edge)),
                    width: width,
                    child: _PlayersPopoverBody(
                      model: widget.model,
                      range: range,
                      maxHeight: maxHeight,
                      onPreset: (minVal, maxVal) {
                        range.applyPreset(minVal, maxVal);
                        _close(flushEdits: false, restoreFocus: true);
                      },
                      onClear: () {
                        range.clear();
                        _close(flushEdits: false, restoreFocus: true);
                      },
                      onSubmitAndClose: () => _close(flushEdits: true, restoreFocus: true),
                      onEscape: () => _close(flushEdits: true, restoreFocus: true),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    _open = true;
    _overlay = overlay;
    _popup = e;
    _handle = OpenPopups.addHandle(View.maybeOf(context)?.viewId ?? 0, _close, openerToken: this);
    overlay.insert(e);
  }

  @override
  Widget build(BuildContext context) {
    final summary = playersFilterSummary(widget.model.fMinPlayers, widget.model.fMaxPlayers);
    return ComboBox(
      summary.text,
      key: _box,
      width: widget.width,
      raw: summary.raw,
      onTap: _openPopover,
    );
  }
}

class _PlayersPopoverBody extends StatelessWidget {
  const _PlayersPopoverBody({
    required this.model,
    required this.range,
    required this.maxHeight,
    required this.onPreset,
    required this.onClear,
    required this.onSubmitAndClose,
    required this.onEscape,
  });

  final ServersModel model;
  final PlayersRangeController range;
  final double maxHeight;
  final void Function(int? min, int? max) onPreset;
  final VoidCallback onClear;
  final VoidCallback onSubmitAndClose;
  final VoidCallback onEscape;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final px = isPx2003(context);
    final listenable = Listenable.merge(<Listenable>[model, range.min, range.max]);

    final scrollContent = SingleChildScrollView(
      child: ListenableBuilder(
        listenable: listenable,
        builder: (context, _) {
          final curMin = model.fMinPlayers;
          final curMax = model.fMaxPlayers;
          final canClear = range.hasAnyInput;
          final s3 = px ? S3.of(context) : null;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (final p in playersFilterPresets)
                _PresetRow(
                  key: ValueKey<String>('players-preset:${p.label}'),
                  label: p.label,
                  raw: p.min != null || p.max != null,
                  selected: curMin == p.min && curMax == p.max,
                  px2003: px,
                  onTap: () => onPreset(p.min, p.max),
                ),
              if (px)
                const Menu2003Separator()
              else
                Padding(
                  padding: EdgeInsets.symmetric(vertical: m.px(4)),
                  child: ColoredBox(color: c.separator, child: const SizedBox(height: 1)),
                ),
              Padding(
                padding: px
                    ? const EdgeInsets.fromLTRB(8, 4, 8, 5)
                    : EdgeInsets.fromLTRB(m.px(8), m.px(2), m.px(8), m.px(6)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Label('Min', style: t.secondary, color: s3?.dim ?? c.textSecondary),
                              SizedBox(height: px ? 2 : m.px(3)),
                              SkinField(
                                key: const ValueKey<String>('filter:players-min'),
                                controller: range.min,
                                placeholder: 'any',
                                digitsOnly: true,
                                maxLength: 3,
                                onChanged: range.typeMin,
                                onSubmitted: (v) {
                                  range.submitMin(v);
                                  onSubmitAndClose();
                                },
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: px ? 6 : m.px(8)),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Label('Max', style: t.secondary, color: s3?.dim ?? c.textSecondary),
                              SizedBox(height: px ? 2 : m.px(3)),
                              SkinField(
                                key: const ValueKey<String>('filter:players-max'),
                                controller: range.max,
                                placeholder: 'any',
                                digitsOnly: true,
                                maxLength: 3,
                                onChanged: range.typeMax,
                                onSubmitted: (v) {
                                  range.submitMax(v);
                                  onSubmitAndClose();
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: px ? 6 : m.px(6)),
                    Align(
                      alignment: Alignment.centerRight,
                      child: SmallButton(
                        'Clear',
                        key: const ValueKey<String>('filter:players-clear'),
                        onTap: canClear ? onClear : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );

    final Widget frame;
    if (px) {
      frame = Menu2003Box(
        key: const ValueKey<String>('filter:players-popover'),
        child: scrollContent,
      );
    } else {
      final BoxDecoration deco;
      if (c.isBevel3d) {
        deco = BoxDecoration(
          color: c.menu,
          border: c.bevelBorder(raised: true),
          boxShadow: menuShadows(c),
        );
      } else if (c.isWireframe1px) {
        deco = BoxDecoration(
          color: c.menu,
          border: Border.all(color: c.edge),
          boxShadow: menuShadows(c),
        );
      } else {
        deco = BoxDecoration(
          color: c.menu,
          borderRadius: BorderRadius.circular(m.radiusMenu),
          border: Border.all(color: c.menuBorder),
          boxShadow: menuShadows(c),
        );
      }
      frame = Container(
        key: const ValueKey<String>('filter:players-popover'),
        padding: EdgeInsets.symmetric(vertical: m.px(4)),
        decoration: deco,
        child: scrollContent,
      );
    }

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              onEscape();
              return null;
            },
          ),
        },
        child: FocusScope(
          autofocus: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: frame,
          ),
        ),
      ),
    );
  }
}

class _PresetRow extends StatelessWidget {
  const _PresetRow({
    super.key,
    required this.label,
    required this.raw,
    required this.selected,
    required this.px2003,
    required this.onTap,
  });

  final String label;
  final bool raw;
  final bool selected;
  final bool px2003;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (px2003) {
      return Interactive(
        onTap: onTap,
        builder: (context, s) => Menu2003Row(
          entry: MenuEntry(label, checked: selected, selected: selected, raw: raw),
          hot: s != Pointer.rest,
          pressed: s == Pointer.pressed,
          textX: 22,
        ),
      );
    }
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Interactive(
      onTap: onTap,
      builder: (context, s) {
        final bg = switch (s) {
          Pointer.pressed => c.selection,
          Pointer.hover => c.hover,
          Pointer.rest => selected ? c.selection : null,
        };
        final fg = (s == Pointer.pressed || (s == Pointer.rest && selected)) ? c.onSelection : c.text;
        return Container(
          height: m.heightMenuRow,
          margin: EdgeInsets.symmetric(horizontal: m.px(4)),
          padding: EdgeInsets.symmetric(horizontal: m.px(6)),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: c.hasSharpCorners ? null : BorderRadius.circular(m.radiusButton),
          ),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: m.px(16),
                child: selected ? Center(child: SkinIcon(RehlswIcon.check, color: fg, size: m.px(14))) : null,
              ),
              SizedBox(width: m.px(6)),
              Expanded(child: Label(label, style: t.body, color: fg, raw: raw, ellipsis: true)),
            ],
          ),
        );
      },
    );
  }
}
