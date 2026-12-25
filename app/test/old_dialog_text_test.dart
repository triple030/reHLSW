// 13 S98g: the text of the prompts and notes in the Original looks is the old dialog's line: the main line in the
// text colour, a detail dim, 13 px; reHLSW keeps its own labels.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/old_parts.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

import 'skins_support.dart' show faces;
import 'support.dart';

void main() {
  Future<BuildContext> host(WidgetTester t, RehlswColors colors) async {
    await faces(t);
    late BuildContext ctx;
    t.view.physicalSize = const Size(900, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RehlswHost(
        colors: colors,
        child: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox(width: 10, height: 10);
          },
        ),
      ),
    );
    return ctx;
  }

  for (final look in const <String>['2003']) {
    testWidgets('$look Original: a note and a prompt draw the old dialog lines, 13 px in the text colour (S98g)', (t) async {
      final ctx = await host(t, classicSkinThemes['$look Original']!);
      final k = OldInk.of(ctx, look);
      showNote(ctx, 'Lists', 'The list file could not be read.');
      await t.pump();
      // showNote uses selectable PText with the old skin's base ink so users can copy error messages.
      final note = t.widget<PText>(find.byWidgetPredicate((w) => w is PText && w.data == 'The list file could not be read.'));
      expect(note.style?.color, k.base);
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
      await t.pump();
      showTextDialog(ctx, title: 'Rename list', label: 'Name', ok: 'Rename', onOk: (_) {});
      await t.pump();
      final label = t.widget<OldLines>(find.byWidgetPredicate((w) => w is OldLines && w.text == 'Name'));
      expect(label.color, k.base);
      // the old dim is the old app's (not the fainter list colour of the theme)
      expect(k.dim, look == '2003' ? isNot(classicSkinThemes['2003 Original']!.textMuted) : const Color(0xFF8F928D));
      await t.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('reHLSW keeps its own labels in notes and prompts', (t) async {
    final ctx = await host(t, RehlswColors.dark);
    showNote(ctx, 'Lists', 'The list file could not be read.');
    await t.pump();
    expect(find.byType(OldLines), findsNothing);
    expect(find.text('The list file could not be read.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
    await t.pump();
    showTextDialog(ctx, title: 'Rename list', label: 'Name', ok: 'Rename', onOk: (_) {});
    await t.pump();
    expect(find.byWidgetPredicate((w) => w is Label && w.text == 'Name'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });
}
