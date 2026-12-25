// 06 S8 band-copy and S10 band graph: selectable Players and Cvars rows, row menus, selectable info text,
// the ping graph at 3 px pitch capped at 360 px.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bands.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart' show pumpSkin, settle;
import 'support.dart';

class _ManualTracker extends ServerTracker {
  _ManualTracker(super.q, super.d, super.host, super.port, {super.queryPort, super.onPartial});

  @override
  Future<void> start() async {}

  @override
  void stop() {}

  void emitPartial(LiveResult res) => onPartial?.call(res);
  void emitAnswer(LiveResult res, bool ok) => onAnswer?.call(res, ok);
}

class _TrackedFakeNet extends FakeNet {
  _TrackedFakeNet({super.internet});

  final List<_ManualTracker> trackers = <_ManualTracker>[];
  late final Queries _queries = Queries(QueryEnv(catalog: catalog, net: FakeNetwork(FakeClock()), clock: FakeClock()));

  @override
  ServerTracker? tracker(GameDef d, String host, int port, int qport, {void Function(LiveResult partial)? onPartial}) {
    final t = _ManualTracker(_queries, d, host, port, queryPort: qport, onPartial: onPartial);
    trackers.add(t);
    return t;
  }
}

/// Returns all non-collapsed [TextSelection] ranges currently highlighted inside [finder].
List<TextSelection> activeSelectionsIn(WidgetTester t, Finder finder) {
  final out = <TextSelection>[];
  for (final e in find.descendant(of: finder, matching: find.byType(RichText)).evaluate()) {
    final ro = e.renderObject;
    if (ro is RenderParagraph) {
      for (final s in ro.selections) {
        if (!s.isCollapsed) {
          out.add(s);
        }
      }
    }
  }
  return out;
}

/// Drags with a mouse pointer from [from] to [to] to select text.
Future<void> mouseDragSelect(WidgetTester t, Offset from, Offset to) async {
  final g = await t.startGesture(from, kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
  await t.pump();
  await g.moveTo(to);
  await t.pump();
  await g.up();
  await t.pump();
}

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// The clipboard of the test platform.
String clip = '';

Future<UiSettings> open(WidgetTester t) async {
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      clip = ((call.arguments as Map)['text'] as String?) ?? '';
    }
    if (call.method == 'Clipboard.getData') {
      return <String, Object?>{'text': clip};
    }
    return null;
  });
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  clip = '';
  final m = model(net: q3Net());
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  m.select(m.view[2]);
  final ui = UiSettings(m.settings)
    ..setInfo(true)
    ..setFilters(false);
  await pumpApp(t, m, ui: ui);
  await t.pump();
  return ui;
}

Finder cell(String table, String text) => find.descendant(of: key('table:$table'), matching: find.text(text)).first;

void main() {
  test('graph: 3 px pitch, at most 360 px; the ping line averages the bars shown (S10)', () {
    expect(bandGraphWidth(316), 316);
    expect(bandGraphWidth(420), 360);
    expect(bandGraphSlots(360), 118);
    final pings = <int>[for (var i = 0; i < 200; i++) i < 50 ? 500 : 40];
    expect(visiblePings(pings, 316).length, bandGraphSlots(316));
    expect(pingLine(visiblePings(pings, 316)), '40, Ø 40.0');
  });

  testWidgets('graph left aligned under the name, capped at 360 when the info column is wider', (t) async {
    final ui = await open(t);
    expect(t.getSize(key('latency-graph')).width, 316);
    ui.setBandColumn('info', 420);
    await t.pump();
    expect(t.getSize(key('latency-graph')).width, 360);
    expect(t.getTopLeft(key('latency-graph')).dx, t.getTopLeft(key('details:name')).dx);
  });

  testWidgets('Players rows: click, Ctrl+click, Ctrl+C copies the rows; the row menu copies names', (t) async {
    await open(t);
    await t.tap(cell('players', 'Ben'));
    await t.pump();
    expect(key('band-sel:players:Ben'), findsOneWidget);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.tap(cell('players', 'Dana'));
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(key('band-sel:players:Dana'), findsOneWidget);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(clip.split('\r\n'), hasLength(2));
    expect(clip, startsWith('Ben\t31'));
    await t.tap(cell('players', 'Dana'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Copy row'), findsOneWidget);
    await t.tap(find.text('Copy name'));
    await t.pumpAndSettle();
    expect(clip, 'Ben\r\nDana');
  });

  testWidgets('Cvars menu: Copy name, Copy value, Copy name and value; the other panel shows its selection dim', (t) async {
    await open(t);
    await t.tap(cell('players', 'Ben'));
    await t.pump();
    await t.tap(cell('cvars', 'timelimit'));
    await t.pump();
    expect(key('band-sel:players:Ben:dim'), findsOneWidget);
    expect(key('band-sel:cvars:timelimit'), findsOneWidget);
    await t.tap(cell('cvars', 'timelimit'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Copy name'), findsOneWidget);
    expect(find.text('Copy value'), findsOneWidget);
    await t.tap(find.text('Copy name and value'));
    await t.pumpAndSettle();
    expect(clip, 'timelimit 15');
    // a right click outside the selection selects that row alone
    await t.tap(cell('cvars', 'fraglimit'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Copy value'));
    await t.pumpAndSettle();
    expect(clip, '30');
  });

  testWidgets('info column: selectable text, right click Copy and Select all', (t) async {
    await open(t);
    final info = key('details:info');
    expect(find.descendant(of: info, matching: find.byType(SelectableRegion)), findsOneWidget);
    await t.tapAt(t.getCenter(find.text('15 min, 30 frags')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    await t.tap(find.text('Select all'));
    await t.pumpAndSettle();
    await t.tapAt(t.getCenter(find.text('15 min, 30 frags')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Copy'));
    await t.pumpAndSettle();
    expect(clip, contains('Limits'));
    expect(clip, contains('15 min, 30 frags'));
    expect(find.byType(ColumnGrip), findsNWidgets(2));
  });

  testWidgets('no cvars: one centred dim line and 0 cvars header count (06 S9)', (t) async {
    final net = q3Net()..noRules = true;
    final m = model(net: net);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view[2]);
    final ui = UiSettings(m.settings)
      ..setInfo(true)
      ..setFilters(false);
    await pumpApp(t, m, ui: ui);
    await t.pump();
    final hint = key('hint:cvars');
    expect(t.widget<PText>(hint).data, 'This server sends no cvars.');
    final table = t.getRect(key('table:cvars'));
    expect((t.getCenter(hint).dx - table.center.dx).abs(), lessThan(2));
    expect(find.text('0 cvars'), findsOneWidget);
  });

  testWidgets('info column: right-click preserves selection and copies exact text while app is resumed', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive));
    await open(t);

    final info = key('details:info');
    final target = find.descendant(of: info, matching: find.text('15 min, 30 frags'));
    final rect = t.getRect(target);

    // Drag-select the text with mouse.
    await mouseDragSelect(t, rect.centerLeft - const Offset(2, 0), rect.centerRight + const Offset(2, 0));
    final infoState = t.state<InfoTextState>(info);
    expect(infoState.selectedText, '15 min, 30 frags');
    expect(activeSelectionsIn(t, info), isNotEmpty);

    // Right-click ON the selection: selection must NOT be lost while menu is open.
    await t.tapAt(rect.center, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(key('info-menu:copy'), findsOneWidget);
    expect(infoState.selectedText, '15 min, 30 frags');
    expect(activeSelectionsIn(t, info), isNotEmpty);

    // Clicking Copy writes the exact selected text to the clipboard.
    await t.tap(key('info-menu:copy'));
    await t.pumpAndSettle();
    expect(clip, '15 min, 30 frags');

    // Escape closes a reopened menu without clearing the selection.
    // Right-clicking in the empty space to the right of the text (still inside info column) must also keep selection.
    final offGlyph = Offset(rect.right - 8, rect.center.dy);
    await t.tapAt(offGlyph, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(key('info-menu:copy'), findsOneWidget);
    expect(infoState.selectedText, '15 min, 30 frags');
    expect(activeSelectionsIn(t, info), isNotEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(key('info-menu:copy'), findsNothing);
    expect(infoState.selectedText, '15 min, 30 frags');
    expect(activeSelectionsIn(t, info), isNotEmpty);

    // Right-click off the glyph bounds inside info column still preserves selection and copies via keyboard Enter.
    clip = '';
    await t.tapAt(offGlyph, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(infoState.selectedText, '15 min, 30 frags');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(clip, '15 min, 30 frags');
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('info column: Ctrl+C copies drag selection and Select all selection while app is resumed', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive));
    await open(t);

    final info = key('details:info');
    final target = find.descendant(of: info, matching: find.text('15 min, 30 frags'));
    final rect = t.getRect(target);

    await mouseDragSelect(t, rect.centerLeft - const Offset(2, 0), rect.centerRight + const Offset(2, 0));
    expect(t.state<InfoTextState>(info).selectedText, '15 min, 30 frags');

    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(clip, '15 min, 30 frags');

    // Right-click -> Select all -> Ctrl+C copies the full preview text.
    clip = '';
    await t.tapAt(rect.center, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(key('info-menu:all'));
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(clip, contains('Limits'));
    expect(clip, contains('15 min, 30 frags'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('info column: live onPartial and tick updates do not wipe active selection', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clip = ((call.arguments as Map)['text'] as String?) ?? '';
      }
      if (call.method == 'Clipboard.getData') {
        return <String, Object?>{'text': clip};
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    clip = '';

    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          rec('Live Arena', '198.51.100.50', 27960, game: q3, map: 'q3dm17', players: 4, max: 16, ping: 42),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)
      ..setInfo(true)
      ..setFilters(false);
    await pumpApp(t, m, ui: ui);
    await t.pump();

    expect(net.trackers, hasLength(1));
    final tracker = net.trackers.single;

    final initial = LiveResult()
      ..info = rec('Live Arena', '198.51.100.50', 27960, game: q3, map: 'q3dm17', players: 4, max: 16, ping: 42)
      ..rules = const <(String, String)>[('timelimit', '15'), ('fraglimit', '30')];
    tracker.emitAnswer(initial, true);
    await t.pump();

    final info = key('details:info');
    final mapTarget = find.descendant(of: info, matching: find.text('q3dm17'));
    final rect = t.getRect(mapTarget);
    await mouseDragSelect(t, rect.centerLeft - const Offset(2, 0), rect.centerRight + const Offset(2, 0));
    final infoState = t.state<InfoTextState>(info);
    expect(infoState.selectedText, 'q3dm17');
    expect(activeSelectionsIn(t, info), isNotEmpty);

    // Emit a partial update with a changed ping and player count while text is selected.
    final partial = LiveResult()
      ..info = rec('Live Arena', '198.51.100.50', 27960, game: q3, map: 'q3dm17', players: 5, max: 16, ping: 29)
      ..rules = initial.rules;
    tracker.emitPartial(partial);
    await t.pump();
    await t.pump();

    expect(infoState.selectedText, 'q3dm17');
    expect(activeSelectionsIn(t, info), isNotEmpty);

    // Emit the full tick answer with yet another ping sample.
    final nextTick = LiveResult()
      ..info = rec('Live Arena', '198.51.100.50', 27960, game: q3, map: 'q3dm17', players: 5, max: 16, ping: 35)
      ..players = const <PlayerInfo>[PlayerInfo('Ben', 12, '10:00')]
      ..rules = initial.rules;
    tracker.emitAnswer(nextTick, true);
    await t.pump();
    await t.pump();

    expect(infoState.selectedText, 'q3dm17');
    expect(activeSelectionsIn(t, info), isNotEmpty);

    // Right-click -> Copy after live updates copies the exact selected text.
    await t.tapAt(rect.center, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(infoState.selectedText, 'q3dm17');
    await t.tap(key('info-menu:copy'));
    await t.pumpAndSettle();
    expect(clip, 'q3dm17');
  });

  testWidgets('ServerInfoWindow: right-click preserves selection and copies exact text while app is resumed', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clip = ((call.arguments as Map)['text'] as String?) ?? '';
      }
      if (call.method == 'Clipboard.getData') {
        return <String, Object?>{'text': clip};
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    clip = '';

    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    t.view.physicalSize = const Size(800, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 520,
          height: 600,
          child: ServerInfoWindow(model: m, ui: ui, row: m.view[2], onClose: () {}),
        ),
      ),
    );
    await t.pump();
    await t.pump();

    final info = find.byType(InfoText);
    final target = find.descendant(of: info, matching: find.text('15 min, 30 frags'));
    final rect = t.getRect(target);
    await mouseDragSelect(t, rect.centerLeft - const Offset(2, 0), rect.centerRight + const Offset(2, 0));
    expect(t.state<InfoTextState>(info).selectedText, '15 min, 30 frags');

    await t.tapAt(rect.center, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(t.state<InfoTextState>(info).selectedText, '15 min, 30 frags');
    expect(activeSelectionsIn(t, info), isNotEmpty);
    await t.tap(key('info-menu:copy'));
    await t.pumpAndSettle();
    expect(clip, '15 min, 30 frags');
  });

  testWidgets('Retro Preview: right-click preserves selection and copies exact text while app is resumed', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clip = ((call.arguments as Map)['text'] as String?) ?? '';
      }
      if (call.method == 'Clipboard.getData') {
        return <String, Object?>{'text': clip};
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    clip = '';

    final (m, _, _) = await pumpSkin(t, 'Windows 2000', setUp: (ui) => ui..setInfo(true)..setFilters(false));
    m.select(m.view.first);
    await t.pump();
    await t.pump();

    final info = key('details:info');
    final mapName = m.view.first.rec.map;
    final target = find.descendant(of: info, matching: find.text(mapName));
    final rect = t.getRect(target);
    await mouseDragSelect(t, rect.centerLeft - const Offset(2, 0), rect.centerRight + const Offset(2, 0));
    expect(t.state<InfoTextState>(info).selectedText, mapName);

    await t.tapAt(rect.center, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(t.state<InfoTextState>(info).selectedText, mapName);
    expect(activeSelectionsIn(t, info), isNotEmpty);
    await t.tap(key('info-menu:copy'));
    await t.pumpAndSettle();
    expect(clip, mapName);
    await settle(t);
  });
}
