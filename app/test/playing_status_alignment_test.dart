// Verifies the bottom bar playing status dot and text stay aligned on one line.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  const samplePlaying = 'Counter-Strike 1.5 (cstrike) on 8.163.53.82:27018';

  final themes = <String, RehlswColors>{
    'reHLSW Dark': RehlswColors.dark,
    'reHLSW Light': RehlswColors.bright,
    'Classic 2003': classicSkinThemes['2003 Original']!,
  };

  Future<void> pumpNav(
    WidgetTester t, {
    required RehlswColors colors,
    required double width,
    RehlswMetrics metrics = RehlswMetrics.design,
    String playing = samplePlaying,
  }) async {
    t.view.physicalSize = Size(width, 200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: RehlswTheme(
              colors: colors,
              metrics: metrics,
              child: NavBar(
                selected: 1,
                onSelect: (_) {},
                serversSub: '72 listed',
                playing: playing,
              ),
            ),
          ),
        ),
      ),
    );
  }

  for (final width in const <double>[1200, 1000, 640]) {
    for (final entry in themes.entries) {
      testWidgets('playing dot and text align vertically in ${entry.key} at ${width.toInt()} px', (t) async {
        await pumpNav(t, colors: entry.value, width: width);

        final barRect = t.getRect(find.byKey(const ValueKey<String>('nav-bar')));
        final dotFinder = find.byKey(const ValueKey<String>('own-status-dot'));
        final textFinder = find.byKey(const ValueKey<String>('own-status'));
        final gamesFinder = find.byKey(const ValueKey<String>('nav:Games'));

        expect(dotFinder, findsOneWidget);
        expect(textFinder, findsOneWidget);

        final dotRect = t.getRect(dotFinder);
        final textRect = t.getRect(textFinder);
        final gamesRect = t.getRect(gamesFinder);

        // Dot and text centers sit on the same horizontal line.
        expect(
          (dotRect.center.dy - textRect.center.dy).abs(),
          lessThanOrEqualTo(2.0),
          reason: '${entry.key} @ $width: dot=${dotRect.center.dy}, text=${textRect.center.dy}',
        );

        // Both sit vertically centered in the bar below the 2 px top etch line.
        final barMidY = barRect.top + 2 + (barRect.height - 2) / 2;
        expect((dotRect.center.dy - barMidY).abs(), lessThanOrEqualTo(2.0));
        expect((textRect.center.dy - barMidY).abs(), lessThanOrEqualTo(2.0));

        // Dot is directly to the left of the text, and text stays clear of nav buttons.
        expect(dotRect.right, lessThan(textRect.left));
        expect(textRect.right, lessThanOrEqualTo(gamesRect.left));

        // Single-line text with ellipsis overflow.
        final textWidget = t.widget<Text>(
          find.descendant(of: textFinder, matching: find.byType(Text)).first,
        );
        expect(textWidget.maxLines, 1);
        expect(textWidget.overflow, TextOverflow.ellipsis);
        expect(textRect.height, lessThanOrEqualTo(22.0));
      });
    }
  }

  testWidgets('playing dot and text align at Compact, Default and Large presets', (t) async {
    for (final preset in plat.SizePreset.all) {
      for (final textPx in const <int>[0, 2]) {
        final metrics = metricsFor(preset: preset, textPx: textPx);
        await pumpNav(t, colors: RehlswColors.dark, width: 1000, metrics: metrics);
        final dotRect = t.getRect(find.byKey(const ValueKey<String>('own-status-dot')));
        final textRect = t.getRect(find.byKey(const ValueKey<String>('own-status')));
        expect(
          (dotRect.center.dy - textRect.center.dy).abs(),
          lessThanOrEqualTo(2.0),
          reason: 'preset=${preset.name} textPx=$textPx: dot=${dotRect.center.dy}, text=${textRect.center.dy}',
        );
      }
    }
  });
}
