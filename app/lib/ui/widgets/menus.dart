import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/gestures.dart' show GestureBinding, PointerDownEvent, PointerEvent, PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../core/letter_jump.dart';
import '../../core/mono.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../classic/px2003_menu.dart';
import '../window/native_popup.dart';
import 'controls.dart';
import 'kit_box.dart';
import 'paint.dart';
import 'report_size.dart';
import 'scroll_lane.dart';

export '../../core/letter_jump.dart';

/// One entry of a popup menu; [label] null is a separator.
class MenuEntry {
  const MenuEntry(
    this.label, {
    this.onTap,
    this.enabled = true,
    this.submenu,
    this.icon,
    this.selected = false,
    this.checked,
    this.key,
    this.shortcut,
    this.heading = false,
    this.trailing,
    this.dim = false,
    this.onSecondary,
    this.indent = 0,
    this.raw = false,
  });
  const MenuEntry.separator()
    : label = null,
      onTap = null,
      enabled = false,
      submenu = null,
      icon = null,
      selected = false,
      checked = null,
      key = null,
      shortcut = null,
      heading = false,
      trailing = null,
      dim = false,
      onSecondary = null,
      indent = 0,
      raw = false;

  /// Right click on the entry: the menu closes, then this runs with the global position (game menu of the game popup).
  final void Function(Offset at)? onSecondary;

  /// Right end widget (the filled star of a pinned game in the footer picker, 05 L28).
  final Widget? trailing;

  /// Pixels the entry stands in from the others (a mod under its game).
  final double indent;

  /// A choice shown dim (a game that is not installed).
  final bool dim;

  /// Shown right aligned and dim ("Ctrl+-").
  final String? shortcut;

  /// A section label: dim, not a choice ("Manual").
  final bool heading;

  /// A check entry (MenuItem Checked=Yes: check at 10, label at 32); null: a plain entry. In a menu with check entries
  /// every label starts at 32.
  final bool? checked;

  /// Key of the row (tests).
  final Key? key;

  final String? label;
  final VoidCallback? onTap;
  final bool enabled;
  final List<MenuEntry>? submenu;

  /// Leading widget (game icon of the game popup).
  final Widget? icon;
  final bool selected;

  /// The label is foreign data (a server, a player): never translated (13 S65).
  final bool raw;
}

/// Check runs (`--shot`): every menu shown, one line each: view, window rect, panel rect (view px), entries ("-" a
/// separator, "~" disabled, "[x]" checked, "[ ]" unchecked, ">" a submenu). Written next to the shot as OUT.menus.txt.
abstract final class MenuShots {
  static bool on = false;
  static final Map<Object, String> _lines = <Object, String>{};
  static String get text => _lines.values.join('\n');

  static String entries(List<MenuEntry> l) => <String>[
    for (final e in l)
      e.label == null
          ? '-'
          : '${e.enabled ? '' : '~'}${e.checked == null ? '' : (e.checked! ? '[x] ' : '[ ] ')}${e.label}${e.submenu == null ? '' : ' >'}',
  ].join(' | ');
}

/// Handle returned by [OpenPopups.addHandle] for tracking secondary popup view IDs and toggle-click dismissal.
class OpenPopupHandle {
  OpenPopupHandle._(this._token, this._entry);

  final Object _token;
  final _OpenPopupEntry _entry;

  /// Adds a popup view id (main popup or submenu) owned by this popup so clicks inside it do not self-dismiss.
  void addView(int viewId) {
    if (viewId > 0) {
      _entry.ownViews.add(viewId);
    }
  }

  /// Removes a secondary popup view id (for example when a submenu closes).
  void removeView(int viewId) => _entry.ownViews.remove(viewId);

  /// Unregisters this popup. When [dismissedOutside] is true and an opener token was registered,
  /// briefly suppresses immediate reopening on the matching mouse-up tap.
  void forget({bool dismissedOutside = false}) {
    final removed = OpenPopups._open.remove(_token);
    if (removed != null && dismissedOutside && removed.openerToken != null) {
      OpenPopups._rememberDismissed(removed.openerToken!);
    }
  }
}

class _OpenPopupEntry {
  _OpenPopupEntry(this.ownerViewId, this.close, {this.openerToken, this.isNative = false}) : ownViews = <int>{ownerViewId};

  final int ownerViewId;
  final VoidCallback close;
  final Object? openerToken;
  final bool isNative;
  final Set<int> ownViews;
}

/// 13 S95a: the open menus and pop ups of every window of the program, each with the view it is drawn in. One closes when
/// its window loses the keyboard focus (another window of the program or another program comes to the front) or a
/// click lands in another window of the program; a click inside its own window or popup view is the pop up's own matter.
abstract final class OpenPopups {
  /// Check runs take no input and show their menus as they are (`--shot`, menu shots): false there.
  static bool follow = true;

  /// Window during which a mouse-up tap on an opener whose native popup was just dismissed on mouse-down
  /// closes cleanly instead of immediately reopening.
  static const Duration toggleGuardWindow = Duration(milliseconds: 300);

  /// Tests: override monotonic clock used by the toggle-click guard.
  @visibleForTesting
  static Duration Function() debugNow = monoNow;

  static final Map<Object, _OpenPopupEntry> _open = <Object, _OpenPopupEntry>{};
  static final _FocusWatch _watch = _FocusWatch();
  static bool _routed = false;
  static Object? _lastDismissedToken;
  static Duration? _lastDismissedAt;

  /// The open pop ups now.
  static int get count => _open.length;

  /// Registers a pop up drawn in [viewId] and returns an [OpenPopupHandle] for managing secondary popup views.
  static OpenPopupHandle addHandle(int viewId, VoidCallback close, {Object? openerToken, bool isNative = false}) {
    // (a test run may drop observers between tests: put again each time)
    WidgetsBinding.instance
      ..removeObserver(_watch)
      ..addObserver(_watch);
    if (!_routed) {
      _routed = true;
      GestureBinding.instance.pointerRouter.addGlobalRoute(_seen);
    }
    final token = Object();
    final entry = _OpenPopupEntry(viewId, close, openerToken: openerToken, isNative: isNative);
    _open[token] = entry;
    return OpenPopupHandle._(token, entry);
  }

  /// A pop up drawn in the view [viewId] is open; [close] closes it. Returns what to call when it closed by itself.
  static VoidCallback add(int viewId, VoidCallback close) => addHandle(viewId, close).forget;

  static void _rememberDismissed(Object openerToken) {
    _lastDismissedToken = openerToken;
    _lastDismissedAt = debugNow();
  }

  /// Returns true if [openerToken] was just dismissed by an outside native click within [toggleGuardWindow],
  /// consuming the guard so the following click opens normally.
  static bool consumeToggleGuard(Object? openerToken) {
    if (openerToken == null || _lastDismissedAt == null || _lastDismissedToken != openerToken) {
      return false;
    }
    final hit = debugNow() - _lastDismissedAt! <= toggleGuardWindow;
    _lastDismissedToken = null;
    _lastDismissedAt = null;
    return hit;
  }

  /// Tests: clears any pending toggle-click guard and restores the real clock.
  @visibleForTesting
  static void debugClearToggleGuard() {
    _lastDismissedToken = null;
    _lastDismissedAt = null;
    debugNow = monoNow;
  }

  /// 13 S28b: another skin or theme was chosen (in any window): every open menu and pop up of every window closes.
  static void closeAll() {
    for (final e in _open.entries.toList()) {
      if (_open.remove(e.key) != null) {
        e.value.close();
      }
    }
  }

  static void _closeWhere(bool Function(_OpenPopupEntry entry) hit) {
    if (!follow) {
      return;
    }
    for (final e in _open.entries.toList()) {
      if (hit(e.value) && _open.remove(e.key) != null) {
        e.value.close();
      }
    }
  }

  static void _seen(PointerEvent e) {
    if (e is PointerDownEvent && _open.isNotEmpty) {
      _closeWhere((entry) => !entry.ownViews.contains(e.viewId));
    }
  }

  static void _blurred(int viewId) => _closeWhere((entry) => !entry.isNative && entry.ownerViewId == viewId);
}

class _FocusWatch with WidgetsBindingObserver {
  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.state == ViewFocusState.unfocused) {
      OpenPopups._blurred(event.viewId);
    }
  }
}

/// Provides the [OverlayState] where popups, dropdowns, menus, and tooltips mount.
/// On Web Lite, WebStage provides a full-viewport Overlay above the floating window so popups can extend beyond the
/// window frame onto the stage backdrop. Without a scope (Desktop), callers fall back to the enclosing window Overlay.
class PopupOverlayScope extends InheritedWidget {
  const PopupOverlayScope({super.key, required this.overlayKey, required super.child});

  final GlobalKey<OverlayState> overlayKey;

  static bool isPresent(BuildContext context) => context.getInheritedWidgetOfExactType<PopupOverlayScope>() != null;

  static OverlayState? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PopupOverlayScope>()?.overlayKey.currentState ?? Overlay.maybeOf(context);

  static OverlayState of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PopupOverlayScope>()?.overlayKey.currentState ?? Overlay.of(context);

  @override
  bool updateShouldNotify(PopupOverlayScope oldWidget) => overlayKey != oldWidget.overlayKey;
}

/// The [OverlayState] used by menus, dropdowns, choice boxes, and popups.
OverlayState popupOverlayOf(BuildContext context) => PopupOverlayScope.of(context);

/// Nullable counterpart to [popupOverlayOf] for optional popups like tooltips.
OverlayState? popupOverlayMaybeOf(BuildContext context) => PopupOverlayScope.maybeOf(context);

/// Opens a menu at [at] (global position) over everything; closes on a pick, a click outside or Escape, and as
/// [OpenPopups] says (13 S95a).
/// [above] puts its bottom at [at] (game popup of the button row).
/// [openSub]: index of a submenu shown open at once (check runs).
/// [anchorRect]: logical rect of the opener control for native OS popup placement and flip-above avoidance.
/// [openerToken]: identifies the opener so clicking it while open closes cleanly instead of immediately reopening.
/// Returns a callback to dismiss the menu programmatically; [onBackdropHover] lets menu bars switch menus on hover.
VoidCallback showMenuAt(
  BuildContext context,
  Offset at,
  List<MenuEntry> entries, {
  bool above = false,
  double minWidth = 180,
  double? maxHeight,
  int? openSub,
  void Function(Offset globalPosition)? onBackdropHover,
  VoidCallback? onClosed,
  void Function(int dir)? onSide,
  bool drop = false,
  FocusNode? hostFocus,
  Rect? anchorRect,
  Object? openerToken,
}) {
  if (OpenPopups.consumeToggleGuard(openerToken)) {
    return () {};
  }
  if (!PopupOverlayScope.isPresent(context) && NativePopup.instance.supported) {
    return _showMenuNative(
      context,
      at,
      entries,
      above: above,
      minWidth: minWidth,
      maxHeight: maxHeight,
      openSub: openSub,
      onBackdropHover: onBackdropHover,
      onClosed: onClosed,
      onSide: onSide,
      drop: drop,
      hostFocus: hostFocus,
      anchorRect: anchorRect,
      openerToken: openerToken,
    );
  }
  return _showMenuInOverlay(
    context,
    at,
    entries,
    above: above,
    minWidth: minWidth,
    maxHeight: maxHeight,
    openSub: openSub,
    onBackdropHover: onBackdropHover,
    onClosed: onClosed,
    onSide: onSide,
    drop: drop,
    hostFocus: hostFocus,
    anchorRect: anchorRect,
    openerToken: openerToken,
  );
}

VoidCallback _showMenuInOverlay(
  BuildContext context,
  Offset at,
  List<MenuEntry> entries, {
  required bool above,
  required double minWidth,
  double? maxHeight,
  int? openSub,
  void Function(Offset globalPosition)? onBackdropHover,
  VoidCallback? onClosed,
  void Function(int dir)? onSide,
  required bool drop,
  FocusNode? hostFocus,
  Rect? anchorRect,
  Object? openerToken,
}) {
  final overlay = popupOverlayOf(context);
  // Callers give window positions; convert into the popup overlay's coordinate space.
  final ob = overlay.context.findRenderObject() as RenderBox?;
  final local = ob == null || !ob.hasSize ? at : ob.globalToLocal(at);
  final localAnchor = anchorRect == null || ob == null || !ob.hasSize
      ? anchorRect
      : Rect.fromPoints(ob.globalToLocal(anchorRect.topLeft), ob.globalToLocal(anchorRect.bottomRight));
  late OverlayEntry e;
  late final OpenPopupHandle handle;
  var closed = false;
  var inserted = false;
  void close() {
    // the entry leaves its overlay whenever it is still in one, also on a second call: a menu closed while its
    // layer was not built never stays behind with a backdrop that takes every click
    if (inserted) {
      inserted = false;
      if (overlay.mounted) {
        e.remove();
        e.dispose();
      }
    }
    if (closed) {
      return;
    }
    closed = true;
    handle.forget();
    onClosed?.call();
  }

  final theme = RehlswTheme.maybeOf(context);
  e = OverlayEntry(
    builder: (ctx) => _MenuLayer(
      opener: context,
      theme: theme,
      at: local,
      above: above,
      entries: entries,
      minWidth: minWidth,
      maxHeight: maxHeight,
      close: close,
      openSub: openSub,
      onBackdropHover: onBackdropHover,
      onSide: onSide,
      drop: drop,
      hostFocus: hostFocus,
      anchorRect: localAnchor,
    ),
  );
  handle = OpenPopups.addHandle(View.maybeOf(context)?.viewId ?? 0, close, openerToken: openerToken);
  overlay.insert(e);
  inserted = true;
  return close;
}

double _estimateMenuHeight(BuildContext context, List<MenuEntry> entries, {required bool px, double? maxHeight}) {
  final m = RehlswTheme.metricsOf(context);
  final kit = RehlswTheme.maybeOf(context)?.colors.kit;
  final rowH = px ? 20.0 : (kit != null && kit['MenuItem'] != null ? m.heightMenuRow : m.px(19));
  var h = px ? 6.0 : m.px(8);
  for (final e in entries) {
    h += e.label == null ? (px ? 7.0 : m.px(9)) : rowH;
  }
  if (maxHeight != null) {
    h = math.min(h, maxHeight);
  }
  return h.clamp(28.0, 900.0);
}

VoidCallback _showMenuNative(
  BuildContext context,
  Offset at,
  List<MenuEntry> entries, {
  required bool above,
  required double minWidth,
  double? maxHeight,
  int? openSub,
  void Function(Offset globalPosition)? onBackdropHover,
  VoidCallback? onClosed,
  void Function(int dir)? onSide,
  required bool drop,
  FocusNode? hostFocus,
  Rect? anchorRect,
  Object? openerToken,
}) {
  final ownerViewId = View.maybeOf(context)?.viewId ?? 0;
  final px = isPx2003(context);
  final margins = px ? EdgeInsets.zero : const EdgeInsets.fromLTRB(18, 12, 18, 22);
  final anchor = anchorRect ?? Rect.fromLTWH(at.dx, at.dy, 0, 0);
  final m = RehlswTheme.metricsOf(context);
  final estW = math.max(px ? minWidth : m.px(minWidth), 120.0);
  final estH = _estimateMenuHeight(context, entries, px: px, maxHeight: maxHeight);
  final theme = RehlswTheme.maybeOf(context);

  var closed = false;
  var openedNative = false;
  int? nativeGen;
  VoidCallback? fallbackClose;
  late final OpenPopupHandle handle;

  void close({bool fromNativeDismiss = false, bool dismissedOutside = false}) {
    if (closed) {
      return;
    }
    closed = true;
    handle.forget(dismissedOutside: dismissedOutside);
    if (fallbackClose != null) {
      final f = fallbackClose!;
      fallbackClose = null;
      f();
      return;
    }
    if (openedNative && !fromNativeDismiss) {
      unawaited(NativePopup.instance.hide(0, generation: nativeGen));
    }
    onClosed?.call();
  }

  handle = OpenPopups.addHandle(
    ownerViewId,
    close,
    openerToken: openerToken,
    isNative: true,
  );

  unawaited(() async {
    final result = await NativePopup.instance.open(
      slot: 0,
      ownerViewId: ownerViewId,
      parentSlot: -1,
      anchor: anchor,
      width: estW,
      height: estH,
      margins: margins,
      preferAbove: above,
      isSubmenu: false,
      focusable: false,
      builder: (popupCtx) => _MenuLayer(
        opener: context,
        theme: theme,
        at: Offset.zero,
        above: above,
        entries: entries,
        minWidth: minWidth,
        maxHeight: maxHeight,
        close: close,
        openSub: openSub,
        onBackdropHover: onBackdropHover,
        onSide: onSide,
        drop: drop,
        hostFocus: hostFocus,
        native: true,
        nativeOwnerViewId: ownerViewId,
        nativeMargins: margins,
        nativeInitialWidth: estW,
        nativeInitialHeight: estH,
        popupHandle: handle,
      ),
      onDismiss: () => close(fromNativeDismiss: true, dismissedOutside: true),
    );
    if (closed) {
      if (result != null && !result.superseded) {
        unawaited(NativePopup.instance.hide(0, generation: result.generation));
      }
      return;
    }
    if (result != null && result.superseded) {
      closed = true;
      handle.forget();
      onClosed?.call();
      return;
    }
    if (result == null) {
      handle.forget();
      if (!context.mounted) {
        closed = true;
        onClosed?.call();
        return;
      }
      fallbackClose = _showMenuInOverlay(
        context,
        at,
        entries,
        above: above,
        minWidth: minWidth,
        maxHeight: maxHeight,
        openSub: openSub,
        onBackdropHover: onBackdropHover,
        onClosed: () {
          closed = true;
          onClosed?.call();
        },
        onSide: onSide,
        drop: drop,
        hostFocus: hostFocus,
        openerToken: openerToken,
      );
      return;
    }
    openedNative = true;
    nativeGen = result.generation;
    handle.addView(result.viewId);
  }());

  return close;
}

class _MenuLayer extends StatefulWidget {
  const _MenuLayer({
    required this.opener,
    required this.theme,
    required this.at,
    required this.above,
    required this.entries,
    required this.minWidth,
    required this.close,
    this.maxHeight,
    this.openSub,
    this.onBackdropHover,
    this.onSide,
    this.drop = false,
    this.hostFocus,
    this.anchorRect,
    this.native = false,
    this.nativeOwnerViewId = 0,
    this.nativeMargins = EdgeInsets.zero,
    this.nativeInitialWidth = 180,
    this.nativeInitialHeight = 180,
    this.popupHandle,
  });

  /// True when hosted inside a native OS popup window (slot 0) rather than an in-window [Overlay].
  final bool native;
  final int nativeOwnerViewId;
  final EdgeInsets nativeMargins;
  final double nativeInitialWidth;
  final double nativeInitialHeight;
  final OpenPopupHandle? popupHandle;

  /// Optional focus node kept focused while the menu is open (e.g. a SelectableRegion so right-click keeps its selection).
  final FocusNode? hostFocus;

  /// The list of a combo box: it stays under its field and scrolls in the room below it (13 S100g).
  final bool drop;

  final int? openSub;
  final void Function(Offset globalPosition)? onBackdropHover;

  /// Left or Right in a menu of a bar: the word before or after opens.
  final void Function(int dir)? onSide;

  /// The place that opened the menu (13 S28b): its theme as it is now colours the menu; when it is gone or draws its
  /// menus in another skin, the menu closes.
  final BuildContext opener;

  /// The theme at the opening: only whether the opener had one.
  final RehlswTheme? theme;
  final Offset at;
  final bool above;
  final Rect? anchorRect;
  final List<MenuEntry> entries;
  final double minWidth;
  final double? maxHeight;
  final VoidCallback close;

  @override
  State<_MenuLayer> createState() => _MenuLayerState();
}

class _MenuLayerState extends State<_MenuLayer> {
  final FocusNode _focus = FocusNode(debugLabel: 'menu');
  final ScrollController _mainScroll = ScrollController();
  int? _open;
  Rect? _openRect;

  /// Long submenu-free menus (e.g. Game dropdown with 150+ items) virtualize rows via ListView.builder.
  bool get _virtual => widget.entries.length > 32 && widget.entries.every((e) => e.label != null && e.submenu == null);

  double _lastRowH = 19;
  Object? _widthKey;
  double _widthVal = 180;

  double _rowHeight(BuildContext context) {
    if (isPx2003(context)) {
      return 20;
    }
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    if (c.kit != null && c.kit!['MenuItem'] != null) {
      return m.heightMenuRow;
    }
    return m.px(19);
  }

  double _virtualWidth(BuildContext context, List<MenuEntry> entries, {required bool checks, required bool px, required double pxTextX, required SkinKit? kit}) {
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final key = (entries.length, px, kit?.name, m.layout, m.textSize, t.body.fontSize, t.body.fontFamily, widget.minWidth, Lang.changes.value);
    if (key == _widthKey) {
      return _widthVal;
    }
    var w = m.px(widget.minWidth);
    final style = PixelFont.isPixel(t.body) ? PixelFont.resolve(t.body) : t.body;
    final tp = TextPainter(textDirection: TextDirection.ltr, maxLines: 1);
    for (final e in entries) {
      final text = e.raw ? (e.label ?? '') : tr(e.label ?? '');
      tp
        ..text = TextSpan(text: text, style: style)
        ..layout();
      final tw = tp.width.ceilToDouble();
      final double rw;
      if (px) {
        rw = pxTextX + tw + 24 + e.indent;
      } else {
        final leftPad = m.px(checks ? 6 : (e.icon != null ? 6 : 10));
        final checkW = checks ? m.px(22) : 0.0;
        final iconW = e.icon != null ? 16 + m.px(6) : 0.0;
        final trailW = e.trailing != null ? m.px(32) : 0.0;
        rw = leftPad + checkW + e.indent + iconW + tw + trailW + m.px(16);
      }
      if (rw > w) {
        w = rw;
      }
    }
    tp.dispose();
    _widthKey = key;
    return _widthVal = w.ceilToDouble();
  }

  /// Height and width of the window the menu opens in.
  double _room = double.infinity;
  double _roomW = double.infinity;

  // Native OS popup sizing, reveal, and submenu (slot 1) state.
  int _nativeGen = 0;
  double _nativeW = 0;
  double _nativeH = 0;
  double _nativeMaxH = 900;
  bool _nativeRevealed = false;
  bool _nativeRevealPending = false;
  int? _subGen;
  int? _subViewId;
  int? _subOpenedIndex;
  Timer? _subCloseTimer;
  final ValueNotifier<int> _subTick = ValueNotifier<int>(0);

  void _cancelSubClose() {
    _subCloseTimer?.cancel();
    _subCloseTimer = null;
  }

  // the keys go to the open menu; what had the focus before gets it back when the menu closes
  FocusNode? _before;
  FocusNode? _hostBound;
  FocusOnKeyEventCallback? _savedHostOnKey;

  double _initialNativeMaxH(double? runnerMaxH) {
    final cap = widget.maxHeight;
    if (runnerMaxH != null && runnerMaxH > 0 && runnerMaxH < widget.nativeInitialHeight - 1) {
      return cap == null ? runnerMaxH : math.min(runnerMaxH, cap);
    }
    return cap == null ? 900.0 : math.min(cap, 900.0);
  }

  KeyEventResult _onEarlyKey(KeyEvent e) {
    if (!mounted || _closing) {
      return KeyEventResult.ignored;
    }
    return _handleKey(_focus, e);
  }

  void _onNativeMainSize(Size measured) {
    if (!mounted || _closing) {
      return;
    }
    final w = measured.width.ceilToDouble();
    final h = measured.height.ceilToDouble();
    if (w <= 0 || h <= 0) {
      return;
    }
    if (!_nativeRevealed) {
      if (_nativeRevealPending) {
        return;
      }
      _nativeRevealPending = true;
      if ((w - _nativeW).abs() > 1 || (h - _nativeH).abs() > 1) {
        _nativeW = w;
        _nativeH = h;
        unawaited(_resizeAndRevealMain(w, h));
      } else {
        _scheduleRevealMain();
      }
      return;
    }
    if ((w - _nativeW).abs() > 1 || (h - _nativeH).abs() > 1) {
      _nativeW = w;
      _nativeH = h;
      unawaited(_resizeMain(w, h));
    }
  }

  Future<void> _resizeMain(double w, double h) async {
    final res = await NativePopup.instance.resize(0, width: w, height: h, generation: _nativeGen);
    if (!mounted || _closing || res == null) {
      return;
    }
    if (res.maxHeight > 0 && res.maxHeight < h - 1 && (res.maxHeight - _nativeMaxH).abs() > 1) {
      setState(() => _nativeMaxH = res.maxHeight);
    }
  }

  Future<void> _resizeAndRevealMain(double w, double h) async {
    await _resizeMain(w, h);
    if (!mounted || _closing) {
      return;
    }
    _scheduleRevealMain();
  }

  void _scheduleRevealMain() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing || _nativeRevealed) {
        return;
      }
      _nativeRevealed = true;
      unawaited(NativePopup.instance.reveal(0, generation: _nativeGen));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _closeNativeSubmenu() {
    final vid = _subViewId;
    final gen = _subGen;
    _subViewId = null;
    _subGen = null;
    _subOpenedIndex = null;
    if (vid != null) {
      widget.popupHandle?.removeView(vid);
    }
    if (gen != null) {
      unawaited(NativePopup.instance.hide(1, generation: gen));
    }
  }

  void _openNativeSubmenu(int index, List<MenuEntry> subEntries, RenderBox rowBox) {
    if (!widget.native || !mounted || _closing) {
      return;
    }
    if (_subOpenedIndex == index && _subGen != null) {
      _subTick.value++;
      return;
    }
    _closeNativeSubmenu();
    _subOpenedIndex = index;
    final rowRect = rowBox.localToGlobal(Offset.zero) & rowBox.size;
    final px = widget.opener.mounted && isPx2003(widget.opener);
    final m = widget.opener.mounted ? RehlswTheme.metricsOf(widget.opener) : RehlswTheme.metricsOf(context);
    final anchor = Rect.fromLTRB(
      rowRect.left,
      rowRect.top - (px ? 2.0 : m.px(4)),
      rowRect.right + (px ? 0.0 : m.px(2)),
      rowRect.bottom,
    );
    final estW = math.max(px ? 150.0 : m.px(150), 120.0);
    final estH = _estimateMenuHeight(widget.opener.mounted ? widget.opener : context, subEntries, px: px);
    unawaited(() async {
      final result = await NativePopup.instance.open(
        slot: 1,
        ownerViewId: widget.nativeOwnerViewId,
        parentSlot: 0,
        anchor: anchor,
        width: estW,
        height: estH,
        margins: widget.nativeMargins,
        preferAbove: false,
        isSubmenu: true,
        focusable: false,
        builder: (subCtx) => _buildNativeSubmenu(subEntries, estW, estH),
        onDismiss: () {
          if (mounted && _open == index) {
            _subViewId = null;
            _subGen = null;
            _subOpenedIndex = null;
            _closeSub();
          }
        },
      );
      if (!mounted || _closing || _open != index) {
        if (result != null && !result.superseded) {
          unawaited(NativePopup.instance.hide(1, generation: result.generation));
        }
        return;
      }
      if (result != null && !result.superseded) {
        _subGen = result.generation;
        _subViewId = result.viewId;
        widget.popupHandle?.addView(result.viewId);
      }
    }());
  }

  Widget _buildNativeSubmenu(List<MenuEntry> subEntries, double estW, double estH) {
    final slotState = NativePopup.instance.stateForSlot(1);
    final gen = slotState?.generation ?? 0;
    final runnerMaxH = slotState?.maxHeight;
    final initialMaxH = (runnerMaxH != null && runnerMaxH > 0 && runnerMaxH < estH - 1) ? runnerMaxH : 900.0;
    Widget content = _NativeSubmenuSizer(
      generation: gen,
      margins: widget.nativeMargins,
      initialWidth: estW,
      initialHeight: estH,
      initialMaxHeight: initialMaxH,
      builder: (ctx, maxH) => ListenableBuilder(
        listenable: _subTick,
        builder: (ctx, _) {
          final prevRoom = _room;
          _room = maxH;
          final panel = _panel(ctx, subEntries, sub: true);
          _room = prevRoom;
          return MouseRegion(
            onEnter: (_) => _cancelSubClose(),
            child: KeyedSubtree(key: _subKey, child: RepaintBoundary(child: panel)),
          );
        },
      ),
    );
    if (widget.theme != null) {
      final inner = content;
      content = OpenerTheme(
        from: widget.opener,
        listExtra: false,
        child: Builder(
          builder: (ctx) => DefaultTextStyle(
            style: RehlswTheme.textOf(ctx).body.copyWith(color: RehlswTheme.of(ctx).text),
            child: inner,
          ),
        ),
      );
    }
    return content;
  }

  @override
  void initState() {
    super.initState();
    if (widget.native) {
      final slotState = NativePopup.instance.stateForSlot(0);
      _nativeGen = slotState?.generation ?? 0;
      _nativeW = widget.nativeInitialWidth;
      _nativeH = widget.nativeInitialHeight;
      _nativeMaxH = _initialNativeMaxH(slotState?.maxHeight);
      FocusManager.instance.addEarlyKeyEventHandler(_onEarlyKey);
    } else {
      final host = widget.hostFocus;
      if (host != null) {
        _savedHostOnKey = host.onKeyEvent;
        _hostBound = host;
        host.onKeyEvent = _onHostKey;
      } else {
        _before = FocusManager.instance.primaryFocus;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (!widget.native) {
        final host = widget.hostFocus;
        if (host != null) {
          if (!host.hasFocus && host.context != null) {
            host.requestFocus();
          }
        } else {
          _focus.requestFocus();
        }
      }
      // a long list opens at its current choice (the game list: the chosen game with its mods under it)
      final i = widget.entries.indexWhere((e) => e.selected);
      if (i >= 0) {
        if (_virtual) {
          if (_mainScroll.hasClients && _mainScroll.positions.length == 1) {
            final p = _mainScroll.position;
            final target = (i * _lastRowH - p.viewportDimension * 0.3).clamp(p.minScrollExtent, p.maxScrollExtent);
            if (target != p.pixels) {
              _mainScroll.jumpTo(target);
            }
          }
        } else {
          final ctx = _keys[i].currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(ctx, alignment: 0.3);
          }
        }
      }
    });
    final i = widget.openSub;
    if (i != null && i < widget.entries.length && widget.entries[i].submenu != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = _keys[i].currentContext?.findRenderObject() as RenderBox?;
        if (mounted && box != null) {
          setState(() {
            _open = i;
            _openRect = box.localToGlobal(Offset.zero, ancestor: context.findRenderObject()) & box.size;
          });
          if (widget.native) {
            _openNativeSubmenu(i, widget.entries[i].submenu!, box);
          }
        }
      });
    }
  }

  late final List<GlobalKey> _keys = _virtual ? const <GlobalKey>[] : List<GlobalKey>.generate(widget.entries.length, (_) => GlobalKey());
  final GlobalKey _mainKey = GlobalKey();
  final GlobalKey _subKey = GlobalKey();

  /// Check runs: the place and entries of the open panels ([MenuShots]).
  void _logShot() {
    if (!mounted) {
      return;
    }
    final me = context.findRenderObject() as RenderBox?;
    if (me == null || !me.hasSize) {
      return;
    }
    final view = View.of(context).viewId;
    final win = me.localToGlobal(Offset.zero) & me.size;
    String r(Rect x) => '${x.left.round()},${x.top.round()},${x.width.round()},${x.height.round()}';
    for (final (k, list, tag) in <(GlobalKey, List<MenuEntry>?, String)>[
      (_mainKey, widget.entries, 'main'),
      (_subKey, _open == null ? null : widget.entries[_open!].submenu, 'sub'),
    ]) {
      final b = k.currentContext?.findRenderObject() as RenderBox?;
      if (list == null || b == null || !b.hasSize) {
        MenuShots._lines.remove((this, tag));
        continue;
      }
      MenuShots._lines[(this, tag)] = 'menu\t$view\t$tag\t${r(win)}\t${r(b.localToGlobal(Offset.zero) & b.size)}\t${MenuShots.entries(list)}';
    }
  }

  @override
  void dispose() {
    _cancelSubClose();
    MenuShots._lines
      ..remove((this, 'main'))
      ..remove((this, 'sub'));
    if (widget.native) {
      FocusManager.instance.removeEarlyKeyEventHandler(_onEarlyKey);
      _closeNativeSubmenu();
    } else {
      final host = _hostBound;
      if (host != null) {
        if (identical(host.onKeyEvent, _onHostKey)) {
          host.onKeyEvent = _savedHostOnKey;
        }
        _hostBound = null;
        _savedHostOnKey = null;
      } else {
        final b = _before;
        if (_focus.hasFocus && b != null && b.context != null) {
          b.requestFocus();
        }
      }
    }
    _subTick.dispose();
    _mainScroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Right click on an entry with [MenuEntry.onSecondary]: this menu closes, then the entry's own menu opens.
  Widget _secondary(MenuEntry e, Widget child) {
    final f = e.onSecondary;
    if (f == null) {
      return child;
    }
    return GestureDetector(
      onSecondaryTapUp: (d) {
        widget.close();
        f(d.globalPosition);
      },
      child: child,
    );
  }

  void _pick(MenuEntry m) {
    widget.close();
    m.onTap?.call();
  }

  /// The entry the keyboard chose (arrows, a typed first letter); Enter picks it.
  int? _key;

  /// The keyboard is in the open submenu ([_subAt] its entry).
  bool _inSub = false;
  int? _subAt;

  bool _choosable(int i) => _canChoose(widget.entries[i]);

  static bool _canChoose(MenuEntry e) => e.label != null && e.enabled && !e.heading;

  static String _shownLabel(MenuEntry e) => e.label == null ? '' : (e.raw ? e.label! : tr(e.label!));

  /// Opens the submenu of entry [i] beside it; [keys]: the keyboard goes into it.
  void _openSub(int i, {bool keys = false}) {
    _cancelSubClose();
    final box = _keys[i].currentContext?.findRenderObject() as RenderBox?;
    final sub = widget.entries[i].submenu;
    if (box == null || sub == null) {
      return;
    }
    setState(() {
      _open = i;
      _openRect = box.localToGlobal(Offset.zero, ancestor: context.findRenderObject()) & box.size;
      _inSub = keys;
      _subAt = keys ? sub.indexWhere(_canChoose) : null;
    });
    if (widget.native) {
      _openNativeSubmenu(i, sub, box);
      _subTick.value++;
    }
  }

  void _closeSub() {
    _cancelSubClose();
    if (widget.native) {
      _closeNativeSubmenu();
    }
    setState(() {
      _open = null;
      _inSub = false;
      _subAt = null;
    });
  }

  /// Up, Down, a letter and Enter inside the open submenu; Left or Escape go back to the main menu.
  KeyEventResult _onSubKey(KeyEvent e, List<MenuEntry> sub) {
    final k = e.logicalKey;
    final n = sub.length;
    final from = _subAt ?? -1;
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.escape) {
      _closeSub();
      return KeyEventResult.handled;
    }
    if (n == 0) {
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      final d = k == LogicalKeyboardKey.arrowDown ? 1 : -1;
      for (var s = 1; s <= n; s++) {
        final i = ((from < 0 && d < 0 ? 0 : from) + d * s) % n;
        if (_canChoose(sub[i]) && sub[i].submenu == null) {
          setState(() => _subAt = i);
          if (widget.native) {
            _subTick.value++;
          }
          break;
        }
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      final i = _subAt;
      if (i != null && i >= 0 && i < n && _canChoose(sub[i]) && sub[i].submenu == null) {
        _pick(sub[i]);
      }
      return KeyEventResult.handled;
    }
    final ch = e.character;
    if (ch == null || ch.trim().isEmpty || HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final i = letterJump(n, from, ch, (i) => _shownLabel(sub[i]), choosable: (i) => _canChoose(sub[i]) && sub[i].submenu == null);
    if (i != null) {
      setState(() => _subAt = i);
      if (widget.native) {
        _subTick.value++;
      }
    }
    return KeyEventResult.handled;
  }

  void _keyTo(int i) {
    if (_open != null && _open != i) {
      _cancelSubClose();
      if (widget.native) {
        _closeNativeSubmenu();
      }
      _open = null;
      _inSub = false;
      _subAt = null;
    }
    setState(() => _key = i);
    if (_virtual) {
      if (_mainScroll.hasClients && _mainScroll.positions.length == 1) {
        final p = _mainScroll.position;
        final top = i * _lastRowH;
        final bot = top + _lastRowH;
        if (top < p.pixels) {
          _mainScroll.jumpTo(top.clamp(p.minScrollExtent, p.maxScrollExtent));
        } else if (bot > p.pixels + p.viewportDimension) {
          _mainScroll.jumpTo((bot - p.viewportDimension).clamp(p.minScrollExtent, p.maxScrollExtent));
        }
      }
      return;
    }
    final ctx = _keys[i].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: 0.5, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(ctx, alignment: 0.5, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    }
  }

  /// Arrow keys move, Enter picks, a letter or digit goes to the next entry that starts with it (design rules: menus).
  KeyEventResult _onKey(KeyEvent e) {
    final n = widget.entries.length;
    if (n == 0) {
      return KeyEventResult.ignored;
    }
    final open = _open;
    if (_inSub && open != null && widget.entries[open].submenu != null) {
      return _onSubKey(e, widget.entries[open].submenu!);
    }
    final from = _key ?? widget.entries.indexWhere((x) => x.selected);
    final k = e.logicalKey;
    // Right (or Enter) on an entry with a submenu opens it and the keys go into it
    final at = _key ?? _open;
    if (at != null && widget.entries[at].submenu != null && _choosable(at) &&
        (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter)) {
      _openSub(at, keys: true);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
      // a menu of a bar goes to the next word (MenuBarHover)
      final side = widget.onSide;
      if (side != null) {
        side(k == LogicalKeyboardKey.arrowRight ? 1 : -1);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      final d = k == LogicalKeyboardKey.arrowDown ? 1 : -1;
      for (var s = 1; s <= n; s++) {
        final i = ((from < 0 && d < 0 ? 0 : from) + d * s) % n;
        if (_choosable(i)) {
          _keyTo(i);
          break;
        }
      }
      return KeyEventResult.handled;
    }
    // old menu keys: Home and End go to the first and last entry, Page by 15
    final jump = switch (k) {
      LogicalKeyboardKey.home => (-1, 1),
      LogicalKeyboardKey.end => (n, -1),
      LogicalKeyboardKey.pageDown => ((from < 0 ? 0 : from) + 15 - 1, 1),
      LogicalKeyboardKey.pageUp => ((from < 0 ? 0 : from) - 15 + 1, -1),
      _ => null,
    };
    if (jump != null) {
      final (start, d) = jump;
      for (var i = (start + d).clamp(0, n - 1); i >= 0 && i < n; i += d) {
        if (_choosable(i)) {
          _keyTo(i);
          return KeyEventResult.handled;
        }
      }
      // nothing choosable that way: the last one on the other side
      for (var i = (start + d).clamp(0, n - 1); i >= 0 && i < n; i -= d) {
        if (_choosable(i)) {
          _keyTo(i);
          break;
        }
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      final i = _key ?? widget.entries.indexWhere((x) => x.selected);
      if (i >= 0 && _choosable(i)) {
        _pick(widget.entries[i]);
      }
      return KeyEventResult.handled;
    }
    final ch = e.character;
    if (ch == null || ch.trim().isEmpty || HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final i = letterJump(n, from, ch, (i) => _shownLabel(widget.entries[i]), choosable: _choosable);
    if (i != null) {
      _keyTo(i);
    }
    return KeyEventResult.handled;
  }

  bool _closing = false;

  /// 13 S28b: the opener is gone or draws its menus in another look (another skin built the window anew): the menu of
  /// the old skin closes.
  void _skinCheck() {
    if (_closing) {
      return;
    }
    final opener = widget.opener;
    var gone = !opener.mounted;
    if (!gone) {
      try {
        // the skin's kit (none: reHLSW) tells the skins apart
        gone = RehlswTheme.maybeOf(opener)?.colors.kit?.name != widget.theme?.colors.kit?.name;
      } on FlutterError {
        gone = true;
      }
    }
    if (gone) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.close());
    }
  }

  KeyEventResult _handleKey(FocusNode n, KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape && !_inSub) {
      widget.close();
      return KeyEventResult.handled;
    }
    // an open menu keeps the keys: Tab never moves the focus behind it (13 S56a)
    if (e.logicalKey == LogicalKeyboardKey.tab) {
      return KeyEventResult.handled;
    }
    if (e is KeyDownEvent || e is KeyRepeatEvent) {
      final res = _onKey(e);
      return widget.native ? KeyEventResult.handled : res;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _onHostKey(FocusNode n, KeyEvent e) {
    if (!mounted) {
      return _savedHostOnKey?.call(n, e) ?? KeyEventResult.ignored;
    }
    final res = _handleKey(n, e);
    if (res != KeyEventResult.ignored) {
      return res;
    }
    return _savedHostOnKey?.call(n, e) ?? KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    if (MenuShots.on) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _logShot());
    }
    Widget body = widget.native
        ? Builder(
            builder: (context) {
              _room = _nativeMaxH;
              final panel = _panel(context, widget.entries, sub: false);
              return Padding(
                padding: widget.nativeMargins,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: 0,
                    maxWidth: 1600,
                    minHeight: 0,
                    maxHeight: _nativeMaxH,
                    child: ReportSize(
                      onSize: _onNativeMainSize,
                      child: KeyedSubtree(
                        key: _mainKey,
                        child: RepaintBoundary(key: const ValueKey<String>('menu-panel'), child: panel),
                      ),
                    ),
                  ),
                ),
              );
            },
          )
        : LayoutBuilder(
            builder: (context, box) {
              final c = RehlswTheme.of(context);
              final m = RehlswTheme.metricsOf(context);
              _room = box.maxHeight;
              _roomW = box.maxWidth;
              final capW = box.maxWidth.isFinite ? math.max(120.0, box.maxWidth - 16) : null;
              final capH = box.maxHeight.isFinite ? math.max(120.0, box.maxHeight - 16) : null;
              final panel = _panel(context, widget.entries, sub: false);
              return Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: MouseRegion(
                      onHover: widget.onBackdropHover == null ? null : (e) => widget.onBackdropHover!(e.position),
                      child: GestureDetector(behavior: HitTestBehavior.opaque, onTapDown: (_) => widget.close(), onSecondaryTapDown: (_) => widget.close()),
                    ),
                  ),
                  CustomSingleChildLayout(
                    delegate: _MenuPlace(widget.at, widget.above, maxWidth: capW, maxHeight: capH, anchorRect: widget.anchorRect),
                    child: KeyedSubtree(key: _mainKey, child: RepaintBoundary(key: const ValueKey<String>('menu-panel'), child: panel)),
                  ),
                  if (_open != null && _openRect != null)
                    CustomSingleChildLayout(
                      delegate: _MenuPlace(
                        Offset(_openRect!.right + m.px(2), _openRect!.top - m.px(4)),
                        false,
                        flipX: _openRect!.left,
                        maxWidth: capW,
                        maxHeight: capH,
                      ),
                      child: MouseRegion(
                        onEnter: (_) => _cancelSubClose(),
                        child: KeyedSubtree(key: _subKey, child: RepaintBoundary(child: _panel(context, widget.entries[_open!].submenu!, sub: true))),
                      ),
                    ),
                  // Keeps the colours of the window below.
                  Positioned(left: 0, top: 0, width: 0, height: 0, child: ColoredBox(color: c.menu)),
                ],
              );
            },
          );
    if (t != null) {
      final inner = body;
      // 13 S28b: the theme of the opener as it is now (a theme change of the skin recolours the open menu)
      body = OpenerTheme(
        from: widget.opener,
        listExtra: false,
        child: Builder(
          builder: (ctx) {
            _skinCheck();
            return DefaultTextStyle(
              style: RehlswTheme.textOf(ctx).body.copyWith(color: RehlswTheme.of(ctx).text),
              child: inner,
            );
          },
        ),
      );
    }
    if (widget.native || widget.hostFocus != null) {
      return body;
    }
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: body,
    );
  }

  Widget _panel(BuildContext context, List<MenuEntry> entries, {required bool sub}) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    // a kit skin: the MenuPanel part, rows inset 1, MenuItem and MenuSeparator parts (13 S87)
    final panel = c.kit?.pick('MenuPanel');
    // 2003 Original: the old menu (13 S97g)
    final px = isPx2003(context);
    final maxPanelW = !widget.native && _roomW.isFinite ? math.max(120.0, _roomW - 16) : double.infinity;
    final rawMinW = m.px(sub ? 150 : widget.minWidth);
    final minPanelW = maxPanelW.isFinite ? math.min(rawMinW, maxPanelW) : rawMinW;
    Widget box({required Widget child}) => px
        ? ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxPanelW),
            child: ClipRect(child: Menu2003Box(child: child)),
          )
        : panel != null
        ? ConstrainedBox(
            constraints: BoxConstraints(minWidth: minPanelW, maxWidth: maxPanelW),
            child: KitBox(set: 'MenuPanel', pick: panel, padding: EdgeInsets.symmetric(horizontal: 1, vertical: m.px(4)), child: child),
          )
        : Container(
            constraints: BoxConstraints(minWidth: minPanelW, maxWidth: maxPanelW),
            // Menu: radius 4, rows from 4 inside the frame (the 1 px border counts; Dark draws it transparent).
            padding: EdgeInsets.all(m.px(4) - 1),
            decoration: BoxDecoration(
              color: c.menu,
              borderRadius: BorderRadius.circular(m.radiusMenu),
              border: Border.all(color: c.menuBorder),
              boxShadow: menuShadows(c),
            ),
            child: child,
          );
    var maxH = widget.native
        ? math.max(m.px(60), _room)
        : (widget.drop && !sub
            ? math.max(m.px(40), math.min(_room - m.px(8), _room - widget.at.dy - m.px(8)))
            : math.max(m.px(60), _room - m.px(8)));
    if (!widget.native && _room.isFinite) {
      final capH = math.max(120.0, _room - 16);
      final frameV = px ? 6.0 : m.px(8);
      maxH = math.min(maxH, math.max(60.0, capH - frameV));
    }
    if (!sub && widget.maxHeight != null) {
      final cap = widget.native ? _room : (_room.isFinite ? math.max(m.px(100), _room - m.px(48)) : widget.maxHeight!);
      maxH = math.min(maxH, math.min(widget.maxHeight!, cap));
    }
    // 13 S95b: the panel and its rows on whole device pixels, also at a place between pixels or a scroll offset with a
    // fraction (a long list opens at its current choice)
    if (!sub && _virtual) {
      final checks = entries.any((e) => e.checked != null);
      final pxTextX = entries.any((e) => e.icon != null) ? 40.0 : 22.0;
      final kit = c.kit;
      final rowH = _rowHeight(context);
      _lastRowH = rowH;
      final contentH = entries.length * rowH;
      final needsBar = contentH > maxH;
      final rawW = _virtualWidth(context, entries, checks: checks, px: px, pxTextX: pxTextX, kit: kit) + (needsBar ? scrollLaneOf(context) : 0);
      final innerMaxW = maxPanelW.isFinite ? math.max(100.0, maxPanelW - (px ? 2.0 : m.px(8))) : double.infinity;
      final w = math.min(rawW, innerMaxW);
      return PixelSnap(
        loose: false,
        child: box(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent && _mainScroll.hasClients) {
                  GestureBinding.instance.pointerSignalResolver.register(event, (_) {
                    if (!_mainScroll.hasClients) {
                      return;
                    }
                    final max = _mainScroll.position.maxScrollExtent;
                    if (max > 0) {
                      final dpr = MediaQuery.devicePixelRatioOf(context);
                      final next = ((_mainScroll.offset + event.scrollDelta.dy).clamp(0.0, max) * dpr).roundToDouble() / dpr;
                      _mainScroll.jumpTo(next.clamp(0.0, max));
                    }
                  });
                }
              },
              child: RepaintBoundary(
                child: ScrollLane(
                  controller: _mainScroll,
                  barKey: const ValueKey<String>('menu-scrollbar'),
                  builder: (context, ctl) => SingleChildScrollView(
                    controller: ctl,
                    child: PixelSnap(
                      loose: false,
                      child: SizedBox(
                        width: w,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: PixelSnap.each(<Widget>[
                            for (var i = 0; i < entries.length; i++)
                              RepaintBoundary(
                                child: _entryRow(context, entries, i, sub: false, checks: checks, px: px, pxTextX: pxTextX, kit: kit),
                              ),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return PixelSnap(
      loose: false,
      child: box(
        // a menu taller than the window scrolls (the game popup with every game; 05 L34 lane)
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: RepaintBoundary(
            child: ScrollLane(
              barKey: sub ? null : const ValueKey<String>('menu-scrollbar'),
              builder: (context, ctl) => SingleChildScrollView(
                controller: ctl,
                child: PixelSnap(loose: false, child: _rows(context, entries, sub: sub)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The rows of a menu panel.
  Widget _rows(BuildContext context, List<MenuEntry> entries, {required bool sub}) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final checks = entries.any((e) => e.checked != null);
    final kit = c.kit;
    final px = isPx2003(context);
    final pxTextX = entries.any((e) => e.icon != null) ? 40.0 : 22.0;
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        // each row on whole device pixels too: at a display scale of 125 or 150 % a row height falls between them
        children: PixelSnap.each(<Widget>[
          for (var i = 0; i < entries.length; i++)
            if (entries[i].label == null && px)
              const Menu2003Separator()
            else if (entries[i].label == null && kit?.pick('MenuSeparator') != null)
              KitBox(set: 'MenuSeparator', pick: kit!.pick('MenuSeparator')!, height: kit.sizeOf('MenuSeparator')!.height)
            else if (entries[i].label == null)
              Padding(
                padding: EdgeInsets.symmetric(vertical: m.px(4), horizontal: m.px(6)),
                child: SizedBox(height: 1, child: ColoredBox(color: c.menuSeparator)),
              )
            else
              RepaintBoundary(
                child: _entryRow(context, entries, i, sub: sub, checks: checks, px: px, pxTextX: pxTextX, kit: kit),
              ),
        ]),
      ),
    );
  }

  Widget _entryRow(
    BuildContext context,
    List<MenuEntry> entries,
    int i, {
    required bool sub,
    required bool checks,
    required bool px,
    required double pxTextX,
    required SkinKit? kit,
  }) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final rowWidget = _secondary(
      entries[i],
      Interactive(
        key: entries[i].key,
        onTap: !entries[i].enabled
            ? null
            : entries[i].submenu == null
            ? () => _pick(entries[i])
            : (sub ? null : () => _openSub(i)),
        builder: (context, s) {
          final e = entries[i];
          // the keyboard's choice takes the highlight from the current value
          final hot = e.enabled &&
              (s != Pointer.rest || (!sub && _open == i) || (sub ? (_inSub ? _subAt == i : e.selected) : (_key == null ? e.selected : _key == i)));
          if (px) {
            return Menu2003Row(entry: e, hot: hot, pressed: s == Pointer.pressed, textX: pxTextX);
          }
          if (kit != null && kit['MenuItem'] != null) {
            return _kitRow(context, kit, e, hot: hot, checks: checks);
          }
          final rowFg = e.heading || (e.dim && !hot)
              ? c.textMuted
              : (!e.enabled ? c.textDisabled : (hot ? c.onSelection : c.textSecondary));
          return Container(
            height: m.px(19),
            padding: EdgeInsets.only(left: m.px(checks ? 6 : (e.icon != null ? 6 : 10)), right: m.px(8)),
            decoration: BoxDecoration(color: hot ? c.selection : null, borderRadius: BorderRadius.circular(m.px(4))),
            child: Row(
              children: <Widget>[
                if (checks) ...<Widget>[
                  SizedBox(
                    width: m.px(16),
                    child: e.checked == true
                        ? SkinIcon(RehlswIcon.check, key: const ValueKey<String>('menu-check'), color: e.enabled ? (hot ? c.onSelection : c.text) : c.textDisabled)
                        : null,
                  ),
                  SizedBox(width: m.px(6)),
                ],
                if (e.indent > 0) SizedBox(width: e.indent),
                if (e.icon != null) ...<Widget>[
                  IconTheme(data: IconThemeData(color: rowFg), child: e.icon!),
                  SizedBox(width: m.px(6)),
                ],
                Expanded(
                  // MenuItem: text-secondary at rest, text when highlighted
                  child: Label(
                    e.label!,
                    raw: e.raw,
                    style: t.body,
                    color: rowFg,
                  ),
                ),
                if (e.trailing != null) ...<Widget>[SizedBox(width: m.px(16)), e.trailing!],
                if (e.shortcut != null) ...<Widget>[
                  SizedBox(width: m.px(16)),
                  Label(e.shortcut!, style: t.secondary, color: e.enabled ? (hot ? c.onSelection : c.textMuted) : c.textDisabled),
                  SizedBox(width: m.px(2)),
                ],
                if (e.submenu != null) ...<Widget>[SizedBox(width: m.px(16)), PText('\u203A', style: t.body.copyWith(color: hot ? c.onSelection : c.textSecondary))],
              ],
            ),
          );
        },
      ),
    );
    if (sub || _virtual) {
      return rowWidget;
    }
    return MouseRegion(
      key: _keys[i],
      onEnter: (_) {
        final nextOpen = entries[i].enabled && entries[i].submenu != null ? i : null;
        if (nextOpen == null) {
          if (_open == null && !_inSub && _subAt == null) {
            return;
          }
          _subCloseTimer ??= Timer(const Duration(milliseconds: 200), () {
            _subCloseTimer = null;
            if (mounted && !_closing) {
              _closeSub();
            }
          });
          return;
        }
        _cancelSubClose();
        final box = _keys[i].currentContext?.findRenderObject() as RenderBox?;
        final nextRect = box == null
            ? null
            : box.localToGlobal(Offset.zero, ancestor: this.context.findRenderObject()) & box.size;
        if (_open == nextOpen && _openRect == nextRect && !_inSub && _subAt == null) {
          return;
        }
        setState(() {
          _inSub = false;
          _subAt = null;
          _open = nextOpen;
          // measured in the whole menu layer (this.context), not in the panel's scroll lane
          _openRect = nextRect;
        });
        if (widget.native && box != null) {
          _openNativeSubmenu(nextOpen, entries[nextOpen].submenu!, box);
        }
      },
      child: rowWidget,
    );
  }

  /// A menu row of a kit skin: the MenuItem part (hover the strong fill, white text), label at its place.
  Widget _kitRow(BuildContext context, SkinKit kit, MenuEntry e, {required bool hot, required bool checks}) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final state = !e.enabled ? 'Disabled' : (hot ? 'Hover' : 'Rest');
    final pick = kit.pick('MenuItem', <String, String>{
      'Submenu': e.submenu != null ? 'Yes' : 'No',
      'Checked': e.checked == true ? 'Yes' : 'No',
      'State': state,
    })!;
    final lk = pick.text(c, 'Label');
    final style = lk == null ? t.body : kitTextStyle(context, lk, t.body);
    final fg = e.heading || (e.dim && !hot) ? c.textMuted : (style.color ?? c.text);
    final check = pick.text(c, 'Check');
    final row = Row(
      children: <Widget>[
        if (e.indent > 0) SizedBox(width: e.indent),
        if (e.icon != null) ...<Widget>[
          IconTheme(data: IconThemeData(color: fg), child: e.icon!),
          SizedBox(width: m.px(6)),
        ],
        Expanded(child: Label(e.label!, raw: e.raw, style: style, color: fg)),
        if (e.trailing != null) ...<Widget>[SizedBox(width: m.px(16)), e.trailing!],
        if (e.shortcut != null) ...<Widget>[
          SizedBox(width: m.px(16)),
          Label(e.shortcut!, style: t.secondary, color: hot ? fg : c.textMuted),
          SizedBox(width: m.px(2)),
        ],
      ],
    );
    return KitBox(
      set: 'MenuItem',
      pick: pick,
      height: m.heightMenuRow,
      padding: EdgeInsets.only(left: e.icon != null && !checks ? m.px(6) : (lk?.x ?? m.px(10)), right: m.px(8) + (e.submenu != null ? m.px(10) : 0)),
      child: e.checked != true
          ? row
          : Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                row,
                Positioned(
                  left: (check?.x ?? 5) - (lk?.x ?? 18),
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: SkinIcon(RehlswIcon.check, key: const ValueKey<String>('menu-check'), size: 12, color: check?.color.of(c) ?? fg),
                  ),
                ),
              ],
            ),
    );
  }
}

class _MenuPlace extends SingleChildLayoutDelegate {
  _MenuPlace(this.at, this.above, {this.flipX, this.maxWidth, this.maxHeight, this.anchorRect});

  final Offset at;
  final bool above;

  /// Left edge to open to when there is no room on the right (submenus).
  final double? flipX;
  final double? maxWidth;
  final double? maxHeight;
  final Rect? anchorRect;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) {
    final loose = c.loosen();
    final mw = maxWidth == null ? loose.maxWidth : math.min(loose.maxWidth, maxWidth!);
    final mh = maxHeight == null ? loose.maxHeight : math.min(loose.maxHeight, maxHeight!);
    return BoxConstraints(maxWidth: mw, maxHeight: mh);
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = at.dx;
    if (x + child.width > size.width) {
      x = flipX != null ? flipX! - child.width : size.width - child.width;
    }
    var y = above ? at.dy - child.height : at.dy;
    if (above && y < 0) {
      final below = anchorRect != null ? anchorRect!.bottom + 2 : at.dy;
      if (below + child.height <= size.height || (size.height - below) > at.dy) {
        y = below;
      }
    } else if (!above && y + child.height > size.height) {
      if (anchorRect != null) {
        final aboveY = anchorRect!.top - 2 - child.height;
        if (aboveY >= 0 || anchorRect!.top > (size.height - anchorRect!.bottom)) {
          y = aboveY;
        } else {
          y = size.height - child.height;
        }
      } else {
        y = size.height - child.height;
      }
    }
    return Offset(
      x.clamp(0.0, math.max(0.0, size.width - child.width)).toDouble(),
      y.clamp(0.0, math.max(0.0, size.height - child.height)).toDouble(),
    );
  }

  @override
  bool shouldRelayout(_MenuPlace old) =>
      old.at != at || old.above != above || old.flipX != flipX || old.maxWidth != maxWidth || old.maxHeight != maxHeight || old.anchorRect != anchorRect;
}

/// Shows [message] in a tooltip after the pointer rests on [child] for 500 ms; null shows nothing.
class HoverTip extends StatefulWidget {
  const HoverTip({super.key, required this.message, required this.child, this.raw = false});

  final String? Function() message;
  final Widget child;
  final bool raw;

  @override
  State<HoverTip> createState() => _HoverTipState();
}

class _HoverTipState extends State<HoverTip> {
  OverlayEntry? _entry;
  OverlayState? _overlay;
  Timer? _wait;
  Offset _globalAt = Offset.zero;
  Offset _at = Offset.zero;
  String? _text;

  void _hide() {
    _wait?.cancel();
    _wait = null;
    final e = _entry;
    final o = _overlay;
    _entry = null;
    _overlay = null;
    if (e != null && o != null && o.mounted) {
      e.remove();
      e.dispose();
    }
  }

  @override
  void didUpdateWidget(HoverTip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_entry != null) {
      final s = widget.message();
      if (s == null || s.isEmpty) {
        _hide();
      } else if (s != _text) {
        _text = s;
        _entry?.markNeedsBuild();
      }
    }
  }

  @override
  void dispose() {
    _hide();
    super.dispose();
  }

  Widget _buildTip(BuildContext _) => OpenerTheme(
    from: context,
    child: Builder(
      builder: (ctx) {
        final theme = RehlswTheme.of(ctx);
        final m = RehlswTheme.metricsOf(ctx);
        final t = RehlswTheme.textOf(ctx);
        final tip = theme.kit?.pick('Tooltip');
        final tipText = tip?.text(theme);
        return CustomSingleChildLayout(
          delegate: _MenuPlace(_at + Offset(0, m.px(20)), false),
          child: IgnorePointer(
            // a kit skin: the Tooltip part (13 S87)
            child: tip != null
                ? KitBox(
                    set: 'Tooltip',
                    pick: tip,
                    padding: EdgeInsets.symmetric(horizontal: m.px(7), vertical: m.px(2)),
                    child: PText(
                      _text ?? '',
                      raw: widget.raw,
                      style: tipText == null ? t.secondary.copyWith(color: theme.tooltipText) : kitTextStyle(ctx, tipText, t.secondary),
                    ),
                  )
                : Container(
                    padding: EdgeInsets.symmetric(horizontal: m.px(8), vertical: m.px(3)),
                    decoration: BoxDecoration(color: theme.tooltip, borderRadius: BorderRadius.circular(m.px(4))),
                    child: PText(_text ?? '', raw: widget.raw, style: t.secondary.copyWith(color: theme.tooltipText)),
                  ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) => MouseRegion(
    onHover: (e) {
      _globalAt = e.position;
      _hide();
      _wait = Timer(const Duration(milliseconds: 500), () {
        final s = widget.message();
        if (!mounted || s == null || s.isEmpty) {
          return;
        }
        final overlay = popupOverlayMaybeOf(context);
        if (overlay == null) {
          return;
        }
        final ob = overlay.context.findRenderObject() as RenderBox?;
        _at = ob == null || !ob.hasSize ? _globalAt : ob.globalToLocal(_globalAt);
        _text = s;
        final entry = OverlayEntry(builder: _buildTip);
        _overlay = overlay;
        _entry = entry;
        overlay.insert(entry);
      });
    },
    onExit: (_) => _hide(),
    child: Listener(onPointerDown: (_) => _hide(), child: widget.child),
  );
}

/// The menus of a bar of words (File, View ...): one is open at a time; while one is open the mouse over another word
/// opens that one. The bar gives each word the key of [keyOf] and its builders in [menus].
class MenuBarHover {
  final Map<String, GlobalKey> _keys = <String, GlobalKey>{};
  Map<String, List<MenuEntry> Function()> menus = const <String, List<MenuEntry> Function()>{};

  /// The word whose menu is open.
  String? open;
  VoidCallback? _close;
  bool _gone = false;

  GlobalKey keyOf(String word) => _keys.putIfAbsent(word, () => GlobalKey(debugLabel: 'menu-bar:$word'));

  void dispose() {
    _gone = true;
    final c = _close;
    _close = null;
    c?.call();
  }

  /// A click on [word]: opens its menu, or closes it when it is the open one.
  void toggle(BuildContext context, String word, List<MenuEntry> Function() build, {required VoidCallback changed, double minWidth = 180}) {
    if (open == word) {
      final c = _close;
      _close = null;
      open = null;
      changed();
      c?.call();
      return;
    }
    if (OpenPopups.consumeToggleGuard((this, word))) {
      return;
    }
    _show(context, word, changed, minWidth);
  }

  /// While any menu of this bar is open, hovering another word switches to that word's menu.
  void hoverWord(BuildContext context, String word, {required VoidCallback changed, double minWidth = 180}) {
    if (open != null && open != word && menus.containsKey(word)) {
      _show(context, word, changed, minWidth);
    }
  }

  void _show(BuildContext context, String word, VoidCallback changed, double minWidth) {
    final build = menus[word];
    final box = _keys[word]?.currentContext?.findRenderObject() as RenderBox?;
    if (build == null || box == null || !box.hasSize || !context.mounted) {
      return;
    }
    final prev = _close;
    _close = null;
    prev?.call();
    open = word;
    changed();
    final anchorRect = box.localToGlobal(Offset.zero) & box.size;
    late final VoidCallback handle;
    handle = showMenuAt(
      context,
      box.localToGlobal(Offset(0, box.size.height)),
      build(),
      minWidth: minWidth,
      anchorRect: anchorRect,
      openerToken: (this, word),
      onSide: (dir) {
        final words = menus.keys.toList();
        final i = words.indexOf(word);
        if (i >= 0 && words.isNotEmpty) {
          _show(context, words[(i + dir) % words.length], changed, minWidth);
        }
      },
      onBackdropHover: (at) {
        for (final e in _keys.entries) {
          final b = e.value.currentContext?.findRenderObject() as RenderBox?;
          if (e.key != open && b != null && b.hasSize && (b.localToGlobal(Offset.zero) & b.size).contains(at)) {
            _show(context, e.key, changed, minWidth);
            return;
          }
        }
      },
      onClosed: () {
        if (identical(_close, handle)) {
          _close = null;
          open = null;
          if (!_gone) {
            changed();
          }
        }
      },
    );
    _close = handle;
  }
}

/// Measures and reveals a native submenu popup hosted in slot 1.
class _NativeSubmenuSizer extends StatefulWidget {
  const _NativeSubmenuSizer({
    required this.generation,
    required this.margins,
    required this.initialWidth,
    required this.initialHeight,
    required this.initialMaxHeight,
    required this.builder,
  });

  final int generation;
  final EdgeInsets margins;
  final double initialWidth;
  final double initialHeight;
  final double initialMaxHeight;
  final Widget Function(BuildContext context, double maxHeight) builder;

  @override
  State<_NativeSubmenuSizer> createState() => _NativeSubmenuSizerState();
}

class _NativeSubmenuSizerState extends State<_NativeSubmenuSizer> {
  late double _curW = widget.initialWidth;
  late double _curH = widget.initialHeight;
  late double _maxH = widget.initialMaxHeight;
  bool _revealed = false;
  bool _revealPending = false;

  void _onSize(Size measured) {
    if (!mounted) {
      return;
    }
    final w = measured.width.ceilToDouble();
    final h = measured.height.ceilToDouble();
    if (w <= 0 || h <= 0) {
      return;
    }
    if (!_revealed) {
      if (_revealPending) {
        return;
      }
      _revealPending = true;
      if ((w - _curW).abs() > 1 || (h - _curH).abs() > 1) {
        _curW = w;
        _curH = h;
        unawaited(_resizeAndReveal(w, h));
      } else {
        _scheduleReveal();
      }
      return;
    }
    if ((w - _curW).abs() > 1 || (h - _curH).abs() > 1) {
      _curW = w;
      _curH = h;
      unawaited(_resize(w, h));
    }
  }

  Future<void> _resize(double w, double h) async {
    final res = await NativePopup.instance.resize(1, width: w, height: h, generation: widget.generation);
    if (!mounted || res == null) {
      return;
    }
    if (res.maxHeight > 0 && res.maxHeight < h - 1 && (res.maxHeight - _maxH).abs() > 1) {
      setState(() => _maxH = res.maxHeight);
    }
  }

  Future<void> _resizeAndReveal(double w, double h) async {
    await _resize(w, h);
    if (!mounted) {
      return;
    }
    _scheduleReveal();
  }

  void _scheduleReveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _revealed) {
        return;
      }
      _revealed = true;
      unawaited(NativePopup.instance.reveal(1, generation: widget.generation));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: widget.margins,
    child: Align(
      alignment: Alignment.topLeft,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: 0,
        maxWidth: 1600,
        minHeight: 0,
        maxHeight: _maxH,
        child: ReportSize(
          onSize: _onSize,
          child: widget.builder(context, _maxH),
        ),
      ),
    ),
  );
}
