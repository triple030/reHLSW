// 13 S52i: Game Options is an ordinary window of its own, never modal: one per library entry (the open one comes to
// the front), several entries at once, each with its own values; the window it came from stays usable and may close.
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;
import 'skins_support.dart' show loadFonts;
import 'support.dart';

const _q3 = 'opt-q3';
const _xon = 'opt-xon';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

/// A further window of the engine as the runner makes it: its own view id, drawn into nothing.
class _View extends TestFlutterView {
  _View(ui.FlutterView view, this.id)
    : super(view: view, platformDispatcher: view.platformDispatcher as TestPlatformDispatcher, display: view.display as TestDisplay);

  final int id;

  @override
  int get viewId => id;

  @override
  void render(ui.Scene scene, {Size? size}) {}

  @override
  void updateSemantics(ui.SemanticsUpdate update) {}
}

/// The runner in a test: `openWindow` makes a view (ids from 101), a view's `close` takes it away again; every call kept.
class _Runner {
  _Runner(this.t);

  final WidgetTester t;
  final List<MethodCall> main = <MethodCall>[];
  final Map<int, List<String>> calls = <int, List<String>>{};
  final ValueNotifier<List<(_View, String)>> views = ValueNotifier<List<(_View, String)>>(<(_View, String)>[]);
  int _next = 101;

  void start() {
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      main.add(call);
      if (call.method != 'openWindow') {
        return null;
      }
      final id = _next++;
      final kind = (call.arguments as Map)['kind'] as String;
      _listen(id);
      views.value = <(_View, String)>[...views.value, (_View(t.view, id), kind)];
      return id;
    });
    addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
  }

  void _listen(int id) {
    final m = t.binding.defaultBinaryMessenger;
    final channel = MethodChannel('rehlsw/window/$id');
    m.setMockMethodCallHandler(channel, (call) async {
      (calls[id] ??= <String>[]).add(call.method);
      if (call.method == 'close') {
        drop(id);
      }
      // the system handle of the window: its view id plus 0x1000
      return call.method == 'handle' ? 0x1000 + id : null;
    });
    addTearDown(() => m.setMockMethodCallHandler(channel, null));
  }

  /// The window of view [id] goes (its close button, Alt+F4, the taskbar).
  void drop(int id) => views.value = <(_View, String)>[
    for (final v in views.value)
      if (v.$1.id != id) v,
  ];

  /// The open further windows: kind by view id.
  Map<int, String> get open => <int, String>{for (final (v, k) in views.value) v.id: k};

  List<Map<Object?, Object?>> get opened => <Map<Object?, Object?>>[
    for (final c in main)
      if (c.method == 'openWindow') c.arguments as Map<Object?, Object?>,
  ];
}

AppLibrary _library() => library(
  entries: <LibraryEntry>[
    LibraryEntry(id: _q3)
      ..title = 'Quake 3 Arena'
      ..exePath = r'C:\Games\Quake3\quake3.exe'
      ..gameKey = 'quake3',
    LibraryEntry(id: _xon)
      ..title = 'Xonotic'
      ..exePath = r'C:\Games\Xonotic\xonotic.exe'
      ..gameKey = 'xonotic',
  ],
);

Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// The Games window in the main view (the opener), the further windows the runner made beside it; [opener] false:
/// the Games window is closed.
Future<(_Runner, AppLibrary, ValueNotifier<bool>)> _pump(WidgetTester t) async {
  await t.runAsync(loadFonts);
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  dialogWindows = true;
  NativeWindow.debugEngineId = 1;
  addTearDown(() {
    dialogWindows = false;
    NativeWindow.debugEngineId = null;
  });
  final r = _Runner(t)..start();
  final m = model();
  final settings = UiSettings(m.settings);
  final lib = _library();
  final opener = ValueNotifier<bool>(true);
  Widget app(ServersModel m, {String window = '', String kind = ''}) => RehlswApp(
    ui: settings,
    model: m,
    launcher: FakeLauncher(),
    store: MemStore(),
    system: FakeSystem(),
    library: lib,
    window: window,
    dialogKind: kind,
  );
  await t.pumpWidget(
    wrapWithView: false,
    ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[r.views, opener]),
      builder: (context, _) => ViewCollection(
        views: <Widget>[
          View(
            view: t.view,
            child: opener.value ? app(m, window: 'games') : const SizedBox(),
          ),
          for (final (v, kind) in r.views.value)
            View(
              key: ValueKey<int>(v.id),
              view: v,
              child: app(m, window: 'dialog', kind: kind),
            ),
        ],
      ),
    ),
  );
  await _frames(t);
  return (r, lib, opener);
}

const Map<String, String> _titles = <String, String>{_q3: 'Quake 3 Arena', _xon: 'Xonotic'};

/// A right click on the Games row of entry [id]: its game menu.
Future<void> _menu(WidgetTester t, String id) async {
  final at = t.getTopLeft(_key('game-row:${_titles[id]}')) + const Offset(40, 8);
  final g = await t.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await _frames(t);
}

/// Options... of the Games row of entry [id].
Future<void> _options(WidgetTester t, String id) async {
  await _menu(t, id);
  await t.tap(_key('games-menu:Options...'));
  await _frames(t);
}

/// The Game Options window of view [id]: a finder inside it.
Finder _in(int view, String k) => find.descendant(of: find.byWidgetPredicate((w) => w is View && w.view.viewId == view), matching: _key(k));

String _field(WidgetTester t, int view, String k) =>
    (t.widget(find.descendant(of: _in(view, k), matching: find.byType(EditableText))) as EditableText).controller.text;

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

/// A desktop whose file dialogs tell the window they belong to.
class _Desk extends StubDesktopPlatform {
  final List<(String, int)> asked = <(String, int)>[];

  @override
  Future<String?> pickImage(String title) async {
    asked.add((title, pickOwner));
    return null;
  }
}

void main() {
  tearDown(WindowViews.instance.debugForgetOptions);

  test('13 S52i: a file dialog asked inside withPickOwner belongs to that window; outside it to none', () async {
    expect(pickOwner, 0);
    expect(await withPickOwner(77, () async => pickOwner), 77);
    expect(
      await withPickOwner(77, () async {
        await Future<void>.delayed(Duration.zero);
        return pickOwner;
      }),
      77,
      reason: 'after an await too',
    );
    expect(await withPickOwner(0, () async => pickOwner), 0);
    expect(await NativeWindow.instance.handle(), 0, reason: 'no runner: no handle');
  });

  testWidgets('13 S52i: Change icon... of a Game Options window opens its file dialog owned by that window, not by the opener', (t) async {
    final desk = _Desk();
    final was = DesktopPlatform.current;
    DesktopPlatform.current = desk;
    addTearDown(() => DesktopPlatform.current = was);
    final (r, _, _) = await _pump(t);
    await _options(t, _q3);
    await _options(t, _xon);
    final b = r.open.keys.last;
    await t.ensureVisible(_in(b, 'options:icon-change'));
    await t.tap(_in(b, 'options:icon-change'));
    await _frames(t);
    expect(desk.asked, <(String, int)>[('Choose a picture for this game', 0x1000 + b)]);
    await _end(t);
  });

  testWidgets('13 S52i: the options of two games open two windows at once, none modal, each with its own values', (t) async {
    final (r, lib, _) = await _pump(t);
    await _options(t, _q3);
    await _options(t, _xon);
    final opened = r.opened;
    expect(opened.length, 2, reason: 'one window per game');
    for (final a in opened) {
      expect(a.containsKey('modalOwner'), isFalse, reason: 'Game Options is never modal: ${a['kind']}');
    }
    expect(opened.map((a) => a['title']).toList(), <String>[
      'Options - Quake 3 Arena',
      'Options - Xonotic',
    ], reason: 'the taskbar name is its title');
    expect(opened[1]['dx'], greaterThan(opened[0]['dx'] as num), reason: 'the second does not lie exactly on the first');
    final views = r.open.keys.toList();
    expect(views.length, 2);
    final (a, b) = (views[0], views[1]);
    expect(_in(a, 'options:launch'), findsOneWidget);
    expect(_in(b, 'options:launch'), findsOneWidget);
    // the opener still takes input while both are open: its menu opens again
    await _menu(t, _q3);
    expect(_key('games-menu:Options...'), findsOneWidget, reason: 'the Games window works while Game Options is open');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await _frames(t);
    // own drafts: a change in one window is not in the other; OK writes only its own entry
    await t.enterText(_in(a, 'options:launch'), '+set fs_game cpma');
    await t.enterText(_in(b, 'options:launch'), '+exec lan.cfg');
    await t.pump();
    expect(_field(t, a, 'options:launch'), '+set fs_game cpma');
    expect(_field(t, b, 'options:launch'), '+exec lan.cfg');
    await t.ensureVisible(_in(a, 'options:ok'));
    await t.tap(_in(a, 'options:ok'));
    await _frames(t);
    expect(lib.lib.byId(_q3)!.launchOptions, '+set fs_game cpma');
    expect(lib.lib.byId(_xon)!.launchOptions, '', reason: 'the other window keeps its values until its own OK');
    expect(r.open.keys, <int>[b], reason: 'OK closed its own window only');
    await t.ensureVisible(_in(b, 'options:cancel'));
    await t.tap(_in(b, 'options:cancel'));
    await _frames(t);
    expect(lib.lib.byId(_xon)!.launchOptions, '');
    expect(r.open, isEmpty);
    await _end(t);
  });

  testWidgets('13 S52i: the options of the same game again bring its window to the front, never a second one', (t) async {
    final (r, _, _) = await _pump(t);
    await _options(t, _q3);
    final view = r.open.keys.single;
    await t.enterText(_in(view, 'options:launch'), '+set r_mode 6');
    await _options(t, _q3);
    expect(r.opened.length, 1, reason: 'one window per library entry');
    expect(r.open.keys, <int>[view]);
    expect(r.calls[view], contains('activate'), reason: 'the open window comes to the front');
    expect(_field(t, view, 'options:launch'), '+set r_mode 6', reason: 'its values stay');
    // closed by the system: Cancel; the next opening makes a new window
    r.drop(view);
    await _frames(t);
    await _options(t, _q3);
    expect(r.opened.length, 2);
    final again = r.open.keys.single;
    expect(again, isNot(view));
    expect(_field(t, again, 'options:launch'), '', reason: 'a window closed by the system saved nothing');
    await _end(t);
  });

  testWidgets('13 S52i: Game Options stays and works when the window it came from closes; a removed entry closes it', (t) async {
    final (r, lib, opener) = await _pump(t);
    await _options(t, _q3);
    await _options(t, _xon);
    final (a, b) = (r.open.keys.first, r.open.keys.last);
    opener.value = false;
    await _frames(t);
    expect(find.byType(GamesWindow), findsNothing, reason: 'the Games window is closed');
    expect(r.open.length, 2, reason: 'the Options windows stay open');
    await t.enterText(_in(a, 'options:launch'), '+set com_hunkmegs 256');
    await t.ensureVisible(_in(a, 'options:ok'));
    await t.tap(_in(a, 'options:ok'));
    await _frames(t);
    expect(lib.lib.byId(_q3)!.launchOptions, '+set com_hunkmegs 256');
    expect(t.takeException(), isNull);
    // another window removes the entry of the open window: it closes without saving
    lib.lib.entries.removeWhere((e) => e.id == _xon);
    lib.touched();
    await _frames(t);
    expect(r.calls[b], contains('close'));
    expect(r.open, isEmpty);
    await _end(t);
  });
}
