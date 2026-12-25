// 08 GD8a: the Preparing window closes once when its wait ends, however often its body was built.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/games/dialog_frame.dart' show showWindowDialog;
import 'package:rehlsw/ui/games/games_dialogs.dart' show showPreparing;
import 'package:rehlsw/ui/widgets/controls.dart' show Label;
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;

import 'skins_support.dart';

void main() {
  setUp(() => dialogWindows = false);
  tearDown(() => dialogWindows = true);

  for (final skin in <String>['reHLSW', 'Windows 2000']) {
    testWidgets('08 GD8a $skin: Preparing built again and again closes once at the end of its wait', (t) async {
      await pumpSkin(t, skin, size: const Size(1200, 800));
      final until = Completer<void>();
      bool? result;
      unawaited(showPreparing(t.element(find.byType(Label).first), 'Quake 3 Arena', until: until.future).then((r) => result = r));
      await t.pump();
      expect(find.text('Preparing to play Quake 3 Arena.'), findsOneWidget);
      // each size step builds the dialog body again
      for (final w in <double>[1180, 1160, 1140]) {
        t.view.physicalSize = Size(w, 800);
        await t.pump();
      }
      until.complete();
      await t.pump();
      await t.pump();
      expect(t.takeException(), isNull);
      expect(result, isTrue);
      expect(find.text('Preparing to play Quake 3 Arena.'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('13 S52f Windows 2000: a dialog closed twice before the next frame closes once', (t) async {
    await pumpSkin(t, 'Windows 2000', size: const Size(1200, 800));
    void Function([int?])? closer;
    final shown = showWindowDialog<int>(
      t.element(find.byType(Label).first),
      name: 'twice',
      width: 200,
      height: 100,
      title: 'Twice',
      body: (ctx, close) {
        closer = close;
        return const SizedBox();
      },
    );
    await t.pump();
    closer!(1);
    closer!(2);
    await t.pump();
    expect(t.takeException(), isNull);
    expect(await shown, 1);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
