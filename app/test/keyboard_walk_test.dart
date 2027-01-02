import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

// 13 S56a: the Servers window by keyboard alone in every skin: Tab reaches every control that takes a click.
Element? _interactiveOf(FocusNode? f) {
  Element? hit;
  final ctx = f?.context;
  if (ctx is Element) {
    if (ctx.widget is Interactive || ctx.widget is KeyTap) return ctx;
    ctx.visitAncestorElements((e) {
      if (e.widget is Interactive || e.widget is KeyTap) {
        hit = e;
        return false;
      }
      return true;
    });
  }
  return hit;
}

String _name(Element e) {
  final k = e.widget.key;
  if (k is ValueKey) return '${k.value}';
  final texts = <String>[];
  void walk(Element x) {
    final w = x.widget;
    if (w is Label) texts.add(w.text);
    x.visitChildElements(walk);
  }

  walk(e);
  return texts.isEmpty ? '(no key, no label) ${e.widget.runtimeType}' : texts.join(' ');
}

/// The settings of a test profile in a skin ('' = reHLSW).
plat.Settings settingsOf(String skin, String theme) {
  final s = plat.Settings()
    ..set('ui.density', 'compact')
    ..setBool('srv.hideDead', false);
  if (skin.isNotEmpty) {
    s
      ..set('ui.skin', skin)
      ..set('ui.theme', theme);
  }
  return s;
}

void main() {
  for (final (skin, theme) in const [('', ''), ('2003', '2003 Original')]) {
    testWidgets('Servers window by keyboard: ${skin.isEmpty ? 'reHLSW' : skin}', (t) async {
      final s = plat.Settings()
        ..set('ui.density', 'compact')
        ..setBool('srv.hideDead', false);
      if (skin.isNotEmpty) {
        s
          ..set('ui.skin', skin)
          ..set('ui.theme', theme);
      }
      await pumpApp(t, model(settings: s));
      await t.pump(const Duration(milliseconds: 300));
      final all = find.byWidgetPredicate((w) => (w is Interactive && w.onTap != null) || (w is KeyTap && w.onTap != null), skipOffstage: true).evaluate().toSet();
      final reached = <Element>{};
      for (var i = 0; i < 400; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        final e = _interactiveOf(FocusManager.instance.primaryFocus);
        if (e != null && !reached.add(e) && reached.length > 3) {
          break; // round trip done
        }
      }
      final missed = [for (final e in all) if (!reached.contains(e)) _name(e)];
      // clicks outside Interactive: no keyboard way to them (a finding each, listed)
      final bare = <String>[];
      for (final e in find.byWidgetPredicate((w) => w is GestureDetector && (w.onTap != null || w.onTapDown != null || w.onTapUp != null), skipOffstage: true).evaluate()) {
        var inside = false;
        e.visitAncestorElements((a) {
          if (a.widget is Interactive || a.widget is EditableText || a.widget is FocusableActionDetector || a.widget is KeyTap) {
            inside = true;
            return false;
          }
          return true;
        });
        var mine = false;
        void findEditable(Element el) {
          if (mine) return;
          if (el.widget is EditableText) {
            mine = true;
            return;
          }
          el.visitChildElements(findEditable);
        }
        e.visitChildElements(findEditable);
        if (!inside && !mine) bare.add(_name(e));
      }
      // ignore: avoid_print
      print('  clicks without keyboard: ${bare.length} $bare');
      // fields (their EditableText lies deeper) and drags are not clicks of their own
      expect(bare.where((b) => b != 'any' && b.isNotEmpty && !b.startsWith('(no key')), isEmpty);
      // ignore: avoid_print
      print('${skin.isEmpty ? 'reHLSW' : skin}: ${all.length} controls, ${reached.length} reached by Tab, missed: $missed');
      expect(reached.length, greaterThan(10));
      expect(missed, isEmpty);
    });
  }
}
