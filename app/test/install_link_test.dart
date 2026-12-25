// 07 J11a: rehlsw://install/KEY opens the Install window of the game's free client. The link itself loads
// nothing (16 X71); a game without a free client is refused.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/window/dialog_window.dart' show dialogWindows;

import 'games_dialogs_test.dart' show NeverDl, library;
import 'skins_support.dart';
import 'support.dart';

void main() {
  setUpAll(loadFonts);

  testWidgets('07 J11a (L-10): an install link opens the Install window of the free client and loads nothing by itself', (t) async {
    dialogWindows = false;
    // no network: the release look of the Install window never gets an answer
    final dl = NeverDl();
    final lib = library(transport: dl);
    expect(lib.freeToGet('xonotic'), isTrue, reason: 'the shipped client file of Xonotic');
    expect(lib.freeToGet('prey'), isFalse);
    final links = StreamController<String>();
    final m = model();
    final launcher = FakeLauncher();
    await pumpApp(t, m, launcher: launcher, library: lib, links: links.stream, size: const Size(1200, 800));
    Finder install() => find.byKey(const ValueKey<String>('dialog:official'));
    // a game without a free client: said, no window
    links.add('rehlsw://install/prey');
    await t.pump();
    await t.pump();
    expect(install(), findsNothing);
    expect(m.note, 'This link was refused.');
    // the free client: its Install window; nothing started, nothing opened
    links.add('rehlsw://install/xonotic');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(install(), findsOneWidget, reason: 'the Install window of Xonotic');
    expect(launcher.started, isEmpty);
    expect(launcher.opened, isEmpty);
    expect(lib.lib.entries, isEmpty, reason: 'nothing is installed before Install is pressed');
    // a second install link while the window is open is dropped
    links.add('rehlsw://install/xonotic');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(install(), findsOneWidget);
    expect(m.note, 'Another link is waiting for your answer: this one was dropped.');
    await t.pumpWidget(const SizedBox());
    await settle(t);
    unawaited(links.close());
  });
}
