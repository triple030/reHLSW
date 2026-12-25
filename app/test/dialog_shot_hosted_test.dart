// UX sweep 2026-12-07: in a check run every dialog window of the Windows themes was drawn 40,28 px inside its window
// and cut right and at the bottom. The shot margins of a dialog laid over a window were added in its own window too
// (the look's frame path of dialog_frame.dart; the plain path left them out since 2026-12-02).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/games/dialog_frame.dart';
import 'package:rehlsw/ui/servers/server_list.dart' show ServerList;
import 'package:rehlsw/ui/window/dialog_window.dart';

import 'skins_support.dart';

void main() {
  for (final skin in everySkin) {
    testWidgets('13 S100 a dialog in its own window stands at the same place in a check run ($skin)', (t) async {
      await pumpSkin(t, skin);
      final overlay = Overlay.of(t.element(find.byType(ServerList)));
      // a context inside a dialog window's host mark
      late BuildContext host;
      final mark = OverlayEntry(
        builder: (_) => DialogHost(
          sizes: <Size>[],
          child: Builder(
            builder: (c) {
              host = c;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      overlay.insert(mark);
      addTearDown(() {
        dialogShot = false;
        if (mark.mounted) {
          mark.remove();
        }
      });
      await t.pump();
      final rects = <Rect>[];
      for (final shot in <bool>[false, true]) {
        dialogShot = shot;
        unawaited(showWindowDialog<void>(host, name: 'probe', width: 300, height: 200, title: 'Probe', body: (context, close) => const SizedBox.expand()));
        await t.pump();
        await t.pump();
        rects.add(t.getRect(find.byKey(const ValueKey<String>('dialog:probe'))));
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t);
        expect(find.byKey(const ValueKey<String>('dialog:probe')), findsNothing);
      }
      expect(rects[1], rects[0], reason: '$skin: the check run moves the dialog in its window');
      mark.remove();
      await settle(t);
    });
  }
}
