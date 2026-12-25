// 13 S97a, S98a: a dragged scroll slider keeps the place it was taken at.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/pixel_parts.dart';

void main() {
  testWidgets('2003: the slider follows the pointer from where it was taken', (t) async {
    var first = 0;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: classic2003Original,
          metrics: RehlswMetrics.design,
          child: Align(
            alignment: Alignment.topLeft,
            child: StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: 17,
                height: 136,
                child: ScrollBar2003(rows: 50, visible: 5, first: first, onTo: (v) => setState(() => first = v)),
              ),
            ),
          ),
        ),
      ),
    );
    const grab = 26.0, travel = 28.0;
    final g = await t.startGesture(const Offset(8, grab));
    // in steps: the bar is built again after each one
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset(8, grab + travel * i / 10));
      await t.pump();
    }
    await g.up();
    await t.pump();
    expect(first, 15);
  });
}
