import 'dart:async';
import 'dart:ui' show FlutterView, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'host_platform.dart' if (dart.library.io) 'host_platform_io.dart' as host_platform;
import 'native_window.dart';

/// Placement result returned by the native runner when opening a popup slot.
class PopupOpenResult {
  const PopupOpenResult({
    required this.viewId,
    required this.maxHeight,
    required this.flippedAbove,
    required this.flippedLeft,
    required this.generation,
    this.superseded = false,
  });

  /// Returned when a newer open, hide, or runner dismissal superseded this request while in flight.
  const PopupOpenResult.superseded()
    : viewId = 0,
      maxHeight = 0,
      flippedAbove = false,
      flippedLeft = false,
      generation = 0,
      superseded = true;

  final int viewId;
  final double maxHeight;
  final bool flippedAbove;
  final bool flippedLeft;
  final int generation;
  final bool superseded;
}

/// Placement result returned by the native runner when resizing an open popup slot.
class PopupResizeResult {
  const PopupResizeResult({
    required this.maxHeight,
    required this.flippedAbove,
    required this.flippedLeft,
  });

  final double maxHeight;
  final bool flippedAbove;
  final bool flippedLeft;
}

/// Live state for one pooled native popup slot (`0` = main popup, `1` = submenu).
class PopupSlotState {
  PopupSlotState({
    required this.slot,
    required this.viewId,
    required this.ownerViewId,
    required this.parentSlot,
    required this.focusable,
    required this.maxHeight,
    required this.generation,
    this.builder,
    this.onDismiss,
    this.active = true,
  });

  final int slot;
  int viewId;
  int ownerViewId;
  int parentSlot;
  bool focusable;
  double maxHeight;
  int generation;
  WidgetBuilder? builder;
  VoidCallback? onDismiss;
  bool active;
}

/// Manages pooled native OS popup windows (`WS_POPUP` on Windows, `GTK_WINDOW_POPUP` on Linux)
/// over the `"rehlsw/popup"` platform channel so menus, dropdowns, and pickers can extend beyond
/// the owner window frame. Falls back cleanly to in-window `Overlay` when unsupported or unavailable.
class NativePopup extends ChangeNotifier {
  NativePopup._() {
    if (!kIsWeb) {
      channel.setMethodCallHandler(_handleCall);
    }
  }

  static final NativePopup instance = NativePopup._();

  /// Platform channel shared with the Windows and Linux runners.
  static const MethodChannel channel = MethodChannel('rehlsw/popup');

  /// False in check runs (`--shot`, `--perf`, `--offscreen`) so menus stay in-window for captures.
  static bool enabled = true;

  /// Tests: override [supported] without a native desktop engine.
  @visibleForTesting
  static bool? debugSupported;

  final List<PopupSlotState?> _slots = List<PopupSlotState?>.filled(2, null);
  final List<int> _latestGen = <int>[0, 0];
  final Map<int, int> _viewToSlot = <int, int>{};
  int _gen = 0;
  int _openingCount = 0;
  bool _channelMissing = false;

  /// Reason string sent with the most recent runner-initiated `dismissed` callback.
  String lastDismissReason = '';

  /// True when the host runner supports native OS popup windows.
  bool get supported {
    if (debugSupported != null) {
      return debugSupported!;
    }
    return !kIsWeb &&
        !host_platform.isFlutterTest &&
        !_channelMissing &&
        enabled &&
        NativeWindow.hasChannel &&
        NativeWindow.instance.composited.value &&
        NativeWindow.canOpenFurther;
  }

  /// True while an `openPopup` call is awaiting the runner (guards newly created popup views).
  bool get isOpening => _openingCount > 0;

  /// Slot index (`0` or `1`) owning [viewId], or null if [viewId] is not a popup view.
  int? slotForView(int viewId) => _viewToSlot[viewId];

  /// Current state for [slot] (`0` or `1`), or null if never opened.
  PopupSlotState? stateForSlot(int slot) => (slot >= 0 && slot < _slots.length) ? _slots[slot] : null;

  /// Whether [slot] is currently open.
  bool isActive(int slot) => stateForSlot(slot)?.active == true;

  /// View IDs of all currently active popup slots.
  Set<int> get activeViewIds => <int>{
    for (final s in _slots)
      if (s != null && s.active && s.viewId > 0) s.viewId,
  };

  Future<Object?> _call(String method, [Object? args]) async {
    if (kIsWeb) {
      return null;
    }
    try {
      return await channel.invokeMethod<Object?>(method, args);
    } on MissingPluginException {
      if (debugSupported == null) {
        _channelMissing = true;
      }
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<Object?> _handleCall(MethodCall call) async {
    if (call.method == 'dismissed') {
      var slot = -1;
      var reason = '';
      final args = call.arguments;
      if (args is Map) {
        final s = args['slot'];
        if (s is num) {
          slot = s.toInt();
        }
        final r = args['reason'];
        if (r is String) {
          reason = r;
        }
      }
      handleDismissed(slot, reason: reason);
    }
    return null;
  }

  /// Processes a runner-initiated dismissal (`slot: -1` dismisses all; `0` dismisses slot 0 and child slot 1).
  @visibleForTesting
  void handleDismissed(int slot, {String reason = ''}) {
    lastDismissReason = reason;
    final callbacks = <VoidCallback>[];
    void clearSlot(int idx) {
      _latestGen[idx] = ++_gen;
      final s = _slots[idx];
      if (s == null || !s.active) {
        return;
      }
      final cb = s.onDismiss;
      s
        ..active = false
        ..builder = null
        ..onDismiss = null;
      if (cb != null) {
        callbacks.add(cb);
      }
    }

    if (slot < 0) {
      clearSlot(1);
      clearSlot(0);
    } else if (slot == 0) {
      if (_slots[1] == null || (_slots[1]!.active && _slots[1]!.parentSlot == 0)) {
        clearSlot(1);
      }
      clearSlot(0);
    } else if (slot == 1) {
      clearSlot(1);
    }

    if (callbacks.isNotEmpty) {
      notifyListeners();
      for (final cb in callbacks) {
        cb();
      }
    }
  }

  /// Opens a native popup window in [slot] (`0` = main, `1` = submenu).
  /// Returns null when native popups are unavailable so callers fall back to in-window `Overlay`.
  Future<PopupOpenResult?> open({
    required int slot,
    required int ownerViewId,
    int parentSlot = -1,
    required Rect anchor,
    required double width,
    required double height,
    EdgeInsets margins = EdgeInsets.zero,
    bool preferAbove = false,
    bool isSubmenu = false,
    bool focusable = false,
    required WidgetBuilder builder,
    required VoidCallback onDismiss,
  }) async {
    if (slot < 0 || slot >= _slots.length || !supported) {
      return null;
    }
    final gen = ++_gen;
    _latestGen[slot] = gen;
    final engine = PlatformDispatcher.instance.engineId;
    final args = <String, Object>{
      'slot': slot,
      'ownerViewId': ownerViewId,
      'parentSlot': parentSlot,
      'engine': ?engine,
      'anchorLeft': anchor.left,
      'anchorTop': anchor.top,
      'anchorRight': anchor.right,
      'anchorBottom': anchor.bottom,
      'width': width,
      'height': height,
      'marginLeft': margins.left,
      'marginTop': margins.top,
      'marginRight': margins.right,
      'marginBottom': margins.bottom,
      'preferAbove': preferAbove,
      'isSubmenu': isSubmenu,
      'focusable': focusable,
    };

    _openingCount++;
    Object? raw;
    try {
      raw = await _call('openPopup', args);
    } finally {
      _openingCount--;
    }

    // A newer open, hide, or runner dismissal superseded this request while it was in flight.
    if (_latestGen[slot] != gen) {
      notifyListeners();
      return const PopupOpenResult.superseded();
    }

    if (raw is! Map) {
      if (_openingCount == 0) {
        notifyListeners();
      }
      return null;
    }
    final rawViewId = raw['viewId'];
    if (rawViewId is! num || rawViewId.toInt() <= 0) {
      if (_openingCount == 0) {
        notifyListeners();
      }
      return null;
    }
    final viewId = rawViewId.toInt();

    _viewToSlot.removeWhere((_, s) => s == slot);
    _viewToSlot[viewId] = slot;

    final maxHeight = (raw['maxHeight'] as num?)?.toDouble() ?? height;
    final flippedAbove = raw['flippedAbove'] == true;
    final flippedLeft = raw['flippedLeft'] == true;

    _slots[slot] = PopupSlotState(
      slot: slot,
      viewId: viewId,
      ownerViewId: ownerViewId,
      parentSlot: parentSlot,
      focusable: focusable,
      maxHeight: maxHeight,
      generation: gen,
      builder: builder,
      onDismiss: onDismiss,
      active: true,
    );
    notifyListeners();

    return PopupOpenResult(
      viewId: viewId,
      maxHeight: maxHeight,
      flippedAbove: flippedAbove,
      flippedLeft: flippedLeft,
      generation: gen,
    );
  }

  /// Resizes an open popup slot to its measured logical content size (and optional updated anchor).
  Future<PopupResizeResult?> resize(
    int slot, {
    required double width,
    required double height,
    Rect? anchor,
    int? generation,
  }) async {
    if (slot < 0 || slot >= _slots.length) {
      return null;
    }
    final s = _slots[slot];
    if (s == null || !s.active || (generation != null && s.generation != generation)) {
      return null;
    }
    final args = <String, Object>{
      'slot': slot,
      'width': width,
      'height': height,
      if (anchor != null) ...<String, Object>{
        'anchorLeft': anchor.left,
        'anchorTop': anchor.top,
        'anchorRight': anchor.right,
        'anchorBottom': anchor.bottom,
      },
    };
    final raw = await _call('resizePopup', args);
    if (raw is! Map) {
      return null;
    }
    final maxHeight = (raw['maxHeight'] as num?)?.toDouble() ?? height;
    final flippedAbove = raw['flippedAbove'] == true;
    final flippedLeft = raw['flippedLeft'] == true;
    if (_slots[slot]?.generation == s.generation) {
      _slots[slot]!.maxHeight = maxHeight;
    }
    return PopupResizeResult(
      maxHeight: maxHeight,
      flippedAbove: flippedAbove,
      flippedLeft: flippedLeft,
    );
  }

  /// Uncloaks and reveals a prepared popup slot once its first frame is ready.
  Future<void> reveal(int slot, {int? generation}) async {
    if (slot < 0 || slot >= _slots.length) {
      return;
    }
    final s = _slots[slot];
    if (s == null || !s.active || (generation != null && s.generation != generation)) {
      return;
    }
    await _call('revealPopup', <String, Object>{'slot': slot});
  }

  /// Hides [slot] (`-1` hides all slots; `0` also hides child slot `1`) and clears its widget tree.
  Future<void> hide(int slot, {int? generation}) async {
    var changed = false;
    void clearSlot(int idx) {
      _latestGen[idx] = ++_gen;
      final s = _slots[idx];
      if (s != null && (s.active || s.builder != null || s.onDismiss != null)) {
        s
          ..active = false
          ..builder = null
          ..onDismiss = null;
        changed = true;
      }
    }

    if (slot < 0) {
      clearSlot(1);
      clearSlot(0);
    } else if (slot < _slots.length) {
      final cur = _slots[slot];
      if (generation != null && cur != null && cur.generation != generation) {
        return;
      }
      if (slot == 0 && _slots[1]?.active == true && _slots[1]?.parentSlot == 0) {
        clearSlot(1);
      }
      clearSlot(slot);
    } else {
      return;
    }

    if (changed) {
      notifyListeners();
    }
    await _call('hidePopup', <String, Object>{'slot': slot});
  }

  /// Builds the Flutter view widget for a pooled popup [FlutterView].
  /// Non-focusable popups mount in [RawView] with `FocusScope(canRequestFocus: false)` so Flutter
  /// never sends `requestViewFocusChange` to a `WS_EX_NOACTIVATE` window; focusable popups mount
  /// in a standard [View] so text fields receive OS keyboard input and IME normally.
  Widget buildView(FlutterView v) {
    final slot = _viewToSlot[v.viewId];
    final entry = slot == null ? null : _slots[slot];
    if (entry == null || !entry.active || entry.builder == null || entry.viewId != v.viewId) {
      return RawView(
        key: ValueKey<String>('popup-raw:${v.viewId}'),
        view: v,
        child: const SizedBox.shrink(),
      );
    }
    if (entry.focusable) {
      return View(
        key: ValueKey<String>('popup-view:${v.viewId}'),
        view: v,
        child: _FocusablePopupHost(slot: entry.slot, generation: entry.generation),
      );
    }
    final builder = entry.builder!;
    final gen = entry.generation;
    return RawView(
      key: ValueKey<String>('popup-raw:${v.viewId}'),
      view: v,
      child: MediaQuery.fromView(
        view: v,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ScrollConfiguration(
            behavior: const ScrollBehavior().copyWith(scrollbars: false),
            child: FocusScope(
              canRequestFocus: false,
              child: KeyedSubtree(
                key: ValueKey<int>(gen),
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Tests: resets all slots, view mappings, and overrides.
  @visibleForTesting
  void debugReset() {
    for (var i = 0; i < _slots.length; i++) {
      _slots[i] = null;
      _latestGen[i] = 0;
    }
    _viewToSlot.clear();
    _gen = 0;
    _openingCount = 0;
    _channelMissing = false;
    lastDismissReason = '';
    debugSupported = null;
    enabled = true;
    notifyListeners();
  }
}

/// Hosts a focusable popup's widget tree inside a standard [View] with text-editing shortcuts,
/// actions, localizations, and an [Overlay] so [EditableText] / `SkinField` works normally.
class _FocusablePopupHost extends StatefulWidget {
  const _FocusablePopupHost({required this.slot, required this.generation});

  final int slot;
  final int generation;

  @override
  State<_FocusablePopupHost> createState() => _FocusablePopupHostState();
}

class _FocusablePopupHostState extends State<_FocusablePopupHost> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (context) => ListenableBuilder(
      listenable: NativePopup.instance,
      builder: (context, _) {
        final s = NativePopup.instance.stateForSlot(widget.slot);
        if (s == null || !s.active || s.builder == null) {
          return const SizedBox.shrink();
        }
        return KeyedSubtree(
          key: ValueKey<int>(s.generation),
          child: Builder(builder: s.builder!),
        );
      },
    ),
  );

  @override
  void dispose() {
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: const ScrollBehavior().copyWith(scrollbars: false),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Localizations(
        locale: const Locale('en', 'US'),
        delegates: const <LocalizationsDelegate<dynamic>>[DefaultWidgetsLocalizations.delegate],
        child: DefaultTextEditingShortcuts(
          child: Shortcuts(
            shortcuts: WidgetsApp.defaultShortcuts,
            child: Actions(
              actions: WidgetsApp.defaultActions,
              child: Overlay(initialEntries: <OverlayEntry>[_entry]),
            ),
          ),
        ),
      ),
    ),
  );
}
