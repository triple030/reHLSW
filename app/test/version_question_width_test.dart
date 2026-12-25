// 07 J13f ("Start anyway" must not read "Start any..."): no button label of Version not supported is cut, in
// every skin.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

import 'skins_support.dart';

void main() {
  for (final skin in everySkin) {
    testWidgets('$skin: Version not supported shows its buttons whole', (t) async {
      await pumpSkin(t, skin, size: const Size(1300, 1000));
      final ui = AppJoinUi(() => t.element(find.byType(ServerList).first), iconOf: (_) => '');
      const buttons = ['Start anyway', 'Choose other version', 'Cancel'];
      final r = ui.askRemember('Version not supported', 'This version (Half-Life (Steam)) does not support 1.1.1.0 (P46) servers.', buttons);
      await t.pumpAndSettle();
      final dialog = t.getRect(find.byKey(const ValueKey<String>('dialog:version-question')));
      for (final b in buttons) {
        final button = find.byKey(ValueKey<String>('version:$b'));
        final cut = find
            .descendant(of: button, matching: find.byType(RichText))
            .evaluate()
            .map((e) => e.renderObject! as RenderParagraph)
            .where((p) => p.didExceedMaxLines);
        expect(cut, isEmpty, reason: '$b is cut');
        final at = t.getRect(button);
        expect(dialog.contains(at.topLeft) && dialog.contains(at.bottomRight - const Offset(1, 1)), isTrue, reason: '$b inside the dialog');
      }
      await t.tap(find.byKey(const ValueKey<String>('version:Cancel')));
      await t.pumpAndSettle();
      expect(await r, ('Cancel', false));
      await settle(t);
    });
  }
}
