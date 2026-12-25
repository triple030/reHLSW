// 08 G0a: the dim note of a Games row (version, client, Steam) stands on the baseline of the game's name; a smaller face
// set by its top sat a few pixels higher (owner 2026-12-09).
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';

import 'fixtures/owner_library.dart';
import 'library_test.dart' show library;

/// The baseline of the text under [f], in window pixels.
double baselineOf(WidgetTester t, Finder f) {
  final p = t.renderObject<RenderParagraph>(find.descendant(of: f, matching: find.byType(RichText), matchRoot: true).first);
  // the same text laid out again: its baseline under the paragraph's top
  final tp = TextPainter(text: p.text, textDirection: TextDirection.ltr, textScaler: p.textScaler, maxLines: 1)..layout();
  final b = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  tp.dispose();
  return p.localToGlobal(Offset(0, b)).dy;
}

void main() {
  testWidgets('08 G0a the note of a Games row stands on the baseline of its name', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(290, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final lib = library(entries: ownerEntries());
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => GamesWindow(library: lib, ui: UiSettings.memory(), iconOf: (k, [mod = '', entry = '']) => mod.isEmpty ? k : '$k:$mod'),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    final off = <String>[];
    var seen = 0;
    for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('game-row:')).evaluate()) {
      final title = (e.widget.key! as ValueKey<String>).value.substring('game-row:'.length);
      final row = find.byWidget(e.widget);
      final note = find.descendant(of: row, matching: find.byKey(ValueKey<String>('game-version:$title')));
      final name = find.descendant(of: row, matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == title));
      if (note.evaluate().isEmpty || name.evaluate().isEmpty) {
        continue;
      }
      seen++;
      final nb = baselineOf(t, name.first);
      final vb = baselineOf(t, note.first);
      if ((nb - vb).abs() > 0.5) {
        off.add('$title: name baseline $nb, note baseline $vb');
      }
    }
    expect(seen, greaterThanOrEqualTo(3), reason: 'rows with a note were measured');
    expect(off, isEmpty, reason: off.join('\n'));
  });
}
