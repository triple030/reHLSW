// Design "Button centring": every button sits in the middle of its bar, equal whole pixel gaps above
// and below (the bar's top line not counted), at Compact, Default and Large.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/widgets/controls.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// Gaps above and below [button] inside [bar], [line] px of the bar's top not counted.
(double, double) gaps(WidgetTester t, Finder bar, Finder button, {double line = 0}) {
  final b = t.getRect(bar), r = t.getRect(button);
  return (r.top - b.top - line, b.bottom - r.bottom);
}

void expectCentred(WidgetTester t, Finder bar, Finder button, String what, {double line = 0}) {
  final (above, below) = gaps(t, bar, button, line: line);
  expect(above, below, reason: '$what: $above above, $below below');
  expect(above, above.roundToDouble(), reason: '$what: whole pixels');
  expect(above, greaterThan(0), reason: what);
}

void main() {
  test('centreIn: equal gaps, an odd rest grows the control by 1 px (05 L35)', () {
    expect(centreIn(36, 22), (top: 7.0, height: 22.0));
    expect(centreIn(36, 21), (top: 7.0, height: 22.0));
    expect(centreIn(31, 21, line: 2), (top: 6.0, height: 21.0));
    expect(centreIn(44, 32, line: 2), (top: 7.0, height: 32.0));
    expect(centreIn(36, 21, line: 2), (top: 8.0, height: 22.0));
  });

  for (final preset in ['compact', 'default', 'large']) {
    testWidgets('toolbar, button row and nav bar centre their buttons at $preset', (t) async {
      final m = model(net: q3Net());
      m.settings.set('ui.density', preset);
      m.settings.set('chat.nick', 'player');
      m.chooseGame(q3);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      final ui = UiSettings(m.settings);
      await pumpApp(t, m, ui: ui);
      t.view.physicalSize = const Size(1200, 744);
      await t.pump();
      for (final b in ['button:quick', 'button:all', 'button:connect', 'button:info', 'button:sidebar', 'tab:Internet']) {
        expectCentred(t, key('toolbar'), key(b), 'toolbar $b');
      }
      for (final b in ['button:filters', 'button:add']) {
        expectCentred(t, key('button-row'), key(b), 'button row $b', line: 2);
      }
      for (final b in ['nav:Games', 'nav:Servers', 'nav:Settings']) {
        expectCentred(t, key('nav-bar'), key(b), 'nav bar $b', line: 2);
      }
      // rcon band: the command row 9 / 9 between the console and the band's foot
      ui.setRcon(true);
      await t.pump();
      final console = t.getRect(key('rcon:console')), band = t.getRect(key('rcon-band')), send = t.getRect(key('rcon:send'));
      expect(send.top - console.bottom, band.bottom - send.bottom, reason: 'rcon command row');
      expect(t.getSize(key('rcon:input')).height, send.height, reason: 'field as high as Send');
    });

  }
}
