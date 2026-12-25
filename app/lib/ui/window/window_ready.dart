import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/host_bridge.dart' show PerfProbe;
import 'native_window.dart';
import 'window_timing.dart';
import 'window_views.dart';

/// 13 S52c: a further window opens unseen (the runner cloaks it, 1.5 s at most) and shows once its content is drawn,
/// never its frame first, then an empty page, then the content.
class WindowReady extends StatefulWidget {
  const WindowReady({super.key, required this.child});

  final Widget child;

  /// A dialog window (kind `dialog:` or `options:`) runs its dialog after its first frame: it shows itself through [show] then, never
  /// with its empty page.
  static bool waitsForDialog(NativeWindow window) => WindowViews.hostsDialog(WindowViews.instance.kindOf(window.viewId));

  /// The windows shown, in order (tests).
  @visibleForTesting
  static final List<NativeWindow> debugShown = <NativeWindow>[];

  /// Shows [window] once its content is drawn: the content's frame, the frame of parts sized after it (the ground of a
  /// dialog that fits its content; a ground is drawn in the frame it is made in, 13 S52g), then one more.
  static Future<void> show(NativeWindow window, {String why = ''}) async {
    await _frame();
    await _frame();
    await _frame();
    assert(() {
      debugShown.add(window);
      return true;
    }());
    WindowTiming.shown(window.viewId);
    PerfProbe.note('window shown ${window.viewId} $why');
    await window.uncloak();
  }

  /// The end of the next frame; one is asked for (endOfFrame asks for none while a frame's callbacks run).
  static Future<void> _frame() {
    final f = WidgetsBinding.instance.endOfFrame;
    WidgetsBinding.instance.scheduleFrame();
    return f;
  }

  @override
  State<WindowReady> createState() => _WindowReadyState();
}

class _WindowReadyState extends State<WindowReady> {
  NativeWindow? _win;
  bool _done = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_win != null) {
      return;
    }
    _win = NativeWindow.of(context);
    // the view is blank until the runner answered with its kind: decide once that is known
    WidgetsBinding.instance.addPostFrameCallback((_) => _decide());
  }

  void _decide() {
    final w = _win;
    if (_done || w == null || !mounted) {
      return;
    }
    if (WindowViews.instance.kindOf(w.viewId) == null && w.viewId != 0) {
      WindowViews.instance.addListener(_kindKnown);
      return;
    }
    _done = true;
    if (!WindowReady.waitsForDialog(w)) {
      unawaited(WindowReady.show(w, why: 'view'));
    }
  }

  void _kindKnown() {
    WindowViews.instance.removeListener(_kindKnown);
    // its content builds in the next frame
    WidgetsBinding.instance.addPostFrameCallback((_) => _decide());
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    WindowViews.instance.removeListener(_kindKnown);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
