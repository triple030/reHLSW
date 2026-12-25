// The 2003 Original Games window draws one icon per row at its row, also when two rows share a shown title
// (Half-Life of Steam and of WON): keyed by title, the icon layer would hold the same key twice. In a release build
// the first of two equal keys is never removed: when Brutal Doom came in right before Half-Life, the old Half-Life
// icon stayed where the Doom row now stands.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'library_test.dart' show library;

void main() {
  for (final look in const <String>['2003']) {
  testWidgets('$look Games window: rows with the same title each keep their own icon, no duplicate keys', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(290, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    LibraryEntry e(String id, String key, String title, String exe, [String client = '', String opts = '']) => LibraryEntry(id: id)
      ..gameKey = key
      ..title = title
      ..exePath = exe
      ..clientName = client
      ..launchOptions = opts;
    final lib = library(entries: [
      e('a', 'halflife_steam', 'Half-Life (Steam)', r'C:\Steam\Half-Life\hl.exe'),
      e('b', 'halflife_won', 'Half-Life (WON 1.1.1.0)', r'C:\Games\HL\hl.exe'),
    ]);
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: look == '2003' ? classic2003Original : classicSkinThemes['$look Original']!,
          metrics: RehlswMetrics.design,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => GamesWindow(library: lib, ui: UiSettings.memory(), iconOf: (k, [mod = '', entry = '']) => k),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    // Brutal Doom installed while the window is open, its row comes in right before Half-Life
    lib.lib.entries.add(e('c', 'doom', 'Doom', r'C:\Games\Doom\uzdoom.exe', 'Brutal Doom', '-file brutalv21.pk3 -iwad doom1.wad'));
    lib.touched();
    await t.pump();
    expect(t.takeException(), isNull);
    final rows = gameRows(lib).mine;
    expect(rows.length, 3);
    // one icon per row, each at its own row
    final icons = find.byType(GameIcon).evaluate().take(rows.length).toList();
    expect([for (final el in icons) (el.widget as GameIcon).name], [for (final r in rows) r.gameKey]);
    expect({for (final el in icons) t.getTopLeft(find.byWidget(el.widget)).dy}.length, rows.length);
  });
  }
}
