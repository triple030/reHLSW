import 'dart:async';

import 'package:flutter/widgets.dart';

import 'native_window.dart';

/// The main window's size is being dragged: [active] from the first new size until it stood still for [settle]. Parts that
/// are costly to build at every step keep their last layout meanwhile (the server list) and build once at the end.
/// Started by the app only, while tests start it themselves.
class ResizeWatch with WidgetsBindingObserver {
  ResizeWatch._();

  static final ResizeWatch instance = ResizeWatch._();

  static const Duration settle = Duration(milliseconds: 90);

  /// True while the size changes.
  final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  bool _on = false;
  Size? _last;
  Timer? _wait;

  void start() {
    if (_on) {
      return;
    }
    _on = true;
    _last = _size();
    WidgetsBinding.instance.addObserver(this);
    NativeWindow.instance.clientSize.addListener(didChangeMetrics);
  }

  void stop() {
    if (!_on) {
      return;
    }
    _on = false;
    _wait?.cancel();
    _wait = null;
    active.value = false;
    WidgetsBinding.instance.removeObserver(this);
    NativeWindow.instance.clientSize.removeListener(didChangeMetrics);
  }

  // the client size while the runner sizes the view in steps (LiveSize), else the view
  Size? _size() => NativeWindow.instance.clientSize.value ?? WidgetsBinding.instance.platformDispatcher.implicitView?.physicalSize;

  @override
  void didChangeMetrics() {
    final s = _size();
    if (s == null || s == _last) {
      return;
    }
    _last = s;
    touch();
  }

  /// A size changed that the view does not tell (the window on a page, dragged by its edge). Nothing before [start].
  void touch() {
    if (!_on) {
      return;
    }
    active.value = true;
    _wait?.cancel();
    _wait = Timer(settle, () {
      _wait = null;
      active.value = false;
    });
  }
}
