// 13 S22c: in every window the crawler knows, pictures (game icons, the tray notice's picture, skin pictures) lie on
// whole device pixels at 100 %; a picture between pixels is soft.
@Tags(<String>['ux-crawl'])
library;

import 'package:flutter_test/flutter_test.dart';

import '../popup_sharp_test.dart' show offGrid;
import 'ux_world.dart' show inScene, uxScenes;

void main() {
  for (final look in const <String>['reHLSW', 'Retro Dark', '2003']) {
    testWidgets('13 S22c $look: every window lays its pictures on whole pixels', (t) async {
      final bad = <String>[];
      for (final s in uxScenes) {
        await inScene(t, look, s.window, (w) async {
          bad.addAll(offGrid(t.binding.renderViews.first, 1, all: false).map((f) => '${s.window}: $f'));
        });
      }
      expect(bad, isEmpty, reason: bad.take(10).join('; '));
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
