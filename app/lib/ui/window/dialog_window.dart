import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/host_bridge.dart' show PerfProbe;
import '../../theme/theme.dart';
import '../widgets/controls.dart' show DialogEscapes;
import 'native_window.dart';
import 'window_ready.dart';
import 'window_timing.dart';
import 'window_views.dart';

export '../widgets/report_size.dart';

/// True in the program: dialogs (Game Options, Add a game, the install windows) open as their own windows in the middle of
/// the screen. Tests and check runs keep them inside the calling window.
bool dialogWindows = false;

/// Zone key set while a dialog run fell back to the calling window because native openWindow returned null,
/// preventing nested dialog helpers (e.g. showWindowDialog inside flows.install) from recursing infinitely.
const Object _inFallbackDialogKey = Object();

/// Marks the content of a dialog window: a dialog shown there fills the window (no dim, no own edge) and sizes it.
class DialogHost extends InheritedWidget {
  const DialogHost({
    super.key,
    required this.sizes,
    this.resizable = false,
    this.centre = true,
    required super.child,
  });

  /// The sizes of the dialogs open in this window, the newest last.
  final List<Size> sizes;

  /// True when the dialog window is user-resizable and its dialog should fill it rather than dictating a fixed size.
  final bool resizable;

  /// True when resizing should re-centre the window on screen (modal dialogs). Non-modal staggered windows use false.
  final bool centre;

  static DialogHost? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<DialogHost>();
  static bool of(BuildContext context) => maybeOf(context) != null;
  static bool resizableOf(BuildContext context) => maybeOf(context)?.resizable ?? false;

  /// The host mark of [host] around [child]: an overlay entry lies above the mark, its dialog must still know it is
  /// hosted (the caption drags the window, 13 S100).
  static Widget carry(BuildContext host, Widget child) {
    final h = maybeOf(host);
    return h == null ? child : DialogHost(sizes: h.sizes, resizable: h.resizable, centre: h.centre, child: child);
  }

  /// A dialog of [size] (logical px) opened in the host window of [context]: the window takes its size.
  static void opened(BuildContext context, Size size) {
    final h = maybeOf(context);
    if (h == null) {
      return;
    }
    h.sizes.add(size);
    unawaited(NativeWindow.of(context).setSize(size, centre: h.centre));
  }

  /// That dialog closed: the window goes back to the size of the one below.
  static void closed(BuildContext context, Size size) {
    final h = maybeOf(context);
    if (h == null) {
      return;
    }
    h.sizes.remove(size);
    if (h.sizes.isNotEmpty && context.mounted) {
      unawaited(NativeWindow.of(context).setSize(h.sizes.last, centre: h.centre));
    }
  }

  /// 13 S28b: the newest dialog of [host] has another size now (the skin or the text step changed while it is open):
  /// the window of [window] takes it. Nothing without a host.
  static void resized(DialogHost? host, BuildContext window, Size was, Size now) {
    if (host == null || was == now) {
      return;
    }
    final i = host.sizes.lastIndexOf(was);
    if (i >= 0) {
      host.sizes[i] = now;
    } else {
      host.sizes.add(now);
    }
    if (window.mounted && host.sizes.last == now) {
      unawaited(NativeWindow.of(window).setSize(now, centre: host.centre));
    }
  }

  @override
  bool updateShouldNotify(DialogHost oldWidget) => false;
}

/// Runs [run] (a dialog or a row of dialogs) in its own window in the middle of the screen, [size] the first dialog's
/// (design px). Where there is no such window (tests, check runs, other systems) it runs in the window of [context].
///
///
/// [optionsOf]: the library entry of a Game Options window (13 S52i): never modal, one per entry (the open one comes
/// to the front and [run] does not run again), further ones shifted from the middle, its run ended whenever its view
/// goes.
/// [windowKey]: optional deduplication key for any dialog window (one open window per key, focusing the existing one
/// instead of opening a duplicate, staggered from the middle).
/// [modal]: when false (or when [optionsOf] is set), the window opens non-modally (`modalTo: null`).
/// [awaitExisting]: when true and a window with the same key is already open, awaits its completion after focusing it.
Future<void> runInDialogWindow(
  BuildContext context, {
  required String title,
  required Size size,
  required Future<void> Function(BuildContext context) run,
  String? optionsOf,
  String? windowKey,
  bool modal = true,
  bool awaitExisting = false,
  Size? minSize,
}) async {
  if (!dialogWindows || !NativeWindow.multiWindow || DialogHost.of(context) || Zone.current[_inFallbackDialogKey] == true) {
    return run(context);
  }
  final views = WindowViews.instance;
  final dedupKey = windowKey ?? optionsOf;
  final isModal = modal && optionsOf == null;
  final open = dedupKey == null ? null : views.optionsOf(dedupKey);
  if (open != null) {
    final existingDone = awaitExisting ? views.optionsDone(open) : null;
    final v = views.optionsView(open);
    if (v != null) {
      await NativeWindow.view(v).activate();
    }
    if (existingDone != null) {
      await existingDone;
    }
    return;
  }
  WindowTiming.asked();
  final m = RehlswTheme.metricsOf(context);
  final done = Completer<void>();
  String? tracked;
  String? kind;
  void end() {
    if (!done.isCompleted) {
      done.complete();
      final k = kind ?? tracked;
      if (k != null) {
        views.dialogGone(k);
      }
    }
  }

  var shift = Offset.zero;
  if (dedupKey != null) {
    final o = views.optionsOpening(
      dedupKey,
      end,
      prefix: optionsOf != null ? 'options' : 'dialog',
      done: done.future,
    );
    tracked = o.kind;
    shift = o.shift;
  }
  kind = views.addDialog(
    run,
    kind: tracked,
    // 13 S52m: a window gone before its dialog answered is Cancel; the opener never waits for it
    end: end,
    minSize: minSize,
    centre: isModal,
  );
  PerfProbe.note('dialog openWindow');
  final id = await NativeWindow.instance.openWindow(
    kind,
    Size(m.px(size.width), m.px(size.height)),
    centre: true,
    shift: shift,
    title: title,
    // non-modal dialog windows (Game Options, client installs) pass no modal owner; modal dialogs bind to the opener
    modalTo: isModal ? NativeWindow.of(context) : null,
  );
  PerfProbe.note('dialog openWindow returned');
  if (id == null) {
    final r = views.takeDialog(kind);
    try {
      if (r != null && context.mounted) {
        await runZoned(() => r(context), zoneValues: const <Object, Object>{_inFallbackDialogKey: true});
      }
    } finally {
      end();
    }
    return;
  }
  if (tracked != null) {
    views.optionsMade(tracked, id);
  }
  return done.future;
}

/// The content of a dialog window: runs its dialog once the view is up and closes the window when it is done.
class DialogHostView extends StatefulWidget {
  const DialogHostView({super.key, required this.kind});

  final String kind;

  @override
  State<DialogHostView> createState() => _DialogHostViewState();
}

class _DialogHostViewState extends State<DialogHostView> {
  final List<Size> _sizes = <Size>[];
  final GlobalKey _inner = GlobalKey();

  @override
  void initState() {
    super.initState();
    PerfProbe.note('dialog view built');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      PerfProbe.note('dialog view first frame');
      unawaited(_run());
    });
  }

  Future<void> _run() async {
    final run = WindowViews.instance.takeDialog(widget.kind);
    final inner = _inner.currentContext;
    try {
      if (run != null && inner != null) {
        final done = run(inner);
        // 13 S52c: the window shows with its dialog, never with this empty page (else by the runner's limit)
        PerfProbe.note('dialog run started');
        unawaited(WindowReady.show(NativeWindow.of(context), why: 'dialog'));
        await done;
      }
    } finally {
      try {
        if (mounted) {
          await NativeWindow.of(context).close();
        }
      } finally {
        WindowViews.instance.dialogGone(widget.kind);
      }
    }
  }

  NativeWindow? _window;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final w = NativeWindow.of(context);
    if (identical(w, _window)) {
      return;
    }
    _window?.onCloseAsked = null;
    _window = w;
    // 13 S52m: Alt+F4, the taskbar and the system menu close this window as its newest dialog's Escape does; with no
    // dialog open it closes
    w.onCloseAsked = () {
      if (!DialogEscapes.escape(w.viewId)) {
        unawaited(w.close());
      }
    };
    unawaited(w.askClose(true));
  }

  @override
  void dispose() {
    _window?.onCloseAsked = null;
    // 13 S52i, S52m: a dialog window gone otherwise (the program's end, its view removed) is Cancel
    WindowViews.instance.dialogGone(widget.kind);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogHost(
      sizes: _sizes,
      resizable: WindowViews.instance.dialogMinSize(widget.kind) != null,
      centre: WindowViews.instance.dialogCentres(widget.kind),
      child: ColoredBox(key: _inner, color: RehlswTheme.of(context).content),
    );
  }
}
