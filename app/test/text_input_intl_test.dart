import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/field.dart';

import 'support.dart';

// IME composition (Japanese, Chinese) and right to left text in the shared text field.
void main() {
  testWidgets('composition stays in the field, is not sent, commits whole', (t) async {
    final c = TextEditingController();
    final sent = <String>[];
    await t.pumpWidget(RehlswHost(
      child: SizedBox(width: 300, height: 40, child: SkinField(controller: c, placeholder: 'Type here', onSubmitted: sent.add)),
    ));
    await t.showKeyboard(find.byType(EditableText));
    // Japanese: kana while composing, then the chosen kanji
    t.testTextInput.updateEditingValue(const TextEditingValue(
      text: 'にほんご', selection: TextSelection.collapsed(offset: 4), composing: TextRange(start: 0, end: 4)));
    await t.pump();
    expect(c.value.composing, const TextRange(start: 0, end: 4));
    expect(find.text('Type here'), findsNothing);
    expect(sent, isEmpty);
    t.testTextInput.updateEditingValue(const TextEditingValue(text: '日本語', selection: TextSelection.collapsed(offset: 3)));
    await t.pump();
    expect(c.text, '日本語');
    // Chinese pinyin after it
    t.testTextInput.updateEditingValue(const TextEditingValue(
      text: '日本語zhong', selection: TextSelection.collapsed(offset: 8), composing: TextRange(start: 3, end: 8)));
    await t.pump();
    t.testTextInput.updateEditingValue(const TextEditingValue(text: '日本語中文', selection: TextSelection.collapsed(offset: 5)));
    await t.pump();
    await t.testTextInput.receiveAction(TextInputAction.done);
    expect(sent, <String>['日本語中文']);
  });

  testWidgets('right to left text is kept as typed', (t) async {
    final c = TextEditingController();
    await t.pumpWidget(RehlswHost(child: SizedBox(width: 300, height: 40, child: SkinField(controller: c))));
    await t.showKeyboard(find.byType(EditableText));
    const mixed = 'שרת CTF 1 مرحبا';
    t.testTextInput.updateEditingValue(const TextEditingValue(text: mixed, selection: TextSelection.collapsed(offset: mixed.length)));
    await t.pump();
    expect(c.text, mixed);
    expect(t.takeException(), isNull);
  });
}
