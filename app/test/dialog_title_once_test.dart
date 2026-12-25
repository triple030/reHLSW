// 13 S100h: under a Windows theme a dialog tells its title once, in the caption; the body does not repeat it.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

import 'skins_support.dart';

void main() {
  for (final (skin, heads) in const <(String, int)>[('reHLSW', 1), ('Retro Dark', 1)]) {
    testWidgets('13 S100h a confirm dialog under $skin: the title in the body $heads times', (t) async {
      await pumpSkin(t, skin);
      final ctx = t.element(find.byType(ServersWindow));
      unawaited(AppJoinUi(() => ctx, iconOf: (_) => '').ask('Change level', 'Change the level of X to y?', <String>['Change Level', 'Cancel']));
      await t.pump();
      await t.pump();
      final box = find.byKey(const ValueKey<String>('join-dialog:Change level'));
      expect(box, findsOneWidget);
      expect(find.descendant(of: box, matching: find.byWidgetPredicate((w) => w is Label && w.text == 'Change level')), findsNWidgets(heads));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
    });
  }
}
