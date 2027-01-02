// 07 J13f ("Start anyway" must not read "Start any..."): no button label or body line of Version not supported is cut, in
// every skin, including 2/3/4 button prompts and narrow viewports.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

import 'skins_support.dart';

void main() {
  for (final skin in everySkin) {
    testWidgets('$skin: Version not supported shows its buttons and wrapped body whole', (t) async {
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

    testWidgets('$skin: long PunkBuster and 4-button CoD4X prompts wrap cleanly without truncation', (t) async {
      await pumpSkin(t, skin, size: const Size(900, 700));
      final ui = AppJoinUi(() => t.element(find.byType(ServerList).first), iconOf: (_) => '');
      const longMsg =
          'This server requires PunkBuster. CoD4X clients may be kicked on strict 1.7 PunkBuster servers. Use a Stock 1.7 installation or add +set legacymode 1 in Game Options.';
      final r1 = ui.askRemember('PunkBuster required', longMsg, const ['Start anyway', 'Cancel']);
      await t.pumpAndSettle();
      final dlg1 = t.getRect(find.byKey(const ValueKey<String>('dialog:version-question')));
      final body1 = find.byKey(const ValueKey<String>('version:text'));
      final bodyRect1 = t.getRect(body1);
      final checkRect1 = t.getRect(find.byKey(const ValueKey<String>('version:remember')));
      expect(bodyRect1.height, greaterThan(30), reason: 'long body wraps onto multiple lines ($skin)');
      expect(bodyRect1.bottom, lessThanOrEqualTo(checkRect1.top), reason: 'body never overlaps checkbox ($skin)');
      final cutBody = find
          .descendant(of: body1, matching: find.byType(RichText))
          .evaluate()
          .map((e) => e.renderObject! as RenderParagraph)
          .where((p) => p.didExceedMaxLines);
      expect(cutBody, isEmpty, reason: 'body text must never ellipsize ($skin)');
      expect(dlg1.contains(t.getRect(find.byKey(const ValueKey<String>('version:Start anyway'))).bottomRight - const Offset(1, 1)), isTrue);
      await t.tap(find.byKey(const ValueKey<String>('version:Cancel')));
      await t.pumpAndSettle();
      expect(await r1, ('Cancel', false));

      const cod4Buttons = ['Install CoD4X', 'Open cod4x.ovh', 'Start anyway', 'Cancel'];
      final r2 = ui.askRemember(
        'CoD4X required',
        'This server requires CoD4X (Protocol 21). Your selected Call of Duty 4 installation is Stock 1.7 (Protocol 6).',
        cod4Buttons,
      );
      await t.pumpAndSettle();
      final dlg2 = t.getRect(find.byKey(const ValueKey<String>('dialog:version-question')));
      for (final b in cod4Buttons) {
        final btnRect = t.getRect(find.byKey(ValueKey<String>('version:$b')));
        expect(dlg2.contains(btnRect.topLeft) && dlg2.contains(btnRect.bottomRight - const Offset(1, 1)), isTrue, reason: '$b inside 4-button dialog ($skin)');
      }
      await t.tap(find.byKey(const ValueKey<String>('version:Cancel')));
      await t.pumpAndSettle();
      expect(await r2, ('Cancel', false));
      await settle(t);
    });

    testWidgets('$skin: narrow viewport wraps very long body without discarding lines', (t) async {
      await pumpSkin(t, skin, size: const Size(640, 480));
      final ui = AppJoinUi(() => t.element(find.byType(ServerList).first), iconOf: (_) => '');
      final veryLong = List<String>.filled(
        22,
        'This server requires PunkBuster and a compatible Call of Duty 4 installation.',
      ).join(' ');
      final r = ui.askRemember('PunkBuster required', veryLong, const ['Start anyway', 'Cancel']);
      await t.pumpAndSettle();
      final body = find.byKey(const ValueKey<String>('version:text'));
      expect(body, findsOneWidget);
      // Must be taller than 20 wrapped lines in 2003 (20 * 17 = 340) so nothing past line 20 is silently dropped.
      expect(t.getRect(body).height, greaterThan(340), reason: 'all wrapped lines rendered inside scroll view ($skin)');
      await t.tap(find.byKey(const ValueKey<String>('version:Cancel')));
      await t.pumpAndSettle();
      expect(await r, ('Cancel', false));
      await settle(t);
    });
  }
}
