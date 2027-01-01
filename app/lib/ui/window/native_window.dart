import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/desktop_platform.dart' show DesktopPlatform, NativeFileDialogUnsupported;
import '../../core/lang.dart';
import '../../core/start_windows.dart';
import 'host_platform.dart' if (dart.library.io) 'host_platform_io.dart' as host_platform;
import 'window_timing.dart';
import 'window_views.dart';

export '../../core/desktop_platform.dart' show NativeFileDialogUnsupported;

/// Talks to a frameless window of the Windows runner (`windows/runner/frameless.cpp`): the main window on
/// "rehlsw/window", further windows of the same engine (Games, `view_window.cpp`) on "rehlsw/window/VIEW".
/// Other systems keep their own frame; the calls do nothing there.
class NativeWindow {
  NativeWindow._(String name, [this.viewId = 0]) : _channel = MethodChannel(name) {
    if (hasChannel) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'maximized' && call.arguments is bool) {
          maximized.value = call.arguments as bool;
        } else if (call.method == 'composited' && call.arguments is bool) {
          composited.value = call.arguments as bool;
        } else if (call.method == 'moved' && call.arguments is Map) {
          final m = call.arguments as Map;
          final x = m['x'], y = m['y'];
          if (x is num && y is num && x.isFinite && y.isFinite) {
            onMoved?.call(x.toDouble(), y.toDouble());
          }
          final w = m['width'], h = m['height'];
          if (w is num && h is num && w.isFinite && h.isFinite && w >= 200 && h >= 200) {
            lastSize = Size(w.toDouble(), h.toDouble());
            onResized?.call(w.toDouble(), h.toDouble());
          }
        } else if (call.method == 'trayAction' && call.arguments is String) {
          onTrayAction?.call(call.arguments as String);
        } else if (call.method == 'clientSize' && call.arguments is Map) {
          _clientSizeGen++;
          clientSize.value = _size(call.arguments as Map<Object?, Object?>);
        } else if (call.method == 'shown') {
          showCount.value++;
        } else if (call.method == 'closeAsked') {
          onCloseAsked?.call();
        } else if (call.method == 'exit' || call.method == 'closeRequested') {
          final cb = onExitRequested;
          if (cb != null) {
            cb();
          } else {
            onTrayAction?.call('exit');
          }
        } else if (call.method == 'dropFiles') {
          final l = droppedPaths(call.arguments);
          if (l.isNotEmpty) {
            _onDrop?.call(l);
          }
        }
        return null;
      });
    }
  }

  static NativeWindow _initMain() {
    final w = NativeWindow._('rehlsw/window');
    DesktopPlatform.nativeFileDialog ??= w.fileDialog;
    return w;
  }

  /// The main window.
  static final NativeWindow instance = _initMain();
  static final Map<int, NativeWindow> _views = <int, NativeWindow>{};

  /// The window of the view [context] is drawn in.
  static NativeWindow of(BuildContext context) {
    final id = View.maybeOf(context)?.viewId;
    final implicit = PlatformDispatcher.instance.implicitView?.viewId;
    if (id == null || id == implicit) {
      return instance;
    }
    return _views.putIfAbsent(id, () => NativeWindow._('rehlsw/window/$id', id));
  }

  final MethodChannel _channel;

  /// The view id of this window; 0 = the main window.
  final int viewId;

  /// A further window of its own (Games, Server info, Settings, Game Options, a dialog window): what fills it moves
  /// it by its title bar (13 S52j). False for the main window, which a dialog laid over it never moves.
  bool get further => viewId != 0;

  /// Ctrl+Shift+W (13 S30a): every further window closes, the main window goes to the notification area.
  static void closeAll() {
    _closeFurther(forGame: false);
    unawaited(instance.close());
  }

  /// Every further window but dialog windows (they close through their own buttons, 13 S30a, S52i); [forGame]: the
  /// Games window stays remembered (S41).
  static void _closeFurther({required bool forGame}) {
    for (final w in _views.values.toList()) {
      final kind = WindowViews.instance.kindOf(w.viewId);
      if (!WindowViews.hostsDialog(kind)) {
        if (forGame && kind == 'games' && WindowViews.instance.isOpen(kind!)) {
          StartWindows.closingForGame('Games');
        }
        unawaited(w.close());
      }
    }
  }

  /// "Close all windows when a game starts" (13 S41a): the main window to the notification area without the notice,
  /// then the further windows as [closeAll]; remembered windows stay (S41). Nothing when the runner has no tray icon.
  static Future<void> closeForGame() async {
    StartWindows.quietHide = true;
    if (!await instance.hideToTray()) {
      StartWindows.quietHide = false;
      return;
    }
    _closeFurther(forGame: true);
  }

  /// The window of a further view by its id (check runs).
  static NativeWindow view(int id) => _views.putIfAbsent(id, () => NativeWindow._('rehlsw/window/$id', id));

  /// Releases the cached channel wrapper and taskbar title metadata for a closed further view.
  static void forgetView(int id) {
    final w = _views.remove(id);
    if (w != null) {
      w
        ..onMoved = null
        ..onResized = null
        ..onTrayAction = null
        ..onCloseAsked = null
        ..onExitRequested = null
        .._onDrop = null;
      if (hasChannel) {
        w._channel.setMethodCallHandler(null);
      }
    }
    _titles.remove(id);
  }

  /// True where the app draws its own frame.
  static bool get custom => !kIsWeb && host_platform.isWindowsHost;

  /// True where the native runner implements the `rehlsw/window` method channel (Windows and Linux).
  static bool get hasChannel => !kIsWeb && (host_platform.isWindowsHost || host_platform.isLinuxHost);

  /// True where the runner can open further top-level windows (Games, Settings, Server info, Sources, dialogs).
  static bool get multiWindow => hasChannel;

  /// True when an engine is active and [openWindow] can create a native further view (false in widget tests).
  static bool get canOpenFurther =>
      multiWindow &&
      (PlatformDispatcher.instance.engineId != null ||
          debugEngineId != null ||
          (host_platform.isLinuxHost && !host_platform.isFlutterTest));

  /// How much shorter the active skin's title bar is than reHLSW's (13 S90: 32 - 22 = 10 under a kit
  /// skin's bar); a further window opens that much lower, its content keeps its place under the bar.
  static double heightShift = 0;

  final ValueNotifier<bool> maximized = ValueNotifier<bool>(false);

  /// False when the runner has no per-pixel window transparency (non-composited X11 or Windows without DWM/DirectComposition).
  final ValueNotifier<bool> composited = ValueNotifier<bool>(!kIsWeb);

  /// Incremented whenever the native window is restored from minimized or tray-hidden state.
  final ValueNotifier<int> showCount = ValueNotifier<int>(0);

  /// The client area in physical px while the runner sizes the Flutter view in steps (`liveSize`): the app lays out at
  /// this size ([LiveSize]); null: the view is the client area.
  final ValueNotifier<Size?> clientSize = ValueNotifier<Size?>(null);
  int _clientSizeGen = 0;

  static Size? _size(Map<Object?, Object?> m) {
    final w = m['width'], h = m['height'];
    return w is int && h is int && w > 0 && h > 0 && w <= 32768 && h <= 32768 ? Size(w.toDouble(), h.toDouble()) : null;
  }

  /// The runner sizes this window's view in steps from now on and tells the client size ([clientSize]).
  Future<void> liveSize() async {
    final gen = _clientSizeGen;
    final r = await _call('liveSize');
    if (r is Map && _clientSizeGen == gen) {
      clientSize.value = _size(r);
    }
  }

  void Function(List<String> files)? _onDrop;

  /// 08 G50: files dropped on this window reach [onDrop] (null: the window takes no drops; the runner shows no drop
  /// cursor then).
  void acceptDrops(void Function(List<String> files)? onDrop) {
    _onDrop = onDrop;
    unawaited(_call('acceptFiles', onDrop != null));
  }

  /// A drop as the runner sent it, checked again (16 X91c): at most 16 paths of 1 to 1024 characters without control
  /// characters; anything else is left out.
  static List<String> droppedPaths(Object? args) => <String>[
    if (args is List)
      for (final x in args.take(16))
        if (x is String && x.isNotEmpty && x.length <= 1024 && !x.codeUnits.any((c) => c < 0x20)) x,
  ];

  /// Tests: a drop as from the runner.
  @visibleForTesting
  void debugDrop(Object? args) {
    final l = droppedPaths(args);
    if (l.isNotEmpty) {
      _onDrop?.call(l);
    }
  }

  /// The window was moved: the visible top left (logical px). Windows that remember their place keep it.
  void Function(double x, double y)? onMoved;

  /// The window was resized (non-maximized): the visible width and height (logical px).
  void Function(double w, double h)? onResized;

  /// The size of the window as the runner last told it (13 S100n); null: none told yet.
  Size? lastSize;

  /// System tray action from the runner ("open", "servers", "games", "settings", "exit", "hiddenToTray").
  void Function(String action)? onTrayAction;

  /// Direct exit or close request from the native runner ("exit", "closeRequested").
  VoidCallback? onExitRequested;

  /// Opens a native file or folder dialog on the runner ("open", "save", or "folder").
  /// Returns the selected path, or null when the user cancels.
  /// Throws [NativeFileDialogUnsupported] when the runner channel is unavailable or unsupported.
  Future<String?> fileDialog({
    required String mode,
    required String title,
    String? initialDir,
    String? defaultName,
    List<String> extensions = const <String>[],
  }) async {
    if (!hasChannel) {
      throw const NativeFileDialogUnsupported('no channel');
    }
    final args = <String, Object>{
      'mode': mode,
      'title': title,
      if (initialDir != null && initialDir.isNotEmpty) 'initialDir': initialDir,
      if (defaultName != null && defaultName.isNotEmpty) 'defaultName': defaultName,
      if (extensions.isNotEmpty) 'extensions': extensions,
    };
    try {
      final r = await _channel.invokeMethod<Object?>('fileDialog', args);
      if (r is String) {
        final trimmed = r.trim();
        return trimmed.isEmpty ? null : trimmed;
      }
      return null;
    } on MissingPluginException catch (e) {
      throw NativeFileDialogUnsupported(e.message ?? 'missing plugin');
    } on PlatformException catch (e) {
      throw NativeFileDialogUnsupported(e.message ?? e.code);
    } on FlutterError catch (e) {
      throw NativeFileDialogUnsupported(e.message);
    }
  }

  Future<Object?> _call(String method, [Object? args]) async {
    if (!hasChannel) {
      return null;
    }
    try {
      return await _channel.invokeMethod<Object?>(method, args);
    } on MissingPluginException {
      // no runner behind the channel (tests)
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Shadow margins (logical px) and the width of the resize band around the visible edge; [min] the smallest visible
  /// window. [grip] 0: a window of a fixed size, which the system neither sizes, maximizes nor snaps (13 S52n).
  /// [lockWidth]: only the height can be dragged (08 GD5a).
  Future<void> setFrame(EdgeInsets margins, double grip, {Size min = const Size(1000, 600), bool lockWidth = false}) async {
    final r = await _call('setFrame', <String, double>{
      'left': margins.left,
      'top': margins.top,
      'right': margins.right,
      'bottom': margins.bottom,
      'grip': grip,
      'minWidth': min.width,
      'minHeight': min.height,
      'lockWidth': lockWidth ? 1 : 0,
    });
    if (r is bool && composited.value != r) {
      composited.value = r;
    }
  }

  Future<void> startDrag() => _call('startDrag');

  /// New visible size (logical px); the top left stays (Server info: Cvars widens it to the right).
  /// [centre]: then in the middle of its screen (dialog windows).
  /// [at]: the kept visible top left (main window, 13 S51); the runner takes it when it lies on a monitor, else centres.
  Future<void> setSize(Size size, {bool centre = false, Offset? at}) => hasChannel ? _call('setSize', sizeArgs(size, centre: centre, at: at)) : Future<void>.value();

  /// The arguments of [setSize] for the runner.
  @visibleForTesting
  static Map<String, Object> sizeArgs(Size size, {bool centre = false, Offset? at}) => <String, Object>{
    'width': size.width,
    'height': size.height,
    'centre': centre,
    'x': ?at?.dx,
    'y': ?at?.dy,
  };
  Future<void> minimize() => _call('minimize');
  Future<void> toggleMaximize() => _call('toggleMaximize');
  Future<void> close() => hasChannel ? _call('close') : Future<void>.value();
  Future<void> activate() => _call('activate');

  /// The system handle of this window (the owner of a file dialog it opens, 13 S52i); 0 where there is none.
  Future<int> handle() async {
    final r = await _call('handle');
    return r is int ? r : 0;
  }

  /// 13 S52m: the system asks to close this window (Alt+F4, the taskbar, the system menu) and the window stays; set
  /// while [askClose] is on.
  VoidCallback? onCloseAsked;

  /// [on]: a close by the system goes to [onCloseAsked] and the window stays (dialog windows); [close] still closes it.
  Future<void> askClose(bool on) => _call('askClose', on);

  Future<void> setSmooth(bool on) => _call('setSmooth', on);
  Future<void> uncloak() => _call('uncloak');
  /// True when the window went to the notification area (false: no tray icon, the window stays).
  Future<bool> hideToTray() async => await _call('hideToTray') == true;

  /// 13 S45b: before the first frame, the start plan keeps the main window in the tray.
  Future<void> startHidden() => _call('startHidden');

  /// 13 S45c: the tray menu as data (id, label, checked; an empty id is a group line).
  Future<void> setTrayMenu(List<Map<String, Object>> entries) => _call('setTrayMenu', entries);
  Future<void> exitApp() => _call('exitApp');

  /// A further top-level window of this engine (main window only): its view id, null when there is none (tests, other
  /// systems). An open window of the same [kind] comes to the front. [at]: the visible top left; null: beside this window.
  /// [centre]: in the middle of the screen (every window but Servers and Games); [title] the taskbar name.
  /// Sizes are laid out for the reHLSW title bar ([heightShift] less with a kit skin's shorter bar, 13 S90).
  /// [modalTo]: the new window is modal to that window (13 S52a). [fill]: the values of the placeholders of [title]
  /// (a server's name), never translated ([taskbarName]).
  Future<int?> openWindow(String kind, Size size,
      {Offset? at, bool centre = false, Offset shift = Offset.zero, String? title, bool translate = true, Map<String, String>? fill, NativeWindow? modalTo}) async {
    if (!hasChannel) {
      return null;
    }
    final engine =
        PlatformDispatcher.instance.engineId ?? debugEngineId ?? (host_platform.isLinuxHost && !host_platform.isFlutterTest ? 0 : null);
    if (engine == null) {
      return null;
    }
    final resolvedTitle = title == null ? '' : taskbarName(title, translate: translate, fill: fill);
    final r = await _call('openWindow',
        openArgs(engine, kind, size, at: at, centre: centre, shift: shift, title: title, translate: translate, fill: fill, modalTo: modalTo));
    final id = r is int ? r : null;
    if (id != null) {
      // a view known already is an open window the runner brought to the front: it shows no more, so it is not timed
      final made = WindowViews.instance.kindOf(id) == null;
      WindowViews.instance.opened(id, kind);
      if (made) {
        WindowTiming.opened(id, kind, title: resolvedTitle);
      }
      if (title != null) {
        _titles[id] = (title: title, translate: translate, fill: fill);
        if (!_follows) {
          _follows = true;
          Lang.changes.addListener(_retitle);
        }
      }
    }
    return id;
  }

  /// Names this window in the taskbar again (06 S0e: a server's name arrived): [title] translated, [fill] raw, as at
  /// [openWindow]; kept for a change of language.
  Future<void> rename(String title, {Map<String, String>? fill}) {
    _titles[viewId] = (title: title, translate: true, fill: fill);
    if (!_follows) {
      _follows = true;
      Lang.changes.addListener(_retitle);
    }
    return _call('setTitle', taskbarName(title, fill: fill));
  }

  /// The taskbar names of the further windows as they were asked (13 S45c): named again when the language changes.
  static final Map<int, ({String title, bool translate, Map<String, String>? fill})> _titles =
      <int, ({String title, bool translate, Map<String, String>? fill})>{};
  static bool _follows = false;

  static void _retitle() {
    for (final e in _titles.entries.toList()) {
      if (WindowViews.instance.closed(e.key)) {
        _titles.remove(e.key);
        continue;
      }
      final t = e.value;
      unawaited(view(e.key)._call('setTitle', taskbarName(t.title, translate: t.translate, fill: t.fill)));
    }
  }

  static final RegExp _place = RegExp(r'\{(\w+)\}');

  /// 13 S45c: a taskbar name in the language in use: [title] translated unless [translate] is false, then its
  /// placeholders given in [fill] replaced in one pass (a value is never translated nor read as a placeholder).
  static String taskbarName(String title, {bool translate = true, Map<String, String>? fill}) {
    final t = translate ? tr(title) : title;
    return fill == null ? t : t.replaceAllMapped(_place, (m) => fill[m[1]!] ?? m[0]!);
  }

  /// Tests: the engine [openWindow] names where the test binding has none (null: no further windows).
  @visibleForTesting
  static int? debugEngineId;

  /// The arguments of [openWindow] for the runner.
  @visibleForTesting
  static Map<String, Object> openArgs(int engine, String kind, Size size,
          {Offset? at, bool centre = false, Offset shift = Offset.zero, String? title, bool translate = true, Map<String, String>? fill, NativeWindow? modalTo}) =>
      <String, Object>{
        'engine': engine,
        'kind': kind,
        'width': size.width,
        'height': size.height - heightShift,
        'x': at?.dx ?? -100000.0,
        'y': at?.dy ?? -100000.0,
        'centre': centre,
        'dx': shift.dx,
        'dy': shift.dy,
        // 13 S45c: the taskbar name in the language in use; [translate] false for names (servers, people)
        'title': ?(title == null ? null : taskbarName(title, translate: translate, fill: fill)),
        'modalOwner': ?modalTo?.viewId,
      };
}
