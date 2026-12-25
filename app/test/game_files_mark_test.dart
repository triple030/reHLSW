// 13 S52j: every own window moves by its title bar, in every skin and theme; 13 S100r: under a Windows theme every
// dialog window has the theme's dialog frame (caption, Close, border). The runner is a fake: `openWindow` makes a view,
// every call of a view's channel is kept ('startDrag' is the move of 13 S52j).
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';

import 'package:rehlsw/ui/games/game_file_problems.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/native_window.dart';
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
  await t.runAsync(() async {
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

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

double _lum(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

double _contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  setUpAll(() async {
    await loadFonts();
  });
  tearDown(WindowViews.instance.debugForgetOptions);

  for (final skin in everySkin) {
    testWidgets('01 rule 11d the marked character of the game file notice is readable ($skin)', (t) async {
      final (r, _, ctx) = await _pump(t, skin);
      unawaited(showGameFileProblems(ctx, const [FileProblem('games_user.yml', 3, 5, 'bad', 'a: b: c')]));
      await _frames(t);
      final v = r.last;
      final mark = _inView(v, find.byKey(const ValueKey<String>('game-files:mark')));
      expect(mark, findsOneWidget, reason: '$skin: the marked line');
      final rich = t.widget<RichText>(find.descendant(of: mark, matching: find.byType(RichText)).first);
      final spans = <TextSpan>[];
      rich.text.visitChildren((s) {
        if (s is TextSpan && s.style?.background != null) {
          spans.add(s);
        }
        return true;
      });
      expect(spans, isNotEmpty, reason: '$skin: the character box');
      final box = spans.first.style!;
      expect(_contrast(box.color!, box.background!.color), greaterThanOrEqualTo(4.5), reason: '$skin: text on the red box');
      await _end(t);
    });
  }
}
