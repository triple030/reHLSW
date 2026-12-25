// 14 U-notes (old app WhatsNewWindow): after an update the notes show once.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/games/whats_new.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' show UpdateNote;

import 'games_dialogs_test.dart' show host;

void main() {
  testWidgets("What's New: the version and the notes of each version, Close", (t) async {
    final ctx = await host(t);
    unawaited(showWhatsNew(ctx, '0.2.0', const [UpdateNote('0.2.0', 'Arma 3 mods.\nLanguages work.'), UpdateNote('0.1.1', 'Fixes.')]));
    await t.pumpAndSettle();
    expect(find.text("What's New"), findsOneWidget);
    expect(find.text('reHLSW was updated.'), findsOneWidget);
    expect(find.text('reHLSW 0.2.0'), findsOneWidget);
    expect(find.text('Languages work.'), findsOneWidget);
    expect(find.text('0.1.1'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Close')));
    await t.pumpAndSettle();
    expect(find.text('reHLSW was updated.'), findsNothing);
  });

  test('no notes: one line says so', () {
    expect(whatsNewLines(const []).single.$1, 'No notes for this version.');
  });
}
