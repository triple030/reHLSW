// 13 S52j: every own window moves by its title bar, in every skin and theme; 13 S100r: under a Windows theme every
// dialog window has the theme's dialog frame (caption, Close, border). The runner is a fake: `openWindow` makes a view,
// every call of a view's channel is kept ('startDrag' is the move of 13 S52j).
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/games/add_game_window.dart';
import 'package:rehlsw/ui/games/game_options.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show ComboBox;
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart' show TitleBar;
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;
import 'skins_support.dart';
import 'support.dart';

class _View extends TestFlutterView {
  _View(ui.FlutterView view, this.id)
    : super(view: view, platformDispatcher: view.platformDispatcher as TestPlatformDispatcher, display: view.display as TestDisplay);

  final int id;

  @override
  int get viewId => id;

  /// Room for the widest dialog window (Game Options, 540 and its frame).
  @override
  Size get physicalSize => const Size(900, 900);

  @override
  ui.ViewConstraints get physicalConstraints => ui.ViewConstraints.tight(physicalSize);

  @override
  void render(ui.Scene scene, {Size? size}) {}

  @override
  void updateSemantics(ui.SemanticsUpdate update) {}
}

/// The runner: `openWindow` makes a view (ids from 101), a view's `close` takes it away; every view call kept.
class _Runner {
  _Runner(this.t);

  final WidgetTester t;
  final Map<int, List<String>> calls = <int, List<String>>{};
  final ValueNotifier<List<(_View, String)>> views = ValueNotifier<List<(_View, String)>>(<(_View, String)>[]);
  int _next = 101;

  void start() {
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      if (call.method != 'openWindow') {
        return null;
      }
      final id = _next++;
      final kind = (call.arguments as Map)['kind'] as String;
      final channel = MethodChannel('rehlsw/window/$id');
      m.setMockMethodCallHandler(channel, (c) async {
        (calls[id] ??= <String>[]).add(c.method);
        if (c.method == 'close') {
          views.value = <(_View, String)>[
            for (final v in views.value)
              if (v.$1.id != id) v,
          ];
        }
        return null;
      });
      addTearDown(() => m.setMockMethodCallHandler(channel, null));
      views.value = <(_View, String)>[...views.value, (_View(t.view, id), kind)];
      return id;
    });
    addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
  }

  int get last => views.value.last.$1.id;
}

const _q3 = 'frame-q3';

Future<void> _frames(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// The Games window of [skin] in a narrow main view (a question gets its own window, 13 S52a), further views beside it.
Future<(_Runner, AppLibrary, BuildContext)> _pump(WidgetTester t, String skin) async {
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = const Size(400, 900);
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
  useSkin(m, skin);
  final settings = UiSettings(m.settings);
  final lib = library(
    entries: <LibraryEntry>[
      LibraryEntry(id: _q3)
        ..title = 'Quake 3 Arena'
        ..exePath = r'C:\Games\Quake3\quake3.exe'
        ..gameKey = 'quake3',
    ],
  );
  Widget app(ServersModel m, {String window = '', String kind = ''}) =>
      RehlswApp(ui: settings, model: m, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem(), library: lib, window: window, dialogKind: kind);
  await t.pumpWidget(
    wrapWithView: false,
    ListenableBuilder(
      listenable: r.views,
      builder: (context, _) => ViewCollection(
        views: <Widget>[
          View(view: t.view, child: app(m, window: 'games')),
          for (final (v, kind) in r.views.value) View(key: ValueKey<int>(v.id), view: v, child: app(m, window: 'dialog', kind: kind)),
        ],
      ),
    ),
  );
  await _frames(t, 4);
  return (r, lib, t.element(find.byType(GamesWindow)) as BuildContext);
}

Finder _inView(int view, Finder f) => find.descendant(of: find.byWidgetPredicate((w) => w is View && w.view.viewId == view), matching: f);

/// The title bar of the window of [view]: the Windows frame's caption, else the skin's title bar.
Finder _title(int view) {
  for (final k in const <String>['win-dialog-frame-caption', 'win-caption', 'win-dialog-caption']) {
    final f = _inView(view, find.byKey(ValueKey<String>(k)));
    if (f.evaluate().isNotEmpty) {
      return f.first;
    }
  }
  return _inView(view, find.byType(TitleBar)).first;
}

/// A press on the title bar of [view] 60 px in from its left (clear of its buttons) and a drag of 40 px.
Future<void> _dragTitle(WidgetTester t, int view) async {
  final f = _title(view);
  final at = t.getTopLeft(f) + const Offset(60, 8);
  final g = await t.startGesture(at, kind: PointerDeviceKind.mouse, view: t.viewOf(f));
  await g.moveBy(const Offset(20, 4));
  await g.moveBy(const Offset(20, 4));
  await g.up();
  await t.pump();
}

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

String _shown(String n) => n;

void main() {
  setUpAll(loadFonts);
  tearDown(WindowViews.instance.debugForgetOptions);

  for (final skin in everySkin) {
    testWidgets('13 S52j a Game Options window moves by its title bar ($skin)', (t) async {
      final (r, lib, ctx) = await _pump(t, skin);
      openGameOptions(ctx, lib, lib.lib.byId(_q3)!, iconOf: (k, [m = '', e = '']) => _shown(k));
      await _frames(t);
      final v = r.last;
      await _dragTitle(t, v);
      expect(r.calls[v], contains('startDrag'), reason: '$skin: the Options window moves by its title bar');
      await _end(t);
    });

    testWidgets('13 S52j a question window moves by its title bar ($skin)', (t) async {
      final (r, _, ctx) = await _pump(t, skin);
      unawaited(AppJoinUi(() => ctx, iconOf: (_) => '').ask('Remove from library', 'Remove Quake 3 Arena from your games? No file is deleted.', const ['Remove', 'Cancel']));
      await _frames(t);
      final v = r.last;
      await _dragTitle(t, v);
      expect(r.calls[v], contains('startDrag'), reason: '$skin: the question window moves by its title bar');
      await _end(t);
    });

    testWidgets('13 S52j an Add a game window moves by its title bar ($skin)', (t) async {
      final (r, lib, ctx) = await _pump(t, skin);
      unawaited(showAddGameWindow(ctx, addGameFlowOf(lib)));
      await _frames(t);
      final v = r.last;
      await _dragTitle(t, v);
      expect(r.calls[v], contains('startDrag'), reason: '$skin: Add a game moves by its title bar');
      await _end(t);
    });
  }

  for (final skin in retroThemes) {
    testWidgets('08 G50a G51b G51c Add a game in its own window of $skin: no step counter, the new texts, an icon before every known game', (t) async {
      final (r, lib, ctx) = await _pump(t, skin);
      unawaited(showAddGameWindow(ctx, sampleAddGameFlow(lib, 'program')));
      await _frames(t);
      final v = r.last;
      final shown = <String>[
        for (final e in _inView(v, find.byWidgetPredicate((w) => w is RichText || w is ComboBox)).evaluate())
          switch (e.widget) {
            final RichText x => x.text.toPlainText(),
            final ComboBox b => b.value,
            _ => '',
          },
      ];
      expect(shown.where((s) => s.startsWith('Step ')), isEmpty, reason: '$skin: no step counter');
      expect(shown, containsAll(<String>["Drop the game's .exe here or click Browse.", 'Which game is it?', '(other game)']));
      expect(shown, isNot(contains('Next adds it as a new game.')));
      await t.tap(_inView(v, find.byKey(const ValueKey<String>('add-game:preset'))));
      await _frames(t, 3);
      final icons = <String>{for (final e in _inView(v, find.byType(GameIcon)).evaluate()) (e.widget as GameIcon).name};
      expect(icons, containsAll(<String>[gameIconOf(lib.catalog, (k, [m = '', e = '']) => GameIcons(lib.catalog).of(k, m), 'quake3'), gameIconOf(lib.catalog, (k, [m = '', e = '']) => GameIcons(lib.catalog).of(k, m), 'halflife_steam')]));
      expect(icons.where((n) => n.isNotEmpty).length, greaterThan(20), reason: '$skin: the pictures of the list');
      await _end(t);
    });
  }
}
