import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext, Offset, Size;

import '../../core/rows.dart';
import 'native_window.dart';

/// The further top-level windows of this process (views of the one engine): what each view shows. Games has the kind
/// `games`; a Server info window `info:N`, one per server (06 S0), its row kept here; a Game Options window
/// `options:N`, one per library entry (13 S52i).
class WindowViews extends ChangeNotifier {
  WindowViews._();

  static final WindowViews instance = WindowViews._();

  final Map<int, String> _kinds = <int, String>{};
  final Map<String, ListRow> _rows = <String, ListRow>{};
  final Map<String, String> _infoKinds = <String, String>{};
  int _next = 1;

  /// How often each Server info kind was asked for, and the count seen when each view was last opened as it: a kind
  /// asked for again after its window opened belongs to a newer window, which cleans it up when it goes.
  final Map<String, int> _asked = <String, int>{};
  final Map<int, int> _askedAtOpen = <int, int>{};

  /// Connect from a Server info window: the Servers window joins (its join flow and dialogs).
  void Function(ListRow row)? connect;

  /// Connect using other client from a Server info window.
  void Function(ListRow row)? connectOther;
  bool Function()? canConnectOther;

  /// Compatible reHLDSWON crossplay client actions `(label, iconName, onTap)` for a server row.
  List<(String, String, VoidCallback)> Function(ListRow row)? compatibleClientActions;

  /// True while the join flow asks the row's server itself (Auto-retry): the window does not query it then.
  bool Function(ListRow row)? quiet;

  /// Auto-retry of the join flow (the Server info check box, 06 S12).
  bool Function()? autoRetry;
  void Function(bool on)? setAutoRetry;

  /// Top-level window triggers (used by system tray menu actions and cross-window links).
  VoidCallback? openGames;
  VoidCallback? openSettings;

  /// The What's New window gives its show function here (14 U33a); pending notes come at once.
  void Function(void Function(String version, List<({String version, String text})> notes)? show)? whatsNewWindow;

  /// The one clean end of the program (13 S43b): tray Exit, File > Exit.
  VoidCallback? exitApp;

  /// The tray notice of a close by the close button (13 S43a): the check box, or null when closed otherwise.
  Future<bool?> Function()? trayNotice;

  /// The kind a view was opened with; null while the runner's answer is on its way.
  String? kindOf(int view) => _kinds[view];

  /// The server a Server info window shows.
  ListRow? rowOf(String kind) => _rows[kind];

  final Map<String, int> _infoOrder = <String, int>{};

  /// Where a server's info window opens from the middle (06 S0): each further server 24 px right and down, 8 steps.
  Offset infoShift(String kind) {
    final n = _infoOrder.putIfAbsent(kind, () => _infoOrder.length);
    final s = (n % 8) * 24.0;
    return Offset(s, s);
  }

  /// The window kind of a server's Server info window: the same server, the same kind (the runner then focuses it).
  /// By the row's key: rows without an address (WARDOGS, an OpenTTD invite) are servers of their own.
  String infoKind(ListRow r) {
    final k = _infoKinds.putIfAbsent(r.key, () => 'info:${_next++}');
    _rows[k] = r;
    _asked[k] = (_asked[k] ?? 0) + 1;
    return k;
  }

  /// Dialog windows (kind `dialog:N`, Game Options `options:N`): what each one runs once its view is up.
  final Map<String, Future<void> Function(BuildContext host)> _dialogs = <String, Future<void> Function(BuildContext host)>{};
  final Map<String, Size> _resizableDialogs = <String, Size>{};

  /// A window of [kind] shows a dialog run ([DialogHostView]): `dialog:N` and the Game Options windows `options:N`.
  static bool hostsDialog(String? kind) => kind != null && (kind.startsWith('dialog:') || kind.startsWith('options:'));

  /// Smallest size of a resizable dialog window of [kind]; null when the dialog window has a fixed size.
  Size? dialogMinSize(String kind) => _resizableDialogs[kind];

  /// What ends the wait of each dialog window's opener ([dialogGone]).
  final Map<String, VoidCallback> _ends = <String, VoidCallback>{};

  /// The run of a new dialog window; [kind] given: that kind (a Game Options window), else a new `dialog:N`. [end] ends
  /// the opener's wait when the window goes before its run ends. [minSize] makes the dialog window user-resizable.
  String addDialog(Future<void> Function(BuildContext host) run, {String? kind, VoidCallback? end, Size? minSize}) {
    final k = kind ?? 'dialog:${_next++}';
    _dialogs[k] = run;
    if (minSize != null) {
      _resizableDialogs[k] = minSize;
    }
    if (end != null) {
      _ends[k] = end;
    }
    return k;
  }

  /// The run of a dialog window, once.
  Future<void> Function(BuildContext host)? takeDialog(String kind) => _dialogs.remove(kind);

  /// 13 S52m: the dialog window of [kind] is gone (its view removed): its dialog counts as cancelled, its opener waits
  /// no longer; a Game Options window ends as [optionsEnded]. Nothing a second time.
  void dialogGone(String kind) {
    _dialogs.remove(kind);
    _resizableDialogs.remove(kind);
    _ends.remove(kind)?.call();
    optionsEnded(kind);
  }

  /// The open Game Options windows (13 S52i), one per library entry: their kind (new at each opening, so a window
  /// still closing is never taken for the next one of its entry), its entry, its view (null while the runner makes it)
  /// and what ends its run.
  final Map<String, ({String entry, int? view, VoidCallback end})> _options = <String, ({String entry, int? view, VoidCallback end})>{};

  /// The kind of the open Game Options window of library entry [entryId]; null when there is none.
  String? optionsOf(String entryId) => _options.entries.where((e) => e.value.entry == entryId).map((e) => e.key).firstOrNull;

  /// The view of the open Game Options window of [kind]; null while it is made or when there is none.
  int? optionsView(String kind) => _options[kind]?.view;

  /// The open Game Options windows (tests).
  int get optionsCount => _options.length;

  /// A Game Options window of [entryId] is being made: its new kind. Placed [shift] from the middle: 24 px right and
  /// down per window open now, 8 steps (13 S52i). [end] runs once when it is gone ([optionsEnded]).
  ({String kind, Offset shift}) optionsOpening(String entryId, VoidCallback end) {
    final s = (_options.length % 8) * 24.0;
    final k = 'options:${_next++}';
    _options[k] = (entry: entryId, view: null, end: end);
    return (kind: k, shift: Offset(s, s));
  }

  /// The runner made the Game Options window of [kind] as [view].
  void optionsMade(String kind, int view) {
    final o = _options[kind];
    if (o != null) {
      _options[kind] = (entry: o.entry, view: view, end: o.end);
    }
  }

  /// The Game Options window of [kind] is gone (OK, Cancel, closed by the system, its view removed): its run ends, a
  /// later opening of its entry makes a new window. Nothing for another kind or a second time.
  void optionsEnded(String kind) {
    _dialogs.remove(kind);
    _ends.remove(kind);
    _options.remove(kind)?.end();
  }

  /// Tests: no Game Options window open.
  @visibleForTesting
  void debugForgetOptions() => _options.clear();

  Set<int> _live = <int>{};

  final Set<int> _closed = <int>{};

  /// The window of [view] was open and is gone.
  bool closed(int view) => _closed.contains(view);

  /// A view that was open is gone: what the program keeps per view id lets go of it.
  void Function(int view)? onViewGone;

  /// The views of the engine now; [AppViews] tells after each change of them (a closed window leaves).
  void viewsAre(Iterable<int> views) {
    final now = views.toSet();
    if (!setEquals(now, _live)) {
      final gone = _live.difference(now);
      _closed.addAll(gone);
      _live = now;
      notifyListeners();
      gone.forEach(_forget);
    }
  }

  /// What a gone view held: its kind, and for a Server info window the row and the places of that kind (a window of
  /// the same server opened again meanwhile keeps them).
  void _forget(int view) {
    NativeWindow.forgetView(view);
    onViewGone?.call(view);
    final kind = _kinds.remove(view);
    final seen = _askedAtOpen.remove(view);
    if (kind == null) {
      return;
    }
    if (hostsDialog(kind)) {
      dialogGone(kind);
      return;
    }
    if (!kind.startsWith('info:') || seen != _asked[kind]) {
      return;
    }
    _rows.remove(kind);
    _asked.remove(kind);
    _infoOrder.remove(kind);
    _infoKinds.removeWhere((_, v) => v == kind);
  }

  /// Tests: entries held for windows (kinds, Server info rows and places).
  @visibleForTesting
  int get retained => _kinds.length + _rows.length + _infoKinds.length + _infoOrder.length + _asked.length + _askedAtOpen.length;

  /// A window of [kind] is open (13 S100j: the Games tool is drawn on while the Games window is).
  bool isOpen(String kind) => _live.any((v) => _kinds[v] == kind);

  /// The further windows open now (13 S43d: a tray click brings them to the front).
  Iterable<int> get liveViews => _live;

  /// The open window of [kind] (13 S53g: a second click on its opener closes it), or null.
  int? viewOf(String kind) => _live.where((v) => _kinds[v] == kind).firstOrNull;

  void opened(int view, String kind) {
    if (kind.startsWith('info:')) {
      _askedAtOpen[view] = _asked[kind] ?? 0;
    }
    if (_kinds[view] != kind) {
      _kinds[view] = kind;
      notifyListeners();
    }
  }
}
