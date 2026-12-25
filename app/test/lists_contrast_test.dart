// 13 S100, design rules (contrast): the windows and questions of the server lists read at 4.5:1 on their ground under
// every Windows theme.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/colour_model.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/servers/sources_window.dart' show showSources;
import 'package:rehlsw/ui/widgets/controls.dart' show Label;
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;
import 'package:rehlsw/ui/window/window_frame.dart' show ModalScrim;

import 'skins_support.dart';

Color under(Element e) {
  Color? out;
  e.visitAncestorElements((a) {
    final w = a.widget;
    final c = switch (w) {
      ColoredBox(:final color) => color,
      DecoratedBox(:final decoration) when decoration is BoxDecoration && decoration.color != null => decoration.color,
      _ => null,
    };
    if (c != null && c.a == 1) {
      out = c;
      return false;
    }
    return true;
  });
  return out ?? const Color(0xFFFFFFFF);
}

void spans(InlineSpan span, Color? inherited, void Function(String text, Color colour) each) {
  if (span is! TextSpan) {
    return;
  }
  final c = span.style?.color ?? inherited;
  final text = span.text ?? '';
  if (text.trim().isNotEmpty && c != null) {
    each(text, c);
  }
  for (final child in span.children ?? const <InlineSpan>[]) {
    spans(child, c, each);
  }
}

List<String> low(WidgetTester t, {Finder? within}) {
  final out = <String>[];
  final all = within == null ? find.byType(RichText) : find.descendant(of: within, matching: find.byType(RichText));
  for (final e in all.evaluate()) {
    final u = under(e);
    spans((e.widget as RichText).text, null, (s, colour) {
      final k = ColourModel.contrast(colour, u);
      if (k < 4.5) {
        out.add('"$s" ${k.toStringAsFixed(2)}:1');
      }
    });
  }
  return out;
}

void main() {
  setUp(() => dialogWindows = false);
  for (final skin in retroThemes) {
    for (final what in const ['sources', 'add', 'ignored', 'export-history', 'import', 'empty-lists']) {
      testWidgets('13 S100 $skin lists: $what reads at 4.5:1', (t) async {
        final (m, _, _) = await pumpSkin(t, skin, size: const Size(1280, 900));
        final ctx = t.element(find.byType(Label).first);
        switch (what) {
          case 'sources':
            showSources(ctx, m);
          case 'add':
            showAddServer(ctx, m);
          case 'ignored':
            m.ignored.add(['198.51.100.9:27015']);
            unawaited(showIgnoredServers(ctx, m));
          case 'export-history':
            showExportHistory(ctx, m, null);
          case 'import':
            importListDialog(ctx, m, null);
          case 'empty-lists':
            m.setTab(ServersTab.lists);
        }
        await t.pump();
        await t.pump(const Duration(milliseconds: 200));
        await t.pump(const Duration(milliseconds: 200));
        if (what != 'empty-lists') {
          expect(find.byType(ModalScrim), findsWidgets, reason: 'the dialog is open');
        }
        expect(low(t), isEmpty, reason: '$skin $what');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      });
    }
  }
}
