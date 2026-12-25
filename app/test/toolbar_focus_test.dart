// 13 S56d: a button that has the keyboard focus keeps it when the whole window rebuilds (a scan answer, a
// notice, the library): every tool bar and button row of every look.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'skins_support.dart';

/// The focus node that holds the primary focus when it lies inside [f]; null otherwise.
FocusNode? focusIn(WidgetTester t, Finder f) {
  final node = FocusManager.instance.primaryFocus;
  final ctx = node?.context;
  if (node == null || ctx == null) {
    return null;
  }
  final el = t.element(f.first);
  var inside = ctx == el;
  if (!inside) {
    ctx.visitAncestorElements((a) {
      inside = a == el;
      return !inside;
    });
  }
  return inside ? node : null;
}

/// Walks with Tab until the keyboard focus is inside [f] (as a user gets there); false when it never is.
Future<bool> tabTo(WidgetTester t, Finder f) async {
  for (var i = 0; i < 120; i++) {
    if (focusIn(t, f) != null) {
      return true;
    }
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
  }
  return focusIn(t, f) != null;
}

void main() {
  setUpAll(loadFonts);

  for (final skin in everySkin) {
    for (final label in const <String>['Connect', 'Refresh all', 'Quick refresh']) {
      testWidgets('13 S56d (L-15) $skin: $label keeps the keyboard focus when the whole window rebuilds', (t) async {
        final (m, ui, _) = await pumpSkin(t, skin);
        await t.pump(const Duration(seconds: 2));
        m.select(m.view.first);
        await t.pump();
        final button = skinButton(skin, label);
        expect(button, findsWidgets, reason: '$skin has $label');
        expect(await tabTo(t, button), isTrue, reason: '$skin: Tab reaches $label');
        // what a scan answer, a notice or the library do: the whole window is built again
        final steps = <(String, void Function())>[
          ('the model says it changed', m.touched),
          ('a notice', () => m.note = 'Copied'),
          ('rows changed', m.rowsTouched),
          ('the Preview band', () => ui.setInfo(!ui.info)),
          ('another server chosen', () => m.select(m.view.last)),
        ];
        for (final (what, again) in steps) {
          again();
          m.touched();
          await t.pump();
          await t.pump(const Duration(milliseconds: 50));
          expect(focusIn(t, button), isNotNull, reason: '$skin: $label lost the keyboard focus after $what (primary focus now: ${FocusManager.instance.primaryFocus?.debugLabel})');
        }
        await settle(t);
      });
    }
  }

  // every Tab stop of the window, whatever it is: a rebuild of the whole window leaves the focus where it was
  for (final skin in everySkin) {
    testWidgets('13 S56d (L-15) $skin: no Tab stop of the Servers window loses the keyboard focus when the window rebuilds', (t) async {
      final (m, _, _) = await pumpSkin(t, skin);
      await t.pump(const Duration(seconds: 2));
      m.select(m.view.first);
      await t.pump();
      final seen = <FocusNode>{};
      final lost = <String>[];
      for (var i = 0; i < 80; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        final node = FocusManager.instance.primaryFocus;
        if (node == null || node.context == null || !seen.add(node)) {
          break;
        }
        final what = '${node.context!.widget.runtimeType} ${node.context!.findAncestorWidgetOfExactType<KeyedSubtree>()?.key ?? ''} #$i';
        m.touched();
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
        if (!identical(FocusManager.instance.primaryFocus, node)) {
          lost.add(what);
          node.requestFocus();
          await t.pump();
        }
      }
      expect(seen.length, greaterThan(5), reason: '$skin: Tab walks the window');
      expect(lost, isEmpty, reason: '$skin: Tab stops that lost the focus at a rebuild');
      await settle(t);
    });
  }

  test('13 S56d: no key is made inside a build method (it would be a new key, and a new part, at every build)', () {
    final made = <String>[];
    final local = RegExp(r'^\s{4,}(?:final|var)\s+\w+\s*=\s*(?:GlobalKey|UniqueKey|GlobalObjectKey)');
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (local.hasMatch(lines[i]) || RegExp(r'key:\s*(?:GlobalKey|UniqueKey)\(').hasMatch(lines[i])) {
          made.add('${f.path}:${i + 1}');
        }
      }
    }
    expect(made, isEmpty);
  });
}
