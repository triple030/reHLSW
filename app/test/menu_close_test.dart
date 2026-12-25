// 13 S95a: an open menu (a menu of the bar, a right click menu, the list of a combo box) closes at Escape, at a click
// outside it in its window, at a click in another window of the program and when its window loses the keyboard focus;
// every skin and theme, with and without the Games window (a further view of the engine, as the runner opens it).
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;

import 'model_test.dart' show q3, q3Net;
import 'servers_game_menu_test.dart' show q3Library;
import 'servers_menus_test.dart' show menuLayer;
import 'skins_support.dart';
import 'support.dart';

/// A second window of the same engine: the framework draws into it as into the runner's further views.
class _OtherView extends TestFlutterView {
  _OtherView(ui.FlutterView view)
    : super(view: view, platformDispatcher: view.platformDispatcher as TestPlatformDispatcher, display: view.display as TestDisplay);

  @override
  int get viewId => 77;

  @override
  void render(ui.Scene scene, {Size? size}) {}

  @override
  void updateSemantics(ui.SemanticsUpdate update) {}
}

Finder _key(String k) => find.byKey(ValueKey<String>(k));

/// The Servers window of [skin], and with [games] the Games window in a view of its own beside it.
Future<(ServersModel, _OtherView?)> _pump(WidgetTester t, String skin, {required bool games}) async {
  final m = model(net: q3Net());
  useSkin(m, skin);
  m.chooseGame(q3);
  await t.runAsync(() async {
    await loadFonts();
  });
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = const Size(1200, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final ui = UiSettings(m.settings);
  final lib = q3Library();
  final other = games ? _OtherView(t.view) : null;
  Widget app({String window = ''}) =>
      RehlswApp(ui: ui, model: m, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem(), library: lib, window: window);
  await t.pumpWidget(
    wrapWithView: false,
    ViewCollection(
      views: <Widget>[
        View(view: t.view, child: app()),
        if (other != null) View(view: other, child: app(window: 'games')),
      ],
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  return (m, other);
}

bool _open() => menuLayer.evaluate().isNotEmpty;

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

Future<void> _rightClick(WidgetTester t, Offset at, {ui.FlutterView? view}) async {
  final g = await t.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton, view: view);
  await g.up();
  await _frames(t);
}

/// The menus of the Servers window of [skin]: every word of its bar (where it has one), the row menu, the column menu,
/// the list of the game box (where it has one).
Map<String, Future<void> Function()> _openers(WidgetTester t, String skin, ServersModel m) => <String, Future<void> Function()>{
  if (isRetro(skin))
    for (final w in const <String>['reHLSW', 'Server list', 'Server', 'Games', 'View']) 'menu $w': () async => t.tap(_key('win-menu:$w')),
  'row menu': () async {
    t.widget<ServerList>(find.byType(ServerList)).controller.ensureVisible(0);
    await t.pump();
    await _rightClick(t, t.getCenter(_key('row:${m.view.first.key}')));
  },
  'column menu': () => _rightClick(t, t.getCenter(_key('header:servers'))),
  if (isRetro(skin) || isClassic(skin)) 'game box': () async => t.tap(find.descendant(of: _key('filter:game'), matching: find.byType(Interactive)).first),
};

/// Loses the keyboard focus as the engine tells it when another window comes to the front.
void _blur(WidgetTester t, int view) => t.binding.handleViewFocusChanged(
  ui.ViewFocusEvent(viewId: view, state: ui.ViewFocusState.unfocused, direction: ui.ViewFocusDirection.undefined),
);

Future<void> _end(WidgetTester t) async {
  await settle(t);
  await t.pumpWidget(const SizedBox());
  await settle(t);
}

void main() {
  for (final skin in everySkin) {
    for (final games in const <bool>[false, true]) {
      final with_ = games ? 'with the Games window open' : 'alone';
      testWidgets('13 S95a $skin, $with_: a menu closes at Escape, a click outside, a click in the Games window and when its window loses the focus', (t) async {
        final (m, other) = await _pump(t, skin, games: games);
        if (other != null) {
          expect(find.byType(GamesWindow), findsOneWidget, reason: 'the Games window in its own view');
        }
        final main = t.view.viewId;
        final openers = _openers(t, skin, m);
        expect(openers.length, greaterThanOrEqualTo(isRetro(skin) || isClassic(skin) ? 3 : 2));
        for (final MapEntry(key: what, value: open) in openers.entries) {
          Future<void> opened() async {
            await open();
            await _frames(t);
            expect(_open(), isTrue, reason: '$what opens');
          }

          await opened();
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await _frames(t);
          expect(_open(), isFalse, reason: '$what: Escape');

          await opened();
          // inside the window, away from every opener and its menu: the list's bottom left
          await t.tapAt(t.getRect(find.byType(ServerList)).bottomLeft + const Offset(8, -8));
          await _frames(t);
          expect(_open(), isFalse, reason: '$what: a click outside it in its window');

          await opened();
          _blur(t, main);
          await _frames(t);
          expect(_open(), isFalse, reason: '$what: its window lost the focus');

          if (other != null) {
            await opened();
            await t.tapAt(const Offset(150, 300), view: other);
            await _frames(t);
            expect(_open(), isFalse, reason: '$what: a click in the Games window');
          }
        }
        expect(t.takeException(), isNull);
        await _end(t);
      });
    }

    testWidgets('13 S95a $skin: a menu of the Games window closes at a click in the Servers window and when the Games window loses the focus', (t) async {
      final (_, other) = await _pump(t, skin, games: true);
      final row = find.descendant(of: find.byType(GamesWindow), matching: find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> && (k.value.startsWith('game-row:') || k.value.startsWith('game-icon:'));
      })).first;
      Future<void> opened() async {
        await _rightClick(t, t.getCenter(row), view: other);
        expect(_open(), isTrue, reason: 'the row menu of the Games window opens');
      }

      await opened();
      await t.tapAt(const Offset(600, 400));
      await _frames(t);
      expect(_open(), isFalse, reason: 'a click in the Servers window');

      await opened();
      _blur(t, other!.viewId);
      await _frames(t);
      expect(_open(), isFalse, reason: 'the Games window lost the focus');

      await opened();
      _blur(t, t.view.viewId);
      await _frames(t);
      expect(_open(), isTrue, reason: 'another window losing the focus leaves it open');
      await t.tapAt(t.getRect(find.byType(GamesWindow)).bottomRight - const Offset(6, 6), view: other);
      await _frames(t);
      expect(_open(), isFalse, reason: 'a click outside it in its window');
      await _end(t);
    });
  }
}
