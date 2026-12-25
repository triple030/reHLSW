// 13 S53e: while the runner sizes the view in steps (larger than the window) the app laid out at the client size
// must hit, draw and place menus and tips exactly as a view of the client size; the hidden strip takes no click.
// Every window kind, every skin and a scale of 150 %.
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show GameIcon;
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/live_size.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show Library, MemLibFs;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart';
import 'support.dart';

const _channel = MethodChannel('rehlsw/window');
final _box = GlobalKey(debugLabel: 'client');

/// One window of [skin] at the logical [client] size; [stepped]: under [LiveSize], then the view grows 336 x 224 px
/// (the runner's steps) while the client stays (told through `liveSize`). [window] as the runner opens it.
Future<void> _pump(WidgetTester t, String skin, Size client, {required bool stepped, String window = '', double dpr = 1}) async {
  NativeWindow.instance.clientSize.value = null;
  // a caret that blinks restarts on a metrics change: drawn steady here
  EditableText.debugDeterministicCursor = true;
  addTearDown(() => EditableText.debugDeterministicCursor = false);
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (c) async {
    return c.method == 'liveSize' ? <String, Object>{'width': (client.width * dpr).round(), 'height': (client.height * dpr).round()} : null;
  });
  addTearDown(() {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    NativeWindow.instance.clientSize.value = null;
  });
  final m = model(net: q3Net());
  useSkin(m, skin);
  m.chooseGame(q3);
  await t.runAsync(() async {
    await loadFonts();
  });
  GameIcon.dir = '../assets/icons/games';
  dialogWindows = false;
  t.view.physicalSize = client * dpr;
  t.view.devicePixelRatio = dpr;
  addTearDown(t.view.reset);
  final app = RepaintBoundary(
    key: _box,
    child: RehlswApp(
      ui: UiSettings(m.settings),
      model: m,
      launcher: FakeLauncher(),
      store: MemStore(),
      system: FakeSystem(),
      window: window,
      library: window == 'games' ? AppLibrary(catalog, Library(MemLibFs(), '/user'), fs: MemLibFs()) : null,
    ),
  );
  await t.pumpWidget(stepped ? LiveSize(child: app) : app);
  // pictures load off the test clock
  Future<void> frames() async {
    for (var i = 0; i < 3; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  await frames();
  if (stepped) {
    // a drag began: the runner grew the view to its next steps, the client stayed
    t.view.physicalSize = (client + const Offset(336, 224)) * dpr;
  }
  // the same clock in both (a blinking caret)
  await frames();
}

/// The hit path at [p] up to the app's own box (render object types, deepest first); null: the box was not hit.
List<String>? _path(WidgetTester t, Offset p) {
  final box = _box.currentContext!.findRenderObject();
  final r = HitTestResult();
  t.binding.hitTestInView(r, p, t.view.viewId);
  final out = <String>[];
  for (final e in r.path) {
    out.add(e.target.runtimeType.toString());
    if (identical(e.target, box)) {
      return out;
    }
  }
  return null;
}

Future<(Size, Uint8List)> _pixels(WidgetTester t) async {
  final b = _box.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final img = await t.runAsync(b.toImage);
  final data = await t.runAsync(() => img!.toByteData(format: ui.ImageByteFormat.rawRgba));
  return (b.size, data!.buffer.asUint8List());
}

String _diff((Size, Uint8List) a, (Size, Uint8List) b) {
  if (a.$1 != b.$1) {
    return 'size ${a.$1} against ${b.$1}';
  }
  final w = a.$1.width.round();
  var n = 0, x0 = 1 << 30, y0 = 1 << 30, x1 = -1, y1 = -1;
  for (var i = 0; i < a.$2.length; i += 4) {
    if (a.$2[i] != b.$2[i] || a.$2[i + 1] != b.$2[i + 1] || a.$2[i + 2] != b.$2[i + 2] || a.$2[i + 3] != b.$2[i + 3]) {
      n++;
      final x = (i ~/ 4) % w, y = (i ~/ 4) ~/ w;
      x0 = x < x0 ? x : x0;
      y0 = y < y0 ? y : y0;
      x1 = x > x1 ? x : x1;
      y1 = y > y1 ? y : y1;
    }
  }
  return n == 0 ? '0 px' : '$n px in $x0,$y0..$x1,$y1';
}

/// Points along every edge of [s] and a few inside.
List<Offset> _grid(Size s) {
  List<double> along(double n) => <double>{0, 1, 3, 6, 12, 30, n / 4, n / 2, n * 3 / 4, n - 30, n - 12, n - 10, n - 8, n - 6, n - 5, n - 4, n - 3, n - 2, n - 1}.toList();
  return <Offset>[
    for (final x in along(s.width))
      for (final y in along(s.height)) Offset(x + 0.5, y + 0.5),
  ];
}

/// A stepped view against a client sized one: every hit path along the edges and every pixel the same, the hidden
/// strip takes nothing.
Future<void> _same(WidgetTester t, String skin, Size client, {String window = '', double dpr = 1}) async {
  // a first run loads pictures and faces; the second is the reference
  await _pump(t, skin, client, stepped: false, window: window, dpr: dpr);
  await settle(t);
  await _pump(t, skin, client, stepped: false, window: window, dpr: dpr);
  final want = <Offset, List<String>?>{for (final p in _grid(client)) p: _path(t, p)};
  final px = await _pixels(t);
  expect(px.$1, client);
  await settle(t);

  await _pump(t, skin, client, stepped: true, window: window, dpr: dpr);
  final kind = const <String, Type>{'games': GamesWindow, 'settings': SettingsHost}[window];
  if (kind != null) {
    expect(find.byType(kind), findsOneWidget);
  }
  for (final e in want.entries) {
    expect(_path(t, e.key), e.value, reason: 'hit at ${e.key}');
  }
  for (final p in <Offset>[
    Offset(client.width + 0.5, 10),
    Offset(client.width + 10, client.height / 2),
    Offset(client.width + 335, client.height + 223),
    Offset(10, client.height + 0.5),
    Offset(client.width / 2, client.height + 100),
  ]) {
    expect(_path(t, p), isNull, reason: 'hidden strip at $p');
  }
  expect(_diff(px, await _pixels(t)), '0 px', reason: 'the client area draws the same pixels');
  await settle(t);
}

void main() {
  const servers = Size(1200, 800);
  for (final skin in allSkins) {
    testWidgets('$skin Servers: a stepped view hits and draws as the client sized view; the hidden strip takes nothing', (t) async {
      await _same(t, skin, servers);
    });
  }

  testWidgets('reHLSW Servers at 150 %: the client size in physical px, laid out in logical px', (t) async {
    await _same(t, 'reHLSW', servers, dpr: 1.5);
  });

  for (final (skin, window, size) in const <(String, String, Size)>[
    ('reHLSW', 'games', Size(290, 640)),
    ('2003', 'games', Size(290, 640)),
    ('2005', 'games', Size(290, 640)),
    ('2007', 'games', Size(290, 640)),
    ('reHLSW', 'settings', Size(580, 590)),
    ('2003', 'settings', Size(580, 590)),
    ('2005', 'settings', Size(580, 590)),
    ('2007', 'settings', Size(580, 590)),
  ]) {
    testWidgets('$skin $window: a stepped view hits and draws as the client sized view', (t) async {
      await _same(t, skin, size, window: window);
    });
  }

  for (final skin in allSkins) {
    testWidgets('$skin: a menu and a tip near the bottom right corner stay inside the client, as in a client sized view', (t) async {
      Future<(Rect, Rect)> open(bool stepped) async {
        await _pump(t, skin, servers, stepped: stepped);
        final ctx = t.element(find.byType(WindowFrame));
        final close = showMenuAt(ctx, const Offset(1190, 790), const <MenuEntry>[MenuEntry('First entry'), MenuEntry('Second entry of the menu'), MenuEntry('Third')]);
        await t.pump();
        await t.pump();
        // the panel rect of the check runs' menu lines: view, kind, window rect, panel rect, entries
        final f = MenuShots.text.split('\t')[4].split(',').map(double.parse).toList();
        final menu = Rect.fromLTWH(f[0], f[1], f[2], f[3]);
        close();
        await t.pump();
        // a tip under the pointer at the corner
        await t.pumpWidget(stepped ? LiveSize(child: _TipHost(key: _box)) : _TipHost(key: _box));
        final g = await t.createGesture(kind: PointerDeviceKind.mouse);
        await g.addPointer(location: const Offset(1, 1));
        await g.moveTo(const Offset(1195, 795));
        await t.pump(const Duration(milliseconds: 600));
        final tip = t.getRect(find.descendant(of: find.byType(CustomSingleChildLayout), matching: find.byType(IgnorePointer)).first);
        await g.removePointer();
        await settle(t);
        return (menu, tip);
      }

      MenuShots.on = true;
      addTearDown(() => MenuShots.on = false);
      final (m0, t0) = await open(false);
      final (m1, t1) = await open(true);
      final inside = Offset.zero & servers;
      expect(inside.intersect(m1), m1, reason: 'menu $m1 inside the client');
      expect(inside.intersect(t1), t1, reason: 'tip $t1 inside the client');
      expect(m1, m0);
      expect(t1, t0);
    });
  }
}

/// A [HoverTip] filling the client, under the app's theme and an overlay.
class _TipHost extends StatelessWidget {
  const _TipHost({super.key});

  @override
  Widget build(BuildContext context) => RehlswHost(
    child: SizedBox.expand(
      child: HoverTip(message: () => 'A tip text that is rather long for the corner', child: const ColoredBox(color: Color(0xff102030))),
    ),
  );
}
