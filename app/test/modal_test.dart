import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

/// The window as drawn, RGBA.
Future<(Uint8List, int)> pixels(WidgetTester t) async {
  final img = await t.runAsync(() async {
    final i = await captureImage(t.element(find.byType(WindowFrame)));
    final b = await i.toByteData(format: ui.ImageByteFormat.rawRgba);
    return (b!.buffer.asUint8List(), i.width);
  });
  return img!;
}

/// The shadow margins: every pixel outside the visible frame.
List<int> margin(Uint8List px, int w, Rect frame) => [
  for (var y = 0; y < px.length ~/ (4 * w); y++)
    for (var x = 0; x < w; x++)
      if (!frame.contains(Offset(x + 0.5, y + 0.5))) ...px.sublist((y * w + x) * 4, (y * w + x) * 4 + 4),
];

void main() {
  testWidgets('a modal dims only the visible frame: scrim bounds == frame bounds, the shadow margin unchanged', (t) async {
    expect(NativeWindow.custom, isTrue, reason: 'the own frame with shadow margins (Windows)');
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings);
    await pumpApp(t, m, ui: ui);
    final frame = t.getRect(find.byKey(const ValueKey<String>('window-frame')));
    expect(frame, const Rect.fromLTRB(40, 28, 1160, 688));
    final (before, w) = await pixels(t);

    Future<void> check(String what) async {
      final scrim = find.byKey(const ValueKey<String>('modal-scrim'));
      expect(scrim, findsOneWidget, reason: what);
      expect(t.getRect(scrim), frame, reason: what);
      final (now, _) = await pixels(t);
      expect(margin(now, w, frame), margin(before, w, frame), reason: '$what: the shadow margin keeps its pixels');
    }

    // Server sources
    await t.tap(find.byKey(const ValueKey<String>('button:sources')));
    await t.pump();
    await check('sources');
    await t.tap(find.byKey(const ValueKey<String>('sources:close')));
    await t.pump();
    // Add a server
    await t.tap(find.byKey(const ValueKey<String>('button:add')));
    await t.pump();
    await check('add a server');
    await t.tap(find.text('Cancel'));
    await t.pump();
    // the join dialogs (password, choose a version, game required, rcon confirmations) share one dialog
    final ctx = t.element(find.byKey(const ValueKey<String>('button:sources')));
    final asked = AppJoinUi(() => ctx, iconOf: (_) => '').ask('Kick player', 'Kick Hex?', ['Kick', 'Cancel']);
    await t.pump();
    await check('join dialog');
    await t.tap(find.text('Cancel'));
    await t.pump();
    expect(await asked, 'Cancel');
    await t.pumpWidget(const SizedBox());
  });
}
