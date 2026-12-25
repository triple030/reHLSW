// The Games dialogs show every part in the real window; the shot padding (dialog_frame.dart, dialogShot) would cut a
// hosted dialog and is left out there.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/dialog_frame.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'games_dialogs_test.dart' show button;
import 'library_test.dart' show library;

/// A dialog window as the app opens it: the view is exactly the dialog's size, the dialog is hosted.
Future<BuildContext> window(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: RehlswColors.dark,
        child: DialogHost(
          sizes: <Size>[],
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (c) {
                  ctx = c;
                  return const SizedBox.expand();
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return ctx;
}

void main() {
  final cases = <(String, Size, List<String>, void Function(BuildContext, Catalog))>[
    ('new-game', const Size(540, 408), ['Find installed games', 'Add game', 'Cancel'],
        (c, cat) => showNewGame(c, cat, add: (_) => null, onFind: () {})),
    ('install', const Size(440, 244), ['Browse...', 'Install', 'Cancel'],
        (c, cat) => showPlainInstall(c, game: 'Quake 3 Arena', size: 'Download size: 512 MB', root: r'C:\Games\Quake3', free: (_) => '9 GB free')),
  ];
  for (final (name, size, buttons, open) in cases) {
    testWidgets('$name: in a window of its size every button is inside, in a check run too', (t) async {
      final cat = library(entries: const []).catalog;
      for (final shot in [false, true]) {
        dialogShot = shot;
        addTearDown(() => dialogShot = false);
        final ctx = await window(t, size);
        open(ctx, cat);
        await t.pump();
        final dlg = t.getRect(find.byKey(ValueKey<String>('dialog:$name')));
        bool inside(String b) {
          final r = t.getRect(button(b));
          return dlg.contains(r.topLeft) && dlg.contains(r.bottomRight - const Offset(1, 1));
        }

        for (final b in buttons) {
          expect(inside(b), isTrue, reason: '$name $b ${shot ? '(check run)' : ''}: ${t.getRect(button(b))} in $dlg');
        }
        expect(dlg, Offset.zero & size, reason: 'the dialog fills its window');
        await t.pumpWidget(const SizedBox());
      }
    });
  }
}
