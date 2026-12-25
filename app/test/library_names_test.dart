// 08 G6, G6a, G6b: every shown game name comes from the core. The golden case games-list-rows (a
// long-time user's library) through the real Games window and Choose a version; and no UI code formats names itself.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'fixtures/owner_library.dart';
import 'library_test.dart' show library;
import 'model_test.dart' show q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('Games window: exactly the rows of the case (shown title, dim note only where it tells rows apart)', (t) async {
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
    final shown = <String>[];
    for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('game-row:')).evaluate()) {
      final title = (e.widget.key! as ValueKey<String>).value.substring('game-row:'.length);
      final note = find.byKey(ValueKey<String>('game-version:$title'));
      final notes = [for (final n in note.evaluate()) (n.widget as PText).data ?? ''];
      shown.add(title);
      shown.addAll(notes.where((x) => x.isNotEmpty).map((x) => '  $x'));
    }
    final want = <String>[];
    for (final r in ownerRows()) {
      final p = r.split(' | ');
      want.add(p[0]);
    }
    // every expected title shown, in order; no raw engine tail, no store name, no file version
    // (the free clients of AVAILABLE GAMES follow)
    expect(shown.where((x) => !x.startsWith('  ')).take(want.length).toList(), want);
    final notes = {
      for (final r in ownerRows())
        if (r.contains(' | ')) r.split(' | ')[1],
    };
    expect(shown.where((x) => x.startsWith('  ')).map((x) => x.trim()).toSet().containsAll(notes), isTrue);
    for (final s in shown) {
      expect(s, isNot(contains('(WON')), reason: s);
      expect(s, isNot(contains('(Steam)')), reason: s);
    }
  });

  testWidgets('Choose a version (Launch of Half-Life WON): only real executables, always with version and folder\\exe', (t) async {
    final lib = library(entries: ownerEntries());
    final m = model(net: q3Net());
    m.togglePin('Half-Life (WON)');
    m.chooseGame('Half-Life (WON)');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    t.view.physicalSize = const Size(1200, 744);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RehlswApp(ui: UiSettings(m.settings), model: m, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem(), library: lib));
    await t.pump();
    await t.tap(key('game:Half-Life (WON)'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(key('game-menu:Launch'));
    await t.pumpAndSettle();
    final titles = [
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('choose-title:')).evaluate())
        (e.widget as dynamic).text as String,
    ];
    // Only actual executable installs (CS 1.5 retail cstrike.exe and Half-Life hl.exe), never -game mods.
    expect(titles, <String>['Counter-Strike 1.5', 'Half-Life']);
    for (final s in titles) {
      expect(s, isNot(contains('(WON')), reason: s);
    }
    expect(find.text('WON'), findsOneWidget);
    expect(find.text('WON 1.1.1.0 retail'), findsOneWidget);
    expect(find.text(r'Half-Life 1.1.1.0\hl.exe'), findsOneWidget);
    expect(find.text(r'Counter-Strike\cstrike.exe'), findsOneWidget);
  });

  test('UI code never formats library names itself: titles, versions and notes come through the adapter (lib/core/games.dart)', () {
    const allowed = {'lib/core/games.dart', 'lib/core/library.dart'};
    final bad = <String>[];
    final raw = RegExp(r'\.entry!?\??\.(title|buildVersion|clientName|clientRelease)\b|\b(shownTitle|versionNote|titleOf)\(');
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = f.path.replaceAll(r'\', '/');
      if (allowed.contains(path)) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (raw.hasMatch(lines[i]) && !lines[i].trimLeft().startsWith('//')) {
          bad.add('$path:${i + 1}: ${lines[i].trim()}');
        }
      }
    }
    expect(bad, isEmpty);
  });

  testWidgets('Games window: Half-Life (Xash3D) shows Half-Life + Xash3D FWGS without duplicate (Xash3D)', (t) async {
    GameIcon.dir = '../assets/icons/games';
    t.view.physicalSize = const Size(290, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final xash = LibraryEntry(id: '11111111-1111-4111-8111-000000000099')
      ..title = 'Half-Life (Xash3D)'
      ..gameKey = 'halflife_xash3d'
      ..path = r'C:\Games\HalfLifeXash3D'
      ..clientName = 'Xash3D FWGS';
    final lib = library(entries: [xash]);
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => GamesWindow(
                  library: lib,
                  ui: UiSettings.memory(),
                  iconOf: (k, [mod = '', entry = '']) => mod.isEmpty ? k : '$k:$mod',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byKey(const ValueKey<String>('game-row:Half-Life')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('game-row:Half-Life (Xash3D)')), findsNothing);
    expect(find.byKey(const ValueKey<String>('game-version:Half-Life')), findsOneWidget);
    expect(t.widget<PText>(find.byKey(const ValueKey<String>('game-version:Half-Life'))).data, 'Xash3D FWGS');
    // Catalog title stays distinct for the Servers browser sidebar.
    expect(lib.catalog.byKey('halflife_xash3d')!.name, 'Half-Life (Xash3D)');
  });
}
