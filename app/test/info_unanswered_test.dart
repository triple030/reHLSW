// 06 S0d: a server that never answered has no name: the Server info window shows its address in the title, the Server
// field and the taskbar title, never an empty name.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/ui/classic/px2003.dart' show PxValue;
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'keyboard_windows_test.dart' show host, skins, uiOf;
import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  setUp(() => dialogWindows = false);

  test('06 S0d: the titles of a server without a name name its address', () {
    final r = ListRow(rec('', '198.51.100.7', 27960), query: const Endpoint('198.51.100.7', 27960));
    expect(infoTitle(r), 'Server info - 198.51.100.7:27960');
    expect(infoWindowFill(r), <String, String>{'server': '198.51.100.7:27960'});
  });

  for (final (skin, theme) in skins) {
    testWidgets('06 S0d $skin: the Server field of a server without a name shows its address', (t) async {
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final m = model();
      final ui = uiOf(skin, theme);
      final r = ListRow(rec('', '198.51.100.7', 27960), query: const Endpoint('198.51.100.7', 27960), asked: false);
      await t.pumpWidget(host(ui.colors, const Size(480, 620), ServerInfoWindow(model: m, ui: ui, row: r, onClose: () {})));
      await t.pump();
      final field = find.byKey(const ValueKey<String>('info-field:Server'));
      if (skin == 'reHLSW') {
        expect(find.text('Server info - 198.51.100.7:27960'), findsOneWidget);
        expect(find.descendant(of: field, matching: find.text('198.51.100.7:27960')), findsOneWidget);
      } else {
        // the Original looks paint their text: the value widget holds it
        expect(t.widget<PxValue>(field).text, '198.51.100.7:27960');
      }
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('06 S0e: the window is named again in the taskbar when the own name of the server arrives', (t) async {
    final titles = <Object?>[];
    final bm = t.binding.defaultBinaryMessenger;
    bm.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      if (call.method == 'setTitle') {
        titles.add(call.arguments);
      }
      return null;
    });
    addTearDown(() => bm.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
    t.view.physicalSize = const Size(1000, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = uiOf('reHLSW', 'reHLSW Dark');
    final r = ListRow(rec('', '198.51.100.2', 27960), query: const Endpoint('198.51.100.2', 27960), asked: false);
    await t.pumpWidget(host(ui.colors, const Size(480, 620), ServerInfoWindow(model: m, ui: ui, row: r)));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(r.rec.name, isNotEmpty, reason: 'the answer brought the name');
    expect(titles, contains('Server info - ${r.rec.name}'));
    await t.pumpWidget(const SizedBox());
  });
}
